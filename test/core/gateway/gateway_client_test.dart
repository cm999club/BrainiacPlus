import 'dart:math';

import 'package:brainiac_plus/core/gateway/gateway_client.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('newGatewayToken has prefix, 48 chars, no padding', () {
    final t = newGatewayToken();
    expect(t, startsWith('bpgw_'));
    expect(t.length, 48);
    expect(t.substring(5), matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
    expect(newGatewayToken(), isNot(t));
    expect(
      newGatewayToken(random: Random(1)),
      newGatewayToken(random: Random(1)),
    );
  });

  test('sha256 matches the Go side', () {
    expect(
      gatewayTokenSha256('bpgw_AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'),
      '5da940d1e45b7b58463e432adec94808e4955ad30f3b21d60f33929609767219',
    );
  });

  test('ExtendedAppSettings round-trips gatewayClients', () {
    final c = GatewayClient(
      id: 'c1',
      name: 'Claude Code',
      kind: GatewayClientKind.claudeCode,
      tokenSha256:
          '5da940d1e45b7b58463e432adec94808e4955ad30f3b21d60f33929609767219',
      createdAt: DateTime.utc(2026, 11, 23, 10),
      lastSeenAt: DateTime.utc(2026, 11, 23, 11),
      permissions: const GatewayPermissions(socialPublish: true),
    );
    final back = ExtendedAppSettings.fromJson(
      ExtendedAppSettings(gatewayClients: [c]).toJson(),
    );
    expect(back.gatewayClients, hasLength(1));
    final r = back.gatewayClients.single;
    expect(r.id, 'c1');
    expect(r.kind, GatewayClientKind.claudeCode);
    expect(r.tokenSha256, c.tokenSha256);
    expect(r.createdAt, c.createdAt);
    expect(r.lastSeenAt, c.lastSeenAt);
    expect(r.permissions.socialPublish, isTrue);
    expect(r.permissions.runAgent, isFalse);
    expect(c.copyWith(name: 'x').name, 'x');
    expect(c.copyWith(name: 'x').id, 'c1');
  });

  test('old settings without gatewayClients read as empty', () {
    expect(ExtendedAppSettings.fromJson({}).gatewayClients, isEmpty);
  });

  test('malformed gatewayClients entries are skipped', () {
    final s = ExtendedAppSettings.fromJson({
      'gatewayClients': [
        'x',
        {'id': ''},
        {'id': 'bad', 'name': 'n', 'tokenSha256': 'h'},
        {'id': 'upper', 'name': 'n', 'tokenSha256': 'A' * 64},
        {'id': 'a', 'name': 'n', 'tokenSha256': '0' * 64, 'kind': 'nonsense'},
      ],
    });
    expect(s.gatewayClients.map((c) => c.id), ['a']);
    expect(s.gatewayClients.single.kind, GatewayClientKind.other);
  });
}
