#ifndef RUNNER_SHELL_PANEL_H_
#define RUNNER_SHELL_PANEL_H_

#include <gio/gio.h>

// The app's side of the GNOME Shell extension (linux/gnome-extension).
//
// On GNOME a tray icon's left click belongs to the shell, and its menu can
// hold text and nothing else. The extension puts an icon of its own in the
// top bar and draws the drop-down itself; this file is how it reaches the
// app, over the session bus the GtkApplication is already on:
//
//   - `panel-status`  an action whose *state* is the status as JSON text
//                     (what the app sends with `status`): the extension
//                     reads it and is told when it changes;
//   - `panel-action`  «do this» (`{"name": …}` as JSON text), carried to
//                     the app as it is;
//   - `panel-show`    present the app's window;
//   - `core-state`    an action whose state is the frame of the Core on the
//                     screen (spec 2026-12-16-core-companion-design), sent
//                     by the app with `core`.
//
// The other way round, the app calls the extension's hands
// (`com.cm999club.BrainiacPlus.Hands.Do`, on kShellPanelBusName at
// kHandsPath) with the GtkApplication's own connection: the extension
// answers only the owner of the app's bus name.
//
// The extension owns the bus name kShellPanelBusName while it is enabled.
// While the name is there the app's own tray icon steps aside (one icon,
// not two) and the app keeps the status current; when it leaves, the tray
// icon comes back.
typedef struct _ShellPanel ShellPanel;

typedef struct {
  // Present the app's window.
  void (*show_main)(gpointer user_data);
  // An action the panel asked for, as JSON text.
  void (*action)(const gchar* json, gpointer user_data);
  // The extension appeared or left.
  void (*host_changed)(gboolean present, gpointer user_data);
  gpointer user_data;
} ShellPanelHooks;

ShellPanel* shell_panel_new(GApplication* application,
                            const ShellPanelHooks* hooks);

// The status the extension draws. An empty string: nothing to draw yet.
void shell_panel_set_status(ShellPanel* self, const gchar* json);

// The frame of the Core on the screen. An empty string: no Core.
void shell_panel_set_core(ShellPanel* self, const gchar* json);

// Calls the extension's hands with one JSON request; [done] gets the JSON
// answer, or null and an error code ("absent" when the extension is not
// there, "failed" otherwise) and message.
typedef void (*ShellPanelHandsDone)(const gchar* answer, const gchar* code,
                                    const gchar* message, gpointer user_data);
void shell_panel_call_hands(ShellPanel* self, const gchar* request,
                            ShellPanelHandsDone done, gpointer user_data);

// The same call for a `verdict`: which button of an approval the person
// pressed on the Core. It goes only to the process that is the desktop's
// shell (it also owns org.gnome.Shell), by its unique name: any program can
// take the extension's name while the extension is not there. Otherwise
// "absent".
void shell_panel_call_shell(ShellPanel* self, const gchar* request,
                            ShellPanelHandsDone done, gpointer user_data);

// Whether the extension is there now.
gboolean shell_panel_hosted(ShellPanel* self);

void shell_panel_free(ShellPanel* self);

#endif  // RUNNER_SHELL_PANEL_H_
