import std/[os, strutils, tempfiles, unittest]

import nimi/core/screen
import nimi/core/theme
import nimi/core/menu
import nimi/core/shortcut
import nimi/core/cookie
import nimi/core/watch
import nimi/platform/[bridge, contract, desktopdata, pagepolicy]
import nimi/scene/scene

var displayChanged: proc() {.closure.}
var themeChanged: proc() {.closure.}

suite "desktop file and permission policy":
  test "file launches accept existing local files and reject remote file URLs":
    let directory = createTempDir("nimi-launch-files-", "")
    defer: removeDir(directory)
    let filename = "File With Spaces.nimidoc"
    let path = directory / filename
    writeFile(path, "document")
    check launchFiles(["--nimi-open-file", filename, path, "missing.nimidoc",
      "file://remote.example/Test.nimidoc"], directory) == @[path]
    when not defined(windows):
      check filePathFromUri(localFileUri(path)) == path

  test "permission handlers run only for supported permissions on trusted origins":
    var observed: seq[PagePermissionRequest]
    let options = PageOptions(trustedOrigins: @["https://example.com:443"],
      onPermission: proc(request: PagePermissionRequest): bool =
        observed.add request
        request.kinds == {ppCamera})
    let policy = pageTrust(PlatformWindowOptions(page: options))
    let camera = PagePermissionRequest(origin: "https://example.com/some-page", kinds: {ppCamera})
    check options.allowsPermission(policy, "https://example.com", camera)
    check observed[0].origin == "https://example.com"
    check not options.allowsPermission(policy, "https://example.com.evil", camera)
    check not options.allowsPermission(policy, "https://example.com", PagePermissionRequest(
      origin: "https://example.com:444", kinds: {ppCamera}))
    check not options.allowsPermission(policy, "https://example.com", PagePermissionRequest(
      origin: "https://example.com", kinds: {ppOther}))
    check observed.len == 1
    expect BackendError:
      discard pageTrust(PlatformWindowOptions(page: PageOptions(trustedOrigins: @["https://example.com/path"])))

  test "about:blank is trusted only for inline HTML windows":
    let urlPolicy = pageTrust(PlatformWindowOptions(
      url: "https://example.com/app",
      page: PageOptions(trustedOrigins: @["https://example.com"])))
    check not urlPolicy.allowBlank
    check urlPolicy.trusts("https://example.com/app")
    check not urlPolicy.trusts("about:blank")
    check "about:" notin urlPolicy.guardPageScript("ok()")

    let schemePolicy = pageTrust(PlatformWindowOptions(
      url: "nimi://app/index.html", scheme: "nimi", fileRoot: "/tmp"))
    check not schemePolicy.allowBlank
    check schemePolicy.trusts("nimi://app/index.html")
    check not schemePolicy.trusts("about:blank")

    let inlinePolicy = pageTrust(PlatformWindowOptions(html: "<p>inline</p>"))
    check inlinePolicy.allowBlank
    check inlinePolicy.trusts("about:blank")
    check "about:" in inlinePolicy.guardPageScript("ok()")

proc fakeBackend(): Backend =
  result = Backend(name: "fake")
  result.screens = proc(): seq[PlatformDisplay] =
    @[
      PlatformDisplay(
        id: "0", name: "Built-in", x: 0, y: 0, width: 1440, height: 900,
        workX: 0, workY: 25, workWidth: 1440, workHeight: 850,
        scale: 2.0, primary: true),
      PlatformDisplay(
        id: "1", name: "External", x: 1440, y: 0, width: 1920, height: 1080,
        workX: 1440, workY: 0, workWidth: 1920, workHeight: 1080,
        scale: 1.0, primary: false),
    ]
  result.cursorPosition = proc(): PlatformPoint = PlatformPoint(x: 120, y: 80)
  result.themeInfo = proc(): PlatformTheme =
    PlatformTheme(dark: true, accentR: 0.25, accentG: 0.5, accentB: 0.75)
  result.onDisplayChanged = proc(cb: proc()) = displayChanged = cb
  result.onThemeChanged = proc(cb: proc()) = themeChanged = cb

suite "desktop":
  test "screens and primary display":
    currentBackend = fakeBackend()
    let all = screens()
    check all.len == 2
    check all[0].name == "Built-in"
    check all[0].scale == 2.0
    check all[1].primary == false
    let primary = primaryDisplay()
    check primary.name == "Built-in"
    check primary.workHeight == 850
    let cursor = cursorPosition()
    check cursor.x == 120
    check cursor.y == 80

  test "theme snapshot":
    currentBackend = fakeBackend()
    let t = themeInfo()
    check t.dark
    check t.accent.r == 0.25
    check t.accent.g == 0.5
    check t.accent.b == 0.75
    check isDark()

  test "global shortcut delegates":
    var registered = ""
    var unregistered = ""
    let b = fakeBackend()
    b.registerShortcut = proc(accel: string, fn: proc()): bool =
      registered = accel
      true
    b.unregisterShortcut = proc(accel: string): bool =
      unregistered = accel
      true
    currentBackend = b
    check registerGlobalShortcut("ctrl+alt+n", proc() = discard)
    check registered == "ctrl+alt+n"
    check unregisterGlobalShortcut("ctrl+alt+n")
    check unregistered == "ctrl+alt+n"

  test "file watcher delegates events":
    var platformHandler: proc(e: PlatformFileEvent) {.closure.}
    let b = fakeBackend()
    b.watchFiles = proc(path: string,
                        h: proc(e: PlatformFileEvent)): NativeFileWatcher =
      platformHandler = h
      NativeFileWatcher(id: 1)
    currentBackend = b
    var gotPath = ""
    var gotKind = feModified
    let watcher = watch("/tmp/watch-test", proc(e: FileEvent) =
      gotPath = e.path
      gotKind = e.kind)
    check watcher != nil
    check platformHandler != nil
    platformHandler(PlatformFileEvent(path: "/tmp/watch-test/a.txt",
                                     kind: pfeCreated))
    check gotPath == "/tmp/watch-test/a.txt"
    check gotKind == feCreated
    watcher.close()

  test "cookie delegates":
    let b = fakeBackend()
    b.getCookies = proc(cb: proc(cookies: seq[PlatformCookie])) =
      cb(@[PlatformCookie(name: "sid", value: "abc", domain: "example.com",
                          path: "/", secure: true, httpOnly: true)])
    b.clearCookies = proc(cb: proc()) =
      cb()
    currentBackend = b
    var got: seq[Cookie]
    var cleared = false
    cookies(proc(list: seq[Cookie]) = got = list)
    check got.len == 1
    check got[0].name == "sid"
    check got[0].secure
    clearCookies(proc() = cleared = true)
    check cleared

  test "display and theme listeners":
    currentBackend = fakeBackend()
    var screenHits = 0
    var themeHits = 0
    onScreensChanged(proc() = inc screenHits)
    onThemeChanged(proc() = inc themeHits)
    check displayChanged != nil
    check themeChanged != nil
    displayChanged()
    themeChanged()
    check screenHits == 1
    check themeHits == 1

suite "menu state":
  test "find, enable and check items":
    let item = checkItem("Always on Top", false)
    let m = newMenu(@[
      submenu("Window", @[item, menuItem("Center")]),
    ])
    check findItem(m, "Always on Top") == item
    check setChecked(m, "Always on Top", true)
    check item.checked
    check setEnabled(m, "Center", false)
    check not findItem(m, "Center").enabled
    check not setEnabled(m, "missing", false)
