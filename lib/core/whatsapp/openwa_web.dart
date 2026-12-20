import 'openwa_client.dart';

/// WhatsApp shown through OpenWA's own web dashboard (its «Chats» page),
/// in a webview inside the app (user, 2026-12-14: inside the app, not in a
/// window beside it).
///
/// The view goes only to the personal OpenWA ([kWhatsappBaseUrl]): any
/// other address, a link in a message too, stays out (`openWaWebAllows`).
/// Nothing is sent by the app: what leaves is what the person types there.

/// The page of the dashboard with the chats.
Uri openWaChatsUrl([Uri? base]) =>
    (base ?? kWhatsappBaseUrl).replace(path: '/chats');

/// Whether the WhatsApp view may go to [url]: only http on the personal
/// OpenWA's host and port (and the blank page a window starts from).
bool openWaWebAllows(String url, [Uri? base]) {
  final b = base ?? kWhatsappBaseUrl;
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return false;
  if (uri.scheme == 'about') return uri.path == 'blank';
  return uri.scheme == b.scheme && uri.host == b.host && uri.port == b.port;
}

/// The dashboard's own sign-in, done for the person: OpenWA trades an API
/// key in `X-API-Key` for an HttpOnly cookie (`POST /api/auth/session`,
/// with the dashboard's CSRF header), then the page goes to the chats. A
/// cookie still valid is kept.
///
/// The body of an async function: the key arrives as its argument
/// `apiKey` (`callAsyncJavaScript`), never written into the source. It is
/// the key limited to the personal session, never on screen.
const kOpenWaSignInBody = r"""
const h = {'X-Requested-With': 'OpenWA-Dashboard'};
const now = await fetch('/api/auth/session', {credentials: 'include', headers: h});
if (!now.ok) {
  const r = await fetch('/api/auth/session', {
    method: 'POST',
    credentials: 'include',
    headers: Object.assign({'X-API-Key': apiKey}, h),
  });
  if (!r.ok) return 'accesso rifiutato: HTTP ' + r.status;
}
if (location.pathname !== '/chats') location.replace('/chats');
return 'ok';
""";
