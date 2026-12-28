#include "network_state.h"

#include <gio/gio.h>

namespace {

constexpr char kNmName[] = "org.freedesktop.NetworkManager";
constexpr char kNmPath[] = "/org/freedesktop/NetworkManager";

// How often NetworkManager is asked to check again, window on screen.
constexpr guint kCheckSeconds = 20;

}  // namespace

struct _NetworkState {
  FlMethodChannel* channel;
  GtkWindow* window;
  GNetworkMonitor* monitor;
  gulong monitor_handler;
  GDBusConnection* bus;
  GCancellable* cancellable;
  guint timer;
  // NetworkManager is there and its connectivity check is on.
  gboolean verified;
  // The last state Dart was told; null before `start`.
  const gchar* told;
};

static const gchar* current_state(NetworkState* self) {
  if (!g_network_monitor_get_network_available(self->monitor)) {
    return "offline";
  }
  switch (g_network_monitor_get_connectivity(self->monitor)) {
    case G_NETWORK_CONNECTIVITY_LOCAL:
      return "offline";
    case G_NETWORK_CONNECTIVITY_LIMITED:
    case G_NETWORK_CONNECTIVITY_PORTAL:
      return "limited";
    case G_NETWORK_CONNECTIVITY_FULL:
      break;
  }
  return self->verified ? "online" : "connected";
}

static void tell_if_changed(NetworkState* self) {
  if (self->told == nullptr) return;
  const gchar* state = current_state(self);
  if (g_strcmp0(state, self->told) == 0) return;
  self->told = state;
  g_autoptr(FlValue) value = fl_value_new_string(state);
  fl_method_channel_invoke_method(self->channel, "changed", value, nullptr,
                                  nullptr, nullptr);
}

static void check_enabled_cb(GObject* source, GAsyncResult* result,
                             gpointer user_data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(source), result, &error);
  // Cancelled: [user_data] is already gone.
  if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) return;
  auto* self = static_cast<NetworkState*>(user_data);
  gboolean enabled = FALSE;
  if (reply != nullptr) {
    g_autoptr(GVariant) value = nullptr;
    g_variant_get(reply, "(v)", &value);
    if (g_variant_is_of_type(value, G_VARIANT_TYPE_BOOLEAN)) {
      enabled = g_variant_get_boolean(value);
    }
  }
  self->verified = enabled;
  tell_if_changed(self);
  if (!enabled) return;
  // No answer awaited: a new state arrives through the monitor.
  g_dbus_connection_call(self->bus, kNmName, kNmPath, kNmName,
                         "CheckConnectivity", nullptr, nullptr,
                         G_DBUS_CALL_FLAGS_NO_AUTO_START, -1, nullptr, nullptr,
                         nullptr);
}

static void check_now(NetworkState* self) {
  if (self->bus == nullptr) return;
  g_dbus_connection_call(
      self->bus, kNmName, kNmPath, "org.freedesktop.DBus.Properties", "Get",
      g_variant_new("(ss)", kNmName, "ConnectivityCheckEnabled"),
      G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NO_AUTO_START, -1,
      self->cancellable, check_enabled_cb, self);
}

static gboolean timer_cb(gpointer user_data) {
  auto* self = static_cast<NetworkState*>(user_data);
  // Hidden in the tray or minimized: nobody is looking at the dot.
  GdkWindow* window = gtk_widget_get_window(GTK_WIDGET(self->window));
  if (window != nullptr && gtk_widget_get_visible(GTK_WIDGET(self->window)) &&
      (gdk_window_get_state(window) & GDK_WINDOW_STATE_ICONIFIED) == 0) {
    check_now(self);
  }
  return G_SOURCE_CONTINUE;
}

static void bus_cb(GObject* source, GAsyncResult* result, gpointer user_data) {
  g_autoptr(GError) error = nullptr;
  GDBusConnection* bus = g_bus_get_finish(result, &error);
  if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) return;
  auto* self = static_cast<NetworkState*>(user_data);
  // No system bus: the routes alone, and «connected» is all there is to say.
  if (bus == nullptr) return;
  self->bus = bus;
  check_now(self);
  self->timer = g_timeout_add_seconds(kCheckSeconds, timer_cb, self);
}

static void monitor_changed_cb(NetworkState* self) { tell_if_changed(self); }

static void start(NetworkState* self) {
  if (self->monitor_handler != 0) return;
  // Every change of the monitor, connectivity included, ends in this signal
  // or in the property's.
  self->monitor_handler = g_signal_connect_swapped(
      self->monitor, "notify", G_CALLBACK(monitor_changed_cb), self);
  g_bus_get(G_BUS_TYPE_SYSTEM, self->cancellable, bus_cb, self);
}

static void method_call_cb(FlMethodChannel* channel, FlMethodCall* call,
                           gpointer user_data) {
  auto* self = static_cast<NetworkState*>(user_data);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(fl_method_call_get_name(call), "start") == 0) {
    start(self);
    self->told = current_state(self);
    g_autoptr(FlValue) value = fl_value_new_string(self->told);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(call, response, nullptr);
}

NetworkState* network_state_new(FlBinaryMessenger* messenger,
                                GtkWindow* window) {
  auto* self = g_new0(NetworkState, 1);
  self->window = window;
  self->monitor = g_network_monitor_get_default();
  self->cancellable = g_cancellable_new();
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(messenger, "brainiac/network_state",
                                        FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, method_call_cb,
                                            self, nullptr);
  return self;
}

void network_state_free(NetworkState* self) {
  g_cancellable_cancel(self->cancellable);
  g_clear_object(&self->cancellable);
  if (self->timer != 0) g_source_remove(self->timer);
  if (self->monitor_handler != 0) {
    g_signal_handler_disconnect(self->monitor, self->monitor_handler);
  }
  g_clear_object(&self->bus);
  g_clear_object(&self->channel);
  g_free(self);
}
