#ifndef RUNNER_CONTROL_CENTER_H_
#define RUNNER_CONTROL_CENTER_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>
#include <libayatana-appindicator/app-indicator.h>

// The «Centro di controllo»: the small window the tray opens, with the
// machine's vitals, the agents at work and the quick actions.
//
// A tray menu on GNOME is drawn by the shell from a list of labels: it can
// hold text and nothing else. The gauges live in a window of their own
// instead — a second Flutter engine started with the same arguments as a
// detached panel (`multi_window`, `{"panel":"control"}`), so lib/main.dart
// boots only that panel in it.
//
// The two engines share nothing. They talk over `brainiac/control_center`,
// one channel per engine, and this file is the wire between them: what one
// side invokes and the runner does not handle itself arrives on the other
// side with the same name and arguments.
typedef struct _ControlCenter ControlCenter;

// [main_window] is the app's window («Apri BrainiacPlus» presents it),
// [main_messenger] the messenger of its engine.
ControlCenter* control_center_new(GtkApplication* application,
                                  GtkWindow* main_window,
                                  FlBinaryMessenger* main_messenger);

// The tray's rows: the app sends their words (its language, the live
// lines) with the `tray` method. Call once, before the first `tray`.
void control_center_set_tray_items(ControlCenter* self, GtkWidget* open_item,
                                   GtkWidget* show_item, GtkWidget* quit_item,
                                   GtkWidget** status_items,
                                   guint n_status_items);

// The tray icon: hidden while the GNOME Shell extension draws its own
// with a status from the app (shell_panel.h), back when the extension
// leaves.
void control_center_set_indicator(ControlCenter* self,
                                  AppIndicator* indicator);

// Opens the window (the first time it starts the engine and shows at its
// first frame), or brings it back.
void control_center_show(ControlCenter* self);

void control_center_free(ControlCenter* self);

#endif  // RUNNER_CONTROL_CENTER_H_
