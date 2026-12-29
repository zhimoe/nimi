## Opt-in Ed25519-signed full-package auto-updater with atomic swap and rollback.
##
## Apps that do not import `nimi/updater` pay 0 bytes.
## Security & safety guarantees:
## - Manifest must pass strict schema, SemVer upgrade (no downgrade), and
##   Ed25519 signature verification over a canonical payload before any file moves.
## - Staged payload is verified against both exact byte size and SHA-256 before
##   touching the live target binary.
## - Live target is backed up atomically before swap; if swap or `healthCheck`
##   fails, the previous bootable binary is automatically restored.

import std/[json, os, strutils]

import ./updater_crypto

export updater_crypto.sha256Hex, updater_crypto.sha256File,
       updater_crypto.verifyEd25519, updater_crypto.verifyEd25519Bytes

type
  SemVer* = object
    major*, minor*, patch*: int
    prerelease*: string

  UpdateManifest* = object
    version*: string
    url*: string
    sha256*: string
    size*: int64
    signature*: string
    minVersion*: string
    notes*: string

  UpdateCheckStatus* = enum
    ucUpToDate
    ucUpdateAvailable
    ucInvalidManifest
    ucInvalidSignature
    ucMinVersionNotMet

  UpdateCheckResult* = object
    status*: UpdateCheckStatus
    manifest*: UpdateManifest
    error*: string

  UpdateApplyStatus* = enum
    uaApplied
    uaRolledBack
    uaRejected
    uaIoError

  UpdateApplyResult* = object
    status*: UpdateApplyStatus
    backupPath*: string
    error*: string

proc parseSemVer*(raw: string): tuple[ok: bool, ver: SemVer] =
  let trimmed = raw.strip()
  if trimmed.len == 0:
    return (false, SemVer())
  let clean = if trimmed[0] in {'v', 'V'}: trimmed[1 .. ^1] else: trimmed
  let dashIdx = clean.find('-')
  let core = if dashIdx >= 0: clean[0 ..< dashIdx] else: clean
  let pre = if dashIdx >= 0: clean[dashIdx + 1 .. ^1] else: ""
  let parts = core.split('.')
  if parts.len != 3:
    return (false, SemVer())
  try:
    for p in parts:
      if p.len == 0 or not p.allCharsInSet({'0'..'9'}):
        return (false, SemVer())
    result = (true, SemVer(
      major: parseInt(parts[0]),
      minor: parseInt(parts[1]),
      patch: parseInt(parts[2]),
      prerelease: pre,
    ))
  except CatchableError:
    result = (false, SemVer())

proc compareSemVer*(a, b: SemVer): int =
  if a.major != b.major: return cmp(a.major, b.major)
  if a.minor != b.minor: return cmp(a.minor, b.minor)
  if a.patch != b.patch: return cmp(a.patch, b.patch)
  if a.prerelease.len == 0 and b.prerelease.len > 0: return 1
  if a.prerelease.len > 0 and b.prerelease.len == 0: return -1
  cmp(a.prerelease, b.prerelease)

proc isNewerVersion*(candidate, current: string): bool =
  let (okA, va) = parseSemVer(candidate)
  let (okB, vb) = parseSemVer(current)
  okA and okB and compareSemVer(va, vb) > 0

proc canonicalPayload*(m: UpdateManifest): string =
  ## Canonical byte sequence covered by `m.signature`.
  "nimi-update-v1\n" &
  "version=" & m.version & "\n" &
  "url=" & m.url & "\n" &
  "sha256=" & m.sha256.toLowerAscii() & "\n" &
  "size=" & $m.size & "\n" &
  "minVersion=" & m.minVersion & "\n"

proc isSafeUpdateUrl(url: string): bool =
  let low = url.strip().toLowerAscii()
  if url.find({'\0', '\r', '\n'}) >= 0:
    return false
  low.startsWith("https://") or low.startsWith("http://127.0.0.1:") or
    low.startsWith("http://localhost:")

proc isValidSha256Hex(s: string): bool =
  s.len == 64 and s.allCharsInSet({'0'..'9', 'a'..'f', 'A'..'F'})

proc parseAndVerifyManifest*(manifestJson, pubKeyHex,
                             currentVersion: string): UpdateCheckResult =
  ## Parse a JSON update manifest, verify its Ed25519 signature, and check
  ## upgrade eligibility against `currentVersion`.
  var node: JsonNode
  try:
    node = parseJson(manifestJson)
  except CatchableError as e:
    return UpdateCheckResult(status: ucInvalidManifest,
                             error: "invalid manifest JSON: " & e.msg)
  if node.kind != JObject:
    return UpdateCheckResult(status: ucInvalidManifest,
                             error: "manifest root must be an object")

  let m = UpdateManifest(
    version: node{"version"}.getStr("").strip(),
    url: node{"url"}.getStr("").strip(),
    sha256: node{"sha256"}.getStr("").strip().toLowerAscii(),
    size: node{"size"}.getBiggestInt(-1),
    signature: node{"signature"}.getStr("").strip(),
    minVersion: node{"minVersion"}.getStr("").strip(),
    notes: node{"notes"}.getStr(""),
  )

  let (okVer, targetVer) = parseSemVer(m.version)
  let (okCur, curVer) = parseSemVer(currentVersion)
  if not okVer or not okCur:
    return UpdateCheckResult(status: ucInvalidManifest,
                             error: "invalid SemVer in manifest or currentVersion")
  if not isSafeUpdateUrl(m.url):
    return UpdateCheckResult(status: ucInvalidManifest,
                             error: "manifest url must use https://")
  if not isValidSha256Hex(m.sha256):
    return UpdateCheckResult(status: ucInvalidManifest,
                             error: "manifest sha256 must be 64 hex chars")
  if m.size <= 0:
    return UpdateCheckResult(status: ucInvalidManifest,
                             error: "manifest size must be positive")
  if m.signature.len != 128:
    return UpdateCheckResult(status: ucInvalidSignature,
                             error: "manifest Ed25519 signature must be 128 hex chars")

  if not verifyEd25519(pubKeyHex, m.canonicalPayload(), m.signature):
    return UpdateCheckResult(status: ucInvalidSignature,
                             error: "Ed25519 signature verification failed")

  if m.minVersion.len > 0:
    let (okMin, minVer) = parseSemVer(m.minVersion)
    if not okMin:
      return UpdateCheckResult(status: ucInvalidManifest,
                               error: "invalid minVersion")
    if compareSemVer(curVer, minVer) < 0:
      return UpdateCheckResult(status: ucMinVersionNotMet, manifest: m,
                               error: "current version below minVersion " & m.minVersion)

  if compareSemVer(targetVer, curVer) <= 0:
    return UpdateCheckResult(status: ucUpToDate, manifest: m)

  UpdateCheckResult(status: ucUpdateAvailable, manifest: m)

proc verifyPayloadFile*(path, expectedSha256: string,
                        expectedSize: int64): bool =
  if path.len == 0 or not fileExists(path) or expectedSize <= 0:
    return false
  if getFileSize(path) != expectedSize:
    return false
  sha256File(path) == expectedSha256.toLowerAscii()

proc defaultBackupPath*(targetPath: string): string =
  targetPath & ".prev"

proc rollbackUpdate*(targetPath: string, backupPath = ""): bool =
  ## Restore the backed-up previous binary over `targetPath`.
  let bk = if backupPath.len > 0: backupPath else: defaultBackupPath(targetPath)
  if not fileExists(bk):
    return false
  try:
    if fileExists(targetPath):
      removeFile(targetPath)
    moveFile(bk, targetPath)
    true
  except CatchableError:
    false

proc finalizeUpdate*(targetPath: string, backupPath = "") =
  ## Remove the `.prev` backup after the upgraded binary confirms a healthy launch.
  let bk = if backupPath.len > 0: backupPath else: defaultBackupPath(targetPath)
  if fileExists(bk):
    try: removeFile(bk)
    except CatchableError: discard

proc applyUpdate*(targetPath, stagedPayloadPath: string,
                  manifest: UpdateManifest, pubKeyHex, currentVersion: string,
                  backupPath = "",
                  healthCheck: proc(newPath: string): bool = nil): UpdateApplyResult =
  ## Verify manifest signature + staged payload hash/size, atomically back up
  ## `targetPath`, swap in the new payload, and roll back automatically if
  ## swapping or `healthCheck` fails.
  if targetPath.len == 0 or not fileExists(targetPath):
    return UpdateApplyResult(status: uaRejected, error: "target binary not found")
  if not verifyEd25519(pubKeyHex, manifest.canonicalPayload(), manifest.signature):
    return UpdateApplyResult(status: uaRejected, error: "manifest signature invalid")
  if not isNewerVersion(manifest.version, currentVersion):
    return UpdateApplyResult(status: uaRejected, error: "manifest version is not newer")
  if not verifyPayloadFile(stagedPayloadPath, manifest.sha256, manifest.size):
    return UpdateApplyResult(status: uaRejected,
                             error: "staged payload failed size or SHA-256 verification")

  let bk = if backupPath.len > 0: backupPath else: defaultBackupPath(targetPath)
  var origPerms: set[FilePermission]
  var hasPerms = false
  try:
    origPerms = getFilePermissions(targetPath)
    hasPerms = true
  except CatchableError:
    discard

  var backedUp = false
  try:
    if fileExists(bk):
      removeFile(bk)
    moveFile(targetPath, bk)
    backedUp = true
    moveFile(stagedPayloadPath, targetPath)
    if hasPerms:
      try: setFilePermissions(targetPath, origPerms)
      except CatchableError: discard
  except CatchableError as e:
    if backedUp:
      discard rollbackUpdate(targetPath, bk)
      return UpdateApplyResult(status: uaRolledBack, backupPath: bk,
                               error: "swap failed (rolled back): " & e.msg)
    return UpdateApplyResult(status: uaIoError, error: "backup failed: " & e.msg)

  if healthCheck != nil:
    var healthy = false
    try:
      healthy = healthCheck(targetPath)
    except CatchableError:
      healthy = false
    if not healthy:
      discard rollbackUpdate(targetPath, bk)
      return UpdateApplyResult(status: uaRolledBack, backupPath: bk,
                               error: "post-update health check failed; rolled back to previous version")

  UpdateApplyResult(status: uaApplied, backupPath: bk)
