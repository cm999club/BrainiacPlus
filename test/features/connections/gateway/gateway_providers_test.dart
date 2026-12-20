import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/config/app_version.dart';
import 'package:brainiac_plus/core/gateway/gateway_client.dart';
import 'package:brainiac_plus/core/gateway/gateway_process.dart';
import 'package:brainiac_plus/features/connections/gateway/gateway_providers.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/gateway/fake_gateway_process.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }

  void put(ExtendedAppSettings s) => state = s;
}

GatewayClient _client(
  String id, {
  DateTime? lastSeenAt,
  String? name,
  GatewayClientKind kind = GatewayClientKind.other,
  String? token,
}) => GatewayClient(
  id: id,
  name: name ?? 'Altro',
  kind: kind,
  tokenSha256: gatewayTokenSha256(token ?? 'bpgw_segreto_$id'),
  createdAt: DateTime(2026, 11, 20),
  lastSeenAt: lastSeenAt,
  permissions: const GatewayPermissions(socialPublish: true),
);

/// La forma di un JSON: chiavi e tipi dei valori, senza i valori.
Object? _shape(Object? v) => switch (v) {
  Map() => {for (final e in v.entries) e.key: _shape(e.value)},
  List() => [if (v.isNotEmpty) _shape(v.first)],
  String() => 'string',
  bool() => 'bool',
  num() => 'number',
  _ => v.runtimeType.toString(),
};

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  late Directory tmp;
  late List<FakeGatewayProcess> spawned;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('gwprov_test_');
    File('${tmp.path}/brainiac-gateway').writeAsStringSync('#!/bin/sh\n');
    spawned = [];
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  (ProviderContainer, _Seed) make(List<GatewayClient> clients) {
    late _Seed seed;
    final c = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => seed = _Seed(ExtendedAppSettings(gatewayClients: clients)),
        ),
        gatewayHomeProvider.overrideWithValue(tmp.path),
        gatewayStarterProvider.overrideWithValue((exe, args) async {
          final p = FakeGatewayProcess();
          spawned.add(p);
          return p;
        }),
        gatewayBinaryPathProvider.overrideWithValue(
          '${tmp.path}/brainiac-gateway',
        ),
        gatewayLogFileProvider.overrideWithValue(
          File('${tmp.path}/logs/gateway.log'),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.read(extendedSettingsProvider);
    return (c, seed);
  }

  const hello = {
    'jsonrpc': '2.0',
    'id': 1,
    'method': 'hello',
    'params': {'protocol': 1, 'gateway': '0.1.0'},
  };

  void writeCodeToken(String token) {
    final f = File(gatewayClaudeCodeTokenPath(tmp.path))
      ..createSync(recursive: true);
    f.writeAsStringSync('$token\n');
  }

  void writeDesktopToken(String token) {
    final f = File(gatewayClaudeDesktopTokenPath(tmp.path))
      ..createSync(recursive: true);
    f.writeAsStringSync('$token\n');
  }

  File legacyDesktopFile([String content = 'bpgw_old_desktop\n']) =>
      File(gatewayDesktopTokenPath(tmp.path))
        ..createSync(recursive: true)
        ..writeAsStringSync(content);

  group('legacy Claude Code registrations', () {
    test(
      'are revoked at startup, before the gateway starts, with a notice',
      () async {
        writeDesktopToken('bpgw_desk');
        final (c, _) = make([
          _client('old', kind: GatewayClientKind.claudeCode),
          _client(
            'desk',
            kind: GatewayClientKind.claudeDesktop,
            token: 'bpgw_desk',
          ),
        ]);
        c.read(gatewaySyncProvider);
        await _settle();
        final s = c.read(extendedSettingsProvider);
        expect(s.gatewayClients.map((x) => x.id), ['desk']);
        expect(s.gatewayLegacyRevoked, isTrue);
        expect(spawned, hasLength(1), reason: 'Desktop keeps the gateway up');
        spawned.single.say(hello);
        await _settle();
        final set = spawned.single.written.firstWhere(
          (m) => m['method'] == 'clients.set',
        );
        final sent = (set['params']! as Map)['clients']! as List;
        expect(sent.map((e) => (e as Map)['id']), ['desk']);
      },
    );

    test('only a legacy client: nothing starts', () async {
      final (c, _) = make([_client('old', kind: GatewayClientKind.claudeCode)]);
      c.read(gatewaySyncProvider);
      await _settle();
      expect(c.read(extendedSettingsProvider).gatewayClients, isEmpty);
      expect(c.read(extendedSettingsProvider).gatewayLegacyRevoked, isTrue);
      expect(spawned, isEmpty);
    });

    test(
      'a bridge client matching claude-code.token is kept, no notice',
      () async {
        writeCodeToken('bpgw_valido');
        final (c, _) = make([
          _client(
            'ok',
            kind: GatewayClientKind.claudeCode,
            token: 'bpgw_valido',
          ),
        ]);
        c.read(gatewaySyncProvider);
        await _settle();
        final s = c.read(extendedSettingsProvider);
        expect(s.gatewayClients.map((x) => x.id), ['ok']);
        expect(s.gatewayLegacyRevoked, isFalse);
        expect(spawned, hasLength(1));
      },
    );

    test(
      'a Claude Code client whose hash differs from the file is revoked',
      () async {
        writeCodeToken('bpgw_nuovo');
        final (c, _) = make([
          _client(
            'old',
            kind: GatewayClientKind.claudeCode,
            token: 'bpgw_vecchio',
          ),
        ]);
        c.read(gatewaySyncProvider);
        await _settle();
        expect(c.read(extendedSettingsProvider).gatewayClients, isEmpty);
        expect(c.read(extendedSettingsProvider).gatewayLegacyRevoked, isTrue);
      },
    );

    test('a line appended to the token file (a remember by an old '
        'brainiac-mcp) does not revoke a valid client', () async {
      File(gatewayClaudeCodeTokenPath(tmp.path))
        ..createSync(recursive: true)
        ..writeAsBytesSync([
          ...'bpgw_valido\n- [2026-11-24] un fatto\n'.codeUnits,
          ...List.filled(5000, 0x61),
          0xFF,
        ]);
      File(gatewayClaudeDesktopTokenPath(tmp.path))
        ..createSync(recursive: true)
        ..writeAsStringSync('bpgw_desk\n- [2026-11-24] un fatto\n');
      final (c, _) = make([
        _client('ok', kind: GatewayClientKind.claudeCode, token: 'bpgw_valido'),
        _client(
          'desk',
          kind: GatewayClientKind.claudeDesktop,
          token: 'bpgw_desk',
        ),
      ]);
      c.read(gatewaySyncProvider);
      await _settle();
      final s = c.read(extendedSettingsProvider);
      expect(s.gatewayClients.map((x) => x.id), ['ok', 'desk']);
      expect(s.gatewayLegacyRevoked, isFalse);
      expect(s.gatewayDesktopLegacyRevoked, isFalse);
    });

    test('a Claude Code client is not judged by the Desktop file', () async {
      writeDesktopToken('bpgw_desk');
      writeCodeToken('bpgw_code');
      final (c, _) = make([
        _client('code', kind: GatewayClientKind.claudeCode, token: 'bpgw_code'),
        _client(
          'desk',
          kind: GatewayClientKind.claudeDesktop,
          token: 'bpgw_desk',
        ),
      ]);
      c.read(gatewaySyncProvider);
      await _settle();
      final s = c.read(extendedSettingsProvider);
      expect(s.gatewayClients.map((x) => x.id), ['code', 'desk']);
      expect(s.gatewayLegacyRevoked, isFalse);
      expect(s.gatewayDesktopLegacyRevoked, isFalse);
    });
  });

  group('legacy Claude Desktop registrations', () {
    test(
      'a Desktop client with desktop.token present is revoked, the file '
      'deleted, the Desktop notice raised (the Code one stays down)',
      () async {
        final old = legacyDesktopFile();
        final (c, _) = make([
          _client('desk', kind: GatewayClientKind.claudeDesktop),
        ]);
        c.read(gatewaySyncProvider);
        await _settle();
        final s = c.read(extendedSettingsProvider);
        expect(s.gatewayClients, isEmpty);
        expect(s.gatewayDesktopLegacyRevoked, isTrue);
        expect(s.gatewayLegacyRevoked, isFalse);
        expect(old.existsSync(), isFalse);
        expect(spawned, isEmpty, reason: 'nothing left to serve');
      },
    );

    test('a Desktop client with no claude-desktop.token is revoked', () async {
      final (c, _) = make([
        _client('desk', kind: GatewayClientKind.claudeDesktop),
      ]);
      c.read(gatewaySyncProvider);
      await _settle();
      expect(c.read(extendedSettingsProvider).gatewayClients, isEmpty);
      expect(
        c.read(extendedSettingsProvider).gatewayDesktopLegacyRevoked,
        isTrue,
      );
    });

    test('a Desktop client matching claude-desktop.token is kept, no notice; '
        'the old file still goes', () async {
      writeDesktopToken('bpgw_new_desktop');
      final old = legacyDesktopFile();
      final (c, _) = make([
        _client(
          'desk',
          kind: GatewayClientKind.claudeDesktop,
          token: 'bpgw_new_desktop',
        ),
      ]);
      c.read(gatewaySyncProvider);
      await _settle();
      final s = c.read(extendedSettingsProvider);
      expect(s.gatewayClients.map((x) => x.id), ['desk']);
      expect(s.gatewayDesktopLegacyRevoked, isFalse);
      expect(old.existsSync(), isFalse);
      expect(
        File(gatewayClaudeDesktopTokenPath(tmp.path)).existsSync(),
        isTrue,
      );
      expect(spawned, hasLength(1));
    });

    test(
      'a Desktop client with another hash than the file is revoked',
      () async {
        writeDesktopToken('bpgw_new_desktop');
        final (c, _) = make([
          _client(
            'desk',
            kind: GatewayClientKind.claudeDesktop,
            token: 'bpgw_stale',
          ),
        ]);
        c.read(gatewaySyncProvider);
        await _settle();
        expect(c.read(extendedSettingsProvider).gatewayClients, isEmpty);
        expect(
          c.read(extendedSettingsProvider).gatewayDesktopLegacyRevoked,
          isTrue,
        );
      },
    );

    test('desktop.token as a link: the link goes, the target stays', () async {
      final target = File('${tmp.path}/elsewhere.txt')
        ..writeAsStringSync('precious');
      final link = Link(gatewayDesktopTokenPath(tmp.path))
        ..createSync(target.path, recursive: true);
      final (c, _) = make([
        _client('desk', kind: GatewayClientKind.claudeDesktop),
      ]);
      c.read(gatewaySyncProvider);
      await _settle();
      expect(
        FileSystemEntity.typeSync(link.path, followLinks: false),
        FileSystemEntityType.notFound,
      );
      expect(target.readAsStringSync(), 'precious');
    });

    test('the migration is idempotent across restarts', () async {
      legacyDesktopFile();
      final (c1, _) = make([
        _client('desk', kind: GatewayClientKind.claudeDesktop),
      ]);
      c1.read(gatewaySyncProvider);
      await _settle();
      expect(
        c1.read(extendedSettingsProvider).gatewayDesktopLegacyRevoked,
        isTrue,
      );
      // Second start: a fresh Desktop client written by the card.
      SharedPreferences.setMockInitialValues({});
      writeDesktopToken('bpgw_fresh');
      final (c2, _) = make([
        _client(
          'desk2',
          kind: GatewayClientKind.claudeDesktop,
          token: 'bpgw_fresh',
        ),
      ]);
      c2.read(gatewaySyncProvider);
      await _settle();
      final s = c2.read(extendedSettingsProvider);
      expect(s.gatewayClients.map((x) => x.id), ['desk2']);
      expect(s.gatewayDesktopLegacyRevoked, isFalse);
    });
  });

  test('does not start without clients', () async {
    final (c, _) = make(const []);
    c.read(gatewaySyncProvider);
    await _settle();
    expect(spawned, isEmpty);
    expect(c.read(gatewayProcessProvider).state, isA<GatewayStopped>());
  });

  test('default starter never spawns a process under flutter test', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    await expectLater(
      c.read(gatewayStarterProvider)('/bin/true', const []),
      throwsStateError,
    );
  });

  test('starts, says hello, then sends clients.set with hashes only', () async {
    final (c, _) = make([_client('c1'), _client('c2', name: 'Zed')]);
    c.read(gatewaySyncProvider);
    await _settle();
    expect(spawned, hasLength(1));
    final p = spawned.single;
    expect(c.read(gatewayProcessProvider).state, isA<GatewayStarting>());

    p.say(hello);
    await _settle();
    expect(c.read(gatewayProcessProvider).state, isA<GatewayRunning>());

    final out = p.written;
    final answer = out.firstWhere((m) => m['id'] == 1);
    expect(answer['result'], {'protocol': 1, 'core': kAppVersion});
    final set = out.firstWhere((m) => m['method'] == 'clients.set');
    expect(jsonEncode(out), isNot(contains('bpgw_')));

    // Stessa forma (chiavi e tipi) della fixture del contratto.
    final fixture =
        jsonDecode(File('gateway/contract/clients.set.json').readAsStringSync())
            as Map<String, Object?>;
    final fixtureParams = fixture['params']! as Map<String, Object?>;
    final params = set['params']! as Map<String, Object?>;
    expect(_shape(params), _shape(fixtureParams));
    expect((params['clients']! as List), hasLength(2));
    expect(
      (params['clients']! as List).first,
      containsPair('tokenSha256', gatewayTokenSha256('bpgw_segreto_c1')),
    );
  });

  test('client.seen updates lastSeenAt of that client only', () async {
    final (c, _) = make([_client('c1'), _client('c2')]);
    c.read(gatewaySyncProvider);
    await _settle();
    final p = spawned.single;
    p.say(hello);
    await _settle();

    p.say({
      'jsonrpc': '2.0',
      'method': 'client.seen',
      'params': {'client': 'c2', 'at': '2026-11-23T10:00:00Z'},
    });
    p.say({
      'jsonrpc': '2.0',
      'method': 'client.seen',
      'params': {'client': 'sconosciuto', 'at': '2026-11-23T10:00:00Z'},
    });
    await _settle();
    final clients = c.read(extendedSettingsProvider).gatewayClients;
    expect(clients.firstWhere((x) => x.id == 'c1').lastSeenAt, isNull);
    expect(
      clients.firstWhere((x) => x.id == 'c2').lastSeenAt,
      DateTime.utc(2026, 11, 23, 10),
    );
  });

  test('changed clients while running are sent again; emptied stops', () async {
    final (c, seed) = make([_client('c1')]);
    c.read(gatewaySyncProvider);
    await _settle();
    final p = spawned.single;
    p.say(hello);
    await _settle();
    int sets() => p.written.where((m) => m['method'] == 'clients.set').length;
    expect(sets(), 1);

    // Un lastSeenAt che cambia non è un cambio per il gateway.
    seed.put(
      ExtendedAppSettings(
        gatewayClients: [_client('c1', lastSeenAt: DateTime(2026, 11, 23))],
      ),
    );
    await _settle();
    expect(sets(), 1);

    seed.put(
      ExtendedAppSettings(gatewayClients: [_client('c1'), _client('c2')]),
    );
    await _settle();
    expect(sets(), 2);

    seed.put(const ExtendedAppSettings());
    await _settle();
    final shutdown = p.written.firstWhere((m) => m['method'] == 'shutdown');
    p.say({'jsonrpc': '2.0', 'id': shutdown['id'], 'result': {}});
    await _settle();
    p.exit(0);
    await _settle();
    expect(c.read(gatewayProcessProvider).state, isA<GatewayStopped>());
    expect(spawned, hasLength(1));
  });

  test(
    'connected clients: seen in the last 10 minutes, gateway running',
    () async {
      final now = DateTime(2026, 11, 23, 12);
      final (c, _) = make([
        _client('c1', lastSeenAt: now.subtract(const Duration(minutes: 3))),
        _client(
          'c2',
          name: 'Vecchio',
          lastSeenAt: now.subtract(const Duration(minutes: 30)),
        ),
        _client('c3', name: 'Mai visto'),
      ]);
      final names = Provider<List<String>>(
        (ref) => collectConnectedGatewayClients(ref, now: now),
      );
      expect(c.read(names), isEmpty, reason: 'gateway not running');

      c.read(gatewaySyncProvider);
      await _settle();
      expect(c.refresh(names), isEmpty, reason: 'still waiting for hello');
      spawned.single.say(hello);
      await _settle();
      expect(c.refresh(names), ['Altro']);
    },
  );
}
