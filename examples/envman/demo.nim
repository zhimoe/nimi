import std/strutils
import ./envstore

proc entry(name, value: string,
           kind: EnvironmentKind = ekString): EnvironmentEntry =
  EnvironmentEntry(name: name,
                   data: EnvironmentValue(value: value, kind: kind))

proc findName(entries: seq[EnvironmentEntry], name: string): int =
  for i, item in entries:
    if item.name.toLowerAscii() == name.toLowerAscii():
      return i
  -1

proc fixtureBackend*(): EnvironmentStore =
  var user = @[
    entry("TMP", "%USERPROFILE%\\AppData\\Local\\Temp", ekExpandString),
    entry("TEMP", "%USERPROFILE%\\AppData\\Local\\Temp", ekExpandString),
    entry("SCALA_HOME", "C:\\Users\\Ada\\scoop\\apps\\scala\\current"),
    entry("RUSTUP_HOME", "C:\\Users\\Ada\\scoop\\persist\\rustup\\.rustup"),
    entry("Path", "C:\\Users\\Ada\\.pi\\agent\\bin;" &
      "C:\\Users\\Ada\\scoop\\apps\\git\\current\\bin;" &
      "C:\\Windows\\System32;" &
      "C:\\Users\\Ada\\AppData\\Local\\Programs\\Microsoft VS Code\\bin;" &
      "C:\\NotExist\\bin;" &
      "%USERPROFILE%\\scoop\\shims", ekExpandString),
    entry("OneDrive", "C:\\Users\\Ada\\OneDrive"),
    entry("JAVA_HOME", "C:\\Users\\Ada\\scoop\\apps\\openjdk24\\current"),
    entry("HERMES_GIT_BASH_PATH", "C:\\Program Files\\Git\\bin\\bash.exe"),
    entry("GOPATH", "C:\\Users\\Ada\\go"),
    entry("GIT_INSTALL_ROOT", "C:\\Users\\Ada\\scoop\\apps\\git\\current"),
    entry("ERLANG_HOME", "C:\\Users\\Ada\\scoop\\apps\\erlang\\current"),
    entry("PYTHONPATH", "C:\\Tools\\Python;C:\\Users\\Ada\\py")
  ]
  var system = @[
    entry("Path", "C:\\Windows\\system32;C:\\Windows;C:\\Windows\\System32\\Wbem",
          ekExpandString),
    entry("TMP", "C:\\Windows\\Temp"),
    entry("TEMP", "C:\\Windows\\Temp"),
    entry("OS", "Windows_NT"),
    entry("ComSpec", "C:\\Windows\\system32\\cmd.exe"),
    entry("PATHEXT", ".COM;.EXE;.BAT;.CMD;.VBS", ekExpandString)
  ]
  EnvironmentStore(
    read: proc(scope: EnvironmentScope,
               name: string): Option[EnvironmentValue] =
      let entries = if scope == esUser: user else: system
      let index = findName(entries, name)
      if index < 0: none(EnvironmentValue)
      else: some(entries[index].data),
    write: proc(scope: EnvironmentScope, name: string,
                value: EnvironmentValue) =
      var entries = if scope == esUser: addr user else: addr system
      let index = findName(entries[], name)
      let item = EnvironmentEntry(name: name, data: value)
      if index < 0: entries[].add item else: entries[][index] = item,
    remove: proc(scope: EnvironmentScope, name: string) =
      var entries = if scope == esUser: addr user else: addr system
      let index = findName(entries[], name)
      if index >= 0: entries[].delete(index),
    list: proc(scope: EnvironmentScope): seq[EnvironmentEntry] =
      if scope == esUser: user else: system,
    notify: proc(): bool = true)
