## `nimi init`: scaffold a new WebView or native UI Nimi application.

import std/[json, os]

import ./config

proc runInit*(dir: string, native: bool) =
  let root = absolutePath(dir)
  var nonEmpty = false
  if dirExists(root):
    for _ in walkDir(root):
      nonEmpty = true
      break
  if nonEmpty:
    raise fail("directory is not empty: " & root)
  createDir(root / "src")
  createDir(root / "resources")
  let name = "My App"
  let config = %*{
    "name": name,
    "slug": "my-app",
    "identifier": "com.example.my-app",
    "version": "0.1.0",
    "main": "src/main.nim",
    "bindings": "frontend/nimi.ts"
  }
  if native:
    config["windows"] = %*{"webView2": false}
  writeFile(root / "nimi.json", config.pretty() & "\n")
  if native:
    writeFile(root / "src" / "main.nim", """import nimi
import nimi/ui

let page = styleOf(fill(), padding(24, 24), gap(12))
let head = styleOf(fontSize(18), bold())

let content = uiView do ():
  let count = newSignal(0, "count")
  column().style(page).children do ():
    text("Hello from Nimi Native UI").style(head)
    text(proc(): string = "Count: " & $count.get())
    primaryButton("Increment").onClick do ():
      count.update(proc(n: int): int = n + 1)

app.whenReady do ():
  discard newWindow(WindowOptions(
    title: "My App",
    width: 480,
    height: 320,
    content: content
  ))
app.run()
""")
  else:
    writeFile(root / "src" / "main.nim", """import nimi

type
  Greeter = ref object

proc greet(self: Greeter, name: string): string =
  "Hello " & name & "!"

let greeter = Greeter()
bindService(greeter, greet)

const page = "<!doctype html><html><body><h1>Hello Nimi</h1><p id='out'>...</p><script>window.nimi.call('Greeter.greet', 'world').then(function(t){document.getElementById('out').textContent=t})</script></body></html>"

app.whenReady(proc() =
  discard newWindow(WindowOptions(html: page))
)
app.run()
""")
  echo "Created " & root
  echo "Next: nimi dev " & dir
