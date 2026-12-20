import 'dart:convert';
import 'dart:math';

import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_protocol.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/device_pairing.dart';
import 'package:flutter_test/flutter_test.dart';

/// [decideLink] davanti a qualche migliaio di primi messaggi fatti a caso,
/// ma sempre gli stessi: il seme è fisso, e un fallimento dice seme e giro.
/// Ogni campo è quello che manda un telefono, o una variante che un altro
/// encoder manderebbe, o un valore ostile (liste e mappe annidate, numeri
/// enormi o infiniti, numeri scritti come stringhe, stringhe vuote,
/// unicode), o manca. Le regole valgono per tutti: decideLink non lancia,
/// non fa entrare nessuno senza la sua credenziale, a uno sconosciuto non
/// dice niente dello stato del desktop, e chi ha ogni campo giusto entra.
///
/// Un payload non si stampa mai: `toString()` su una lista annidata è
/// proprio ciò che lanciava. I fallimenti dicono il nome di ogni valore.

final _now = DateTime.utc(2026, 11, 22, 12);
const _code = 'ABCD2345';

final _iphone = LinkedDevice(
  id: '7f3a9c1e',
  name: 'iPhone di Genna',
  platform: DevicePlatform.ios,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: _now,
);

/// Un id di sole cifre: tenta chi manda l'id come numero.
final _pixel = LinkedDevice(
  id: '12345678',
  name: 'Pixel 9',
  platform: DevicePlatform.android,
  token: 'pixel-token-0123456789-abcdefghijklmnopqrs',
  pairedAt: _now,
);

final _legacy = LinkedDevice(
  id: 'legacy',
  name: 'telefono',
  platform: DevicePlatform.android,
  token: 'WXYZ6789',
  pairedAt: DateTime.utc(2026, 8, 28),
  legacy: true,
);

/// Il campo manca del tutto.
const _absent = Object();

const _unicode = [
  '7f3a9c1e\u200b', // l'id con uno spazio di larghezza zero
  '７ｆ３ａ９ｃ１ｅ', // l'id a tutta larghezza
  'ＡＢＣＤ２３４５', // l'invito a tutta larghezza
  'ABCD2345\u0000',
  'ß',
  'İ',
  '\u202eevil',
  '🙂',
  '\uD800', // un surrogato da solo
  'é',
  'ｓ１６ｌｅ',
];

/// Lo stato del desktop in un giro.
class _Desk {
  _Desk({
    required this.devices,
    required this.invite,
    required this.streaming,
    required this.listening,
    required this.sessionsOfDevice,
    required this.sessionsTotal,
  });

  final List<LinkedDevice> devices;
  final PairingInvite? invite;
  final String? streaming;
  final bool listening;
  final int sessionsOfDevice;
  final int sessionsTotal;

  bool get consent => devices.linkable.isNotEmpty || invite != null;

  LinkDecision decide(Object? payload) => decideLink(
    payload: payload,
    devices: devices,
    invite: invite,
    now: _now,
    streamingDeviceId: streaming,
    listening: listening,
    sessionsOfDevice: sessionsOfDevice,
    sessionsTotal: sessionsTotal,
  );
}

/// Un primo messaggio e come è fatto.
class _Sample {
  _Sample(this.kind, this.payload, this.labels, {this.target, this.allGood});

  /// pair, stream, session, v1, rumore o «non una mappa».
  final String kind;
  final Object? payload;

  /// Il nome del valore di ogni campo, per i fallimenti.
  final Map<String, String> labels;

  /// Il dispositivo di cui il messaggio presenta la credenziale.
  final LinkedDevice? target;

  /// Ogni campo che decide è quello di un telefono (o una sua variante).
  final bool? allGood;

  String get describe =>
      '$kind {${[for (final e in labels.entries) '${e.key}: ${e.value}'].join(', ')}}';
}

class _Gen {
  _Gen(int seed) : _r = Random(seed);

  final Random _r;

  T _pick<T>(List<T> xs) => xs[_r.nextInt(xs.length)];

  Object _nested({required bool map}) {
    final depth = _pick([1, 50, 5000, 30000]);
    Object value = map ? const <String, Object?>{} : const <Object?>[];
    for (var i = 0; i < depth; i++) {
      value = map ? <String, Object?>{'a': value} : <Object?>[value];
    }
    return value;
  }

  /// Un valore ostile, col suo nome.
  (String, Object?) hostile() => switch (_r.nextInt(12)) {
    0 => ('lista annidata', _nested(map: false)),
    1 => ('mappa annidata', _nested(map: true)),
    2 => (
      'infinito o NaN',
      _pick([double.infinity, double.negativeInfinity, double.nan]),
    ),
    3 => (
      'numero enorme',
      _pick<Object>([1e300, -1e300, 1e19, 9223372036854775807, -1 << 63]),
    ),
    4 => (
      'numero come stringa',
      _pick([
        '2',
        '16000',
        '1',
        '0x2',
        ' 2 ',
        '+2',
        '2.0',
        '1e3',
        '99999999999999999999',
      ]),
    ),
    5 => ('stringa vuota', _pick(['', ' ', '\t\n'])),
    6 => ('unicode', _pick(_unicode)),
    7 => ('booleano o null', _pick<Object?>([true, false, null])),
    8 => ('numero non intero', _pick([2.5, 16000.5, 1.5, 0.1])),
    9 => (
      'contenitore vuoto',
      _pick<Object>([<Object?>[], <String, Object?>{}]),
    ),
    10 => ('stringa lunga', 'x' * _pick([1000, 60000])),
    _ => (
      'credenziale travestita',
      _pick<Object>([
        int.parse(_pixel.id),
        [_code],
        {'id': _iphone.id},
        [_iphone.token],
      ]),
    ),
  };

  /// Il valore di un campo e se è giusto: quello di un telefono, una sua
  /// variante, un valore ostile (giusto o no, non si sa) o niente.
  (String, Object?, bool) field(
    Object canonical, [
    List<Object> variants = const [],
  ]) {
    // Giusto quasi sempre, ostile a volte: un flusso decide su sette campi,
    // e con metà ostili non entrerebbe quasi mai nessuno da guardare.
    final roll = _r.nextDouble();
    if (roll < 0.62) return ('giusto', canonical, true);
    if (roll < 0.77 && variants.isNotEmpty) {
      return ('variante', _pick(variants), true);
    }
    if (roll < 0.97) {
      final (label, value) = hostile();
      return (label, value, false);
    }
    return ('assente', _absent, false);
  }

  _Desk desk() => _Desk(
    devices: _pick([
      [_iphone, _pixel, _legacy],
      [_iphone, _pixel, _legacy],
      [_iphone, _pixel, _legacy],
      [_pixel],
      [_legacy],
      <LinkedDevice>[],
    ]),
    invite: _pick([
      PairingInvite(code: _code, expiresAt: _now.add(pairingInviteTtl)),
      PairingInvite(code: _code, expiresAt: _now.add(pairingInviteTtl)),
      PairingInvite(code: _code, expiresAt: _now),
      null,
    ]),
    streaming: _pick([null, null, null, _iphone.id, _pixel.id, 'aabbccdd']),
    listening: _r.nextDouble() < 0.8,
    sessionsOfDevice: _r.nextInt(4),
    sessionsTotal: _r.nextInt(8),
  );

  _Sample sample() {
    final kind = _pick([
      'pair',
      'stream',
      'session',
      'pair',
      'stream',
      'session',
      'v1',
      'rumore',
      'non una mappa',
    ]);
    if (kind == 'non una mappa') {
      final (label, value) = hostile();
      return _Sample(kind, value, {'payload': label});
    }
    final payload = <String, Object?>{};
    final labels = <String, String>{};
    var allGood = true;

    /// Un campo che decide: se non è giusto, il messaggio non è tutto giusto.
    void decisive(
      String key,
      Object canonical, [
      List<Object> variants = const [],
    ]) {
      final (label, value, good) = field(canonical, variants);
      labels[key] = label;
      if (!identical(value, _absent)) payload[key] = value;
      allGood &= good;
    }

    /// Un campo che non decide niente (il nome, la piattaforma): qualunque
    /// valore lascia passare chi ha il resto giusto.
    void optional(String key, Object canonical) {
      final (label, value, _) = field(canonical);
      labels[key] = label;
      if (!identical(value, _absent)) payload[key] = value;
    }

    final target = _pick([_iphone, _pixel, _legacy]);
    switch (kind) {
      case 'pair':
        decisive('v', 2, [2.0, '2']);
        decisive('type', 'pair');
        decisive('invite', _code, ['abcd-2345', 'ABCD 2345', ' abcd2345 ']);
        optional('device', 'Pixel 8');
        optional('platform', _pick(['android', 'ios']));
        optional('deviceId', target.id);
      case 'stream':
        decisive('v', 2, [2.0, '2']);
        decisive('type', 'stream');
        decisive('deviceId', target.id);
        decisive('token', target.token);
        decisive('rate', requiredSampleRate, [16000.0, '16000']);
        decisive('channels', requiredChannels, [1.0, '1']);
        decisive('format', requiredFormat, ['S16LE', 'S16le']);
        optional('device', 'iPhone in cucina');
      case 'session':
        decisive('v', 2, [2.0, '2']);
        decisive('type', 'session');
        decisive('deviceId', target.id);
        decisive('token', target.token);
      case 'v1':
        // L'app di prima: niente `v` né `type`, il resto qualunque.
        optional('code', _pick([_legacy.token, 'wxyz-6789', _code]));
        optional('device', 'Pixel 6');
        optional('rate', requiredSampleRate);
        optional('channels', requiredChannels);
        optional('format', requiredFormat);
        optional('deviceId', target.id);
        optional('token', target.token);
      default:
        // Rumore: chiavi conosciute e no, con valori qualunque.
        for (final key in [
          'v',
          'type',
          'deviceId',
          'token',
          'invite',
          'device',
          'platform',
          'format',
          'rate',
          'channels',
          'code',
          'x',
        ]) {
          if (_r.nextBool()) continue;
          final (label, value) = hostile();
          labels[key] = label;
          payload[key] = value;
        }
    }
    return _Sample(
      kind,
      payload,
      labels,
      target: target,
      allGood: switch (kind) {
        'pair' || 'stream' || 'session' => allGood,
        _ => false,
      },
    );
  }
}

/// Il dispositivo collegato di cui [payload] presenta id e token, letti come
/// li manda un telefono (stringhe), o null.
LinkedDevice? _credentialOf(Object? payload, _Desk desk) {
  if (payload is! Map) return null;
  final id = payload['deviceId'];
  final token = payload['token'];
  if (id is! String || token is! String) return null;
  for (final d in desk.devices) {
    if (!d.legacy && d.id == id && deviceTokensMatch(token, d.token)) {
      return d;
    }
  }
  return null;
}

/// Cosa non va in [decision] per [sample], o null.
String? _broken(LinkDecision decision, _Sample sample, _Desk desk) {
  final payload = sample.payload;
  if (!desk.consent) {
    return decision is LinkRefused &&
            decision.refusal == HandshakeRefusal.notPaired
        ? null
        : 'senza consenso non è notPaired';
  }
  final map = payload is Map ? payload : const <String, Object?>{};
  switch (decision) {
    case PairAccepted(:final reuseDeviceId):
      final invite = desk.invite;
      final offered = map['invite'];
      if (map['type'] != 'pair') return 'appaiato senza type "pair"';
      if (invite == null ||
          !invite.isValidAt(_now) ||
          offered is! String ||
          !pairingCodesMatch(offered, invite.code)) {
        return 'appaiato senza l\'invito giusto';
      }
      if (reuseDeviceId != null &&
          (map['deviceId'] != reuseDeviceId ||
              !desk.devices.linkable.any((d) => d.id == reuseDeviceId))) {
        return 'appaiato riusando un id che non è il suo';
      }
      return null;
    case StreamAccepted(:final device):
      if (map['type'] != 'stream') return 'flusso senza type "stream"';
      if (_credentialOf(payload, desk)?.id != device.id) {
        return 'flusso senza la credenziale del dispositivo';
      }
      if (!desk.listening) return 'flusso a orecchio spento';
      if (desk.streaming != null && desk.streaming != device.id) {
        return 'flusso mentre un altro trasmette';
      }
      return null;
    case SessionAccepted(:final device):
      if (map['type'] != 'session') return 'sessione senza type "session"';
      if (_credentialOf(payload, desk)?.id != device.id) {
        return 'sessione senza la credenziale del dispositivo';
      }
      return null;
    case UploadAccepted(:final device, :final size):
      if (map['type'] != 'upload') return 'invio senza type "upload"';
      if (_credentialOf(payload, desk)?.id != device.id) {
        return 'invio senza la credenziale del dispositivo';
      }
      if (size < 0 || size > maxUploadBytes) return 'invio di misura assurda';
      return null;
    case LinkRefused(:final refusal):
      // Ciò che dice lo stato del desktop si dice solo a chi ha la
      // credenziale.
      const afterCredential = {
        HandshakeRefusal.alreadyStreaming,
        HandshakeRefusal.notListening,
        HandshakeRefusal.wrongFormat,
        HandshakeRefusal.sessionLimit,
      };
      if (afterCredential.contains(refusal) &&
          _credentialOf(payload, desk) == null) {
        return '${refusal.name} detto a chi non ha la credenziale';
      }
      if (sample.kind == 'v1' && refusal != HandshakeRefusal.wrongCode) {
        return 'la v1 è ${refusal.name}, non wrongCode';
      }
      return null;
  }
}

/// Entra chi ha ogni campo giusto, quando il desktop lo lascia entrare.
String? _shouldHaveEntered(LinkDecision decision, _Sample sample, _Desk desk) {
  if (sample.allGood != true || !desk.consent) return null;
  final target = sample.target!;
  final linked = desk.devices.linkable.any((d) => d.id == target.id);
  switch (sample.kind) {
    case 'pair':
      final invite = desk.invite;
      if (invite == null || !invite.isValidAt(_now)) return null;
      return decision is PairAccepted
          ? null
          : 'un appaiamento giusto non entra';
    case 'stream':
      if (!linked ||
          !desk.listening ||
          (desk.streaming != null && desk.streaming != target.id)) {
        return null;
      }
      return decision is StreamAccepted && decision.device.id == target.id
          ? null
          : 'un flusso giusto non entra';
    case 'session':
      final full = desk.sessionsOfDevice >= maxSessionsPerDevice;
      if (!linked || (!full && desk.sessionsTotal >= maxSessionsTotal)) {
        return null;
      }
      return decision is SessionAccepted && decision.device.id == target.id
          ? null
          : 'una sessione giusta non entra';
  }
  return null;
}

void main() {
  test('qualche migliaio di primi messaggi a caso: decideLink non lancia, '
      'non fa entrare nessuno senza la sua credenziale, e chi ha ogni campo '
      'giusto entra, a cominciare dai messaggi dei telefoni veri', () {
    _realPhonesEnter();

    final problems = <String>[];
    var accepted = 0;
    var shouldEnter = 0;
    var rounds = 0;
    for (final seed in [20261122, 7]) {
      final gen = _Gen(seed);
      for (var round = 0; round < 2000; round++) {
        rounds++;
        final desk = gen.desk();
        final sample = gen.sample();
        final where = 'seme $seed, giro $round: ${sample.describe}';
        final LinkDecision decision;
        try {
          decision = desk.decide(sample.payload);
        } catch (e) {
          problems.add('$where: lancia ${e.runtimeType}');
          continue;
        }
        if (decision is! LinkRefused) accepted++;
        if (sample.allGood == true && desk.consent) shouldEnter++;
        for (final problem in [
          _broken(decision, sample, desk),
          _shouldHaveEntered(decision, sample, desk),
        ]) {
          if (problem != null) problems.add('$where: $problem');
        }
      }
    }
    expect(
      problems.take(10).toList(),
      isEmpty,
      reason: '${problems.length} problemi su $rounds giri',
    );
    // Il generatore fa entrare davvero qualcuno: senza, «nessuno entra
    // senza credenziale» sarebbe vero per niente.
    // Con questi semi: 234 entrati, 524 messaggi tutti giusti (molti fermati
    // dallo stato del desktop: orecchio spento, invito scaduto, un altro
    // che trasmette).
    final seen = 'entrati $accepted, tutti giusti $shouldEnter';
    expect(accepted, greaterThan(150), reason: seen);
    expect(shouldEnter, greaterThan(300), reason: seen);
  });
}

/// I primi messaggi che i telefoni mandano davvero, letti dal JSON come li
/// legge il server: entrano.
void _realPhonesEnter() {
  final desk = _Desk(
    devices: [_iphone, _pixel, _legacy],
    invite: PairingInvite(code: _code, expiresAt: _now.add(pairingInviteTtl)),
    streaming: null,
    listening: true,
    sessionsOfDevice: 0,
    sessionsTotal: 0,
  );
  Object? wire(Map<String, Object?> message) => jsonDecode(jsonEncode(message));

  // Android: phone_audio_sender.dart, pair() e start().
  final androidPair = desk.decide(
    wire({
      'v': 2,
      'type': 'pair',
      'invite': normalizePairingCode('abcd-2345'),
      'device': 'Pixel 9',
      'platform': 'android',
    }),
  );
  expect(androidPair, isA<PairAccepted>());
  androidPair as PairAccepted;
  expect(androidPair.name, 'Pixel 9');
  expect(androidPair.platform, DevicePlatform.android);
  expect(androidPair.reuseDeviceId, isNull);

  final androidRepair = desk.decide(
    wire({
      'v': 2,
      'type': 'pair',
      'invite': _code,
      'device': 'Pixel 9',
      'platform': 'android',
      'deviceId': _pixel.id,
    }),
  );
  expect((androidRepair as PairAccepted).reuseDeviceId, _pixel.id);

  final androidStream = desk.decide(
    wire({
      'v': 2,
      'type': 'stream',
      'deviceId': _pixel.id,
      'token': _pixel.token,
      'device': 'Pixel 9',
      'rate': requiredSampleRate,
      'channels': requiredChannels,
      'format': requiredFormat,
    }),
  );
  expect((androidStream as StreamAccepted).device.id, _pixel.id);
  expect(androidStream.label, 'Pixel 9');

  // La sessione dati, la stessa sui due telefoni.
  final session = desk.decide(
    wire(sessionHello(deviceId: _pixel.id, token: _pixel.token)),
  );
  expect((session as SessionAccepted).device.id, _pixel.id);

  // iPhone: LinkMessages.swift e SessionMessages.swift, JSONEncoder con
  // le chiavi in ordine.
  final iosPair = desk.decide(
    jsonDecode(
      '{"device":"iPhone di Genna","deviceId":"7f3a9c1e",'
      '"invite":"ABCD2345","platform":"ios","type":"pair","v":2}',
    ),
  );
  expect((iosPair as PairAccepted).reuseDeviceId, _iphone.id);
  expect(iosPair.platform, DevicePlatform.ios);

  final iosStream = desk.decide(
    jsonDecode(
      '{"channels":1,"device":"iPhone di Genna","deviceId":"7f3a9c1e",'
      '"format":"s16le","rate":16000,'
      '"token":"${_iphone.token}","type":"stream","v":2}',
    ),
  );
  expect((iosStream as StreamAccepted).device.id, _iphone.id);

  final iosSession = desk.decide(
    jsonDecode(
      '{"deviceId":"7f3a9c1e","token":"${_iphone.token}",'
      '"type":"session","v":2}',
    ),
  );
  expect((iosSession as SessionAccepted).device.id, _iphone.id);
}
