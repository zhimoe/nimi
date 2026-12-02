## Dynamic bindings for WebKitGTK (4.1 / 4.0), JavaScriptCoreGTK, and libsoup.

import std/strutils

import ../contract
import ./[ffi_core, ffi_gtk]

var
  webkit_user_content_manager_new*: proc(): pointer {.cdecl.}
  webkit_user_content_manager_register_script_message_handler*:
    proc(manager: pointer, name: cstring): cint {.cdecl.}
  webkit_user_script_new*: proc(source: cstring, injectedFrames, injectionTime: cint,
                                allowList, blockList: ptr cstring): pointer {.cdecl.}
  webkit_user_script_unref*: proc(script: pointer) {.cdecl.}
  webkit_user_content_manager_add_script*: proc(manager, script: pointer) {.cdecl.}
  webkit_web_view_new_with_user_content_manager*: proc(manager: pointer): pointer {.cdecl.}
  webkit_web_view_new_with_context*: proc(context: pointer): pointer {.cdecl.}
  webkit_web_view_get_user_content_manager*: proc(view: pointer): pointer {.cdecl.}
  webkit_web_context_new_ephemeral*: proc(): pointer {.cdecl.}
  webkit_web_view_load_html*: proc(view: pointer, content, baseUri: cstring) {.cdecl.}
  webkit_web_view_load_uri*: proc(view: pointer, uri: cstring) {.cdecl.}
  webkit_web_view_evaluate_javascript*: proc(view: pointer, script: cstring,
                                             length: int64, worldName,
                                             sourceUri: cstring,
                                             cancellable: pointer,
                                             callback: GAsyncReadyCallback,
                                             data: pointer) {.cdecl.}
  webkit_web_view_evaluate_javascript_finish*: proc(view, result: pointer,
                                                    error: ptr pointer): pointer {.cdecl.}
  webkit_web_view_call_async_javascript_function*: proc(
    view: pointer, body: cstring, length: int64, arguments: pointer,
    worldName, sourceUri: cstring, cancellable: pointer,
    callback: GAsyncReadyCallback, data: pointer) {.cdecl.}
  webkit_web_view_call_async_javascript_function_finish*: proc(
    view, result: pointer, error: ptr pointer): pointer {.cdecl.}
  webkit_web_view_get_title*: proc(view: pointer): cstring {.cdecl.}
  webkit_web_view_get_uri*: proc(view: pointer): cstring {.cdecl.}
  webkit_navigation_policy_decision_get_navigation_action*: proc(decision: pointer): pointer {.cdecl.}
  webkit_navigation_action_get_request*: proc(action: pointer): pointer {.cdecl.}
  webkit_navigation_action_is_user_gesture*: proc(action: pointer): cint {.cdecl.}
  webkit_uri_request_get_uri*: proc(request: pointer): cstring {.cdecl.}
  webkit_policy_decision_ignore*: proc(decision: pointer) {.cdecl.}
  webkit_policy_decision_download*: proc(decision: pointer) {.cdecl.}
  webkit_response_policy_decision_is_mime_type_supported*: proc(decision: pointer): cint {.cdecl.}
  webkit_response_policy_decision_is_main_frame_main_resource*: proc(decision: pointer): cint {.cdecl.}
  webkit_permission_request_allow*, webkit_permission_request_deny*:
    proc(request: pointer) {.cdecl.}
  webkit_user_media_permission_request_get_type*: proc(): culong {.cdecl.}
  webkit_geolocation_permission_request_get_type*: proc(): culong {.cdecl.}
  webkit_notification_permission_request_get_type*: proc(): culong {.cdecl.}
  webkit_user_media_permission_is_for_audio_device*: proc(request: pointer): cint {.cdecl.}
  webkit_user_media_permission_is_for_video_device*: proc(request: pointer): cint {.cdecl.}
  webkit_download_get_web_view*, webkit_download_get_request*:
    proc(download: pointer): pointer {.cdecl.}
  webkit_download_set_destination*: proc(download: pointer, destination: cstring) {.cdecl.}
  webkit_download_cancel*: proc(download: pointer) {.cdecl.}
  webkit_web_context_get_default*: proc(): pointer {.cdecl.}
  webkit_web_context_register_uri_scheme*: proc(context: pointer, scheme: cstring,
                                                callback: pointer, data: pointer,
                                                destroy: pointer) {.cdecl.}
  webkit_web_context_get_security_manager*: proc(context: pointer): pointer {.cdecl.}
  webkit_security_manager_register_uri_scheme_as_secure*: proc(manager: pointer,
                                                               scheme: cstring) {.cdecl.}
  webkit_security_manager_register_uri_scheme_as_cors_enabled*:
    proc(manager: pointer, scheme: cstring) {.cdecl.}
  webkit_uri_scheme_request_get_web_view*: proc(request: pointer): pointer {.cdecl.}
  webkit_uri_scheme_request_get_uri*: proc(request: pointer): cstring {.cdecl.}
  webkit_uri_scheme_request_get_http_method*: proc(request: pointer): cstring {.cdecl.}
  webkit_uri_scheme_request_get_http_headers*: proc(request: pointer): pointer {.cdecl.}
  webkit_uri_scheme_request_finish*: proc(request, stream: pointer, length: int64,
                                          contentType: cstring) {.cdecl.}
  webkit_uri_scheme_request_finish_with_response*: proc(request, response: pointer) {.cdecl.}
  webkit_uri_scheme_response_new*: proc(stream: pointer, streamLength: int64): pointer {.cdecl.}
  webkit_uri_scheme_response_set_status*: proc(response: pointer, statusCode: cuint,
                                               reasonPhrase: cstring) {.cdecl.}
  webkit_uri_scheme_response_set_content_type*: proc(response: pointer,
                                                     contentType: cstring) {.cdecl.}
  webkit_uri_scheme_response_set_http_headers*: proc(response, headers: pointer) {.cdecl.}
  soup_message_headers_new*: proc(hdrType: cint): pointer {.cdecl.}
  soup_message_headers_append*: proc(hdrs: pointer, name, value: cstring) {.cdecl.}
  soup_message_headers_get_one*: proc(hdrs: pointer, name: cstring): cstring {.cdecl.}
  webkit_javascript_result_get_js_value*: proc(result: pointer): pointer {.cdecl.}
  jsc_value_to_string*: proc(value: pointer): cstring {.cdecl.}
  webkit_web_context_get_cookie_manager*: proc(context: pointer): pointer {.cdecl.}
  webkit_cookie_manager_add_cookie*: proc(manager, cookie: pointer,
                                          cancellable: pointer,
                                          callback: GAsyncReadyCallback,
                                          data: pointer) {.cdecl.}
  webkit_cookie_manager_get_all_cookies*: proc(manager: pointer,
                                                cancellable: pointer,
                                                callback: GAsyncReadyCallback,
                                                data: pointer) {.cdecl.}
  soup_cookie_new*: proc(name, value, domain, path: cstring,
                         maxAge: cint): pointer {.cdecl.}
  webkit_cookie_manager_get_all_cookies_finish*: proc(manager, result: pointer,
                                                      error: ptr pointer): ptr GList {.cdecl.}
  webkit_cookie_manager_delete_all_cookies*: proc(manager: pointer) {.cdecl.}
  soup_cookie_get_name*: proc(cookie: pointer): cstring {.cdecl.}
  soup_cookie_get_value*: proc(cookie: pointer): cstring {.cdecl.}
  soup_cookie_get_domain*: proc(cookie: pointer): cstring {.cdecl.}
  soup_cookie_get_path*: proc(cookie: pointer): cstring {.cdecl.}
  soup_cookie_get_secure*: proc(cookie: pointer): cint {.cdecl.}
  soup_cookie_get_http_only*: proc(cookie: pointer): cint {.cdecl.}
  soup_cookie_free*: proc(cookie: pointer) {.cdecl.}

proc ensureWebKit*(): bool =
  ## Loads WebKitGTK 4.1 (preferred) or 4.0. Returns false when no WebKit
  ## runtime is installed; native-only windows still work.
  if webkitChecked:
    return webkitAvailable
  webkitChecked = true
  try:
    ensureGtk()
  except BackendError:
    return false
  webkitLib = openGroup("libwebkit2gtk-4.1.so.0|libwebkit2gtk-4.0.so.37|" &
                        "libwebkit2gtk-4.0.so")
  if webkitLib.handle == nil:
    return false
  let usesSoup3 = webkitLib.name.startsWith("libwebkit2gtk-4.1")
  jscLib =
    if usesSoup3: openGroup("libjavascriptcoregtk-4.1.so.0")
    else: openGroup("libjavascriptcoregtk-4.0.so.37|libjavascriptcoregtk-4.0.so")
  if jscLib.handle == nil:
    return false
  soupLib =
    if usesSoup3: openGroup("libsoup-3.0.so.0")
    else: openGroup("libsoup-2.4.so.1|libsoup-2.4.so.0")
  if soupLib.handle == nil:
    return false
  try:
    mustBind(webkit_user_content_manager_new, webkitLib.handle,
             "webkit_user_content_manager_new")
    mustBind(webkit_user_content_manager_register_script_message_handler,
             webkitLib.handle, "webkit_user_content_manager_register_script_message_handler")
    mustBind(webkit_user_script_new, webkitLib.handle, "webkit_user_script_new")
    mustBind(webkit_user_script_unref, webkitLib.handle, "webkit_user_script_unref")
    mustBind(webkit_user_content_manager_add_script, webkitLib.handle,
             "webkit_user_content_manager_add_script")
    mustBind(webkit_web_view_new_with_user_content_manager, webkitLib.handle,
             "webkit_web_view_new_with_user_content_manager")
    mustBind(webkit_web_view_new_with_context, webkitLib.handle,
             "webkit_web_view_new_with_context")
    mustBind(webkit_web_view_get_user_content_manager, webkitLib.handle,
             "webkit_web_view_get_user_content_manager")
    mustBind(webkit_web_context_new_ephemeral, webkitLib.handle,
             "webkit_web_context_new_ephemeral")
    mustBind(webkit_web_view_load_html, webkitLib.handle, "webkit_web_view_load_html")
    mustBind(webkit_web_view_load_uri, webkitLib.handle, "webkit_web_view_load_uri")
    mustBind(webkit_web_view_evaluate_javascript, webkitLib.handle,
             "webkit_web_view_evaluate_javascript")
    mustBind(webkit_web_view_evaluate_javascript_finish, webkitLib.handle,
             "webkit_web_view_evaluate_javascript_finish")
    mustBind(webkit_web_view_call_async_javascript_function, webkitLib.handle,
                 "webkit_web_view_call_async_javascript_function")
    mustBind(webkit_web_view_call_async_javascript_function_finish,
                 webkitLib.handle,
                 "webkit_web_view_call_async_javascript_function_finish")
    mustBind(webkit_web_view_get_title, webkitLib.handle, "webkit_web_view_get_title")
    mustBind(webkit_web_view_get_uri, webkitLib.handle, "webkit_web_view_get_uri")
    mustBind(webkit_navigation_policy_decision_get_navigation_action, webkitLib.handle,
             "webkit_navigation_policy_decision_get_navigation_action")
    mustBind(webkit_navigation_action_get_request, webkitLib.handle,
             "webkit_navigation_action_get_request")
    mustBind(webkit_navigation_action_is_user_gesture, webkitLib.handle,
             "webkit_navigation_action_is_user_gesture")
    mustBind(webkit_uri_request_get_uri, webkitLib.handle, "webkit_uri_request_get_uri")
    mustBind(webkit_policy_decision_ignore, webkitLib.handle, "webkit_policy_decision_ignore")
    mustBind(webkit_policy_decision_download, webkitLib.handle, "webkit_policy_decision_download")
    mustBind(webkit_response_policy_decision_is_mime_type_supported, webkitLib.handle,
             "webkit_response_policy_decision_is_mime_type_supported")
    bindOptional(webkit_response_policy_decision_is_main_frame_main_resource,
                 webkitLib.handle, "webkit_response_policy_decision_is_main_frame_main_resource")
    mustBind(webkit_permission_request_allow, webkitLib.handle, "webkit_permission_request_allow")
    mustBind(webkit_permission_request_deny, webkitLib.handle, "webkit_permission_request_deny")
    mustBind(webkit_user_media_permission_request_get_type, webkitLib.handle,
             "webkit_user_media_permission_request_get_type")
    mustBind(webkit_geolocation_permission_request_get_type, webkitLib.handle,
             "webkit_geolocation_permission_request_get_type")
    mustBind(webkit_notification_permission_request_get_type, webkitLib.handle,
             "webkit_notification_permission_request_get_type")
    mustBind(webkit_user_media_permission_is_for_audio_device, webkitLib.handle,
             "webkit_user_media_permission_is_for_audio_device")
    mustBind(webkit_user_media_permission_is_for_video_device, webkitLib.handle,
             "webkit_user_media_permission_is_for_video_device")
    mustBind(webkit_download_get_web_view, webkitLib.handle, "webkit_download_get_web_view")
    mustBind(webkit_download_get_request, webkitLib.handle, "webkit_download_get_request")
    mustBind(webkit_download_set_destination, webkitLib.handle, "webkit_download_set_destination")
    mustBind(webkit_download_cancel, webkitLib.handle, "webkit_download_cancel")
    mustBind(webkit_web_context_get_default, webkitLib.handle,
             "webkit_web_context_get_default")
    mustBind(webkit_web_context_register_uri_scheme, webkitLib.handle,
             "webkit_web_context_register_uri_scheme")
    mustBind(webkit_web_context_get_security_manager, webkitLib.handle,
             "webkit_web_context_get_security_manager")
    mustBind(webkit_security_manager_register_uri_scheme_as_secure, webkitLib.handle,
             "webkit_security_manager_register_uri_scheme_as_secure")
    mustBind(webkit_security_manager_register_uri_scheme_as_cors_enabled,
             webkitLib.handle,
             "webkit_security_manager_register_uri_scheme_as_cors_enabled")
    mustBind(webkit_uri_scheme_request_get_web_view, webkitLib.handle,
             "webkit_uri_scheme_request_get_web_view")
    mustBind(webkit_uri_scheme_request_get_uri, webkitLib.handle,
             "webkit_uri_scheme_request_get_uri")
    bindOptional(webkit_uri_scheme_request_get_http_method, webkitLib.handle,
                 "webkit_uri_scheme_request_get_http_method")
    bindOptional(webkit_uri_scheme_request_get_http_headers, webkitLib.handle,
                 "webkit_uri_scheme_request_get_http_headers")
    mustBind(webkit_uri_scheme_request_finish, webkitLib.handle,
             "webkit_uri_scheme_request_finish")
    bindOptional(webkit_uri_scheme_request_finish_with_response, webkitLib.handle,
                 "webkit_uri_scheme_request_finish_with_response")
    bindOptional(webkit_uri_scheme_response_new, webkitLib.handle,
                 "webkit_uri_scheme_response_new")
    bindOptional(webkit_uri_scheme_response_set_status, webkitLib.handle,
                 "webkit_uri_scheme_response_set_status")
    bindOptional(webkit_uri_scheme_response_set_content_type, webkitLib.handle,
                 "webkit_uri_scheme_response_set_content_type")
    bindOptional(webkit_uri_scheme_response_set_http_headers, webkitLib.handle,
                 "webkit_uri_scheme_response_set_http_headers")
    bindOptional(soup_message_headers_new, soupLib.handle,
                 "soup_message_headers_new")
    bindOptional(soup_message_headers_append, soupLib.handle,
                 "soup_message_headers_append")
    bindOptional(soup_message_headers_get_one, soupLib.handle,
                 "soup_message_headers_get_one")
    mustBind(webkit_javascript_result_get_js_value, webkitLib.handle,
             "webkit_javascript_result_get_js_value")
    mustBind(jsc_value_to_string, jscLib.handle, "jsc_value_to_string")
    mustBind(webkit_web_context_get_cookie_manager, webkitLib.handle,
             "webkit_web_context_get_cookie_manager")
    mustBind(webkit_cookie_manager_delete_all_cookies, webkitLib.handle,
             "webkit_cookie_manager_delete_all_cookies")
    mustBind(webkit_cookie_manager_add_cookie, webkitLib.handle,
             "webkit_cookie_manager_add_cookie")
    bindOptional(webkit_cookie_manager_get_all_cookies, webkitLib.handle,
                 "webkit_cookie_manager_get_all_cookies")
    bindOptional(webkit_cookie_manager_get_all_cookies_finish, webkitLib.handle,
                 "webkit_cookie_manager_get_all_cookies_finish")
    mustBind(soup_cookie_new, soupLib.handle, "soup_cookie_new")
    mustBind(soup_cookie_get_name, soupLib.handle, "soup_cookie_get_name")
    mustBind(soup_cookie_get_value, soupLib.handle, "soup_cookie_get_value")
    mustBind(soup_cookie_get_domain, soupLib.handle, "soup_cookie_get_domain")
    mustBind(soup_cookie_get_path, soupLib.handle, "soup_cookie_get_path")
    mustBind(soup_cookie_get_secure, soupLib.handle, "soup_cookie_get_secure")
    mustBind(soup_cookie_get_http_only, soupLib.handle,
             "soup_cookie_get_http_only")
    mustBind(soup_cookie_free, soupLib.handle, "soup_cookie_free")
  except BackendError:
    return false
  webkitAvailable = true
  result = true
