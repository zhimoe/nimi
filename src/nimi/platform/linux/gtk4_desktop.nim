## GTK4 clipboard (text, HTML, PNG image, files), async dialogs (GtkFileDialog,
## GtkAlertDialog), menus (GMenu + GtkPopoverMenuBar + GtkPopoverMenu),
## display/theme queries, libnotify, and inotify file watcher (A1/A3/A4).

when not defined(linux):
  {.error: "Linux GTK4 desktop module requires Linux".}

import std/[os, posix, strutils, tables, unicode]
import ../[accel, contract, desktopdata]
import ./[ffi_glib, ffi_gtk4]

const
  GdkShiftMask = 1'u32 shl 0
  GdkControlMask = 1'u32 shl 2
  GdkMod1Mask = 1'u32 shl 3

  InModify = 0x00000002'u32
  InAttrib = 0x00000004'u32
  InCloseWrite = 0x00000008'u32
  InMovedFrom = 0x00000040'u32
  InMovedTo = 0x00000080'u32
  InCreate = 0x00000100'u32
  InDelete = 0x00000200'u32
  InDeleteSelf = 0x00000400'u32
  InMoveSelf = 0x00000800'u32
  InQOverflow = 0x00004000'u32
  InIgnored = 0x00008000'u32
  InIsDir = 0x40000000'u32
  InNonblock = 0x00000800
  InCloexec = 0x00080000
  InWatchMask = InModify or InAttrib or InCloseWrite or InMovedFrom or
                InMovedTo or InCreate or InDelete or InDeleteSelf or InMoveSelf

proc inotify_init1(flags: cint): cint {.importc, header: "<sys/inotify.h>".}
proc inotify_add_watch(fd: cint, path: cstring, mask: uint32): cint
  {.importc, header: "<sys/inotify.h>".}

type
  AsyncOp = ref object
    done: bool
    cancelled: bool
    cancellable: pointer
    stream: pointer
    textVal: string
    filesVal: seq[string]
    intVal: int

  Gtk4MenuAction* = ref object
    name*: string
    label*: string
    role*: MenuRole
    callbackId*: uint32
    enabled*: bool
    checkable*: bool
    checked*: bool
    accelKey*: cuint
    accelMods*: cuint
    handler*: MenuHandler
    roleDispatch*: proc(role: MenuRole) {.closure.}

  InotifyEvent {.bycopy.} = object
    wd: cint
    mask: uint32
    cookie: uint32
    length: uint32

  Gtk4WatchState = ref object
    fd: cint
    source: cuint
    root: string
    directory: bool
    handler: proc(e: PlatformFileEvent) {.closure.}
    watches: Table[cint, string]

var
  activeDialogOps: seq[AsyncOp]
  dialogDepth = 0
  gtk4DisplayCb: proc() {.closure.}
  gtk4ThemeCb: proc() {.closure.}
  gtk4DesktopHooked = false
  gtk4NotifyReady = false
  gtk4NotifyAppName = "Nimi"
  gtk4NotifyClicks: Table[pointer, proc() {.closure.}]
  gtk4Watches: seq[Gtk4WatchState]
  nextGtk4WatchId = 1'u64

proc pumpGtk4*(wait = false): bool =
  result = g_main_context_iteration(nil, cint(wait)) != 0
  if callbackFailure != nil:
    let err = callbackFailure
    callbackFailure = nil
    raise err

proc removeTimeoutSafe(timer: cuint) =
  if timer != 0:
    let src = g_main_context_find_source_by_id(nil, timer)
    if src != nil: discard g_source_remove(timer)

proc onTimeoutCancel(data: pointer): cint {.cdecl.} =
  ffiFirewallVal("gtk4.desktop.timeoutCancel", cint(0)):
    let op = cast[AsyncOp](data)
    if op != nil and not op.done:
      op.cancelled = true
      op.done = true
      if op.cancellable != nil:
        g_cancellable_cancel(op.cancellable)
    cint(0)

proc waitAsync(op: AsyncOp, timeoutMs: cuint = 0) =
  let timer =
    if timeoutMs > 0: g_timeout_add(timeoutMs, onTimeoutCancel, cast[pointer](op))
    else: 0'u32
  try:
    while not op.done:
      discard pumpGtk4(true)
  finally:
    removeTimeoutSafe(timer)

# --- Clipboard (A3: text, HTML, PNG image, files) --------------------------

proc validateClipText(text: string) =
  if '\0' in text or validateUtf8(text) != -1:
    raise newException(ClipboardError,
      "Clipboard text must be valid UTF-8 without NUL")

proc clipboardHandle(): pointer =
  let display = gdk_display_get_default()
  if display == nil:
    raise newException(ClipboardError, "GDK4 display is unavailable")
  result = gdk_display_get_clipboard(display)
  if result == nil:
    raise newException(ClipboardError, "GDK4 clipboard is unavailable")

proc onTextReady(board, res, data: pointer) {.cdecl.} =
  let op = cast[AsyncOp](data)
  defer:
    if op != nil:
      op.done = true
      GC_unref(op)
  ffiFirewall("gtk4.desktop.textReady"):
    if op == nil: return
    let raw = gdk_clipboard_read_text_finish(board, res, nil)
    if raw != nil:
      if not op.cancelled: op.textVal = $raw
      g_free(raw)

proc onChunkReady(stream, res, data: pointer) {.cdecl.} =
  var continued = false
  let op = cast[AsyncOp](data)
  defer:
    if not continued and op != nil:
      if op.stream != nil:
        g_object_unref(op.stream)
        op.stream = nil
      op.done = true
      GC_unref(op)
  ffiFirewall("gtk4.desktop.chunkReady"):
    if op == nil: return
    let chunk = g_input_stream_read_bytes_finish(stream, res, nil)
    if chunk != nil:
      var n: csize_t = 0
      let ptrData = g_bytes_get_data(chunk, addr n)
      if not op.cancelled and ptrData != nil and n > 0:
        let oldLen = op.textVal.len
        op.textVal.setLen(oldLen + int(n))
        copyMem(addr op.textVal[oldLen], ptrData, int(n))
      g_bytes_unref(chunk)
      if not op.cancelled and n > 0:
        continued = true
        g_input_stream_read_bytes_async(stream, 65536, 0, op.cancellable,
                                        onChunkReady, cast[pointer](op))

proc onMimeReady(board, res, data: pointer) {.cdecl.} =
  var continued = false
  let op = cast[AsyncOp](data)
  defer:
    if not continued and op != nil:
      op.done = true
      GC_unref(op)
  ffiFirewall("gtk4.desktop.mimeReady"):
    if op == nil: return
    var outMime: cstring = nil
    let stream = gdk_clipboard_read_finish(board, res, addr outMime, nil)
    if stream != nil and not op.cancelled:
      op.stream = stream
      continued = true
      g_input_stream_read_bytes_async(stream, 65536, 0, op.cancellable,
                                      onChunkReady, cast[pointer](op))
      return
    if stream != nil:
      g_object_unref(stream)

proc onTextureReady(board, res, data: pointer) {.cdecl.} =
  let op = cast[AsyncOp](data)
  defer:
    if op != nil:
      op.done = true
      GC_unref(op)
  ffiFirewall("gtk4.desktop.textureReady"):
    if op == nil: return
    let tex = gdk_clipboard_read_texture_finish(board, res, nil)
    if tex != nil:
      defer: g_object_unref(tex)
      if not op.cancelled:
        let pngBytes = gdk_texture_save_to_png_bytes(tex)
        if pngBytes != nil:
          defer: g_bytes_unref(pngBytes)
          var n: csize_t = 0
          let ptrData = g_bytes_get_data(pngBytes, addr n)
          if ptrData != nil and n > 0:
            op.textVal = newString(int(n))
            copyMem(addr op.textVal[0], ptrData, int(n))

proc readMimeSync(mimes: openArray[string]): string =
  initGtk4()
  let op = AsyncOp(cancellable: g_cancellable_new())
  defer:
    if op.cancellable != nil: g_object_unref(op.cancellable)
  GC_ref(op)
  let cArr = allocCStringArray(mimes)
  defer: deallocCStringArray(cArr)
  gdk_clipboard_read_async(clipboardHandle(), cArr, 0, op.cancellable,
                           onMimeReady, cast[pointer](op))
  waitAsync(op, 3000)
  op.textVal

proc writeBytesContent(mime: string, data: string) =
  initGtk4()
  let bytes =
    if data.len > 0: g_bytes_new(unsafeAddr data[0], csize_t(data.len))
    else: g_bytes_new(nil, 0)
  defer: g_bytes_unref(bytes)
  let provider = gdk_content_provider_new_for_bytes(mime.cstring, bytes)
  if provider == nil:
    raise newException(ClipboardError, "Cannot create GDK4 content provider")
  defer: g_object_unref(provider)
  if gdk_clipboard_set_content(clipboardHandle(), provider) == 0:
    raise newException(ClipboardError, "Cannot set GDK4 clipboard content")

proc gtk4Clipboard*(): Clipboard =
  result = Clipboard()
  result.writeText = proc(text: string) =
    validateClipText(text)
    initGtk4()
    gdk_clipboard_set_text(clipboardHandle(), text.cstring)
  result.readText = proc(): string =
    initGtk4()
    let op = AsyncOp(cancellable: g_cancellable_new())
    defer:
      if op.cancellable != nil: g_object_unref(op.cancellable)
    GC_ref(op)
    gdk_clipboard_read_text_async(clipboardHandle(), op.cancellable,
                                  onTextReady, cast[pointer](op))
    waitAsync(op, 3000)
    op.textVal
  result.writeHTML = proc(html: string) =
    validateClipText(html)
    writeBytesContent("text/html", html)
  result.readHTML = proc(): string =
    readMimeSync(["text/html"])
  result.writeImage = proc(png: string) =
    initGtk4()
    if png.len == 0:
      raise newException(ClipboardError, "Invalid empty PNG clipboard image")
    let bytes = g_bytes_new(unsafeAddr png[0], csize_t(png.len))
    defer: g_bytes_unref(bytes)
    let tex = gdk_texture_new_from_bytes(bytes, nil)
    if tex == nil:
      raise newException(ClipboardError, "Invalid PNG clipboard image")
    defer: g_object_unref(tex)
    gdk_clipboard_set_texture(clipboardHandle(), tex)
  result.readImage = proc(): string =
    initGtk4()
    let op = AsyncOp(cancellable: g_cancellable_new())
    defer:
      if op.cancellable != nil: g_object_unref(op.cancellable)
    GC_ref(op)
    gdk_clipboard_read_texture_async(clipboardHandle(), op.cancellable,
                                     onTextureReady, cast[pointer](op))
    waitAsync(op, 3000)
    op.textVal
  result.writeFiles = proc(paths: seq[string]) =
    initGtk4()
    if paths.len == 0:
      discard gdk_clipboard_set_content(clipboardHandle(), nil)
      return
    var uriList = ""
    for p in paths:
      uriList.add localFileUri(p) & "\r\n"
    writeBytesContent("text/uri-list", uriList)
  result.readFiles = proc(): seq[string] =
    let raw = readMimeSync(["text/uri-list"])
    if raw.len == 0: return
    var drop: DropData
    for line in raw.splitLines():
      let trimmed = line.strip(chars = {' ', '\t', '\r', '\0'})
      if trimmed.len > 0 and not trimmed.startsWith("#"):
        drop.addDropUri(trimmed)
    move(drop.files)
  result.clear = proc() =
    initGtk4()
    discard gdk_clipboard_set_content(clipboardHandle(), nil)

# --- Async Dialogs (A3: GtkFileDialog & GtkAlertDialog) --------------------

proc validateExtension(value: string): string =
  result = value.strip(chars = {'.', ' '})
  for ch in result:
    if ch in {';', '*', '?', '/', '\\', '\0', ':', '|', '<', '>', '"'}:
      raise newException(BackendError,
        "File filters must be extensions, such as txt or .json")

proc cancelActiveGtk4Dialogs*() =
  ## Cancel all in-flight modal dialogs when a window or backend closes.
  for op in activeDialogOps:
    op.cancelled = true
    op.done = true
    if op.cancellable != nil:
      g_cancellable_cancel(op.cancellable)

proc beginDialogOp(): AsyncOp =
  if dialogDepth > 0:
    raise newException(BackendError, "A modal GTK4 dialog is already active")
  inc dialogDepth
  result = AsyncOp(cancellable: g_cancellable_new(), intVal: -1)
  activeDialogOps.add result

proc endDialogOp(op: AsyncOp) =
  for i, item in activeDialogOps:
    if item == op:
      activeDialogOps.delete(i)
      break
  if op.cancellable != nil:
    g_object_unref(op.cancellable)
    op.cancellable = nil
  if dialogDepth > 0: dec dialogDepth

proc onOpenSingleDone(dialog, res, data: pointer) {.cdecl.} =
  let op = cast[AsyncOp](data)
  defer:
    if op != nil:
      op.done = true
      GC_unref(op)
  ffiFirewall("gtk4.desktop.openSingle"):
    if op == nil: return
    let file = gtk_file_dialog_open_finish(dialog, res, nil)
    if file != nil:
      defer: g_object_unref(file)
      if not op.cancelled:
        let p = g_file_get_path(file)
        if p != nil:
          op.filesVal.add $p
          g_free(p)

proc onOpenMultiDone(dialog, res, data: pointer) {.cdecl.} =
  let op = cast[AsyncOp](data)
  defer:
    if op != nil:
      op.done = true
      GC_unref(op)
  ffiFirewall("gtk4.desktop.openMulti"):
    if op == nil: return
    let model = gtk_file_dialog_open_multiple_finish(dialog, res, nil)
    if model != nil:
      defer: g_object_unref(model)
      if not op.cancelled:
        let count = g_list_model_get_n_items(model)
        for i in 0'u32 ..< count:
          let file = g_list_model_get_item(model, i)
          if file != nil:
            let p = g_file_get_path(file)
            if p != nil:
              op.filesVal.add $p
              g_free(p)
            g_object_unref(file)

proc onFolderDone(dialog, res, data: pointer) {.cdecl.} =
  let op = cast[AsyncOp](data)
  defer:
    if op != nil:
      op.done = true
      GC_unref(op)
  ffiFirewall("gtk4.desktop.folderDone"):
    if op == nil: return
    let file = gtk_file_dialog_select_folder_finish(dialog, res, nil)
    if file != nil:
      defer: g_object_unref(file)
      if not op.cancelled:
        let p = g_file_get_path(file)
        if p != nil:
          op.filesVal.add $p
          g_free(p)

proc onSaveDone(dialog, res, data: pointer) {.cdecl.} =
  let op = cast[AsyncOp](data)
  defer:
    if op != nil:
      op.done = true
      GC_unref(op)
  ffiFirewall("gtk4.desktop.saveDone"):
    if op == nil: return
    let file = gtk_file_dialog_save_finish(dialog, res, nil)
    if file != nil:
      defer: g_object_unref(file)
      if not op.cancelled:
        let p = g_file_get_path(file)
        if p != nil:
          op.textVal = $p
          g_free(p)

proc onAlertDone(dialog, res, data: pointer) {.cdecl.} =
  let op = cast[AsyncOp](data)
  defer:
    if op != nil:
      op.done = true
      GC_unref(op)
  ffiFirewall("gtk4.desktop.alertDone"):
    if op == nil: return
    let idx = gtk_alert_dialog_choose_finish(dialog, res, nil)
    if not op.cancelled:
      op.intVal = int(idx)

proc attachFileFilters(dialog: pointer, filters: seq[string]) =
  var patterns: seq[string]
  for f in filters:
    let ext = validateExtension(f)
    if ext.len > 0: patterns.add "*." & ext
  if patterns.len == 0: return
  let filter = gtk_file_filter_new()
  if filter == nil: return
  gtk_file_filter_set_name(filter, "Allowed files")
  for pat in patterns:
    gtk_file_filter_add_pattern(filter, pat.cstring)
  let store = g_list_store_new(gtk_file_filter_get_type())
  if store != nil:
    g_list_store_append(store, filter)
    gtk_file_dialog_set_filters(dialog, store)
    g_object_unref(store)
  g_object_unref(filter)

proc gtk4MessageDialog*(parent: pointer, title, text: string,
                        buttons: seq[string], timeoutMs: cuint = 0): int =
  initGtk4()
  let labels = if buttons.len > 0: buttons else: @["OK"]
  let msg = if title.len > 0: title else: "Nimi"
  let dialog = gtk_alert_dialog_new("%s".cstring, msg.cstring)
  if dialog == nil:
    raise newException(BackendError, "Cannot create GtkAlertDialog")
  defer: g_object_unref(dialog)
  if text.len > 0:
    gtk_alert_dialog_set_detail(dialog, text.cstring)
  gtk_alert_dialog_set_modal(dialog, 1)
  let cLabels = allocCStringArray(labels)
  defer: deallocCStringArray(cLabels)
  gtk_alert_dialog_set_buttons(dialog, cLabels)

  let op = beginDialogOp()
  defer: endDialogOp(op)
  GC_ref(op)
  gtk_alert_dialog_choose(dialog, parent, op.cancellable, onAlertDone, cast[pointer](op))
  waitAsync(op, timeoutMs)
  if op.cancelled or op.intVal < 0: -1
  elif op.intVal < labels.len: op.intVal
  else: 0

proc gtk4Dialogs*(parentProvider: proc(): pointer {.closure.}): Dialogs =
  proc openDialog(title, defaultPath: string, multiple, directory: bool,
                  filters: seq[string]): seq[string] =
    initGtk4()
    let dialog = gtk_file_dialog_new()
    if dialog == nil:
      raise newException(BackendError, "Cannot create GtkFileDialog")
    defer: g_object_unref(dialog)
    if title.len > 0: gtk_file_dialog_set_title(dialog, title.cstring)
    gtk_file_dialog_set_modal(dialog, 1)
    if defaultPath.len > 0:
      let folder = if dirExists(defaultPath): defaultPath else: parentDir(defaultPath)
      if folder.len > 0:
        let gfile = g_file_new_for_path(folder.cstring)
        if gfile != nil:
          gtk_file_dialog_set_initial_folder(dialog, gfile)
          g_object_unref(gfile)
    if filters.len > 0 and not directory:
      attachFileFilters(dialog, filters)
    let op = beginDialogOp()
    defer: endDialogOp(op)
    GC_ref(op)
    let parent = if parentProvider != nil: parentProvider() else: nil
    if directory:
      gtk_file_dialog_select_folder(dialog, parent, op.cancellable, onFolderDone, cast[pointer](op))
    elif multiple:
      gtk_file_dialog_open_multiple(dialog, parent, op.cancellable, onOpenMultiDone, cast[pointer](op))
    else:
      gtk_file_dialog_open(dialog, parent, op.cancellable, onOpenSingleDone, cast[pointer](op))
    waitAsync(op)
    op.filesVal

  proc saveDialog(title, defaultPath, defaultExtension: string,
                  filters: seq[string]): string =
    initGtk4()
    let dialog = gtk_file_dialog_new()
    if dialog == nil:
      raise newException(BackendError, "Cannot create GtkFileDialog")
    defer: g_object_unref(dialog)
    if title.len > 0: gtk_file_dialog_set_title(dialog, title.cstring)
    gtk_file_dialog_set_modal(dialog, 1)
    if defaultPath.len > 0:
      var name = lastPathPart(defaultPath)
      let ext = defaultExtension.strip(chars = {'.'})
      if ext.len > 0 and splitFile(name).ext.len == 0:
        name.add "." & ext
      if name.len > 0:
        gtk_file_dialog_set_initial_name(dialog, name.cstring)
      let folder = parentDir(defaultPath)
      if folder.len > 0:
        let gfile = g_file_new_for_path(folder.cstring)
        if gfile != nil:
          gtk_file_dialog_set_initial_folder(dialog, gfile)
          g_object_unref(gfile)
    if filters.len > 0:
      attachFileFilters(dialog, filters)
    let op = beginDialogOp()
    defer: endDialogOp(op)
    GC_ref(op)
    let parent = if parentProvider != nil: parentProvider() else: nil
    gtk_file_dialog_save(dialog, parent, op.cancellable, onSaveDone, cast[pointer](op))
    waitAsync(op)
    op.textVal

  result = Dialogs()
  result.open = proc(title, defaultPath: string, multiple, directory: bool): seq[string] =
    openDialog(title, defaultPath, multiple, directory, @[])
  result.openWith = proc(title, defaultPath: string, multiple, directory: bool,
                         filters: seq[string]): seq[string] =
    openDialog(title, defaultPath, multiple, directory, filters)
  result.save = proc(title, defaultPath: string): string =
    saveDialog(title, defaultPath, "", @[])
  result.saveWith = proc(title, defaultPath, defaultExtension: string,
                         filters: seq[string]): string =
    saveDialog(title, defaultPath, defaultExtension, filters)
  result.message = proc(title, text: string): int =
    let parent = if parentProvider != nil: parentProvider() else: nil
    discard gtk4MessageDialog(parent, title, text, @["OK"])
    0
  result.messageWith = proc(title, text: string, buttons: seq[string]): int =
    let parent = if parentProvider != nil: parentProvider() else: nil
    if buttons.len == 0:
      discard gtk4MessageDialog(parent, title, text, @["OK"])
      0
    else:
      gtk4MessageDialog(parent, title, text, buttons)

# --- Menus (A3: GMenu + GSimpleActionGroup + GtkPopoverMenuBar / Popover) --

proc parseGtk4Accel*(text: string): tuple[keyval, mods: cuint, ok: bool] =
  let parsed = parseAccelTokens(text)
  if not parsed.ok: return
  if parsed.cmd or parsed.ctrl: result.mods = result.mods or GdkControlMask
  if parsed.shift: result.mods = result.mods or GdkShiftMask
  if parsed.alt: result.mods = result.mods or GdkMod1Mask
  let part = parsed.key
  if part.len == 1 and part[0] in {'a'..'z', '0'..'9'}:
    result.keyval = gdk_unicode_to_keyval(uint32(ord(part[0])))
  elif parsed.fnIndex > 0:
    result.keyval = cuint(0xffbe + parsed.fnIndex - 1)
  else:
    result.keyval = case part
      of "enter", "return": 0xff0d'u32
      of "tab": 0xff09'u32
      of "escape", "esc": 0xff1b'u32
      of "space": 0x0020'u32
      of "backspace": 0xff08'u32
      of "delete", "del": 0xffff'u32
      of "insert": 0xff63'u32
      of "home": 0xff50'u32
      of "end": 0xff57'u32
      of "pageup": 0xff55'u32
      of "pagedown": 0xff56'u32
      of "left": 0xff51'u32
      of "up": 0xff52'u32
      of "right": 0xff53'u32
      of "down": 0xff54'u32
      else: 0'u32
  result.ok = result.keyval != 0

proc dispatchGtk4MenuAction*(action: Gtk4MenuAction) =
  if action == nil or not action.enabled: return
  if action.role != mrNone:
    if action.roleDispatch != nil: action.roleDispatch(action.role)
  elif action.callbackId != 0 and action.handler.select != nil:
    action.handler.select(action.callbackId)

proc onGActionActivate(gaction, param, data: pointer) {.cdecl.} =
  guardedGtk4:
    let action = cast[Gtk4MenuAction](data)
    if action == nil: return
    if action.checkable:
      action.checked = not action.checked
      g_simple_action_set_state(gaction, g_variant_new_boolean(cint(action.checked)))
    dispatchGtk4MenuAction(action)

proc populateGMenu(gmenu, actionGroup: pointer, prefix: string,
                   items: seq[PlatformMenuItem], handler: MenuHandler,
                   roleDispatch: proc(role: MenuRole) {.closure.},
                   actions: var seq[Gtk4MenuAction], counter: var int) =
  var currentSection = g_menu_new()
  var sectionHasItems = false
  proc flushSection() =
    if sectionHasItems:
      g_menu_append_section(gmenu, nil, currentSection)
      g_object_unref(currentSection)
      currentSection = g_menu_new()
      sectionHasItems = false

  for item in items:
    if item.kind == pmiSeparator:
      flushSection()
      continue
    if item.kind == pmiSubmenu:
      let sub = g_menu_new()
      populateGMenu(sub, actionGroup, prefix, item.submenu, handler, roleDispatch,
                    actions, counter)
      g_menu_append_submenu(currentSection, item.label.cstring, sub)
      g_object_unref(sub)
      sectionHasItems = true
      continue
    inc counter
    let name = "item" & $counter
    let act = Gtk4MenuAction(
      name: name, label: item.label, role: item.role,
      callbackId: item.id, enabled: item.enabled,
      checkable: item.kind == pmiCheckbox, checked: item.checked,
      handler: handler, roleDispatch: roleDispatch)
    if item.accelerator.len > 0 and item.enabled:
      let accel = parseGtk4Accel(item.accelerator)
      if accel.ok:
        act.accelKey = accel.keyval
        act.accelMods = accel.mods
    let gact =
      if item.kind == pmiCheckbox:
        g_simple_action_new_stateful(name.cstring, nil,
          g_variant_new_boolean(cint(item.checked)))
      else:
        g_simple_action_new(name.cstring, nil)
    if gact != nil:
      g_simple_action_set_enabled(gact, cint(item.enabled))
      discard g_signal_connect_data(gact, "activate",
        cast[pointer](onGActionActivate), cast[pointer](act), nil, 0)
      g_action_map_add_action(actionGroup, gact)
      g_object_unref(gact)
    actions.add act
    let detailed = prefix & "." & name
    g_menu_append(currentSection, item.label.cstring, detailed.cstring)
    sectionHasItems = true

  flushSection()
  g_object_unref(currentSection)

proc buildGtk4MenuModel*(menu: PlatformMenu, prefix: string, handler: MenuHandler,
                         roleDispatch: proc(role: MenuRole) {.closure.},
                         actions: var seq[Gtk4MenuAction]): tuple[model, group: pointer] =
  let model = g_menu_new()
  let group = g_simple_action_group_new()
  var counter = 0
  for item in menu.items:
    if item.kind == pmiSubmenu:
      let sub = g_menu_new()
      populateGMenu(sub, group, prefix, item.submenu, handler, roleDispatch,
                    actions, counter)
      g_menu_append_submenu(model, item.label.cstring, sub)
      g_object_unref(sub)
    else:
      populateGMenu(model, group, prefix, @[item], handler, roleDispatch,
                    actions, counter)
  (model, group)

proc matchGtk4MenuKey*(actions: seq[Gtk4MenuAction], keyCode: int,
                       modifiers: uint32): bool =
  var keyval: cuint
  if keyCode in 32 .. 126:
    var ch = char(keyCode)
    if ch in {'A'..'Z'}: ch = char(ord(ch) + 32)
    keyval = gdk_unicode_to_keyval(uint32(ord(ch)))
  else:
    keyval = cuint(keyCode)
  var mods = 0'u32
  if (modifiers and KeyShift) != 0: mods = mods or GdkShiftMask
  if (modifiers and KeyControl) != 0: mods = mods or GdkControlMask
  if (modifiers and KeyAlt) != 0: mods = mods or GdkMod1Mask
  if (modifiers and KeyCommand) != 0: mods = mods or GdkControlMask
  for act in actions:
    if act.enabled and act.accelKey == keyval and act.accelMods == mods:
      dispatchGtk4MenuAction(act)
      return true
  false

# --- Displays, Theme, Notifications (A1/A4) --------------------------------

proc gtk4Screens*(): seq[PlatformDisplay] =
  if not gtk4Loaded: return
  let display = gdk_display_get_default()
  if display == nil: return
  let monitors = gdk_display_get_monitors(display)
  if monitors == nil: return
  let count = g_list_model_get_n_items(monitors)
  for i in 0'u32 ..< count:
    let mon = g_list_model_get_item(monitors, i)
    if mon == nil: continue
    defer: g_object_unref(mon)
    var geom: GdkRectangle
    gdk_monitor_get_geometry(mon, addr geom)
    let scale = max(1, int(gdk_monitor_get_scale_factor(mon)))
    var name = ""
    let model = gdk_monitor_get_model(mon)
    if model != nil: name = $model
    if name.len == 0:
      let conn = gdk_monitor_get_connector(mon)
      if conn != nil: name = $conn
    if name.len == 0: name = "Display " & $(int(i) + 1)
    result.add PlatformDisplay(
      id: $i, name: name,
      x: float32(geom.x), y: float32(geom.y),
      width: float32(geom.width), height: float32(geom.height),
      workX: float32(geom.x), workY: float32(geom.y),
      workWidth: float32(geom.width), workHeight: float32(geom.height),
      scale: float32(scale), primary: i == 0)

proc gtk4ThemeInfo*(): PlatformTheme =
  result = PlatformTheme(dark: false, accentR: 0.0, accentG: 0.48, accentB: 1.0)
  if not gtk4Loaded: return
  let settings = gtk_settings_get_default()
  if settings == nil: return
  var preferDark: cint = 0
  g_object_get(settings, "gtk-application-prefer-dark-theme".cstring, addr preferDark, nil)
  if preferDark != 0:
    result.dark = true
    return
  var themeName: cstring = nil
  g_object_get(settings, "gtk-theme-name".cstring, addr themeName, nil)
  if themeName != nil:
    let lower = ($themeName).toLowerAscii()
    g_free(themeName)
    if "dark" in lower:
      result.dark = true

proc onMonitorsChanged(model: pointer, pos, removed, added: cuint, data: pointer) {.cdecl.} =
  guardedGtk4:
    if gtk4DisplayCb != nil: gtk4DisplayCb()

proc onThemePropChanged(settings, pspec, data: pointer) {.cdecl.} =
  guardedGtk4:
    if gtk4ThemeCb != nil: gtk4ThemeCb()

proc hookGtk4DesktopChanges*() =
  if gtk4DesktopHooked or not gtk4Loaded: return
  gtk4DesktopHooked = true
  let display = gdk_display_get_default()
  if display != nil:
    let monitors = gdk_display_get_monitors(display)
    if monitors != nil:
      discard g_signal_connect_data(monitors, "items-changed",
        cast[pointer](onMonitorsChanged), nil, nil, 0)
  let settings = gtk_settings_get_default()
  if settings != nil:
    discard g_signal_connect_data(settings, "notify::gtk-theme-name",
      cast[pointer](onThemePropChanged), nil, nil, 0)
    discard g_signal_connect_data(settings, "notify::gtk-application-prefer-dark-theme",
      cast[pointer](onThemePropChanged), nil, nil, 0)

proc setGtk4DisplayHandler*(cb: proc()) =
  gtk4DisplayCb = cb
  hookGtk4DesktopChanges()

proc setGtk4ThemeHandler*(cb: proc()) =
  gtk4ThemeCb = cb
  hookGtk4DesktopChanges()

proc initGtk4Notifications*(appName: string) =
  gtk4NotifyAppName = if appName.len > 0: appName else: "Nimi"
  if ensureNotify():
    gtk4NotifyReady = notify_init(gtk4NotifyAppName.cstring) != 0

proc shutdownGtk4Notifications*() =
  if gtk4NotifyReady:
    let active = move(gtk4NotifyClicks)
    for n in active.keys: g_object_unref(n)
    notify_uninit()
    gtk4NotifyReady = false

proc onNotifyClosed(n, data: pointer) {.cdecl.} =
  ffiFirewall("gtk4.desktop.notifyClosed"):
    if n in gtk4NotifyClicks:
      gtk4NotifyClicks.del(n)
      g_object_unref(n)

proc onNotifyActivated(n: pointer, action: cstring, data: pointer) {.cdecl.} =
  guardedGtk4:
    let cb = gtk4NotifyClicks.getOrDefault(n)
    if cb != nil:
      gtk4NotifyClicks[n] = nil
      cb()

proc sendGtk4Notification*(n: PlatformNotification) =
  if not gtk4NotifyReady: return
  var body = n.body
  if n.subtitle.len > 0:
    body = if body.len > 0: n.subtitle & "\n" & body else: n.subtitle
  let title = if n.title.len > 0: n.title else: gtk4NotifyAppName
  let note = notify_notification_new(title.cstring, body.cstring, "dialog-information".cstring)
  if note == nil: return
  if n.onClick != nil:
    gtk4NotifyClicks[note] = n.onClick
    notify_notification_add_action(note, "default", "Open",
      cast[pointer](onNotifyActivated), nil, nil)
    discard g_signal_connect_data(note, "closed",
      cast[pointer](onNotifyClosed), nil, nil, 0)
  let shown = notify_notification_show(note, nil)
  if n.onClick == nil: g_object_unref(note)
  elif shown == 0: onNotifyClosed(note, nil)

# --- inotify File Watcher (GLib main context) ------------------------------

proc emitWatch(st: Gtk4WatchState, path: string, kind: PlatformFileEventKind) =
  if st.handler != nil:
    ffiFirewall("gtk4.watch.emit"):
      st.handler(PlatformFileEvent(path: path, kind: kind))

proc addWatchDir(st: Gtk4WatchState, path: string) =
  if not dirExists(path): return
  let wd = inotify_add_watch(st.fd, path.cstring, InWatchMask)
  if wd >= 0: st.watches[cint(wd)] = path
  try:
    for kind, child in walkDir(path):
      if kind == pcDir: addWatchDir(st, child)
  except OSError:
    discard

proc drainWatch(fd, condition: cint, data: pointer): cint {.cdecl.} =
  ffiFirewallVal("gtk4.watch.drain", cint(1)):
    let st = cast[Gtk4WatchState](data)
    if st == nil or st.fd < 0: return 0
    var buffer = newSeq[byte](65536)
    while true:
      let count = posix.read(st.fd, addr buffer[0], buffer.len)
      if count <= 0: break
      var offset = 0
      while offset + sizeof(InotifyEvent) <= count:
        let ev = cast[ptr InotifyEvent](addr buffer[offset])
        let nameLen = int(ev.length)
        if offset + sizeof(InotifyEvent) + nameLen > count: break
        var name = ""
        if nameLen > 0:
          name = $cast[cstring](addr buffer[offset + sizeof(InotifyEvent)])
        offset += sizeof(InotifyEvent) + nameLen
        let mask = ev.mask
        if (mask and InQOverflow) != 0:
          emitWatch(st, st.root, pfeModified)
          continue
        if (mask and InIgnored) != 0:
          st.watches.del(ev.wd)
          continue
        let base = st.watches.getOrDefault(ev.wd, st.root)
        let full = if name.len > 0: base / name else: base
        if (mask and InCreate) != 0:
          if (mask and InIsDir) != 0: addWatchDir(st, full)
          emitWatch(st, full, pfeCreated)
        elif (mask and (InDelete or InDeleteSelf)) != 0:
          emitWatch(st, full, pfeRemoved)
        elif (mask and (InMovedFrom or InMovedTo or InMoveSelf)) != 0:
          emitWatch(st, full, pfeRenamed)
        elif (mask and (InModify or InCloseWrite or InAttrib)) != 0:
          emitWatch(st, full, pfeModified)
    cint(1)

proc gtk4WatchFiles*(path: string, h: proc(e: PlatformFileEvent)): NativeFileWatcher =
  initGtk4()
  let fd = inotify_init1(InNonblock or InCloexec)
  if fd < 0:
    raise newException(BackendError, "Cannot initialize inotify")
  let absPath = absolutePath(path)
  let st = Gtk4WatchState(fd: fd, root: absPath, directory: dirExists(absPath), handler: h)
  if st.directory:
    addWatchDir(st, absPath)
  else:
    let wd = inotify_add_watch(fd, absPath.cstring, InWatchMask)
    if wd >= 0: st.watches[cint(wd)] = absPath
  GC_ref(st)
  st.source = g_unix_fd_add(fd, 1, drainWatch, cast[pointer](st))
  gtk4Watches.add st
  let id = nextGtk4WatchId
  inc nextGtk4WatchId
  result = NativeFileWatcher(id: id)
  result.close = proc() =
    if st.fd < 0: return
    if st.source != 0:
      discard g_source_remove(st.source)
      st.source = 0
    discard posix.close(st.fd)
    st.fd = -1
    for i, item in gtk4Watches:
      if item == st:
        gtk4Watches.delete(i)
        break
    GC_unref(st)

proc closeAllGtk4Watches*() =
  while gtk4Watches.len > 0:
    let st = gtk4Watches.pop()
    if st.source != 0:
      discard g_source_remove(st.source)
      st.source = 0
    if st.fd >= 0:
      discard posix.close(st.fd)
      st.fd = -1
    GC_unref(st)
