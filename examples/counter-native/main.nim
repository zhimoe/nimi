## Counter in retained signal-driven native UI: no HTML, no webview.
## View runs once; signal updates only the text and reset button.
##
##   nim c -r --path:src examples/counter-native/main.nim

import std/os

import nimi
import nimi/ui

let page = styleOf(fill(), center(), gap(16))
let big  = styleOf(fontSize(56), bold())
let hint = styleOf(fontSize(12), textColor(ptTextMuted))

var countSig: Signal[int]

let content = uiView do ():
  let count = newSignal(0, "count")
  countSig = count
  shortcut("up", 0, proc() = count.update(proc(n: int): int = n + 1))
  shortcut("down", 0, proc() = count.update(proc(n: int): int = n - 1))

  column().style(page).children do ():
    text(count).style(big)
    row().style(gap(8)).children do ():
      button("-", key = "dec").onClick do ():
        count.update(proc(n: int): int = n - 1)
      button("Reset", key = "reset")
        .disabled(proc(): bool = count.get() == 0)
        .onClick do ():
          count.set(0)
      primaryButton("+", key = "inc").onClick do ():
        count.update(proc(n: int): int = n + 1)
    text("click, ↑/↓, or Tab + Enter").style(hint)

app.whenReady do ():
  let w = newWindow(WindowOptions(
    title: "Counter",
    width: 360,
    height: 260,
    content: content
  ))
  w.invalidate()
  if existsEnv("NIMI_SMOKE"):
    discard renderContent(content, 360, 260)
    for _ in 0 ..< 3:
      discard content.clickKey("inc")
    echo "counter after clicks: ", countSig.peek()
    let mode = getEnv("NIMI_SMOKE")
    if mode == "mouse":
      content.handleMouseDown(235, 158)
      content.handleMouseUp(235, 158)
      echo "counter after mouse: ", countSig.peek()
    if mode == "appkit":
      w.native.testClick(235, 158)
      echo "counter after appkit click: ", countSig.peek()
    if mode == "keys":
      content.handleKeyDown("up")
      content.handleKeyDown("up")
      content.handleKeyDown("down")
      discard renderContent(content, 360, 260)
      echo "counter after keys: ", countSig.peek()
    if mode == "appkitkey":
      w.native.testKey(126) # up
      w.native.testKey(126)
      w.native.testKey(125) # down
      discard renderContent(content, 360, 260)
      echo "counter after appkit keys: ", countSig.peek()
    if mode == "appkitfocus":
      w.native.testKey(48)
      w.native.testKey(48)
      w.native.testKey(48)
      w.native.testKey(36)
      discard renderContent(content, 360, 260)
      echo "counter after appkit focus: ", countSig.peek()
    if mode == "clipboard":
      let previous = clipboard.readText()
      clipboard.writeText("nimi clipboard test")
      echo "clipboard: ", clipboard.readText()
      clipboard.writeText(previous)
      app.quit()
    if mode in ["1", "check", "mouse", "appkit", "keys", "appkitkey",
                "appkitfocus", "clipboard"]:
      app.quit()
app.run()
