import 'dart:convert';
import 'dart:math';

/// Il protocollo del punto d'incontro (relay v1), dal lato delle app.
///
/// Il relay è un Worker Cloudflare (`relay/` nel repository) che accoppia un
/// PC e un telefono e copia byte: dentro viaggia il TLS di sempre, con
/// l'impronta del certificato nel QR, quindi il relay non legge e non può
/// fingersi il PC. Spec:
/// `docs/superpowers/specs/2026-12-08-device-relay-cloudflare-design.md`.

/// Una stanza: 128 bit casuali, 22 caratteri base64url.
final relayRoomPattern = RegExp(r'^[A-Za-z0-9_-]{22}$');

/// L'id di un flusso, scelto dal relay.
final relayStreamPattern = RegExp(r'^[0-9a-f]{16}$');

/// La chiave del PC: 32 byte casuali, 43 caratteri base64url.
final relayHostKeyPattern = RegExp(r'^[A-Za-z0-9_-]{32,128}$');

/// L'intestazione che porta la chiave del PC.
const relayHostKeyHeader = 'x-brainiac-host-key';

/// Quanti flussi il PC tiene aperti insieme, come il relay.
const relayMaxStreams = 16;

String _randomBase64Url(int bytes, Random rng) => base64Url
    .encode(List<int>.generate(bytes, (_) => rng.nextInt(256)))
    .replaceAll('=', '');

/// Una stanza nuova. [random] solo per i test: deve restare [Random.secure].
String generateRelayRoom({Random? random}) =>
    _randomBase64Url(16, random ?? Random.secure());

/// Una chiave nuova del PC. [random] solo per i test.
String generateRelayHostKey({Random? random}) =>
    _randomBase64Url(32, random ?? Random.secure());

/// L'indirizzo base del relay, solo `https` (o `http` verso il loopback,
/// per `wrangler dev` nei test): mai credenziali, query o frammenti.
///
/// Null per tutto il resto. È un indirizzo che arriva anche da un QR.
Uri? parseRelayBase(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return null;
  if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) return null;
  final loopback = uri.host == '127.0.0.1' || uri.host == 'localhost';
  if (uri.scheme != 'https' && !(uri.scheme == 'http' && loopback)) {
    return null;
  }
  final path = uri.path.endsWith('/')
      ? uri.path.substring(0, uri.path.length - 1)
      : uri.path;
  return uri.replace(path: path);
}

/// Dove sta una stanza: la base del relay e l'id.
class RelayEndpoint {
  RelayEndpoint(this.base, this.room) : assert(relayRoomPattern.hasMatch(room));

  final Uri base;
  final String room;

  /// Null se uno dei due non è valido.
  static RelayEndpoint? tryParse(String? base, String? room) {
    if (base == null || room == null) return null;
    final uri = parseRelayBase(base);
    if (uri == null || !relayRoomPattern.hasMatch(room)) return null;
    return RelayEndpoint(uri, room);
  }

  Uri _ws(String tail) => base.replace(
    scheme: base.scheme == 'https' ? 'wss' : 'ws',
    path: '${base.path}/v1/rooms/$room/$tail',
  );

  /// Il controllo del PC.
  Uri get host => _ws('host');

  /// Un flusso nuovo, dal telefono.
  Uri get connect => _ws('connect');

  /// Il PC accetta il flusso [stream].
  Uri accept(String stream) => _ws('accept/$stream');

  @override
  bool operator ==(Object other) =>
      other is RelayEndpoint &&
      other.base.toString() == base.toString() &&
      other.room == room;

  @override
  int get hashCode => Object.hash(base.toString(), room);

  @override
  String toString() => 'RelayEndpoint($base, $room)';
}

/// L'id del flusso da accettare, da un messaggio del controllo; null per
/// ogni altra cosa (i `pong`, un messaggio sconosciuto, uno storto).
String? incomingStreamOf(Object? message) {
  if (message is! String) return null;
  try {
    final json = jsonDecode(message);
    if (json is! Map || json['t'] != 'incoming') return null;
    final id = json['id'];
    return id is String && relayStreamPattern.hasMatch(id) ? id : null;
  } on FormatException {
    return null;
  }
}

/// Stanza e chiave di questo PC, salvate in `~/.brainiac/device_link/`.
class RelayCredentials {
  const RelayCredentials({required this.room, required this.hostKey});

  final String room;
  final String hostKey;

  factory RelayCredentials.generate({Random? random}) => RelayCredentials(
    room: generateRelayRoom(random: random),
    hostKey: generateRelayHostKey(random: random),
  );

  Map<String, Object?> toJson() => {'v': 1, 'room': room, 'hostKey': hostKey};

  /// Null per un file storto: il chiamante ne genera di nuove.
  static RelayCredentials? fromJson(Object? json) {
    if (json is! Map) return null;
    final room = json['room'];
    final key = json['hostKey'];
    if (room is! String || !relayRoomPattern.hasMatch(room)) return null;
    if (key is! String || !relayHostKeyPattern.hasMatch(key)) return null;
    return RelayCredentials(room: room, hostKey: key);
  }
}
