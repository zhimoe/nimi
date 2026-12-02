## WebKitGTK navigation, popup, permission, and download signals.

import std/tables

import ../[contract, desktopdata, pagepolicy]
import ./[ffi, state]

var
  views: Table[pointer, LinuxWindow]
  defaultDownloadsConnected: bool

proc uriString(text: cstring): string =
  if text == nil: "" else: $text

proc viewUrl*(view: pointer): string =
  if view == nil: "" else: uriString(webkit_web_view_get_uri(view))

proc navigationRequest(action: pointer): PageNavigation =
  if action != nil:
    let request = webkit_navigation_action_get_request(action)
    result = PageNavigation(url: uriString(webkit_uri_request_get_uri(request)),
      userInitiated: webkit_navigation_action_is_user_gesture(action) != 0)

proc onDecidePolicy(view, decision: pointer, kind: cint, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if w.closed: return 0
  case kind
  of 0: # WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION
    let action = webkit_navigation_policy_decision_get_navigation_action(decision)
    let req = navigationRequest(action)
    if req.url != "about:srcdoc" and not w.pageOptions.allowsNavigation(req):
      webkit_policy_decision_ignore(decision)
      return 1
  of 2: # WEBKIT_POLICY_DECISION_TYPE_RESPONSE
    if webkit_response_policy_decision_is_mime_type_supported(decision) == 0 and
        webkit_response_policy_decision_is_main_frame_main_resource != nil and
        webkit_response_policy_decision_is_main_frame_main_resource(decision) != 0:
      if w.pageOptions.onDownload != nil and w.pageTrust.trusts(w.committedPageUrl):
        webkit_policy_decision_download(decision)
      else:
        webkit_policy_decision_ignore(decision)
      return 1
  else: discard
  0

proc onCreate(view, action, data: pointer): pointer {.cdecl.} =
  let w = cast[LinuxWindow](data)
  if not w.closed:
    w.pageOptions.requestNewWindow(navigationRequest(action))
  nil

proc onCommitted(view: pointer, event: cint, data: pointer) {.cdecl.} =
  if event == 2: # WEBKIT_LOAD_COMMITTED
    cast[LinuxWindow](data).committedPageUrl = viewUrl(view)

proc onPermission(view, request, data: pointer): cint {.cdecl.} =
  let w = cast[LinuxWindow](data)
  var kinds: set[PagePermissionKind]
  if g_type_check_instance_is_a(request, webkit_user_media_permission_request_get_type()) != 0:
    if webkit_user_media_permission_is_for_audio_device(request) != 0:
      kinds.incl ppMicrophone
    if webkit_user_media_permission_is_for_video_device(request) != 0:
      kinds.incl ppCamera
  elif g_type_check_instance_is_a(request, webkit_geolocation_permission_request_get_type()) != 0:
    kinds = {ppGeolocation}
  elif g_type_check_instance_is_a(request, webkit_notification_permission_request_get_type()) != 0:
    kinds = {ppNotifications}
  # WebKitGTK's permission signal identifies the view, so use its top-level URI.
  let source = w.committedPageUrl
  if not w.closed and w.pageOptions.allowsPermission(w.pageTrust, source,
      PagePermissionRequest(origin: source, kinds: kinds)):
    webkit_permission_request_allow(request)
  else:
    webkit_permission_request_deny(request)
  1

proc onDestination(download: pointer, filename: cstring, data: pointer): cint {.cdecl.} =
  let view = webkit_download_get_web_view(download)
  let w = views.getOrDefault(view)
  if w != nil and not w.closed:
    let request = webkit_download_get_request(download)
    let path = w.pageOptions.downloadDestination(
      PageDownloadRequest(url: uriString(webkit_uri_request_get_uri(request)),
                          suggestedFilename: uriString(filename)))
    if path.len > 0:
      let destination = localFileUri(path)
      webkit_download_set_destination(download, destination.cstring)
      return 1
  webkit_download_cancel(download)
  1

proc onDownloadStarted(context, download, data: pointer) {.cdecl.} =
  let w = views.getOrDefault(webkit_download_get_web_view(download))
  if w != nil and not w.closed and w.pageOptions.onDownload != nil and
      w.pageTrust.trusts(w.committedPageUrl):
    discard g_signal_connect_data(download, "decide-destination",
      cast[pointer](onDestination), nil, nil, 0)
  else:
    webkit_download_cancel(download)

proc connectPagePolicy*(w: LinuxWindow, context, view: pointer) =
  views[view] = w
  discard g_signal_connect_data(view, "load-changed", cast[pointer](onCommitted),
                               cast[pointer](w), nil, 0)
  discard g_signal_connect_data(view, "decide-policy", cast[pointer](onDecidePolicy),
                               cast[pointer](w), nil, 0)
  discard g_signal_connect_data(view, "create", cast[pointer](onCreate),
                               cast[pointer](w), nil, 0)
  discard g_signal_connect_data(view, "permission-request", cast[pointer](onPermission),
                               cast[pointer](w), nil, 0)
  if context != nil or not defaultDownloadsConnected:
    let target = if context != nil: context else: webkit_web_context_get_default()
    discard g_signal_connect_data(target, "download-started",
                                 cast[pointer](onDownloadStarted), nil, nil, 0)
    if context == nil: defaultDownloadsConnected = true

proc disconnectPagePolicy*(view: pointer) =
  views.del(view)
