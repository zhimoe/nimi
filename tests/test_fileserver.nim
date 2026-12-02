import std/[options, os, strutils, unittest]

import nimi/core/fileserver

suite "fileserver":
  test "serves index, mime types, and blocks traversal":
    let root = getTempDir() / "nimi_test_fileserver"
    removeDir(root)
    createDir(root)
    defer: removeDir(root)
    writeFile(root / "index.html", "<h1>hello</h1>")
    writeFile(root / "app.js", "console.log('nim')")
    createDir(root / "assets")
    writeFile(root / "assets" / "data.json", "{\"ok\":true}")
    writeFile(getTempDir() / "nimi_outside_secret.txt", "secret")
    defer: removeFile(getTempDir() / "nimi_outside_secret.txt")

    let fs = newFileServer(root, "nimi")
    check fs.scheme == "nimi"
    let index = fs.serve("/")
    check index.status == 200
    check index.acceptRanges
    check index.mime.startsWith("text/html")
    check index.data == "<h1>hello</h1>"

    let js = fs.serve("/app.js")
    check js.status == 200
    check js.mime.startsWith("text/javascript")
    check js.data == "console.log('nim')"

    let data = fs.serve("/assets/data.json")
    check data.status == 200
    check data.mime.startsWith("application/json")

    let traversal = fs.serve("/../nimi_outside_secret.txt")
    check traversal.status == 404
    check fs.serve("/missing.html").status == 404

    let custom = newFileServer(root, "Bad Scheme")
    check custom.scheme == "nimi"
    check newFileServer(root, "https").scheme == "nimi"

  test "supports audio/video MIME types and RFC 9110 HTTP Range slicing":
    check mimeFor(".mp3") == "audio/mpeg"
    check mimeFor(".flac") == "audio/flac"
    check mimeFor(".wav") == "audio/wav"
    check mimeFor(".mp4") == "video/mp4"
    check mimeFor(".webm") == "video/webm"
    check mimeFor(".m4a") == "audio/mp4"

    let root = getTempDir() / "nimi_test_fileserver_range"
    removeDir(root)
    createDir(root)
    defer: removeDir(root)
    const alphabet = "abcdefghijklmnopqrstuvwxyz"
    writeFile(root / "clip.mp4", alphabet)
    writeFile(root / "empty.bin", "")

    let fs = newFileServer(root, "nimi")
    fs.mountMemory("/mem", @[("song.mp3", alphabet)])
    fs.setCustomHandler(proc(path: string): Option[FileResult] {.gcsafe.} =
      if path == "/custom/stream.flac":
        return some(FileResult(data: alphabet, mime: "audio/flac", status: 200))
      none(FileResult))

    # Closed byte range on disk file
    let r1 = fs.serve("/clip.mp4", "bytes=0-4")
    check r1.status == 206
    check r1.acceptRanges
    check r1.contentRange == "bytes 0-4/26"
    check r1.data == "abcde"
    check r1.mime == "video/mp4"

    # Open-ended byte range
    let r2 = fs.serve("/clip.mp4", "bytes=20-")
    check r2.status == 206
    check r2.contentRange == "bytes 20-25/26"
    check r2.data == "uvwxyz"

    # Suffix byte range
    let r3 = fs.serve("/clip.mp4", "bytes=-4")
    check r3.status == 206
    check r3.contentRange == "bytes 22-25/26"
    check r3.data == "wxyz"

    # End beyond EOF clamps to total - 1
    let r4 = fs.serve("/clip.mp4", "bytes=23-999")
    check r4.status == 206
    check r4.contentRange == "bytes 23-25/26"
    check r4.data == "xyz"

    let largeEnd = fs.serve("/clip.mp4", "bytes=24-99999999999999999999999")
    check largeEnd.status == 206
    check largeEnd.data == "yz"
    let largeSuffix = fs.serve("/clip.mp4", "bytes=-99999999999999999999999")
    check largeSuffix.status == 206
    check largeSuffix.data == alphabet

    # Unsatisfiable ranges return 416 with Content-Range: bytes */total
    let bad1 = fs.serve("/clip.mp4", "bytes=26-30")
    check bad1.status == 416
    check bad1.contentRange == "bytes */26"
    check bad1.data == ""

    let bad2 = fs.serve("/clip.mp4", "bytes=10-5")
    check bad2.status == 416
    check bad2.contentRange == "bytes */26"

    let badEmpty = fs.serve("/empty.bin", "bytes=0-0")
    check badEmpty.status == 416
    check badEmpty.contentRange == "bytes */0"

    # Non-bytes unit falls back to 200 OK
    let unknownUnit = fs.serve("/clip.mp4", "items=0-4")
    check unknownUnit.status == 200
    check unknownUnit.data == alphabet

    # HEAD method returns headers/metadata without body payload
    let headRange = fs.serve("/clip.mp4", "bytes=2-5", "HEAD")
    check headRange.status == 200
    check headRange.contentRange == ""
    check headRange.contentLength == alphabet.len
    check headRange.data == ""

    # Memory VFS and custom handlers also honor Range headers
    let memRange = fs.serve("/mem/song.mp3", "bytes=3-7")
    check memRange.status == 206
    check memRange.contentRange == "bytes 3-7/26"
    check memRange.data == "defgh"
    check memRange.mime == "audio/mpeg"

    let customRange = fs.serve("/custom/stream.flac", "bytes=1-3")
    check customRange.status == 206
    check customRange.contentRange == "bytes 1-3/26"
    check customRange.data == "bcd"

  test "copy-on-write mounts isolate updates and embedAssets rejects missing dirs":
    let fs = newMemoryFileServer(@[("index.html", "root")])
    fs.mountMemory("/v1", @[("a.txt", "alpha")])
    check fs.serve("/v1/a.txt").data == "alpha"
    fs.mountMemory("/v2", @[("b.txt", "beta")])
    check fs.serve("/v1/a.txt").data == "alpha"
    check fs.serve("/v2/b.txt").data == "beta"
    fs.mountMemory("/v1", @[("a.txt", "alpha2")])
    check fs.serve("/v1/a.txt").data == "alpha2"
    check not compiles(embedAssets("does_not_exist_nimi_dir_xyz"))
