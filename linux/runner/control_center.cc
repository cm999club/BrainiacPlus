#include "control_center.h"

#include <cstring>

#include "shell_panel.h"

// The window's size, in logical pixels: the card (420 x 680) plus the
// margin around it where its glow is drawn. Same numbers as
// kControlCenterWindowSize in
// lib/features/dashboard/control_center/control_center_wire.dart.
static const gint kWindowWidth = 452;
static const gint kWindowHeight = 712;

// Distance from the edges of the screen's work area.
static const gint kScreenGap = 6;

// A focus-out this soon after the window was presented is the window
// manager settling, not the user clicking elsewhere.
static const gint64 kFocusGraceMicros = 400 * 1000;

#define TRAY_STATUS_ITEMS 3

struct _ControlCenter {
  GtkApplication* application;
  GtkWindow* main_window;
  FlMethodChannel* main_channel;

  GtkWindow* window;
  FlMethodChannel* panel_channel;
  // The engine drew its first frame: the window can be shown.
  gboolean ready;
  // «show» arrived before the first frame.
  gboolean show_when_ready;
  gint64 presented_at;

  GtkWidget* open_item;
  GtkWidget* show_item;
  GtkWidget* quit_item;
  GtkWidget* status_items[TRAY_STATUS_ITEMS];

  // The GNOME Shell extension's side (shell_panel.h), and the tray icon
  // that steps aside while the extension draws its own.
  ShellPanel* shell_panel;
  AppIndicator* indicator;

  // `brainiac/hands`: the app's requests for the extension's hands.
  FlMethodChannel* hands_channel;
};

static void notify(FlMethodChannel* channel, const gchar* method) {
  if (channel == nullptr) return;
  fl_method_channel_invoke_method(channel, method, nullptr, nullptr, nullptr,
                                  nullptr);
}

// Where the window goes: by the edge of the screen the pointer is nearest
// to (the tray icon was just clicked, so that is where the panel is), under
// the pointer's column. On Wayland a window cannot place itself and the
// compositor ignores the move: it lands where the compositor puts it.
static void place(ControlCenter* self) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(self->window));
  GdkSeat* seat = gdk_display_get_default_seat(display);
  GdkDevice* pointer = seat != nullptr ? gdk_seat_get_pointer(seat) : nullptr;
  gint px = 0;
  gint py = 0;
  GdkMonitor* monitor = nullptr;
  if (pointer != nullptr) {
    gdk_device_get_position(pointer, nullptr, &px, &py);
    monitor = gdk_display_get_monitor_at_point(display, px, py);
  }
  if (monitor == nullptr) monitor = gdk_display_get_primary_monitor(display);
  if (monitor == nullptr) monitor = gdk_display_get_monitor(display, 0);
  if (monitor == nullptr) return;

  GdkRectangle area;
  gdk_monitor_get_workarea(monitor, &area);
  const gint width = MIN(kWindowWidth, area.width - 2 * kScreenGap);
  const gint height = MIN(kWindowHeight, area.height - 2 * kScreenGap);
  gtk_widget_set_size_request(GTK_WIDGET(self->window), width, height);

  const gint min_x = area.x + kScreenGap;
  const gint max_x = area.x + area.width - width - kScreenGap;
  gint x = px - width / 2;
  if (x > max_x) x = max_x;
  if (x < min_x) x = min_x;
  const gboolean at_bottom = py > area.y + area.height / 2;
  const gint y = at_bottom ? area.y + area.height - height - kScreenGap
                           : area.y + kScreenGap;
  gtk_window_move(self->window, x, y);
}

static void present(ControlCenter* self) {
  place(self);
  gtk_window_present(self->window);
  self->presented_at = g_get_monotonic_time();
  // The panel mounts its content again, and the app starts sending what it
  // knows (agents, engine, phones).
  notify(self->panel_channel, "shown");
  notify(self->main_channel, "opened");
}

static void hide(ControlCenter* self) {
  self->show_when_ready = FALSE;
  if (self->window == nullptr ||
      !gtk_widget_get_visible(GTK_WIDGET(self->window))) {
    return;
  }
  gtk_widget_hide(GTK_WIDGET(self->window));
  // Hidden, the panel stops reading the machine and the app stops sending.
  notify(self->panel_channel, "closed");
  notify(self->main_channel, "closed");
}

// The window is never destroyed: taking a Flutter view down with its
// window crashed the whole app (see panel_window_delete_event_cb in
// my_application.cc). Closing hides it.
static gboolean delete_event_cb(GtkWidget* widget, GdkEvent* event,
                                gpointer user_data) {
  hide(static_cast<ControlCenter*>(user_data));
  return TRUE;
}

// A click anywhere else closes it, as a menu would.
static gboolean focus_out_cb(GtkWidget* widget, GdkEventFocus* event,
                             gpointer user_data) {
  ControlCenter* self = static_cast<ControlCenter*>(user_data);
  if (g_get_monotonic_time() - self->presented_at >= kFocusGraceMicros) {
    hide(self);
  }
  return FALSE;
}

static void first_frame_cb(ControlCenter* self, FlView* view) {
  self->ready = TRUE;
  if (self->show_when_ready) {
    self->show_when_ready = FALSE;
    present(self);
  }
}

static void set_label(GtkWidget* item, FlValue* args, const gchar* key) {
  if (item == nullptr) return;
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return;
  }
  gtk_menu_item_set_label(GTK_MENU_ITEM(item), fl_value_get_string(value));
}

// `tray`: the words of the menu in the app's language, and the live lines
// («CPU 12 % · RAM 41 % · GPU 3 %», «2 agenti al lavoro»). A line the app
// does not send is hidden.
static void update_tray(ControlCenter* self, FlValue* args) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) return;
  set_label(self->open_item, args, "open");
  set_label(self->show_item, args, "show");
  set_label(self->quit_item, args, "quit");

  FlValue* lines = fl_value_lookup_string(args, "lines");
  const gboolean has_lines =
      lines != nullptr && fl_value_get_type(lines) == FL_VALUE_TYPE_LIST;
  const size_t count = has_lines ? fl_value_get_length(lines) : 0;
  for (size_t i = 0; i < TRAY_STATUS_ITEMS; i++) {
    GtkWidget* item = self->status_items[i];
    if (item == nullptr) continue;
    FlValue* line = i < count ? fl_value_get_list_value(lines, i) : nullptr;
    if (line != nullptr && fl_value_get_type(line) == FL_VALUE_TYPE_STRING &&
        std::strlen(fl_value_get_string(line)) > 0) {
      gtk_menu_item_set_label(GTK_MENU_ITEM(item), fl_value_get_string(line));
      gtk_widget_show(item);
    } else {
      gtk_widget_hide(item);
    }
  }
}

// «Apri BrainiacPlus», from the extension: what the tray's «Mostra
// finestra» does.
static void show_main(ControlCenter* self) {
  hide(self);
  gtk_window_present(self->main_window);
}

// One icon in the top bar, not two: once the extension is there and has
// a status to draw, the tray icon is passive (hidden); it comes back when
// the extension leaves. Until the app has sent a status (the first-run
// wizard, an engine still starting) the extension shows nothing, and the
// tray icon stays.
static void show_tray_icon(ControlCenter* self, gboolean show) {
  if (self->indicator == nullptr) return;
  app_indicator_set_status(self->indicator, show
                                                ? APP_INDICATOR_STATUS_ACTIVE
                                                : APP_INDICATOR_STATUS_PASSIVE);
}

static void apply_host(ControlCenter* self) {
  const gboolean hosted = shell_panel_hosted(self->shell_panel);
  if (!hosted) {
    shell_panel_set_status(self->shell_panel, "");
    shell_panel_set_core(self->shell_panel, "");
    show_tray_icon(self, TRUE);
  }
  fl_method_channel_invoke_method(self->main_channel, "panelHost",
                                  fl_value_new_bool(hosted), nullptr, nullptr,
                                  nullptr);
}

static void shell_show_main_cb(gpointer user_data) {
  show_main(static_cast<ControlCenter*>(user_data));
}

static void shell_action_cb(const gchar* json, gpointer user_data) {
  ControlCenter* self = static_cast<ControlCenter*>(user_data);
  fl_method_channel_invoke_method(self->main_channel, "panelAction",
                                  fl_value_new_string(json), nullptr, nullptr,
                                  nullptr);
}

static void shell_host_changed_cb(gboolean present, gpointer user_data) {
  apply_host(static_cast<ControlCenter*>(user_data));
}

// One handler for both engines. `show`, `hide`, `showMain`, `tray`,
// `status` and `panelReady` are the runner's; anything else is for the
// other side and crosses as it is.
static void method_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                           gpointer user_data) {
  ControlCenter* self = static_cast<ControlCenter*>(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  const gboolean from_main = channel == self->main_channel;

  if (g_strcmp0(method, "show") == 0) {
    control_center_show(self);
  } else if (g_strcmp0(method, "hide") == 0) {
    hide(self);
  } else if (g_strcmp0(method, "showMain") == 0) {
    hide(self);
    gtk_window_present(self->main_window);
  } else if (g_strcmp0(method, "tray") == 0) {
    if (from_main) update_tray(self, args);
  } else if (g_strcmp0(method, "status") == 0) {
    // Only the app's engine speaks for the app, and only to an extension
    // that is there.
    if (from_main && args != nullptr &&
        fl_value_get_type(args) == FL_VALUE_TYPE_STRING &&
        shell_panel_hosted(self->shell_panel)) {
      shell_panel_set_status(self->shell_panel, fl_value_get_string(args));
      show_tray_icon(self, std::strlen(fl_value_get_string(args)) == 0);
    }
  } else if (g_strcmp0(method, "core") == 0) {
    // The Core on the screen: the app's engine only, as for the status.
    if (from_main && args != nullptr &&
        fl_value_get_type(args) == FL_VALUE_TYPE_STRING &&
        shell_panel_hosted(self->shell_panel)) {
      shell_panel_set_core(self->shell_panel, fl_value_get_string(args));
    }
  } else if (g_strcmp0(method, "panelReady") == 0) {
    // The extension may have been there before the app's engine was.
    if (from_main) apply_host(self);
  } else {
    FlMethodChannel* target =
        from_main ? self->panel_channel : self->main_channel;
    if (target != nullptr) {
      fl_method_channel_invoke_method(target, method, args, nullptr, nullptr,
                                      nullptr);
    }
  }

  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to %s: %s", method, error->message);
  }
}

static void create_window(ControlCenter* self) {
  GtkWindow* window = GTK_WINDOW(gtk_window_new(GTK_WINDOW_TOPLEVEL));
  self->window = window;
  gtk_window_set_application(window, self->application);
  gtk_window_set_title(window, "BrainiacPlus");

  // No frame and an alpha channel: the card Flutter draws has round
  // corners and a glow, and the desktop shows around them.
  GdkScreen* screen = gtk_widget_get_screen(GTK_WIDGET(window));
  GdkVisual* rgba_visual = gdk_screen_get_rgba_visual(screen);
  if (rgba_visual != nullptr) {
    gtk_widget_set_visual(GTK_WIDGET(window), rgba_visual);
  }
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_resizable(window, FALSE);
  gtk_window_set_keep_above(window, TRUE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_skip_pager_hint(window, TRUE);
  gtk_widget_set_size_request(GTK_WIDGET(window), kWindowWidth,
                              kWindowHeight);

  g_signal_connect(window, "delete-event", G_CALLBACK(delete_event_cb), self);
  g_signal_connect(window, "focus-out-event", G_CALLBACK(focus_out_cb), self);

  // The same arguments desktop_multi_window gives a detached panel:
  // lib/main.dart boots only the panel the JSON names.
  g_autoptr(FlDartProject) project = fl_dart_project_new();
  char* arguments[] = {const_cast<char*>("multi_window"),
                       const_cast<char*>("control"),
                       const_cast<char*>("{\"panel\":\"control\"}"), nullptr};
  fl_dart_project_set_dart_entrypoint_arguments(project, arguments);
  fl_dart_project_set_ui_thread_policy(
      project, FL_UI_THREAD_POLICY_RUN_ON_SEPARATE_THREAD);

  FlView* view = fl_view_new(project);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->panel_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "brainiac/control_center", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->panel_channel,
                                            method_call_cb, self, nullptr);

  GdkRGBA background_color;
  gdk_rgba_parse(&background_color, "rgba(0,0,0,0)");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Shown at the first frame, like the main window: never an empty frame.
  // No plugin is registered here: the panel needs none with native code,
  // and desktop_multi_window registered twice would take the main window's
  // place in its own registry.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  // On X11 GDK leaves its own GL context current on this thread after it
  // paints the main window, and the new engine then cannot make its EGL
  // context current (EGL_BAD_ACCESS: the window stays black). GDK takes its
  // context back by itself at the next paint.
  gdk_gl_context_clear_current();
  gtk_widget_realize(GTK_WIDGET(view));
}

static void hands_done_cb(const gchar* answer, const gchar* code,
                          const gchar* message, gpointer user_data) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(user_data);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (answer != nullptr) {
    g_autoptr(FlValue) value = fl_value_new_string(answer);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  } else {
    response = FL_METHOD_RESPONSE(
        fl_method_error_response_new(code, message, nullptr));
  }
  fl_method_call_respond(call, response, nullptr);
}

// `do`, with one JSON request as text: carried to the extension as it is,
// with the app's own bus connection, and its answer carried back. `verdict`
// the same, but only to the desktop's shell itself.
static void hands_call_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                          gpointer user_data) {
  ControlCenter* self = static_cast<ControlCenter*>(user_data);
  FlValue* args = fl_method_call_get_args(method_call);
  const gchar* name = fl_method_call_get_name(method_call);
  const gboolean verdict = g_strcmp0(name, "verdict") == 0;
  if ((!verdict && g_strcmp0(name, "do") != 0) ||
      args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_STRING) {
    g_autoptr(FlMethodResponse) response =
        FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
    fl_method_call_respond(method_call, response, nullptr);
    return;
  }
  (verdict ? shell_panel_call_shell : shell_panel_call_hands)(
      self->shell_panel, fl_value_get_string(args), hands_done_cb,
      g_object_ref(method_call));
}

ControlCenter* control_center_new(GtkApplication* application,
                                  GtkWindow* main_window,
                                  FlBinaryMessenger* main_messenger) {
  ControlCenter* self = g_new0(ControlCenter, 1);
  self->application = application;
  self->main_window = main_window;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->main_channel = fl_method_channel_new(
      main_messenger, "brainiac/control_center", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->main_channel, method_call_cb,
                                            self, nullptr);

  ShellPanelHooks hooks = {shell_show_main_cb, shell_action_cb,
                           shell_host_changed_cb, self};
  self->shell_panel = shell_panel_new(G_APPLICATION(application), &hooks);

  g_autoptr(FlStandardMethodCodec) hands_codec =
      fl_standard_method_codec_new();
  self->hands_channel = fl_method_channel_new(
      main_messenger, "brainiac/hands", FL_METHOD_CODEC(hands_codec));
  fl_method_channel_set_method_call_handler(self->hands_channel,
                                            hands_call_cb, self, nullptr);
  return self;
}

void control_center_set_indicator(ControlCenter* self,
                                  AppIndicator* indicator) {
  self->indicator = indicator;
}

void control_center_set_tray_items(ControlCenter* self, GtkWidget* open_item,
                                   GtkWidget* show_item, GtkWidget* quit_item,
                                   GtkWidget** status_items,
                                   guint n_status_items) {
  self->open_item = open_item;
  self->show_item = show_item;
  self->quit_item = quit_item;
  for (guint i = 0; i < TRAY_STATUS_ITEMS; i++) {
    self->status_items[i] = i < n_status_items ? status_items[i] : nullptr;
  }
}

void control_center_show(ControlCenter* self) {
  if (self->window == nullptr) {
    self->show_when_ready = TRUE;
    create_window(self);
    return;
  }
  if (!self->ready) {
    self->show_when_ready = TRUE;
    return;
  }
  present(self);
}

void control_center_free(ControlCenter* self) {
  if (self == nullptr) return;
  g_clear_pointer(&self->shell_panel, shell_panel_free);
  g_clear_object(&self->main_channel);
  g_clear_object(&self->hands_channel);
  g_clear_object(&self->panel_channel);
  g_free(self);
}
