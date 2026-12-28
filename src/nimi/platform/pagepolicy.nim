## URL and callback policy shared by the system WebViews.

import std/[os, strutils, uri]

import ./contract

export PageTrust

const VirtualAppOrigin* = "https://app.local"

proc httpOrigin(url: Uri): string =
  let scheme = url.scheme.toLowerAscii()
  if scheme notin ["http", "https"] or url.hostname.len == 0 or
      url.username.len > 0 or url.password.len > 0:
    return ""
  var host = url.hostname.toLowerAscii()
  if ':' in host and not host.startsWith("["):
    host = "[" & host & "]"
  let defaultPort = if scheme == "https": 443 else: 80
  var port = defaultPort
  if url.port.len > 0:
    try:
      port = parseInt(url.port)
    except ValueError:
      return ""
    if port < 1 or port > 65535:
      return ""
  result = scheme & "://" & host
  if port != defaultPort:
    result.add ":" & $port

proc pageTrust*(opts: PlatformWindowOptions, webView2 = false): PageTrust =
  result.allowBlank = opts.html.len > 0 or (opts.url.len == 0 and opts.scheme.len == 0)
  if opts.scheme.len > 0 and (opts.serveScheme != nil or opts.fileRoot.len > 0):
    if webView2:
      result.origins.add VirtualAppOrigin
      result.mappedScheme = opts.scheme
    else:
      result.scheme = opts.scheme
  for entry in opts.page.trustedOrigins:
    let url = parseUri(entry)
    let origin = httpOrigin(url)
    if origin.len == 0 or "://" notin entry or
        entry.find({' ', '\t', '\r', '\n', '\\', '?', '#', '@'}) >= 0 or
        url.path notin ["", "/"]:
      raise newException(BackendError, "Invalid WebView trusted origin: " & entry)
    if origin notin result.origins:
      result.origins.add origin

proc pageOrigin*(url: string): string =
  if url == "about:blank" or url.startsWith("about:blank#") or
      url.startsWith("about:blank?"):
    return "about:blank"
  try:
    let parsed = parseUri(url)
    result = httpOrigin(parsed)
    if result.len == 0 and parsed.hostname == "app" and parsed.port.len == 0 and
        parsed.username.len == 0 and parsed.password.len == 0 and
        parsed.scheme.len > 0:
      result = parsed.scheme.toLowerAscii() & "://app"
  except ValueError:
    discard

proc trusts*(policy: PageTrust, url: string): bool =
  let origin = pageOrigin(url)
  (policy.allowBlank and origin == "about:blank") or origin in policy.origins or
    (policy.scheme.len > 0 and origin == policy.scheme.toLowerAscii() & "://app")

proc allowedCorsOrigin*(policy: PageTrust, origin: string,
                        defaultOrigin = ""): string =
  ## Return the exact `Access-Control-Allow-Origin` value permitted for a
  ## request `Origin` header under `policy`, or `""` to omit the header.
  ## Never falls back to `"*"`.
  let clean = origin.strip()
  if clean.len == 0:
    return defaultOrigin
  if clean == "null":
    return if policy.allowBlank: "null" else: ""
  if clean.find({'\0', '\r', '\n', ' ', '\t'}) >= 0:
    return ""
  if policy.trusts(clean):
    return pageOrigin(clean)
  ""

proc appUrl*(policy: PageTrust, url: string): string =
  if policy.mappedScheme.len > 0 and
      (url == VirtualAppOrigin or url.startsWith(VirtualAppOrigin & "/") or
       url.startsWith(VirtualAppOrigin & "?") or url.startsWith(VirtualAppOrigin & "#")):
    policy.mappedScheme & "://app" & url[VirtualAppOrigin.len .. ^1]
  else:
    url

proc allowsNavigation*(opts: PageOptions, request: PageNavigation): bool =
  try:
    var trimmed = request.url
    var lo = 0
    var hi = trimmed.high
    while lo <= hi and trimmed[lo] <= ' ': inc lo
    while hi >= lo and trimmed[hi] <= ' ': dec hi
    let clean = if lo <= hi: trimmed[lo .. hi] else: ""
    let scheme = parseUri(clean).scheme.toLowerAscii()
    if scheme in ["javascript", "vbscript"]:
      return false
    opts.onNavigate == nil or opts.onNavigate(request)
  except CatchableError:
    false

proc requestNewWindow*(opts: PageOptions, request: PageNavigation) =
  if opts.onNewWindow != nil:
    try:
      opts.onNewWindow(request)
    except CatchableError:
      discard

proc allowsPermission*(opts: PageOptions, trust: PageTrust, source: string,
                       request: PagePermissionRequest): bool =
  if opts.onPermission == nil or request.kinds == {} or
      ppOther in request.kinds or not trust.trusts(source) or
      not trust.trusts(request.origin):
    return false
  try:
    opts.onPermission(PagePermissionRequest(origin: trust.appUrl(pageOrigin(request.origin)),
                                           kinds: request.kinds))
  except CatchableError:
    false

proc downloadDestination*(opts: PageOptions, request: PageDownloadRequest): string =
  ## Call only after the native backend verifies the initiating page.
  if opts.onDownload == nil:
    return ""
  try:
    let path = opts.onDownload(request)
    if '\0' notin path and path.isAbsolute and dirExists(parentDir(path)) and
        not fileExists(path) and not dirExists(path) and not symlinkExists(path):
      result = path
  except CatchableError:
    discard
