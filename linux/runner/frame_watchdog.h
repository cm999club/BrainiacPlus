#ifndef RUNNER_FRAME_WATCHDOG_H_
#define RUNNER_FRAME_WATCHDOG_H_

// On X11 GTK draws a frame, then waits for the window manager to say it was
// shown (_NET_WM_FRAME_DRAWN) before it draws the next one. GNOME can lose
// that answer («Frame has assigned frame counter but no frame drawn time»):
// GTK then waits forever, and the window keeps an old picture while the app
// under it still takes the clicks (seen on 2026-12-27, GNOME 50.1).
//
// This watches every top-level window of the process, the ones the plugins
// make included, and lets GTK go on when the answer is late. A window that
// is drawing normally, or not at all, costs nothing. On Wayland it does
// nothing: GTK does not use this protocol there.
//
// Call once, before the first window is shown.
void frame_watchdog_install();

#endif  // RUNNER_FRAME_WATCHDOG_H_
