#include "shell_panel.h"

#include <cstring>

// The same names as in linux/gnome-extension/…/extension.js; kept together
// by test/linux/runner_shell_panel_test.dart.
static const gchar kShellPanelBusName[] = "com.cm999club.brainiac_plus.Panel";
static const gchar kShellBusName[] = "org.gnome.Shell";
static const gchar kStatusAction[] = "panel-status";
static const gchar kActionAction[] = "panel-action";
static const gchar kShowAction[] = "panel-show";
static const gchar kCoreAction[] = "core-state";

// The extension's hands (linux/gnome-extension/…/hands.js).
static const gchar kHandsPath[] = "/com/cm999club/brainiac_plus/Hands";
static const gchar kHandsInterface[] = "com.cm999club.BrainiacPlus.Hands";
static const gchar kHandsMethod[] = "Do";

// A long `type` or a `look` of a big window still answers well within this.
static const gint kHandsTimeoutMs = 20000;
static const gsize kMaxHandsBytes = 64 * 1024;
static const gsize kMaxCoreBytes = 64 * 1024;

// A status is a few kilobytes; an action a few hundred bytes. Anything
// larger is not ours.
static const gsize kMaxStatusBytes = 256 * 1024;
static const gsize kMaxActionBytes = 16 * 1024;

struct _ShellPanel {
  GApplication* application;
  ShellPanelHooks hooks;
  GSimpleAction* status;
  GSimpleAction* core;
  guint watch_id;
  guint shell_watch_id;
  gboolean hosted;

  // Who owns the extension's name and who is the shell, by unique name.
  gchar* panel_owner;
  gchar* shell_owner;
};

static void action_cb(GSimpleAction* action, GVariant* parameter,
                      gpointer user_data) {
  ShellPanel* self = static_cast<ShellPanel*>(user_data);
  if (parameter == nullptr ||
      !g_variant_is_of_type(parameter, G_VARIANT_TYPE_STRING)) {
    return;
  }
  gsize length = 0;
  const gchar* json = g_variant_get_string(parameter, &length);
  if (length == 0 || length > kMaxActionBytes) return;
  if (self->hooks.action != nullptr) {
    self->hooks.action(json, self->hooks.user_data);
  }
}

static void show_cb(GSimpleAction* action, GVariant* parameter,
                    gpointer user_data) {
  ShellPanel* self = static_cast<ShellPanel*>(user_data);
  if (self->hooks.show_main != nullptr) {
    self->hooks.show_main(self->hooks.user_data);
  }
}

static void set_hosted(ShellPanel* self, gboolean hosted) {
  if (self->hosted == hosted) return;
  self->hosted = hosted;
  if (self->hooks.host_changed != nullptr) {
    self->hooks.host_changed(hosted, self->hooks.user_data);
  }
}

static void name_appeared_cb(GDBusConnection* connection, const gchar* name,
                             const gchar* name_owner, gpointer user_data) {
  ShellPanel* self = static_cast<ShellPanel*>(user_data);
  g_free(self->panel_owner);
  self->panel_owner = g_strdup(name_owner);
  set_hosted(self, TRUE);
}

static void name_vanished_cb(GDBusConnection* connection, const gchar* name,
                             gpointer user_data) {
  ShellPanel* self = static_cast<ShellPanel*>(user_data);
  g_clear_pointer(&self->panel_owner, g_free);
  set_hosted(self, FALSE);
}

static void shell_appeared_cb(GDBusConnection* connection, const gchar* name,
                              const gchar* name_owner, gpointer user_data) {
  ShellPanel* self = static_cast<ShellPanel*>(user_data);
  g_free(self->shell_owner);
  self->shell_owner = g_strdup(name_owner);
}

static void shell_vanished_cb(GDBusConnection* connection, const gchar* name,
                              gpointer user_data) {
  ShellPanel* self = static_cast<ShellPanel*>(user_data);
  g_clear_pointer(&self->shell_owner, g_free);
}

ShellPanel* shell_panel_new(GApplication* application,
                            const ShellPanelHooks* hooks) {
  ShellPanel* self = g_new0(ShellPanel, 1);
  self->application = application;
  self->hooks = *hooks;

  // A stateful action nobody can set from outside: no change-state handler
  // means a request to change it is ignored.
  self->status = g_simple_action_new_stateful(kStatusAction, nullptr,
                                              g_variant_new_string(""));
  g_simple_action_set_enabled(self->status, TRUE);
  g_action_map_add_action(G_ACTION_MAP(application), G_ACTION(self->status));

  self->core = g_simple_action_new_stateful(kCoreAction, nullptr,
                                            g_variant_new_string(""));
  g_simple_action_set_enabled(self->core, TRUE);
  g_action_map_add_action(G_ACTION_MAP(application), G_ACTION(self->core));

  g_autoptr(GSimpleAction) act =
      g_simple_action_new(kActionAction, G_VARIANT_TYPE_STRING);
  g_signal_connect(act, "activate", G_CALLBACK(action_cb), self);
  g_action_map_add_action(G_ACTION_MAP(application), G_ACTION(act));

  g_autoptr(GSimpleAction) show = g_simple_action_new(kShowAction, nullptr);
  g_signal_connect(show, "activate", G_CALLBACK(show_cb), self);
  g_action_map_add_action(G_ACTION_MAP(application), G_ACTION(show));

  self->watch_id = g_bus_watch_name(
      G_BUS_TYPE_SESSION, kShellPanelBusName, G_BUS_NAME_WATCHER_FLAGS_NONE,
      name_appeared_cb, name_vanished_cb, self, nullptr);
  self->shell_watch_id = g_bus_watch_name(
      G_BUS_TYPE_SESSION, kShellBusName, G_BUS_NAME_WATCHER_FLAGS_NONE,
      shell_appeared_cb, shell_vanished_cb, self, nullptr);
  return self;
}

void shell_panel_set_status(ShellPanel* self, const gchar* json) {
  if (self == nullptr || json == nullptr) return;
  if (std::strlen(json) > kMaxStatusBytes) return;
  g_simple_action_set_state(self->status, g_variant_new_string(json));
}

void shell_panel_set_core(ShellPanel* self, const gchar* json) {
  if (self == nullptr || json == nullptr) return;
  if (std::strlen(json) > kMaxCoreBytes) return;
  g_simple_action_set_state(self->core, g_variant_new_string(json));
}

typedef struct {
  ShellPanelHandsDone done;
  gpointer user_data;
} HandsCall;

static void hands_reply_cb(GObject* source, GAsyncResult* result,
                           gpointer user_data) {
  HandsCall* call = static_cast<HandsCall*>(user_data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(source), result, &error);
  if (reply == nullptr) {
    const gboolean absent =
        g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_SERVICE_UNKNOWN) ||
        g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_NAME_HAS_NO_OWNER) ||
        g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_OBJECT) ||
        g_error_matches(error, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_METHOD);
    call->done(nullptr, absent ? "absent" : "failed",
               error != nullptr ? error->message : "", call->user_data);
  } else {
    const gchar* answer = nullptr;
    g_variant_get(reply, "(&s)", &answer);
    call->done(answer, nullptr, nullptr, call->user_data);
  }
  g_free(call);
}

static void call_hands(ShellPanel* self, const gchar* to,
                       const gchar* request, ShellPanelHandsDone done,
                       gpointer user_data) {
  GDBusConnection* connection =
      self != nullptr
          ? g_application_get_dbus_connection(self->application)
          : nullptr;
  if (connection == nullptr || !self->hosted) {
    done(nullptr, "absent", "", user_data);
    return;
  }
  if (request == nullptr || std::strlen(request) > kMaxHandsBytes) {
    done(nullptr, "failed", "request too large", user_data);
    return;
  }
  HandsCall* call = g_new0(HandsCall, 1);
  call->done = done;
  call->user_data = user_data;
  g_dbus_connection_call(connection, to, kHandsPath,
                         kHandsInterface, kHandsMethod,
                         g_variant_new("(s)", request), G_VARIANT_TYPE("(s)"),
                         G_DBUS_CALL_FLAGS_NONE, kHandsTimeoutMs, nullptr,
                         hands_reply_cb, call);
}

void shell_panel_call_hands(ShellPanel* self, const gchar* request,
                            ShellPanelHandsDone done, gpointer user_data) {
  call_hands(self, kShellPanelBusName, request, done, user_data);
}

void shell_panel_call_shell(ShellPanel* self, const gchar* request,
                            ShellPanelHandsDone done, gpointer user_data) {
  if (self == nullptr || self->shell_owner == nullptr ||
      g_strcmp0(self->panel_owner, self->shell_owner) != 0) {
    done(nullptr, "absent", "", user_data);
    return;
  }
  call_hands(self, self->shell_owner, request, done, user_data);
}

gboolean shell_panel_hosted(ShellPanel* self) {
  return self != nullptr && self->hosted;
}

void shell_panel_free(ShellPanel* self) {
  if (self == nullptr) return;
  if (self->watch_id != 0) g_bus_unwatch_name(self->watch_id);
  if (self->shell_watch_id != 0) g_bus_unwatch_name(self->shell_watch_id);
  g_free(self->panel_owner);
  g_free(self->shell_owner);
  g_action_map_remove_action(G_ACTION_MAP(self->application), kStatusAction);
  g_action_map_remove_action(G_ACTION_MAP(self->application), kActionAction);
  g_action_map_remove_action(G_ACTION_MAP(self->application), kShowAction);
  g_action_map_remove_action(G_ACTION_MAP(self->application), kCoreAction);
  g_clear_object(&self->status);
  g_clear_object(&self->core);
  g_free(self);
}
