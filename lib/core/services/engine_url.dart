/// How an engine's address is read, one way everywhere.
///
/// The chat client asks `<base>/v1/...`, and a server may be saved with or
/// without `/v1` (Personalizzato is often typed `http://host:port/v1`). A
/// probe that added `/v1/models` to the saved address asked `/v1/v1/models`
/// and called a working server off; a work list that compared the saved
/// address with the one a call carries missed the same server written
/// another way. Both read addresses here.
library;

/// The base the chat client asks, by its rules (`OllamaService`): trimmed,
/// `http://` added when there is no scheme, the trailing slashes removed,
/// then a trailing `/v1`, then a trailing `/api`. Empty stays empty.
String engineBaseUrl(String raw) {
  var url = raw.trim();
  if (url.isEmpty) return '';
  if (!url.startsWith('http://') && !url.startsWith('https://')) {
    url = 'http://$url';
  }
  url = url.replaceAll(RegExp(r'/+$'), '');
  // Accept URLs typed with or without an /v1 or /api suffix.
  url = url.replaceAll(RegExp(r'/v1$'), '');
  return url.replaceAll(RegExp(r'/api/?$'), '');
}

/// [engineBaseUrl] with the host lowercased, and `localhost` or `[::1]` read
/// as `127.0.0.1`: one key per server, however it is written. For comparing
/// two addresses, never for asking one.
String engineUrlKey(String raw) {
  final base = engineBaseUrl(raw);
  if (base.isEmpty) return '';
  final Uri uri;
  try {
    uri = Uri.parse(base);
  } on FormatException {
    return base;
  }
  final host = uri.host.toLowerCase();
  final loopback = host == 'localhost' || host == '::1' || host == '[::1]';
  return uri.replace(host: loopback ? '127.0.0.1' : host).toString();
}
