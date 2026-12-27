## Dynamic bindings for GTK3, GDK3, and X11/XTest.

import ../contract
import ./ffi_core

var
  gtk_init_check*: proc(argc: ptr cint, argv: ptr pointer): cint {.cdecl.}
  gtk_main*: proc() {.cdecl.}
  gtk_main_quit*: proc() {.cdecl.}
  gtk_main_level*: proc(): cuint {.cdecl.}
  gtk_get_current_event_time*: proc(): cuint {.cdecl.}
  gtk_window_new*: proc(kind: cint): pointer {.cdecl.}
  gtk_window_set_title*: proc(window: pointer, title: cstring) {.cdecl.}
  gtk_window_set_default_icon_from_file*: proc(filename: cstring,
                                                error: ptr pointer): cint {.cdecl.}
  gtk_window_set_default_size*: proc(window: pointer, width, height: cint) {.cdecl.}
  gtk_window_resize*: proc(window: pointer, width, height: cint) {.cdecl.}
  gtk_window_move*: proc(window: pointer, x, y: cint) {.cdecl.}
  gtk_window_get_size*: proc(window: pointer, width, height: ptr cint) {.cdecl.}
  gtk_window_get_position*: proc(window: pointer, x, y: ptr cint) {.cdecl.}
  gtk_window_present*: proc(window: pointer) {.cdecl.}
  gtk_window_iconify*: proc(window: pointer) {.cdecl.}
  gtk_window_deiconify*: proc(window: pointer) {.cdecl.}
  gtk_window_maximize*: proc(window: pointer) {.cdecl.}
  gtk_window_unmaximize*: proc(window: pointer) {.cdecl.}
  gtk_window_fullscreen*: proc(window: pointer) {.cdecl.}
  gtk_window_unfullscreen*: proc(window: pointer) {.cdecl.}
  gtk_window_is_maximized*: proc(window: pointer): cint {.cdecl.}
  gtk_window_is_active*: proc(window: pointer): cint {.cdecl.}
  gtk_window_set_keep_above*: proc(window: pointer, setting: cint) {.cdecl.}
  gtk_window_set_resizable*: proc(window: pointer, resizable: cint) {.cdecl.}
  gtk_window_set_decorated*: proc(window: pointer, decorated: cint) {.cdecl.}
  gtk_window_set_position*: proc(window: pointer, position: cint) {.cdecl.}
  gtk_window_close*: proc(window: pointer) {.cdecl.}
  gtk_window_set_transient_for*: proc(window, parent: pointer) {.cdecl.}
  gtk_window_set_modal*: proc(window: pointer, modal: cint) {.cdecl.}
  gtk_window_add_accel_group*: proc(window, group: pointer) {.cdecl.}
  gtk_window_remove_accel_group*: proc(window, group: pointer) {.cdecl.}
  gtk_widget_show_all*: proc(widget: pointer) {.cdecl.}
  gtk_widget_show*: proc(widget: pointer) {.cdecl.}
  gtk_widget_hide*: proc(widget: pointer) {.cdecl.}
  gtk_widget_destroy*: proc(widget: pointer) {.cdecl.}
  gtk_widget_queue_draw*: proc(widget: pointer) {.cdecl.}
  gtk_widget_grab_focus*: proc(widget: pointer) {.cdecl.}
  gtk_widget_has_focus*: proc(widget: pointer): cint {.cdecl.}
  gtk_widget_get_window*: proc(widget: pointer): pointer {.cdecl.}
  gtk_widget_get_allocated_width*: proc(widget: pointer): cint {.cdecl.}
  gtk_widget_get_allocated_height*: proc(widget: pointer): cint {.cdecl.}
  gtk_widget_add_events*: proc(widget: pointer, events: cint) {.cdecl.}
  gtk_widget_set_can_focus*: proc(widget: pointer, canFocus: cint) {.cdecl.}
  gtk_widget_set_sensitive*: proc(widget: pointer, sensitive: cint) {.cdecl.}
  gtk_widget_get_sensitive*: proc(widget: pointer): cint {.cdecl.}
  gtk_widget_get_visible*: proc(widget: pointer): cint {.cdecl.}
  gtk_widget_get_style_context*: proc(widget: pointer): pointer {.cdecl.}
  gtk_widget_add_accelerator*: proc(widget: pointer, signalName: cstring,
                                    group: pointer, key: cuint,
                                    modifiers: cuint, flags: cuint) {.cdecl.}
  gtk_drawing_area_new*: proc(): pointer {.cdecl.}
  gtk_container_add*: proc(container, child: pointer) {.cdecl.}
  gtk_box_new*: proc(orientation, spacing: cint): pointer {.cdecl.}
  gtk_box_pack_start*: proc(box, child: pointer, expand, fill: cint,
                            padding: cuint) {.cdecl.}
  gtk_box_reorder_child*: proc(box, child: pointer, position: cint) {.cdecl.}
  gtk_menu_bar_new*: proc(): pointer {.cdecl.}
  gtk_menu_new*: proc(): pointer {.cdecl.}
  gtk_menu_item_new_with_label*: proc(label: cstring): pointer {.cdecl.}
  gtk_check_menu_item_new_with_label*: proc(label: cstring): pointer {.cdecl.}
  gtk_separator_menu_item_new*: proc(): pointer {.cdecl.}
  gtk_menu_item_set_submenu*: proc(item, submenu: pointer) {.cdecl.}
  gtk_menu_shell_append*: proc(shell, child: pointer) {.cdecl.}
  gtk_check_menu_item_set_active*: proc(item: pointer, active: cint) {.cdecl.}
  gtk_check_menu_item_get_active*: proc(item: pointer): cint {.cdecl.}
  gtk_menu_item_activate*: proc(item: pointer) {.cdecl.}
  gtk_status_icon_new*: proc(): pointer {.cdecl.}
  gtk_status_icon_new_from_file*: proc(filename: cstring): pointer {.cdecl.}
  gtk_status_icon_set_from_icon_name*: proc(icon: pointer, name: cstring) {.cdecl.}
  gtk_status_icon_set_title*: proc(icon: pointer, title: cstring) {.cdecl.}
  gtk_status_icon_set_tooltip_text*: proc(icon: pointer, text: cstring) {.cdecl.}
  gtk_status_icon_set_visible*: proc(icon: pointer, visible: cint) {.cdecl.}
  gtk_menu_popup*: proc(menu: pointer, parentShell, parentItem: pointer,
                        positionFunc: pointer, data: pointer,
                        button: cuint, activateTime: cuint) {.cdecl.}
  gtk_menu_popup_at_pointer*: proc(menu, triggerEvent: pointer) {.cdecl.}
  gtk_accel_group_new*: proc(): pointer {.cdecl.}
  gtk_im_multicontext_new*: proc(): pointer {.cdecl.}
  gtk_im_context_set_client_window*: proc(context, window: pointer) {.cdecl.}
  gtk_im_context_focus_in*: proc(context: pointer) {.cdecl.}
  gtk_im_context_focus_out*: proc(context: pointer) {.cdecl.}
  gtk_im_context_reset*: proc(context: pointer) {.cdecl.}
  gtk_im_context_filter_keypress*: proc(context, event: pointer): cint {.cdecl.}
  gtk_im_context_get_preedit_string*: proc(context: pointer,
                                           text: ptr cstring,
                                           attrs: ptr pointer,
                                           cursorPos: ptr cint) {.cdecl.}
  gtk_im_context_set_surrounding*: proc(context: pointer, text: cstring,
                                        length, cursorIndex: cint) {.cdecl.}
  gdk_window_set_cursor*: proc(window, cursor: pointer) {.cdecl.}
  gdk_cursor_new_from_name*: proc(display: pointer, name: cstring): pointer {.cdecl.}
  gtk_im_context_set_cursor_location*: proc(context: pointer,
                                            area: ptr GdkRectangle) {.cdecl.}
  gtk_im_context_set_use_preedit*: proc(context: pointer, usePreedit: cint) {.cdecl.}
  gtk_settings_get_default*: proc(): pointer {.cdecl.}
  gtk_style_context_get_color*: proc(context: pointer, state: cuint,
                                     color: ptr GdkRGBA) {.cdecl.}
  gtk_style_context_get_background_color*: proc(context: pointer, state: cuint,
                                                color: ptr GdkRGBA) {.cdecl.}
  gtk_file_chooser_native_new*: proc(title: cstring, parent: pointer,
                                     action: cint, acceptLabel,
                                     cancelLabel: cstring): pointer {.cdecl.}
  gtk_native_dialog_run*: proc(dialog: pointer): cint {.cdecl.}
  gtk_native_dialog_destroy*: proc(dialog: pointer) {.cdecl.}
  gtk_file_chooser_set_current_folder*: proc(chooser: pointer,
                                             folder: cstring): cint {.cdecl.}
  gtk_file_chooser_set_current_name*: proc(chooser: pointer, name: cstring) {.cdecl.}
  gtk_file_chooser_set_select_multiple*: proc(chooser: pointer,
                                              multiple: cint) {.cdecl.}
  gtk_file_chooser_get_filename*: proc(chooser: pointer): cstring {.cdecl.}
  gtk_file_chooser_get_filenames*: proc(chooser: pointer): ptr GSList {.cdecl.}
  gtk_file_chooser_add_filter*: proc(chooser, filter: pointer) {.cdecl.}
  gtk_file_filter_new*: proc(): pointer {.cdecl.}
  gtk_file_filter_set_name*: proc(filter: pointer, name: cstring) {.cdecl.}
  gtk_file_filter_add_pattern*: proc(filter: pointer, pattern: cstring) {.cdecl.}
  gtk_dialog_new*: proc(): pointer {.cdecl.}
  gtk_dialog_add_button*: proc(dialog: pointer, label: cstring,
                                response: cint): pointer {.cdecl.}
  gtk_dialog_run*: proc(dialog: pointer): cint {.cdecl.}
  gtk_dialog_get_content_area*: proc(dialog: pointer): pointer {.cdecl.}
  gtk_label_new*: proc(text: cstring): pointer {.cdecl.}
  gtk_label_set_line_wrap*: proc(label: pointer, wrap: cint) {.cdecl.}
  gtk_label_set_max_width_chars*: proc(label: pointer, count: cint) {.cdecl.}
  gtk_clipboard_get*: proc(selection: pointer): pointer {.cdecl.}
  gtk_clipboard_set_text*: proc(clipboard: pointer, text: cstring,
                                length: cint) {.cdecl.}
  gtk_clipboard_wait_for_text*: proc(clipboard: pointer): cstring {.cdecl.}
  gtk_clipboard_wait_for_image*: proc(clipboard: pointer): pointer {.cdecl.}
  gtk_clipboard_set_image*: proc(clipboard, image: pointer) {.cdecl.}
  gtk_clipboard_clear*: proc(clipboard: pointer) {.cdecl.}
  gtk_clipboard_wait_for_contents*: proc(clipboard, target: pointer): pointer {.cdecl.}
  gtk_clipboard_set_with_data*: proc(clipboard: pointer,
                                     targets: ptr GtkTargetEntry,
                                     count: cuint, getFunc: pointer,
                                     clearFunc: pointer, data: pointer): cint {.cdecl.}
  gtk_selection_data_set*: proc(data: pointer, typ: pointer, format: cint,
                                bytes: ptr uint8, length: cint): cint {.cdecl.}
  gtk_selection_data_get_data*: proc(data: pointer): ptr uint8 {.cdecl.}
  gtk_selection_data_get_length*: proc(data: pointer): cint {.cdecl.}
  gtk_selection_data_free*: proc(data: pointer) {.cdecl.}
  gtk_selection_data_get_uris*: proc(data: pointer): cstringArray {.cdecl.}
  gtk_selection_data_get_text*: proc(data: pointer): cstring {.cdecl.}
  gtk_drag_dest_set*: proc(widget: pointer, flags: cint, targets: ptr GtkTargetEntry,
                          count, actions: cint) {.cdecl.}
  gtk_drag_dest_find_target*: proc(widget, context, targets: pointer): pointer {.cdecl.}
  gtk_drag_get_data*: proc(widget, context, target: pointer, time: cuint) {.cdecl.}
  gtk_drag_finish*: proc(context: pointer, success, delete: cint, time: cuint) {.cdecl.}

  gdk_screen_get_default*: proc(): pointer {.cdecl.}
  gdk_screen_get_n_monitors*: proc(screen: pointer): cint {.cdecl.}
  gdk_screen_get_monitor_geometry*: proc(screen: pointer, monitor: cint,
                                         rect: ptr GdkRectangle) {.cdecl.}
  gdk_screen_get_monitor_workarea*: proc(screen: pointer, monitor: cint,
                                         rect: ptr GdkRectangle) {.cdecl.}
  gdk_screen_get_monitor_scale_factor*: proc(screen: pointer,
                                             monitor: cint): cint {.cdecl.}
  gdk_screen_get_primary_monitor*: proc(screen: pointer): cint {.cdecl.}
  gdk_screen_get_monitor_model*: proc(screen: pointer, monitor: cint): cstring {.cdecl.}
  gdk_screen_get_monitor_plug_name*: proc(screen: pointer, monitor: cint): cstring {.cdecl.}
  gdk_screen_get_display*: proc(screen: pointer): pointer {.cdecl.}
  gdk_display_get_default*: proc(): pointer {.cdecl.}
  gdk_display_get_default_seat*: proc(display: pointer): pointer {.cdecl.}
  gdk_seat_get_pointer*: proc(seat: pointer): pointer {.cdecl.}
  gdk_device_get_position*: proc(device: pointer, screen: ptr pointer,
                                 x, y: ptr cint): cint {.cdecl.}
  gdk_event_get_event_type*: proc(event: pointer): cint {.cdecl.}
  gdk_event_get_coords*: proc(event: pointer, x, y: ptr cdouble): cint {.cdecl.}
  gdk_event_get_keyval*: proc(event: pointer, keyval: ptr cuint): cint {.cdecl.}
  gdk_event_get_state*: proc(event: pointer, state: ptr cuint): cint {.cdecl.}
  gdk_event_get_scroll_deltas*: proc(event: pointer, dx, dy: ptr cdouble): cint {.cdecl.}
  gdk_event_get_scroll_direction*: proc(event: pointer,
                                        direction: ptr cint): cint {.cdecl.}
  gdk_event_get_button*: proc(event: pointer, button: ptr cuint): cint {.cdecl.}
  gdk_keyval_name*: proc(keyval: cuint): cstring {.cdecl.}
  gdk_keyval_to_unicode*: proc(keyval: cuint): uint32 {.cdecl.}
  gdk_unicode_to_keyval*: proc(wc: uint32): cuint {.cdecl.}
  gdk_atom_intern*: proc(name: cstring, onlyIfExists: cint): pointer {.cdecl.}
  gdk_window_get_state*: proc(window: pointer): cint {.cdecl.}
  gdk_window_get_scale_factor*: proc(window: pointer): cint {.cdecl.}
  gdk_window_is_visible*: proc(window: pointer): cint {.cdecl.}
  gdk_get_default_root_window*: proc(): pointer {.cdecl.}
  gdk_window_add_filter*: proc(window, filter, data: pointer) {.cdecl.}
  gdk_window_remove_filter*: proc(window, filter, data: pointer) {.cdecl.}
  gdk_x11_display_get_type*: proc(): culong {.cdecl.}
  gdk_x11_display_get_xdisplay*: proc(display: pointer): pointer {.cdecl.}
  gdk_x11_get_default_root_xwindow*: proc(): culong {.cdecl.}
  XKeysymToKeycode*: proc(display: pointer, keysym: culong): uint8 {.cdecl.}
  XGrabKey*: proc(display: pointer, keycode: cint, modifiers: cuint,
                  grabWindow: culong, ownerEvents: cint,
                  pointerMode, keyboardMode: cint): cint {.cdecl.}
  XUngrabKey*: proc(display: pointer, keycode: cint, modifiers: cuint,
                    grabWindow: culong): cint {.cdecl.}
  XSync*: proc(display: pointer, discardEvents: cint): cint {.cdecl.}
  XSetErrorHandler*: proc(handler: pointer): pointer {.cdecl.}
  XTestFakeKeyEvent*: proc(display: pointer, keycode: cuint, isPress: cint,
                           delay: culong): cint {.cdecl.}

proc ensureGtk*() =
  ## Loads GTK3 and its GObject/GDK dependencies. Call before any window or
  ## desktop API operation.
  if gtk4Loaded:
    raise newException(BackendError, "GTK4 already loaded")
  if gtkLoaded:
    return
  ensureCore()
  glibLib = openGroup("libglib-2.0.so.0|libglib-2.0.so")
  if glibLib.handle == nil:
    raise loadFailed("libglib-2.0.so.0")
  gobjectLib = openGroup("libgobject-2.0.so.0|libgobject-2.0.so")
  if gobjectLib.handle == nil:
    raise loadFailed("libgobject-2.0.so.0")
  gioLib = openGroup("libgio-2.0.so.0|libgio-2.0.so")
  if gioLib.handle == nil:
    raise loadFailed("libgio-2.0.so.0")
  gdkLib = openGroup("libgdk-3.so.0|libgdk-3.so")
  if gdkLib.handle == nil:
    raise loadFailed("libgdk-3.so.0")
  gtkLib = openGroup("libgtk-3.so.0|libgtk-3.so")
  if gtkLib.handle == nil:
    raise loadFailed("libgtk-3.so.0")

  bindAll(glibLib.handle,
    g_free, g_malloc0, g_list_free, g_slist_free, g_idle_add, g_source_remove,
    g_timeout_add, g_main_context_default, g_main_context_iteration,
    g_main_context_wakeup, g_unix_fd_add, g_bytes_new, g_bytes_unref,
    g_variant_type_new, g_variant_type_free, g_variant_builder_new,
    g_variant_builder_unref, g_variant_builder_end, g_variant_builder_add,
    g_variant_new_string, g_variant_new_object_path, g_variant_new_int64,
    g_variant_new_uint64, g_variant_new_int32, g_variant_new_uint32,
    g_variant_new_boolean, g_variant_new_double, g_variant_new_tuple,
    g_variant_get_child_value, g_variant_get_string, g_variant_get_int64,
    g_variant_get_uint64, g_variant_get_uint32, g_variant_get_type_string,
    g_variant_unref)
  bindOptional(g_utf8_validate, glibLib.handle, "g_utf8_validate")

  bindAll(gobjectLib.handle,
    g_object_unref, g_object_ref, g_object_set, g_signal_connect_data,
    g_signal_handlers_disconnect_matched, g_type_check_instance_is_a)

  bindAll(gioLib.handle,
    g_unix_input_stream_new, g_memory_input_stream_new_from_bytes,
    g_bus_get_sync, g_bus_own_name_on_connection, g_bus_unown_name,
    g_dbus_node_info_new_for_xml, g_dbus_node_info_lookup_interface,
    g_dbus_node_info_unref, g_dbus_connection_register_object,
    g_dbus_connection_unregister_object, g_dbus_connection_emit_signal,
    g_dbus_connection_call_sync, g_dbus_method_invocation_return_value,
    g_dbus_method_invocation_return_dbus_error, g_dbus_method_invocation_get_parameters)

  bindAll(gdkLib.handle,
    gdk_screen_get_default, gdk_screen_get_n_monitors, gdk_screen_get_monitor_geometry,
    gdk_screen_get_monitor_workarea, gdk_screen_get_monitor_scale_factor,
    gdk_screen_get_primary_monitor, gdk_screen_get_display, gdk_display_get_default,
    gdk_display_get_default_seat, gdk_seat_get_pointer, gdk_device_get_position,
    gdk_event_get_event_type, gdk_event_get_coords, gdk_event_get_keyval,
    gdk_event_get_state, gdk_event_get_scroll_deltas, gdk_event_get_scroll_direction,
    gdk_event_get_button, gdk_keyval_name, gdk_keyval_to_unicode,
    gdk_unicode_to_keyval, gdk_atom_intern, gdk_window_get_state,
    gdk_window_get_scale_factor, gdk_window_is_visible,
    gdk_get_default_root_window, gdk_window_add_filter, gdk_window_remove_filter)
  bindAllOptional(gdkLib.handle,
    gdk_screen_get_monitor_model, gdk_screen_get_monitor_plug_name,
    gdk_x11_display_get_type, gdk_x11_display_get_xdisplay,
    gdk_x11_get_default_root_xwindow, gdk_window_set_cursor,
    gdk_cursor_new_from_name)

  bindAll(gtkLib.handle,
    gtk_init_check, gtk_main, gtk_main_quit, gtk_main_level,
    gtk_get_current_event_time, gtk_window_new, gtk_window_set_title,
    gtk_window_set_default_size, gtk_window_resize, gtk_window_move,
    gtk_window_get_size, gtk_window_get_position, gtk_window_present,
    gtk_window_iconify, gtk_window_deiconify, gtk_window_maximize,
    gtk_window_unmaximize, gtk_window_fullscreen, gtk_window_unfullscreen,
    gtk_window_is_maximized, gtk_window_is_active, gtk_window_set_keep_above,
    gtk_window_set_resizable, gtk_window_set_decorated, gtk_window_set_position,
    gtk_window_close, gtk_window_set_transient_for, gtk_window_set_modal,
    gtk_window_add_accel_group, gtk_window_remove_accel_group,
    gtk_widget_show_all, gtk_widget_show, gtk_widget_hide, gtk_widget_destroy,
    gtk_widget_queue_draw, gtk_widget_grab_focus, gtk_widget_has_focus,
    gtk_widget_get_window, gtk_widget_get_allocated_width,
    gtk_widget_get_allocated_height, gtk_widget_add_events,
    gtk_widget_set_can_focus, gtk_widget_set_sensitive, gtk_widget_get_sensitive,
    gtk_widget_get_visible, gtk_widget_get_style_context,
    gtk_widget_add_accelerator, gtk_drawing_area_new, gtk_container_add,
    gtk_box_new, gtk_box_pack_start, gtk_box_reorder_child, gtk_menu_bar_new,
    gtk_menu_new, gtk_menu_item_new_with_label, gtk_check_menu_item_new_with_label,
    gtk_separator_menu_item_new, gtk_menu_item_set_submenu, gtk_menu_shell_append,
    gtk_check_menu_item_set_active, gtk_check_menu_item_get_active,
    gtk_menu_item_activate, gtk_status_icon_new, gtk_status_icon_set_from_icon_name,
    gtk_status_icon_set_tooltip_text, gtk_status_icon_set_visible, gtk_menu_popup,
    gtk_accel_group_new, gtk_im_multicontext_new, gtk_im_context_set_client_window,
    gtk_im_context_focus_in, gtk_im_context_focus_out, gtk_im_context_reset,
    gtk_im_context_filter_keypress, gtk_im_context_get_preedit_string,
    gtk_im_context_set_surrounding, gtk_im_context_set_cursor_location,
    gtk_im_context_set_use_preedit, gtk_settings_get_default,
    gtk_file_chooser_native_new, gtk_native_dialog_run, gtk_native_dialog_destroy,
    gtk_file_chooser_set_current_folder, gtk_file_chooser_set_current_name,
    gtk_file_chooser_set_select_multiple, gtk_file_chooser_get_filename,
    gtk_file_chooser_get_filenames, gtk_file_chooser_add_filter,
    gtk_file_filter_new, gtk_file_filter_set_name, gtk_file_filter_add_pattern,
    gtk_dialog_new, gtk_dialog_add_button, gtk_dialog_run,
    gtk_dialog_get_content_area, gtk_label_new, gtk_label_set_line_wrap,
    gtk_label_set_max_width_chars, gtk_clipboard_get, gtk_clipboard_set_text,
    gtk_clipboard_wait_for_text, gtk_clipboard_wait_for_image,
    gtk_clipboard_set_image, gtk_clipboard_clear, gtk_clipboard_wait_for_contents,
    gtk_clipboard_set_with_data, gtk_selection_data_set,
    gtk_selection_data_get_data, gtk_selection_data_get_length,
    gtk_selection_data_free, gtk_selection_data_get_uris,
    gtk_selection_data_get_text, gtk_drag_dest_set, gtk_drag_dest_find_target,
    gtk_drag_get_data, gtk_drag_finish)
  bindAllOptional(gtkLib.handle,
    gtk_window_set_default_icon_from_file, gtk_status_icon_new_from_file,
    gtk_status_icon_set_title, gtk_menu_popup_at_pointer,
    gtk_style_context_get_color, gtk_style_context_get_background_color)

  gtkLoaded = true

proc ensureX11*(): bool =
  ## Loads libX11 for global shortcuts. Returns false on a non-X11 GDK
  ## backend (Wayland) or when the library is unavailable.
  if x11Checked:
    return x11Available
  x11Checked = true
  ensureGtk()
  x11Lib = openGroup("libX11.so.6|libX11.so")
  if x11Lib.handle == nil:
    return false
  try:
    bindAll(x11Lib.handle,
      XKeysymToKeycode, XGrabKey, XUngrabKey, XSync, XSetErrorHandler)
  except BackendError:
    return false
  xtstLib = openGroup("libXtst.so.6|libXtst.so")
  if xtstLib.handle != nil:
    bindOptional(XTestFakeKeyEvent, xtstLib.handle, "XTestFakeKeyEvent")
  let display = gdk_display_get_default()
  if display == nil or gdk_x11_display_get_type == nil or
      gdk_x11_display_get_xdisplay == nil or
      gdk_x11_get_default_root_xwindow == nil:
    return false
  if g_type_check_instance_is_a(display,
                                gdk_x11_display_get_type()) == 0:
    return false
  if gdk_x11_display_get_xdisplay(display) == nil:
    return false
  x11Available = true
  result = true
