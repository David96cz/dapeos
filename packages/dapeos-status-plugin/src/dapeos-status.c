#include <gtk/gtk.h>
#include <gio/gio.h>
#include <libxfce4panel/libxfce4panel.h>
#include <libxfce4util/libxfce4util.h>
#include <librsvg/rsvg.h>
#include <stdarg.h>

typedef struct {
    gint net_type;          /* 0 none, 1 ethernet, 2 wifi */
    gchar *net_name;
    gint vol;
    gboolean mute;
    gint cap;               /* -1 no battery */
    gchar *bat_status;
    gboolean dark;
    gboolean wifi_enabled;
    GtkWidget *area;
    GPid pactl_pid, nm_pid, upower_pid;
    gboolean volume_busy;
    gint icon_size;
    gint gap;
    gint pad_left;
    gint pad_right;
} DapeosStatus;

static void update_image (DapeosStatus *st);

static void
status_debug (const char *fmt, ...)
{
    va_list ap;
    va_start (ap, fmt);
    gchar *msg = g_strdup_vprintf (fmt, ap);
    g_printerr ("DAPEOS_STATUS: %s\n", msg);
    FILE *f = fopen ("/tmp/dapeos-status-debug.log", "a");
    if (f) {
        fprintf (f, "DAPEOS_STATUS: %s\n", msg);
        fclose (f);
    }
    g_free (msg);
    va_end (ap);
}

static gchar *
run_cmd (const gchar *cmd)
{
    gchar *out = NULL;
    gint status = 0;
    gchar *quoted = g_shell_quote (cmd);
    gchar *shell_cmd = g_strdup_printf ("sh -c %s", quoted);
    gboolean ok = g_spawn_command_line_sync (shell_cmd, &out, NULL, &status, NULL);
    g_free (shell_cmd);
    g_free (quoted);
    if (!ok)
        return g_strdup ("");
    if (out == NULL)
        return g_strdup ("");
    g_strstrip (out);
    return out;
}

static gint
tray_value (const gchar *key, gint def)
{
    gchar *path = g_build_filename (g_get_user_config_dir (), "dapeos", "tray.json", NULL);
    gchar *data = NULL;
    if (!g_file_get_contents (path, &data, NULL, NULL)) {
        g_free (path);
        return def;
    }
    gint value = def;
    gchar *p = strstr (data, key);
    if (p) {
        p = strchr (p, ':');
        if (p) value = atoi (p + 1);
    }
    g_free (data);
    g_free (path);
    return value;
}

static void
load_tray_config (DapeosStatus *st)
{
    st->icon_size = tray_value ("\"icon_size\"", 24);
    st->gap = tray_value ("\"gap\"", 6);
    st->pad_left = tray_value ("\"pad_left\"", 6);
    st->pad_right = tray_value ("\"pad_right\"", 4);
    if (st->icon_size < 8) st->icon_size = 8;
    if (st->icon_size > 64) st->icon_size = 64;
    if (st->gap < 0) st->gap = 0;
    if (st->pad_left < 0) st->pad_left = 0;
    if (st->pad_right < 0) st->pad_right = 0;
}

static gint
layout_width (DapeosStatus *st)
{
    return st->pad_left + 3 * st->icon_size + 2 * st->gap + st->pad_right;
}

static void
read_state (DapeosStatus *st)
{
    g_free (st->net_name);
    st->net_name = g_strdup ("");
    st->net_type = 0;

    gchar *nm = run_cmd ("nmcli -t -f TYPE,STATE,CONNECTION device status 2>/dev/null");
    gchar **lines = g_strsplit (nm, "\n", -1);
    for (guint i = 0; lines[i] != NULL; i++) {
        gchar **parts = g_strsplit (lines[i], ":", 3);
        if (parts[0] && parts[1] && g_strcmp0 (parts[1], "connected") == 0) {
            if (g_strcmp0 (parts[0], "ethernet") == 0) st->net_type = 1;
            else if (g_strcmp0 (parts[0], "wifi") == 0) st->net_type = 2;
            g_free (st->net_name);
            st->net_name = g_strdup (parts[2] ? parts[2] : "");
        }
        g_strfreev (parts);
        if (st->net_type != 0) break;
    }
    g_strfreev (lines);
    g_free (nm);

    gchar *radio = run_cmd ("nmcli -t -f WIFI radio 2>/dev/null");
    g_strstrip (radio);
    st->wifi_enabled = g_strcmp0 (radio, "enabled") == 0;
    g_free (radio);

    gchar *v = run_cmd ("pactl get-sink-volume @DEFAULT_SINK@ 2>/dev/null");
    st->vol = 0;
    for (gchar *p = v; *p; p++) {
        if (*p == '%') {
            gchar *start = p;
            while (start > v && g_ascii_isdigit (start[-1])) start--;
            st->vol = atoi (start);
            break;
        }
    }
    g_free (v);

    gchar *m = run_cmd ("pactl get-sink-mute @DEFAULT_SINK@ 2>/dev/null");
    st->mute = (strstr (m, "yes") != NULL);
    g_free (m);

    st->cap = -1;
    g_free (st->bat_status);
    st->bat_status = g_strdup ("");
    GDir *dir = g_dir_open ("/sys/class/power_supply", 0, NULL);
    if (dir) {
        const gchar *name;
        while ((name = g_dir_read_name (dir)) != NULL) {
            if (!g_str_has_prefix (name, "BAT")) continue;
            gchar *base = g_build_filename ("/sys/class/power_supply", name, NULL);
            gchar *capf = g_build_filename (base, "capacity", NULL);
            gchar *stf = g_build_filename (base, "status", NULL);
            gchar *cap = NULL, *bat = NULL;
            if (g_file_get_contents (capf, &cap, NULL, NULL)) {
                st->cap = atoi (cap);
                if (g_file_get_contents (stf, &bat, NULL, NULL)) {
                    g_free (st->bat_status);
                    st->bat_status = g_strdup (g_strstrip (bat));
                }
            }
            g_free (cap); g_free (bat);
            g_free (capf); g_free (stf); g_free (base);
            if (st->cap >= 0) break;
        }
        g_dir_close (dir);
    }

    gchar *props = run_cmd ("xfconf-query -c xfce4-panel -l 2>/dev/null");
    st->dark = TRUE;
    gchar **pl = g_strsplit (props, "\n", -1);
    for (guint i = 0; pl[i] != NULL; i++) {
        if (g_str_has_suffix (pl[i], "/dark-mode")) {
            gchar *cmd = g_strdup_printf ("xfconf-query -c xfce4-panel -p '%s' 2>/dev/null", pl[i]);
            gchar *val = run_cmd (cmd);
            st->dark = (g_strcmp0 (val, "true") == 0);
            g_free (val); g_free (cmd);
            break;
        }
    }
    g_strfreev (pl);
    g_free (props);
}

static gboolean
battery_tick (gpointer data)
{
    DapeosStatus *st = data;
    st->cap = -1;
    g_free (st->bat_status);
    st->bat_status = g_strdup ("");
    GDir *dir = g_dir_open ("/sys/class/power_supply", 0, NULL);
    if (dir) {
        const gchar *name;
        while ((name = g_dir_read_name (dir)) != NULL) {
            if (!g_str_has_prefix (name, "BAT")) continue;
            gchar *base = g_build_filename ("/sys/class/power_supply", name, NULL);
            gchar *capf = g_build_filename (base, "capacity", NULL);
            gchar *stf = g_build_filename (base, "status", NULL);
            gchar *cap = NULL, *bat = NULL;
            if (g_file_get_contents (capf, &cap, NULL, NULL)) {
                st->cap = atoi (cap);
                if (g_file_get_contents (stf, &bat, NULL, NULL)) {
                    g_free (st->bat_status);
                    st->bat_status = g_strdup (g_strstrip (bat));
                }
            }
            g_free (cap); g_free (bat); g_free (capf); g_free (stf); g_free (base);
            break;
        }
        g_dir_close (dir);
    }
    update_image (st);
    return G_SOURCE_CONTINUE;
}

static gboolean
ac_online (void)
{
    GDir *dir = g_dir_open ("/sys/class/power_supply", 0, NULL);
    if (!dir) return FALSE;
    gboolean online = FALSE;
    const gchar *name;
    while ((name = g_dir_read_name (dir)) != NULL) {
        if (g_str_has_prefix (name, "BAT")) continue;
        gchar *path = g_build_filename ("/sys/class/power_supply", name, "online", NULL);
        gchar *val = NULL;
        if (g_file_get_contents (path, &val, NULL, NULL) && g_strstrip (val) &&
            g_strcmp0 (val, "1") == 0)
            online = TRUE;
        g_free (val);
        g_free (path);
        if (online) break;
    }
    g_dir_close (dir);
    return online;
}

static GString *
build_svg (DapeosStatus *st)
{
    const gint W = st->icon_size;
    const gint H = st->icon_size;
    const gint GAP = st->gap;
    const gint PADL = st->pad_left;
    const gint PADR = st->pad_right;
    const gdouble scale = (gdouble) W / 22.0;
    gint total = PADL + 3 * W + 2 * GAP + PADR;
    gint x = PADL;
    gchar *color = st->dark ? "#dfdfdf" : "#444444";
    GString *s = g_string_new ("");
    g_string_append_printf (s,
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\">",
        total, H, total, H);

    if (st->net_type == 1) {
        g_string_append_printf (s, "<g transform=\"translate(%d,0) scale(%.4f)\" fill=\"%s\">", x, scale, color);
        g_string_append (s, "<rect x=\"4\" y=\"8\" width=\"14\" height=\"8\" rx=\"2\"/>");
        g_string_append (s, "<rect x=\"6\" y=\"4\" width=\"2\" height=\"5\" rx=\"1\"/>");
        g_string_append (s, "<rect x=\"10\" y=\"4\" width=\"2\" height=\"5\" rx=\"1\"/>");
        g_string_append (s, "<rect x=\"14\" y=\"4\" width=\"2\" height=\"5\" rx=\"1\"/>");
        g_string_append (s, "</g>");
    } else {
        gdouble op = (st->net_type == 2 || !st->wifi_enabled) ? 1.0 : 0.35;
        g_string_append_printf (s,
            "<g transform=\"translate(%d,0) scale(%.4f)\" opacity=\"%.2f\" fill=\"none\" stroke=\"%s\" stroke-width=\"1.7\" stroke-linecap=\"round\">",
            x, scale, op, color);
        g_string_append_printf (s, "<circle cx=\"11\" cy=\"16.5\" r=\"1.3\" fill=\"%s\" stroke=\"none\"/>", color);
        g_string_append (s, "<path d=\"M6.8 13.4a6.3 6.3 0 0 1 8.4 0\"/>");
        g_string_append (s, "<path d=\"M3.8 10.2a10.6 10.6 0 0 1 14.4 0\"/>");
        if (!st->wifi_enabled)
            g_string_append (s, "<path d=\"M3 4l16 16\" stroke=\"#f44336\" stroke-width=\"2\"/>");
        g_string_append (s, "</g>");
    }

    x = PADL + W + GAP;
    if (st->cap < 0) {
        g_string_append_printf (s, "<g transform=\"translate(%d,0) scale(%.4f)\" fill=\"none\" stroke=\"%s\" stroke-width=\"1.5\" opacity=\"0.35\">", x, scale, color);
        g_string_append (s, "<rect x=\"3\" y=\"7\" width=\"14\" height=\"9\" rx=\"2\"/>");
        g_string_append (s, "</g>");
    } else {
        gint fillw = MAX (2, MIN (10, 10 * st->cap / 100));
        gchar *fill = st->cap > 30 ? "#4caf50" : (st->cap > 15 ? "#ff9800" : "#f44336");
        g_string_append_printf (s, "<g transform=\"translate(%d,0) scale(%.4f)\">", x, scale);
        g_string_append_printf (s, "<rect x=\"3\" y=\"7\" width=\"14\" height=\"9\" rx=\"2\" fill=\"none\" stroke=\"%s\" stroke-width=\"1.5\"/>", color);
        g_string_append_printf (s, "<rect x=\"5\" y=\"9\" width=\"%d\" height=\"5\" rx=\"1\" fill=\"%s\"/>", fillw, fill);
        g_string_append_printf (s, "<rect x=\"18\" y=\"9.5\" width=\"2\" height=\"4\" rx=\"1\" fill=\"%s\"/>", color);
        if ((strstr (st->bat_status, "Charging") || strstr (st->bat_status, "charging")) && ac_online ())
            g_string_append (s, "<path transform=\"translate(-2,0)\" d=\"M13 1.5L6 12h5l-2 9 9-12h-5z\" fill=\"#ffd54f\" stroke=\"#333333\" stroke-width=\"0.6\"/>");
        g_string_append (s, "</g>");
    }

    x = PADL + 2 * (W + GAP);
    g_string_append_printf (s, "<g transform=\"translate(%d,0) scale(%.4f)\" fill=\"%s\">", x, scale, color);
    g_string_append (s, "<path d=\"M4 8.5h3l4.5-3.5v12L7 13.5H4z\"/>");
    if (st->mute) {
        g_string_append (s, "<path d=\"M13.5 8.5l5 5M18.5 8.5l-5 5\" fill=\"none\" stroke=\"#f44336\" stroke-width=\"1.7\" stroke-linecap=\"round\"/>");
    } else {
        if (st->vol > 0) g_string_append_printf (s, "<path d=\"M13.5 8a4.2 4.2 0 0 1 0 6\" fill=\"none\" stroke=\"%s\" stroke-width=\"1.6\" stroke-linecap=\"round\"/>", color);
        if (st->vol > 50) g_string_append_printf (s, "<path d=\"M15.8 5.8a8 8 0 0 1 0 10.4\" fill=\"none\" stroke=\"%s\" stroke-width=\"1.6\" stroke-linecap=\"round\"/>", color);
    }
    g_string_append (s, "</g></svg>");
    return s;
}

static void
update_image (DapeosStatus *st)
{
    GString *svg = build_svg (st);
    guint svg_len = svg->len;
    GError *error = NULL;
    RsvgHandle *handle = rsvg_handle_new_from_data ((const guint8 *) svg->str, svg->len, &error);
    gint out_w = layout_width (st);
    gint out_h = st->icon_size;
    cairo_surface_t *surface = cairo_image_surface_create (CAIRO_FORMAT_ARGB32, out_w, out_h);
    cairo_t *cr = cairo_create (surface);

    gboolean rendered = FALSE;
    if (handle) {
        RsvgRectangle viewport = { 0, 0, out_w, out_h };
        rendered = rsvg_handle_render_document (handle, cr, &viewport, &error);
        g_object_unref (handle);
    }
    if (!rendered) {
        cairo_set_source_rgb (cr, 0.9, 0.2, 0.2);
        cairo_rectangle (cr, 0, 0, 22, 22);
        cairo_fill (cr);
    }
    if (error) g_error_free (error);
    cairo_destroy (cr);
    g_string_free (svg, TRUE);
    cairo_surface_flush (surface);

    GdkPixbuf *pix = gdk_pixbuf_get_from_surface (surface, 0, 0, out_w, out_h);
    cairo_surface_destroy (surface);
    gboolean had_pix = pix != NULL;
    if (pix) {
        gtk_image_set_from_pixbuf (GTK_IMAGE (st->area), pix);
        g_object_unref (pix);
    }
    status_debug ("render=%d pix=%d svg_len=%u out=%dx%d image_visible=%d",
                  rendered, had_pix, svg_len, out_w, out_h,
                  gtk_widget_get_visible (st->area));

    gchar *tip = g_strdup_printf ("%s%s | sound: %d%% | battery: %s",
        st->net_type == 1 ? "Ethernet: " : (st->net_type == 2 ? "Wi-Fi: " : ""),
        st->net_name, st->vol,
        st->cap < 0 ? "none" : st->bat_status);
    gtk_widget_set_tooltip_text (st->area, tip);
    g_free (tip);
}

static void
volume_done (GObject *source, GAsyncResult *res, gpointer data)
{
    DapeosStatus *st = data;
    GSubprocess *proc = G_SUBPROCESS (source);
    gchar *out = NULL;
    GError *error = NULL;

    if (g_subprocess_communicate_utf8_finish (proc, res, &out, NULL, &error)) {
        st->vol = 0;
        for (gchar *p = out; p && *p; p++) {
            if (*p == '%') {
                gchar *start = p;
                while (start > out && g_ascii_isdigit (start[-1])) start--;
                st->vol = atoi (start);
                break;
            }
        }
        update_image (st);
    }
    if (error) g_error_free (error);
    g_free (out);

    st->volume_busy = FALSE;
}

static void
schedule_volume_refresh (DapeosStatus *st)
{
    if (st->volume_busy)
        return;
    st->volume_busy = TRUE;

    const gchar *argv[] = { "pactl", "get-sink-volume", "@DEFAULT_SINK@", NULL };
    GError *error = NULL;
    GSubprocess *proc = g_subprocess_newv (argv, G_SUBPROCESS_FLAGS_STDOUT_PIPE, &error);
    if (proc == NULL) {
        st->volume_busy = FALSE;
        if (error) g_error_free (error);
        return;
    }
    g_subprocess_communicate_utf8_async (proc, NULL, NULL, volume_done, st);
    g_object_unref (proc);
}

static gboolean
on_event (GIOChannel *channel, GIOCondition condition, gpointer data)
{
    DapeosStatus *st = data;

    if (condition & (G_IO_HUP | G_IO_ERR | G_IO_NVAL))
        return FALSE;

    gchar buf[512];
    gsize read = 0;
    GIOStatus status = g_io_channel_read_chars (channel, buf, sizeof (buf) - 1, &read, NULL);
    if (status == G_IO_STATUS_EOF || read == 0)
        return FALSE;

    schedule_volume_refresh (st);
    return TRUE;
}

static void
spawn_monitor (DapeosStatus *st, const gchar *cmd, GPid *pid_out)
{
    gchar **argv = NULL;
    if (!g_shell_parse_argv (cmd, NULL, &argv, NULL)) return;
    gint out = -1;
    GPid pid = 0;
    if (g_spawn_async_with_pipes (NULL, argv, NULL,
            G_SPAWN_SEARCH_PATH | G_SPAWN_DO_NOT_REAP_CHILD,
            NULL, NULL, &pid, NULL, &out, NULL, NULL)) {
        GIOChannel *ch = g_io_channel_unix_new (out);
        g_io_add_watch (ch, G_IO_IN | G_IO_HUP, on_event, st);
        *pid_out = pid;
    }
    g_strfreev (argv);
}

static gboolean
on_click (GtkWidget *widget, GdkEventButton *event, gpointer data)
{
    if (event->button == 1) {
        g_spawn_command_line_async ("dapeos-quicksettings-c", NULL);
        return TRUE;
    }
    return FALSE;
}

static gboolean
on_size_changed (XfcePanelPlugin *plugin, gint size, gpointer data)
{
    DapeosStatus *st = data;
    status_debug ("size-changed size=%d layout=%d", size, layout_width (st));
    gtk_widget_set_size_request (st->area, layout_width (st), st->icon_size);
    gtk_widget_set_size_request (GTK_WIDGET (plugin), layout_width (st), st->icon_size);
    update_image (st);
    return FALSE;
}

static void
network_file_changed (GFileMonitor *monitor, GFile *file, GFile *other,
                      GFileMonitorEvent event, gpointer data)
{
    DapeosStatus *st = data;
    if (event != G_FILE_MONITOR_EVENT_CHANGED &&
        event != G_FILE_MONITOR_EVENT_CREATED &&
        event != G_FILE_MONITOR_EVENT_CHANGES_DONE_HINT)
        return;

    gchar *path = g_build_filename (g_get_user_cache_dir (), "dapeos", "network", NULL);
    gchar *text = NULL;
    if (g_file_get_contents (path, &text, NULL, NULL)) {
        g_free (st->net_name);
        st->net_name = g_strdup ("");
        st->net_type = 0;
        gchar **lines = g_strsplit (text, "\n", -1);
        for (guint i = 0; lines[i]; i++) {
            if (g_str_has_prefix (lines[i], "wifi:")) {
                const gchar *value = lines[i] + 5;
                if (g_strcmp0 (value, "enabled") == 0)
                    st->wifi_enabled = TRUE;
                else if (g_strcmp0 (value, "disabled") == 0)
                    st->wifi_enabled = FALSE;
                if (g_strcmp0 (value, "enabled") == 0 ||
                    g_strcmp0 (value, "disabled") == 0)
                    continue;
            }
            gchar **p = g_strsplit (lines[i], ":", 3);
            if (p[1] && g_strcmp0 (p[1], "connected") == 0) {
                if (g_strcmp0 (p[0], "wifi") == 0) st->net_type = 2;
                else if (g_strcmp0 (p[0], "ethernet") == 0) st->net_type = 1;
                if (st->net_type) {
                    g_free (st->net_name);
                    st->net_name = g_strdup (p[2] ? p[2] : "");
                }
            }
            g_strfreev (p);
        }
        g_strfreev (lines);
        update_image (st);
    }
    g_free (text);
    g_free (path);
}

static void
volume_file_changed (GFileMonitor *monitor, GFile *file, GFile *other,
                     GFileMonitorEvent event, gpointer data)
{
    DapeosStatus *st = data;
    if (event != G_FILE_MONITOR_EVENT_CHANGED &&
        event != G_FILE_MONITOR_EVENT_CREATED &&
        event != G_FILE_MONITOR_EVENT_CHANGES_DONE_HINT)
        return;

    gchar *path = g_build_filename (g_get_user_cache_dir (), "dapeos", "volume", NULL);
    gchar *text = NULL;
    if (g_file_get_contents (path, &text, NULL, NULL)) {
        gchar **parts = g_strsplit (text, "\n", -1);
        if (parts[0] && *parts[0]) st->vol = atoi (parts[0]);
        if (parts[1] && *parts[1]) st->mute = (atoi (parts[1]) != 0);
        g_strfreev (parts);
        update_image (st);
    }
    g_free (text);
    g_free (path);
}

static void
install_volume_monitor (XfcePanelPlugin *plugin, DapeosStatus *st)
{
    gchar *dir = g_build_filename (g_get_user_cache_dir (), "dapeos", NULL);
    gchar *path = g_build_filename (dir, "volume", NULL);
    g_mkdir_with_parents (dir, 0700);
    if (!g_file_test (path, G_FILE_TEST_EXISTS)) {
        gchar *initial = g_strdup_printf ("%d\n%d\n", st->vol, st->mute ? 1 : 0);
        g_file_set_contents (path, initial, -1, NULL);
        g_free (initial);
    }
    GFile *file = g_file_new_for_path (path);
    GFileMonitor *monitor = g_file_monitor_file (file, G_FILE_MONITOR_NONE, NULL, NULL);
    if (monitor) {
        g_signal_connect (monitor, "changed", G_CALLBACK (volume_file_changed), st);
        g_object_set_data_full (G_OBJECT (plugin), "dapeos-volume-monitor", monitor, g_object_unref);
    }
    g_object_unref (file);
    g_free (path);
    g_free (dir);
}

static void
on_size_allocate (GtkWidget *widget, GdkRectangle *allocation, gpointer data)
{
    status_debug ("size-allocate plugin=%dx%d visible=%d mapped=%d",
                  allocation->width, allocation->height,
                  gtk_widget_get_visible (widget), gtk_widget_get_mapped (widget));
}

static void
on_itembar_allocate (GtkWidget *widget, GdkRectangle *allocation, gpointer data)
{
    DapeosStatus *st = data;
    status_debug ("itembar-allocate=%dx%d area=%dx%d", allocation->width, allocation->height,
                  gtk_widget_get_allocated_width (st->area),
                  gtk_widget_get_allocated_height (st->area));
}

static gboolean
force_size (gpointer data)
{
    DapeosStatus *st = data;
    GtkWidget *box = gtk_widget_get_parent (st->area);
    GtkWidget *eventbox = box ? gtk_widget_get_parent (box) : NULL;
    GtkWidget *plugin = eventbox ? gtk_widget_get_parent (eventbox) : NULL;
    if (!plugin)
        return FALSE;
    gtk_widget_set_size_request (st->area, layout_width (st), st->icon_size);
    if (eventbox) gtk_widget_set_size_request (eventbox, layout_width (st), st->icon_size);
    if (box) gtk_widget_set_size_request (box, layout_width (st), st->icon_size);
    gtk_widget_set_size_request (plugin, layout_width (st), st->icon_size);
    gtk_widget_queue_resize (plugin);
    GtkWidget *itembar = gtk_widget_get_parent (plugin);
    if (itembar) {
        if (!g_object_get_data (G_OBJECT (plugin), "itembar-watch")) {
            g_signal_connect (itembar, "size-allocate", G_CALLBACK (on_itembar_allocate), st);
            g_object_set_data (G_OBJECT (plugin), "itembar-watch", GINT_TO_POINTER (1));
        }
        gtk_widget_queue_resize (itembar);
        gtk_widget_queue_allocate (itembar);
    }
    GtkWidget *top = gtk_widget_get_toplevel (plugin);
    if (top) {
        gtk_widget_queue_resize (top);
        gtk_widget_queue_allocate (top);
        if (GTK_IS_WINDOW (top)) {
            gint w = 0, h = 0;
            gtk_window_get_size (GTK_WINDOW (top), &w, &h);
            gtk_window_resize (GTK_WINDOW (top), w, h > 40 ? h - 1 : h + 1);
            gtk_window_resize (GTK_WINDOW (top), w, h);
        }
    }
    status_debug ("force_size queued area=%d", gtk_widget_get_allocated_width (st->area));
    return gtk_widget_get_allocated_width (st->area) < layout_width (st);
}

static gboolean
debug_alloc (gpointer data)
{
    DapeosStatus *st = data;
    GtkWidget *box = gtk_widget_get_parent (st->area);
    GtkWidget *eventbox = box ? gtk_widget_get_parent (box) : NULL;
    GtkWidget *plugin = eventbox ? gtk_widget_get_parent (eventbox) : NULL;
    status_debug ("alloc plugin=%dx%d eventbox=%dx%d box=%dx%d area=%dx%d area_visible=%d area_mapped=%d plugin_visible=%d plugin_mapped=%d",
                  plugin ? gtk_widget_get_allocated_width (plugin) : -1,
                  plugin ? gtk_widget_get_allocated_height (plugin) : -1,
                  eventbox ? gtk_widget_get_allocated_width (eventbox) : -1,
                  eventbox ? gtk_widget_get_allocated_height (eventbox) : -1,
                  box ? gtk_widget_get_allocated_width (box) : -1,
                  box ? gtk_widget_get_allocated_height (box) : -1,
                  gtk_widget_get_allocated_width (st->area),
                  gtk_widget_get_allocated_height (st->area),
                  gtk_widget_get_visible (st->area),
                  gtk_widget_get_mapped (st->area),
                  plugin ? gtk_widget_get_visible (plugin) : -1,
                  plugin ? gtk_widget_get_mapped (plugin) : -1);
    if (plugin) {
        gint rw = -1, rh = -1;
        gtk_widget_get_size_request (plugin, &rw, &rh);
        gint pmin = 0, pnat = 0, pminh = 0, pnath = 0;
        gtk_widget_get_preferred_width (plugin, &pmin, &pnat);
        gtk_widget_get_preferred_width_for_height (plugin, 36, &pminh, &pnath);
        status_debug ("plugin request=%dx%d preferred=%d/%d for_h=%d/%d",
                      rw, rh, pmin, pnat, pminh, pnath);
    }
    if (plugin) {
        GtkWidget *itembar = gtk_widget_get_parent (plugin);
        if (itembar && GTK_IS_CONTAINER (itembar)) {
            gboolean expand = FALSE, shrink = FALSE, small = FALSE;
            gtk_container_child_get (GTK_CONTAINER (itembar), plugin,
                                     "expand", &expand, "shrink", &shrink,
                                     "small", &small, NULL);
            GList *kids = gtk_container_get_children (GTK_CONTAINER (itembar));
            GList *found = g_list_find (kids, plugin);
            gint isz = -1, inrows = -1;
            g_object_get (itembar, "size", &isz, "nrows", &inrows, NULL);
            gint h0 = 0, h1 = 0, h36 = 0;
            gtk_widget_get_preferred_width_for_height (plugin, 0, NULL, &h0);
            gtk_widget_get_preferred_width_for_height (plugin, 1, NULL, &h1);
            gtk_widget_get_preferred_width_for_height (plugin, 36, NULL, &h36);
            status_debug ("child expand=%d shrink=%d small=%d found=%d children=%u itembar_size=%d nrows=%d pref0=%d pref1=%d pref36=%d",
                          expand, shrink, small, found != NULL, g_list_length (kids),
                          isz, inrows, h0, h1, h36);
            g_list_free (kids);
        }
    }
    for (GtkWidget *w = gtk_widget_get_parent (plugin); w; w = gtk_widget_get_parent (w)) {
        GtkWidget *p = gtk_widget_get_parent (w);
        status_debug ("ancestor %s %dx%d parent=%s",
                      G_OBJECT_TYPE_NAME (w),
                      gtk_widget_get_allocated_width (w),
                      gtk_widget_get_allocated_height (w),
                      p ? G_OBJECT_TYPE_NAME (p) : "(null)");
    }
    return FALSE;
}

static void
dapeos_status_construct (XfcePanelPlugin *plugin)
{
    DapeosStatus *st = g_new0 (DapeosStatus, 1);
    load_tray_config (st);
    read_state (st);

    st->area = gtk_image_new ();
    gtk_widget_set_size_request (st->area, layout_width (st), st->icon_size);
    gtk_widget_show (st->area);
    gtk_widget_add_events (st->area, GDK_BUTTON_PRESS_MASK);
    g_signal_connect (st->area, "button-press-event", G_CALLBACK (on_click), st);

    GtkWidget *eventbox = gtk_event_box_new ();
    gtk_event_box_set_visible_window (GTK_EVENT_BOX (eventbox), FALSE);
    gtk_widget_show (eventbox);
    gtk_widget_add_events (eventbox, GDK_BUTTON_PRESS_MASK);
    g_signal_connect (eventbox, "button-press-event", G_CALLBACK (on_click), st);
    gtk_container_add (GTK_CONTAINER (plugin), eventbox);
    xfce_panel_plugin_add_action_widget (plugin, eventbox);

    GtkWidget *box = gtk_box_new (GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_widget_show (box);
    gtk_widget_set_valign (st->area, GTK_ALIGN_CENTER);
    gtk_widget_set_valign (eventbox, GTK_ALIGN_CENTER);
    gtk_widget_set_valign (box, GTK_ALIGN_CENTER);
    gtk_container_add (GTK_CONTAINER (eventbox), box);
    gtk_box_pack_start (GTK_BOX (box), st->area, FALSE, FALSE, 0);
    gtk_widget_set_size_request (eventbox, layout_width (st), st->icon_size);
    gtk_widget_set_size_request (box, layout_width (st), st->icon_size);
    update_image (st);
    g_timeout_add_seconds (5, battery_tick, st);

    g_signal_connect (plugin, "size-changed", G_CALLBACK (on_size_changed), st);
    g_signal_connect (plugin, "size-allocate", G_CALLBACK (on_size_allocate), st);

    install_volume_monitor (plugin, st);

    gchar *ndir = g_build_filename (g_get_user_cache_dir (), "dapeos", NULL);
    gchar *npath = g_build_filename (ndir, "network", NULL);
    g_mkdir_with_parents (ndir, 0700);
    if (!g_file_test (npath, G_FILE_TEST_EXISTS))
        g_file_set_contents (npath, "", 0, NULL);
    GFile *nfile = g_file_new_for_path (npath);
    GFileMonitor *nmon = g_file_monitor_file (nfile, G_FILE_MONITOR_NONE, NULL, NULL);
    if (nmon) {
        g_signal_connect (nmon, "changed", G_CALLBACK (network_file_changed), st);
        g_object_set_data_full (G_OBJECT (plugin), "dapeos-network-monitor", nmon, g_object_unref);
    }
    g_object_unref (nfile);
    g_free (npath); g_free (ndir);

    gtk_widget_show_all (eventbox);
    status_debug ("construct done");
    g_timeout_add (200, force_size, st);
    g_timeout_add (1000, debug_alloc, st);
}

XFCE_PANEL_PLUGIN_REGISTER (dapeos_status_construct)
