## Platform-independent pieces of `nimi build` for Windows: ICO wrapping and
## the embedded manifest. The actual windres link is exercised by Windows CI.
import std/[base64, os, strutils, tempfiles, unittest]
import nimi/cli
import nimi/cli/dev

const onePixelPng =
  "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

proc le32(value: int): string =
  result.add char(value and 0xff)
  result.add char((value shr 8) and 0xff)
  result.add char((value shr 16) and 0xff)
  result.add char((value shr 24) and 0xff)

suite "Windows packaging":
  test "installer directives and document associations are separate lines":
    let script = innoSetupScript("Nimi Test", "nimi-test", "test.nimi", "1.2.3",
      @[FileType(extension: "nimidoc", mime: "application/vnd.nimi.document",
                 name: "Nimi Document")], webView2 = true, arch = "arm64")
    for line in ["AppName=Nimi Test", "AppVersion=1.2.3",
                 "DefaultDirName={localappdata}\\Programs\\nimi-test",
                 "OutputBaseFilename=nimi-test-setup-1.2.3",
                 "Compression=lzma2/ultra64", "ArchitecturesAllowed=arm64",
                 "ChangesAssociations=yes"]:
      check line in script.splitLines()
    check "OpenWithProgids\"; ValueType: string; ValueName: \"test.nimi.nimidoc\"" in script
    check "\"\"\"{app}\\nimi-test.exe\"\" --nimi-open-file \"\"%1\"\"\"" in script
    check "Get-AuthenticodeSignature" in script
    check "PrepareToInstall" notin innoSetupScript("App", "app", "app", "1.0.0")

  test "PNG icon is wrapped in a single-entry ICO":
    let png = decode(onePixelPng)
    let ico = pngToIco(png)
    check ico.len == png.len + 22
    check ico[0 ..< 6] == "\x00\x00\x01\x00\x01\x00"
    check ico[6 ..< 10] == "\x01\x01\x00\x00"
    check ico[10 ..< 14] == "\x01\x00\x20\x00"
    check ico[14 ..< 18] == le32(png.len)
    check ico[18 ..< 22] == le32(22)
    check ico[22 .. ^1] == png

  test "invalid and oversized PNG icons are rejected":
    expect CatchableError:
      discard pngToIco("not a png")
    let oversized = "\x89PNG\r\n\x1a\n" & "\x00\x00\x00\rIHDR" &
      "\x00\x00\x02\x00" & "\x00\x00\x02\x00"
    expect CatchableError:
      discard pngToIco(oversized)

  test "manifest requests asInvoker and per-monitor DPI":
    let manifest = windowsManifest("My & App", "com.example.app", "1.2")
    check "asInvoker" in manifest
    check "PerMonitorV2" in manifest
    check "com.example.app" in manifest
    check "1.2.0.0" in manifest
    check "My &amp; App" in manifest

  test "dev watcher ignores VCS, build, and vendor directories":
    check shouldIgnoreDevPath(".git/HEAD")
    check shouldIgnoreDevPath("sub/.nimi/cache.nim")
    check shouldIgnoreDevPath("node_modules/pkg/index.nim")
    check shouldIgnoreDevPath("dist/out.nim")
    check shouldIgnoreDevPath("target/debug/main.nim")
    check shouldIgnoreDevPath("mygo/ui/view.nim")
    check not shouldIgnoreDevPath("src/main.nim")
    check not shouldIgnoreDevPath("nimi.json")

  test "compileWindowsRc builds a .res payload when zig or windres is installed":
    if findExe("zig").len == 0 and findExe("windres").len == 0:
      when defined(windows):
        fail()
      else:
        skip()
    else:
      let dir = createTempDir("nimi-winres-test-", "")
      defer: removeDir(dir)
      let manifestPath = dir / "app.manifest"
      let rcPath = dir / "app.rc"
      let resPath = dir / "app.res"
      writeFile(manifestPath, windowsManifest("Test", "com.nimi.test", "1.0.0"))
      writeFile(rcPath, "1 24 \"" & manifestPath.replace('\\', '/') & "\"\n")
      check compileWindowsRc(rcPath, resPath, preferZig = true)
      check fileExists(resPath)
      check getFileSize(resPath) > 32
