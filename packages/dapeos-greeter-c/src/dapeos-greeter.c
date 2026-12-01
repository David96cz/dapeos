#include <gtk/gtk.h>
#include <lightdm.h>
#include <string.h>

typedef struct {
    LightDMGreeter *greeter;
    GtkWidget *window;
    GtkWidget *clock;
    GtkWidget *date;
    GtkWidget *user_combo;
    GtkWidget *username;
    GtkWidget *password;
    GtkWidget *message;
    GtkWidget *card;
    GtkWidget *user_label;
    gboolean lock_mode;
    gboolean show_clock;
    gchar *background;
} App;

static void
show_error (App *app, const gchar *text)
{
    if (app->message) gtk_label_set_text (GTK_LABEL (app->message), text ? text : "");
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
    gchar *t = g_date_time_format (now, "%H:%M");
    gchar *d = g_date_time_format (now, "%A, %B %d, %Y");
    gtk_label_set_text (GTK_LABEL (app->clock), t);
    gtk_label_set_text (GTK_LABEL (app->date), d);
    g_free (t); g_free (d); g_date_time_unref (now);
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
        if (list) return g_strdup (lightdm_user_get_name (LIGHTDM_USER (list->data)));
        return NULL;
    }
    gchar *id = gtk_combo_box_get_active_id (GTK_COMBO_BOX (app->user_combo));
    if (id && g_strcmp0 (id, "__other__") == 0)
        return g_strdup (gtk_entry_get_text (GTK_ENTRY (app->username)));
    return g_strdup (id);
}

static void
on_login (GtkButton *button, gpointer data)
{
    (void) button;
    App *app = data;
    gchar *user = selected_user (app);
    if (!user || !*user) { show_error (app, "Enter a username."); g_free (user); return; }
    show_error (app, "");
    GError *error = NULL;
    if (!lightdm_greeter_authenticate (app->greeter, user, &error)) {
        show_error (app, error ? error->message : "Authentication failed.");
        if (error) g_error_free (error);
    }
    g_free (user);
}

static void
on_prompt (LightDMGreeter *greeter, const gchar *text, LightDMPromptType type, gpointer data)
{
    (void) greeter;
    App *app = data;
    show_error (app, text);
    gtk_entry_set_visibility (GTK_ENTRY (app->password), type != LIGHTDM_PROMPT_TYPE_SECRET);
    gtk_entry_set_text (GTK_ENTRY (app->password), "");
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
    if (lightdm_greeter_get_is_authenticated (greeter)) {
        GError *error = NULL;
        if (!lightdm_greeter_start_session_sync (greeter, NULL, &error)) {
            show_error (app, error ? error->message : "Could not start session.");
            if (error) g_error_free (error);
        } else {
            gtk_main_quit ();
        }
    } else {
        show_error (app, "Authentication failed. Try again.");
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
    const gchar *text = gtk_entry_get_text (GTK_ENTRY (app->password));
    GError *error = NULL;
    if (!lightdm_greeter_respond (app->greeter, text, &error)) {
        show_error (app, error ? error->message : "Response failed.");
        if (error) g_error_free (error);
    }
    gtk_entry_set_text (GTK_ENTRY (app->password), "");
}

static void
on_user_changed (GtkComboBox *combo, gpointer data)
{
    (void) combo;
    App *app = data;
    gchar *id = gtk_combo_box_get_active_id (GTK_COMBO_BOX (app->user_combo));
    gboolean other = id && g_strcmp0 (id, "__other__") == 0;
    gtk_widget_set_visible (app->username, other);
    if (other) gtk_widget_grab_focus (app->username);
    g_free (id);
}

static gboolean
on_key (GtkWidget *widget, GdkEventKey *event, gpointer data)
{
    (void) widget;
    if (event->keyval == GDK_KEY_Return) {
        on_response (NULL, data);
        return TRUE;
    }
    return FALSE;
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
    }
    g_key_file_free (kf);
    g_free (path);
}

static void
build_ui (App *app)
{
    app->window = gtk_window_new (GTK_WINDOW_TOPLEVEL);
    gtk_window_set_decorated (GTK_WINDOW (app->window), FALSE);
    GdkScreen *screen = gdk_screen_get_default ();
    gint sw = gdk_screen_get_width (screen), sh = gdk_screen_get_height (screen);
    gtk_window_set_default_size (GTK_WINDOW (app->window), sw, sh);
    gtk_window_move (GTK_WINDOW (app->window), 0, 0);
    gtk_window_fullscreen (GTK_WINDOW (app->window));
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

    app->card = gtk_box_new (GTK_ORIENTATION_VERTICAL, 12);
    gtk_widget_set_name (app->card, "dapeos-card");
    gtk_widget_set_halign (app->card, GTK_ALIGN_CENTER);
    gtk_widget_set_valign (app->card, GTK_ALIGN_CENTER);
    gtk_widget_set_size_request (app->card, 420, -1);
    gtk_box_pack_start (GTK_BOX (outer), app->card, TRUE, TRUE, 0);

    app->user_combo = gtk_combo_box_text_new ();
    gtk_widget_set_size_request (app->user_combo, -1, 42);
    LightDMUserList *users = lightdm_user_list_get_instance ();
    GList *list = lightdm_user_list_get_users (users);
    gboolean first = TRUE;
    for (GList *l = list; l; l = l->next) {
        const gchar *name = lightdm_user_get_name (LIGHTDM_USER (l->data));
        const gchar *display = lightdm_user_get_display_name (LIGHTDM_USER (l->data));
        gtk_combo_box_text_append (GTK_COMBO_BOX_TEXT (app->user_combo), name, display && *display ? display : name);
        if (first) { gtk_combo_box_set_active (GTK_COMBO_BOX (app->user_combo), 0); first = FALSE; }
    }
    if (lightdm_greeter_get_show_manual_login_hint (app->greeter))
        gtk_combo_box_text_append (GTK_COMBO_BOX_TEXT (app->user_combo), "__other__", "Other…");
    if (app->lock_mode) gtk_widget_set_visible (app->user_combo, FALSE);
    g_signal_connect (app->user_combo, "changed", G_CALLBACK (on_user_changed), app);
    gtk_box_pack_start (GTK_BOX (app->card), app->user_combo, FALSE, FALSE, 0);

    app->username = gtk_entry_new ();
    gtk_entry_set_placeholder_text (GTK_ENTRY (app->username), "Username");
    gtk_widget_set_visible (app->username, !app->lock_mode && lightdm_greeter_get_show_manual_login_hint (app->greeter));
    gtk_box_pack_start (GTK_BOX (app->card), app->username, FALSE, FALSE, 0);

    app->password = gtk_entry_new ();
    gtk_entry_set_placeholder_text (GTK_ENTRY (app->password), "Password");
    gtk_entry_set_visibility (GTK_ENTRY (app->password), FALSE);
    gtk_entry_set_input_purpose (GTK_ENTRY (app->password), GTK_INPUT_PURPOSE_PASSWORD);
    g_signal_connect (app->password, "activate", G_CALLBACK (on_enter), app);
    gtk_box_pack_start (GTK_BOX (app->card), app->password, FALSE, FALSE, 0);

    GtkWidget *login = gtk_button_new_with_label ("Log In");
    gtk_widget_set_size_request (login, -1, 44);
    g_signal_connect (login, "clicked", G_CALLBACK (on_login), app);
    gtk_box_pack_start (GTK_BOX (app->card), login, FALSE, FALSE, 0);

    app->message = gtk_label_new ("");
    gtk_label_set_line_wrap (GTK_LABEL (app->message), TRUE);
    gtk_widget_set_name (app->message, "dapeos-message");
    gtk_box_pack_start (GTK_BOX (app->card), app->message, FALSE, FALSE, 0);

    GtkWidget *power = gtk_box_new (GTK_ORIENTATION_HORIZONTAL, 8);
    gtk_widget_set_halign (power, GTK_ALIGN_CENTER);
    const gchar *labels[] = {"Suspend", "Restart", "Shut Down"};
    const gchar *actions[] = {"suspend", "restart", "shutdown"};
    for (int i = 0; i < 3; i++) {
        GtkWidget *b = gtk_button_new_with_label (labels[i]);
        g_object_set_data (G_OBJECT (b), "app", app);
        g_signal_connect (b, "clicked", G_CALLBACK (on_power), (gpointer) actions[i]);
        gtk_box_pack_start (GTK_BOX (power), b, FALSE, FALSE, 0);
    }
    gtk_box_pack_end (GTK_BOX (outer), power, FALSE, FALSE, 0);

    gtk_container_add (GTK_CONTAINER (app->window), overlay);

    GtkCssProvider *css = gtk_css_provider_new ();
    const gchar *style =
        "window { background-color: #071820; }"
        "#dapeos-clock { color: #ffffff; font-size: 72px; font-weight: 300; }"
        "#dapeos-date { color: rgba(255,255,255,0.82); font-size: 18px; }"
        "#dapeos-card { background-color: rgba(8,25,32,0.92); border-radius: 14px; padding: 24px; }"
        "#dapeos-card entry { background: rgba(255,255,255,0.10); color: #ffffff; border: 1px solid rgba(255,255,255,0.15); border-radius: 8px; padding: 10px; font-size: 15px; }"
        "#dapeos-card button { background: rgba(255,255,255,0.10); color: #ffffff; border: 1px solid rgba(255,255,255,0.15); border-radius: 8px; padding: 10px; font-size: 14px; }"
        "#dapeos-card button:hover { background: rgba(42,127,202,0.75); }"
        "#dapeos-message { color: #ffb4b4; font-size: 12px; }";
    gtk_css_provider_load_from_data (css, style, -1, NULL);
    gtk_style_context_add_provider_for_screen (gdk_screen_get_default (),
        GTK_STYLE_PROVIDER (css), GTK_STYLE_PROVIDER_PRIORITY_USER);
    g_object_unref (css);

    gtk_widget_show_all (app->window);
    g_file_set_contents ("/tmp/dapeos-greeter-ready", "", 0, NULL);
    if (app->lock_mode) {
        gtk_widget_set_visible (app->user_combo, FALSE);
        gtk_widget_set_visible (app->username, FALSE);
    } else {
        gtk_widget_set_visible (app->username, lightdm_greeter_get_show_manual_login_hint (app->greeter));
        gtk_widget_grab_focus (app->password);
    }
}

int
main (int argc, char **argv)
{
    gtk_init (&argc, &argv);
    App *app = g_new0 (App, 1);
    app->show_clock = TRUE;
    app->background = g_strdup ("/usr/share/backgrounds/wallpaper.png");
    load_config (app);

    app->greeter = lightdm_greeter_new ();
    GError *error = NULL;
    if (!lightdm_greeter_connect_to_daemon_sync (app->greeter, &error)) {
        g_printerr ("LightDM: %s\n", error ? error->message : "connection failed");
        if (error) g_error_free (error);
        return 1;
    }
    app->lock_mode = lightdm_greeter_get_lock_hint (app->greeter);

    g_signal_connect (app->greeter, "show-prompt", G_CALLBACK (on_prompt), app);
    g_signal_connect (app->greeter, "authentication-complete", G_CALLBACK (on_auth_complete), app);
    g_signal_connect (app->greeter, "show-message", G_CALLBACK (on_show_message), app);

    build_ui (app);
    clock_tick (app);
    g_timeout_add_seconds (1, clock_tick, app);
    gtk_main ();
    return 0;
}
