## Native widgets in retained signal UI: checkbox, switch, slider, progress,
## divider, Image, and ScrollView.
##
##   nim c -r --path:src examples/widgets-native/main.nim
##   NIMI_SMOKE=image nim c -r --path:src examples/widgets-native/main.nim
##   NIMI_SMOKE=scroll nim c -r --path:src examples/widgets-native/main.nim

import std/[os, tables]

import nimi
import nimi/ui
when defined(macosx):
  import nimi/render/cg
elif defined(linux):
  import nimi/render/cairo

proc iconPath(): string =
  let cwd = getCurrentDir()
  let srcDir = parentDir(currentSourcePath())
  for candidate in [cwd / "examples" / "notes" / "resources" / "icon.png",
                    cwd / "notes" / "resources" / "icon.png",
                    parentDir(srcDir) / "notes" / "resources" / "icon.png"]:
    if fileExists(candidate):
      return candidate
  result = ""

let
  pageStyle   = styleOf(fill(), padding(20, 20), gap(10))
  titleStyle  = styleOf(fontSize(24), bold())
  sectionHead = styleOf(fontSize(16), bold())
  mutedStyle  = styleOf(fontSize(12), textColor(ptTextMuted))
  imgPath     = iconPath()

app.name = "Nimi Widgets"
app.version = "0.1.0"

proc writePng(scene: Scene, path: string): bool =
  when defined(macosx) or defined(linux):
    renderSceneToPng(scene, path)
  else:
    discard scene
    discard path
    false

proc runSmoke(content: Content, mode: string) =
  let width = 640.0'f32
  let height = 760.0'f32
  case mode
  of "image":
    let scene = renderContent(content, width, height)
    let ok = writePng(scene, getTempDir() / "nimi_image_widget.png")
    echo "image path: ", imgPath
    echo "png written: ", ok
  of "scroll":
    discard renderContent(content, width, height)
    echo "scroll hits: ", content.engine.hits.len
    if content.engine.scrollRegions.len > 0:
      let r = content.engine.scrollRegions[0]
      echo "content height: ", int(r.contentH), " viewport: ", int(r.rect.h)
      content.handleScroll(r.rect.x + 10, r.rect.y + 10, 120)
      discard renderContent(content, width, height)
      echo "offset: ", int(content.engine.scrollOffsets.getOrDefault("list", 0))
  else:
    let scene = renderContent(content, width, height)
    let ok = writePng(scene, getTempDir() / "nimi_widgets.png")
    echo "png written: ", ok
  app.quit()

app.whenReady do ():
  let content = uiView do ():
    let remember = newSignal(false, "remember")
    let dark     = newSignal(false, "dark")
    let volume   = newSignal(0.35'f32, "volume")
    let message  = newSignal("click a row or scroll", "message")

    column().style(pageStyle).children do ():
      text("Native widgets").style(titleStyle)
      text("Checkbox / switch / slider / progress / divider / Image / ScrollView").style(mutedStyle)
      divider()
      checkbox(remember, "Remember me", key = "remember")
      switch(dark, "Dark mode", key = "dark")
      slider(volume, minValue = 0, maxValue = 1, key = "volume")
      progress(volume, maxValue = 1)
      text(proc(): string = "volume: " & $int(volume.get() * 100) & "%").style(mutedStyle)
      divider()
      row().style(gap(14)).children do ():
        image(imgPath, 96, 96)
        column().style(gap(4)).children do ():
          text("Image").style(sectionHead)
          text("PNG decoded by ImageIO and drawn into the scene.").style(mutedStyle)
          text(extractFilename(imgPath)).style(fontSize(11), textColor(ptTextMuted))
      divider()
      text("ScrollView").style(sectionHead)
      text("Mouse wheel or trackpad scrolls the clipped list.").style(mutedStyle)
      scrollView("list", height = 190).style(width(480)).children do ():
        for i in 0 ..< 40:
          let idx = i
          button("Row " & $idx, key = "row" & $idx).onClick do ():
            message.set("clicked row " & $idx)
      text(message).style(fontSize(12))

  let w = newWindow(WindowOptions(
    title: "Widgets",
    width: 640,
    height: 760,
    content: content
  ))
  w.invalidate()
  if existsEnv("NIMI_SMOKE"):
    runSmoke(content, getEnv("NIMI_SMOKE"))
app.run()
