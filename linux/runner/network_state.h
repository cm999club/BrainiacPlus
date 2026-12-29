#ifndef RUNNER_NETWORK_STATE_H_
#define RUNNER_NETWORK_STATE_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Whether the internet works, as the system knows it, for the dot on the
// chat's browser button (lib/core/network/internet_status.dart).
//
// GLib's network monitor follows NetworkManager, or the routes where there is
// no NetworkManager. A router that lost its line leaves the computer
// «connected»: only NetworkManager's own connectivity check sees that, and by
// itself it runs every five minutes. While the window is on screen the runner
// asks NetworkManager to repeat it; the app itself never contacts a server.
//
// `brainiac/network_state`, the same contract as the macOS and Windows
// runners: `start` answers the state now, `changed` carries the next ones:
//   online     the system checked, the internet answers
//   connected  there is a network, the system does not check further
//   limited    there is a network, the internet does not answer
//   offline    no network
typedef struct _NetworkState NetworkState;

NetworkState* network_state_new(FlBinaryMessenger* messenger,
                                GtkWindow* window);

void network_state_free(NetworkState* self);

#endif  // RUNNER_NETWORK_STATE_H_
