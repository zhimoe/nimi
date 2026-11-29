## The page-side bridge injected at document start across WebView backends,
## plus cross-platform async JS evaluation envelope helpers.
##
## Protocol:
##   page -> app: {t:"call", id, k, method, args}
##                {t:"cancel", id, k}
##                {t:"jserror", k, message}
##   app -> page: window.__nimi._resolve(id, value)
##                window.__nimi._reject(id, message)
##                window.__nimi._chunk(id, chunk)
##                window.__nimi._event(name, payload)

import std/[json, strutils]

import ./contract

const bridgeJs* = """
(function () {
  if (window.__nimi) return;
  var secret = "__NIMI_SECRET__";
  var token = "__NIMI_TOKEN__";
  var resourceBase = __NIMI_RESOURCE_BASE__;
  var resourceScheme = __NIMI_RESOURCE_SCHEME__;
  var pending = new Map();
  var eventListeners = new Map();
  var next = 1;
  function postToHost(payload) {
    payload.k = token;
    window.webkit.messageHandlers.nimi.postMessage(secret + JSON.stringify(payload));
  }
  window.__nimi = {
    _resolve: function (id, value) {
      var p = pending.get(id);
      if (!p) return;
      pending.delete(id);
      if (p.cleanup) p.cleanup();
      p.resolve(value);
    },
    _reject: function (id, message) {
      var p = pending.get(id);
      if (!p) return;
      pending.delete(id);
      if (p.cleanup) p.cleanup();
      p.reject(new Error(message));
    },
    _chunk: function (id, chunk) {
      var p = pending.get(id);
      if (!p || !p.onChunk) return;
      try { p.onChunk(chunk); } catch (e) { console.error(e); }
    },
    _event: function (name, payload) {
      var list = eventListeners.get(name);
      if (!list) return;
      list.slice().forEach(function (fn) {
        try { fn(payload); } catch (e) { console.error(e); }
      });
    }
  };
  window.nimi = {
    fileURL: function (path) {
      if (!resourceBase) return new URL(path, location.href).href;
      if (location.protocol !== resourceScheme || location.hostname !== "app")
        throw new Error("FileServer URLs require a Nimi app page");
      var url = new URL(String(path).replace(/^\/+/, ""), resourceBase);
      if (!url.href.startsWith(resourceBase)) throw new Error("Invalid FileServer path");
      return url.href;
    },
    call: function (method) {
      var args = Array.prototype.slice.call(arguments, 1);
      return new Promise(function (resolve, reject) {
        var id = next++;
        pending.set(id, {resolve: resolve, reject: reject});
        postToHost({t: "call", id: id, method: method, args: args});
      });
    },
    stream: function (method, options) {
      var opts = options || {};
      var args = Array.isArray(opts.args) ? opts.args : [];
      var onChunk = typeof opts.onChunk === "function" ? opts.onChunk : null;
      var signal = opts.signal || null;
      return new Promise(function (resolve, reject) {
        if (signal && signal.aborted) {
          reject(new Error("IPC call cancelled"));
          return;
        }
        var id = next++;
        var cleanup = null;
        if (signal && typeof signal.addEventListener === "function") {
          var onAbort = function () {
            if (pending.has(id)) {
              postToHost({t: "cancel", id: id});
            }
          };
          signal.addEventListener("abort", onAbort, {once: true});
          cleanup = function () {
            signal.removeEventListener("abort", onAbort);
          };
        }
        pending.set(id, {resolve: resolve, reject: reject, onChunk: onChunk, cleanup: cleanup});
        postToHost({t: "call", id: id, method: method, args: args});
      });
    },
    cancel: function (id) {
      postToHost({t: "cancel", id: id});
    },
    reportError: function (message) {
      postToHost({t: "jserror", message: String(message || "")});
    },
    on: function (name, fn) {
      var list = eventListeners.get(name) || [];
      list.push(fn);
      eventListeners.set(name, list);
      return function () {
        var i = list.indexOf(fn);
        if (i >= 0) list.splice(i, 1);
      };
    }
  };
  window.mygo = window.nimi;
})();
"""

proc renderBridgeJs*(secret, token: string, preamble: string = "",
                     resourceBase: string = "", resourceScheme: string = ""): string =
  let injected = bridgeJs
    .replace("__NIMI_SECRET__", secret)
    .replace("__NIMI_TOKEN__", token)
    .replace("__NIMI_RESOURCE_BASE__", $(%resourceBase))
    .replace("__NIMI_RESOURCE_SCHEME__", $(%resourceScheme))
  if preamble.len > 0:
    preamble & "\n" & injected
  else:
    injected

const
  evalWrapperHead =
    "return(async p=>{let h;try{const v=await new Promise((ok,no)=>{" &
    "try{addEventListener('pagehide',h=()=>no(h),true)}catch(_){}" &
    "p.then(ok,no)});const enc=JSON.stringify(v);" &
    "return JSON.stringify({ok:true,v:enc===undefined?null:JSON.parse(enc)})}" &
    "catch(e){return JSON.stringify(e===h?{ok:false,e:'Page navigated away'}:" &
    "{ok:false,e:String(e&&e.message||e)||'JavaScript evaluation failed'})}" &
    "finally{try{removeEventListener('pagehide',h,true)}catch(_){}}})((async()=>"
  evalWrapperTail = ")())"

proc buildEvalAsyncBody*(code: string, asStatements = false): string =
  ## Build an async function body that awaits promises, catches exceptions and
  ## page navigation (`pagehide`), and returns a JSON envelope string:
  ## `{"ok":true,"v":<value>}` or `{"ok":false,"e":"<message>"}`.
  let trimmed = code.strip(leading = false, trailing = true,
                           chars = {' ', '\t', '\r', '\n', ';'})
  if asStatements:
    evalWrapperHead & "{\n" & code & "\n}" & evalWrapperTail
  else:
    evalWrapperHead & "(\n" & (if trimmed.len > 0: trimmed else: "undefined") &
      "\n)" & evalWrapperTail

proc isSyntaxErrorMessage*(err: string): bool =
  let lower = err.toLowerAscii()
  "syntaxerror" in lower or "unexpected token" in lower or
    "unexpected end of script" in lower or "unexpected end of input" in lower or
    "unexpected identifier" in lower or "unexpected keyword" in lower or
    "parse error" in lower

proc decodeEvalEnvelope*(raw: string): tuple[valueJson, error: string] =
  try:
    let node = parseJson(raw)
    let ok = node{"ok"}
    if ok != nil and ok.kind == JBool:
      if ok.getBool() and node.hasKey("v"):
        return ($node["v"], "")
      if not ok.getBool():
        let message = node{"e"}.getStr()
        return ("", if message.len > 0: message else: "JavaScript evaluation failed")
    return ("", "Invalid JavaScript evaluation envelope")
  except CatchableError as e:
    return ("", "Invalid JavaScript evaluation envelope: " & e.msg)

proc runEvalWithEnvelope*(
    code: string,
    callAsync: proc(asyncBody: string, done: PlatformEvalCallback) {.closure.},
    cb: PlatformEvalCallback) =
  ## Evaluates `code` first as an expression; if compilation fails with a
  ## JS SyntaxError (before anything ran), retries once as a statement body.
  if cb == nil:
    return
  callAsync(buildEvalAsyncBody(code, asStatements = false),
    proc(raw, err: string) =
      if err.len == 0:
        let decoded = decodeEvalEnvelope(raw)
        cb(decoded.valueJson, decoded.error)
        return
      if not isSyntaxErrorMessage(err):
        cb("", err)
        return
      callAsync(buildEvalAsyncBody(code, asStatements = true),
        proc(raw2, err2: string) =
          if err2.len > 0:
            cb("", err2)
          else:
            let decoded2 = decodeEvalEnvelope(raw2)
            cb(decoded2.valueJson, decoded2.error)))
