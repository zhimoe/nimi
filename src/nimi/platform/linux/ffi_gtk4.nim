## Dynamic bindings for GTK4 (>= 4.14), GDK4, GIO menus/dialogs,
## WebKitGTK 6.0, and libsoup 3.
##
## WebKitGTK 6.0 / libsoup 3 are lazy-loaded only when a
## WebView or cookie store is actually requested.

import std/dynlib
import ./ffi_glib
import ../[contract, firewall]

export firewall

type
  GtkTickCallback* = proc(widget, clock, data: pointer): cint {.cdecl.}
  GtkDrawingAreaDrawFunc* = proc(area, cr: pointer, w, h: cint, data: pointer) {.cdecl.}

  GError* = object
    domain*: uint32
    code*: cint
    message*: cstring

const
  GTypeString* = culong(16 shl 2) # G_TYPE_STRING

var
  gtk4Lib*, web6Lib*, soup3Lib*: LibHandle
  web6Checked*, web6Available*: bool
  callbackFailure*: ref CatchableError

# --- GLib / GObject / GIO (additional GTK4 symbols) ------------------------

var
  g_main_context_find_source_by_id*: proc(ctx: pointer, id: cuint): pointer {.cdecl.}
  g_signal_handler_disconnect*: proc(obj: pointer, id: culong) {.cdecl.}
  g_object_new*: proc(objType: culong, firstProp: cstring): pointer {.cdecl, varargs.}
  g_object_get*: proc(obj: pointer, firstProp: cstring) {.cdecl, varargs.}
  g_value_get_string*: proc(val: pointer): cstring {.cdecl.}
  g_value_get_boxed*: proc(val: pointer): pointer {.cdecl.}
  g_bytes_get_data*: proc(bytes: pointer, size: ptr csize_t): pointer {.cdecl.}

  g_cancellable_new*: proc(): pointer {.cdecl.}
  g_cancellable_cancel*: proc(c: pointer) {.cdecl.}
  g_cancellable_is_cancelled*: proc(c: pointer): cint {.cdecl.}
  g_file_new_for_path*: proc(path: cstring): pointer {.cdecl.}
  g_file_get_path*: proc(file: pointer): cstring {.cdecl.}
  g_input_stream_read_bytes_async*: proc(stream: pointer, count: csize_t, ioPriority: cint,
                                         cancellable: pointer, cb: GAsyncReadyCallback,
                                         data: pointer) {.cdecl.}
  g_input_stream_read_bytes_finish*: proc(stream, res: pointer, error: ptr pointer): pointer {.cdecl.}
  g_list_model_get_n_items*: proc(model: pointer): cuint {.cdecl.}
  g_list_model_get_item*: proc(model: pointer, pos: cuint): pointer {.cdecl.}
  g_list_store_new*: proc(itemType: culong): pointer {.cdecl.}
  g_list_store_append*: proc(store, item: pointer) {.cdecl.}

  g_menu_new*: proc(): pointer {.cdecl.}
  g_menu_append*: proc(menu: pointer, label, action: cstring) {.cdecl.}
  g_menu_append_submenu*: proc(menu: pointer, label: cstring, submenu: pointer) {.cdecl.}
  g_menu_append_section*: proc(menu: pointer, label: cstring, section: pointer) {.cdecl.}
  g_simple_action_group_new*: proc(): pointer {.cdecl.}
  g_simple_action_new*: proc(name: cstring, paramType: pointer): pointer {.cdecl.}
  g_simple_action_new_stateful*: proc(name: cstring, paramType, state: pointer): pointer {.cdecl.}
  g_simple_action_set_enabled*: proc(action: pointer, enabled: cint) {.cdecl.}
  g_simple_action_set_state*: proc(action, state: pointer) {.cdecl.}
  g_action_map_add_action*: proc(map, action: pointer) {.cdecl.}

# --- GTK4 / GDK4 -----------------------------------------------------------

var
  gtk_init_check*: proc(): cint {.cdecl.}
  gtk_check_version*: proc(major, minor, micro: cuint): cstring {.cdecl.}
  gtk_settings_get_default*: proc(): pointer {.cdecl.}

  gtk_window_new*: proc(): pointer {.cdecl.}
  gtk_window_set_title*: proc(win: pointer, title: cstring) {.cdecl.}
  gtk_window_set_default_size*: proc(win: pointer, w, h: cint) {.cdecl.}
  gtk_window_set_child*: proc(win, child: pointer) {.cdecl.}
  gtk_window_set_resizable*: proc(win: pointer, value: cint) {.cdecl.}
  gtk_window_present*: proc(win: pointer) {.cdecl.}
  gtk_window_close*: proc(win: pointer) {.cdecl.}
  gtk_window_destroy*: proc(win: pointer) {.cdecl.}
  gtk_window_is_active*: proc(win: pointer): cint {.cdecl.}
  gtk_window_minimize*: proc(win: pointer) {.cdecl.}
  gtk_window_unminimize*: proc(win: pointer) {.cdecl.}
  gtk_window_maximize*: proc(win: pointer) {.cdecl.}
  gtk_window_unmaximize*: proc(win: pointer) {.cdecl.}
  gtk_window_is_maximized*: proc(win: pointer): cint {.cdecl.}
  gtk_window_fullscreen*: proc(win: pointer) {.cdecl.}
  gtk_window_unfullscreen*: proc(win: pointer) {.cdecl.}
  gtk_window_is_fullscreen*: proc(win: pointer): cint {.cdecl.}
  gtk_window_set_transient_for*: proc(win, parent: pointer) {.cdecl.}
  gtk_window_set_modal*: proc(win: pointer, modal: cint) {.cdecl.}

  gtk_box_new*: proc(orientation: cint, spacing: cint): pointer {.cdecl.}
  gtk_box_append*: proc(box, child: pointer) {.cdecl.}
  gtk_box_prepend*: proc(box, child: pointer) {.cdecl.}
  gtk_box_remove*: proc(box, child: pointer) {.cdecl.}

  gtk_drawing_area_new*: proc(): pointer {.cdecl.}
  gtk_drawing_area_set_draw_func*: proc(area: pointer, fn: GtkDrawingAreaDrawFunc,
                                        data, destroy: pointer) {.cdecl.}

  gtk_widget_set_visible*: proc(widget: pointer, value: cint) {.cdecl.}
  gtk_widget_get_visible*: proc(widget: pointer): cint {.cdecl.}
  gtk_widget_set_hexpand*: proc(widget: pointer, expand: cint) {.cdecl.}
  gtk_widget_set_vexpand*: proc(widget: pointer, expand: cint) {.cdecl.}
  gtk_overlay_new*, gtk_picture_new*: proc(): pointer {.cdecl.}
  gtk_overlay_set_child*, gtk_overlay_add_overlay*, gtk_picture_set_paintable*: proc(widget, child: pointer) {.cdecl.}
  gtk_widget_set_can_target*, gtk_picture_set_content_fit*: proc(widget: pointer, value: cint) {.cdecl.}
  gtk_widget_set_focusable*: proc(widget: pointer, focusable: cint) {.cdecl.}
  gtk_widget_grab_focus*: proc(widget: pointer): cint {.cdecl.}
  gtk_widget_get_width*: proc(widget: pointer): cint {.cdecl.}
  gtk_widget_get_height*: proc(widget: pointer): cint {.cdecl.}
  gtk_widget_get_scale_factor*: proc(widget: pointer): cint {.cdecl.}
  gtk_widget_queue_draw*: proc(widget: pointer) {.cdecl.}
  gtk_widget_add_controller*: proc(widget, controller: pointer) {.cdecl.}
  gtk_widget_set_cursor_from_name*: proc(widget: pointer, name: cstring) {.cdecl.}
  gtk_widget_set_parent*: proc(widget, parent: pointer) {.cdecl.}
  gtk_widget_unparent*: proc(widget: pointer) {.cdecl.}
  gtk_widget_add_tick_callback*: proc(widget: pointer, fn: GtkTickCallback,
                                      data, notify: pointer): cuint {.cdecl.}
  gtk_widget_remove_tick_callback*: proc(widget: pointer, id: cuint) {.cdecl.}
  gtk_widget_insert_action_group*: proc(widget: pointer, name: cstring, group: pointer) {.cdecl.}
  gtk_accessible_update_property*: proc(accessible: pointer, firstProp: cint) {.cdecl, varargs.}

  # Event controllers & gestures
  gtk_event_controller_key_new*: proc(): pointer {.cdecl.}
  gtk_event_controller_key_set_im_context*: proc(ctrl, im: pointer) {.cdecl.}
  gtk_event_controller_motion_new*: proc(): pointer {.cdecl.}
  gtk_event_controller_scroll_new*: proc(flags: cuint): pointer {.cdecl.}
  gtk_event_controller_focus_new*: proc(): pointer {.cdecl.}
  gtk_event_controller_get_current_event_state*: proc(ctrl: pointer): cuint {.cdecl.}
  gtk_gesture_click_new*: proc(): pointer {.cdecl.}
  gtk_gesture_single_set_button*: proc(gesture: pointer, button: cuint) {.cdecl.}
  gtk_gesture_single_get_current_button*: proc(gesture: pointer): cuint {.cdecl.}

  # DropTarget & IME
  gtk_drop_target_new*: proc(gtype: culong, actions: cuint): pointer {.cdecl.}
  gtk_drop_target_set_gtypes*: proc(target: pointer, types: ptr culong, nTypes: csize_t) {.cdecl.}
  gdk_file_list_get_type*: proc(): culong {.cdecl.}
  gdk_file_list_get_files*: proc(fileList: pointer): ptr GSList {.cdecl.}

  gtk_im_multicontext_new*: proc(): pointer {.cdecl.}
  gtk_im_context_set_client_widget*: proc(ctx, widget: pointer) {.cdecl.}
  gtk_im_context_set_use_preedit*: proc(ctx: pointer, usePreedit: cint) {.cdecl.}
  gtk_im_context_get_preedit_string*: proc(ctx: pointer, text: ptr cstring,
                                           attrs: ptr pointer, cursorPos: ptr cint) {.cdecl.}
  gtk_im_context_set_cursor_location*: proc(ctx: pointer, area: ptr GdkRectangle) {.cdecl.}
  gtk_im_context_set_surrounding_with_selection*: proc(ctx: pointer, text: cstring,
                                                     len, cursor, anchor: cint) {.cdecl.}
  gtk_im_context_focus_in*: proc(ctx: pointer) {.cdecl.}
  gtk_im_context_focus_out*: proc(ctx: pointer) {.cdecl.}
  gtk_im_context_reset*: proc(ctx: pointer) {.cdecl.}

  # Popover menus
  gtk_popover_menu_bar_new_from_model*: proc(model: pointer): pointer {.cdecl.}
  gtk_popover_menu_new_from_model*: proc(model: pointer): pointer {.cdecl.}
  gtk_popover_set_pointing_to*: proc(popover: pointer, rect: ptr GdkRectangle) {.cdecl.}
  gtk_popover_popup*: proc(popover: pointer) {.cdecl.}
  gtk_popover_popdown*: proc(popover: pointer) {.cdecl.}

  # FileDialog & AlertDialog (GTK 4.10+)
  gtk_file_dialog_new*: proc(): pointer {.cdecl.}
  gtk_file_dialog_set_title*: proc(dialog: pointer, title: cstring) {.cdecl.}
  gtk_file_dialog_set_modal*: proc(dialog: pointer, modal: cint) {.cdecl.}
  gtk_file_dialog_set_initial_folder*: proc(dialog, folder: pointer) {.cdecl.}
  gtk_file_dialog_set_initial_name*: proc(dialog: pointer, name: cstring) {.cdecl.}
  gtk_file_dialog_set_filters*: proc(dialog, filters: pointer) {.cdecl.}
  gtk_file_dialog_open*: proc(dialog, parent, cancellable: pointer,
                              cb: GAsyncReadyCallback, data: pointer) {.cdecl.}
  gtk_file_dialog_open_finish*: proc(dialog, res: pointer, err: ptr pointer): pointer {.cdecl.}
  gtk_file_dialog_open_multiple*: proc(dialog, parent, cancellable: pointer,
                                       cb: GAsyncReadyCallback, data: pointer) {.cdecl.}
  gtk_file_dialog_open_multiple_finish*: proc(dialog, res: pointer, err: ptr pointer): pointer {.cdecl.}
  gtk_file_dialog_select_folder*: proc(dialog, parent, cancellable: pointer,
                                       cb: GAsyncReadyCallback, data: pointer) {.cdecl.}
  gtk_file_dialog_select_folder_finish*: proc(dialog, res: pointer, err: ptr pointer): pointer {.cdecl.}
  gtk_file_dialog_save*: proc(dialog, parent, cancellable: pointer,
                              cb: GAsyncReadyCallback, data: pointer) {.cdecl.}
  gtk_file_dialog_save_finish*: proc(dialog, res: pointer, err: ptr pointer): pointer {.cdecl.}
  gtk_file_filter_new*: proc(): pointer {.cdecl.}
  gtk_file_filter_get_type*: proc(): culong {.cdecl.}
  gtk_file_filter_set_name*: proc(filter: pointer, name: cstring) {.cdecl.}
  gtk_file_filter_add_pattern*: proc(filter: pointer, pattern: cstring) {.cdecl.}

  gtk_alert_dialog_new*: proc(format: cstring): pointer {.cdecl, varargs.}
  gtk_alert_dialog_set_detail*: proc(dialog: pointer, detail: cstring) {.cdecl.}
  gtk_alert_dialog_set_modal*: proc(dialog: pointer, modal: cint) {.cdecl.}
  gtk_alert_dialog_set_buttons*: proc(dialog: pointer, labels: cstringArray) {.cdecl.}
  gtk_alert_dialog_choose*: proc(dialog, parent, cancellable: pointer,
                                 cb: GAsyncReadyCallback, data: pointer) {.cdecl.}
  gtk_alert_dialog_choose_finish*: proc(dialog, res: pointer, err: ptr pointer): cint {.cdecl.}

  # GDK4 Display, Monitors, FrameClock, Keys, Clipboard, Textures, DMA-BUF
  gdk_keyval_to_unicode*: proc(key: cuint): cuint {.cdecl.}
  gdk_unicode_to_keyval*: proc(wc: cuint): cuint {.cdecl.}
  gdk_frame_clock_get_frame_time*: proc(clock: pointer): int64 {.cdecl.}
  gdk_display_get_default*: proc(): pointer {.cdecl.}
  gdk_display_get_monitors*: proc(display: pointer): pointer {.cdecl.}
  gdk_display_get_clipboard*: proc(display: pointer): pointer {.cdecl.}
  gdk_monitor_get_geometry*: proc(monitor: pointer, rect: ptr GdkRectangle) {.cdecl.}
  gdk_monitor_get_scale_factor*: proc(monitor: pointer): cint {.cdecl.}
  gdk_monitor_get_model*: proc(monitor: pointer): cstring {.cdecl.}
  gdk_monitor_get_connector*: proc(monitor: pointer): cstring {.cdecl.}

  gdk_clipboard_set_text*: proc(board: pointer, text: cstring) {.cdecl.}
  gdk_clipboard_set_texture*: proc(board, texture: pointer) {.cdecl.}
  gdk_clipboard_set_content*: proc(board, provider: pointer): cint {.cdecl.}
  gdk_clipboard_read_text_async*: proc(board, cancel: pointer, fn: GAsyncReadyCallback,
                                       data: pointer) {.cdecl.}
  gdk_clipboard_read_text_finish*: proc(board, res: pointer, error: ptr pointer): cstring {.cdecl.}
  gdk_clipboard_read_async*: proc(board: pointer, mimeTypes: cstringArray, ioPriority: cint,
                                  cancel: pointer, fn: GAsyncReadyCallback, data: pointer) {.cdecl.}
  gdk_clipboard_read_finish*: proc(board, res: pointer, outMime: ptr cstring,
                                   error: ptr pointer): pointer {.cdecl.}
  gdk_clipboard_read_texture_async*: proc(board, cancel: pointer, fn: GAsyncReadyCallback,
                                          data: pointer) {.cdecl.}
  gdk_clipboard_read_texture_finish*: proc(board, res: pointer, error: ptr pointer): pointer {.cdecl.}
  gdk_content_provider_new_for_bytes*: proc(mimeType: cstring, bytes: pointer): pointer {.cdecl.}
  gdk_texture_new_from_bytes*: proc(bytes: pointer, error: ptr pointer): pointer {.cdecl.}
  gdk_texture_save_to_png_bytes*: proc(texture: pointer): pointer {.cdecl.}
  gdk_memory_texture_new*: proc(width, height: cint, format: cint, bytes: pointer,
                                stride: csize_t): pointer {.cdecl.}

  # GdkDmabufTextureBuilder (GTK >= 4.14, optional for Vulkan zero-copy)
  gdk_dmabuf_texture_builder_new*: proc(): pointer {.cdecl.}
  gdk_dmabuf_texture_builder_set_display*: proc(builder, display: pointer) {.cdecl.}
  gdk_dmabuf_texture_builder_set_width*: proc(builder: pointer, width: cuint) {.cdecl.}
  gdk_dmabuf_texture_builder_set_height*: proc(builder: pointer, height: cuint) {.cdecl.}
  gdk_dmabuf_texture_builder_set_fourcc*: proc(builder: pointer, fourcc: uint32) {.cdecl.}
  gdk_dmabuf_texture_builder_set_modifier*: proc(builder: pointer, modifier: uint64) {.cdecl.}
  gdk_dmabuf_texture_builder_set_premultiplied*: proc(builder: pointer, premul: cint) {.cdecl.}
  gdk_dmabuf_texture_builder_set_n_planes*: proc(builder: pointer, nPlanes: cuint) {.cdecl.}
  gdk_dmabuf_texture_builder_set_fd*: proc(builder: pointer, plane: cuint, fd: cint) {.cdecl.}
  gdk_dmabuf_texture_builder_set_stride*: proc(builder: pointer, plane: cuint, stride: cuint) {.cdecl.}
  gdk_dmabuf_texture_builder_set_offset*: proc(builder: pointer, plane: cuint, offset: cuint) {.cdecl.}
  gdk_dmabuf_texture_builder_build*: proc(builder: pointer, destroy: pointer, data: pointer,
                                          error: ptr pointer): pointer {.cdecl.}

# --- WebKitGTK 6.0 + libsoup 3 (lazy-loaded) -------------------------------

var
  webkit_web_view_get_type*: proc(): culong {.cdecl.}
  webkit_web_view_new*: proc(): pointer {.cdecl.}
  webkit_web_view_load_html*: proc(view: pointer, html, base: cstring) {.cdecl.}
  webkit_web_view_load_uri*: proc(view: pointer, uri: cstring) {.cdecl.}
  webkit_web_view_get_uri*: proc(view: pointer): cstring {.cdecl.}
  webkit_web_view_get_title*: proc(view: pointer): cstring {.cdecl.}
  webkit_web_view_get_user_content_manager*: proc(view: pointer): pointer {.cdecl.}
  webkit_web_view_evaluate_javascript*: proc(view: pointer, script: cstring,
    length: int64, world, uri: cstring, cancel, callback, data: pointer) {.cdecl.}
  webkit_web_view_evaluate_javascript_finish*: proc(view, res: pointer,
    error: ptr pointer): pointer {.cdecl.}
  webkit_web_view_call_async_javascript_function*: proc(view: pointer, body: cstring,
    length: int64, arguments: pointer, world, uri: cstring, cancel: pointer,
    callback: GAsyncReadyCallback, data: pointer) {.cdecl.}
  webkit_web_view_call_async_javascript_function_finish*: proc(view, res: pointer,
    error: ptr pointer): pointer {.cdecl.}

  webkit_network_session_get_default*: proc(): pointer {.cdecl.}
  webkit_network_session_new*: proc(dataDir, cacheDir: cstring): pointer {.cdecl.}
  webkit_network_session_new_ephemeral*: proc(): pointer {.cdecl.}
  webkit_network_session_get_cookie_manager*: proc(session: pointer): pointer {.cdecl.}
  webkit_network_session_get_website_data_manager*: proc(session: pointer): pointer {.cdecl.}

  webkit_web_context_get_default*: proc(): pointer {.cdecl.}
  webkit_web_context_get_security_manager*: proc(ctx: pointer): pointer {.cdecl.}
  webkit_web_context_register_uri_scheme*: proc(ctx: pointer, scheme: cstring,
    callback, userData, destroyNotify: pointer) {.cdecl.}
  webkit_security_manager_register_uri_scheme_as_secure*: proc(mgr: pointer, scheme: cstring) {.cdecl.}
  webkit_security_manager_register_uri_scheme_as_cors_enabled*: proc(mgr: pointer, scheme: cstring) {.cdecl.}

  webkit_user_content_manager_new*: proc(): pointer {.cdecl.}
  webkit_user_content_manager_register_script_message_handler*: proc(
    manager: pointer, name, world: cstring): cint {.cdecl.}
  webkit_user_content_manager_add_script*: proc(manager, script: pointer) {.cdecl.}
  webkit_user_content_manager_remove_all_scripts*: proc(manager: pointer) {.cdecl.}
  webkit_user_script_new*: proc(source: cstring, frames, injectionTime: cint,
    allowList, blockList: ptr cstring): pointer {.cdecl.}
  webkit_user_script_unref*: proc(script: pointer) {.cdecl.}
  jsc_value_to_string*: proc(value: pointer): cstring {.cdecl.}

  webkit_uri_scheme_request_get_uri*: proc(req: pointer): cstring {.cdecl.}
  webkit_uri_scheme_request_get_web_view*: proc(req: pointer): pointer {.cdecl.}
  webkit_uri_scheme_request_get_http_method*: proc(req: pointer): cstring {.cdecl.}
  webkit_uri_scheme_request_get_http_headers*: proc(req: pointer): pointer {.cdecl.}
  webkit_uri_scheme_request_finish*: proc(req, stream: pointer, length: int64,
    contentType: cstring) {.cdecl.}
  webkit_uri_scheme_request_finish_with_response*: proc(req, resp: pointer) {.cdecl.}
  webkit_uri_scheme_response_new*: proc(stream: pointer, length: int64): pointer {.cdecl.}
  webkit_uri_scheme_response_set_status*: proc(resp: pointer, code: cuint, reason: cstring) {.cdecl.}
  webkit_uri_scheme_response_set_content_type*: proc(resp: pointer, ct: cstring) {.cdecl.}
  webkit_uri_scheme_response_set_http_headers*: proc(resp, hdrs: pointer) {.cdecl.}

  webkit_policy_decision_ignore*: proc(decision: pointer) {.cdecl.}
  webkit_policy_decision_download*: proc(decision: pointer) {.cdecl.}
  webkit_navigation_policy_decision_get_navigation_action*: proc(decision: pointer): pointer {.cdecl.}
  webkit_navigation_action_get_request*: proc(action: pointer): pointer {.cdecl.}
  webkit_navigation_action_is_user_gesture*: proc(action: pointer): cint {.cdecl.}
  webkit_uri_request_get_uri*: proc(req: pointer): cstring {.cdecl.}
  webkit_response_policy_decision_is_mime_type_supported*: proc(decision: pointer): cint {.cdecl.}
  webkit_response_policy_decision_is_main_frame_main_resource*: proc(decision: pointer): cint {.cdecl.}

  webkit_permission_request_allow*: proc(req: pointer) {.cdecl.}
  webkit_permission_request_deny*: proc(req: pointer) {.cdecl.}
  webkit_user_media_permission_request_get_type*: proc(): culong {.cdecl.}
  webkit_user_media_permission_is_for_audio_device*: proc(req: pointer): cint {.cdecl.}
  webkit_user_media_permission_is_for_video_device*: proc(req: pointer): cint {.cdecl.}
  webkit_geolocation_permission_request_get_type*: proc(): culong {.cdecl.}
  webkit_notification_permission_request_get_type*: proc(): culong {.cdecl.}

  webkit_download_get_web_view*: proc(dl: pointer): pointer {.cdecl.}
  webkit_download_get_request*: proc(dl: pointer): pointer {.cdecl.}
  webkit_download_set_destination*: proc(dl: pointer, dest: cstring) {.cdecl.}
  webkit_download_cancel*: proc(dl: pointer) {.cdecl.}

  webkit_cookie_manager_get_all_cookies*: proc(mgr, cancel: pointer,
    cb: GAsyncReadyCallback, data: pointer) {.cdecl.}
  webkit_cookie_manager_get_all_cookies_finish*: proc(mgr, res: pointer,
    err: ptr pointer): ptr GList {.cdecl.}
  webkit_website_data_manager_clear*: proc(mgr: pointer, types: cuint,
    timespan: int64, cancel: pointer, cb: GAsyncReadyCallback, data: pointer) {.cdecl.}
  webkit_website_data_manager_clear_finish*: proc(mgr, res: pointer,
    err: ptr pointer): cint {.cdecl.}

  soup_message_new*: proc(verb, uri: cstring): pointer {.cdecl.}
  soup_message_headers_new*: proc(kind: cint): pointer {.cdecl.}
  soup_message_headers_append*: proc(hdrs: pointer, name, value: cstring) {.cdecl.}
  soup_message_headers_get_one*: proc(hdrs: pointer, name: cstring): cstring {.cdecl.}
  soup_cookie_new*: proc(name, value, domain, path: cstring, maxAge: cint): pointer {.cdecl.}
  webkit_cookie_manager_add_cookie*: proc(manager, cookie, cancel: pointer, cb: GAsyncReadyCallback, data: pointer) {.cdecl.}
  soup_cookie_get_name*: proc(c: pointer): cstring {.cdecl.}
  soup_cookie_get_value*: proc(c: pointer): cstring {.cdecl.}
  soup_cookie_get_domain*: proc(c: pointer): cstring {.cdecl.}
  soup_cookie_get_path*: proc(c: pointer): cstring {.cdecl.}
  soup_cookie_get_secure*: proc(c: pointer): cint {.cdecl.}
  soup_cookie_get_http_only*: proc(c: pointer): cint {.cdecl.}
  soup_cookie_free*: proc(c: pointer) {.cdecl.}

proc requireLibrary*(name: string): LibHandle =
  result = loadLib(name)
  if result == nil:
    raise newException(BackendError, "Linux backend: cannot load " & name)

proc requireSymbol*(lib: LibHandle, symbol: string): pointer =
  if lib == nil:
    raise newException(BackendError, "Linux backend: null library handle for " & symbol)
  result = symAddr(lib, symbol.cstring)
  if result == nil:
    raise newException(BackendError,
      "Linux backend: a runtime library is too old; symbol " & symbol & " is missing")

proc verifyGtk4Version*(err: cstring) =
  ## Validate the result of `gtk_check_version(4, 14, 0)`. Exported for A0 testing.
  if err != nil:
    raise newException(BackendError, "GTK >= 4.14 required: " & $err)

proc ensureGioForGtk4*() =
  if gioLib.handle == nil:
    gioLib = openGroup("libgio-2.0.so.0|libgio-2.0.so")
    if gioLib.handle == nil:
      raise loadFailed("libgio-2.0.so.0")
  bindAll(glibLib.handle,
    g_list_free, g_slist_free, g_main_context_default, g_main_context_iteration,
    g_main_context_wakeup, g_main_context_find_source_by_id,
    g_idle_add, g_timeout_add, g_source_remove, g_unix_fd_add,
    g_utf8_validate, g_bytes_new, g_bytes_unref, g_bytes_get_data,
    g_variant_type_new, g_variant_type_free, g_variant_builder_new,
    g_variant_builder_unref, g_variant_builder_end, g_variant_builder_add,
    g_variant_new_string, g_variant_new_object_path, g_variant_new_int64,
    g_variant_new_uint64, g_variant_new_int32, g_variant_new_uint32,
    g_variant_new_boolean, g_variant_new_double, g_variant_new_tuple,
    g_variant_get_child_value, g_variant_get_string, g_variant_get_int64,
    g_variant_get_uint64, g_variant_get_uint32, g_variant_get_int32, g_variant_get_boolean, g_variant_get_type_string,
    g_variant_unref)
  bindAll(gobjectLib.handle,
    g_object_set, g_object_get, g_object_new,
    g_signal_connect_data, g_signal_handler_disconnect,
    g_signal_handlers_disconnect_matched, g_type_check_instance_is_a,
    g_value_get_string, g_value_get_boxed)
  bindAll(gioLib.handle,
    g_unix_input_stream_new, g_memory_input_stream_new_from_bytes,
    g_cancellable_new, g_cancellable_cancel, g_cancellable_is_cancelled,
    g_file_new_for_path, g_file_get_path,
    g_input_stream_read_bytes_async, g_input_stream_read_bytes_finish,
    g_list_model_get_n_items, g_list_model_get_item,
    g_list_store_new, g_list_store_append,
    g_menu_new, g_menu_append, g_menu_append_submenu, g_menu_append_section,
    g_simple_action_group_new, g_simple_action_new, g_simple_action_new_stateful,
    g_simple_action_set_enabled, g_simple_action_set_state, g_action_map_add_action,
    g_bus_get_sync, g_bus_own_name_on_connection, g_bus_unown_name,
    g_dbus_node_info_new_for_xml, g_dbus_node_info_lookup_interface,
    g_dbus_node_info_unref, g_dbus_connection_register_object,
    g_dbus_connection_unregister_object, g_dbus_connection_emit_signal,
    g_dbus_connection_call_sync, g_dbus_method_invocation_return_value,
    g_dbus_method_invocation_return_dbus_error,
    g_dbus_method_invocation_get_parameters)

proc initGtk4*() =
  if gtk4Lib != nil: return
  ensureCore()
  ensureGioForGtk4()
  let lib = requireLibrary("libgtk-4.so.1")
  try:
    bindAll(lib, gtk_check_version, gtk_init_check)
    verifyGtk4Version(gtk_check_version(4, 14, 0))
    bindAll(lib,
      gtk_settings_get_default,
      gtk_window_new, gtk_window_set_title, gtk_window_set_default_size,
      gtk_window_set_child, gtk_window_set_resizable, gtk_window_present,
      gtk_window_close, gtk_window_destroy, gtk_window_is_active,
      gtk_window_minimize, gtk_window_unminimize, gtk_window_maximize,
      gtk_window_unmaximize, gtk_window_is_maximized, gtk_window_fullscreen,
      gtk_window_unfullscreen, gtk_window_is_fullscreen,
      gtk_window_set_transient_for, gtk_window_set_modal,
      gtk_box_new, gtk_box_append, gtk_box_prepend, gtk_box_remove,
      gtk_drawing_area_new, gtk_drawing_area_set_draw_func,
      gtk_widget_set_visible, gtk_widget_get_visible,
      gtk_widget_set_hexpand, gtk_widget_set_vexpand,
      gtk_overlay_new, gtk_picture_new, gtk_overlay_set_child, gtk_overlay_add_overlay,
      gtk_picture_set_paintable, gtk_widget_set_can_target, gtk_picture_set_content_fit,
      gtk_widget_set_focusable, gtk_widget_grab_focus,
      gtk_widget_get_width, gtk_widget_get_height, gtk_widget_get_scale_factor,
      gtk_widget_queue_draw, gtk_widget_add_controller,
      gtk_widget_set_cursor_from_name, gtk_widget_set_parent, gtk_widget_unparent,
      gtk_widget_add_tick_callback,
      gtk_widget_remove_tick_callback, gtk_widget_insert_action_group,
      gtk_event_controller_key_new, gtk_event_controller_key_set_im_context,
      gtk_event_controller_motion_new, gtk_event_controller_scroll_new,
      gtk_event_controller_focus_new, gtk_event_controller_get_current_event_state,
      gtk_gesture_click_new, gtk_gesture_single_set_button,
      gtk_gesture_single_get_current_button,
      gtk_drop_target_new, gtk_drop_target_set_gtypes,
      gdk_file_list_get_type, gdk_file_list_get_files,
      gtk_im_multicontext_new, gtk_im_context_set_client_widget,
      gtk_im_context_set_use_preedit, gtk_im_context_get_preedit_string,
      gtk_im_context_set_cursor_location, gtk_im_context_focus_in,
      gtk_im_context_focus_out, gtk_im_context_reset,
      gtk_popover_menu_bar_new_from_model, gtk_popover_menu_new_from_model,
      gtk_popover_set_pointing_to,
      gtk_popover_popup, gtk_popover_popdown,
      gtk_file_dialog_new, gtk_file_dialog_set_title, gtk_file_dialog_set_modal,
      gtk_file_dialog_set_initial_folder, gtk_file_dialog_set_initial_name,
      gtk_file_dialog_set_filters, gtk_file_dialog_open, gtk_file_dialog_open_finish,
      gtk_file_dialog_open_multiple, gtk_file_dialog_open_multiple_finish,
      gtk_file_dialog_select_folder, gtk_file_dialog_select_folder_finish,
      gtk_file_dialog_save, gtk_file_dialog_save_finish,
      gtk_file_filter_new, gtk_file_filter_get_type,
      gtk_file_filter_set_name, gtk_file_filter_add_pattern,
      gtk_alert_dialog_new, gtk_alert_dialog_set_detail,
      gtk_alert_dialog_set_modal, gtk_alert_dialog_set_buttons,
      gtk_alert_dialog_choose, gtk_alert_dialog_choose_finish,
      gdk_keyval_to_unicode, gdk_unicode_to_keyval, gdk_frame_clock_get_frame_time,
      gdk_display_get_default, gdk_display_get_monitors, gdk_display_get_clipboard,
      gdk_monitor_get_geometry, gdk_monitor_get_scale_factor,
      gdk_monitor_get_model, gdk_monitor_get_connector,
      gdk_clipboard_set_text, gdk_clipboard_set_texture, gdk_clipboard_set_content,
      gdk_clipboard_read_text_async, gdk_clipboard_read_text_finish,
      gdk_clipboard_read_async, gdk_clipboard_read_finish,
      gdk_clipboard_read_texture_async, gdk_clipboard_read_texture_finish,
      gdk_content_provider_new_for_bytes, gdk_texture_new_from_bytes,
      gdk_texture_save_to_png_bytes, gdk_memory_texture_new)
    bindAllOptional(lib,
      gtk_accessible_update_property,
      gtk_im_context_set_surrounding_with_selection,
      gdk_dmabuf_texture_builder_new, gdk_dmabuf_texture_builder_set_display,
      gdk_dmabuf_texture_builder_set_width, gdk_dmabuf_texture_builder_set_height,
      gdk_dmabuf_texture_builder_set_fourcc, gdk_dmabuf_texture_builder_set_modifier,
      gdk_dmabuf_texture_builder_set_premultiplied,
      gdk_dmabuf_texture_builder_set_n_planes, gdk_dmabuf_texture_builder_set_fd,
      gdk_dmabuf_texture_builder_set_stride, gdk_dmabuf_texture_builder_set_offset,
      gdk_dmabuf_texture_builder_build)
    if gtk_init_check() == 0:
      raise newException(BackendError, "GTK4: cannot open display")
    gtk4Lib = lib
    gtk4Loaded = true
  except:
    unloadLib(lib)
    raise

proc webLoaded*(): bool = web6Lib != nil

proc dmabufBuilderAvailable*(): bool =
  gtk4Lib != nil and gdk_dmabuf_texture_builder_new != nil and
    gdk_dmabuf_texture_builder_build != nil

proc initWeb6*() =
  if webLoaded(): return
  if soup3Lib == nil:
    soup3Lib = requireLibrary("libsoup-3.0.so.0")
    soupLib = LibGroup(name: "libsoup-3.0.so.0", handle: soup3Lib)
  bindAll(soup3Lib,
    soup_message_new, soup_message_headers_new, soup_message_headers_append,
    soup_message_headers_get_one, soup_cookie_new, soup_cookie_get_name, soup_cookie_get_value,
    soup_cookie_get_domain, soup_cookie_get_path, soup_cookie_get_secure,
    soup_cookie_get_http_only, soup_cookie_free)
  let lib = requireLibrary("libwebkitgtk-6.0.so.4")
  try:
    bindAll(lib,
      webkit_web_view_get_type, webkit_web_view_new, webkit_web_view_load_html,
      webkit_web_view_load_uri, webkit_web_view_get_uri, webkit_web_view_get_title,
      webkit_web_view_get_user_content_manager,
      webkit_web_view_evaluate_javascript, webkit_web_view_evaluate_javascript_finish,
      webkit_web_view_call_async_javascript_function,
      webkit_web_view_call_async_javascript_function_finish,
      webkit_network_session_get_default, webkit_network_session_new,
      webkit_network_session_new_ephemeral,
      webkit_network_session_get_cookie_manager,
      webkit_network_session_get_website_data_manager,
      webkit_web_context_get_default, webkit_web_context_get_security_manager,
      webkit_web_context_register_uri_scheme,
      webkit_security_manager_register_uri_scheme_as_secure,
      webkit_security_manager_register_uri_scheme_as_cors_enabled,
      webkit_user_content_manager_new,
      webkit_user_content_manager_register_script_message_handler,
      webkit_user_content_manager_add_script,
      webkit_user_content_manager_remove_all_scripts,
      webkit_user_script_new, webkit_user_script_unref, jsc_value_to_string,
      webkit_uri_scheme_request_get_uri, webkit_uri_scheme_request_get_web_view,
      webkit_uri_scheme_request_get_http_method,
      webkit_uri_scheme_request_get_http_headers,
      webkit_uri_scheme_request_finish,
      webkit_uri_scheme_request_finish_with_response,
      webkit_uri_scheme_response_new, webkit_uri_scheme_response_set_status,
      webkit_uri_scheme_response_set_content_type,
      webkit_uri_scheme_response_set_http_headers,
      webkit_policy_decision_ignore, webkit_policy_decision_download,
      webkit_navigation_policy_decision_get_navigation_action,
      webkit_navigation_action_get_request,
      webkit_navigation_action_is_user_gesture,
      webkit_uri_request_get_uri,
      webkit_response_policy_decision_is_mime_type_supported,
      webkit_response_policy_decision_is_main_frame_main_resource,
      webkit_permission_request_allow, webkit_permission_request_deny,
      webkit_user_media_permission_request_get_type,
      webkit_user_media_permission_is_for_audio_device,
      webkit_user_media_permission_is_for_video_device,
      webkit_geolocation_permission_request_get_type,
      webkit_notification_permission_request_get_type,
      webkit_download_get_web_view, webkit_download_get_request,
      webkit_download_set_destination, webkit_download_cancel,
      webkit_cookie_manager_add_cookie, webkit_cookie_manager_get_all_cookies,
      webkit_cookie_manager_get_all_cookies_finish,
      webkit_website_data_manager_clear,
      webkit_website_data_manager_clear_finish)
    web6Lib = lib
    web6Checked = true
    web6Available = true
  except:
    unloadLib(lib)
    raise

proc tryWeb6*(): bool =
  if web6Checked: return web6Available
  web6Checked = true
  try:
    initWeb6()
    web6Available = true
    true
  except CatchableError:
    web6Available = false
    false

template guardedGtk4*(body: untyped) =
  ## Keep Nim exceptions (including Defects) inside C callbacks until GLib finishes dispatching.
  try:
    body
  except CatchableError as error:
    if callbackFailure == nil: callbackFailure = error
    platformLog(pllError, "gtk4", "uncaught error: " & error.msg)
  except Exception as error:
    platformLog(pllError, "gtk4", "uncaught defect (" & $error.name & "): " & error.msg)
