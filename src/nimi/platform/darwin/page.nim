## WKNavigationDelegate and WKUIDelegate policy callbacks.

import std/[strutils, tables]

import ../[contract, firewall, pagepolicy]
import ./objc

type
  Policy = object
    options: PageOptions
    trust: PageTrust
    committedUrl: string
  BlockHeader {.bycopy.} = object
    isa: pointer
    flags, reserved: int32
    invoke: pointer

var policies: Table[Id, Policy]

proc setPagePolicy*(delegate: Id, opts: PageOptions, trust: PageTrust) =
  policies[delegate] = Policy(options: opts, trust: trust)

proc updatePagePolicyTrust*(delegate: Id, trust: PageTrust) =
  if policies.hasKey(delegate):
    policies[delegate].trust = trust

proc removePagePolicy*(delegate: Id) =
  policies.del(delegate)

proc urlString(url: Id): string =
  goString(send0(url, sel("absoluteString")))

proc viewUrl(view: Id): string =
  urlString(send0(view, sel("URL")))

proc requestUrl(request: Id): string =
  urlString(send0(request, sel("URL")))

proc frameUrl(frame: Id): string =
  requestUrl(send0(frame, sel("request")))

proc trustedMessage*(delegate, message: Id): bool =
  let frame = send0(message, sel("frameInfo"))
  frame != nil and sendBool(frame, sel("isMainFrame")) and
    policies.hasKey(delegate) and policies[delegate].trust.trusts(frameUrl(frame))

proc decide(handler: ptr BlockHeader, value: NSInteger) =
  cast[proc(handler: pointer, value: NSInteger) {.cdecl.}](handler.invoke)(
    handler, value)

proc navigationRequest(action: Id): PageNavigation =
  PageNavigation(url: requestUrl(send0(action, sel("request"))),
    userInitiated: sendInt(action, sel("navigationType")) == 0)

proc decideNavigation*(self: Id, cmd: SEL, view, action: Id,
                       handler: ptr BlockHeader) {.cdecl.} =
  var decided = false
  ffiFirewall("darwin.page.decideNavigation"):
    let target = send0(action, sel("targetFrame"))
    let item = policies.getOrDefault(self)
    if sendBool(action, sel("shouldPerformDownload")):
      let frame = send0(action, sel("sourceFrame"))
      let request = navigationRequest(action)
      let allow = item.options.onDownload != nil and sendBool(frame, sel("isMainFrame")) and
        item.trust.trusts(frameUrl(frame)) and item.options.allowsNavigation(request)
      decided = true
      decide(handler, if allow: 2 else: 0)
      return
    if target == nil or not sendBool(target, sel("isMainFrame")):
      decided = true
      decide(handler, 1)
      return
    decided = true
    decide(handler, if item.options.allowsNavigation(navigationRequest(action)): 1 else: 0)
  if not decided and handler != nil:
    decide(handler, 0)

proc committedNavigation*(self: Id, cmd: SEL, view, navigation: Id) {.cdecl.} =
  ffiFirewall("darwin.page.committedNavigation"):
    if policies.hasKey(self):
      policies[self].committedUrl = viewUrl(view)

proc isAttachment(response: Id): bool =
  let http = send0(response, sel("response"))
  if sendBoolId(http, sel("isKindOfClass:"), loadClass("NSHTTPURLResponse")):
    let value = goString(sendId1(http, sel("valueForHTTPHeaderField:"),
                                 nsString("Content-Disposition")))
    result = value.split(';', maxsplit = 1)[0].strip().toLowerAscii() == "attachment"

proc decideResponse*(self: Id, cmd: SEL, view, response: Id,
                     handler: ptr BlockHeader) {.cdecl.} =
  var decided = false
  ffiFirewall("darwin.page.decideResponse"):
    if sendBool(response, sel("canShowMIMEType")) and not isAttachment(response):
      decided = true
      decide(handler, 1)
    else:
      let item = policies.getOrDefault(self)
      decided = true
      decide(handler, if sendBool(response, sel("isForMainFrame")) and
        item.options.onDownload != nil and item.trust.trusts(item.committedUrl): 2 else: 0)
  if not decided and handler != nil:
    decide(handler, 0)

proc becameDownload*(self: Id, cmd: SEL, view, context, download: Id) {.cdecl.} =
  ffiFirewall("darwin.page.becameDownload"):
    sendVoidId(download, sel("setDelegate:"), self)

proc decideDownload*(self: Id, cmd: SEL, download, response, filename: Id,
                     handler: ptr BlockHeader) {.cdecl.} =
  var decided = false
  ffiFirewall("darwin.page.decideDownload"):
    # Navigation policy has already verified the initiating document.
    let item = policies.getOrDefault(self)
    let path = item.options.downloadDestination(
      PageDownloadRequest(url: urlString(send0(response, sel("URL"))),
                          suggestedFilename: goString(filename)))
    let destination =
      if path.len == 0: nil
      else: sendId1(loadClass("NSURL"), sel("fileURLWithPath:"), nsString(path))
    decided = true
    cast[proc(handler: pointer, url: Id) {.cdecl.}](handler.invoke)(handler, destination)
  if not decided and handler != nil:
    cast[proc(handler: pointer, url: Id) {.cdecl.}](handler.invoke)(handler, nil)

proc createPopup*(self: Id, cmd: SEL, view, config, action, features: Id): Id {.cdecl.} =
  ffiFirewallVal("darwin.page.createPopup", Id(nil)):
    policies.getOrDefault(self).options.requestNewWindow(navigationRequest(action))
    Id(nil)

proc mediaPermission*(self: Id, cmd: SEL, view, origin, frame: Id,
                      capture: NSInteger, handler: ptr BlockHeader) {.cdecl.} =
  var decided = false
  ffiFirewall("darwin.page.mediaPermission"):
    let kinds = case capture
      of 0: {ppCamera}
      of 1: {ppMicrophone}
      of 2: {ppCamera, ppMicrophone}
      else: {ppOther}
    let item = policies.getOrDefault(self)
    let allowed = sendBool(frame, sel("isMainFrame")) and
      item.options.allowsPermission(item.trust, viewUrl(view),
        PagePermissionRequest(origin: frameUrl(frame), kinds: kinds))
    decided = true
    decide(handler, if allowed: 1 else: 2)
  if not decided and handler != nil:
    decide(handler, 2)

proc locationPermission*(self: Id, cmd: SEL, view, origin, frame: Id,
                          handler: ptr BlockHeader) {.cdecl.} =
  var decided = false
  ffiFirewall("darwin.page.locationPermission"):
    let item = policies.getOrDefault(self)
    let allowed = sendBool(frame, sel("isMainFrame")) and
      item.options.allowsPermission(item.trust, viewUrl(view),
        PagePermissionRequest(origin: frameUrl(frame), kinds: {ppGeolocation}))
    decided = true
    decide(handler, if allowed: 1 else: 2)
  if not decided and handler != nil:
    decide(handler, 2)
