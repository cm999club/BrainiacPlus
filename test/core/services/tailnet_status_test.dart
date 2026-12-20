import 'dart:io';

import 'package:brainiac_plus/core/services/tailnet_status.dart';
import 'package:flutter_test/flutter_test.dart';

/// Il JSON vero di `tailscale status --json` su questa macchina, ridotto
/// ai campi che leggiamo: il formato è di qualcun altro e può cambiare.
const _running = '''
{
  "BackendState": "Running",
  "Self": {
    "HostName": "Nebula",
    "Online": true,
    "KeyExpiry": "2026-11-29T07:31:16Z",
    "TailscaleIPs": ["100.75.199.14"]
  },
  "Peer": {
    "nodekey:aaa": {"HostName": "999", "Online": false},
    "nodekey:bbb": {"HostName": "tablet", "Online": true}
  }
}
''';

void main() {
  group('parseTailnetStatus', () {
    test('legge nome, scadenza e dispositivi da una tailnet viva', () {
      final health = parseTailnetStatus(_running);

      expect(health.active, isTrue);
      expect(health.selfName, 'Nebula');
      expect(health.keyExpiry, DateTime.utc(2026, 11, 29, 7, 31, 16));
      expect(health.totalPeers, 2);
      expect(health.onlinePeers, 1);
    });

    test('un indirizzo 100.x con il tunnel fermo NON è una tailnet attiva', () {
      // Il caso che rende l'avviso necessario: l'interfaccia esiste ancora,
      // ma il QR che promette «da ovunque» non porterebbe da nessuna parte.
      final stopped = _running.replaceAll('"Running"', '"Stopped"');
      expect(parseTailnetStatus(stopped).active, isFalse);

      final loggedOut = _running.replaceAll(
        '"Online": true',
        '"Online": false',
      );
      expect(parseTailnetStatus(loggedOut).active, isFalse);
    });

    test('JSON rotto o vuoto è «nessuna tailnet», non un errore', () {
      expect(parseTailnetStatus('non json').active, isFalse);
      expect(parseTailnetStatus('[]').active, isFalse);
      expect(parseTailnetStatus('{}').active, isFalse);
    });
  });

  group('scadenza della chiave', () {
    final health = parseTailnetStatus(_running);

    test('avvisa nelle ultime tre settimane, non prima', () {
      // Tre mesi prima: nessun allarme da imparare a ignorare.
      expect(health.expiringSoon(now: DateTime.utc(2026, 9, 5)), isFalse);
      expect(health.daysToExpiry(now: DateTime.utc(2026, 9, 5)), 85);

      // Dieci giorni prima: c'è ancora tempo per farci qualcosa.
      expect(health.expiringSoon(now: DateTime.utc(2026, 11, 19)), isTrue);
      expect(health.daysToExpiry(now: DateTime.utc(2026, 11, 19)), 10);
    });

    test('senza scadenza dichiarata non si inventa un allarme', () {
      const forever = TailnetHealth(active: true, selfName: 'x');
      expect(forever.daysToExpiry(), isNull);
      expect(forever.expiringSoon(), isFalse);
    });
  });

  group('readTailnetHealth', () {
    test('tailscale assente o in errore è «nessuna tailnet»', () async {
      final missing = await readTailnetHealth(
        run: (_, _) async => throw const ProcessException('tailscale', []),
      );
      expect(missing.active, isFalse);

      final failed = await readTailnetHealth(
        run: (_, _) async => ProcessResult(0, 1, '', 'not logged in'),
      );
      expect(failed.active, isFalse);
    });

    test('legge lo stato quando il comando risponde', () async {
      final health = await readTailnetHealth(
        run: (_, _) async => ProcessResult(0, 0, _running, ''),
      );
      expect(health.active, isTrue);
      expect(health.selfName, 'Nebula');
    });
  });
}
