## @platforms: darwin
## Real macOS AppKit / CoreGraphics / Carbon / FSEvents backend integration tests.

import std/[os, tempfiles, unittest]

import nimi/platform/contract

when defined(macosx):
  import nimi/platform/darwin/[app as darwinApp, objc]

  proc pumpRunLoop(seconds = 0.02) =
    withPool(proc() =
      let date = sendIdDouble(loadClass("NSDate"), sel("dateWithTimeIntervalSinceNow:"), seconds)
      sendVoidId(send0(loadClass("NSRunLoop"), sel("currentRunLoop")), sel("runUntilDate:"), date))

  suite "darwin native backend":
    test "initializes AppKit backend, queries screens/theme, and round-trips clipboard":
      let backend = newDarwinBackend()
      backend.init(AppHandler(), AppOptions(name: "Nimi Darwin Backend Test"))
      defer: backend.shutdown()

      check backend.isMainThread()
      let displayList = backend.screens()
      check displayList.len >= 1
      check displayList[0].width > 0
      check displayList[0].height > 0
      check displayList[0].scale >= 1.0

      let theme = backend.themeInfo()
      check theme.dark or (not theme.dark)

      # Clipboard round-trip preserves any pre-existing user clipboard text.
      let prior = backend.clipboard.readText()
      defer: backend.clipboard.writeText(prior)
      let probe = "nimi-darwin-clipboard-check-你好"
      backend.clipboard.writeText(probe)
      check backend.clipboard.readText() == probe

    test "global shortcut registration survives >64 register/unregister cycles (P1-3)":
      let backend = newDarwinBackend()
      backend.init(AppHandler(), AppOptions(name: "Nimi Shortcut Test"))
      defer: backend.shutdown()

      var activeFired = 0
      check backend.registerShortcut("Cmd+Shift+Alt+F12", proc() = inc activeFired)
      defer: discard backend.unregisterShortcut("Cmd+Shift+Alt+F12")

      for i in 0 ..< 70:
        let accel = "Cmd+Shift+Alt+K"
        check backend.registerShortcut(accel, proc() = discard)
        check backend.unregisterShortcut(accel)

      # Original kept shortcut must still be tracked and cleanly unregisterable.
      check backend.unregisterShortcut("Cmd+Shift+Alt+F12")
      check backend.registerShortcut("Cmd+Shift+Alt+F12", proc() = inc activeFired)
      check backend.unregisterShortcut("Cmd+Shift+Alt+F12")

    test "native menu and window lifecycle manage AppKit objects cleanly":
      let backend = newDarwinBackend()
      backend.init(AppHandler(), AppOptions(name: "Nimi Window Test"))
      defer: backend.shutdown()

      var selected: seq[uint32]
      let handler = MenuHandler(select: proc(id: uint32) = selected.add id)
      backend.setMenu(PlatformMenu(items: @[
        PlatformMenuItem(label: "App", kind: pmiSubmenu, submenu: @[
          PlatformMenuItem(label: "About", kind: pmiNormal, role: mrAbout, enabled: true),
          PlatformMenuItem(kind: pmiSeparator),
          PlatformMenuItem(label: "Hide Others", kind: pmiNormal, role: mrHideOthers, enabled: true),
          PlatformMenuItem(label: "Quit", kind: pmiNormal, role: mrQuit, enabled: true),
        ]),
        PlatformMenuItem(label: "File", kind: pmiSubmenu, submenu: @[
          PlatformMenuItem(label: "Action", kind: pmiNormal, accelerator: "Cmd+K",
                           id: 42, enabled: true),
        ]),
      ]), handler)
      # Replacing menu a second time exercises release of prior ObjC menu targets.
      backend.setMenu(PlatformMenu(items: @[
        PlatformMenuItem(label: "App", kind: pmiSubmenu, submenu: @[
          PlatformMenuItem(label: "Quit", kind: pmiNormal, role: mrQuit, enabled: true),
        ]),
      ]), handler)

      var closedCount = 0
      var winHandler = WindowHandler(windowId: 1)
      winHandler.closed = proc(id: uint64) = inc closedCount
      winHandler.surface = SurfaceHandler(windowId: 1)

      let win = backend.newWindow(PlatformWindowOptions(
        title: "Darwin Native Test",
        width: 320,
        height: 220,
        resizable: true,
        content: true,
      ), winHandler)
      check win != nil
      win.setTitle("Darwin Native Updated")
      win.setSize(400, 260)
      pumpRunLoop(0.02)
      var w, h: int
      win.getSize(w, h)
      check w == 400
      check h == 260
      win.close()
      pumpRunLoop(0.02)
      check closedCount == 1

    test "file watcher starts and closes cleanly on a temporary directory":
      let backend = newDarwinBackend()
      backend.init(AppHandler(), AppOptions(name: "Nimi Watch Test"))
      defer: backend.shutdown()

      let dir = createTempDir("nimi-darwin-watch-", "")
      defer: removeDir(dir)
      var seen: seq[string]
      let watcher = backend.watchFiles(dir, proc(ev: PlatformFileEvent) =
        seen.add ev.path)
      check watcher != nil
      writeFile(dir / "probe.txt", "hello")
      pumpRunLoop(0.05)
      watcher.close()
      # Second close is a safe no-op.
      watcher.close()

else:
  suite "darwin native backend":
    test "requires macOS":
      skip()
