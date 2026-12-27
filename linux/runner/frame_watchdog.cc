#include "frame_watchdog.h"

#include <gtk/gtk.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#ifdef GDK_WINDOWING_X11

namespace {

constexpr char kDataKey[] = "brainiac-frame-watchdog";

constexpr guint kCheckMs = 500;
// No answer for this long, then one check more to be sure: the window comes
// back within two seconds.
constexpr gint64 kLateUs = G_USEC_PER_SEC;

// On another workspace, or with the screen locked, GNOME answers nobody: the
// window then draws one frame every now and then, and the log says it once.
constexpr gint64 kQuietUs = 60 * G_USEC_PER_SEC;

struct Watch {
  GtkWindow* window;  // Not owned: the watch lives in the window's data.
  GdkFrameClock* clock;
  gulong after_paint_id;
  guint timer_id;
  gint64 last_paint;
  // A paint was asked for to see whether the clock still runs.
  gboolean probing;
  gint64 last_release;
};

// The answer GTK is waiting for, sent by us to our own window. The serial is
// one no frame has, so no frame gets a made-up time.
void send_frame_drawn(GdkWindow* window) {
  GdkDisplay* display = gdk_window_get_display(window);
  const guint64 now = static_cast<guint64>(g_get_monotonic_time());
  XEvent event = {};
  event.xclient.type = ClientMessage;
  event.xclient.window = GDK_WINDOW_XID(window);
  event.xclient.message_type =
      gdk_x11_get_xatom_by_name_for_display(display, "_NET_WM_FRAME_DRAWN");
  event.xclient.format = 32;
  event.xclient.data.l[0] = static_cast<long>(G_MAXUINT32);
  event.xclient.data.l[1] = static_cast<long>(G_MAXUINT32);
  event.xclient.data.l[2] = static_cast<long>(now & G_MAXUINT32);
  event.xclient.data.l[3] = static_cast<long>(now >> 32);
  gdk_x11_display_error_trap_push(display);
  // With no event mask it goes to the client that made the window: us.
  XSendEvent(GDK_DISPLAY_XDISPLAY(display), GDK_WINDOW_XID(window), False,
             NoEventMask, &event);
  XFlush(GDK_DISPLAY_XDISPLAY(display));
  gdk_x11_display_error_trap_pop_ignored(display);
}

void release(Watch* watch, GdkWindow* window) {
  const gint64 now = g_get_monotonic_time();
  if (now - watch->last_release > kQuietUs) {
    const gchar* title = gtk_window_get_title(watch->window);
    g_message("Window \"%s\": no _NET_WM_FRAME_DRAWN for %d ms, drawing on",
              title != nullptr ? title : "",
              static_cast<int>((now - watch->last_paint) / 1000));
  }
  watch->last_release = now;
  watch->probing = FALSE;
  send_frame_drawn(window);
}

gboolean check_cb(gpointer user_data) {
  Watch* watch = static_cast<Watch*>(user_data);
  GdkWindow* window = gtk_widget_get_window(GTK_WIDGET(watch->window));
  // Hidden, GTK stops waiting by itself, and showing it paints again.
  if (window == nullptr || !gdk_window_is_visible(window)) {
    watch->timer_id = 0;
    watch->probing = FALSE;
    return G_SOURCE_REMOVE;
  }
  // Minimized, nobody is looking, and a late answer is normal.
  if ((gdk_window_get_state(window) & GDK_WINDOW_STATE_ICONIFIED) != 0) {
    watch->probing = FALSE;
    return G_SOURCE_CONTINUE;
  }
  if (g_get_monotonic_time() - watch->last_paint < kLateUs) {
    return G_SOURCE_CONTINUE;
  }
  if (!watch->probing) {
    // Idle or stuck? GTK does not say, and the frame's own timings do not
    // either: GNOME can send those and still lose the answer. A clock that
    // runs paints this (nothing, if nothing changed) before the next check.
    watch->probing = TRUE;
    gdk_frame_clock_request_phase(watch->clock, GDK_FRAME_CLOCK_PHASE_PAINT);
    return G_SOURCE_CONTINUE;
  }
  release(watch, window);
  return G_SOURCE_CONTINUE;
}

void after_paint_cb(GdkFrameClock* clock, gpointer user_data) {
  Watch* watch = static_cast<Watch*>(user_data);
  watch->last_paint = g_get_monotonic_time();
  if (watch->probing) {
    watch->probing = FALSE;
    // The clock runs, and a frame already complete here drew nothing: there
    // is no answer to wait for. The next paint starts the timer again.
    GdkFrameTimings* timings = gdk_frame_clock_get_current_timings(clock);
    if (timings != nullptr && gdk_frame_timings_get_complete(timings)) {
      if (watch->timer_id != 0) g_source_remove(watch->timer_id);
      watch->timer_id = 0;
      return;
    }
  }
  if (watch->timer_id == 0) {
    watch->timer_id = g_timeout_add(kCheckMs, check_cb, watch);
  }
}

void watch_free(gpointer data) {
  Watch* watch = static_cast<Watch*>(data);
  if (watch->timer_id != 0) g_source_remove(watch->timer_id);
  g_signal_handler_disconnect(watch->clock, watch->after_paint_id);
  g_object_unref(watch->clock);
  g_free(watch);
}

// A window realized again has another clock: the watch goes with the old one.
void unrealize_cb(GtkWidget* widget, gpointer user_data) {
  g_object_set_data(G_OBJECT(widget), kDataKey, nullptr);
}

gboolean map_hook(GSignalInvocationHint* hint, guint n_params,
                  const GValue* params, gpointer user_data) {
  GtkWidget* widget = GTK_WIDGET(g_value_get_object(&params[0]));
  // Menus and tooltips are GtkWindows too, of the popup kind.
  if (!GTK_IS_WINDOW(widget) ||
      gtk_window_get_window_type(GTK_WINDOW(widget)) != GTK_WINDOW_TOPLEVEL ||
      g_object_get_data(G_OBJECT(widget), kDataKey) != nullptr) {
    return TRUE;
  }
  GdkWindow* window = gtk_widget_get_window(widget);
  GdkFrameClock* clock = gtk_widget_get_frame_clock(widget);
  if (window == nullptr || clock == nullptr || !GDK_IS_X11_WINDOW(window)) {
    return TRUE;
  }
  Watch* watch = g_new0(Watch, 1);
  watch->window = GTK_WINDOW(widget);
  watch->clock = GDK_FRAME_CLOCK(g_object_ref(clock));
  watch->last_release = -kQuietUs;
  watch->after_paint_id = g_signal_connect(clock, "after-paint",
                                           G_CALLBACK(after_paint_cb), watch);
  g_object_set_data_full(G_OBJECT(widget), kDataKey, watch, watch_free);
  g_signal_handlers_disconnect_by_func(
      widget, reinterpret_cast<gpointer>(unrealize_cb), nullptr);
  g_signal_connect(widget, "unrealize", G_CALLBACK(unrealize_cb), nullptr);
  return TRUE;  // keep the hook
}

}  // namespace

void frame_watchdog_install() {
  // The signal exists once its class does.
  g_type_class_unref(g_type_class_ref(GTK_TYPE_WIDGET));
  g_signal_add_emission_hook(g_signal_lookup("map", GTK_TYPE_WIDGET), 0,
                             map_hook, nullptr, nullptr);
}

#else  // GDK_WINDOWING_X11

void frame_watchdog_install() {}

#endif  // GDK_WINDOWING_X11
