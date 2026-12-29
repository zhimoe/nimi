## @platforms: all
## Tests for opt-in live window automation protocol (`nimi/automation`).
## Run both normally (verifying zero-cost disabled default) and with
## `-d:nimiAutomation` (verifying real local socket transport).

import std/[json, os, tables, tempfiles, unittest]
when defined(nimiAutomation):
  import std/net
  when not defined(posix):
    import std/strutils

import nimi/automation
import nimi/core/window_base
import nimi/reactive
import nimi/ui

suite "automation protocol":
  test "ping and error handling":
    let pong = parseJson(handleAutomationCommand("""{"cmd":"ping"}"""))
    check pong["ok"].getBool()
    check pong["protocol"].getInt() == 1
    check pong["enabled"].getBool() == AutomationEnabled

    let badJson = parseJson(handleAutomationCommand("{not json"))
    check not badJson["ok"].getBool()

    let nonObj = parseJson(handleAutomationCommand("[1, 2, 3]"))
    check not nonObj["ok"].getBool()

    let unknown = parseJson(handleAutomationCommand("""{"cmd":"doesNotExist"}"""))
    check not unknown["ok"].getBool()

  test "windows, tree, and act against a native UI window":
    let clicks = newSignal(0)
    let content = uiView(proc() =
      column().children do ():
        text(proc(): string = "Clicks: " & $clicks.get())
        button("Press", key = "press").onClick do ():
          clicks.set(clicks.get() + 1)
    )
    discard content.renderContent(320, 240)

    const testWid = 999_001'u64
    let fakeWin = Window(
      id: testWid,
      options: WindowOptions(title: "AutoTest", width: 320, height: 240, content: content),
    )
    windows[testWid] = fakeWin
    defer:
      windows.del(testWid)
      content.dispose()

    let winsResp = parseJson(handleAutomationCommand("""{"cmd":"windows"}"""))
    check winsResp["ok"].getBool()
    var found = false
    for w in winsResp["windows"]:
      if uint64(w["id"].getBiggestInt()) == testWid:
        found = true
        check w["title"].getStr() == "AutoTest"
        check w["hasNativeUi"].getBool()
    check found

    let treeResp = parseJson(handleAutomationCommand(
      $(%*{"cmd": "tree", "windowId": testWid})))
    check treeResp["ok"].getBool()
    var btnId = 0'u32
    var btnGen = 0'u32
    for n in treeResp["tree"]["nodes"]:
      if n["key"].getStr() == "press":
        btnId = uint32(n["id"].getInt())
        btnGen = uint32(n["generation"].getInt())
    check btnId != 0'u32

    let actResp = parseJson(handleAutomationCommand(
      $(%*{"cmd": "act", "windowId": testWid, "nodeId": btnId,
           "generation": btnGen, "action": "click"})))
    check actResp["ok"].getBool()
    check actResp["dispatched"].getBool()
    check clicks.get() == 1

    # Stale generation must be rejected.
    let staleResp = parseJson(handleAutomationCommand(
      $(%*{"cmd": "act", "windowId": testWid, "nodeId": btnId,
           "generation": btnGen + 99, "action": "click"})))
    check staleResp["ok"].getBool()
    check not staleResp["dispatched"].getBool()
    check clicks.get() == 1

  when not defined(nimiAutomation):
    test "disabled in default builds and never creates socket":
      check not AutomationEnabled
      let dir = createTempDir("nimi-auto-off-", "")
      defer: removeDir(dir)
      let sockPath = dir / "should_not_exist.sock"
      check not startAutomation(sockPath)
      check not fileExists(sockPath)
      check automationEndpoint() == ""
      stopAutomation()
  else:
    test "live local transport round-trip when -d:nimiAutomation is enabled":
      check AutomationEnabled
      let dir = createTempDir("nimi-auto-on-", "")
      defer: removeDir(dir)
      let endpoint = dir / "auto.sock"
      check startAutomation(endpoint)
      defer: stopAutomation()
      when defined(posix):
        # Unix sockets are S_IFSOCK (not regular files), so verify via getFileInfo.
        check getFileInfo(endpoint).size >= 0
      else:
        check fileExists(endpoint)

      when defined(posix):
        let client = newSocket(Domain.AF_UNIX, SockType.SOCK_STREAM, Protocol.IPPROTO_IP)
        defer: client.close()
        client.connectUnix(endpoint)
        client.send("""{"cmd":"ping"}""" & "\n")
        let reply = parseJson(client.recvLine(timeout = 3000))
        check reply["ok"].getBool()
        check reply["enabled"].getBool()
      else:
        let parts = readFile(endpoint).strip().splitWhitespace()
        check parts.len == 2
        let hostPort = parts[0].split(':')
        let token = parts[1]
        let client = newSocket()
        defer: client.close()
        client.connect(hostPort[0], Port(parseInt(hostPort[1])))
        # Missing token must be rejected.
        client.send("""{"cmd":"ping"}""" & "\n")
        let unauth = parseJson(client.recvLine(timeout = 3000))
        check not unauth["ok"].getBool()
        # Valid token succeeds.
        client.send($(%*{"cmd": "ping", "token": token}) & "\n")
        let reply = parseJson(client.recvLine(timeout = 3000))
        check reply["ok"].getBool()
        check reply["enabled"].getBool()
