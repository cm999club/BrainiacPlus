import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/device_link/relay/relay_address.dart';
import '../../core/services/device_link/relay/relay_protocol.dart';

/// What the phone remembers between un'apertura e l'altra.
///
/// Senza questo, ogni riavvio dell'app richiede di riscansionare il QR o
/// ricopiare indirizzo e codice: la memoria è metà dell'appaiamento.
class SavedPairing {
  final String host;
  final int port;

  /// Il codice v1 di un desktop di prima: vuoto per un telefono collegato
  /// col QR nuovo, che ha [deviceId] e [token].
  final String code;
  final String name;

  /// La credenziale di questo telefono, data dal desktop in cambio
  /// dell'invito. Null finché non si è appaiato con la v2.
  final String? deviceId;
  final String? token;

  /// Gli indirizzi («host:porta») del computer che ha dato il token: il
  /// token va solo lì. Un link `brainiacplus://` può arrivare da una pagina
  /// web e puntare a un computer qualsiasi.
  final List<String> tokenHosts;

  /// L'impronta del certificato del computer che ha dato il token: il
  /// telefono parla solo con quello.
  final String? fingerprint;

  bool get hasToken => deviceId != null && token != null;

  /// Gli altri indirizzi dello stesso computer, dal QR (tailnet, LAN).
  /// Senza ricordarli, il giorno dopo fuori casa si provava solo l'indirizzo
  /// di casa e la tailnet era sparita.
  final List<({String host, int port})> candidates;

  /// Il punto d'incontro del computer, dal QR: la strada fuori casa. Null se il QR non ne portava uno.
  final RelayEndpoint? relay;

  const SavedPairing({
    required this.host,
    required this.port,
    this.code = '',
    required this.name,
    this.deviceId,
    this.token,
    this.tokenHosts = const [],
    this.fingerprint,
    this.candidates = const [],
    this.relay,
  });

  /// Lo stesso collegamento col punto d'incontro [next] (o senza, se null),
  /// come l'ha detto il computer in una sessione autenticata. I segnaposto
  /// della strada diretta e del punto d'incontro entrano (o escono) sia fra
  /// gli indirizzi sia fra quelli a cui va il token: portano allo stesso
  /// computer, riconosciuto dall'impronta. Senza impronta niente cambia:
  /// dal punto d'incontro il telefono non saprebbe con chi parla.
  SavedPairing withRelay(RelayEndpoint? next) {
    if (fingerprint == null || !hasToken) return this;
    bool isMarker(String host, int port) =>
        isRelayMarker(host, port) || isDirectMarker(host, port);
    bool isMarkerKey(String key) {
      final i = key.lastIndexOf(':');
      if (i <= 0) return false;
      final port = int.tryParse(key.substring(i + 1));
      return port != null && isMarker(key.substring(0, i), port);
    }

    const markers = [
      (host: directMarkerHost, port: directMarkerPort),
      (host: relayMarkerHost, port: relayMarkerPort),
    ];
    return SavedPairing(
      host: host,
      port: port,
      code: code,
      name: name,
      deviceId: deviceId,
      token: token,
      fingerprint: fingerprint,
      tokenHosts: [
        for (final h in tokenHosts)
          if (!isMarkerKey(h)) h,
        if (next != null)
          for (final m in markers) '${m.host}:${m.port}',
      ],
      candidates: [
        for (final c in candidates)
          if (!isMarker(c.host, c.port)) c,
        if (next != null) ...markers,
      ],
      relay: next,
    );
  }

  Map<String, dynamic> toJson() => {
    'host': host,
    'port': port,
    'code': code,
    'name': name,
    'deviceId': ?deviceId,
    'token': ?token,
    if (token != null) 'tokenHosts': tokenHosts,
    'fingerprint': ?fingerprint,
    'candidates': [
      for (final c in candidates) {'host': c.host, 'port': c.port},
    ],
    if (relay case final r?)
      'relay': {'base': r.base.toString(), 'room': r.room},
  };

  static SavedPairing? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final host = json['host']?.toString() ?? '';
    final code = json['code']?.toString() ?? '';
    final deviceId = json['deviceId']?.toString();
    final token = json['token']?.toString();
    final hasToken = (deviceId ?? '').isNotEmpty && (token ?? '').isNotEmpty;
    // Anche solo l'indirizzo vale la pena ricordarlo: un invito fallito
    // stasera lascia comunque il campo pieno domani.
    if (host.isEmpty) return null;
    return SavedPairing(
      host: host,
      port: json['port'] is int ? json['port'] as int : 9465,
      code: code,
      name: json['name']?.toString() ?? '',
      deviceId: hasToken ? deviceId : null,
      token: hasToken ? token : null,
      fingerprint: json['fingerprint']?.toString(),
      tokenHosts: [
        if (hasToken && json['tokenHosts'] is List)
          for (final h in json['tokenHosts'] as List) h.toString(),
      ],
      candidates: [
        if (json['candidates'] case final List list)
          for (final item in list)
            if (item is Map && (item['host']?.toString() ?? '').isNotEmpty)
              (
                host: item['host'].toString(),
                port: item['port'] is int ? item['port'] as int : 9465,
              ),
      ],
      relay: switch (json['relay']) {
        final Map r => RelayEndpoint.tryParse(
          r['base']?.toString(),
          r['room']?.toString(),
        ),
        _ => null,
      },
    );
  }
}

/// Persistenza del pairing lato telefono.
///
/// Salva a ogni tentativo di trasmissione, non solo a successo: se il
/// desktop stasera è spento, domani i campi devono comunque essere lì.
class PhonePairingStore {
  static const _key = 'phone_pairing';

  Future<SavedPairing?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return null;
    try {
      final saved = SavedPairing.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      PhoneRelay.instance.endpoint = saved?.relay;
      return saved;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(SavedPairing pairing) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(pairing.toJson()));
    PhoneRelay.instance.endpoint = pairing.relay;
  }

  /// Dimentica il computer: via la chiave, gli indirizzi e l'impronta. Da
  /// qui il telefono è «mai collegato».
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
    PhoneRelay.instance.endpoint = null;
  }
}
