import 'dart:convert';
import 'dart:math';

import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_protocol.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/device_pairing.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 10, 25, 12);
final _invite = PairingInvite(
  code: 'ABCD2345',
  expiresAt: _now.add(const Duration(minutes: 10)),
);
final _iphone = LinkedDevice(
  id: '7f3a9c1e',
  name: 'iPhone di Genna',
  platform: DevicePlatform.ios,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: _now,
);
final _legacy = LinkedDevice.fromLegacy(
  PairedDevice(name: 'telefono', code: 'WXYZ6789', pairedAt: _now),
);

Map<String, Object?> _pair({String invite = 'ABCD2345', String? deviceId}) => {
  'v': 2,
  'type': 'pair',
  'invite': invite,
  'device': 'Pixel 8',
  'platform': 'android',
  'deviceId': ?deviceId,
};

Map<String, Object?> _stream({
  String id = '7f3a9c1e',
  String? token,
  Object? rate = requiredSampleRate,
  String? device = 'iPhone di Genna',
}) => {
  'v': 2,
  'type': 'stream',
  'deviceId': id,
  'token': token ?? _iphone.token,
  'device': ?device,
  'rate': rate,
  'channels': requiredChannels,
  'format': requiredFormat,
};

LinkDecision _decide(
  Object? payload, {
  List<LinkedDevice>? devices,
  PairingInvite? invite,
  bool noInvite = false,
  DateTime? now,
  String? streaming,
  bool listening = true,
  int sessionsOfDevice = 0,
  int sessionsTotal = 0,
}) => decideLink(
  payload: payload,
  devices: devices ?? [_iphone, _legacy],
  invite: noInvite ? null : (invite ?? _invite),
  now: now ?? _now,
  streamingDeviceId: streaming,
  listening: listening,
  sessionsOfDevice: sessionsOfDevice,
  sessionsTotal: sessionsTotal,
);

Map<String, Object?> _session({String id = '7f3a9c1e', String? token}) => {
  'v': 2,
  'type': 'session',
  'deviceId': id,
  'token': token ?? _iphone.token,
};

HandshakeRefusal? _refusal(LinkDecision d) =>
    d is LinkRefused ? d.refusal : null;

/// Abbastanza livelli perché `toString()` finisca lo stack anche nella VM
/// dei test (lì fra 20 000 e 25 000; in `dart run` bastano 5 000), e ancora
/// dentro i 64 KiB che uno sconosciuto può mandare: 60 000 byte di parentesi.
const _overflowDepth = 30000;

/// Una lista dentro una lista, [depth] volte: `toString()` la scende in
/// ricorsione. Nel JSON sono 2 × [depth] byte.
Object _deepList([int depth = 5000]) {
  Object value = const <Object?>[];
  for (var i = 0; i < depth; i++) {
    value = <Object?>[value];
  }
  return value;
}

/// Come [_deepList], con le mappe.
Object _deepMap([int depth = 5000]) {
  Object value = const <String, Object?>{};
  for (var i = 0; i < depth; i++) {
    value = <String, Object?>{'a': value};
  }
  return value;
}

void main() {
  group('appaiamento', () {
    test('invito valido: si registra col nome e la piattaforma che dà', () {
      final d = _decide(_pair());
      expect(d, isA<PairAccepted>());
      d as PairAccepted;
      expect(d.name, 'Pixel 8');
      expect(d.platform, DevicePlatform.android);
      expect(d.reuseDeviceId, isNull);
    });

    test('l\'invito si accetta comunque sia scritto', () {
      expect(_decide(_pair(invite: 'abcd-2345')), isA<PairAccepted>());
    });

    test('invito sbagliato, scaduto o assente: inviteInvalid', () {
      expect(
        _refusal(_decide(_pair(invite: 'ZZZZ9999'))),
        HandshakeRefusal.inviteInvalid,
      );
      expect(
        _refusal(_decide(_pair(), now: _now.add(const Duration(minutes: 10)))),
        HandshakeRefusal.inviteInvalid,
      );
      expect(
        _refusal(_decide(_pair(), noInvite: true)),
        HandshakeRefusal.inviteInvalid,
      );
    });

    test('lo stesso telefono che torna rinnova, non si duplica', () {
      final d = _decide(_pair(deviceId: '7f3a9c1e')) as PairAccepted;
      expect(d.reuseDeviceId, '7f3a9c1e');
    });

    test('un id inventato o il legacy non si riusano', () {
      expect(
        (_decide(_pair(deviceId: 'nope')) as PairAccepted).reuseDeviceId,
        isNull,
      );
      expect(
        (_decide(_pair(deviceId: 'legacy')) as PairAccepted).reuseDeviceId,
        isNull,
      );
    });

    test('coi soli legacy un invito valido collega un telefono nuovo: il '
        'legacy non si riusa', () {
      final d = _decide(_pair(deviceId: 'legacy'), devices: [_legacy]);
      expect(d, isA<PairAccepted>());
      expect((d as PairAccepted).reuseDeviceId, isNull);
    });
  });

  group('trasmissione', () {
    test('token giusto: accettato col nome che dà adesso', () {
      final d = _decide(_stream(device: 'iPhone in cucina'));
      expect(d, isA<StreamAccepted>());
      d as StreamAccepted;
      expect(d.device.id, '7f3a9c1e');
      expect(d.label, 'iPhone in cucina');
    });

    test('senza nome vale quello salvato', () {
      expect(
        (_decide(_stream(device: null)) as StreamAccepted).label,
        'iPhone di Genna',
      );
    });

    test('token sbagliato o id sconosciuto: unknownDevice, uguali', () {
      expect(
        _refusal(_decide(_stream(token: 'x' * 43))),
        HandshakeRefusal.unknownDevice,
      );
      expect(
        _refusal(_decide(_stream(id: '0badf00d'))),
        HandshakeRefusal.unknownDevice,
      );
    });

    test('il token distingue le maiuscole', () {
      expect(
        _refusal(_decide(_stream(token: _iphone.token.toLowerCase()))),
        HandshakeRefusal.unknownDevice,
      );
    });

    test('il legacy non trasmette in v2, nemmeno da solo con un invito '
        'sullo schermo', () {
      for (final devices in [
        [_iphone, _legacy],
        [_legacy],
      ]) {
        expect(
          _refusal(
            _decide(
              _stream(id: 'legacy', token: 'WXYZ6789'),
              devices: devices,
            ),
          ),
          HandshakeRefusal.unknownDevice,
          reason: [for (final d in devices) d.id].join(', '),
        );
      }
    });

    test('desktop che non ascolta dai telefoni: notListening', () {
      expect(
        _refusal(_decide(_stream(), listening: false)),
        HandshakeRefusal.notListening,
      );
    });

    test('formato sbagliato: wrongFormat, prima di notListening', () {
      expect(
        _refusal(_decide(_stream(rate: 44100), listening: false)),
        HandshakeRefusal.wrongFormat,
      );
    });

    test('ogni formato sbagliato: wrongFormat, non ricampionato', () {
      for (final wrong in [
        {..._stream(), 'rate': 44100},
        {..._stream(), 'channels': 2},
        {..._stream(), 'format': 'f32le'},
        {..._stream()}..remove('rate'),
        {..._stream()}..remove('format'),
      ]) {
        expect(
          _refusal(_decide(wrong)),
          HandshakeRefusal.wrongFormat,
          reason: '$wrong',
        );
      }
    });

    test('il formato si legge anche come stringa o maiuscolo', () {
      expect(
        _decide({..._stream(), 'rate': '16000', 'format': 'S16LE'}),
        isA<StreamAccepted>(),
      );
    });

    test('«occupato» solo dopo la credenziale: a uno sconosciuto non si '
        'dice che qualcuno sta parlando', () {
      expect(
        _refusal(_decide(_stream(token: 'x' * 43), streaming: '0badf00d')),
        HandshakeRefusal.unknownDevice,
      );
      expect(
        _refusal(
          _decide({
            'code': 'ZZZZ9999',
            'rate': requiredSampleRate,
            'channels': requiredChannels,
            'format': requiredFormat,
          }, streaming: '0badf00d'),
        ),
        HandshakeRefusal.wrongCode,
      );
    });

    test('un altro dispositivo trasmette già: alreadyStreaming', () {
      expect(
        _refusal(_decide(_stream(), streaming: '0badf00d')),
        HandshakeRefusal.alreadyStreaming,
      );
    });

    test('lo stesso dispositivo che torna mentre il suo flusso vecchio è '
        'ancora aperto: lo sostituisce', () {
      // Dopo un salto di rete il socket vecchio resta mezzo aperto finché
      // il ping non scade: era «un altro dispositivo sta già trasmettendo».
      final d = _decide(_stream(), streaming: '7f3a9c1e');
      expect(d, isA<StreamAccepted>());
      expect((d as StreamAccepted).replacesStream, isTrue);
      expect(
        (_decide(_stream()) as StreamAccepted).replacesStream,
        isFalse,
        reason: 'col posto libero non c\'è niente da sostituire',
      );
    });

    test('lo stesso dispositivo con un formato sbagliato non toglie il '
        'flusso che ha', () {
      expect(
        _refusal(_decide(_stream(rate: 44100), streaming: '7f3a9c1e')),
        HandshakeRefusal.wrongFormat,
      );
    });

    test('appaiare mentre un altro trasmette resta possibile', () {
      expect(_decide(_pair(), streaming: '0badf00d'), isA<PairAccepted>());
    });
  });

  group('sessione dati', () {
    test('token giusto: SessionAccepted, anche se il flusso è occupato o '
        'l\'orecchio spento (la sessione non è audio)', () {
      final d = _decide(_session(), streaming: '0badf00d', listening: false);
      expect(d, isA<SessionAccepted>());
      expect((d as SessionAccepted).device.id, '7f3a9c1e');
    });

    test('token sbagliato o id sconosciuto: unknownDevice, uguali', () {
      expect(
        _refusal(_decide(_session(token: 'x' * 43))),
        HandshakeRefusal.unknownDevice,
      );
      expect(
        _refusal(_decide(_session(id: '0badf00d'))),
        HandshakeRefusal.unknownDevice,
      );
    });

    test('il legacy non apre sessioni, nemmeno da solo con un invito sullo '
        'schermo', () {
      for (final devices in [
        [_iphone, _legacy],
        [_legacy],
      ]) {
        expect(
          _refusal(
            _decide(
              _session(id: 'legacy', token: 'WXYZ6789'),
              devices: devices,
            ),
          ),
          HandshakeRefusal.unknownDevice,
          reason: [for (final d in devices) d.id].join(', '),
        );
      }
    });

    test('l\'invito non basta: la sessione vuole il token', () {
      expect(
        _refusal(_decide({..._session(), 'token': 'ABCD2345'})),
        HandshakeRefusal.unknownDevice,
      );
    });

    test('già $maxSessionsPerDevice sessioni del dispositivo: la più '
        'vecchia lascia il posto, invece di un sessionLimit', () {
      // Due salti di rete in dieci secondi lasciavano due sessioni mezze
      // aperte, e il telefono si sentiva dire di chiudere l'app altrove.
      expect(maxSessionsPerDevice, 2);
      final under = _decide(_session(), sessionsOfDevice: 1);
      expect((under as SessionAccepted).replacesOldest, isFalse);
      final full = _decide(_session(), sessionsOfDevice: 2);
      expect((full as SessionAccepted).replacesOldest, isTrue);
    });

    test('già $maxSessionsTotal sessioni in tutto: sessionLimit per chi ne '
        'aprirebbe una in più', () {
      expect(maxSessionsTotal, 6);
      expect(_decide(_session(), sessionsTotal: 5), isA<SessionAccepted>());
      expect(
        _refusal(_decide(_session(), sessionsOfDevice: 1, sessionsTotal: 6)),
        HandshakeRefusal.sessionLimit,
      );
      // Al suo limite il dispositivo sostituisce una sua: il totale non
      // cresce.
      final own = _decide(_session(), sessionsOfDevice: 2, sessionsTotal: 6);
      expect((own as SessionAccepted).replacesOldest, isTrue);
    });

    test('il limite si dice solo dopo la credenziale', () {
      expect(
        _refusal(
          _decide(
            _session(token: 'x' * 43),
            sessionsOfDevice: 2,
            sessionsTotal: 6,
          ),
        ),
        HandshakeRefusal.unknownDevice,
      );
    });
  });

  group('v1, l\'app Android di prima: non entra più', () {
    Map<String, Object?> v1(String code) => {
      'code': code,
      'device': 'Pixel 6',
      'rate': requiredSampleRate,
      'channels': requiredChannels,
      'format': requiredFormat,
    };

    test('il codice del legacy non trasmette più: wrongCode', () {
      // Viaggiava senza l'impronta del computer ed era insieme invito e
      // password: giusto o no, non apre niente.
      expect(_refusal(_decide(v1('wxyz-6789'))), HandshakeRefusal.wrongCode);
      expect(
        _refusal(_decide(v1('WXYZ6789'), devices: [_legacy])),
        HandshakeRefusal.wrongCode,
        reason: 'nemmeno col legacy da solo e un invito sullo schermo',
      );
    });

    test('il token di un dispositivo v2 non vale come codice v1', () {
      expect(_refusal(_decide(v1(_iphone.token))), HandshakeRefusal.wrongCode);
      // Nemmeno con id e token accanto: senza `v` né `type` è v1.
      expect(
        _refusal(
          _decide({
            ...v1(_iphone.token),
            'deviceId': _iphone.id,
            'token': _iphone.token,
          }),
        ),
        HandshakeRefusal.wrongCode,
      );
    });

    test('senza legacy: wrongCode', () {
      expect(
        _refusal(_decide(v1('WXYZ6789'), devices: [_iphone])),
        HandshakeRefusal.wrongCode,
      );
    });
  });

  group('il resto', () {
    test(
      'niente collegato e nessun invito: notPaired, qualunque cosa arrivi',
      () {
        expect(
          _refusal(_decide(_stream(), devices: [], noInvite: true)),
          HandshakeRefusal.notPaired,
        );
        expect(
          _refusal(_decide('rumore', devices: [], noInvite: true)),
          HandshakeRefusal.notPaired,
        );
      },
    );

    test('i soli legacy e nessun invito: notPaired, qualunque cosa arrivi', () {
      // Una riga legacy resta nell'elenco perché la persona la tolga: non è
      // un consenso, e uno sconosciuto non deve sapere che c'è.
      for (final payload in <Object?>[
        {
          'code': 'WXYZ6789',
          'device': 'Pixel 6',
          'rate': requiredSampleRate,
          'channels': requiredChannels,
          'format': requiredFormat,
        },
        _stream(id: 'legacy', token: 'WXYZ6789'),
        _session(id: 'legacy', token: 'WXYZ6789'),
        _pair(),
        'rumore',
      ]) {
        expect(
          _refusal(_decide(payload, devices: [_legacy], noInvite: true)),
          HandshakeRefusal.notPaired,
          reason: '$payload',
        );
      }
    });

    test('non una mappa, versione ignota o tipo ignoto: malformed', () {
      for (final junk in [
        null,
        'rumore',
        42,
        <int>[1, 2, 3],
      ]) {
        expect(
          _refusal(_decide(junk)),
          HandshakeRefusal.malformed,
          reason: '$junk',
        );
      }
      expect(
        _refusal(_decide({'v': 3, 'type': 'stream'})),
        HandshakeRefusal.malformed,
      );
      expect(
        _refusal(_decide({'v': 2, 'type': 'shell'})),
        HandshakeRefusal.malformed,
      );
    });

    test(
      'il rifiuto viaggia col nome per il codice e il testo per chi legge',
      () {
        expect(HandshakeRefusal.unknownDevice.reply, {
          'ok': false,
          'refusal': 'unknownDevice',
          'reason': HandshakeRefusal.unknownDevice.message,
        });
      },
    );
  });

  group('un primo messaggio ostile: una decisione, mai un\'eccezione', () {
    // Prima decideLink lanciava, e il server lasciava il socket aperto fuori
    // dal tempo e dai posti in attesa: `{"v": 1e999}` (infinito, toInt()
    // lancia) o una lista annidata in un campo di testo (toString() finisce
    // lo stack). Un payload ostile non si stampa mai, nemmeno nei `reason`.

    /// Cosa ha deciso, in parole confrontabili, o cosa ha lanciato.
    String outcome(Object? payload, {List<LinkedDevice>? devices}) {
      final LinkDecision d;
      try {
        d = _decide(payload, devices: devices);
      } catch (e) {
        return 'lancia ${e.runtimeType}';
      }
      return switch (d) {
        LinkRefused(:final refusal) => 'rifiutato: ${refusal.name}',
        PairAccepted(:final reuseDeviceId, :final name, :final platform) =>
          'appaiato: $reuseDeviceId, $name, ${platform.name}',
        StreamAccepted(:final device, :final label) =>
          'flusso: ${device.id}, $label',
        SessionAccepted(:final device) => 'sessione: ${device.id}',
        UploadAccepted(:final device, :final name) =>
          'invio: ${device.id}, $name',
      };
    }

    Map<String, Object?> v1() => {
      'code': 'WXYZ6789',
      'device': 'Pixel 6',
      'rate': requiredSampleRate,
      'channels': requiredChannels,
      'format': requiredFormat,
    };

    const textFields = [
      'type',
      'deviceId',
      'token',
      'invite',
      'device',
      'platform',
      'format',
    ];

    test(
      'la versione è solo un intero: un numero che non lo è (1e999, NaN, '
      '2.5) non è la v1 ed è malformed, e 2.5 non vale più 2; una lista, '
      'una mappa o un booleano restano, come prima, una versione assente',
      () {
        // Il JSON legge 1e999 come infinito.
        final infinite = jsonDecode('{"v": 1e999}') as Map<String, dynamic>;
        expect(infinite['v'], double.infinity);
        expect(outcome(infinite), 'rifiutato: malformed');
        expect(outcome(jsonDecode('{"v": -1e999}')), 'rifiutato: malformed');

        final notIntegers = <String, Object?>{
          'infinito': double.infinity,
          'meno infinito': double.negativeInfinity,
          'NaN': double.nan,
          '2.5': 2.5,
        };
        final notNumbers = <String, Object?>{
          'lista': [2],
          'mappa': {'v': 2},
          'vero': true,
          'falso': false,
          'lista annidata': _deepList(),
        };
        for (final MapEntry(key: label, value: v) in {
          ...notIntegers,
          ...notNumbers,
        }.entries) {
          for (final MapEntry(key: kind, value: base) in {
            'appaiamento': _pair(),
            'flusso': _stream(),
            'sessione': _session(),
          }.entries) {
            // Una credenziale giusta non salva una versione illeggibile: con
            // 2.5 prima entrava come una v2.
            expect(
              outcome({...base, 'v': v}),
              'rifiutato: malformed',
              reason: '$kind, v $label',
            );
          }
          expect(
            outcome({'v': v}),
            notIntegers.containsKey(label)
                ? 'rifiutato: malformed'
                : 'rifiutato: wrongCode',
            reason: 'solo v $label',
          );
        }

        // Un intero scritto da un altro encoder o come stringa resta la v2.
        for (final v in <Object?>[2, 2.0, '2']) {
          expect(
            outcome({..._session(), 'v': v}),
            'sessione: 7f3a9c1e',
            reason: 'v $v',
          );
        }
      },
    );

    test('frequenza e canali sono solo interi: 16000.5 non è 16000, e '
        'l\'infinito non lancia; 16000.0 e "16000" passano come prima', () {
      for (final MapEntry(key: label, value: wrong) in <String, Object?>{
        'rate 16000.5': {..._stream(), 'rate': 16000.5},
        'rate infinito': {..._stream(), 'rate': double.infinity},
        'rate NaN': {..._stream(), 'rate': double.nan},
        'rate lista': {..._stream(), 'rate': _deepList()},
        'channels 1.5': {..._stream(), 'channels': 1.5},
        'channels meno infinito': {
          ..._stream(),
          'channels': double.negativeInfinity,
        },
      }.entries) {
        expect(outcome(wrong), 'rifiutato: wrongFormat', reason: label);
      }
      expect(
        outcome({..._stream(), 'rate': 16000.0, 'channels': 1.0}),
        'flusso: 7f3a9c1e, iPhone di Genna',
      );
      expect(
        outcome({..._stream(), 'rate': '16000', 'channels': '1'}),
        'flusso: 7f3a9c1e, iPhone di Genna',
      );
    });

    test('una lista annidata cinquemila volte (e trentamila) in ogni campo '
        'di testo, per ogni tipo e per la v1: mai un\'eccezione; il tipo è '
        'malformed, ogni altro campo vale come assente', () {
      for (final depth in [5000, _overflowDepth]) {
        for (final MapEntry(key: kind, value: base) in {
          'appaiamento': _pair(deviceId: '7f3a9c1e'),
          'flusso': _stream(),
          'sessione': _session(),
          'v1': v1(),
        }.entries) {
          for (final field in textFields) {
            final hostile = {...base, field: _deepList(depth)};
            final absent = {...base}..remove(field);
            expect(
              outcome(hostile),
              // Un tipo mandato che non è testo non è nessun tipo
              // conosciuto: nemmeno la v1, che il tipo non lo mandava.
              field == 'type' ? 'rifiutato: malformed' : outcome(absent),
              reason: '$kind, $field, $depth livelli',
            );
          }
        }
      }
    });

    test('uno sconosciuto con un valore ostile in qualunque campo: sempre un '
        'rifiuto, per ogni tipo e per la v1', () {
      final hostileValues = <String, Object?>{
        'lista annidata': _deepList(),
        'lista annidata trentamila volte': _deepList(_overflowDepth),
        'mappa annidata': _deepMap(),
        'infinito': double.infinity,
        'NaN': double.nan,
        'enorme': 1e300,
        'stringa vuota': '',
        'unicode': '7f3a9c1e\u200b🙂\u202e',
        'numero come stringa': '16000',
      };
      for (final MapEntry(key: kind, value: base) in {
        'appaiamento con l\'invito sbagliato': _pair(invite: 'ZZZZ9999'),
        'flusso col token sbagliato': _stream(token: 'x' * 43),
        'sessione col token sbagliato': _session(token: 'x' * 43),
        'v1': v1(),
      }.entries) {
        for (final field in [...textFields, 'v', 'rate', 'channels']) {
          for (final MapEntry(key: label, value: value)
              in hostileValues.entries) {
            for (final devices in [
              [_iphone, _legacy],
              [_legacy],
            ]) {
              final said = outcome({...base, field: value}, devices: devices);
              expect(
                said,
                startsWith('rifiutato: '),
                reason: '$kind, $field: $label (${devices.length} disp.)',
              );
            }
          }
        }
      }
    });
  });

  group('segreti', () {
    test('token: 43 caratteri base64url, diversi a ogni chiamata', () {
      final a = generateDeviceToken();
      expect(a, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
      expect(generateDeviceToken(), isNot(a));
    });

    test('id: 8 cifre esadecimali', () {
      expect(
        generateDeviceId(random: Random(1)),
        matches(RegExp(r'^[0-9a-f]{8}$')),
      );
    });

    test('invito: scade dopo dieci minuti esatti', () {
      final invite = PairingInvite.generate(now: _now);
      expect(invite.code, hasLength(pairingCodeLength));
      expect(
        invite.isValidAt(_now.add(const Duration(minutes: 9, seconds: 59))),
        isTrue,
      );
      expect(invite.isValidAt(_now.add(pairingInviteTtl)), isFalse);
      expect(
        invite.remainingAt(_now.add(const Duration(hours: 1))),
        Duration.zero,
      );
    });
  });

  group('LinkedDevice in JSON', () {
    test('andata e ritorno', () {
      final seen = _iphone.copyWith(lastSeenAt: _now);
      final back = LinkedDevice.fromJson(seen.toJson())!;
      expect(back.id, seen.id);
      expect(back.token, seen.token);
      expect(back.platform, DevicePlatform.ios);
      expect(back.lastSeenAt, _now);
      expect(back.legacy, isFalse);
    });

    test('canRunAgent: spento di default, e un JSON di prima resta spento', () {
      expect(_iphone.canRunAgent, isFalse);
      final json = _iphone.toJson()..remove('canRunAgent');
      expect(LinkedDevice.fromJson(json)!.canRunAgent, isFalse);
    });

    test('canRunAgent: acceso fa andata e ritorno e sopravvive a copyWith', () {
      final on = _iphone.copyWith(canRunAgent: true);
      expect(on.canRunAgent, isTrue);
      expect(LinkedDevice.fromJson(on.toJson())!.canRunAgent, isTrue);
      expect(on.copyWith(name: 'altro').canRunAgent, isTrue);
      expect(on.copyWith(lastSeenAt: _now).canRunAgent, isTrue);
    });

    test('canRunAgent: solo un true vero lo accende', () {
      for (final junk in ['true', 1, 'yes', null]) {
        final json = _iphone.toJson()..['canRunAgent'] = junk;
        expect(
          LinkedDevice.fromJson(json)!.canRunAgent,
          isFalse,
          reason: '$junk',
        );
      }
    });

    test('senza token o senza id non è un dispositivo', () {
      expect(LinkedDevice.fromJson({'id': 'a', 'name': 'x'}), isNull);
      expect(LinkedDevice.fromJson({'token': 'a', 'name': 'x'}), isNull);
    });

    test('piattaforma sconosciuta: other, non un errore', () {
      expect(
        LinkedDevice.fromJson({
          'id': 'a',
          'token': 'b',
          'platform': 'tv',
        })!.platform,
        DevicePlatform.other,
      );
    });
  });
}
