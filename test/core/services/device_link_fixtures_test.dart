import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_protocol.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/pairing_link.dart';
import 'package:flutter_test/flutter_test.dart';

/// Le stesse fixture leggono i test Swift dell'app iPhone: se Dart e Swift
/// divergono sul protocollo, ha ragione la fixture.
const _dir = 'mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures';

Map<String, dynamic> _read(String name) =>
    jsonDecode(File('$_dir/$name').readAsStringSync()) as Map<String, dynamic>;

void main() {
  final context = _read('context.json');
  final now = DateTime.parse(context['now'] as String);
  final invite = PairingInvite(
    code: context['invite']['code'] as String,
    expiresAt: DateTime.parse(context['invite']['expiresAt'] as String),
  );
  final devices = [
    for (final d in context['devices'] as List)
      LinkedDevice.fromJson(Map<String, dynamic>.from(d as Map))!,
  ];

  group('richieste', () {
    for (final name in [
      'pair_request.json',
      'repair_request.json',
      'pair_expired_invite.json',
      'stream_request.json',
      'stream_unknown_device.json',
      'session_request.json',
      'session_unknown_device.json',
      'v1_request.json',
    ]) {
      test(name, () {
        final fixture = _read(name);
        final expected = fixture['expect'] as Map<String, dynamic>;
        final decision = decideLink(
          payload: fixture['message'],
          devices: devices,
          invite: invite,
          now: now,
        );
        switch (expected['decision']) {
          case 'pair':
            decision as PairAccepted;
            expect(decision.name, expected['name']);
            expect(decision.platform.name, expected['platform']);
            expect(decision.reuseDeviceId, expected['reuseDeviceId']);
          case 'stream':
            decision as StreamAccepted;
            expect(decision.device.id, expected['deviceId']);
            expect(decision.label, expected['label']);
          case 'session':
            decision as SessionAccepted;
            expect(decision.device.id, expected['deviceId']);
          case 'refused':
            expect((decision as LinkRefused).refusal.name, expected['refusal']);
          default:
            fail('decision sconosciuta nella fixture: ${expected['decision']}');
        }
      });
    }
  });

  group('risposte', () {
    test('paired_reply.json è ciò che il desktop manda', () {
      final message = _read('paired_reply.json')['message'];
      expect(
        pairedReply(
          deviceId: message['deviceId'] as String,
          token: message['token'] as String,
          desktop: message['desktop'] as String,
        ),
        message,
      );
    });

    test('refusal_reply.json è ciò che il desktop manda', () {
      final message = _read('refusal_reply.json')['message'];
      final refusal = HandshakeRefusal.byName(message['refusal'] as String)!;
      expect(refusal.reply, message);
    });
  });

  group('sessione dati', () {
    test('session_request.json è ciò che il telefono manda', () {
      final message = _read('session_request.json')['message'];
      expect(
        sessionHello(
          deviceId: message['deviceId'] as String,
          token: message['token'] as String,
        ),
        message,
      );
    });

    test('session_call.json è la richiesta che il telefono scrive', () {
      final message = _read('session_call.json')['message'];
      expect(
        sessionCallFrame(
          message['id'] as int,
          message['method'] as String,
          Map<String, Object?>.from(message['params'] as Map),
        ),
        message,
      );
    });

    test('session_result.json è la risposta che il desktop manda', () {
      final message = _read('session_result.json')['message'];
      expect(
        sessionResultFrame(
          message['id'] as int,
          Map<String, Object?>.from(message['result'] as Map),
        ),
        message,
      );
    });

    test('session_error.json è il rifiuto che il desktop manda', () {
      final message = _read('session_error.json')['message'];
      expect(
        sessionErrorFrame(
          message['id'] as int,
          message['error'] as String,
          message['reason'] as String,
        ),
        message,
      );
    });

    test('session_event_delta.json è l\'evento che il desktop spinge', () {
      final message = _read('session_event_delta.json')['message'];
      expect(
        sessionEventFrame(
          message['event'] as String,
          Map<String, Object?>.from(message['data'] as Map),
        ),
        message,
      );
    });

    test('session_chat_send_follow.json è la scrittura con follow', () {
      final message = _read('session_chat_send_follow.json')['message'];
      expect(
        sessionCallFrame(
          message['id'] as int,
          message['method'] as String,
          Map<String, Object?>.from(message['params'] as Map),
        ),
        message,
      );
    });

    test('session_chat_not_active.json è il rifiuto notActive', () {
      final message = _read('session_chat_not_active.json')['message'];
      expect(
        sessionErrorFrame(
          message['id'] as int,
          message['error'] as String,
          message['reason'] as String,
        ),
        message,
      );
    });

    test('un errore interno non dice niente di più del codice', () {
      expect(sessionErrorFrame(3, 'internal'), {
        'id': 3,
        'ok': false,
        'error': 'internal',
      });
    });
  });

  group('link del QR', () {
    for (final name in ['link_v2.json', 'link_v1.json', 'link_v2_relay.json']) {
      test(name, () {
        final fixture = _read(name);
        final expected = fixture['expect'] as Map<String, dynamic>;
        final link = parsePairingLink(fixture['link'] as String)!;
        expect(link.host, expected['host']);
        expect(link.port, expected['port']);
        expect(link.invite, expected['invite']);
        expect(link.isV2 ? null : link.code, expected['code']);
        expect(link.alternates, expected['alternates']);
        expect(link.fingerprint, expected['fingerprint']);
        // Il desktop scrive esattamente il link della fixture.
        expect(buildPairingLink(link), fixture['link']);
        if (expected.containsKey('relayBase')) {
          expect(link.relay?.base.toString(), expected['relayBase']);
          expect(link.relay?.room, expected['relayRoom']);
        }
      });
    }
  });
}
