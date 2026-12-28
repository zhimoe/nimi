## D-Bus StatusNotifierItem (SNI) + DBusMenu tray implementation.
##
## Uses GIO GDBus directly, works on both
## X11 and Wayland (KDE Plasma, GNOME with AppIndicator extension), and
## degrades gracefully when org.kde.StatusNotifierWatcher is not running.

when not defined(linux):
  {.error: "Linux StatusNotifierItem tray requires Linux".}

import std/[posix, tables]
import ../[contract, firewall]
import ./ffi_glib

const
  BusSessionType = 2
  SniObjectPath = "/StatusNotifierItem"
  SniMenuPath = "/MenuBar"
  SniInterface = "org.kde.StatusNotifierItem"
  WatcherBus = "org.kde.StatusNotifierWatcher"
  WatcherPath = "/StatusNotifierWatcher"
  WatcherInterface = "org.kde.StatusNotifierWatcher"
  DbusMenuInterface = "com.canonical.dbusmenu"

  SniXml = """
<node>
  <interface name="org.kde.StatusNotifierItem">
    <method name="Activate">
      <arg name="x" type="i" direction="in"/>
      <arg name="y" type="i" direction="in"/>
    </method>
    <method name="SecondaryActivate">
      <arg name="x" type="i" direction="in"/>
      <arg name="y" type="i" direction="in"/>
    </method>
    <method name="ContextMenu">
      <arg name="x" type="i" direction="in"/>
      <arg name="y" type="i" direction="in"/>
    </method>
    <signal name="NewTitle"/>
    <signal name="NewToolTip"/>
    <signal name="NewIcon"/>
    <signal name="NewStatus">
      <arg name="status" type="s"/>
    </signal>
    <property name="Category" type="s" access="read"/>
    <property name="Id" type="s" access="read"/>
    <property name="Title" type="s" access="read"/>
    <property name="Status" type="s" access="read"/>
    <property name="IconName" type="s" access="read"/>
    <property name="ItemIsMenu" type="b" access="read"/>
    <property name="Menu" type="o" access="read"/>
  </interface>
</node>
"""

  DbusMenuXml = """
<node>
  <interface name="com.canonical.dbusmenu">
    <method name="GetLayout">
      <arg name="parentId" type="i" direction="in"/>
      <arg name="recursionDepth" type="i" direction="in"/>
      <arg name="propertyNames" type="as" direction="in"/>
      <arg name="revision" type="u" direction="out"/>
      <arg name="layout" type="(ia{sv}av)" direction="out"/>
    </method>
    <method name="Event">
      <arg name="id" type="i" direction="in"/>
      <arg name="eventId" type="s" direction="in"/>
      <arg name="data" type="v" direction="in"/>
      <arg name="timestamp" type="u" direction="in"/>
    </method>
    <method name="AboutToShow">
      <arg name="id" type="i" direction="in"/>
      <arg name="needUpdate" type="b" direction="out"/>
    </method>
    <signal name="LayoutUpdated">
      <arg name="revision" type="u"/>
      <arg name="parent" type="i"/>
    </signal>
    <property name="Version" type="u" access="read"/>
    <property name="Status" type="s" access="read"/>
  </interface>
</node>
"""

type
  GDBusMethodCall = proc(connection, sender, objectPath, interfaceName,
                         methodName, parameters, invocation, userData: pointer) {.cdecl.}
  GDBusGetProperty = proc(connection, sender, objectPath, interfaceName,
                          propertyName, error, userData: pointer): pointer {.cdecl.}
  GDBusSetProperty = proc(connection, sender, objectPath, interfaceName,
                          propertyName, value, error, userData: pointer): cint {.cdecl.}
  GDBusVTable {.bycopy.} = object
    methodCall: GDBusMethodCall
    getProperty: GDBusGetProperty
    setProperty: GDBusSetProperty
    padding: array[8, pointer]

  SniMenuItem = object
    dbusId: int32
    label: string
    callbackId: uint32
    enabled: bool
    checked: bool
    isSeparator: bool
    isCheckbox: bool
    children: seq[SniMenuItem]

  SniTrayState = ref object
    id: uint64
    busName: string
    title: string
    tooltip: string
    iconName: string
    connection: pointer
    sniNodeInfo: pointer
    menuNodeInfo: pointer
    sniRegId: cuint
    menuRegId: cuint
    ownerId: cuint
    watcherRegistered*: bool
    revision: uint32
    menuItems: seq[SniMenuItem]
    byDbusId: Table[int32, SniMenuItem]
    handler: MenuHandler
    removed: bool

var
  sniTrays: Table[uint64, SniTrayState]
  nextSniId = 1'u64

proc buildMenuTree(items: seq[PlatformMenuItem], nextId: var int32,
                   flat: var Table[int32, SniMenuItem]): seq[SniMenuItem] =
  for item in items:
    inc nextId
    var node = SniMenuItem(
      dbusId: nextId,
      label: item.label,
      callbackId: item.id,
      enabled: item.enabled,
      checked: item.checked,
      isSeparator: item.kind == pmiSeparator,
      isCheckbox: item.kind == pmiCheckbox)
    if item.kind == pmiSubmenu:
      node.children = buildMenuTree(item.submenu, nextId, flat)
    flat[node.dbusId] = node
    result.add node

proc variantMenuItem(item: SniMenuItem): pointer =
  let dictType = g_variant_type_new("a{sv}")
  let propsBuilder = g_variant_builder_new(dictType)
  g_variant_type_free(dictType)
  if item.isSeparator:
    g_variant_builder_add(propsBuilder, "{sv}", "type".cstring,
                          g_variant_new_string("separator"))
  else:
    g_variant_builder_add(propsBuilder, "{sv}", "label".cstring,
                          g_variant_new_string(item.label.cstring))
    g_variant_builder_add(propsBuilder, "{sv}", "enabled".cstring,
                          g_variant_new_boolean(cint(item.enabled)))
    if item.isCheckbox:
      g_variant_builder_add(propsBuilder, "{sv}", "toggle-type".cstring,
                            g_variant_new_string("checkmark"))
      g_variant_builder_add(propsBuilder, "{sv}", "toggle-state".cstring,
                            g_variant_new_int32(if item.checked: 1'i32 else: 0'i32))
    if item.children.len > 0:
      g_variant_builder_add(propsBuilder, "{sv}", "children-display".cstring,
                            g_variant_new_string("submenu"))
  let props = g_variant_builder_end(propsBuilder)
  g_variant_builder_unref(propsBuilder)

  let arrType = g_variant_type_new("av")
  let childBuilder = g_variant_builder_new(arrType)
  g_variant_type_free(arrType)
  for ch in item.children:
    let sub = variantMenuItem(ch)
    g_variant_builder_add(childBuilder, "v", sub)
  let children = g_variant_builder_end(childBuilder)
  g_variant_builder_unref(childBuilder)

  var tupleParts = [g_variant_new_int32(item.dbusId), props, children]
  g_variant_new_tuple(addr tupleParts[0], 3)

proc variantRootLayout(tray: SniTrayState): pointer =
  let root = SniMenuItem(dbusId: 0, label: "", enabled: true, children: tray.menuItems)
  variantMenuItem(root)

proc sniMethodCall(connection, sender, objectPath, interfaceName,
                   methodName, parameters, invocation, userData: pointer) {.cdecl.} =
  ffiFirewall("linux.tray.sniMethodCall"):
    g_dbus_method_invocation_return_value(invocation, nil)

proc sniGetProperty(connection, sender, objectPath, interfaceName,
                    propertyName, error, userData: pointer): pointer {.cdecl.} =
  ffiFirewallVal("linux.tray.sniGetProperty", pointer(nil)):
    let tray = cast[SniTrayState](userData)
    if tray == nil or propertyName == nil: return nil
    case $cast[cstring](propertyName)
    of "Category": g_variant_new_string("ApplicationStatus")
    of "Id": g_variant_new_string(tray.busName.cstring)
    of "Title": g_variant_new_string(tray.title.cstring)
    of "Status": g_variant_new_string("Active")
    of "IconName": g_variant_new_string(tray.iconName.cstring)
    of "ItemIsMenu": g_variant_new_boolean(1)
    of "Menu": g_variant_new_object_path(SniMenuPath)
    else: nil

proc menuMethodCall(connection, sender, objectPath, interfaceName,
                    methodName, parameters, invocation, userData: pointer) {.cdecl.} =
  var replied = false
  ffiFirewall("linux.tray.menuMethodCall"):
    let tray = cast[SniTrayState](userData)
    if tray == nil or methodName == nil:
      replied = true
      g_dbus_method_invocation_return_value(invocation, nil)
      return
    case $cast[cstring](methodName)
    of "GetLayout":
      var parts = [g_variant_new_uint32(tray.revision), variantRootLayout(tray)]
      let reply = g_variant_new_tuple(addr parts[0], 2)
      replied = true
      g_dbus_method_invocation_return_value(invocation, reply)
    of "AboutToShow":
      var parts = [g_variant_new_boolean(0)]
      let reply = g_variant_new_tuple(addr parts[0], 1)
      replied = true
      g_dbus_method_invocation_return_value(invocation, reply)
    of "Event":
      if parameters != nil:
        let idVar = g_variant_get_child_value(parameters, 0)
        let evVar = g_variant_get_child_value(parameters, 1)
        var itemId: int32 = 0
        var evName = ""
        if idVar != nil:
          itemId = g_variant_get_int32(idVar)
          g_variant_unref(idVar)
        if evVar != nil:
          let s = g_variant_get_string(evVar, nil)
          if s != nil: evName = $s
          g_variant_unref(evVar)
        if evName == "clicked" and tray.byDbusId.hasKey(itemId):
          let item = tray.byDbusId[itemId]
          if item.enabled and item.callbackId != 0 and tray.handler.select != nil:
            ffiFirewall("linux.tray.menuClick"):
              tray.handler.select(item.callbackId)
      replied = true
      g_dbus_method_invocation_return_value(invocation, nil)
    else:
      replied = true
      g_dbus_method_invocation_return_value(invocation, nil)
  if not replied and invocation != nil:
    try: g_dbus_method_invocation_return_value(invocation, nil)
    except Exception: discard

proc menuGetProperty(connection, sender, objectPath, interfaceName,
                     propertyName, error, userData: pointer): pointer {.cdecl.} =
  ffiFirewallVal("linux.tray.menuGetProperty", pointer(nil)):
    if propertyName == nil: return nil
    case $cast[cstring](propertyName)
    of "Version": g_variant_new_uint32(3'u32)
    of "Status": g_variant_new_string("normal")
    else: nil

var
  sniVTable = GDBusVTable(methodCall: sniMethodCall, getProperty: sniGetProperty)
  menuVTable = GDBusVTable(methodCall: menuMethodCall, getProperty: menuGetProperty)

proc registerWithWatcher(tray: SniTrayState): bool =
  if tray.connection == nil or g_dbus_connection_call_sync == nil:
    return false
  var serviceArg = g_variant_new_string(tray.busName.cstring)
  let args = g_variant_new_tuple(addr serviceArg, 1)
  var err: pointer = nil
  let reply = g_dbus_connection_call_sync(
    tray.connection, WatcherBus, WatcherPath, WatcherInterface,
    "RegisterStatusNotifierItem", args, nil, 0, 500, nil, addr err)
  if err != nil:
    if g_error_free != nil: g_error_free(err)
  if reply != nil:
    g_variant_unref(reply)
    return true
  false

proc sniHostAvailable*(): bool =
  ## Probe whether a StatusNotifierWatcher host is active on the session bus.
  if g_bus_get_sync == nil or g_dbus_connection_call_sync == nil:
    return false
  var err: pointer = nil
  let conn = g_bus_get_sync(BusSessionType, nil, addr err)
  if err != nil:
    if g_error_free != nil: g_error_free(err)
  if conn == nil: return false
  defer: g_object_unref(conn)
  var arg = g_variant_new_string(WatcherBus)
  let params = g_variant_new_tuple(addr arg, 1)
  let reply = g_dbus_connection_call_sync(
    conn, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
    "NameHasOwner", params, nil, 0, 300, nil, addr err)
  if err != nil:
    if g_error_free != nil: g_error_free(err)
  if reply == nil: return false
  defer: g_variant_unref(reply)
  let child = g_variant_get_child_value(reply, 0)
  if child == nil: return false
  defer: g_variant_unref(child)
  let t = g_variant_get_type_string(child)
  if t != nil and $t == "b":
    # Non-zero boolean variant is present if watcher owns the name.
    return g_variant_get_boolean(child) != 0
  false

proc removeSniTray(tray: SniTrayState) =
  if tray == nil or tray.removed: return
  tray.removed = true
  if tray.connection != nil:
    if tray.sniRegId != 0:
      discard g_dbus_connection_unregister_object(tray.connection, tray.sniRegId)
      tray.sniRegId = 0
    if tray.menuRegId != 0:
      discard g_dbus_connection_unregister_object(tray.connection, tray.menuRegId)
      tray.menuRegId = 0
    if tray.ownerId != 0:
      g_bus_unown_name(tray.ownerId)
      tray.ownerId = 0
    g_object_unref(tray.connection)
    tray.connection = nil
  if tray.sniNodeInfo != nil:
    g_dbus_node_info_unref(tray.sniNodeInfo)
    tray.sniNodeInfo = nil
  if tray.menuNodeInfo != nil:
    g_dbus_node_info_unref(tray.menuNodeInfo)
    tray.menuNodeInfo = nil
  sniTrays.del(tray.id)

proc createSniTray*(opts: PlatformTrayOptions): NativeTray =
  let id = nextSniId
  inc nextSniId
  let pid = getpid()
  let tray = SniTrayState(
    id: id,
    busName: "org.kde.StatusNotifierItem-" & $pid & "-" & $id,
    title: if opts.title.len > 0: opts.title else: "Nimi",
    tooltip: opts.tooltip,
    iconName: "application-x-executable",
    revision: 1'u32)

  # Attempt session D-Bus registration; if no bus or watcher exists, keep the
  # tray object valid so apps run cleanly in headless or hostless GNOME setups.
  if g_bus_get_sync != nil:
    var err: pointer = nil
    let conn = g_bus_get_sync(BusSessionType, nil, addr err)
    if err != nil:
      if g_error_free != nil: g_error_free(err)
      err = nil
    if conn != nil:
      tray.connection = conn
      tray.sniNodeInfo = g_dbus_node_info_new_for_xml(SniXml, nil)
      tray.menuNodeInfo = g_dbus_node_info_new_for_xml(DbusMenuXml, nil)
      if tray.sniNodeInfo != nil:
        let iface = g_dbus_node_info_lookup_interface(tray.sniNodeInfo, SniInterface)
        if iface != nil:
          tray.sniRegId = g_dbus_connection_register_object(
            conn, SniObjectPath.cstring, iface, addr sniVTable,
            cast[pointer](tray), nil, nil)
      if tray.menuNodeInfo != nil:
        let iface = g_dbus_node_info_lookup_interface(tray.menuNodeInfo, DbusMenuInterface)
        if iface != nil:
          tray.menuRegId = g_dbus_connection_register_object(
            conn, SniMenuPath.cstring, iface, addr menuVTable,
            cast[pointer](tray), nil, nil)
      tray.ownerId = g_bus_own_name_on_connection(
        conn, tray.busName.cstring, 0, nil, nil, nil, nil)
      tray.watcherRegistered = registerWithWatcher(tray)

  sniTrays[id] = tray

  result = NativeTray(id: id)
  result.setTitle = proc(title: string) =
    if tray.removed: return
    tray.title = title
    if tray.connection != nil:
      discard g_dbus_connection_emit_signal(tray.connection, nil, SniObjectPath,
        SniInterface, "NewTitle", nil, nil)
  result.setTooltip = proc(tooltip: string) =
    if tray.removed: return
    tray.tooltip = tooltip
    if tray.connection != nil:
      discard g_dbus_connection_emit_signal(tray.connection, nil, SniObjectPath,
        SniInterface, "NewToolTip", nil, nil)
  result.setMenu = proc(platformMenu: PlatformMenu, handler: MenuHandler) =
    if tray.removed: return
    tray.handler = handler
    tray.byDbusId.clear()
    var nextId: int32 = 0
    tray.menuItems = buildMenuTree(platformMenu.items, nextId, tray.byDbusId)
    inc tray.revision
    if tray.connection != nil:
      var parts = [g_variant_new_uint32(tray.revision), g_variant_new_int32(0)]
      let payload = g_variant_new_tuple(addr parts[0], 2)
      discard g_dbus_connection_emit_signal(tray.connection, nil, SniMenuPath,
        DbusMenuInterface, "LayoutUpdated", payload, nil)
  result.remove = proc() =
    removeSniTray(tray)

proc testSniTrayItem*(id: uint64, label: string): bool =
  ## Test hook: invoke a tray menu item without requiring a desktop panel host.
  let tray = sniTrays.getOrDefault(id)
  if tray == nil or tray.removed: return false
  for item in tray.byDbusId.values:
    if item.label == label and item.enabled:
      if item.callbackId != 0 and tray.handler.select != nil:
        tray.handler.select(item.callbackId)
      return true
  false

proc sniTrayRegistered*(id: uint64): bool =
  let tray = sniTrays.getOrDefault(id)
  tray != nil and tray.watcherRegistered

proc closeAllSniTrays*() =
  var ids: seq[uint64]
  for id in sniTrays.keys: ids.add id
  for id in ids:
    removeSniTray(sniTrays.getOrDefault(id))
