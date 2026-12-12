// Native GTK mapping/recovery fixture; run under a private Xvfb session.
#include <gtk/gtk.h>
#include <stdio.h>
#include <string.h>
extern int sd300_main_window_visible(void);
extern void sd300_platform_quit(void);
extern void sd300_configure_renderer(void);
void sd300_model_open(void) {}
static int changes = 0;
static int closes = 0;
void sd300_model_visibility_changed(void) { ++changes; }

static gboolean close_requested(GtkWindow *window, gpointer unused) {
    (void)window;
    (void)unused;
    ++closes;
    return FALSE;
}

static int expect(int wanted) {
    gint64 deadline = g_get_monotonic_time() + 2000000;
    do {
        while (g_main_context_iteration(NULL, FALSE)) {}
        if (sd300_main_window_visible() == wanted) return 1;
        g_usleep(1000);
    } while (g_get_monotonic_time() < deadline);
    fprintf(stderr, "GTK visibility expected %d, received %d\n",
            wanted, sd300_main_window_visible());
    return 0;
}

int main(void) {
    const char *option = gtk_check_version(4, 16, 0) == NULL ? "GDK_DISABLE" : "GDK_DEBUG";
    const char *disabled = gtk_check_version(4, 16, 0) == NULL ? "gl,vulkan" : "gl-disable,vulkan-disable";
    g_setenv("GDK_BACKEND", "x11", TRUE);
    g_unsetenv("LIBGL_ALWAYS_INDIRECT");
    g_unsetenv("GDK_DEBUG");
    g_unsetenv("GDK_DISABLE");
    g_setenv("GSK_RENDERER", "gl", TRUE);
    sd300_configure_renderer();
    if (strcmp(g_getenv("GSK_RENDERER"), "gl") != 0 ||
        g_getenv("LIBGL_ALWAYS_INDIRECT") != NULL) return 9;
    if (g_getenv(option) != NULL) return 12;
    g_unsetenv("GSK_RENDERER");
    g_setenv("GDK_DEBUG", "events", TRUE);
    sd300_configure_renderer();
    if (g_strcmp0(g_getenv("GDK_DEBUG"), "events") != 0 ||
        g_getenv("GDK_DISABLE") != NULL || g_getenv("LIBGL_ALWAYS_INDIRECT") != NULL) return 13;
    g_unsetenv("GDK_DEBUG");
    g_unsetenv("GSK_RENDERER");
    g_setenv("LIBGL_ALWAYS_INDIRECT", "0", TRUE);
    sd300_configure_renderer();
    if (g_strcmp0(g_getenv("LIBGL_ALWAYS_INDIRECT"), "0") != 0) return 15;
    g_unsetenv("LIBGL_ALWAYS_INDIRECT");
    g_unsetenv("GDK_DISABLE");
    g_unsetenv("GDK_DEBUG");
    g_unsetenv("GSK_RENDERER");
    sd300_configure_renderer();
    if (strcmp(g_getenv("GSK_RENDERER"), "cairo") != 0) return 10;
    if (g_strcmp0(g_getenv(option), disabled) != 0) return 14;
    const char *indirect = gtk_check_version(4, 16, 0) == NULL ? NULL : "1";
    if (g_strcmp0(g_getenv("LIBGL_ALWAYS_INDIRECT"), indirect) != 0) return 16;
    gtk_init();
    if (!expect(1)) return 1; // No surface yet: keep foreground sampling.
    GtkWidget *window = gtk_window_new();
    gtk_window_set_default_size(GTK_WINDOW(window), 320, 200);
    gtk_window_present(GTK_WINDOW(window));
    if (!expect(1)) return 2;
    if (!GSK_IS_CAIRO_RENDERER(gtk_native_get_renderer(GTK_NATIVE(window)))) return 11;
    changes = 0;
    gtk_widget_set_visible(window, FALSE);
    if (!expect(0)) return 3;
    if (changes == 0) return 6;
    changes = 0;
    gtk_window_present(GTK_WINDOW(window));
    if (!expect(1)) return 4;
    if (changes == 0) return 7;
    g_signal_connect(window, "close-request", G_CALLBACK(close_requested), NULL);
    sd300_platform_quit();
    while (g_main_context_iteration(NULL, FALSE)) {}
    if (closes != 1) {
        fprintf(stderr, "Owned quit bypassed the SDK's close-request cleanup\n");
        return 8;
    }
    if (!expect(1)) return 5;
    puts("GTK visible, hidden, recovery, startup and owned close-request states pass");
    return 0;
}
