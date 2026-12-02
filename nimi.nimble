version       = "0.6.8"
author        = "Nimi contributors"
description   = "Desktop apps in Nim, with native UI or a web frontend."
license       = "MIT"
srcDir        = "src"
bin           = @[]

requires "nim >= 2.4.0"

task check, "Run cross-platform static checks":
  exec "nim r --hints:off scripts/check.nim"

task test, "Run the full unit test suite":
  when defined(windows):
    exec "nim r --hints:off scripts/run_tests.nim"
  else:
    exec "./scripts/test.sh"
