import std/[asyncfutures, json, os, strutils, tempfiles, unittest]

import nimi
import nimi/platform/[bridge, contract, unsupported]

suite "webViewAvailable and Window.eval results":
  test "bridge eval envelope handles expressions, statement fallback, and errors":
    var calls = 0
    var gotVal = ""
    var gotErr = ""
    runEvalWithEnvelope("const x = 21; return x * 2;",
      proc(body: string, done: PlatformEvalCallback) =
        inc calls
        if calls == 1:
          check "(\nconst x = 21; return x * 2\n)" in body
          done("", "SyntaxError: Unexpected keyword 'const'")
        else:
          check "{\nconst x = 21; return x * 2;\n}" in body
          done("""{"ok":true,"v":42}""", ""),
      proc(val, err: string) =
        gotVal = val
        gotErr = err)
    check calls == 2
    check gotErr == ""
    check gotVal == "42"

    var errCalls = 0
    runEvalWithEnvelope("throw new Error('boom')",
      proc(body: string, done: PlatformEvalCallback) =
        inc errCalls
        done("""{"ok":false,"e":"boom"}""", ""),
      proc(val, err: string) =
        gotVal = val
        gotErr = err)
    check errCalls == 1
    check gotVal == ""
    check gotErr == "boom"

  test "core Window.eval, evalAs, evalFuture, and close cancellation":
    let prevBackend = currentBackend
    defer: currentBackend = prevBackend

    var heldEvalCallback: PlatformEvalCallback
    let fake = newUnsupportedBackend("fake")
    fake.webViewAvailable = proc(): bool = true
    fake.newWindow = proc(opts: PlatformWindowOptions,
                          h: WindowHandler): NativeWindow =
      let nw = newUnsupportedNativeWindow("fake")
      nw.id = h.windowId
      nw.close = proc() =
        if h.closed != nil: h.closed(h.windowId)
      nw.destroy = proc() =
        if h.closed != nil: h.closed(h.windowId)
      nw.eval = proc(js: string) = discard
      nw.evalWithResult = proc(js: string, cb: PlatformEvalCallback) =
        if js == "hang":
          heldEvalCallback = cb
        elif js == "bad":
          cb("", "ReferenceError: missing is not defined")
        else:
          cb("""{"count":7,"label":"nimi"}""", "")
      nw

    currentBackend = fake
    check webViewAvailable()
    check app.webViewAvailable()

    let win = newWindow(WindowOptions(title: "Eval Test", html: "<p>hi</p>"))

    var jsonRes: JsonNode
    var jsonErr = "unset"
    win.eval("good", proc(v: JsonNode, err: string) =
      jsonRes = v
      jsonErr = err)
    check jsonErr == ""
    check jsonRes["count"].getInt() == 7
    check jsonRes["label"].getStr() == "nimi"

    type Payload = object
      count: int
      label: string

    var typedPayload: Payload
    evalAs[Payload](win.page(), "good", proc(v: Payload, err: string) =
      check err == ""
      typedPayload = v)
    check typedPayload.count == 7
    check typedPayload.label == "nimi"

    let futOk = win.evalFuture("good")
    check futOk.finished and not futOk.failed
    check futOk.read()["count"].getInt() == 7

    let futFail = win.page().evalFuture("bad")
    check futFail.finished and futFail.failed
    expect EvalError:
      discard futFail.read()

    # Pending eval must fail immediately when the window closes, and late
    # native completions afterwards must be ignored.
    let futHang = win.evalFuture("hang")
    check not futHang.finished
    win.close()
    check futHang.finished and futHang.failed
    if heldEvalCallback != nil:
      heldEvalCallback("123", "")

    # Native UI windows (content != nil) report no web page cleanly.
    let nativeWin = newWindow(WindowOptions(
      title: "Native", content: Content()))
    let noPageFut = nativeWin.evalFuture("1 + 1")
    check noPageFut.finished and noPageFut.failed
    nativeWin.fireClosed()

when defined(macosx) or defined(linux) or defined(windows):
  import std/[monotimes, times]
  when defined(macosx):
    import nimi/platform/darwin/[app as backendApp, objc]
  elif defined(linux):
    import nimi/platform/linux/app as backendApp
  else:
    import nimi/platform/windows/app as backendApp

  proc pumpRunLoop(backend: Backend, until: proc(): bool, timeoutMs = 5000): bool =
    let deadline = getMonoTime() + initDuration(milliseconds = timeoutMs)
    while not until() and getMonoTime() < deadline:
      when defined(macosx):
        withPool(proc() =
          let date = sendIdDouble(loadClass("NSDate"),
                                  sel("dateWithTimeIntervalSinceNow:"), 0.01)
          sendVoidId(send0(loadClass("NSRunLoop"), sel("currentRunLoop")),
                     sel("runUntilDate:"), date))
      else:
        backend.step()
        sleep(10)
      drainMain()
    until()

  suite "native WebView eval and HTTP Range":
    test "evaluates JavaScript and serves byte ranges over the app scheme":
      when defined(linux):
        # WebKit's renderer and sandbox are unreliable under Xvfb in containers.
        putEnv("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS", "1")
        putEnv("WEBKIT_DISABLE_DMABUF_RENDERER", "1")
      require webViewAvailable()
      let tempRoot = createTempDir("nimi-wk-eval-range-", "")
      defer:
        try: removeDir(tempRoot)
        except OSError: discard # WebView2 can still hold its temporary profile.
      when defined(windows):
        putEnv("WEBVIEW2_USER_DATA_FOLDER", tempRoot / "profile")
      writeFile(tempRoot / "index.html",
        "<!doctype html><html><head><title>RangeHost</title></head><body>ok</body></html>")
      writeFile(tempRoot / "media.bin", "0123456789abcdefABCDEF")
      let largeFile = open(tempRoot / "large.bin", fmWrite)
      let megabyte = repeat('a', 1024 * 1024)
      for i in 0 ..< 8:
        let marker = char(ord('a') + i)
        largeFile.write(marker)
        largeFile.write(megabyte[1 .. ^1])
      largeFile.close()

      # Six seconds of mono PCM. Loading and seeking uses the browser media pipeline.
      proc littleEndian(value, bytes: int): string =
        for i in 0 ..< bytes:
          result.add char((value shr (8 * i)) and 255)
      const audioLength = 48000 * 2 * 6
      writeFile(tempRoot / "silence.wav",
        "RIFF" & littleEndian(audioLength + 36, 4) & "WAVEfmt " &
        littleEndian(16, 4) & littleEndian(1, 2) & littleEndian(1, 2) &
        littleEndian(48000, 4) & littleEndian(96000, 4) & littleEndian(2, 2) &
        littleEndian(16, 2) & "data" & littleEndian(audioLength, 4) &
        newString(audioLength))

      const clip = staticRead("fixtures/seek.webm")
      writeFile(tempRoot / "短片 clip.webm", clip)

      let prevBackend = currentBackend
      let backend =
        when defined(macosx): backendApp.newDarwinBackend()
        elif defined(linux): backendApp.newLinuxBackend()
        else: backendApp.newWindowsBackend()
      backend.init(AppHandler(), AppOptions(name: "Nimi Eval Test",
                                            identifier: "com.nimi.test.eval"))
      currentBackend = backend
      defer:
        backend.shutdown()
        currentBackend = prevBackend

      let fs = newFileServer(tempRoot, "nimi")
      let win = newWindow(WindowOptions(
        title: "WK Eval & Range",
        width: 320,
        height: 240,
        url: "nimi://app/index.html",
        files: fs))
      when not defined(windows):
        win.hide()
      defer:
        if not win.isClosed():
          win.destroy()

      # Wait for initial document load using heap-backed Future (never dangling).
      var titleVal = ""
      let loadDeadline = getMonoTime() + initDuration(seconds = 8)
      while titleVal != "RangeHost" and getMonoTime() < loadDeadline:
        let f = evalAsFuture[string](win, "document.title")
        discard pumpRunLoop(backend, proc(): bool = f.finished, 3000)
        if f.finished and not f.failed:
          titleVal = f.read()
      check titleVal == "RangeHost"

      # 1. Async Promise + JSON object return
      let asyncFut = win.evalFuture(
        "new Promise(r => setTimeout(() => r({sum: 40 + 2, ok: true}), 15))")
      require pumpRunLoop(backend, proc(): bool = asyncFut.finished)
      let obj = asyncFut.read()
      check obj["sum"].getInt() == 42
      check obj["ok"].getBool()

      # 2. Statement block fallback (const + return)
      let stmtFut = evalAsFuture[int](win, "const a = 6; const b = 7; return a * b;")
      require pumpRunLoop(backend, proc(): bool = stmtFut.finished)
      check stmtFut.read() == 42

      # 3. Sync & Async error propagation
      var capturedErr = ""
      var errDone = false
      win.eval("Promise.reject(new Error('wk-boom'))",
        proc(v: JsonNode, err: string) =
          capturedErr = err
          errDone = true)
      require pumpRunLoop(backend, proc(): bool = errDone)
      check "wk-boom" in capturedErr

      # Use relative URLs so WebView2 uses the mapped HTTPS origin.
      let rangeFut = win.evalFuture("""
        (async () => {
          const r206 = await fetch("/media.bin", {
            headers: { "Range": "bytes=4-9" }
          });
          const slice = await r206.text();
          const r416 = await fetch("/media.bin", {
            headers: { "Range": "bytes=100-120" }
          });
          return {
            status206: r206.status,
            contentRange: r206.headers.get("Content-Range"),
            acceptRanges: r206.headers.get("Accept-Ranges"),
            slice: slice,
            status416: r416.status
          };
        })()
      """)
      require pumpRunLoop(backend, proc(): bool = rangeFut.finished)
      let rangeInfo = rangeFut.read()
      check rangeInfo["status206"].getInt() == 206
      check rangeInfo["contentRange"].getStr() == "bytes 4-9/22"
      check rangeInfo["acceptRanges"].getStr() == "bytes"
      check rangeInfo["slice"].getStr() == "456789"
      check rangeInfo["status416"].getInt() == 416

      let largeRange = win.evalFuture("""
        (async () => {
          const partial = await fetch('/large.bin', {headers: {Range: 'bytes=6291456-'}});
          const bytes = new Uint8Array(await partial.arrayBuffer());
          const head = await fetch('/large.bin', {method: 'HEAD'});
          const response = await fetch('/large.bin');
          const reader = response.body.getReader();
          const first = await reader.read();
          await reader.cancel();
          return {status: partial.status, first: bytes[0], middle: bytes[1048576],
                  length: bytes.length, range: partial.headers.get('Content-Range'),
                  bodyLength: head.headers.get('Content-Length'), head: head.status,
                  full: response.status, firstChunk: first.value.length};
        })()
      """)
      require pumpRunLoop(backend, proc(): bool = largeRange.finished, 10000)
      let large = largeRange.read()
      check large["status"].getInt() == 206
      check large["length"].getInt() == 2097152
      check large["range"].getStr() == "bytes 6291456-8388607/8388608"
      check large["first"].getInt() == ord('g')
      check large["middle"].getInt() == ord('h')
      check large["head"].getInt() == 200
      check large["bodyLength"].getStr() == "8388608"
      check large["full"].getInt() == 200
      check large["firstChunk"].getInt() > 0

      let media = win.evalFuture("""
        (async () => {
          function seek(tag, path) {
            return new Promise((resolve, reject) => {
              const media = document.createElement(tag);
              document.body.appendChild(media);
              media.preload = 'auto';
              media.muted = true;
              const timeout = setTimeout(() => reject(new Error(
                tag + ' seek timed out (readyState ' + media.readyState +
                ', networkState ' + media.networkState + ', time ' + media.currentTime + ')')), 9000);
              media.onerror = () => {
                clearTimeout(timeout);
                reject(new Error(tag + ' load error: ' + media.error?.message));
              };
              media.onloadedmetadata = () => { media.currentTime = 4.5; };
              media.onseeked = () => {
                clearTimeout(timeout);
                resolve({duration: media.duration, position: media.currentTime});
                media.remove();
              };
              media.src = window.nimi.fileURL(path);
            });
          }
          return [await seek('audio', '/silence.wav'), await seek('video', '/短片 clip.webm')];
        })()
      """)
      require pumpRunLoop(backend, proc(): bool = media.finished, 15000)
      for playback in media.read():
        check abs(playback["duration"].getFloat() - 6) < 0.05
        check abs(playback["position"].getFloat() - 4.5) < 0.05

      let rejected = win.evalFuture("Promise.reject('')")
      require pumpRunLoop(backend, proc(): bool = rejected.finished)
      expect EvalError:
        discard rejected.read()

      let navigating = win.evalFuture(
        "new Promise(() => { window.evalStarted = true; })")
      let started = evalAsFuture[bool](win, "window.evalStarted === true")
      require pumpRunLoop(backend, proc(): bool = started.finished)
      require started.read()
      win.loadURL("nimi://app/index.html?navigation")
      require pumpRunLoop(backend, proc(): bool = navigating.finished)
      check navigating.failed

      let pending = win.evalFuture("new Promise(() => {})")
      win.close()
      require pumpRunLoop(backend, proc(): bool = pending.finished)
      check pending.failed
