import std/[strutils, unittest]
import nimi/cli/[build_linux, config]

suite "Linux package dependencies":
  test "GTK4 native opt-in does not pull GTK3 or WebKit":
    let cfg = Config(nimFlags: @["-d:nimiGtk4"])
    let deps = linuxDependencies(cfg)
    let recs = linuxRecommends(cfg)
    check "libgtk-4-1 (>= 4.14)" in deps
    check "libgtk-3" notin deps
    check "webkit" notin deps
    check "libwebkitgtk-6.0-4" in recs
    check "libsoup-3.0-0" in recs
  test "existing projects retain the default GTK3 stack":
    let deps = linuxDependencies(Config())
    check "libgtk-3" in deps
    check "libwebkit2gtk-4.1-0" in deps
  test "GPU applications require the Vulkan loader only when enabled":
    check "libvulkan1" in linuxDependencies(Config(nimFlags: @["-d:nimiGtk4", "--define:nimiGpu"]))
    check "libvulkan1" notin linuxDependencies(Config(nimFlags: @["-d:nimiGtk4"]))
