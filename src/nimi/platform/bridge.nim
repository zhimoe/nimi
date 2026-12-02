## The page-side bridge injected at document start across WebView backends,
## plus cross-platform async JS evaluation envelope helpers.
##
## Protocol:
##   page -> app: lifecycle, call, cancel, ack and jserror messages carry p
##                (document identifier) and k (window token)
##   app -> page: window.__nimi._resolve(id, value, page)
##                window.__nimi._reject(id, message, page)
##                window.__nimi._chunk(id, chunk, page, requestId, chunkId)
##                window.__nimi._event(name, payload)

import std/[json, strutils]

import ./[contract, pagepolicy]

const bridgeJs* = """
(function () {
  if (window !== window.top || window.__nimi) return;
  var secret = "__NIMI_SECRET__";
  var token = "__NIMI_TOKEN__";
  var resourceBase = __NIMI_RESOURCE_BASE__;
  var resourceScheme = __NIMI_RESOURCE_SCHEME__;
  var pending = new Map();
  var eventListeners = new Map();
  var next = 1;
  var page = "";
  function activate() {
    page = Array.from(crypto.getRandomValues(new Uint8Array(16)), function (byte) {
      return byte.toString(16).padStart(2, "0");
    }).join("");
    postToHost({t: "hello"});
  }
  function postToHost(payload) {
    payload.k = token;
    payload.p = page;
    window.webkit.messageHandlers.nimi.postMessage(secret + JSON.stringify(payload));
  }
  window.__nimi = {
    _resolve: function (id, value, destination) {
      if (!page || destination !== page) return;
      var p = pending.get(id);
      if (!p) return;
      pending.delete(id);
      if (p.cleanup) p.cleanup();
      p.resolve(value);
    },
    _reject: function (id, message, destination) {
      if (!page || destination !== page) return;
      var p = pending.get(id);
      if (!p) return;
      pending.delete(id);
      if (p.cleanup) p.cleanup();
      var err;
      if (message && typeof message === "object") {
        err = new Error(message.message || "");
        if (message.kind) err.kind = message.kind;
        if (message.hint) err.hint = message.hint;
      } else {
        err = new Error(message);
      }
      p.reject(err);
    },
    _chunk: async function (id, chunk, destination, requestId, chunkId) {
      if (!page || destination !== page) return;
      var p = pending.get(id);
      try {
        if (p && p.onChunk) await p.onChunk(chunk);
      } catch (e) {
        console.error(e);
      } finally {
        if (destination === page) postToHost({t: "ack", requestId: requestId, chunkId: chunkId});
      }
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
        if (!page) return reject(new Error("Page navigated away"));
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
        if (!page) return reject(new Error("Page navigated away"));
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
              window.__nimi._reject(id, "IPC call cancelled", page);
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
  window.addEventListener("pagehide", function () {
    if (!page) return;
    postToHost({t: "leave"});
    var destination = page;
    pending.forEach(function (p, id) {
      window.__nimi._reject(id, "Page navigated away", destination);
    });
    page = "";
  }, true);
  window.addEventListener("pageshow", function (event) {
    if (event.persisted && !page) activate();
  }, true);
  activate();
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

proc guardPageScript*(trust: PageTrust, js: string): string =
  ## Also wraps outbound bridge messages, which can execute after a navigation.
  var checks: seq[string]
  if trust.allowBlank:
    checks.add """(location.protocol === "about:" && location.pathname === "blank" && location.search === "" && window.origin === "null")"""
  if trust.scheme.len > 0:
    checks.add "(location.protocol === " & $(%(trust.scheme & ":")) &
      " && location.host === 'app')"
  for origin in trust.origins:
    checks.add "(origin === " & $(%origin) & ")"
  let cond = if checks.len > 0: checks.join(" || ") else: "false"
  result = """
(function () {
  if (window !== window.top) return;
  const origin = location.origin;
  if (!(""" & cond & """)) return;
""" & js & "\n})();"

proc trustedBridgeJs*(opts: PlatformWindowOptions, trust: PageTrust,
                      preamble: string = "", resourceBase: string = ""): string =
  var js = renderBridgeJs(opts.secret, opts.token, preamble, resourceBase,
                         opts.scheme & ":")
  if opts.page.preload.len > 0:
    js.add "\n;(function () {\n" & opts.page.preload & "\n})();"
  trust.guardPageScript(js)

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
