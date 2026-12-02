## Local file URLs shared by clipboard, drop, and launch argument handling.

import std/[os, strutils, uri]

import ./contract

proc filePathFromUri*(value: string): string =
  try:
    let url = parseUri(value)
    if url.scheme != "file" or url.hostname.toLowerAscii() notin ["", "localhost"] or
        url.username.len > 0 or url.password.len > 0 or url.port.len > 0 or
        url.query.len > 0 or url.anchor.len > 0:
      return ""
    var path = decodeUrl(url.path, decodePlus = false)
    when defined(windows):
      if path.len >= 3 and path[0] == '/' and path[2] == ':':
        path = path[1 .. ^1]
      path = path.replace('/', '\\')
    if '\0' notin path and path.isAbsolute:
      result = path
  except ValueError:
    discard

proc localFileUri*(path: string): string =
  let parts: seq[string] = path.split('/')
  result = "file://"
  for i, part in parts:
    if i > 0: result.add '/'
    result.add encodeUrl(part, usePlus = false)

proc launchFiles*(args: openArray[string], workingDir: string): seq[string] =
  for arg in args:
    var path = filePathFromUri(arg)
    if path.len == 0 and arg.len > 0 and arg[0] != '-' and '\0' notin arg and
        "://" notin arg:
      if arg.isAbsolute: path = arg
      elif workingDir.isAbsolute: path = workingDir / arg
    if path.len > 0 and fileExists(path) and path notin result:
      result.add path

proc addDropUri*(data: var DropData, value: string) =
  let path = filePathFromUri(value)
  if path.len > 0:
    data.files.add path
  elif value.startsWith("https://") or value.startsWith("http://"):
    data.urls.add value
