/// The one way pictures and their pages are downloaded: http(s) to public
/// addresses only, few redirects, a size limit and a deadline.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// What came back.
class WebReply {
  const WebReply({
    required this.status,
    required this.url,
    required this.bytes,
    this.contentType = '',
    this.cut = false,
  });

  final int status;

  /// Where it came from, redirects followed.
  final Uri url;
  final Uint8List bytes;
  final String contentType;

  /// There was more than the limit.
  final bool cut;

  bool get ok => status >= 200 && status < 300;
}

typedef WebImageGet =
    Future<WebReply> Function(
      Uri url, {
      required int maxBytes,
      String accept,
      Duration timeout,
    });

/// An address the app will not open.
class RefusedAddress implements Exception {
  const RefusedAddress(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The formats [prepareImage] opens: a server that can choose sends these.
const kAcceptImages = 'image/jpeg,image/png,image/webp,image/gif;q=0.8';

/// Says who is asking: some sites refuse an unknown agent, and the app never
/// passes itself off as a person's browser.
const kWebImageAgent =
    'BrainiacPlus/2 (+https://github.com/cm999club/BrainiacPlus)';

/// GET [url]. Every hop is checked by [refusePrivate]: a page must not make
/// the app read the router or a service of this computer.
Future<WebReply> webImageGet(
  Uri url, {
  required int maxBytes,
  String accept = kAcceptImages,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..userAgent = kWebImageAgent;
  var late = false;
  final deadline = Timer(timeout, () {
    late = true;
    client.close(force: true);
  });
  try {
    var at = url;
    var waits = 0;
    for (var hop = 0; ; hop++) {
      await refusePrivate(at);
      final request = await client.getUrl(at);
      request
        ..followRedirects = false
        ..headers.set(HttpHeaders.acceptHeader, accept);
      final response = await request.close();
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (const {301, 302, 303, 307, 308}.contains(response.statusCode) &&
          location != null) {
        if (hop >= 5) throw const RefusedAddress('too many redirects');
        await response.listen((_) {}).cancel();
        at = at.resolve(location);
        continue;
      }
      final pause = shortPause(
        response.statusCode,
        response.headers.value(HttpHeaders.retryAfterHeader),
        most: timeout ~/ 2,
      );
      if (pause != null && waits < 3) {
        waits++;
        hop--;
        await response.listen((_) {}).cancel();
        await Future<void>.delayed(pause);
        if (late) throw TimeoutException('no answer in time', timeout);
        continue;
      }
      final bytes = BytesBuilder(copy: false);
      var cut = false;
      await for (final chunk in response) {
        bytes.add(chunk);
        if (bytes.length > maxBytes) {
          cut = true;
          break;
        }
      }
      if (late) throw TimeoutException('no answer in time', timeout);
      return WebReply(
        status: response.statusCode,
        url: at,
        bytes: bytes.takeBytes(),
        contentType: response.headers.contentType?.mimeType ?? '',
        cut: cut,
      );
    }
  } catch (_) {
    if (late) throw TimeoutException('no answer in time', timeout);
    rethrow;
  } finally {
    deadline.cancel();
    client.close(force: true);
  }
}

/// How long a busy server ([status], its `Retry-After`) asks to wait, when it
/// is at most [most]: Wikimedia asks for seconds, Openverse for the next day.
/// Null: do not ask again.
Duration? shortPause(int status, String? retryAfter, {required Duration most}) {
  if (status != 429 && status != 503) return null;
  final seconds = int.tryParse(retryAfter?.trim() ?? '');
  if (seconds == null || seconds < 0) return null;
  final pause = Duration(seconds: seconds < 1 ? 1 : seconds);
  return pause > most ? null : pause;
}

/// Throws [RefusedAddress] unless [url] is http(s) on a public address. A
/// name that does not resolve is left to the connection, which says so
/// better (behind a proxy names are not resolved here at all).
Future<void> refusePrivate(Uri url) async {
  if ((!url.isScheme('http') && !url.isScheme('https')) || url.host.isEmpty) {
    throw const RefusedAddress('only http(s) addresses');
  }
  const why = RefusedAddress('an address of this computer or its network');
  final host = url.host.toLowerCase();
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal')) {
    throw why;
  }
  final literal = InternetAddress.tryParse(host);
  List<InternetAddress> addresses;
  try {
    addresses = literal != null
        ? [literal]
        : await InternetAddress.lookup(host);
  } on SocketException {
    return;
  }
  if (addresses.any(isPrivateAddress)) throw why;
}

/// Loopback, home networks, link-local, carrier NAT, multicast, reserved.
bool isPrivateAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
    return true;
  }
  final b = address.rawAddress;
  if (b.length == 16) {
    // An IPv4 address written as IPv6 is judged as the IPv4 one.
    if (b.take(10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff) {
      return isPrivateAddress(
        InternetAddress.fromRawAddress(Uint8List.fromList(b.sublist(12))),
      );
    }
    return b.every((x) => x == 0) || (b[0] & 0xfe) == 0xfc;
  }
  return b[0] == 0 ||
      b[0] == 10 ||
      b[0] == 127 ||
      (b[0] == 100 && b[1] >= 64 && b[1] < 128) ||
      (b[0] == 169 && b[1] == 254) ||
      (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
      (b[0] == 192 && b[1] == 168) ||
      b[0] >= 224;
}
