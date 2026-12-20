#ifndef RUNNER_BROWSER_LOGINS_H_
#define RUNNER_BROWSER_LOGINS_H_

#include <flutter_linux/flutter_linux.h>

// The logins of the BrainiacPlus web window (spec
// 2026-12-06-chrome-logins-design).
//
// The window's cookies are kept on disk, in cookies.sqlite of the app's data
// folder (covered by /dev/null inside `run`), so a login lasts across
// restarts. Chrome's cookies for the sites the person picks come in over
// `brainiac/browser_logins`, still encrypted as Chrome stored them: the
// runner fetches Chrome's key from the keyring, decrypts them and hands them
// to WebKit. Their values never reach Dart, nor the model.
typedef struct _BrowserLogins BrowserLogins;

// Before any web view exists: the default WebKit context keeps its cookies
// in [data_dir]/cookies.sqlite.
void browser_logins_keep_cookies(const gchar* data_dir);

BrowserLogins* browser_logins_new(FlBinaryMessenger* messenger);

void browser_logins_free(BrowserLogins* self);

#endif  // RUNNER_BROWSER_LOGINS_H_
