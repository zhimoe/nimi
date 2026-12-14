// Check the target system libraries independently of Nimi's GTK3 backend.
#include <gtk/gtk.h>
#include <webkit/webkit.h>

int main(void) {
    gtk_init();
    const char *error = gtk_check_version(4, 14, 0);
    if (error) g_error("%s", error);
    GdkDisplay *display = gdk_display_get_default();
    g_print("%s, GTK %u.%u, WebKit %u.%u\n", G_OBJECT_TYPE_NAME(display),
            gtk_get_major_version(), gtk_get_minor_version(),
            webkit_get_major_version(), webkit_get_minor_version());
    GtkWidget *window = gtk_window_new();
    GtkWidget *view = webkit_web_view_new();
    gtk_window_set_child(GTK_WINDOW(window), view);
    gtk_window_present(GTK_WINDOW(window));
    gboolean mapped = gtk_widget_get_mapped(view);
    gtk_window_destroy(GTK_WINDOW(window));
    return mapped ? 0 : 1;
}
