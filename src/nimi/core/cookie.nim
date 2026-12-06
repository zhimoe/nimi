## WebView cookie access. The initial implementation targets the default
## WKWebsiteDataStore; both calls are asynchronous and complete on the main
## queue. Ephemeral sessions keep their cookies in a non-persistent store and
## are not exposed by this default-store API yet.

import ../platform/contract

type Cookie* = PlatformCookie

proc cookies*(cb: proc(cookies: seq[Cookie])) =
  if currentBackend == nil or currentBackend.getCookies == nil:
    cb(@[])
    return
  currentBackend.getCookies(cb)

proc clearCookies*(cb: proc() = nil) =
  if currentBackend != nil and currentBackend.clearCookies != nil:
    currentBackend.clearCookies(cb)
  elif cb != nil:
    cb()
