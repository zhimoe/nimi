## `nimi doctor`: compiler, SDK, and runtime shared-library diagnostics.

import std/[osproc, strutils]
when defined(linux):
  import std/[dynlib, os]

import ../version

when defined(linux):
  proc haveLib(names: openArray[string]): bool =
    for name in names:
      if loadLib(name) != nil:
        return true

proc runDoctor*(gtk4 = false) =
  echo "nimi " & NimiVersion
  when defined(linux):
    let commands = ["nim --version", "cc --version"]
  elif defined(windows):
    let commands = ["nim --version", "gcc --version"]
  else:
    let commands = ["nim --version", "clang --version",
                    "xcrun --show-sdk-version", "zig version"]
  for cmd in commands:
    let (output, code) = execCmdEx(cmd)
    if code == 0:
      echo "\n$ " & cmd & "\n" & output.splitLines()[0]
    else:
      echo "\n$ " & cmd & "\n  not available"
  when defined(linux):
    proc status(label: string, names: openArray[string]) =
      echo label & ": " & (if haveLib(names): "available" else: "missing")
    if gtk4:
      let lib = loadLib("libgtk-4.so.1")
      if lib == nil:
        echo "gtk4: missing (requires GTK >= 4.14)"
      else:
        let check = cast[proc(major, minor, micro: cuint): cstring {.cdecl.}](
          symAddr(lib, "gtk_check_version"))
        if check == nil:
          echo "gtk4: missing gtk_check_version"
        else:
          let err = check(4, 14, 0)
          echo "gtk4: " & (if err == nil: "available" else: $err)
      status("libsoup 3 (web)", ["libsoup-3.0.so.0"])
      status("WebKitGTK 6 (web)", ["libwebkitgtk-6.0.so.4"])
      status("vulkan (gpu)", ["libvulkan.so.1", "libvulkan.so"])
    else:
      status("gtk3", ["libgtk-3.so.0", "libgtk-3.so"])
      status("webkitgtk", ["libwebkit2gtk-4.1.so.0", "libwebkit2gtk-4.0.so.37"])
    status("libnotify", ["libnotify.so.4", "libnotify.so"])
    status("gstreamer", ["libgstreamer-1.0.so.0", "libgstreamer-1.0.so"])
    status("x11", ["libX11.so.6", "libX11.so"])
    echo "display: " & (
      if getEnv("DISPLAY").len > 0: "X11 " & getEnv("DISPLAY")
      elif getEnv("WAYLAND_DISPLAY").len > 0: "Wayland " & getEnv("WAYLAND_DISPLAY")
      else: "missing (set DISPLAY/WAYLAND_DISPLAY or use xvfb-run)")
