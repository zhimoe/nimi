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
  import std/[atomics, monotimes, nativesockets, net, times]
  when defined(macosx):
    import nimi/platform/darwin/[app as backendApp, objc]
  elif defined(linux):
    import nimi/platform/linux/app as backendApp
  else:
    import nimi/platform/windows/app as backendApp

  var stoppedStreams: Atomic[int]
  var allowOldStreamToFinish, oldStreamFinished: Atomic[bool]

  proc streamForTest(args: string, ctx: IpcCallContext): string {.gcsafe.} =
    let label = parseJson(args)[0].getStr()
    if ctx.sendChunk(repeat(' ', 1024 * 1024 + 1) & "null"):
      raise newException(ValueError, "Oversized chunk was accepted")
    for i in 1 .. 2:
      if not ctx.sendChunk($(%(label & $i))):
        discard stoppedStreams.fetchAdd(1)
        if label == "old":
          while not allowOldStreamToFinish.load():
            sleep(5)
          oldStreamFinished.store(true)
        return $(%"stopped")
    $(%label)

  bindBackgroundService("WebViewTest", [
    backgroundMethod("stream", streamForTest,
      params = [ParamDef(name: "label", typ: "string")], resultType = "string",
      timeoutMs = 12000)
  ])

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
      drainIpcPool()
      drainPageEvents()
    until()

  type PolicyFixture = tuple[port: ptr Channel[int], stop: ptr Atomic[bool],
                             redirectPort: ptr Atomic[int]]

  proc servePolicyFixture(context: PolicyFixture) {.thread.} =
    let server = newSocket()
    defer: server.close()
    try:
      server.bindAddr(Port(0), "127.0.0.1")
      server.listen()
    except OSError:
      context.port[].send(0)
      return
    context.port[].send(int(server.getLocalAddr()[1]))
    while not context.stop[].load():
      var readable = @[server.getFd()]
      if selectRead(readable, 50) <= 0: continue
      var client: Socket
      try:
        server.accept(client)
        let request = client.recvLine(timeout = 1500)
        while client.recvLine(timeout = 1500) notin ["", "\r\n"]: discard
        if request.startsWith("GET /redirect "):
          client.send("HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:" &
            $context.redirectPort[].load() & "/outside\r\n" &
            "Connection: close\r\nContent-Length: 0\r\n\r\n")
          continue
        let attachment = request.startsWith("GET /attachment ")
        let body = if attachment: "Nimi download fixture"
                   else: "<!doctype html><title>WebView policy fixture</title>"
        let headers = if attachment: "Content-Type: application/octet-stream\r\n" &
          "Content-Disposition: attachment; filename=nimi-test.bin\r\n"
          else: "Content-Type: text/html; charset=utf-8\r\n"
        client.send("HTTP/1.1 200 OK\r\n" & headers &
          "Connection: close\r\nContent-Length: " & $body.len & "\r\n\r\n" & body)
      except CatchableError:
        discard
      finally:
        if client != nil: client.close()

  suite "native WebView permission boundary":
    test "trusts only the configured top-level origin and guards host events":
      when defined(linux):
        putEnv("WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS", "1")
        putEnv("WEBKIT_DISABLE_DMABUF_RENDERER", "1")
      require webViewAvailable()
      let tempRoot = createTempDir("nimi-page-policy-", "")
      defer:
        try: removeDir(tempRoot)
        except OSError: discard
      var port: Channel[int]
      port.open()
      defer: port.close()
      var stop: Atomic[bool]
      var redirectPort: Atomic[int]
      var first, second: Thread[PolicyFixture]
      createThread(first, servePolicyFixture, (addr port, addr stop, addr redirectPort))
      let firstPort = port.recv()
      createThread(second, servePolicyFixture, (addr port, addr stop, addr redirectPort))
      let secondPort = port.recv()
      redirectPort.store(secondPort)
      defer:
        stop.store(true)
        joinThread(first)
        joinThread(second)
      require firstPort > 0 and secondPort > 0
      let trusted = "http://127.0.0.1:" & $firstPort

      let previous = currentBackend
      let backend =
        when defined(macosx): backendApp.newDarwinBackend()
        elif defined(linux): backendApp.newLinuxBackend()
        else: backendApp.newWindowsBackend()
      backend.init(AppHandler(), AppOptions(name: "Nimi Page Policy",
                                            identifier: "com.nimi.test.policy"))
      currentBackend = backend
      defer:
        backend.shutdown()
        currentBackend = previous

      let destination = tempRoot / "download.bin"
      var navigationBlocked = false
      let win = newWindow(WindowOptions(url: trusted & "/page", session: smEphemeral,
        page: PageOptions(trustedOrigins: @[trusted],
          preload: "window.preloadedByNimi = true;",
          onNavigate: proc(request: PageNavigation): bool =
            if request.url.endsWith("/blocked"):
              navigationBlocked = true
              return false
            true,
          onDownload: proc(request: PageDownloadRequest): string =
            if request.url == trusted & "/attachment": destination else: "")))
      defer:
        if not win.isClosed(): win.destroy()

      proc getValue[T](js: string): T =
        let f = evalAsFuture[T](win, js)
        require pumpRunLoop(backend, proc(): bool = f.finished, 6000)
        f.read()

      require pumpRunLoop(backend, proc(): bool = win.ipcPageId.len > 0, 12000)
      check getValue[bool]("window.preloadedByNimi === true && typeof window.nimi.call === 'function'")
      check getValue[bool]("""
        new Promise(resolve => {
          const frame = document.createElement('iframe');
          frame.onload = () => resolve(typeof frame.contentWindow.nimi === 'undefined');
          frame.src = '/frame';
          document.body.append(frame);
        })
      """)
      win.loadURL(trusted & "/blocked")
      require pumpRunLoop(backend, proc(): bool = navigationBlocked)
      check getValue[string]("location.pathname") == "/page"

      win.loadURL(trusted & "/attachment")
      require pumpRunLoop(backend, proc(): bool =
        fileExists(destination) and readFile(destination) == "Nimi download fixture", 10000)

      win.loadURL(trusted & "/redirect")
      var onOutside = false
      let deadline = getMonoTime() + initDuration(seconds = 12)
      while not onOutside and getMonoTime() < deadline:
        let f = evalAsFuture[bool](win, "location.pathname === '/outside' && document.readyState === 'complete'")
        discard pumpRunLoop(backend, proc(): bool = f.finished, 3000)
        onOutside = f.finished and not f.failed and f.read()
      require onOutside
      check getValue[bool]("typeof window.nimi === 'undefined' && typeof window.preloadedByNimi === 'undefined'")
      discard getValue[bool]("(window.__nimi = {_event: () => window.receivedEvent = true}, true)")
      win.emitPage("secret-event", %*"host data")
      check getValue[bool]("typeof window.receivedEvent === 'undefined'")

      let inline = newWindow(WindowOptions(
        html: "<script>window.bridgeAtLoad = typeof window.nimi</script>",
        page: PageOptions(preload: "window.inlinePreload = true;",
          onNavigate: proc(request: PageNavigation): bool = request.url == "about:blank")))
      defer:
        if not inline.isClosed(): inline.destroy()
      require pumpRunLoop(backend, proc(): bool = inline.ipcPageId.len > 0, 12000)
      let inlineReady = evalAsFuture[bool](inline,
        "window.inlinePreload === true && window.bridgeAtLoad === 'object'")
      require pumpRunLoop(backend, proc(): bool = inlineReady.finished)
      check inlineReady.read()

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
        allowOldStreamToFinish.store(true)
        shutdownIpcPool()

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
              const position = 4.5;
              media.addEventListener('canplay', () => { media.currentTime = position; },
                                     {once: true});
              media.onseeked = () => {
                // WebKit can emit a seeked event for initial positioning at 0.
                if (Math.abs(media.currentTime - position) >= 0.05) return;
                clearTimeout(timeout);
                resolve({tag, duration: media.duration, position: media.currentTime});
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
        checkpoint playback["tag"].getStr()
        check abs(playback["duration"].getFloat() - 6) < 0.05
        check abs(playback["position"].getFloat() - 4.5) < 0.05

      let rejected = win.evalFuture("Promise.reject('')")
      require pumpRunLoop(backend, proc(): bool = rejected.finished)
      expect EvalError:
        discard rejected.read()

      let navigating = win.evalFuture(
        "new Promise(() => { window.evalStarted = true; })")
      let oldPageId = win.ipcPageId
      require oldPageId.len > 0
      let beforeNavigation = stoppedStreams.load()
      let started = win.evalFuture("""
        (async () => {
          await new Promise(entered => {
            window.nimi.stream("WebViewTest.stream", {
              args: ["old"],
              onChunk: () => { entered(); return new Promise(() => {}); }
            }).catch(() => {});
          });
          return window.evalStarted === true;
        })()
      """)
      require pumpRunLoop(backend, proc(): bool = started.finished)
      require started.read().getBool()
      win.loadURL("nimi://app/index.html?navigation")
      require pumpRunLoop(backend, proc(): bool = navigating.finished)
      check navigating.failed
      require pumpRunLoop(backend, proc(): bool =
        win.ipcPageId.len > 0 and win.ipcPageId != oldPageId and
        stoppedStreams.load() == beforeNavigation + 1)

      let stream = win.evalFuture("""
        (async () => {
          const chunks = [];
          let release;
          const hold = new Promise(resolve => { release = resolve; });
          let entered;
          const firstChunk = new Promise(resolve => { entered = resolve; });
          const done = window.nimi.stream("WebViewTest.stream", {
            args: ["new"],
            onChunk: async chunk => {
              chunks.push(chunk);
              if (chunks.length === 1) {
                entered();
                await hold;
              }
            }
          });
          await firstChunk;
          await new Promise(resolve => setTimeout(resolve, 100));
          await new Promise(resolve => { window.releaseNewChunk = resolve; });
          const whileWaiting = chunks.slice();
          release();
          return {whileWaiting, result: await done, chunks};
        })()
      """)
      let waiting = evalAsFuture[bool](win, """
        (async () => {
          while (!window.releaseNewChunk) await new Promise(resolve => setTimeout(resolve, 10));
          return true;
        })()
      """)
      require pumpRunLoop(backend, proc(): bool = waiting.finished)
      require waiting.read()
      allowOldStreamToFinish.store(true)
      require pumpRunLoop(backend, proc(): bool = oldStreamFinished.load())
      win.eval("window.releaseNewChunk()")
      require pumpRunLoop(backend, proc(): bool = stream.finished)
      let delivered = stream.read()
      check delivered["whileWaiting"] == %*["new1"]
      check delivered["chunks"] == %*["new1", "new2"]
      check delivered["result"].getStr() == "new"

      let abort = win.evalFuture("""
        (async () => {
          const controller = new AbortController();
          try {
            await window.nimi.stream("WebViewTest.stream", {
              args: ["abort"],
              signal: controller.signal,
              onChunk: () => {
                controller.abort();
                return new Promise(() => {});
              }
            });
            return "unexpected completion";
          } catch (e) {
            return e.message;
          }
        })()
      """)
      require pumpRunLoop(backend, proc(): bool =
        abort.finished and stoppedStreams.load() == beforeNavigation + 2)
      check abort.read().getStr() == "IPC call cancelled"

      let pending = win.evalFuture("new Promise(() => {})")
      win.close()
      require pumpRunLoop(backend, proc(): bool = pending.finished)
      check pending.failed
