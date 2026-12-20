import 'dart:convert';
import 'dart:math';

import '../device_pairing.dart';

/// Che telefono è: decide l'icona e come spiegare dove prendere l'app.
enum DevicePlatform {
  android,
  ios,
  other;

  String get label => switch (this) {
    DevicePlatform.android => 'Android',
    DevicePlatform.ios => 'iPhone',
    DevicePlatform.other => 'Dispositivo',
  };

  /// Sconosciuto diventa [other], mai un errore: un telefono che si
  /// presenta con una piattaforma nuova resta un telefono.
  static DevicePlatform byName(String? name) {
    for (final p in values) {
      if (p.name == name) return p;
    }
    return DevicePlatform.other;
  }
}

/// Un dispositivo che ha il permesso di mandare audio a questo desktop.
///
/// Il [token] è la sua credenziale, sua soltanto: scollegarne uno non
/// tocca gli altri. Nasce dallo scambio di un invito monouso (il QR) e non
/// viaggia mai più dentro un QR.
class LinkedDevice {
  final String id;

  /// Come chiamarlo accanto all'indicatore: «in ascolto» senza dire da
  /// dove è proprio ciò che quell'indicatore non deve mai essere.
  final String name;
  final DevicePlatform platform;
  final String token;
  final DateTime pairedAt;
  final DateTime? lastSeenAt;

  /// Migrato dal vecchio `pairedDevice`: il token è il codice di allora.
  /// Dal 2026-11-22 il desktop rifiuta quel codice (la v1 dell'app Android
  /// di prima), e un legacy non si collega più: resta nell'elenco finché la
  /// persona non lo scollega, ma non è un consenso ([LinkableDevices]).
  final bool legacy;

  /// Può far lavorare l'agente dal telefono (strumenti, comandi): spento
  /// finché la persona non lo accende, per dispositivo. Spento, quello che
  /// il telefono scrive nella chat si conversa soltanto.
  final bool canRunAgent;

  const LinkedDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.token,
    required this.pairedAt,
    this.lastSeenAt,
    this.legacy = false,
    this.canRunAgent = false,
  });

  /// Il telefono appaiato col sistema di prima resta nell'elenco, così la
  /// persona lo vede e lo scollega lei: i suoi dati non sono nostri da
  /// cancellare. Non si collega più (vedi [legacy]).
  factory LinkedDevice.fromLegacy(PairedDevice old) => LinkedDevice(
    id: 'legacy',
    name: old.name,
    platform: DevicePlatform.android,
    token: normalizePairingCode(old.code),
    pairedAt: old.pairedAt,
    legacy: true,
  );

  LinkedDevice copyWith({
    String? name,
    String? token,
    DateTime? lastSeenAt,
    bool? canRunAgent,
  }) => LinkedDevice(
    id: id,
    name: name ?? this.name,
    platform: platform,
    token: token ?? this.token,
    pairedAt: pairedAt,
    lastSeenAt: lastSeenAt ?? this.lastSeenAt,
    legacy: legacy,
    canRunAgent: canRunAgent ?? this.canRunAgent,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'platform': platform.name,
    'token': token,
    'pairedAt': pairedAt.toIso8601String(),
    if (lastSeenAt != null) 'lastSeenAt': lastSeenAt!.toIso8601String(),
    'legacy': legacy,
    'canRunAgent': canRunAgent,
  };

  /// Null per un record senza id o senza token: un nome nell'interfaccia
  /// accanto a nessun permesso reale sarebbe una bugia.
  static LinkedDevice? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final id = json['id']?.toString() ?? '';
    final token = json['token']?.toString() ?? '';
    if (id.isEmpty || token.isEmpty) return null;
    final name = json['name']?.toString().trim() ?? '';
    return LinkedDevice(
      id: id,
      name: name.isEmpty ? 'telefono' : name,
      platform: DevicePlatform.byName(json['platform']?.toString()),
      token: token,
      pairedAt:
          DateTime.tryParse(json['pairedAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      lastSeenAt: DateTime.tryParse(json['lastSeenAt']?.toString() ?? ''),
      legacy: json['legacy'] == true,
      // Solo un true vero: ciò che non si capisce non dà permessi.
      canRunAgent: json['canRunAgent'] == true,
    );
  }
}

/// Il consenso che tiene aperta la porta dei telefoni è un invito sullo
/// schermo o almeno uno di questi dispositivi: tutti tranne i legacy. Una
/// riga legacy resta nell'elenco perché la persona la tolga, ma non si
/// collega più: per lei la porta non si apre e niente la aspetta.
extension LinkableDevices on Iterable<LinkedDevice> {
  /// Quelli che possono ancora collegarsi.
  Iterable<LinkedDevice> get linkable => where((d) => !d.legacy);
}

/// Quanto vive un invito. Dieci minuti bastano a prendere il telefono,
/// installare l'app se manca e inquadrare; una foto del QR vista domani
/// non apre più niente.
const pairingInviteTtl = Duration(minutes: 10);

/// L'invito del QR: monouso, a scadenza, solo in memoria.
class PairingInvite {
  final String code;
  final DateTime expiresAt;

  const PairingInvite({required this.code, required this.expiresAt});

  factory PairingInvite.generate({DateTime? now, Random? random}) =>
      PairingInvite(
        code: generatePairingCode(random: random),
        expiresAt: (now ?? DateTime.now()).add(pairingInviteTtl),
      );

  bool isValidAt(DateTime now) => now.isBefore(expiresAt);

  Duration remainingAt(DateTime now) {
    final left = expiresAt.difference(now);
    return left.isNegative ? Duration.zero : left;
  }
}

/// La credenziale di un dispositivo: 32 byte casuali, base64url senza
/// padding (43 caratteri). [random] iniettabile solo per i test: il
/// default è e resta [Random.secure].
String generateDeviceToken({Random? random}) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
  return base64Url.encode(bytes).replaceAll('=', '');
}

/// Un nome breve e stabile per il dispositivo, 8 cifre esadecimali.
String generateDeviceId({Random? random}) {
  final rng = random ?? Random.secure();
  return List.generate(
    4,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Confronta due token senza dire dove cominciano a differire, come
/// [pairingCodesMatch] ma senza normalizzare: base64url distingue le
/// maiuscole, e ripulirlo butterebbe via entropia.
bool deviceTokensMatch(String a, String b) {
  if (a.isEmpty || b.isEmpty) return false;
  var difference = a.length ^ b.length;
  final length = min(a.length, b.length);
  for (var i = 0; i < length; i++) {
    difference |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return difference == 0;
}
