## Dynamic bindings for GLib, GObject, GIO, Cairo, Pango, GdkPixbuf, and libnotify.

import std/[dynlib, strutils]

import ../contract

type
  GList* {.bycopy.} = object
    data*: pointer
    next*, prev*: ptr GList

  GSList* {.bycopy.} = object
    data*: pointer
    next*: ptr GSList

  GdkRectangle* {.bycopy.} = object
    x*, y*, width*, height*: cint

  GdkRGBA* {.bycopy.} = object
    red*, green*, blue*, alpha*: cdouble

  GtkTargetEntry* {.bycopy.} = object
    target*: cstring
    flags*, info*: cuint

  PangoRectangle* {.bycopy.} = object
    x*, y*, width*, height*: cint

  CairoMatrix* {.bycopy.} = object
    xx*, yx*, xy*, yy*, x0*, y0*: cdouble

  GSourceFunc* = proc(data: pointer): cint {.cdecl.}
  GTimeoutFunc* = proc(data: pointer): cint {.cdecl.}
  GUnixFdFunc* = proc(fd: cint, condition: cint, data: pointer): cint {.cdecl.}
  GSignalHandler* = proc(instance: pointer, data: pointer) {.cdecl.}
  GAsyncReadyCallback* = proc(source: pointer, result: pointer,
                              data: pointer) {.cdecl.}

  LibGroup* = object
    name*: string
    handle*: LibHandle

var
  glibLib*, gobjectLib*, gioLib*, gdkLib*, gtkLib*: LibGroup
  cairoLib*, pangoLib*, pangocairoLib*, pixbufLib*: LibGroup
  webkitLib*, jscLib*, soupLib*, notifyLib*: LibGroup
  x11Lib*, xtstLib*: LibGroup

  coreLoaded*, gtkLoaded*, webkitChecked*, notifyChecked*: bool
  x11Checked*, x11Available*: bool
  webkitAvailable*, notifyAvailable*: bool

proc candidateNames(pattern: string): seq[string] =
  for part in pattern.split('|'):
    let name = part.strip
    if name.len > 0:
      result.add name

proc openGroup*(pattern: string): LibGroup =
  for name in candidateNames(pattern):
    let handle = loadLib(name)
    if handle != nil:
      return LibGroup(name: name, handle: handle)

proc loadFailed*(pattern: string): ref BackendError =
  newException(BackendError,
    "Linux backend: cannot load " & pattern &
    " (install the corresponding GTK3/WebKitGTK runtime packages)")

template mustBind*(dst: untyped, lib: LibHandle, symbol: string) =
  dst = cast[typeof(dst)](symAddr(lib, symbol.cstring))
  if dst == nil:
    raise newException(BackendError,
      "Linux backend: a runtime library is too old; symbol " & symbol &
      " is missing")

template bindOptional*(dst: untyped, lib: LibHandle, symbol: string) =
  dst = cast[typeof(dst)](symAddr(lib, symbol.cstring))

# --- GLib / GObject / GIO --------------------------------------------------

var
  g_free*: proc(mem: pointer) {.cdecl.}
  g_strfreev*: proc(strings: cstringArray) {.cdecl.}
  g_error_free*: proc(err: pointer) {.cdecl.}
  g_malloc0*: proc(size: csize_t): pointer {.cdecl.}
  g_list_free*: proc(list: ptr GList) {.cdecl.}
  g_slist_free*: proc(list: ptr GSList) {.cdecl.}
  g_object_unref*: proc(obj: pointer) {.cdecl.}
  g_object_ref*: proc(obj: pointer): pointer {.cdecl.}
  g_object_set*: proc(obj: pointer, firstProperty: cstring) {.cdecl, varargs.}
  g_signal_connect_data*: proc(instance: pointer, signalName: cstring,
                               handler: pointer, data: pointer,
                               destroy: pointer, flags: cuint): culong {.cdecl.}
  g_signal_handlers_disconnect_matched*: proc(instance: pointer, mask: cuint,
                                              signalId, detail: cuint,
                                              closure, callback,
                                              data: pointer): cuint {.cdecl.}
  g_type_check_instance_is_a*: proc(instance: pointer,
                                     ifaceType: culong): cint {.cdecl.}
  g_idle_add*: proc(fn: GSourceFunc, data: pointer): cuint {.cdecl.}
  g_source_remove*: proc(id: cuint): cint {.cdecl.}
  g_timeout_add*: proc(interval: cuint, fn: GTimeoutFunc,
                       data: pointer): cuint {.cdecl.}
  g_main_context_default*: proc(): pointer {.cdecl.}
  g_main_context_iteration*: proc(ctx: pointer, mayBlock: cint): cint {.cdecl.}
  g_main_context_wakeup*: proc(ctx: pointer) {.cdecl.}
  g_unix_fd_add*: proc(fd: cint, condition: cint, fn: GUnixFdFunc,
                       data: pointer): cuint {.cdecl.}
  g_utf8_validate*: proc(text: cstring, length: int, endPos: ptr cstring): cint {.cdecl.}
  g_unix_input_stream_new*: proc(fd, closeFd: cint): pointer {.cdecl.}
  g_memory_input_stream_new_from_bytes*: proc(bytes: pointer): pointer {.cdecl.}
  g_bytes_new*: proc(data: pointer, size: csize_t): pointer {.cdecl.}
  g_bytes_unref*: proc(bytes: pointer) {.cdecl.}
  g_bus_get_sync*: proc(busType: cint, cancellable, error: pointer): pointer {.cdecl.}
  g_bus_own_name_on_connection*: proc(connection: pointer, name: cstring,
                                      flags: cint, acquired, lost: pointer,
                                      userData, userDataFree: pointer): cuint {.cdecl.}
  g_bus_unown_name*: proc(ownerId: cuint) {.cdecl.}
  g_dbus_node_info_new_for_xml*: proc(xml: cstring, error: ptr pointer): pointer {.cdecl.}
  g_dbus_node_info_lookup_interface*: proc(info: pointer,
                                           name: cstring): pointer {.cdecl.}
  g_dbus_node_info_unref*: proc(info: pointer) {.cdecl.}
  g_dbus_connection_register_object*: proc(connection: pointer,
                                           objectPath, interfaceInfo: pointer,
                                           vtable, userData, userDataFree: pointer,
                                           error: ptr pointer): cuint {.cdecl.}
  g_dbus_connection_unregister_object*: proc(connection: pointer,
                                             registrationId: cuint): cint {.cdecl.}
  g_dbus_connection_emit_signal*: proc(connection: pointer, destination: cstring,
                                       objectPath, interfaceName,
                                       signalName: cstring,
                                       parameters, error: pointer): cint {.cdecl.}
  g_dbus_connection_call_sync*: proc(connection: pointer, busName, objectPath,
                                     interfaceName, methodName: cstring,
                                     parameters, replyType: pointer,
                                     flags: cint, timeoutMs: cint,
                                     cancellable, error: pointer): pointer {.cdecl.}
  g_dbus_method_invocation_return_value*: proc(invocation,
                                               parameters: pointer) {.cdecl.}
  g_dbus_method_invocation_return_dbus_error*: proc(invocation: pointer,
                                                    name, message: cstring) {.cdecl.}
  g_dbus_method_invocation_get_parameters*: proc(invocation: pointer): pointer {.cdecl.}
  g_variant_type_new*: proc(typeName: cstring): pointer {.cdecl.}
  g_variant_type_free*: proc(typeInfo: pointer) {.cdecl.}
  g_variant_builder_new*: proc(typeInfo: pointer): pointer {.cdecl.}
  g_variant_builder_unref*: proc(builder: pointer) {.cdecl.}
  g_variant_builder_end*: proc(builder: pointer): pointer {.cdecl.}
  g_variant_builder_add*: proc(builder: pointer, formatString: cstring) {.cdecl, varargs.}
  g_variant_new_string*: proc(value: cstring): pointer {.cdecl.}
  g_variant_new_object_path*: proc(value: cstring): pointer {.cdecl.}
  g_variant_new_int64*: proc(value: int64): pointer {.cdecl.}
  g_variant_new_uint64*: proc(value: uint64): pointer {.cdecl.}
  g_variant_new_int32*: proc(value: int32): pointer {.cdecl.}
  g_variant_new_uint32*: proc(value: uint32): pointer {.cdecl.}
  g_variant_new_boolean*: proc(value: cint): pointer {.cdecl.}
  g_variant_new_double*: proc(value: cdouble): pointer {.cdecl.}
  g_variant_new_tuple*: proc(children: ptr pointer, count: csize_t): pointer {.cdecl.}
  g_variant_get_child_value*: proc(value: pointer, index: csize_t): pointer {.cdecl.}
  g_variant_get_string*: proc(value: pointer, length: ptr csize_t): cstring {.cdecl.}
  g_variant_get_int64*: proc(value: pointer): int64 {.cdecl.}
  g_variant_get_uint64*: proc(value: pointer): uint64 {.cdecl.}
  g_variant_get_uint32*: proc(value: pointer): uint32 {.cdecl.}
  g_variant_get_type_string*: proc(value: pointer): cstring {.cdecl.}
  g_variant_unref*: proc(value: pointer) {.cdecl.}

# --- Pango / Cairo / GdkPixbuf ---------------------------------------------

var
  pango_font_description_new*: proc(): pointer {.cdecl.}
  pango_font_description_free*: proc(desc: pointer) {.cdecl.}
  pango_font_description_set_family*: proc(desc: pointer, family: cstring) {.cdecl.}
  pango_font_description_set_absolute_size*: proc(desc: pointer, size: cdouble) {.cdecl.}
  pango_font_description_set_weight*: proc(desc: pointer, weight: cint) {.cdecl.}
  pango_cairo_create_layout*: proc(cr: pointer): pointer {.cdecl.}
  pango_cairo_update_layout*: proc(cr, layout: pointer) {.cdecl.}
  pango_cairo_show_layout*: proc(cr, layout: pointer) {.cdecl.}
  pango_layout_set_text*: proc(layout: pointer, text: cstring, length: cint) {.cdecl.}
  pango_layout_set_font_description*: proc(layout, desc: pointer) {.cdecl.}
  pango_layout_set_single_paragraph_mode*: proc(layout: pointer, setting: cint) {.cdecl.}
  pango_layout_set_width*: proc(layout: pointer, width: cint) {.cdecl.}
  pango_layout_get_extents*: proc(layout: pointer, ink: ptr PangoRectangle,
                                  logical: ptr PangoRectangle) {.cdecl.}
  pango_layout_get_baseline*: proc(layout: pointer): cint {.cdecl.}
  pango_layout_get_context*: proc(layout: pointer): pointer {.cdecl.}
  pango_context_get_metrics*: proc(context, desc, language: pointer): pointer {.cdecl.}
  pango_font_metrics_get_ascent*: proc(metrics: pointer): cint {.cdecl.}
  pango_font_metrics_get_descent*: proc(metrics: pointer): cint {.cdecl.}
  pango_font_metrics_get_height*: proc(metrics: pointer): cint {.cdecl.}
  pango_font_metrics_unref*: proc(metrics: pointer) {.cdecl.}

  cairo_image_surface_create*: proc(format: cint, width, height: cint): pointer {.cdecl.}
  cairo_create*: proc(target: pointer): pointer {.cdecl.}
  cairo_destroy*: proc(cr: pointer) {.cdecl.}
  cairo_surface_destroy*: proc(surface: pointer) {.cdecl.}
  cairo_surface_write_to_png*: proc(surface: pointer, filename: cstring): cint {.cdecl.}
  cairo_surface_flush*: proc(surface: pointer) {.cdecl.}
  cairo_surface_mark_dirty*: proc(surface: pointer) {.cdecl.}
  cairo_surface_status*: proc(surface: pointer): cint {.cdecl.}
  cairo_image_surface_get_data*: proc(surface: pointer): ptr uint8 {.cdecl.}
  cairo_image_surface_get_stride*: proc(surface: pointer): cint {.cdecl.}
  cairo_image_surface_get_width*: proc(surface: pointer): cint {.cdecl.}
  cairo_image_surface_get_height*: proc(surface: pointer): cint {.cdecl.}
  cairo_set_source_rgba*: proc(cr: pointer, r, g, b, a: cdouble) {.cdecl.}
  cairo_rectangle*: proc(cr: pointer, x, y, w, h: cdouble) {.cdecl.}
  cairo_fill*: proc(cr: pointer) {.cdecl.}
  cairo_paint*: proc(cr: pointer) {.cdecl.}
  cairo_save*: proc(cr: pointer) {.cdecl.}
  cairo_restore*: proc(cr: pointer) {.cdecl.}
  cairo_clip*: proc(cr: pointer) {.cdecl.}
  cairo_new_path*: proc(cr: pointer) {.cdecl.}
  cairo_new_sub_path*: proc(cr: pointer) {.cdecl.}
  cairo_move_to*: proc(cr: pointer, x, y: cdouble) {.cdecl.}
  cairo_line_to*: proc(cr: pointer, x, y: cdouble) {.cdecl.}
  cairo_close_path*: proc(cr: pointer) {.cdecl.}
  cairo_arc*: proc(cr: pointer, xc, yc, radius, angle1, angle2: cdouble) {.cdecl.}
  cairo_translate*: proc(cr: pointer, x, y: cdouble) {.cdecl.}
  cairo_scale*: proc(cr: pointer, sx, sy: cdouble) {.cdecl.}
  cairo_transform*: proc(cr: pointer, matrix: ptr CairoMatrix) {.cdecl.}
  cairo_set_matrix*: proc(cr: pointer, matrix: ptr CairoMatrix) {.cdecl.}
  cairo_identity_matrix*: proc(cr: pointer) {.cdecl.}
  cairo_set_source_surface*: proc(cr, surface: pointer, x, y: cdouble) {.cdecl.}
  cairo_pattern_create_for_surface*: proc(surface: pointer): pointer {.cdecl.}
  cairo_pattern_set_matrix*: proc(pattern: pointer, matrix: ptr CairoMatrix) {.cdecl.}
  cairo_pattern_set_filter*: proc(pattern: pointer, filter: cint) {.cdecl.}
  cairo_set_source*: proc(cr, pattern: pointer) {.cdecl.}
  cairo_pattern_destroy*: proc(pattern: pointer) {.cdecl.}
  cairo_paint_with_alpha*: proc(cr: pointer, alpha: cdouble) {.cdecl.}

  gdk_pixbuf_new_from_file*: proc(filename: cstring, error: ptr pointer): pointer {.cdecl.}
  gdk_pixbuf_loader_new_with_type*: proc(typ: cstring, error: ptr pointer): pointer {.cdecl.}
  gdk_pixbuf_loader_write*: proc(loader: pointer, data: pointer, size: csize_t,
                                 error: ptr pointer): cint {.cdecl.}
  gdk_pixbuf_loader_close*: proc(loader: pointer, error: ptr pointer): cint {.cdecl.}
  gdk_pixbuf_loader_get_pixbuf*: proc(loader: pointer): pointer {.cdecl.}
  gdk_pixbuf_save_to_buffer*: proc(pixbuf: pointer, buffer: ptr cstring, size: ptr csize_t,
                                  typ: cstring, error: ptr pointer): cint {.cdecl, varargs.}
  gdk_pixbuf_new_subpixbuf*: proc(src: pointer, x, y, width, height: cint): pointer {.cdecl.}
  gdk_pixbuf_get_width*: proc(pixbuf: pointer): cint {.cdecl.}
  gdk_pixbuf_get_height*: proc(pixbuf: pointer): cint {.cdecl.}
  gdk_pixbuf_get_n_channels*: proc(pixbuf: pointer): cint {.cdecl.}
  gdk_pixbuf_get_rowstride*: proc(pixbuf: pointer): cint {.cdecl.}
  gdk_pixbuf_get_pixels*: proc(pixbuf: pointer): ptr uint8 {.cdecl.}
  gdk_pixbuf_get_has_alpha*: proc(pixbuf: pointer): cint {.cdecl.}
  gdk_pixbuf_unref*: proc(pixbuf: pointer) {.cdecl.}

# --- libnotify -------------------------------------------------------------

var
  notify_init*: proc(appName: cstring): cint {.cdecl.}
  notify_uninit*: proc() {.cdecl.}
  notify_notification_new*: proc(summary, body, icon: cstring): pointer {.cdecl.}
  notify_notification_show*: proc(notification: pointer, error: ptr pointer): cint {.cdecl.}
  notify_notification_add_action*: proc(notification: pointer, action, label: cstring,
                                        callback, data, freeFunc: pointer) {.cdecl.}

proc ensureCore*() =
  ## Loads Cairo, Pango and GdkPixbuf. Required by layout and offscreen
  ## rendering, including headless `Tester` tests.
  if coreLoaded:
    return
  glibLib = openGroup("libglib-2.0.so.0|libglib-2.0.so")
  if glibLib.handle == nil:
    raise loadFailed("libglib-2.0.so.0")
  mustBind(g_free, glibLib.handle, "g_free")
  mustBind(g_strfreev, glibLib.handle, "g_strfreev")
  bindOptional(g_error_free, glibLib.handle, "g_error_free")
  mustBind(g_malloc0, glibLib.handle, "g_malloc0")
  gobjectLib = openGroup("libgobject-2.0.so.0|libgobject-2.0.so")
  if gobjectLib.handle == nil:
    raise loadFailed("libgobject-2.0.so.0")
  mustBind(g_object_unref, gobjectLib.handle, "g_object_unref")
  mustBind(g_object_ref, gobjectLib.handle, "g_object_ref")
  cairoLib = openGroup("libcairo.so.2|libcairo.so")
  if cairoLib.handle == nil:
    raise loadFailed("libcairo.so.2")
  pangoLib = openGroup("libpango-1.0.so.0|libpango-1.0.so")
  if pangoLib.handle == nil:
    raise loadFailed("libpango-1.0.so.0")
  pangocairoLib = openGroup("libpangocairo-1.0.so.0|libpangocairo-1.0.so")
  if pangocairoLib.handle == nil:
    raise loadFailed("libpangocairo-1.0.so.0")
  pixbufLib = openGroup("libgdk_pixbuf-2.0.so.0|libgdk_pixbuf-2.0.so")
  if pixbufLib.handle == nil:
    raise loadFailed("libgdk_pixbuf-2.0.so.0")

  mustBind(cairo_image_surface_create, cairoLib.handle, "cairo_image_surface_create")
  mustBind(cairo_create, cairoLib.handle, "cairo_create")
  mustBind(cairo_destroy, cairoLib.handle, "cairo_destroy")
  mustBind(cairo_surface_destroy, cairoLib.handle, "cairo_surface_destroy")
  mustBind(cairo_surface_write_to_png, cairoLib.handle, "cairo_surface_write_to_png")
  mustBind(cairo_surface_flush, cairoLib.handle, "cairo_surface_flush")
  mustBind(cairo_surface_mark_dirty, cairoLib.handle, "cairo_surface_mark_dirty")
  mustBind(cairo_surface_status, cairoLib.handle, "cairo_surface_status")
  mustBind(cairo_image_surface_get_data, cairoLib.handle, "cairo_image_surface_get_data")
  mustBind(cairo_image_surface_get_stride, cairoLib.handle, "cairo_image_surface_get_stride")
  mustBind(cairo_image_surface_get_width, cairoLib.handle, "cairo_image_surface_get_width")
  mustBind(cairo_image_surface_get_height, cairoLib.handle, "cairo_image_surface_get_height")
  mustBind(cairo_set_source_rgba, cairoLib.handle, "cairo_set_source_rgba")
  mustBind(cairo_rectangle, cairoLib.handle, "cairo_rectangle")
  mustBind(cairo_fill, cairoLib.handle, "cairo_fill")
  mustBind(cairo_paint, cairoLib.handle, "cairo_paint")
  mustBind(cairo_save, cairoLib.handle, "cairo_save")
  mustBind(cairo_restore, cairoLib.handle, "cairo_restore")
  mustBind(cairo_clip, cairoLib.handle, "cairo_clip")
  mustBind(cairo_new_path, cairoLib.handle, "cairo_new_path")
  mustBind(cairo_new_sub_path, cairoLib.handle, "cairo_new_sub_path")
  mustBind(cairo_move_to, cairoLib.handle, "cairo_move_to")
  mustBind(cairo_line_to, cairoLib.handle, "cairo_line_to")
  mustBind(cairo_close_path, cairoLib.handle, "cairo_close_path")
  mustBind(cairo_arc, cairoLib.handle, "cairo_arc")
  mustBind(cairo_translate, cairoLib.handle, "cairo_translate")
  mustBind(cairo_scale, cairoLib.handle, "cairo_scale")
  mustBind(cairo_transform, cairoLib.handle, "cairo_transform")
  mustBind(cairo_set_matrix, cairoLib.handle, "cairo_set_matrix")
  mustBind(cairo_identity_matrix, cairoLib.handle, "cairo_identity_matrix")
  mustBind(cairo_set_source_surface, cairoLib.handle, "cairo_set_source_surface")
  mustBind(cairo_pattern_create_for_surface, cairoLib.handle, "cairo_pattern_create_for_surface")
  mustBind(cairo_pattern_set_matrix, cairoLib.handle, "cairo_pattern_set_matrix")
  mustBind(cairo_pattern_set_filter, cairoLib.handle, "cairo_pattern_set_filter")
  mustBind(cairo_set_source, cairoLib.handle, "cairo_set_source")
  mustBind(cairo_pattern_destroy, cairoLib.handle, "cairo_pattern_destroy")
  mustBind(cairo_paint_with_alpha, cairoLib.handle, "cairo_paint_with_alpha")

  mustBind(pango_font_description_new, pangoLib.handle, "pango_font_description_new")
  mustBind(pango_font_description_free, pangoLib.handle, "pango_font_description_free")
  mustBind(pango_font_description_set_family, pangoLib.handle, "pango_font_description_set_family")
  mustBind(pango_font_description_set_absolute_size, pangoLib.handle, "pango_font_description_set_absolute_size")
  mustBind(pango_font_description_set_weight, pangoLib.handle, "pango_font_description_set_weight")
  mustBind(pango_layout_set_text, pangoLib.handle, "pango_layout_set_text")
  mustBind(pango_layout_set_font_description, pangoLib.handle, "pango_layout_set_font_description")
  mustBind(pango_layout_set_single_paragraph_mode, pangoLib.handle, "pango_layout_set_single_paragraph_mode")
  mustBind(pango_layout_set_width, pangoLib.handle, "pango_layout_set_width")
  mustBind(pango_layout_get_extents, pangoLib.handle, "pango_layout_get_extents")
  mustBind(pango_layout_get_baseline, pangoLib.handle, "pango_layout_get_baseline")
  mustBind(pango_layout_get_context, pangoLib.handle, "pango_layout_get_context")
  mustBind(pango_context_get_metrics, pangoLib.handle, "pango_context_get_metrics")
  mustBind(pango_font_metrics_get_ascent, pangoLib.handle, "pango_font_metrics_get_ascent")
  mustBind(pango_font_metrics_get_descent, pangoLib.handle, "pango_font_metrics_get_descent")
  bindOptional(pango_font_metrics_get_height, pangoLib.handle, "pango_font_metrics_get_height")
  mustBind(pango_font_metrics_unref, pangoLib.handle, "pango_font_metrics_unref")

  mustBind(pango_cairo_create_layout, pangocairoLib.handle, "pango_cairo_create_layout")
  mustBind(pango_cairo_update_layout, pangocairoLib.handle, "pango_cairo_update_layout")
  mustBind(pango_cairo_show_layout, pangocairoLib.handle, "pango_cairo_show_layout")

  mustBind(gdk_pixbuf_new_from_file, pixbufLib.handle, "gdk_pixbuf_new_from_file")
  mustBind(gdk_pixbuf_loader_new_with_type, pixbufLib.handle, "gdk_pixbuf_loader_new_with_type")
  mustBind(gdk_pixbuf_loader_write, pixbufLib.handle, "gdk_pixbuf_loader_write")
  mustBind(gdk_pixbuf_loader_close, pixbufLib.handle, "gdk_pixbuf_loader_close")
  mustBind(gdk_pixbuf_loader_get_pixbuf, pixbufLib.handle, "gdk_pixbuf_loader_get_pixbuf")
  mustBind(gdk_pixbuf_save_to_buffer, pixbufLib.handle, "gdk_pixbuf_save_to_buffer")
  mustBind(gdk_pixbuf_new_subpixbuf, pixbufLib.handle, "gdk_pixbuf_new_subpixbuf")
  mustBind(gdk_pixbuf_get_width, pixbufLib.handle, "gdk_pixbuf_get_width")
  mustBind(gdk_pixbuf_get_height, pixbufLib.handle, "gdk_pixbuf_get_height")
  mustBind(gdk_pixbuf_get_n_channels, pixbufLib.handle, "gdk_pixbuf_get_n_channels")
  mustBind(gdk_pixbuf_get_rowstride, pixbufLib.handle, "gdk_pixbuf_get_rowstride")
  mustBind(gdk_pixbuf_get_pixels, pixbufLib.handle, "gdk_pixbuf_get_pixels")
  mustBind(gdk_pixbuf_get_has_alpha, pixbufLib.handle, "gdk_pixbuf_get_has_alpha")
  bindOptional(gdk_pixbuf_unref, pixbufLib.handle, "gdk_pixbuf_unref")

  coreLoaded = true

proc ensureNotify*(): bool =
  ## Loads libnotify when present. Notification failures never prevent the
  ## application from running.
  if notifyChecked:
    return notifyAvailable
  notifyChecked = true
  notifyLib = openGroup("libnotify.so.4|libnotify.so")
  if notifyLib.handle == nil:
    return false
  try:
    mustBind(notify_init, notifyLib.handle, "notify_init")
    mustBind(notify_uninit, notifyLib.handle, "notify_uninit")
    mustBind(notify_notification_new, notifyLib.handle, "notify_notification_new")
    mustBind(notify_notification_show, notifyLib.handle, "notify_notification_show")
    mustBind(notify_notification_add_action, notifyLib.handle, "notify_notification_add_action")
  except BackendError:
    return false
  notifyAvailable = true
  result = true
