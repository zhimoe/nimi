import std/[strutils, unittest]
import nimi/cli/[build_linux, config]

suite "Linux package dependencies":
  test "GTK4 native opt-in does not pull GTK3 or WebKit":
    let deps = linuxDependencies(Config(nimFlags: @["-d:nimiGtk4"]))
    check "libgtk-4-1 (>= 4.14)" in deps
    check "libgtk-3" notin deps
    check "webkit" notin deps
  test "existing projects retain the default GTK3 stack":
    let deps = linuxDependencies(Config())
    check "libgtk-3" in deps
    check "libwebkit2gtk-4.1-0" in deps
