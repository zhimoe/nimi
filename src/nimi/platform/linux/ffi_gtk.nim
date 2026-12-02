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

  mustBind(g_free, glibLib.handle, "g_free")
  mustBind(g_malloc0, glibLib.handle, "g_malloc0")
  mustBind(g_list_free, glibLib.handle, "g_list_free")
  mustBind(g_slist_free, glibLib.handle, "g_slist_free")
  mustBind(g_idle_add, glibLib.handle, "g_idle_add")
  mustBind(g_source_remove, glibLib.handle, "g_source_remove")
  mustBind(g_timeout_add, glibLib.handle, "g_timeout_add")
  mustBind(g_main_context_default, glibLib.handle, "g_main_context_default")
  mustBind(g_main_context_iteration, glibLib.handle, "g_main_context_iteration")
  mustBind(g_main_context_wakeup, glibLib.handle, "g_main_context_wakeup")
  mustBind(g_unix_fd_add, glibLib.handle, "g_unix_fd_add")
  bindOptional(g_utf8_validate, glibLib.handle, "g_utf8_validate")
  mustBind(g_bytes_new, glibLib.handle, "g_bytes_new")
  mustBind(g_bytes_unref, glibLib.handle, "g_bytes_unref")

  mustBind(g_object_unref, gobjectLib.handle, "g_object_unref")
  mustBind(g_object_ref, gobjectLib.handle, "g_object_ref")
  mustBind(g_object_set, gobjectLib.handle, "g_object_set")
  mustBind(g_signal_connect_data, gobjectLib.handle, "g_signal_connect_data")
  mustBind(g_signal_handlers_disconnect_matched, gobjectLib.handle,
           "g_signal_handlers_disconnect_matched")
  mustBind(g_type_check_instance_is_a, gobjectLib.handle,
           "g_type_check_instance_is_a")
  mustBind(g_unix_input_stream_new, gioLib.handle, "g_unix_input_stream_new")
  mustBind(g_memory_input_stream_new_from_bytes, gioLib.handle,
           "g_memory_input_stream_new_from_bytes")
  mustBind(g_bus_get_sync, gioLib.handle, "g_bus_get_sync")
  mustBind(g_bus_own_name_on_connection, gioLib.handle,
           "g_bus_own_name_on_connection")
  mustBind(g_bus_unown_name, gioLib.handle, "g_bus_unown_name")
  mustBind(g_dbus_node_info_new_for_xml, gioLib.handle,
           "g_dbus_node_info_new_for_xml")
  mustBind(g_dbus_node_info_lookup_interface, gioLib.handle,
           "g_dbus_node_info_lookup_interface")
  mustBind(g_dbus_node_info_unref, gioLib.handle, "g_dbus_node_info_unref")
  mustBind(g_dbus_connection_register_object, gioLib.handle,
           "g_dbus_connection_register_object")
  mustBind(g_dbus_connection_unregister_object, gioLib.handle,
           "g_dbus_connection_unregister_object")
  mustBind(g_dbus_connection_emit_signal, gioLib.handle,
           "g_dbus_connection_emit_signal")
  mustBind(g_dbus_connection_call_sync, gioLib.handle,
           "g_dbus_connection_call_sync")
  mustBind(g_dbus_method_invocation_return_value, gioLib.handle,
           "g_dbus_method_invocation_return_value")
  mustBind(g_dbus_method_invocation_return_dbus_error, gioLib.handle,
           "g_dbus_method_invocation_return_dbus_error")
  mustBind(g_dbus_method_invocation_get_parameters, gioLib.handle,
           "g_dbus_method_invocation_get_parameters")
  mustBind(g_variant_type_new, glibLib.handle, "g_variant_type_new")
  mustBind(g_variant_type_free, glibLib.handle, "g_variant_type_free")
  mustBind(g_variant_builder_new, glibLib.handle, "g_variant_builder_new")
  mustBind(g_variant_builder_unref, glibLib.handle, "g_variant_builder_unref")
  mustBind(g_variant_builder_end, glibLib.handle, "g_variant_builder_end")
  mustBind(g_variant_builder_add, glibLib.handle, "g_variant_builder_add")
  mustBind(g_variant_new_string, glibLib.handle, "g_variant_new_string")
  mustBind(g_variant_new_object_path, glibLib.handle, "g_variant_new_object_path")
  mustBind(g_variant_new_int64, glibLib.handle, "g_variant_new_int64")
  mustBind(g_variant_new_uint64, glibLib.handle, "g_variant_new_uint64")
  mustBind(g_variant_new_int32, glibLib.handle, "g_variant_new_int32")
  mustBind(g_variant_new_uint32, glibLib.handle, "g_variant_new_uint32")
  mustBind(g_variant_new_boolean, glibLib.handle, "g_variant_new_boolean")
  mustBind(g_variant_new_double, glibLib.handle, "g_variant_new_double")
  mustBind(g_variant_new_tuple, glibLib.handle, "g_variant_new_tuple")
  mustBind(g_variant_get_child_value, glibLib.handle, "g_variant_get_child_value")
  mustBind(g_variant_get_string, glibLib.handle, "g_variant_get_string")
  mustBind(g_variant_get_int64, glibLib.handle, "g_variant_get_int64")
  mustBind(g_variant_get_uint64, glibLib.handle, "g_variant_get_uint64")
  mustBind(g_variant_get_uint32, glibLib.handle, "g_variant_get_uint32")
  mustBind(g_variant_get_type_string, glibLib.handle,
           "g_variant_get_type_string")
  mustBind(g_variant_unref, glibLib.handle, "g_variant_unref")

  mustBind(gdk_screen_get_default, gdkLib.handle, "gdk_screen_get_default")
  mustBind(gdk_screen_get_n_monitors, gdkLib.handle, "gdk_screen_get_n_monitors")
  mustBind(gdk_screen_get_monitor_geometry, gdkLib.handle, "gdk_screen_get_monitor_geometry")
  mustBind(gdk_screen_get_monitor_workarea, gdkLib.handle, "gdk_screen_get_monitor_workarea")
  mustBind(gdk_screen_get_monitor_scale_factor, gdkLib.handle, "gdk_screen_get_monitor_scale_factor")
  mustBind(gdk_screen_get_primary_monitor, gdkLib.handle, "gdk_screen_get_primary_monitor")
  bindOptional(gdk_screen_get_monitor_model, gdkLib.handle, "gdk_screen_get_monitor_model")
  bindOptional(gdk_screen_get_monitor_plug_name, gdkLib.handle, "gdk_screen_get_monitor_plug_name")
  mustBind(gdk_screen_get_display, gdkLib.handle, "gdk_screen_get_display")
  mustBind(gdk_display_get_default, gdkLib.handle, "gdk_display_get_default")
  mustBind(gdk_display_get_default_seat, gdkLib.handle, "gdk_display_get_default_seat")
  mustBind(gdk_seat_get_pointer, gdkLib.handle, "gdk_seat_get_pointer")
  mustBind(gdk_device_get_position, gdkLib.handle, "gdk_device_get_position")
  mustBind(gdk_event_get_event_type, gdkLib.handle, "gdk_event_get_event_type")
  mustBind(gdk_event_get_coords, gdkLib.handle, "gdk_event_get_coords")
  mustBind(gdk_event_get_keyval, gdkLib.handle, "gdk_event_get_keyval")
  mustBind(gdk_event_get_state, gdkLib.handle, "gdk_event_get_state")
  mustBind(gdk_event_get_scroll_deltas, gdkLib.handle, "gdk_event_get_scroll_deltas")
  mustBind(gdk_event_get_scroll_direction, gdkLib.handle, "gdk_event_get_scroll_direction")
  mustBind(gdk_event_get_button, gdkLib.handle, "gdk_event_get_button")
  mustBind(gdk_keyval_name, gdkLib.handle, "gdk_keyval_name")
  mustBind(gdk_keyval_to_unicode, gdkLib.handle, "gdk_keyval_to_unicode")
  mustBind(gdk_unicode_to_keyval, gdkLib.handle, "gdk_unicode_to_keyval")
  mustBind(gdk_atom_intern, gdkLib.handle, "gdk_atom_intern")
  mustBind(gdk_window_get_state, gdkLib.handle, "gdk_window_get_state")
  mustBind(gdk_window_get_scale_factor, gdkLib.handle, "gdk_window_get_scale_factor")
  mustBind(gdk_window_is_visible, gdkLib.handle, "gdk_window_is_visible")
  mustBind(gdk_get_default_root_window, gdkLib.handle,
           "gdk_get_default_root_window")
  mustBind(gdk_window_add_filter, gdkLib.handle, "gdk_window_add_filter")
  mustBind(gdk_window_remove_filter, gdkLib.handle, "gdk_window_remove_filter")
  bindOptional(gdk_x11_display_get_type, gdkLib.handle,
               "gdk_x11_display_get_type")
  bindOptional(gdk_x11_display_get_xdisplay, gdkLib.handle,
               "gdk_x11_display_get_xdisplay")
  bindOptional(gdk_x11_get_default_root_xwindow, gdkLib.handle,
               "gdk_x11_get_default_root_xwindow")

  mustBind(gtk_init_check, gtkLib.handle, "gtk_init_check")
  mustBind(gtk_main, gtkLib.handle, "gtk_main")
  mustBind(gtk_main_quit, gtkLib.handle, "gtk_main_quit")
  mustBind(gtk_main_level, gtkLib.handle, "gtk_main_level")
  mustBind(gtk_get_current_event_time, gtkLib.handle,
           "gtk_get_current_event_time")
  mustBind(gtk_window_new, gtkLib.handle, "gtk_window_new")
  mustBind(gtk_window_set_title, gtkLib.handle, "gtk_window_set_title")
  bindOptional(gtk_window_set_default_icon_from_file, gtkLib.handle,
               "gtk_window_set_default_icon_from_file")
  mustBind(gtk_window_set_default_size, gtkLib.handle, "gtk_window_set_default_size")
  mustBind(gtk_window_resize, gtkLib.handle, "gtk_window_resize")
  mustBind(gtk_window_move, gtkLib.handle, "gtk_window_move")
  mustBind(gtk_window_get_size, gtkLib.handle, "gtk_window_get_size")
  mustBind(gtk_window_get_position, gtkLib.handle, "gtk_window_get_position")
  mustBind(gtk_window_present, gtkLib.handle, "gtk_window_present")
  mustBind(gtk_window_iconify, gtkLib.handle, "gtk_window_iconify")
  mustBind(gtk_window_deiconify, gtkLib.handle, "gtk_window_deiconify")
  mustBind(gtk_window_maximize, gtkLib.handle, "gtk_window_maximize")
  mustBind(gtk_window_unmaximize, gtkLib.handle, "gtk_window_unmaximize")
  mustBind(gtk_window_fullscreen, gtkLib.handle, "gtk_window_fullscreen")
  mustBind(gtk_window_unfullscreen, gtkLib.handle, "gtk_window_unfullscreen")
  mustBind(gtk_window_is_maximized, gtkLib.handle, "gtk_window_is_maximized")
  mustBind(gtk_window_is_active, gtkLib.handle, "gtk_window_is_active")
  mustBind(gtk_window_set_keep_above, gtkLib.handle, "gtk_window_set_keep_above")
  mustBind(gtk_window_set_resizable, gtkLib.handle, "gtk_window_set_resizable")
  mustBind(gtk_window_set_decorated, gtkLib.handle, "gtk_window_set_decorated")
  mustBind(gtk_window_set_position, gtkLib.handle, "gtk_window_set_position")
  mustBind(gtk_window_close, gtkLib.handle, "gtk_window_close")
  mustBind(gtk_window_set_transient_for, gtkLib.handle, "gtk_window_set_transient_for")
  mustBind(gtk_window_set_modal, gtkLib.handle, "gtk_window_set_modal")
  mustBind(gtk_window_add_accel_group, gtkLib.handle, "gtk_window_add_accel_group")
  mustBind(gtk_window_remove_accel_group, gtkLib.handle,
           "gtk_window_remove_accel_group")
  mustBind(gtk_widget_show_all, gtkLib.handle, "gtk_widget_show_all")
  mustBind(gtk_widget_show, gtkLib.handle, "gtk_widget_show")
  mustBind(gtk_widget_hide, gtkLib.handle, "gtk_widget_hide")
  mustBind(gtk_widget_destroy, gtkLib.handle, "gtk_widget_destroy")
  mustBind(gtk_widget_queue_draw, gtkLib.handle, "gtk_widget_queue_draw")
  mustBind(gtk_widget_grab_focus, gtkLib.handle, "gtk_widget_grab_focus")
  mustBind(gtk_widget_has_focus, gtkLib.handle, "gtk_widget_has_focus")
  mustBind(gtk_widget_get_window, gtkLib.handle, "gtk_widget_get_window")
  mustBind(gtk_widget_get_allocated_width, gtkLib.handle, "gtk_widget_get_allocated_width")
  mustBind(gtk_widget_get_allocated_height, gtkLib.handle, "gtk_widget_get_allocated_height")
  mustBind(gtk_widget_add_events, gtkLib.handle, "gtk_widget_add_events")
  mustBind(gtk_widget_set_can_focus, gtkLib.handle, "gtk_widget_set_can_focus")
  mustBind(gtk_widget_set_sensitive, gtkLib.handle, "gtk_widget_set_sensitive")
  mustBind(gtk_widget_get_sensitive, gtkLib.handle, "gtk_widget_get_sensitive")
  mustBind(gtk_widget_get_visible, gtkLib.handle, "gtk_widget_get_visible")
  mustBind(gtk_widget_get_style_context, gtkLib.handle, "gtk_widget_get_style_context")
  mustBind(gtk_widget_add_accelerator, gtkLib.handle, "gtk_widget_add_accelerator")
  mustBind(gtk_drawing_area_new, gtkLib.handle, "gtk_drawing_area_new")
  mustBind(gtk_container_add, gtkLib.handle, "gtk_container_add")
  mustBind(gtk_box_new, gtkLib.handle, "gtk_box_new")
  mustBind(gtk_box_pack_start, gtkLib.handle, "gtk_box_pack_start")
  mustBind(gtk_box_reorder_child, gtkLib.handle, "gtk_box_reorder_child")
  mustBind(gtk_menu_bar_new, gtkLib.handle, "gtk_menu_bar_new")
  mustBind(gtk_menu_new, gtkLib.handle, "gtk_menu_new")
  mustBind(gtk_menu_item_new_with_label, gtkLib.handle, "gtk_menu_item_new_with_label")
  mustBind(gtk_check_menu_item_new_with_label, gtkLib.handle, "gtk_check_menu_item_new_with_label")
  mustBind(gtk_separator_menu_item_new, gtkLib.handle, "gtk_separator_menu_item_new")
  mustBind(gtk_menu_item_set_submenu, gtkLib.handle, "gtk_menu_item_set_submenu")
  mustBind(gtk_menu_shell_append, gtkLib.handle, "gtk_menu_shell_append")
  mustBind(gtk_check_menu_item_set_active, gtkLib.handle, "gtk_check_menu_item_set_active")
  mustBind(gtk_check_menu_item_get_active, gtkLib.handle, "gtk_check_menu_item_get_active")
  mustBind(gtk_menu_item_activate, gtkLib.handle, "gtk_menu_item_activate")
  mustBind(gtk_status_icon_new, gtkLib.handle, "gtk_status_icon_new")
  bindOptional(gtk_status_icon_new_from_file, gtkLib.handle,
               "gtk_status_icon_new_from_file")
  mustBind(gtk_status_icon_set_from_icon_name, gtkLib.handle,
           "gtk_status_icon_set_from_icon_name")
  bindOptional(gtk_status_icon_set_title, gtkLib.handle,
               "gtk_status_icon_set_title")
  mustBind(gtk_status_icon_set_tooltip_text, gtkLib.handle,
           "gtk_status_icon_set_tooltip_text")
  mustBind(gtk_status_icon_set_visible, gtkLib.handle,
           "gtk_status_icon_set_visible")
  mustBind(gtk_menu_popup, gtkLib.handle, "gtk_menu_popup")
  bindOptional(gtk_menu_popup_at_pointer, gtkLib.handle,
               "gtk_menu_popup_at_pointer")
  mustBind(gtk_accel_group_new, gtkLib.handle, "gtk_accel_group_new")
  mustBind(gtk_im_multicontext_new, gtkLib.handle, "gtk_im_multicontext_new")
  mustBind(gtk_im_context_set_client_window, gtkLib.handle,
           "gtk_im_context_set_client_window")
  mustBind(gtk_im_context_focus_in, gtkLib.handle, "gtk_im_context_focus_in")
  mustBind(gtk_im_context_focus_out, gtkLib.handle, "gtk_im_context_focus_out")
  mustBind(gtk_im_context_reset, gtkLib.handle, "gtk_im_context_reset")
  mustBind(gtk_im_context_filter_keypress, gtkLib.handle,
           "gtk_im_context_filter_keypress")
  mustBind(gtk_im_context_get_preedit_string, gtkLib.handle,
           "gtk_im_context_get_preedit_string")
  mustBind(gtk_im_context_set_surrounding, gtkLib.handle,
           "gtk_im_context_set_surrounding")
  bindOptional(gdk_window_set_cursor, gdkLib.handle, "gdk_window_set_cursor")
  bindOptional(gdk_cursor_new_from_name, gdkLib.handle, "gdk_cursor_new_from_name")
  mustBind(gtk_im_context_set_cursor_location, gtkLib.handle,
           "gtk_im_context_set_cursor_location")
  mustBind(gtk_im_context_set_use_preedit, gtkLib.handle,
           "gtk_im_context_set_use_preedit")
  mustBind(gtk_settings_get_default, gtkLib.handle, "gtk_settings_get_default")
  bindOptional(gtk_style_context_get_color, gtkLib.handle, "gtk_style_context_get_color")
  bindOptional(gtk_style_context_get_background_color, gtkLib.handle,
               "gtk_style_context_get_background_color")
  mustBind(gtk_file_chooser_native_new, gtkLib.handle, "gtk_file_chooser_native_new")
  mustBind(gtk_native_dialog_run, gtkLib.handle, "gtk_native_dialog_run")
  mustBind(gtk_native_dialog_destroy, gtkLib.handle, "gtk_native_dialog_destroy")
  mustBind(gtk_file_chooser_set_current_folder, gtkLib.handle, "gtk_file_chooser_set_current_folder")
  mustBind(gtk_file_chooser_set_current_name, gtkLib.handle, "gtk_file_chooser_set_current_name")
  mustBind(gtk_file_chooser_set_select_multiple, gtkLib.handle, "gtk_file_chooser_set_select_multiple")
  mustBind(gtk_file_chooser_get_filename, gtkLib.handle, "gtk_file_chooser_get_filename")
  mustBind(gtk_file_chooser_get_filenames, gtkLib.handle, "gtk_file_chooser_get_filenames")
  mustBind(gtk_file_chooser_add_filter, gtkLib.handle, "gtk_file_chooser_add_filter")
  mustBind(gtk_file_filter_new, gtkLib.handle, "gtk_file_filter_new")
  mustBind(gtk_file_filter_set_name, gtkLib.handle, "gtk_file_filter_set_name")
  mustBind(gtk_file_filter_add_pattern, gtkLib.handle, "gtk_file_filter_add_pattern")
  mustBind(gtk_dialog_new, gtkLib.handle, "gtk_dialog_new")
  mustBind(gtk_dialog_add_button, gtkLib.handle, "gtk_dialog_add_button")
  mustBind(gtk_dialog_run, gtkLib.handle, "gtk_dialog_run")
  gtk_dialog_get_content_area.mustBind(gtkLib.handle, "gtk_dialog_get_content_area")
  mustBind(gtk_label_new, gtkLib.handle, "gtk_label_new")
  mustBind(gtk_label_set_line_wrap, gtkLib.handle, "gtk_label_set_line_wrap")
  mustBind(gtk_label_set_max_width_chars, gtkLib.handle, "gtk_label_set_max_width_chars")
  mustBind(gtk_clipboard_get, gtkLib.handle, "gtk_clipboard_get")
  mustBind(gtk_clipboard_set_text, gtkLib.handle, "gtk_clipboard_set_text")
  mustBind(gtk_clipboard_wait_for_text, gtkLib.handle, "gtk_clipboard_wait_for_text")
  mustBind(gtk_clipboard_wait_for_image, gtkLib.handle, "gtk_clipboard_wait_for_image")
  mustBind(gtk_clipboard_set_image, gtkLib.handle, "gtk_clipboard_set_image")
  mustBind(gtk_clipboard_clear, gtkLib.handle, "gtk_clipboard_clear")
  mustBind(gtk_clipboard_wait_for_contents, gtkLib.handle, "gtk_clipboard_wait_for_contents")
  mustBind(gtk_clipboard_set_with_data, gtkLib.handle, "gtk_clipboard_set_with_data")
  mustBind(gtk_selection_data_set, gtkLib.handle, "gtk_selection_data_set")
  mustBind(gtk_selection_data_get_data, gtkLib.handle, "gtk_selection_data_get_data")
  mustBind(gtk_selection_data_get_length, gtkLib.handle, "gtk_selection_data_get_length")
  mustBind(gtk_selection_data_free, gtkLib.handle, "gtk_selection_data_free")
  mustBind(gtk_selection_data_get_uris, gtkLib.handle, "gtk_selection_data_get_uris")
  mustBind(gtk_selection_data_get_text, gtkLib.handle, "gtk_selection_data_get_text")
  mustBind(gtk_drag_dest_set, gtkLib.handle, "gtk_drag_dest_set")
  mustBind(gtk_drag_dest_find_target, gtkLib.handle, "gtk_drag_dest_find_target")
  mustBind(gtk_drag_get_data, gtkLib.handle, "gtk_drag_get_data")
  mustBind(gtk_drag_finish, gtkLib.handle, "gtk_drag_finish")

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
    mustBind(XKeysymToKeycode, x11Lib.handle, "XKeysymToKeycode")
    mustBind(XGrabKey, x11Lib.handle, "XGrabKey")
    mustBind(XUngrabKey, x11Lib.handle, "XUngrabKey")
    mustBind(XSync, x11Lib.handle, "XSync")
    mustBind(XSetErrorHandler, x11Lib.handle, "XSetErrorHandler")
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
