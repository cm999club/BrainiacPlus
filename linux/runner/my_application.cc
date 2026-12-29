#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <unistd.h>
#include <errno.h>
#include <glib/gstdio.h>
#include <libayatana-appindicator/app-indicator.h>
#include <desktop_multi_window/desktop_multi_window_plugin.h>

#include "browser_logins.h"
#include "control_center.h"
#include "flutter/generated_plugin_registrant.h"
#include "frame_watchdog.h"
#include "network_state.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* window_channel;
  // The title bar the app draws (lib/core/window/): drag, − □ ×, maximized.
  FlMethodChannel* chrome_channel;
  // A copy of the last button press on the main window, for startDrag.
  GdkEvent* last_press;
  gulong press_hook_id;
  AppIndicator* indicator;
  // The tray's rows, kept until the control center exists to take them.
  GtkWidget* tray_open_item;
  GtkWidget* tray_show_item;
  GtkWidget* tray_quit_item;
  GtkWidget* tray_status_items[3];
  // The window the tray opens (linux/runner/control_center.cc).
  ControlCenter* control_center;
  // brainiac/files: copy files to the clipboard, and drag one out to another
  // app (lib/core/platform/file_transfer.dart).
  FlMethodChannel* files_channel;
  // The view is the source of an outbound drag; drag_uri is the file it
  // carries, set for the length of that drag.
  GtkWidget* drag_source;
  gchar* drag_uri;
  // brainiac/browser_logins: the web window's cookies on disk, and Chrome's
  // logins brought in site by site (linux/runner/browser_logins.cc).
  BrowserLogins* browser_logins;
  // Whether the internet works (linux/runner/network_state.cc).
  NetworkState* network_state;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Percorso della cartella del bundle installato (dove vive icon.png accanto
// all'eseguibile) — vedi linux/CMakeLists.txt. /proc/self/exe è l'unico modo
// affidabile di trovarla indipendentemente da dove l'app è stata lanciata,
// lo stesso errore già fatto una volta con agent_workspace/il DB delle
// automazioni. Il chiamante libera il risultato con g_free; null se non
// risolvibile (mai un crash per questo — solo l'icona/la tray non compaiono).
static gchar* get_bundle_dir() {
  char exe_path[4096];
  ssize_t len = readlink("/proc/self/exe", exe_path, sizeof(exe_path) - 1);
  if (len == -1) {
    g_warning("Could not resolve /proc/self/exe for the bundle directory");
    return nullptr;
  }
  exe_path[len] = '\0';
  return g_path_get_dirname(exe_path);
}

// Un'icona mancante è cosmetica: si avvisa e si continua, non si blocca
// l'avvio per questo.
static void set_window_icon_from_bundle(GtkWindow* window,
                                         const gchar* bundle_dir) {
  if (bundle_dir == nullptr) return;
  g_autofree gchar* icon_path =
      g_build_filename(bundle_dir, "icon.png", nullptr);
  g_autoptr(GError) error = nullptr;
  if (!gtk_window_set_icon_from_file(window, icon_path, &error)) {
    g_warning("Could not load window icon from %s: %s", icon_path,
              error ? error->message : "unknown error");
  }
}

static void tray_open_control_center(MyApplication* self) {
  if (self->control_center != nullptr) {
    control_center_show(self->control_center);
  }
}

static gboolean quit_now_cb(gpointer user_data) {
  g_application_quit(G_APPLICATION(user_data));
  return G_SOURCE_REMOVE;
}

// «Esci» of the tray. Dart hears it first, to stop the servers of the
// projects (they kept running, and kept their ports), then answers with
// "quit"; if it does not, the app closes all the same after two seconds.
static void tray_quit_cb(MyApplication* self) {
  if (self->window_channel == nullptr) {
    g_application_quit(G_APPLICATION(self));
    return;
  }
  fl_method_channel_invoke_method(self->window_channel, "quitRequested",
                                  nullptr, nullptr, nullptr, nullptr);
  g_timeout_add_seconds(2, quit_now_cb, self);
}

// "icon" (senza estensione, senza percorso) + set_icon_theme_path: GTK
// cerca <bundle_dir>/icon.png anche senza le sottocartelle di un tema
// hicolor vero — pattern comune per un'icona bundled singola. Se
// bundle_dir è null (get_bundle_dir fallita), l'indicatore comunque nasce
// ma senza un'icona valida: cosmetico, non blocca la funzione.
static void create_tray_indicator(MyApplication* self,
                                   const gchar* bundle_dir) {
  // app_indicator_new() è deprecata in questa versione della libreria
  // (G_GNUC_DEPRECATED, e qui -Werror la tratterebbe come errore) — ma il
  // rimpiazzo "moderno" (costruire il GObject a mano con g_object_new e
  // le stesse proprietà id/icon-name/category) SEGFAULTA dentro la
  // libreria stessa, verificato con gdb due volte, con o senza icon-name
  // valorizzata: un bug reale della libreria su questa versione, non un
  // errore di chi chiama. app_indicator_new() resta l'unico percorso che
  // funziona davvero — si accetta il warning invece di un crash.
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"
  self->indicator = app_indicator_new(
      APPLICATION_ID, "icon", APP_INDICATOR_CATEGORY_APPLICATION_STATUS);
#pragma GCC diagnostic pop
  if (bundle_dir != nullptr) {
    app_indicator_set_icon_theme_path(self->indicator, bundle_dir);
    app_indicator_set_icon_full(self->indicator, "icon", "BrainiacPlus");
  }
  app_indicator_set_status(self->indicator, APP_INDICATOR_STATUS_ACTIVE);
  app_indicator_set_title(self->indicator, "BrainiacPlus");

  GtkWidget* menu = gtk_menu_new();

  // The menu the shell draws can hold words and nothing else: the first
  // row opens the control center (the gauges, the agents, the actions),
  // and the rows under it carry the live lines the app sends with `tray`
  // on brainiac/control_center. A middle click on the icon opens it too.
  GtkWidget* open_item = gtk_menu_item_new_with_label("Centro di controllo");
  g_signal_connect_swapped(open_item, "activate",
                            G_CALLBACK(tray_open_control_center), self);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), open_item);
  self->tray_open_item = open_item;
  app_indicator_set_secondary_activate_target(self->indicator, open_item);

  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());
  for (guint i = 0; i < G_N_ELEMENTS(self->tray_status_items); i++) {
    GtkWidget* status_item = gtk_menu_item_new_with_label("");
    g_signal_connect_swapped(status_item, "activate",
                              G_CALLBACK(tray_open_control_center), self);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), status_item);
    self->tray_status_items[i] = status_item;
  }
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), gtk_separator_menu_item_new());

  GtkWidget* show_item = gtk_menu_item_new_with_label("Mostra finestra");
  g_signal_connect_swapped(show_item, "activate",
                            G_CALLBACK(gtk_window_present), self->window);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), show_item);
  self->tray_show_item = show_item;

  // Esci dalla tray non chiede conferma: è già un'azione esplicita, non
  // ambigua come la X (vedi la spec).
  GtkWidget* quit_item = gtk_menu_item_new_with_label("Esci");
  g_signal_connect_swapped(quit_item, "activate", G_CALLBACK(tray_quit_cb),
                            self);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), quit_item);
  self->tray_quit_item = quit_item;

  gtk_widget_show_all(menu);
  // Empty until the app sends its first lines.
  for (guint i = 0; i < G_N_ELEMENTS(self->tray_status_items); i++) {
    gtk_widget_hide(self->tray_status_items[i]);
  }
  app_indicator_set_menu(self->indicator, GTK_MENU(menu));
}

// hideToTray/quit: la RISPOSTA alla scelta che l'utente fa nel dialogo
// Flutter mostrato dopo closeRequested (vedi window_delete_event_cb più
// sotto) — due chiamate separate sullo stesso canale, non il valore di
// ritorno di closeRequested stessa (closeRequested è fire-and-forget: la
// UI che decide vive in Dart, non nel nativo).
static void window_channel_method_call_cb(FlMethodChannel* channel,
                                           FlMethodCall* method_call,
                                           gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(GError) error = nullptr;

  if (g_strcmp0(method, "hideToTray") == 0) {
    gtk_widget_hide(GTK_WIDGET(self->window));
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    if (!fl_method_call_respond(method_call, response, &error)) {
      g_warning("Failed to respond to hideToTray: %s", error->message);
    }
  } else if (g_strcmp0(method, "quit") == 0) {
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    // Rispondere PRIMA di uscire: g_application_quit può smontare il
    // canale prima che la risposta parta, e Dart resterebbe in attesa.
    if (!fl_method_call_respond(method_call, response, &error)) {
      g_warning("Failed to respond to quit: %s", error->message);
    }
    g_application_quit(G_APPLICATION(self));
  } else {
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    fl_method_call_respond(method_call, response, nullptr);
  }
}

// delete-event è sincrono (GTK vuole TRUE/FALSE subito): blocca sempre la
// chiusura di default e lascia che sia Dart, in modo asincrono, a
// richiamare hideToTray o quit sullo stesso canale — vedi la spec, sezione
// «Gestione errori», per cosa succede se quella risposta non arriva mai
// (il servizio Flutter chiama direttamente quit, non lascia la finestra
// bloccata senza risposta).
static gboolean window_delete_event_cb(GtkWidget* widget, GdkEvent* event,
                                        gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->indicator == nullptr || self->window_channel == nullptr) {
    // Nessuna tray (libreria assente a runtime o canale non pronto): una
    // finestra nascosta e irraggiungibile sarebbe una trappola, non una
    // funzione opzionale. Si torna al comportamento di sempre.
    return FALSE;
  }
  fl_method_channel_invoke_method(self->window_channel, "closeRequested",
                                   nullptr, nullptr, nullptr, nullptr);
  return TRUE;
}

// The app draws its own title bar (spec 2026-11-06-app-title-bar-design.md):
// a drag on it has to move the window. gtk_window_begin_move_drag wants the
// press that started the drag — its button, root coordinates and time — and
// by the time Dart asks, that press is long gone from GTK's current event.
// This hook keeps a copy of the last press on the main window.
static gboolean press_emission_hook(GSignalInvocationHint* hint,
                                    guint n_values, const GValue* values,
                                    gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (n_values < 2 || self->window == nullptr) return TRUE;
  GtkWidget* widget = GTK_WIDGET(g_value_get_object(&values[0]));
  if (gtk_widget_get_toplevel(widget) != GTK_WIDGET(self->window)) return TRUE;
  GdkEvent* event = static_cast<GdkEvent*>(g_value_get_boxed(&values[1]));
  if (event == nullptr || event->type != GDK_BUTTON_PRESS) return TRUE;
  g_clear_pointer(&self->last_press, gdk_event_free);
  self->last_press = gdk_event_copy(event);
  return TRUE;  // keep the hook
}

// The desktop says on which side a window keeps its buttons
// («close,minimize,maximize:» on the left, «appmenu:minimize,maximize,close»
// on the right): the ones the app draws follow it.
static gboolean buttons_at_left() {
  g_autofree gchar* layout = nullptr;
  g_object_get(gtk_settings_get_default(), "gtk-decoration-layout", &layout,
               nullptr);
  if (layout == nullptr) return FALSE;
  const gchar* close = strstr(layout, "close");
  const gchar* middle = strchr(layout, ':');
  return close != nullptr && middle != nullptr && close < middle;
}

static void decoration_layout_changed_cb(GObject* settings, GParamSpec* spec,
                                         gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->chrome_channel == nullptr) return;
  g_autoptr(FlValue) left = fl_value_new_bool(buttons_at_left());
  fl_method_channel_invoke_method(self->chrome_channel, "buttonsLeftChanged",
                                  left, nullptr, nullptr, nullptr);
}

static FlValue* chrome_state(MyApplication* self) {
  FlValue* state = fl_value_new_map();
  fl_value_set_string_take(state, "buttonsLeft",
                           fl_value_new_bool(buttons_at_left()));
  fl_value_set_string_take(state, "custom", fl_value_new_bool(TRUE));
  fl_value_set_string_take(
      state, "maximized",
      fl_value_new_bool(gtk_window_is_maximized(self->window)));
  return state;
}

// The window manager takes the pointer for a move or for its menu, and the
// release of the button goes to it, not to Flutter: Flutter would keep the
// button pressed and swallow the next click. Flutter gets that release now,
// first.
static void release_press_to_flutter(MyApplication* self) {
  GdkEvent* release = gdk_event_copy(self->last_press);
  release->type = GDK_BUTTON_RELEASE;
  gtk_main_do_event(release);
  gdk_event_free(release);
}

static void toggle_maximize(MyApplication* self) {
  if (gtk_window_is_maximized(self->window)) {
    gtk_window_unmaximize(self->window);
  } else {
    gtk_window_maximize(self->window);
  }
}

// The window's own menu, where the press was: what the secondary button on a
// title bar opens. The desktop draws it; one that has none does nothing.
static void show_window_menu(MyApplication* self) {
  GdkWindow* toplevel = gtk_widget_get_window(GTK_WIDGET(self->window));
  if (toplevel == nullptr) return;
  // On Wayland the point is asked in the toplevel's coordinates, shadow
  // included; the press has those of the view.
  g_autoptr(GdkEvent) press = gdk_event_copy(self->last_press);
  GdkWindow* at = press->button.window;
  while (at != nullptr && at != toplevel) {
    gdk_window_coords_to_parent(at, press->button.x, press->button.y,
                                &press->button.x, &press->button.y);
    at = gdk_window_get_effective_parent(at);
  }
  release_press_to_flutter(self);
  gdk_window_show_window_menu(toplevel, press);
}

// A double click on the bar: what the person chose for every title bar
// (GNOME Tweaks and the like), maximize or restore when they did not.
static void title_double_click(MyApplication* self) {
  g_autofree gchar* action = nullptr;
  g_object_get(gtk_settings_get_default(), "gtk-titlebar-double-click",
               &action, nullptr);
  if (g_strcmp0(action, "none") == 0) return;
  if (g_strcmp0(action, "minimize") == 0) {
    gtk_window_iconify(self->window);
  } else if (g_strcmp0(action, "menu") == 0 && self->last_press != nullptr) {
    show_window_menu(self);
  } else {
    toggle_maximize(self);
  }
}

static void start_move_drag(MyApplication* self) {
  GdkEventButton* press = &self->last_press->button;
  release_press_to_flutter(self);
  gtk_window_begin_move_drag(self->window, press->button,
                             static_cast<gint>(press->x_root),
                             static_cast<gint>(press->y_root), press->time);
}

// Gli URI di una lista di percorsi, una riga per file, come text/uri-list
// (CRLF, il formato che i file manager leggono). Null se un percorso non è
// assoluto o non si converte: meglio niente che una lista a metà.
static GBytes* uri_list_for_paths(FlValue* paths) {
  GString* out = g_string_new(nullptr);
  size_t count = fl_value_get_length(paths);
  for (size_t i = 0; i < count; i++) {
    FlValue* item = fl_value_get_list_value(paths, i);
    if (fl_value_get_type(item) != FL_VALUE_TYPE_STRING) {
      g_string_free(out, TRUE);
      return nullptr;
    }
    const gchar* path = fl_value_get_string(item);
    if (!g_path_is_absolute(path)) {
      g_string_free(out, TRUE);
      return nullptr;
    }
    g_autofree gchar* uri = g_filename_to_uri(path, nullptr, nullptr);
    if (uri == nullptr) {
      g_string_free(out, TRUE);
      return nullptr;
    }
    g_string_append(out, uri);
    g_string_append(out, "\r\n");
  }
  return g_string_free_to_bytes(out);
}

// Gli appunti chiedono i dati quando un'altra app incolla; i byte vivono
// finché un altro copia non ha gli appunti (copy_uris_clear_cb).
static void copy_uris_get_cb(GtkClipboard* clipboard,
                             GtkSelectionData* selection, guint info,
                             gpointer user_data) {
  GBytes* bytes = static_cast<GBytes*>(user_data);
  gsize length = 0;
  const guchar* data =
      static_cast<const guchar*>(g_bytes_get_data(bytes, &length));
  gtk_selection_data_set(selection, gdk_atom_intern("text/uri-list", FALSE),
                         8, data, static_cast<gint>(length));
}

static void copy_uris_clear_cb(GtkClipboard* clipboard, gpointer user_data) {
  g_bytes_unref(static_cast<GBytes*>(user_data));
}

static FlMethodResponse* copy_file_uris(FlValue* args) {
  FlValue* paths = args != nullptr ? fl_value_lookup_string(args, "paths")
                                   : nullptr;
  if (paths == nullptr || fl_value_get_type(paths) != FL_VALUE_TYPE_LIST ||
      fl_value_get_length(paths) == 0) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "bad_args", "copyFileUris needs a non-empty list of paths", nullptr));
  }
  // Un file sparito dopo la lista non si copia: Ctrl+V incollerebbe un
  // collegamento morto. Si dice subito, non dopo.
  for (size_t i = 0; i < fl_value_get_length(paths); i++) {
    FlValue* item = fl_value_get_list_value(paths, i);
    if (fl_value_get_type(item) != FL_VALUE_TYPE_STRING ||
        !g_file_test(fl_value_get_string(item), G_FILE_TEST_EXISTS)) {
      return FL_METHOD_RESPONSE(fl_method_error_response_new(
          "bad_path", "every path must be an existing file", nullptr));
    }
  }
  GBytes* bytes = uri_list_for_paths(paths);
  if (bytes == nullptr) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "bad_path", "every path must be absolute", nullptr));
  }
  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  GtkTargetEntry target = {const_cast<gchar*>("text/uri-list"), 0, 0};
  if (!gtk_clipboard_set_with_data(clipboard, &target, 1, copy_uris_get_cb,
                                   copy_uris_clear_cb, bytes)) {
    g_bytes_unref(bytes);
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "clipboard", "the clipboard refused the files", nullptr));
  }
  g_autoptr(FlValue) ok = fl_value_new_bool(TRUE);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(ok));
}

// Il drag verso un'altra app: GTK chiede i dati sulla vista che ha iniziato
// il gesto, e li dà come uri del file. drag_end libera l'uri.
static void drag_data_get_cb(GtkWidget* widget, GdkDragContext* context,
                             GtkSelectionData* selection, guint info,
                             guint time, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (self->drag_uri == nullptr) return;
  gchar* uris[] = {self->drag_uri, nullptr};
  gtk_selection_data_set_uris(selection, uris);
}

static void drag_end_cb(GtkWidget* widget, GdkDragContext* context,
                        gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  g_clear_pointer(&self->drag_uri, g_free);
}

// Parte dal premere che ha iniziato il gesto (last_press), come lo
// spostamento della finestra: il gesto Flutter sa quando il mouse si muove,
// GTK vuole il premere. Il drag è solo copia.
static FlMethodResponse* start_file_drag(MyApplication* self, FlValue* args) {
  FlValue* path = args != nullptr ? fl_value_lookup_string(args, "path")
                                  : nullptr;
  if (path == nullptr || fl_value_get_type(path) != FL_VALUE_TYPE_STRING ||
      !g_path_is_absolute(fl_value_get_string(path))) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "bad_args", "startFileDrag needs an absolute path", nullptr));
  }
  if (self->last_press == nullptr || self->drag_source == nullptr) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "no_press", "No button press to start a drag from", nullptr));
  }
  g_clear_pointer(&self->drag_uri, g_free);
  self->drag_uri = g_filename_to_uri(fl_value_get_string(path), nullptr,
                                     nullptr);
  if (self->drag_uri == nullptr) {
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "bad_path", "the path does not convert to a uri", nullptr));
  }
  GtkTargetList* targets = gtk_target_list_new(nullptr, 0);
  gtk_target_list_add_uri_targets(targets, 0);
  GdkDragContext* context = gtk_drag_begin_with_coordinates(
      self->drag_source, targets, GDK_ACTION_COPY,
      self->last_press->button.button, self->last_press, -1, -1);
  gtk_target_list_unref(targets);
  if (context == nullptr) {
    // GTK did not start the drag: no drag-end will come to free the uri.
    g_clear_pointer(&self->drag_uri, g_free);
    return FL_METHOD_RESPONSE(fl_method_error_response_new(
        "no_drag", "GTK did not start the drag", nullptr));
  }
  g_autoptr(FlValue) ok = fl_value_new_bool(TRUE);
  return FL_METHOD_RESPONSE(fl_method_success_response_new(ok));
}

static void files_channel_method_call_cb(FlMethodChannel* channel,
                                         FlMethodCall* method_call,
                                         gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(method, "copyFileUris") == 0) {
    response = copy_file_uris(args);
  } else if (g_strcmp0(method, "startFileDrag") == 0) {
    response = start_file_drag(self, args);
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to %s: %s", method, error->message);
  }
}

// The web window beside the app, half the screen each (spec
// 2026-12-05-browser-beside-chat): the app on the left, the browser on the
// right, on the monitor the app is on. [handle] is the GtkWindow* the
// desktop_webview_window plugin gives Dart; it is used only if it is one of
// this process's toplevels, never the app's own window. On Wayland the
// compositor ignores moves: the two windows only take their sizes.
typedef struct {
  GtkWindow* app;
  GtkWindow* browser;
} TileJob;

static gboolean tile_apply(gpointer data) {
  TileJob* job = static_cast<TileJob*>(data);
  GtkWidget* app_widget = GTK_WIDGET(job->app);
  GdkDisplay* display = gtk_widget_get_display(app_widget);
  GdkWindow* gdk = gtk_widget_get_window(app_widget);
  GdkMonitor* monitor =
      gdk != nullptr ? gdk_display_get_monitor_at_window(display, gdk)
                     : gdk_display_get_primary_monitor(display);
  if (monitor == nullptr) monitor = gdk_display_get_monitor(display, 0);
  if (monitor != nullptr) {
    GdkRectangle area;
    gdk_monitor_get_workarea(monitor, &area);
    const gint half = area.width / 2;
    gtk_window_move(job->app, area.x, area.y);
    gtk_window_resize(job->app, half, area.height);
    gtk_window_move(job->browser, area.x + half, area.y);
    gtk_window_resize(job->browser, area.width - half, area.height);
  }
  gtk_window_present(job->browser);
  g_object_unref(job->app);
  g_object_unref(job->browser);
  g_free(job);
  return G_SOURCE_REMOVE;
}

static gboolean tile_with_browser(MyApplication* self, gint64 handle) {
  GtkWindow* browser = nullptr;
  GList* toplevels = gtk_window_list_toplevels();
  for (GList* l = toplevels; l != nullptr; l = l->next) {
    if (reinterpret_cast<gint64>(l->data) == handle &&
        l->data != self->window) {
      browser = GTK_WINDOW(l->data);
    }
  }
  g_list_free(toplevels);
  if (browser == nullptr) return FALSE;
  TileJob* job = g_new0(TileJob, 1);
  job->app = GTK_WINDOW(g_object_ref(self->window));
  job->browser = GTK_WINDOW(g_object_ref(browser));
  if (gtk_window_is_maximized(self->window)) {
    // A maximized window keeps its size: restore it first, and place the
    // two once the window manager has restored it.
    gtk_window_unmaximize(self->window);
    g_timeout_add(150, tile_apply, job);
  } else {
    tile_apply(job);
  }
  return TRUE;
}

static void chrome_channel_method_call_cb(FlMethodChannel* channel,
                                          FlMethodCall* method_call,
                                          gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "state") == 0) {
    g_autoptr(FlValue) state = chrome_state(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(state));
  } else if (g_strcmp0(method, "startDrag") == 0) {
    if (self->last_press == nullptr) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "no_press", "No button press to start a drag from", nullptr));
    } else {
      start_move_drag(self);
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
  } else if (g_strcmp0(method, "minimize") == 0) {
    gtk_window_iconify(self->window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "toggleMaximize") == 0) {
    toggle_maximize(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "titleDoubleClick") == 0) {
    title_double_click(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "showWindowMenu") == 0) {
    if (self->last_press != nullptr) show_window_menu(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "tileWithBrowser") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    FlValue* handle = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                          ? fl_value_lookup_string(args, "browser")
                          : nullptr;
    const gboolean tiled =
        handle != nullptr && fl_value_get_type(handle) == FL_VALUE_TYPE_INT &&
        tile_with_browser(self, fl_value_get_int(handle));
    g_autoptr(FlValue) result = fl_value_new_bool(tiled);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "close") == 0) {
    // The same delete-event as the window manager's X: the close dialog
    // (window_delete_event_cb), or a plain close without a tray. Answered
    // first: closing may take the channel down with the window.
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    fl_method_call_respond(method_call, response, nullptr);
    gtk_window_close(self->window);
    return;
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to %s: %s", method, error->message);
  }
}

// Maximized or restored by any road (the □, a double click, the window
// manager's keys): the □ changes its name and its glyph.
static gboolean window_state_event_cb(GtkWidget* widget,
                                      GdkEventWindowState* event,
                                      gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if ((event->changed_mask & GDK_WINDOW_STATE_MAXIMIZED) != 0 &&
      self->chrome_channel != nullptr) {
    gboolean maximized =
        (event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
    g_autoptr(FlValue) value = fl_value_new_bool(maximized);
    fl_method_channel_invoke_method(self->chrome_channel, "maximizedChanged",
                                    value, nullptr, nullptr, nullptr);
  }
  return FALSE;
}

// Finestre staccate (desktop_multi_window 0.2.1): alla chiusura il plugin
// distrugge la finestra, il motore Flutter di quella finestra prova a
// togliere la sua vista implicita, fallisce («The implicit view cannot be
// removed») e continua a disegnare su un contesto EGL che non esiste più:
// segfault dell'intera app, ogni volta. Riprodotto aprendo e chiudendo una
// finestra vuota. Qui la chiusura nasconde la finestra invece di
// distruggerla: il suo motore resta in memoria fino all'uscita dell'app,
// ma l'app resta viva.
//
// Nascosta, la finestra va anche svuotata: un terminale continuerebbe a
// tenere viva la sua shell e il monitor a interrogare il sistema. Per
// questo il motore della finestra riceve «closed» su brainiac/panel, e
// PanelWindowApp smonta il pannello.
static gboolean panel_window_delete_event_cb(GtkWidget* widget,
                                             GdkEvent* event,
                                             gpointer user_data) {
  gtk_widget_hide(widget);
  FlMethodChannel* channel = FL_METHOD_CHANNEL(
      g_object_get_data(G_OBJECT(widget), "brainiac-panel-channel"));
  if (channel != nullptr) {
    fl_method_channel_invoke_method(channel, "closed", nullptr, nullptr,
                                    nullptr, nullptr);
  }
  return TRUE;
}

static void panel_window_created_cb(FlPluginRegistry* registry) {
  GtkWidget* window = gtk_widget_get_toplevel(GTK_WIDGET(registry));
  if (!GTK_IS_WINDOW(window)) return;
  // Il plugin collega il suo delete-event (quello che distrugge) prima di
  // chiamare questo callback: si stacca, e al suo posto va il nostro.
  g_signal_handlers_disconnect_matched(
      window, G_SIGNAL_MATCH_ID, g_signal_lookup("delete-event", GTK_TYPE_WIDGET),
      0, nullptr, nullptr, nullptr);
  if (FL_IS_VIEW(registry)) {
    FlEngine* engine = fl_view_get_engine(FL_VIEW(registry));
    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
    FlMethodChannel* channel =
        fl_method_channel_new(fl_engine_get_binary_messenger(engine),
                              "brainiac/panel", FL_METHOD_CODEC(codec));
    g_object_set_data_full(G_OBJECT(window), "brainiac-panel-channel",
                           channel, g_object_unref);
  }
  g_signal_connect(window, "delete-event",
                   G_CALLBACK(panel_window_delete_event_cb), nullptr);
}

// Finestre staccate su X11 con Impeller su OpenGL ES (Flutter 3.50): GDK
// lascia il suo contesto GL corrente su questo thread dopo aver disegnato la
// finestra principale, e il motore della finestra nuova non riesce a rendere
// corrente il suo («Failed to setup compositor shaders, unable to make
// OpenGL context current»): la finestra resta vuota, solo lo sfondo. Il
// plugin crea e realizza la vista prima di chiamare
// panel_window_created_cb, quindi lì è tardi: il contesto si libera prima
// di ogni realize, come fa il Centro di controllo (control_center.cc). GDK
// lo riprende da solo al disegno seguente. Riprodotto e provato con Xvfb.
static gboolean release_gl_before_realize(GSignalInvocationHint* hint,
                                          guint n_params,
                                          const GValue* params,
                                          gpointer user_data) {
  gdk_gl_context_clear_current();
  return TRUE;
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  if (self->window != nullptr) {
    // Riattivazione (es. l'utente rilancia dal launcher mentre la finestra
    // è nascosta in tray): la si mostra, non se ne crea una seconda — due
    // istanze litigherebbero per lo stesso microfono.
    gtk_window_present(self->window);
    return;
  }

  // Before the first window: a frame GNOME never confirms must not freeze it.
  frame_watchdog_install();

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;

  // Rounded window corners: the toplevel needs an alpha channel and must not
  // paint its own background, so the corners Flutter clips away
  // (lib/core/window/window_corners.dart) stay transparent. Guarded by
  // test/linux/runner_window_chrome_test.dart.
  GdkScreen* screen = gtk_widget_get_screen(GTK_WIDGET(window));
  GdkVisual* rgba_visual = gdk_screen_get_rgba_visual(screen);
  if (rgba_visual != nullptr) {
    gtk_widget_set_visual(GTK_WIDGET(window), rgba_visual);
  }
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);

  // GTK's own decoration (the 1 px border and the shadow) is what showed
  // square corners at the bottom: Adwaita rounds only the top
  // (`8px 8px 0 0`). Same 12 px as WindowCorners.radius on all four, and
  // none while maximized, tiled or fullscreen.
  GtkCssProvider* corners_css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(
      corners_css,
      "window.csd:not(.maximized):not(.fullscreen):not(.tiled) decoration "
      "{ border-radius: 12px; }",
      -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      screen, GTK_STYLE_PROVIDER(corners_css),
      GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  g_object_unref(corners_css);

  g_signal_connect(window, "delete-event",
                    G_CALLBACK(window_delete_event_cb), self);

  // The app draws its own title bar (lib/core/window/app_title_bar.dart):
  // the first row of every page carries the drag, − □ × and the page's own
  // actions. A titlebar widget that is never shown keeps GTK's client-side
  // decorations — the shadow and the resize borders — without their bar.
  // gtk_window_set_decorated(FALSE) would lose the borders too. Guarded by
  // test/linux/runner_window_chrome_test.dart.
  GtkWidget* hidden_titlebar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  gtk_window_set_titlebar(window, hidden_titlebar);
  gtk_window_set_title(window, "BrainiacPlus");
  g_signal_connect(window, "window-state-event",
                   G_CALLBACK(window_state_event_cb), self);
  self->press_hook_id = g_signal_add_emission_hook(
      g_signal_lookup("button-press-event", GTK_TYPE_WIDGET), 0,
      press_emission_hook, self, nullptr);

  gtk_window_set_default_size(window, 1280, 720);

  // The window cannot be dragged smaller than 800x600: below that the pages
  // overflow. Same numbers as macos/Runner/MainFlutterWindow.swift, and as
  // kMinWindowWidth/Height in lib/core/window/window_chrome.dart; the guard
  // in test/linux/runner_window_chrome_test.dart keeps the three together.
  GdkGeometry min_geometry;
  min_geometry.min_width = 800;
  min_geometry.min_height = 600;
  gtk_window_set_geometry_hints(window, nullptr, &min_geometry,
                                GDK_HINT_MIN_SIZE);
  g_autofree gchar* bundle_dir = get_bundle_dir();
  set_window_icon_from_bundle(window, bundle_dir);
  create_tray_indicator(self, bundle_dir);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);
  // The UI isolate on its own thread, not on the GTK main thread (the
  // default since Flutter 3.41). That thread puts every frame on screen, and
  // GTK's GL swap there waits for the X server up to a vblank: a vsync tick
  // inside that wait started its frame 10-20 ms late (spec
  // 2026-10-11-graph-f3-obsidian-design.md §19). Guarded by
  // test/linux/runner_ui_thread_policy_test.dart.
  fl_dart_project_set_ui_thread_policy(
      project, FL_UI_THREAD_POLICY_RUN_ON_SEPARATE_THREAD);

  // Before any web view: the web window keeps its cookies on disk, in the
  // app's data folder (what path_provider calls application support).
  g_autofree gchar* data_dir =
      g_build_filename(g_get_user_data_dir(), APPLICATION_ID, NULL);
  browser_logins_keep_cookies(data_dir);

  FlView* view = fl_view_new(project);

  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  self->browser_logins = browser_logins_new(messenger);
  self->network_state = network_state_new(messenger, window);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->window_channel = fl_method_channel_new(messenger, "brainiac/window",
                                                FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->window_channel, window_channel_method_call_cb, self, nullptr);
  self->chrome_channel = fl_method_channel_new(
      messenger, "brainiac/window_chrome", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->chrome_channel, chrome_channel_method_call_cb, self, nullptr);
  g_signal_connect(gtk_settings_get_default(), "notify::gtk-decoration-layout",
                   G_CALLBACK(decoration_layout_changed_cb), self);
  self->files_channel = fl_method_channel_new(messenger, "brainiac/files",
                                              FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->files_channel, files_channel_method_call_cb, self, nullptr);
  self->control_center =
      control_center_new(GTK_APPLICATION(self), window, messenger);
  control_center_set_tray_items(
      self->control_center, self->tray_open_item, self->tray_show_item,
      self->tray_quit_item, self->tray_status_items,
      G_N_ELEMENTS(self->tray_status_items));
  control_center_set_indicator(self->control_center, self->indicator);
  // The view starts an outbound drag, and drag_end frees the uri it carried.
  self->drag_source = GTK_WIDGET(view);
  g_signal_connect(view, "drag-data-get", G_CALLBACK(drag_data_get_cb), self);
  g_signal_connect(view, "drag-end", G_CALLBACK(drag_end_cb), self);

  GdkRGBA background_color;
  // Transparent, so the rounded corners of WindowCorners show the desktop.
  gdk_rgba_parse(&background_color, "rgba(0,0,0,0)");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  desktop_multi_window_plugin_set_window_created_callback(
      panel_window_created_cb);
  g_signal_add_emission_hook(g_signal_lookup("realize", GTK_TYPE_WIDGET), 0,
                             release_gl_before_realize, nullptr, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Il rename dell'app id (com.example.brainiac_plus -> APPLICATION_ID, vedi
// linux/CMakeLists.txt) sposta anche la cartella dati XDG che path_provider
// deriva dall'id: senza questa migrazione, impostazioni e chat esistenti
// resterebbero orfane nella vecchia cartella. Gira in startup(), prima che
// il motore Flutter parta (quindi prima di qualunque lettura Dart), ed e'
// idempotente: dal secondo avvio la vecchia cartella non esiste piu'.
// g_rename e' atomico sulla stessa partizione; se fallisce si avvisa e si
// continua (l'app parte con dati vuoti ma quelli vecchi restano sul disco,
// mai cancellati).
static void migrate_legacy_data_dir() {
  const gchar* data_home = g_get_user_data_dir();
  g_autofree gchar* legacy_dir =
      g_build_filename(data_home, "com.example.brainiac_plus", nullptr);
  g_autofree gchar* current_dir =
      g_build_filename(data_home, APPLICATION_ID, nullptr);
  if (!g_file_test(legacy_dir, G_FILE_TEST_IS_DIR)) return;
  if (g_file_test(current_dir, G_FILE_TEST_EXISTS)) {
    // Entrambe esistono (es. un vecchio build rilanciato dopo la
    // migrazione): non si fondono dati alla cieca, si tiene la corrente.
    g_warning("Both %s and %s exist; keeping the current one untouched",
              legacy_dir, current_dir);
    return;
  }
  if (g_rename(legacy_dir, current_dir) != 0) {
    g_warning("Could not migrate app data from %s to %s: %s", legacy_dir,
              current_dir, g_strerror(errno));
  }
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  migrate_legacy_data_dir();

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->window_channel);
  g_clear_object(&self->chrome_channel);
  g_clear_object(&self->files_channel);
  g_clear_pointer(&self->drag_uri, g_free);
  if (self->press_hook_id != 0) {
    g_signal_remove_emission_hook(
        g_signal_lookup("button-press-event", GTK_TYPE_WIDGET),
        self->press_hook_id);
    self->press_hook_id = 0;
  }
  g_clear_pointer(&self->last_press, gdk_event_free);
  g_clear_object(&self->indicator);
  g_clear_pointer(&self->control_center, control_center_free);
  g_clear_pointer(&self->browser_logins, browser_logins_free);
  g_clear_pointer(&self->network_state, network_state_free);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID,
                                     nullptr));
}
