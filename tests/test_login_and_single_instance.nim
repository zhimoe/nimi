import std/[monotimes, os, osproc, strutils, tempfiles, times, unittest]

import nimi
import nimi/platform/[loginargs, singleinstance]
import nimi/platform/linux/login as linuxLoginHelpers
import nimi/platform/windows/login as winLoginHelpers

let cliParams = commandLineParams()
if cliParams.len >= 2 and cliParams[0] == "--nimi-child-single-instance":
  let key = cliParams[1]
  let isPrimary = app.requestSingleInstanceLock(
    key = key,
    argsOverride = @["--from-secondary", "nimi-test://open/item-99"],
    useArgsOverride = true)
  quit(if isPrimary: 2 else: 0)

suite "cross-platform login items and capabilities":
  test "Linux XDG autostart formatting, quoting, and GNOME/KDE disable detection":
    check linuxLoginHelpers.desktopEntrySafeId("com.example.My App!") ==
      "com.example.My-App"
    let entry = linuxLoginHelpers.autostartDesktopEntry(
      "My App", "/opt/my app/bin", openedAtLoginArg)
    check "[Desktop Entry]" in entry
    check "Name=My App" in entry
    check "Exec=\"/opt/my app/bin\" " & openedAtLoginArg in entry
    check "X-GNOME-Autostart-enabled=true" in entry
    check linuxLoginHelpers.isAutostartEnabledContent(entry)
    check not linuxLoginHelpers.isAutostartEnabledContent(entry & "Hidden=true\n")
    check not linuxLoginHelpers.isAutostartEnabledContent(
      entry.replace("X-GNOME-Autostart-enabled=true",
                    "X-GNOME-Autostart-enabled=false"))

    let cfgDir = createTempDir("nimi-xdg-autostart-", "")
    defer: removeDir(cfgDir)
    let path = linuxLoginHelpers.autostartFilePath("com.nimi.unit", cfgDir)
    createDir(path.parentDir)
    writeFile(path, entry)
    check linuxLoginHelpers.openAtLogin("com.nimi.unit", cfgDir)
    linuxLoginHelpers.setOpenAtLogin(false, "com.nimi.unit", "Unit", cfgDir)
    check not linuxLoginHelpers.openAtLogin("com.nimi.unit", cfgDir)

    when defined(linux):
      linuxLoginHelpers.setOpenAtLogin(true, "com.nimi.unit", "Unit", cfgDir)
      check linuxLoginHelpers.openAtLogin("com.nimi.unit", cfgDir)
      linuxLoginHelpers.setOpenAtLogin(false, "com.nimi.unit", "Unit", cfgDir)
      check not linuxLoginHelpers.openAtLogin("com.nimi.unit", cfgDir)

  test "Windows Run command formatting and Task Manager StartupApproved bits":
    let cmd = winLoginHelpers.windowsLoginCommand(
      "C:\\Program Files\\Nimi\\app.exe", openedAtLoginArg)
    check cmd == "\"C:\\Program Files\\Nimi\\app.exe\" " & openedAtLoginArg
    check winLoginHelpers.isStartupApprovedBytes([])
    check winLoginHelpers.isStartupApprovedBytes([0x02'u8, 0x00'u8])
    check not winLoginHelpers.isStartupApprovedBytes([0x03'u8, 0x00'u8])

    when defined(windows):
      let testId = "com.nimi.test.login." & $getCurrentProcessId()
      defer:
        try: winLoginHelpers.setOpenAtLogin(false, testId)
        except CatchableError: discard
      check not winLoginHelpers.openAtLogin(testId)
      winLoginHelpers.setOpenAtLogin(true, testId)
      check winLoginHelpers.openAtLogin(testId)
      winLoginHelpers.setOpenAtLogin(false, testId)
      check not winLoginHelpers.openAtLogin(testId)

suite "cross-platform single-instance lock and forwarding":
  test "payload round-trip and deterministic hash":
    let h1 = instanceHash("com.nimi.demo")
    check h1.len == 12
    check h1 == instanceHash("com.nimi.demo")
    check h1 != instanceHash("com.nimi.other")

    let encoded = encodeInstancePayload(["--a", "nimi://x"], "/tmp/work")
    let (ok, decoded) = decodeInstancePayload(encoded)
    check ok
    check decoded.args == @["--a", "nimi://x"]
    check decoded.workingDir == "/tmp/work"

  test "primary acquires lock and receives secondary args and deep links":
    let uniqueKey = "com.nimi.single.test." & $getCurrentProcessId() & "." &
                    $getMonoTime().ticks
    var gotSecondArgs: seq[string]
    var gotWorkingDir = ""
    var gotOpenUrls: seq[string]

    let testApp = App(name: "SingleTest", identifier: uniqueKey)
    testApp.onSecondInstance(proc(args: seq[string], wd: string) =
      gotSecondArgs = args
      gotWorkingDir = wd)
    testApp.onOpenURL(proc(url: string) =
      gotOpenUrls.add url)

    check testApp.requestSingleInstanceLock(key = uniqueKey)
    defer: testApp.releaseSingleInstanceLock()

    # Re-requesting in the same primary process is idempotent.
    check testApp.requestSingleInstanceLock(key = uniqueKey)

    let selfExe = getAppFilename()
    let child = startProcess(selfExe,
      args = @["--nimi-child-single-instance", uniqueKey],
      options = {poStdErrToStdOut})
    let exitCode = waitForExit(child)
    close(child)
    check exitCode == 0

    let deadline = getMonoTime() + initDuration(seconds = 3)
    while gotSecondArgs.len == 0 and getMonoTime() < deadline:
      drainMain()
      testApp.pollSingleInstance()
      sleep(10)

    check gotSecondArgs == @["--from-secondary", "nimi-test://open/item-99"]
    check gotWorkingDir.len > 0
    check gotOpenUrls == @["nimi-test://open/item-99"]

    # After releasing the lock, another acquisition succeeds cleanly.
    testApp.releaseSingleInstanceLock()
    check testApp.requestSingleInstanceLock(key = uniqueKey)
