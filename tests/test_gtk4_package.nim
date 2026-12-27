import std/[strutils, unittest]
import nimi/cli/[build_linux, config]

suite "Linux package dependencies":
  test "GTK4 native applications can omit WebKit":
    let deps = linuxDependencies(Config(linuxNativeOnly: true))
    check "libgtk-4-1 (>= 4.14)" in deps
    check "libgtk-3" notin deps and "webkit" notin deps
  test "WebKitGTK 6 and soup 3 ship by default":
    let deps = linuxDependencies(Config())
    check "libwebkitgtk-6.0-4" in deps and "libsoup-3.0-0" in deps
    check "libwebkit2gtk" notin deps
  test "CPU-only packages omit the Vulkan loader":
    check "libvulkan1" in linuxDependencies(Config())
    check "libvulkan1" notin linuxDependencies(Config(nimFlags: @["-d:nimiCpuOnly"]))
