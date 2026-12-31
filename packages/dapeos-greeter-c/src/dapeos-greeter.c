#define GETTEXT_PACKAGE "dapeos-greeter"
#define LOCALEDIR "/usr/share/locale"

#include <gtk/gtk.h>
#include <glib/gi18n.h>
#include <lightdm.h>
#include <string.h>
#include <grp.h>
#include <langinfo.h>
#include <locale.h>

typedef struct {
    LightDMGreeter *greeter;
    GtkWidget *window;
    GtkWidget *clock;
    GtkWidget *date;
    GtkWidget *user_button;
    GtkWidget *user_popover;
    GtkWidget *username;
    GtkWidget *password;
    GtkWidget *login_button;
    GtkWidget *prompt;
    GtkWidget *message;
    gboolean auth_in_progress;
    gboolean prompt_active;
    gboolean response_sent;
    gint clock_format;
    GtkWidget *card;
    GtkWidget *user_label;
    GtkWidget *lock_user;
    gboolean lock_mode;
    gboolean show_clock;
    gint clock_size;
    gint clock_weight;
    gchar *cursor_theme;
    gint cursor_size;
    gchar *selected_user;
    gchar *background;
} App;

static void
show_error (App *app, const gchar *text)
{
    if (app->message) {
        gtk_label_set_text (GTK_LABEL (app->message), text ? text : "");
        gtk_widget_set_visible (app->message, text && *text);
    }
}

static gchar *selected_user (App *app);
static void on_response (GtkButton *button, gpointer data);

static gboolean
user_is_nopasswd (const gchar *name)
{
    if (!name || !*name) return FALSE;
    struct group *g = getgrnam ("nopasswdlogin");
    if (!g || !g->gr_mem) return FALSE;
    for (gchar **m = g->gr_mem; *m; m++)
        if (g_strcmp0 (*m, name) == 0) return TRUE;
    return FALSE;
}

static void
update_auth_fields (App *app)
{
    gchar *user = selected_user (app);
    gboolean nopass = user_is_nopasswd (user);
    gtk_widget_set_visible (app->password, !nopass);
    gtk_button_set_label (GTK_BUTTON (app->login_button), app->lock_mode ? _("Unlock") : _("Log In"));
    g_free (user);
}

static gboolean
draw_background (GtkWidget *widget, cairo_t *cr, gpointer data)
{
    App *app = data;
    GtkAllocation alloc;
    gtk_widget_get_allocation (widget, &alloc);
    GdkPixbuf *pix = app->background ? gdk_pixbuf_new_from_file (app->background, NULL) : NULL;
    if (pix) {
        gint w = gdk_pixbuf_get_width (pix), h = gdk_pixbuf_get_height (pix);
        gdouble sx = (gdouble) alloc.width / w, sy = (gdouble) alloc.height / h;
        gdouble s = MAX (sx, sy);
        cairo_save (cr);
        cairo_translate (cr, (alloc.width - w * s) / 2, (alloc.height - h * s) / 2);
        cairo_scale (cr, s, s);
        gdk_cairo_set_source_pixbuf (cr, pix, 0, 0);
        cairo_paint (cr);
        cairo_restore (cr);
        g_object_unref (pix);
    } else {
        cairo_set_source_rgb (cr, 0.04, 0.13, 0.18);
        cairo_paint (cr);
    }
    return FALSE;
}

static gboolean
clock_tick (gpointer data)
{
    App *app = data;
    if (!app->show_clock) {
        gtk_widget_hide (app->clock);
        gtk_widget_hide (app->date);
        return G_SOURCE_CONTINUE;
    }
    GDateTime *now = g_date_time_new_now_local ();
    const gchar *fmt;
    if (app->clock_format == 1) fmt = "%I:%M %p";
    else if (app->clock_format == 2) fmt = "%H:%M";
    else {
        setlocale (LC_TIME, "");
        const gchar *ampm = nl_langinfo (T_FMT_AMPM);
        fmt = (ampm && *ampm) ? "%I:%M %p" : "%H:%M";
    }
    gchar *t = g_date_time_format (now, fmt);
    gchar *weekday = g_date_time_format (now, "%A");
    gchar *month = g_date_time_format (now, "%B");
    gchar *d = g_strdup_printf ("%s, %d. %s %d",
                                weekday ? weekday : "",
                                g_date_time_get_day_of_month (now),
                                month ? month : "",
                                g_date_time_get_year (now));
    gtk_label_set_text (GTK_LABEL (app->clock), t);
    gtk_label_set_text (GTK_LABEL (app->date), d);
    g_free (t); g_free (weekday); g_free (month); g_free (d); g_date_time_unref (now);
    gtk_widget_show (app->clock);
    gtk_widget_show (app->date);
    return G_SOURCE_CONTINUE;
}

static gchar *
selected_user (App *app)
{
    if (app->lock_mode) {
        const gchar *hint = lightdm_greeter_get_select_user_hint (app->greeter);
        if (hint && *hint) return g_strdup (hint);
        LightDMUserList *users = lightdm_user_list_get_instance ();
        GList *list = lightdm_user_list_get_users (users);
        for (GList *l = list; l; l = l->next) {
            LightDMUser *user = LIGHTDM_USER (l->data);
            if (lightdm_user_get_logged_in (user))
                return g_strdup (lightdm_user_get_name (user));
        }
        if (list) return g_strdup (lightdm_user_get_name (LIGHTDM_USER (list->data)));
        return NULL;
    }
    if (app->selected_user && *app->selected_user)
        return g_strdup (app->selected_user);
    return g_strdup (gtk_entry_get_text (GTK_ENTRY (app->username)));
}

static void
on_login (GtkButton *button, gpointer data)
{
    (void) button;
    App *app = data;
    if (app->auth_in_progress) {
        /* Ignore extra Enters until PAM asks for input, and only answer once. */
        if (app->prompt_active && !app->response_sent)
            on_response (NULL, app);
        return;
    }
    gchar *user = selected_user (app);
    if (!user || !*user) { show_error (app, _("Enter a username.")); g_free (user); return; }
    if (!user_is_nopasswd (user) && gtk_entry_get_text_length (GTK_ENTRY (app->password)) == 0) {
        show_error (app, _("Enter password."));
        g_free (user);
        return;
    }
    show_error (app, "");
    app->prompt_active = FALSE;
    app->response_sent = FALSE;
    GError *error = NULL;
    if (!lightdm_greeter_authenticate (app->greeter, user, &error)) {
        show_error (app, error ? error->message : _("Authentication failed."));
        if (error) g_error_free (error);
    } else {
        app->auth_in_progress = TRUE;
    }
    g_free (user);
}

static gboolean
auto_respond (gpointer data)
{
    on_response (NULL, data);
    return G_SOURCE_REMOVE;
}

static void
on_prompt (LightDMGreeter *greeter, const gchar *text, LightDMPromptType type, gpointer data)
{
    (void) greeter;
    App *app = data;
    app->auth_in_progress = TRUE;
    app->prompt_active = TRUE;
    app->response_sent = FALSE;
    gtk_entry_set_placeholder_text (GTK_ENTRY (app->password), _("Password"));
    gtk_entry_set_visibility (GTK_ENTRY (app->password), type != LIGHTDM_PROMPT_TYPE_SECRET);
    gchar *user = selected_user (app);
    gboolean nopass = user_is_nopasswd (user);
    g_free (user);
    if (nopass || gtk_entry_get_text_length (GTK_ENTRY (app->password)) > 0)
        g_idle_add (auto_respond, app);
    else
        gtk_widget_grab_focus (app->password);
}

static void
on_show_message (LightDMGreeter *greeter, const gchar *text, LightDMMessageType type, gpointer data)
{
    (void) greeter; (void) type;
    App *app = data;
    show_error (app, text);
}

static void
on_auth_complete (LightDMGreeter *greeter, gpointer data)
{
    App *app = data;
    app->auth_in_progress = FALSE;
    app->prompt_active = FALSE;
    app->response_sent = FALSE;
    gtk_entry_set_placeholder_text (GTK_ENTRY (app->password), _("Password"));
    if (lightdm_greeter_get_is_authenticated (greeter)) {
        gchar *logged = selected_user (app);
        if (logged && *logged) {
            gchar *cache = g_build_filename ("/var/lib/lightdm/.cache", "dapeos-last-user", NULL);
            if (cache) {
                g_mkdir_with_parents ("/var/lib/lightdm/.cache", 0755);
                g_file_set_contents (cache, logged, -1, NULL);
                g_free (cache);
            }
        }
        g_free (logged);
        GError *error = NULL;
        if (!lightdm_greeter_start_session_sync (greeter, NULL, &error)) {
            show_error (app, error ? error->message : _("Could not start session."));
            if (error) g_error_free (error);
        } else {
            gtk_main_quit ();
        }
    } else {
        show_error (app, _("Authentication failed. Try again."));
        gtk_entry_set_text (GTK_ENTRY (app->password), "");
    }
}

static void
on_enter (GtkEntry *entry, gpointer data)
{
    (void) entry;
    on_login (NULL, data);
}

static void
on_response (GtkButton *button, gpointer data)
{
    (void) button;
    App *app = data;
    if (!app->auth_in_progress || !app->prompt_active || app->response_sent)
        return;
    const gchar *text = gtk_entry_get_text (GTK_ENTRY (app->password));
    GError *error = NULL;
    app->response_sent = TRUE;
    if (!lightdm_greeter_respond (app->greeter, text, &error)) {
        show_error (app, error ? error->message : _("Response failed."));
        if (error) g_error_free (error);
        /* Keep the prompt usable if the daemon rejected the response. */
        app->response_sent = FALSE;
        app->prompt_active = TRUE;
    } else {
        app->prompt_active = FALSE;
    }
    gtk_entry_set_text (GTK_ENTRY (app->password), "");
}

static void
on_user_row_activated (GtkListBox *list, GtkListBoxRow *row, gpointer data)
{
    (void) list;
    App *app = data;
    const gchar *id = g_object_get_data (G_OBJECT (row), "username");
    if (g_strcmp0 (id, "__other__") == 0) {
        g_free (app->selected_user);
        app->selected_user = NULL;
        gtk_widget_set_visible (app->username, TRUE);
        gtk_widget_grab_focus (app->username);
        gtk_button_set_label (GTK_BUTTON (app->user_button), _("Other…"));
    } else if (id) {
        g_free (app->selected_user);
        app->selected_user = g_strdup (id);
        gtk_widget_set_visible (app->username, FALSE);
        gtk_button_set_label (GTK_BUTTON (app->user_button), id);
    }
    if (app->user_popover) gtk_popover_popdown (GTK_POPOVER (app->user_popover));
    update_auth_fields (app);
}


static void
set_cursor_rec (GdkWindow *w, GdkCursor *cursor)
{
    if (!w) return;
    gdk_window_set_cursor (w, cursor);
    GList *children = gdk_window_get_children (w);
    for (GList *c = children; c; c = c->next)
        set_cursor_rec ((GdkWindow *) c->data, cursor);
    g_list_free (children);
}

static gboolean
fix_popup_cursor (gpointer data)
{
    GdkCursor *cursor = gdk_cursor_new_for_display (gdk_display_get_default (), GDK_LEFT_PTR);
    GdkWindow *root = gdk_screen_get_root_window (gdk_screen_get_default ());
    set_cursor_rec (root, cursor);
    g_object_unref (cursor);
    (void) data;
    return G_SOURCE_CONTINUE;
}

static void
on_greeter_reset (LightDMGreeter *greeter, gpointer data)
{
    (void) greeter;
    App *app = data;
    if (app->lock_mode || !app->selected_user) return;
    if (app->user_button && app->selected_user)
        gtk_button_set_label (GTK_BUTTON (app->user_button), app->selected_user);
}


static void
on_power (GtkButton *button, gpointer data)
{
    (void) button;
    const gchar *action = data;
    GError *error = NULL;
    if (g_strcmp0 (action, "restart") == 0) lightdm_restart (&error);
    else if (g_strcmp0 (action, "shutdown") == 0) lightdm_shutdown (&error);
    else if (g_strcmp0 (action, "suspend") == 0) lightdm_suspend (&error);
    if (error) { g_printerr ("%s\n", error->message); g_error_free (error); }
}

static void
load_config (App *app)
{
    GKeyFile *kf = g_key_file_new ();
    gchar *path = g_build_filename ("/etc/lightdm", "dapeos-greeter.conf", NULL);
    if (g_key_file_load_from_file (kf, path, G_KEY_FILE_NONE, NULL)) {
        gchar *bg = g_key_file_get_string (kf, "Greeter", "background", NULL);
        if (bg && *bg) { g_free (app->background); app->background = bg; }
        if (g_key_file_has_key (kf, "Greeter", "show-clock", NULL))
            app->show_clock = g_key_file_get_boolean (kf, "Greeter", "show-clock", NULL);
        if (g_key_file_has_key (kf, "Greeter", "clock-size", NULL))
            app->clock_size = CLAMP (g_key_file_get_integer (kf, "Greeter", "clock-size", NULL), 40, 160);
        if (g_key_file_has_key (kf, "Greeter", "clock-weight", NULL))
            app->clock_weight = CLAMP (g_key_file_get_integer (kf, "Greeter", "clock-weight", NULL), 100, 900);
        gchar *cf = g_key_file_get_string (kf, "Greeter", "clock-format", NULL);
        if (g_strcmp0 (cf, "12") == 0) app->clock_format = 1;
        else if (g_strcmp0 (cf, "24") == 0) app->clock_format = 2;
        g_free (cf);
        gchar *ct = g_key_file_get_string (kf, "Greeter", "cursor-theme", NULL);
        if (ct && *ct) { g_free (app->cursor_theme); app->cursor_theme = ct; } else g_free (ct);
        if (g_key_file_has_key (kf, "Greeter", "cursor-size", NULL))
            app->cursor_size = CLAMP (g_key_file_get_integer (kf, "Greeter", "cursor-size", NULL), 8, 128);
    }
    g_key_file_free (kf);
    g_free (path);
}

static void
build_ui (App *app)
{
    app->window = gtk_window_new (GTK_WINDOW_TOPLEVEL);
    gtk_window_set_decorated (GTK_WINDOW (app->window), FALSE);

    /*
     * Use the primary monitor only.  The greeter must not span the whole
     * X screen, otherwise two physically separate monitors are treated as
     * one huge display.
     */
    GdkDisplay *display = gdk_display_get_default ();
    GdkMonitor *primary = display ? gdk_display_get_primary_monitor (display) : NULL;
    if (!primary && display) primary = gdk_display_get_monitor (display, 0);
    GdkRectangle geom = { 0, 0, 0, 0 };
    if (primary) gdk_monitor_get_geometry (primary, &geom);
    if (geom.width <= 0 || geom.height <= 0) {
        GdkScreen *screen = gdk_screen_get_default ();
        geom.width = gdk_screen_get_width (screen);
        geom.height = gdk_screen_get_height (screen);
    }
    GdkGeometry hints = {
        .min_width = geom.width,
        .min_height = geom.height,
        .max_width = geom.width,
        .max_height = geom.height,
    };
    gtk_window_set_geometry_hints (GTK_WINDOW (app->window), NULL, &hints,
                                   GDK_HINT_MIN_SIZE | GDK_HINT_MAX_SIZE);
    gtk_window_set_resizable (GTK_WINDOW (app->window), FALSE);
    gtk_window_set_default_size (GTK_WINDOW (app->window), geom.width, geom.height);
    gtk_window_set_gravity (GTK_WINDOW (app->window), GDK_GRAVITY_STATIC);
    gtk_window_move (GTK_WINDOW (app->window), geom.x, geom.y);
    g_signal_connect (app->window, "destroy", G_CALLBACK (gtk_main_quit), NULL);

    GtkWidget *overlay = gtk_overlay_new ();
    GtkWidget *bg = gtk_drawing_area_new ();
    gtk_widget_set_hexpand (bg, TRUE); gtk_widget_set_vexpand (bg, TRUE);
    g_signal_connect (bg, "draw", G_CALLBACK (draw_background), app);
    gtk_container_add (GTK_CONTAINER (overlay), bg);

    GtkWidget *outer = gtk_box_new (GTK_ORIENTATION_VERTICAL, 0);
    gtk_widget_set_halign (outer, GTK_ALIGN_FILL);
    gtk_widget_set_valign (outer, GTK_ALIGN_FILL);
    gtk_widget_set_hexpand (outer, TRUE);
    gtk_widget_set_vexpand (outer, TRUE);
    gtk_overlay_add_overlay (GTK_OVERLAY (overlay), outer);

    GtkWidget *clockbox = gtk_box_new (GTK_ORIENTATION_VERTICAL, 2);
    gtk_widget_set_halign (clockbox, GTK_ALIGN_CENTER);
    gtk_widget_set_margin_top (clockbox, 70);
    app->clock = gtk_label_new ("");
    app->date = gtk_label_new ("");
    gtk_widget_set_name (app->clock, "dapeos-clock");
    gtk_widget_set_name (app->date, "dapeos-date");
    gtk_box_pack_start (GTK_BOX (clockbox), app->clock, FALSE, FALSE, 0);
    gtk_box_pack_start (GTK_BOX (clockbox), app->date, FALSE, FALSE, 0);
    gtk_box_pack_start (GTK_BOX (outer), clockbox, FALSE, FALSE, 0);

    GtkWidget *center = gtk_box_new (GTK_ORIENTATION_VERTICAL, 0);
    gtk_widget_set_hexpand (center, TRUE);
    gtk_widget_set_vexpand (center, TRUE);
    gtk_widget_set_valign (center, GTK_ALIGN_END);
    gtk_widget_set_margin_bottom (center, 48);
    gtk_box_pack_start (GTK_BOX (outer), center, TRUE, TRUE, 0);

    app->card = gtk_box_new (GTK_ORIENTATION_VERTICAL, 10);
    gtk_widget_set_name (app->card, "dapeos-card");
    gtk_widget_set_halign (app->card, GTK_ALIGN_CENTER);
    gtk_widget_set_valign (app->card, GTK_ALIGN_CENTER);
    gtk_widget_set_size_request (app->card, 420, -1);
    gtk_box_pack_start (GTK_BOX (center), app->card, FALSE, FALSE, 0);

    app->lock_user = NULL;
    if (app->lock_mode) {
        app->lock_user = gtk_label_new ("");
        gtk_widget_set_name (app->lock_user, "dapeos-user");
        gtk_widget_set_halign (app->lock_user, GTK_ALIGN_START);
        gtk_box_pack_start (GTK_BOX (app->card), app->lock_user, FALSE, FALSE, 0);
    }

    app->user_button = gtk_menu_button_new ();
    gtk_widget_set_size_request (app->user_button, -1, 42);
    gtk_button_set_image (GTK_BUTTON (app->user_button),
        gtk_image_new_from_icon_name ("pan-down-symbolic", GTK_ICON_SIZE_MENU));
    gtk_button_set_image_position (GTK_BUTTON (app->user_button), GTK_POS_RIGHT);
    gtk_button_set_always_show_image (GTK_BUTTON (app->user_button), TRUE);
    GtkWidget *popover = gtk_popover_new (app->user_button);
    app->user_popover = popover;
    GtkWidget *user_list = gtk_list_box_new ();
    gtk_list_box_set_selection_mode (GTK_LIST_BOX (user_list), GTK_SELECTION_NONE);
    gtk_widget_set_size_request (user_list, 320, -1);
    LightDMUserList *users = lightdm_user_list_get_instance ();
    GList *ulist = lightdm_user_list_get_users (users);
    gchar *initial_name = NULL;
    for (GList *l = ulist; l; l = l->next) {
        const gchar *name = lightdm_user_get_name (LIGHTDM_USER (l->data));
        const gchar *display = lightdm_user_get_display_name (LIGHTDM_USER (l->data));
        GtkWidget *row = gtk_list_box_row_new ();
        GtkWidget *lbl = gtk_label_new (display && *display ? display : name);
        gtk_widget_set_halign (lbl, GTK_ALIGN_START);
        gtk_widget_set_margin_start (lbl, 10);
        gtk_widget_set_margin_end (lbl, 10);
        gtk_widget_set_margin_top (lbl, 6);
        gtk_widget_set_margin_bottom (lbl, 6);
        gtk_container_add (GTK_CONTAINER (row), lbl);
        g_object_set_data_full (G_OBJECT (row), "username", g_strdup (name), g_free);
        gtk_list_box_insert (GTK_LIST_BOX (user_list), row, -1);
        if (!initial_name) initial_name = g_strdup (name);
    }
    if (!app->lock_mode) {
        GtkWidget *row = gtk_list_box_row_new ();
        GtkWidget *lbl = gtk_label_new (_("Other…"));
        gtk_widget_set_halign (lbl, GTK_ALIGN_START);
        gtk_widget_set_margin_start (lbl, 10);
        gtk_widget_set_margin_end (lbl, 10);
        gtk_widget_set_margin_top (lbl, 6);
        gtk_widget_set_margin_bottom (lbl, 6);
        gtk_container_add (GTK_CONTAINER (row), lbl);
        g_object_set_data_full (G_OBJECT (row), "username", g_strdup ("__other__"), g_free);
        gtk_list_box_insert (GTK_LIST_BOX (user_list), row, -1);
    }
    gtk_container_add (GTK_CONTAINER (popover), user_list);
    gtk_widget_show_all (user_list);
    gtk_menu_button_set_popover (GTK_MENU_BUTTON (app->user_button), popover);
    g_signal_connect (user_list, "row-activated", G_CALLBACK (on_user_row_activated), app);

    const gchar *hint = lightdm_greeter_get_select_user_hint (app->greeter);
    gchar *cache = g_build_filename ("/var/lib/lightdm/.cache", "dapeos-last-user", NULL);
    gchar *last = NULL;
    if (!app->lock_mode && g_file_get_contents (cache, &last, NULL, NULL)) {
        g_strstrip (last);
        if (*last) { g_free (initial_name); initial_name = g_strdup (last); }
    }
    if (!app->lock_mode && hint && *hint) { g_free (initial_name); initial_name = g_strdup (hint); }
    g_free (last);
    g_free (cache);
    app->selected_user = initial_name ? g_strdup (initial_name) : NULL;
    gtk_button_set_label (GTK_BUTTON (app->user_button), initial_name ? initial_name : "");
    g_free (initial_name);
    if (app->lock_mode) gtk_widget_set_visible (app->user_button, FALSE);
    gtk_box_pack_start (GTK_BOX (app->card), app->user_button, FALSE, FALSE, 0);

    app->username = gtk_entry_new ();
    gtk_entry_set_placeholder_text (GTK_ENTRY (app->username), _("Username"));
    gtk_widget_set_visible (app->username, FALSE);
    gtk_box_pack_start (GTK_BOX (app->card), app->username, FALSE, FALSE, 0);

    app->password = gtk_entry_new ();
    gtk_entry_set_placeholder_text (GTK_ENTRY (app->password), _("Password"));
    gtk_entry_set_visibility (GTK_ENTRY (app->password), FALSE);
    gtk_entry_set_input_purpose (GTK_ENTRY (app->password), GTK_INPUT_PURPOSE_PASSWORD);
    g_signal_connect (app->password, "activate", G_CALLBACK (on_enter), app);
    gtk_box_pack_start (GTK_BOX (app->card), app->password, FALSE, FALSE, 0);

    app->login_button = gtk_button_new_with_label (_("Log In"));
    gtk_widget_set_size_request (app->login_button, -1, 44);
    gtk_widget_set_can_default (app->login_button, TRUE);
    g_signal_connect (app->login_button, "clicked", G_CALLBACK (on_login), app);
    gtk_box_pack_start (GTK_BOX (app->card), app->login_button, FALSE, FALSE, 0);

    GtkWidget *error_slot = gtk_box_new (GTK_ORIENTATION_VERTICAL, 0);
    gtk_widget_set_size_request (error_slot, 420, 22);
    gtk_box_pack_start (GTK_BOX (center), error_slot, FALSE, FALSE, 0);
    app->message = gtk_label_new ("");
    gtk_label_set_line_wrap (GTK_LABEL (app->message), FALSE);
    gtk_label_set_ellipsize (GTK_LABEL (app->message), PANGO_ELLIPSIZE_END);
    gtk_widget_set_size_request (app->message, 420, 18);
    gtk_widget_set_name (app->message, "dapeos-message");
    gtk_widget_set_visible (app->message, FALSE);
    gtk_widget_set_halign (app->message, GTK_ALIGN_CENTER);
    gtk_box_pack_start (GTK_BOX (error_slot), app->message, FALSE, FALSE, 0);

    GtkWidget *power = gtk_box_new (GTK_ORIENTATION_HORIZONTAL, 24);
    gtk_box_set_homogeneous (GTK_BOX (power), TRUE);
    gtk_widget_set_name (power, "dapeos-power");
    gtk_widget_set_halign (power, GTK_ALIGN_CENTER);
    const gchar *labels[] = {_("Suspend"), _("Restart"), _("Shut Down")};
    const gchar *actions[] = {"suspend", "restart", "shutdown"};
    const gchar *icons[] = {"system-suspend", "system-reboot", "system-shutdown"};
    for (int i = 0; i < 3; i++) {
        GtkWidget *item = gtk_box_new (GTK_ORIENTATION_VERTICAL, 4);
        gtk_widget_set_valign (item, GTK_ALIGN_END);
        GtkWidget *b = gtk_button_new ();
        gtk_widget_set_size_request (b, 52, 52);
        gtk_widget_set_halign (b, GTK_ALIGN_CENTER);
        GtkWidget *img = gtk_image_new_from_icon_name (icons[i], GTK_ICON_SIZE_DIALOG);
        gtk_image_set_pixel_size (GTK_IMAGE (img), 32);
        gtk_container_add (GTK_CONTAINER (b), img);
        GtkWidget *lbl = gtk_label_new (labels[i]);
        gtk_label_set_justify (GTK_LABEL (lbl), GTK_JUSTIFY_CENTER);
        gtk_widget_set_halign (lbl, GTK_ALIGN_CENTER);
        gtk_box_pack_start (GTK_BOX (item), b, FALSE, FALSE, 0);
        gtk_box_pack_start (GTK_BOX (item), lbl, FALSE, FALSE, 0);
        g_signal_connect (b, "clicked", G_CALLBACK (on_power), (gpointer) actions[i]);
        gtk_box_pack_start (GTK_BOX (power), item, FALSE, FALSE, 0);
    }
    gtk_box_pack_end (GTK_BOX (outer), power, FALSE, FALSE, 18);

    gtk_container_add (GTK_CONTAINER (app->window), overlay);

    GtkSettings *settings = gtk_settings_get_default ();
    g_object_set (settings, "gtk-icon-theme-name", "Papirus-Dark", NULL);
    g_object_set (settings, "gtk-cursor-theme-name", app->cursor_theme, NULL);
    g_object_set (settings, "gtk-cursor-theme-size", app->cursor_size, NULL);

    GtkCssProvider *css = gtk_css_provider_new ();
    gchar *style = g_strdup_printf (
        "window { background-color: #071820; }"
        "#dapeos-clock { color: #ffffff; font-size: %dpx; font-weight: %d; }"
        "#dapeos-date { color: rgba(255,255,255,0.82); font-size: 18px; }"
        "#dapeos-card { background-color: rgba(8,25,32,0.94); border-radius: 14px; padding: 16px; }"
        "#dapeos-card entry { background: rgba(255,255,255,0.10); color: #ffffff; border: 1px solid rgba(255,255,255,0.15); border-radius: 8px; padding: 10px; font-size: 15px; }"
        "#dapeos-card button { background: rgba(255,255,255,0.10); color: #ffffff; border: 1px solid rgba(255,255,255,0.15); border-radius: 8px; padding: 10px; font-size: 14px; }"
        "#dapeos-card button:hover { background: rgba(42,127,202,0.75); }"
        "#dapeos-card combobox button { background: rgba(255,255,255,0.07); color: #ffffff; border: 1px solid rgba(255,255,255,0.14); }"
        "#dapeos-card combobox menu { background: #0b222b; color: #ffffff; }"
        "#dapeos-card combobox menu menuitem:hover { background: #2a7fca; }"
        "#dapeos-user { color: #ffffff; font-size: 17px; font-weight: 500; margin-bottom: 2px; }"
        "#dapeos-prompt { color: rgba(255,255,255,0.75); font-size: 12px; }"
        "#dapeos-card entry { caret-color: #ffffff; }"
        "#dapeos-power button { background: transparent; border: none; padding: 0; min-width: 52px; min-height: 52px; }"
        "#dapeos-power button:hover { background: rgba(255,255,255,0.08); border-radius: 10px; }"
        "#dapeos-power label { color: #ffffff; font-size: 12px; }"
        "#dapeos-power button label { font-size: 0px; }"
        "#dapeos-message { color: #ffb4b4; font-size: 12px; }",
        app->clock_size, app->clock_weight);
    gtk_css_provider_load_from_data (css, style, -1, NULL);
    g_free (style);
    gtk_style_context_add_provider_for_screen (gdk_screen_get_default (),
        GTK_STYLE_PROVIDER (css), GTK_STYLE_PROVIDER_PRIORITY_USER);
    g_object_unref (css);

    if (app->lock_mode && app->lock_user) {
        gchar *lock_name = selected_user (app);
        gtk_label_set_text (GTK_LABEL (app->lock_user), lock_name ? lock_name : "");
        g_free (lock_name);
    }
    gtk_widget_show_all (app->window);
    gtk_widget_set_visible (app->message, FALSE);
    GdkWindow *greeter_window = gtk_widget_get_window (app->window);
    if (greeter_window) {
        GdkCursor *cursor = gdk_cursor_new_for_display (gdk_display_get_default (), GDK_LEFT_PTR);
        gdk_window_set_cursor (greeter_window, cursor);
        g_object_unref (cursor);
    }
    update_auth_fields (app);
    g_file_set_contents ("/tmp/dapeos-greeter-ready", "", 0, NULL);
    if (app->lock_mode) {
        gtk_widget_set_visible (app->user_button, FALSE);
        gtk_widget_set_visible (app->username, FALSE);
    } else {
        gtk_widget_set_visible (app->username, FALSE);
    }
    gtk_window_set_default (GTK_WINDOW (app->window), app->login_button);
    if (gtk_widget_get_visible (app->password))
        gtk_widget_grab_focus (app->password);
    else
        gtk_widget_grab_focus (app->login_button);
}

int
main (int argc, char **argv)
{
    setlocale (LC_ALL, "");
    bindtextdomain (GETTEXT_PACKAGE, LOCALEDIR);
    bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
    textdomain (GETTEXT_PACKAGE);
    gtk_init (&argc, &argv);
    App *app = g_new0 (App, 1);
    app->show_clock = TRUE;
    app->clock_size = 112;
    app->clock_weight = 500;
    app->clock_format = 0;
    app->cursor_theme = g_strdup ("Adwaita");
    app->cursor_size = 24;
    app->background = g_strdup ("/usr/share/backgrounds/wallpaper.png");
    load_config (app);

    app->greeter = lightdm_greeter_new ();
    GError *error = NULL;
    if (!lightdm_greeter_connect_to_daemon_sync (app->greeter, &error)) {
        g_printerr ("LightDM: %s\n", error ? error->message : _("connection failed"));
        if (error) g_error_free (error);
        return 1;
    }
    app->lock_mode = lightdm_greeter_get_lock_hint (app->greeter);

    g_signal_connect (app->greeter, "show-prompt", G_CALLBACK (on_prompt), app);
    g_signal_connect (app->greeter, "authentication-complete", G_CALLBACK (on_auth_complete), app);
    g_signal_connect (app->greeter, "show-message", G_CALLBACK (on_show_message), app);
    g_signal_connect (app->greeter, "reset", G_CALLBACK (on_greeter_reset), app);

    build_ui (app);
    clock_tick (app);
    g_timeout_add_seconds (1, clock_tick, app);
    gtk_main ();
    return 0;
}
