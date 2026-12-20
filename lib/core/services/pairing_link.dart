import 'device_link/relay/relay_address.dart';
import 'device_link/relay/relay_protocol.dart';
import 'device_pairing.dart';

/// The URI that pairs a phone with this desktop, in both directions.
///
/// The desktop encodes it in the QR shown in Impostazioni → Telefoni; on the
/// phone the system camera reads it and — thanks to the `brainiacplus`
/// intent-filter — opens BrainiacPlus with everything already filled in.
/// Builder and parser live in one file so they cannot drift apart.
const pairingLinkScheme = 'brainiacplus';

/// Lo schema di prima (fino al 2026-12-16), quando l'app iPhone si chiamava
/// BrainiacMic: il computer non lo scrive più, i telefoni lo leggono ancora,
/// così un QR di un computer non aggiornato funziona lo stesso.
const legacyPairingLinkScheme = 'brainiacmic';

/// Gli schemi che un telefono accetta come link di appaiamento.
const acceptedPairingLinkSchemes = {pairingLinkScheme, legacyPairingLinkScheme};

/// What a pairing link carries. The device name is deliberately absent: the
/// phone knows its own name better than the desktop does.
///
/// Due generazioni: la v2 porta un [invite] monouso che il telefono scambia
/// con un token suo; la v1 portava un [code] che era invito e password per
/// sempre, e resta leggibile per i QR già stampati nella memoria dei
/// telefoni.
class PairingLink {
  final String host;
  final int port;

  /// v1: il codice permanente. Vuoto in un link v2.
  final String code;

  /// v2: l'invito monouso. Null in un link v1.
  final String? invite;

  /// L'impronta del certificato del computer (SHA-256 base64url): il
  /// telefono si fida di quello e di nessun altro. Null in un link senza
  /// TLS (v1, o v2 di prima di S1).
  final String? fingerprint;

  /// Gli ALTRI indirizzi dello stesso computer, «ip:porta».
  ///
  /// Un solo QR deve funzionare per un telefono nella tailnet (che arriva da
  /// ovunque) e per un tablet sulla sola Wi-Fi di casa: mettere un indirizzo
  /// solo significava scegliere quale dei due lasciare a piedi — visto dal
  /// vivo, con il tablet che non raggiungeva l'indirizzo tailnet.
  final List<String> alternates;

  /// Il punto d'incontro del computer (base del relay e stanza), per fuori
  /// casa. Null se il computer non ne ha uno.
  final RelayEndpoint? relay;

  const PairingLink({
    required this.host,
    required this.port,
    this.code = '',
    this.invite,
    this.fingerprint,
    this.alternates = const [],
    this.relay,
  });

  bool get isV2 => invite != null;

  /// Tutti gli indirizzi da provare, nell'ordine del QR: il QR li porta
  /// tutti, quelli di casa per primi, poi la tailnet.
  List<({String host, int port})> get candidates {
    final all = <({String host, int port})>[(host: host, port: port)];
    for (final alt in alternates) {
      final parts = alt.split(':');
      if (parts.length != 2) continue;
      final altPort = int.tryParse(parts[1]);
      if (!_isBareHost(parts.first) || altPort == null) continue;
      if (parts.first == host && altPort == port) continue;
      all.add((host: parts.first, port: altPort));
    }
    // Il punto d'incontro per ultimo: in casa vince la strada diretta.
    // Prima la strada diretta, che l'offerta la porta proprio una sessione
    // sul punto d'incontro.
    if (relay != null && fingerprint != null) {
      all.add((host: directMarkerHost, port: directMarkerPort));
      all.add((host: relayMarkerHost, port: relayMarkerPort));
    }
    return all;
  }
}

String buildPairingLink(PairingLink link) {
  final invite = link.invite;
  final buffer = StringBuffer()..write('$pairingLinkScheme://pair?');
  if (invite != null) buffer.write('v=2&');
  buffer
    ..write('host=${Uri.encodeQueryComponent(link.host)}')
    ..write('&port=${link.port}')
    ..write(
      invite != null
          ? '&invite=${Uri.encodeQueryComponent(normalizePairingCode(invite))}'
          : '&code=${Uri.encodeQueryComponent(normalizePairingCode(link.code))}',
    );
  if (link.fingerprint case final fp?) {
    buffer.write('&fp=${Uri.encodeQueryComponent(fp)}');
  }
  for (final alt in link.alternates) {
    buffer.write('&alt=${Uri.encodeQueryComponent(alt)}');
  }
  if (link.relay case final relay?) {
    buffer
      ..write('&relay=${Uri.encodeQueryComponent(relay.base.toString())}')
      ..write('&room=${Uri.encodeQueryComponent(relay.room)}');
  }
  return buffer.toString();
}

/// Null for anything that is not a complete pairing link — including other
/// apps' URIs that Android might hand us by mistake.
PairingLink? parsePairingLink(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || !acceptedPairingLinkSchemes.contains(uri.scheme)) {
    return null;
  }

  final host = uri.queryParameters['host'] ?? '';
  final code = normalizePairingCode(uri.queryParameters['code'] ?? '');
  final rawInvite = uri.queryParameters['invite'];
  final invite = rawInvite == null ? null : normalizePairingCode(rawInvite);
  final port = int.tryParse(uri.queryParameters['port'] ?? '');
  if (!_isBareHost(host) ||
      (invite == null ? code.isEmpty : invite.isEmpty) ||
      port == null ||
      port < 1 ||
      port > 65535) {
    return null;
  }
  return PairingLink(
    host: host,
    port: port,
    code: invite == null ? code : '',
    invite: invite,
    fingerprint: _fingerprintOf(uri.queryParameters['fp']),
    alternates: uri.queryParametersAll['alt'] ?? const [],
    relay: RelayEndpoint.tryParse(
      uri.queryParameters['relay'],
      uri.queryParameters['room'],
    ),
  );
}

/// Un indirizzo e nient'altro: IPv4, un nome, o IPv6. Il telefono lo mette
/// in `wss://host:porta`, e un URL legge «casa@altro» come l'utente «casa»
/// sul computer «altro»: il campo mostrava l'indirizzo di casa mentre il
/// collegamento andava all'altro (con spazi prima della «@», la parte che
/// conta usciva perfino dal campo). Lo stesso per «/», «#», «?» e «:».
///
/// Un IPv4 solo scritto per esteso: il risolutore legge i numeri alla
/// maniera di inet_aton, e «192.168.1.010» (ottale) è 192.168.1.8, «127.1»
/// è 127.0.0.1. Il campo mostrava il proprio computer, l'invito andava a un
/// altro. Un nome la cui ultima etichetta è un numero non è un nome.
bool _isBareHost(String host) {
  if (RegExp(r'^[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$').hasMatch(host)) {
    return _isDottedQuad(host) ||
        !RegExp(
          r'^(?:[0-9]+|0[xX][0-9A-Fa-f]*)$',
        ).hasMatch(host.split('.').last);
  }
  try {
    Uri.parseIPv6Address(host);
    return true;
  } on FormatException {
    return false;
  }
}

/// Quattro numeri da 0 a 255 senza zeri davanti: lo stesso indirizzo per
/// chi lo legge e per il risolutore.
bool _isDottedQuad(String host) {
  final parts = host.split('.');
  return parts.length == 4 &&
      parts.every(
        (p) =>
            RegExp(r'^(?:0|[1-9][0-9]{0,2})$').hasMatch(p) &&
            int.parse(p) <= 255,
      );
}

/// Un'impronta valida è SHA-256 in base64url: 43 caratteri di quell'alfabeto.
/// Qualunque altra cosa vale come assente, mai come «fidati di tutto».
String? _fingerprintOf(String? raw) {
  if (raw == null) return null;
  return RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(raw) ? raw : null;
}
