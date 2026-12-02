import std/[tables, unittest]

import nimi/core/[app, window]
import nimi/platform/[contract, loginargs]

suite "window options":
  test "consumeActivationClick reaches the platform backend":
    let oldBackend = currentBackend
    defer: currentBackend = oldBackend
    var captured: PlatformWindowOptions
    currentBackend = Backend(
      newWindow: proc(opts: PlatformWindowOptions,
                      h: WindowHandler): NativeWindow =
        captured = opts
        NativeWindow(id: h.windowId))

    let window = newWindow(WindowOptions(
      title: "Activation", consumeActivationClick: true))
    check captured.title == "Activation"
    check captured.consumeActivationClick
    window.fireClosed()

    let ordinary = newWindow(WindowOptions(title: "Ordinary"))
    check not captured.consumeActivationClick
    ordinary.fireClosed()

  test "closed windows ignore native mutator calls":
    let oldBackend = currentBackend
    defer: currentBackend = oldBackend
    var nativeCalls = 0
    currentBackend = Backend(
      newWindow: proc(opts: PlatformWindowOptions,
                      h: WindowHandler): NativeWindow =
        NativeWindow(
          id: h.windowId,
          focus: (proc() = inc nativeCalls),
          center: (proc() = inc nativeCalls),
          minimize: (proc() = inc nativeCalls),
          deminimize: (proc() = inc nativeCalls),
          zoom: (proc() = inc nativeCalls),
          toggleFullScreen: (proc() = inc nativeCalls),
          setSize: (proc(w, h: int) = inc nativeCalls),
          setPosition: (proc(x, y: int) = inc nativeCalls),
          setResizable: (proc(r: bool) = inc nativeCalls),
          setAlwaysOnTop: (proc(a: bool) = inc nativeCalls)))
    let w = newWindow(WindowOptions(title: "Guards"))
    w.fireClosed()
    w.focus()
    w.center()
    w.minimize()
    w.deminimize()
    w.zoom()
    w.toggleFullScreen()
    w.setSize(100, 100)
    w.setPosition(10, 10)
    w.setResizable(false)
    w.setAlwaysOnTop(true)
    check nativeCalls == 0

  test "newWindow registers window before backend creation for early callbacks":
    let oldBackend = currentBackend
    defer: currentBackend = oldBackend
    var earlyFound = false
    currentBackend = Backend(
      newWindow: proc(opts: PlatformWindowOptions,
                      h: WindowHandler): NativeWindow =
        earlyFound = windowById(h.windowId) != nil
        NativeWindow(id: h.windowId))
    let w = newWindow(WindowOptions(title: "Early"))
    check earlyFound
    w.fireClosed()
    windows.del(w.id)

  test "requestQuit checks open window onClose listeners":
    let oldBackend = currentBackend
    defer: currentBackend = oldBackend
    var quitCalled = false
    currentBackend = Backend(
      quit: proc() = quitCalled = true,
      newWindow: proc(opts: PlatformWindowOptions,
                      h: WindowHandler): NativeWindow =
        NativeWindow(id: h.windowId))
    let subject = App(quitOnLastWindowClosed: true)
    let w = newWindow(WindowOptions(title: "Dirty"))
    var allowClose = false
    w.onClose(proc(e: var CloseEvent) =
      if not allowClose:
        e.prevented = true)
    check not subject.requestQuit()
    check not quitCalled
    allowClose = true
    check subject.requestQuit()
    check quitCalled
    w.fireClosed()
    windows.del(w.id)

suite "login launch marker":
  test "recognizes the marker as a whole argument":
    check hasOpenedAtLoginArg(["app", openedAtLoginArg])
    check not hasOpenedAtLoginArg(["app"])
    check not hasOpenedAtLoginArg(["app", openedAtLoginArg & "=1"])
    check not hasOpenedAtLoginArg([openedAtLoginArg & "-extra"])

  test "the app delegates login-item calls to the backend":
    let oldBackend = currentBackend
    defer: currentBackend = oldBackend
    var enabled = false
    currentBackend = Backend(
      setOpenAtLogin: proc(value: bool) = enabled = value,
      openAtLogin: proc(): bool = true,
      wasOpenedAtLogin: proc(): bool = true)
    let subject = App()
    subject.setOpenAtLogin(true)
    check enabled
    check subject.openAtLogin()
    check subject.wasOpenedAtLogin()
