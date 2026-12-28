## @platforms: all
## Direct unit tests for Nimi CLI config validation, argument parsing,
## platform packaging generators, dev watcher signatures, and TS runtime output.

import std/[os, strutils, tempfiles, unittest]

import nimi/cli
import nimi/cli/[build_linux, build_macos, config, dev, generate, winres]

suite "CLI config and security validation":
  test "loadConfig accepts whitelisted memory managers and rejects injection":
    let dir = createTempDir("nimi-cli-cfg-", "")
    defer: removeDir(dir)

    writeFile(dir / "nimi.json", """{"name":"App","mm":"atomicArc"}""")
    let cfg = loadConfig(dir)
    check cfg.mm == "atomicArc"
    check "--mm:atomicArc" in nimCompilerFlags(cfg, release = false)

    writeFile(dir / "nimi.json", """{"name":"App","mm":"orc; touch /tmp/pwned"}""")
    expect CatchableError:
      discard loadConfig(dir)

    writeFile(dir / "nimi.json", """{"name":"App","mm":"bogus"}""")
    expect CatchableError:
      discard loadConfig(dir)

  test "parseBuildArgs rejects unknown flags and targets":
    let ok = parseBuildArgs(@["--target=windows-arm64", "--portable", "--installer", "examples/notes"])
    check ok.target == "windows-arm64"
    check ok.portable
    check ok.installer

    expect CatchableError:
      discard parseBuildArgs(@["--no-such-flag"])

    expect CatchableError:
      discard parseBuildArgs(@["--target=plan9"])

    expect CatchableError:
      discard parseBuildArgs(@["dir1", "dir2"])

suite "CLI packaging generators":
  test "macOS infoPlist escapes XML special characters in all fields":
    let cfg = Config(
      name: "A & B <App>",
      identifier: "com.example.a&b",
      version: "1.0.0<beta>",
      urlSchemes: @["nimi&test"],
    )
    let plist = infoPlist(cfg, "App&Icon.icns")
    check "A &amp; B &lt;App&gt;" in plist
    check "com.example.a&amp;b" in plist
    check "1.0.0&lt;beta&gt;" in plist
    check "App&amp;Icon.icns" in plist
    check "nimi&amp;test" in plist
    check "<string>A & B <App></string>" notin plist

  test "Linux desktopEntry rejects multiline injection":
    let bad = Config(name: "App\nExec=evil", identifier: "com.test.app", version: "1.0.0")
    expect CatchableError:
      discard desktopEntry(bad, "/usr/bin/app", "app")

    let good = Config(name: "Good App", identifier: "com.test.app", version: "1.0.0",
                      urlSchemes: @["nimi"])
    let entry = desktopEntry(good, "/usr/bin/good", "good")
    check "Name=Good App" in entry
    check "Exec=/usr/bin/good" in entry
    check "x-scheme-handler/nimi;" in entry

  test "Windows innoSetupScript rejects multiline metadata":
    expect CatchableError:
      discard innoSetupScript("Bad\nName", "app", "com.test.app", "1.0.0")
    expect CatchableError:
      discard innoSetupScript("Good", "app", "com.test.app", "1.0.0\r\nEvil=1")

  test "dev sourceSignature reflects file edits even within the same second":
    let dir = createTempDir("nimi-cli-dev-", "")
    defer: removeDir(dir)
    let mainFile = dir / "main.nim"
    writeFile(mainFile, "echo 1\n")
    let cfg = Config(projectDir: dir, main: "main.nim")
    let sig1 = sourceSignature(cfg)
    sleep(2)
    writeFile(mainFile, "echo 22\n")
    let sig2 = sourceSignature(cfg)
    check sig1 != sig2

  test "runtimeTemplate does not expose legacy mygo global":
    check "mygo" notin runtimeTemplate
    check "nimi: NimiBridge" in runtimeTemplate
