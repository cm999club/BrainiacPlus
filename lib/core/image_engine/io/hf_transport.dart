import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../hf_hub.dart';

// The `dart:io` transport of `HfHubClient` (spec
// 2026-11-23-image-engine-deck, §16), with `HfFileDownloader`'s settings:
// no redirect followed (a 3xx comes back as it is), `User-Agent:
// BrainiacPlus`, `Accept-Encoding: identity`, no cookie, no credentials, a
// body read only for a 200 and only up to `HfHubClient.maxBodyBytes`. It
// judges no host: which site it may ask is `HfHubClient`'s rule.

/// What the transport says it is.
const hfUserAgent = 'BrainiacPlus';

/// One GET of [url], within [timeout] from the connection to the end of
/// the body. Throws [HubBodyTooLarge] for a body over the cap, and
/// whatever `dart:io` throws when the server does not answer.
Future<HubReply> hfGet(Uri url, Duration timeout) =>
    _send('GET', url, null, timeout);

/// One POST of [form] to [url], url-encoded, one field per pair in their
/// order; otherwise as [hfGet].
Future<HubReply> hfPostForm(
  Uri url,
  List<(String, String)> form,
  Duration timeout,
) => _send('POST', url, form, timeout);

Future<HubReply> _send(
  String method,
  Uri url,
  List<(String, String)>? form,
  Duration timeout,
) async {
  final client = HttpClient()
    ..autoUncompress = false
    ..userAgent = hfUserAgent
    ..connectionTimeout = timeout;
  try {
    return await _exchange(client, method, url, form).timeout(timeout);
  } finally {
    // Whatever was not read goes with the connection.
    client.close(force: true);
  }
}

Future<HubReply> _exchange(
  HttpClient client,
  String method,
  Uri url,
  List<(String, String)>? form,
) async {
  final request = await client.openUrl(method, url);
  request.followRedirects = false;
  request.persistentConnection = false;
  request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
  if (form != null) {
    final bytes = utf8.encode(
      form
          .map(
            (pair) =>
                '${Uri.encodeQueryComponent(pair.$1)}='
                '${Uri.encodeQueryComponent(pair.$2)}',
          )
          .join('&'),
    );
    request.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
      charset: 'utf-8',
    );
    request.contentLength = bytes.length;
    request.add(bytes);
  }
  final response = await request.close();
  final location = response.headers.value(HttpHeaders.locationHeader);
  if (response.statusCode != 200) {
    return (status: response.statusCode, body: '', location: location);
  }
  if (response.contentLength > HfHubClient.maxBodyBytes) {
    throw const HubBodyTooLarge();
  }
  final body = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (body.length + chunk.length > HfHubClient.maxBodyBytes) {
      throw const HubBodyTooLarge();
    }
    body.add(chunk);
  }
  return (
    status: 200,
    body: utf8.decode(body.takeBytes(), allowMalformed: true),
    location: location,
  );
}
