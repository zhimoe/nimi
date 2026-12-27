// External watcher on a private session bus. Read the exported menu and
// dispatch its first item over D-Bus, without calling Nimi's test hook.
#include <gio/gio.h>
#define WATCHER "org.kde.StatusNotifierWatcher"
#define MENU "com.canonical.dbusmenu"

static GMainLoop *loop;
static char *service;
static void registered(GDBusConnection *bus, const char *sender, const char *path,
                       const char *iface, const char *method, GVariant *args,
                       GDBusMethodInvocation *call, gpointer data) {
    g_variant_get(args, "(s)", &service);
    g_dbus_method_invocation_return_value(call, NULL);
}
static void updated(GDBusConnection *bus, const char *sender, const char *path,
                    const char *iface, const char *name, GVariant *args, gpointer data) {
    g_assert_nonnull(service);
    GError *err = NULL;
    GVariant *reply = g_dbus_connection_call_sync(bus, service, path, MENU, "GetLayout",
        g_variant_new("(iias)", 0, -1, NULL), G_VARIANT_TYPE("(u(ia{sv}av))"),
        G_DBUS_CALL_FLAGS_NONE, 3000, NULL, &err);
    g_assert_no_error(err);
    GVariant *root = g_variant_get_child_value(reply, 1);
    GVariant *children = g_variant_get_child_value(root, 2);
    GVariant *item;
    g_variant_get_child(children, 0, "v", &item);
    gint32 id;
    g_variant_get_child(item, 0, "i", &id);
    GVariant *props = g_variant_get_child_value(item, 1);
    const char *label;
    g_assert_true(g_variant_lookup(props, "label", "&s", &label));
    g_assert_cmpstr(label, ==, "Open");
    g_variant_unref(props);
    g_variant_unref(item);
    g_variant_unref(children);
    g_variant_unref(root);
    g_variant_unref(reply);
    reply = g_dbus_connection_call_sync(bus, service, path, MENU, "Event",
        g_variant_new("(isvu)", id, "clicked", g_variant_new_int32(0), 0u),
        NULL, G_DBUS_CALL_FLAGS_NONE, 3000, NULL, &err);
    g_assert_no_error(err);
    g_variant_unref(reply);
    g_main_loop_quit(loop);
}
int main(void) {
    GDBusConnection *bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, NULL);
    g_assert_nonnull(bus);
    GDBusNodeInfo *node = g_dbus_node_info_new_for_xml(
        "<node><interface name='" WATCHER "'><method name='RegisterStatusNotifierItem'>"
        "<arg type='s' direction='in'/></method></interface></node>", NULL);
    static const GDBusInterfaceVTable table = {.method_call = registered};
    g_assert(g_dbus_connection_register_object(bus, "/StatusNotifierWatcher",
        node->interfaces[0], &table, NULL, NULL, NULL));
    g_dbus_connection_signal_subscribe(bus, NULL, MENU, "LayoutUpdated", "/MenuBar",
        NULL, G_DBUS_SIGNAL_FLAGS_NONE, updated, NULL, NULL);
    g_bus_own_name_on_connection(bus, WATCHER, 0, NULL, NULL, NULL, NULL);
    loop = g_main_loop_new(NULL, FALSE);
    g_main_loop_run(loop);
    g_free(service);
    return 0;
}
