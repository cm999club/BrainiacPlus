import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'readable_page.dart';

/// One HTTP response as text.
class HttpTextResponse {
  final int status;
  final String? contentType;
  final String body;

  /// Where the body came from after redirects; null when none were followed.
  final Uri? finalUrl;

  const HttpTextResponse({
    required this.status,
    required this.contentType,
    required this.body,
    this.finalUrl,
  });
}

typedef HttpTextGet = Future<HttpTextResponse> Function(Uri url);

/// Bodies past this are cut: a readable page never needs more, and a
/// multi-megabyte download would only stall the run.
const _maxBytes = 2 * 1024 * 1024;

/// Some sites refuse an unknown agent; this one says who we are.
const webUserAgent = 'Mozilla/5.0 (X11; Linux x86_64) BrainiacPlus/1.0';

/// How long one page may take, connect to last byte. A server that sends its
/// headers and then goes quiet would otherwise hold a research for ever: the
/// socket stays open, so nothing else ends the read.
const webFetchTimeout = Duration(seconds: 30);

/// GET [url] following redirects, decoded by the declared charset (UTF-8
/// with malformed bytes tolerated when none is declared). The whole exchange
/// (connecting, the headers, the body) has [timeout] to finish; past it the
/// request is aborted and a [TimeoutException] is thrown.
Future<HttpTextResponse> httpTextGet(
  Uri url, {
  Duration timeout = webFetchTimeout,
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..userAgent = webUserAgent;
  var timedOut = false;
  // Closing the client by force tears down the socket under whatever await
  // is waiting on it, which is what makes a stalled read end at all.
  final deadline = Timer(timeout, () {
    timedOut = true;
    client.close(force: true);
  });
  TimeoutException expired() => TimeoutException(
    'La pagina non ha finito di rispondere in ${timeout.inSeconds} s',
    timeout,
  );
  try {
    final req = await client.getUrl(url);
    req.headers.set(
      HttpHeaders.acceptHeader,
      'text/html,application/xhtml+xml,application/json,text/plain;q=0.9,*/*;q=0.5',
    );
    final resp = await req.close();
    final bytes = <int>[];
    await for (final chunk in resp) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBytes) break;
    }
    // A forced close can end the stream quietly: a cut body is not a page.
    if (timedOut) throw expired();
    final charset = resp.headers.contentType?.charset?.toLowerCase();
    final body = (charset == 'iso-8859-1' || charset == 'latin1')
        ? latin1.decode(bytes)
        : utf8.decode(bytes, allowMalformed: true);
    // Each redirect's location may be relative to the hop before it.
    var finalUrl = url;
    for (final hop in resp.redirects) {
      finalUrl = finalUrl.resolveUri(hop.location);
    }
    return HttpTextResponse(
      status: resp.statusCode,
      contentType: resp.headers.contentType?.mimeType,
      body: body,
      finalUrl: resp.redirects.isEmpty ? null : finalUrl,
    );
  } catch (_) {
    // The abort surfaces as whatever the socket made of it; say what it was.
    if (timedOut) throw expired();
    rethrow;
  } finally {
    deadline.cancel();
    client.close(force: true);
  }
}

/// Fetches [url] and reduces it to a [ReadablePage]. A non-2xx status is an
/// error, not a page: the model used to read error pages as content.
Future<ReadablePage> fetchReadable(String url, {HttpTextGet? get}) async {
  final uri = Uri.parse(url);
  final resp = await (get ?? httpTextGet)(uri);
  if (resp.status < 200 || resp.status >= 300) {
    throw HttpException('HTTP ${resp.status}', uri: uri);
  }
  return readablePage(
    resp.body,
    url: resp.finalUrl ?? uri,
    contentType: resp.contentType,
  );
}
