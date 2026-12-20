import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Il relay ha risposto con uno stato HTTP invece di aprire il WebSocket.
///
/// `WebSocket.connect` di dart:io dice solo «not upgraded» e perde il
/// codice; qui serve: 503 = il PC non è collegato, 403 = stanza di un altro
/// computer, 429 = troppi flussi o tetto del giorno.
class RelayHttpStatus implements IOException {
  const RelayHttpStatus(this.statusCode);

  final int statusCode;

  @override
  String toString() => 'RelayHttpStatus($statusCode)';
}

const _guid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

/// Apre un WebSocket verso il relay facendo a mano l'upgrade, per leggere lo
/// stato quando non c'è. Certificati: quelli del sistema, come un sito.
Future<WebSocket> connectRelayWebSocket(
  Uri url, {
  Map<String, String> headers = const {},
  HttpClient? client,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final http = client ?? HttpClient();
  http.connectionTimeout = timeout;
  try {
    final target = url.replace(
      scheme: url.scheme == 'wss'
          ? 'https'
          : url.scheme == 'ws'
          ? 'http'
          : url.scheme,
    );
    final rng = Random.secure();
    final key = base64.encode(List<int>.generate(16, (_) => rng.nextInt(256)));
    final request = await http.getUrl(target).timeout(timeout);
    request.followRedirects = false;
    request.headers
      ..set(HttpHeaders.connectionHeader, 'Upgrade')
      ..set(HttpHeaders.upgradeHeader, 'websocket')
      ..set('Sec-WebSocket-Version', '13')
      ..set('Sec-WebSocket-Key', key);
    headers.forEach(request.headers.set);
    final response = await request.close().timeout(timeout);
    if (response.statusCode != HttpStatus.switchingProtocols) {
      await response.drain<void>().catchError((Object _) {});
      throw RelayHttpStatus(response.statusCode);
    }
    final expected = base64.encode(
      sha1.convert(ascii.encode('$key$_guid')).bytes,
    );
    if (response.headers.value('sec-websocket-accept') != expected) {
      throw const WebSocketException('accept del relay sbagliato');
    }
    final socket = await response.detachSocket();
    return WebSocket.fromUpgradedSocket(socket, serverSide: false);
  } finally {
    // Dopo detachSocket il socket non è più del client: chiuderlo non tocca
    // il WebSocket aperto.
    if (client == null) http.close();
  }
}
