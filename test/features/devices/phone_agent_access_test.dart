import 'dart:async';

import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_mode.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_agent_access.dart';
import 'package:brainiac_plus/features/devices/phone_api/phone_session_api.dart';
import 'package:flutter_test/flutter_test.dart';

LinkedDevice _phone(String id, {String token = 't', bool legacy = false}) =>
    LinkedDevice(
      id: id,
      name: 'Telefono $id',
      platform: DevicePlatform.android,
      token: token,
      pairedAt: DateTime(2026),
      legacy: legacy,
    );

void main() {
  late Map<String, LinkedDevice> devices;
  late List<Completer<bool>> asked;
  late AgentMode mode;
  late int changes;
  late DateTime now;
  late PhoneAgentAccess access;

  setUp(() {
    devices = {'a': _phone('a'), 'b': _phone('b')};
    asked = [];
    mode = AgentMode.agent;
    changes = 0;
    now = DateTime(2026, 12, 27, 20);
    access = PhoneAgentAccess(
      device: (id) => devices[id],
      ask: (_) {
        asked.add(Completer<bool>());
        return asked.last.future;
      },
      allow: (id) async =>
          devices[id] = devices[id]!.copyWith(canRunAgent: true),
      mode: () => mode,
      setAgentMode: () => mode = AgentMode.agent,
      changed: () => changes++,
      clock: () => now,
    );
  });

  Matcher refusal(String code) =>
      throwsA(isA<PhoneApiError>().having((e) => e.code, 'code', code));

  test('il telefono chiede, il sì lo dà il computer', () async {
    final waiting = access.handle('agent.access.ask', 'a');
    expect((waiting['allowed'], waiting['asking']), (false, true));
    expect(devices['a']!.canRunAgent, isFalse, reason: 'chiedere non basta');
    access.handle('agent.access.ask', 'a');
    expect(asked, hasLength(1), reason: 'una domanda sola');
    expect(() => access.handle('agent.access.ask', 'b'), refusal('busy'));

    asked.single.complete(true);
    await pumpEventQueue();
    final after = access.handle('agent.access', 'a');
    expect(
      (after['allowed'], after['asking'], after['refused']),
      (true, false, false),
    );
    expect(devices['b']!.canRunAgent, isFalse);
    expect(changes, 2);
  });

  test('un no resta un no, e si richiede solo dopo un minuto', () async {
    access.handle('agent.access.ask', 'a');
    asked.single.complete(false);
    await pumpEventQueue();
    expect(access.handle('agent.access', 'a')['refused'], isTrue);
    expect(devices['a']!.canRunAgent, isFalse);
    expect(() => access.handle('agent.access.ask', 'a'), refusal('refused'));
    now = now.add(const Duration(minutes: 1));
    expect(access.handle('agent.access.ask', 'a')['asking'], isTrue);
  });

  test('scollegato o ricollegato mentre si aspetta: il sì non vale', () async {
    access.handle('agent.access.ask', 'a');
    devices['a'] = _phone('a', token: 'nuovo');
    asked.single.complete(true);
    await pumpEventQueue();
    expect(devices['a']!.canRunAgent, isFalse);
  });

  test('un collegamento di prima o sconosciuto non chiede', () {
    devices['v'] = _phone('v', legacy: true);
    expect(() => access.handle('agent.access.ask', 'v'), refusal('refused'));
    expect(() => access.handle('agent.access.ask', 'x'), refusal('refused'));
    expect(asked, isEmpty);
  });

  test('la modalità Agente si accende da lì solo col permesso', () {
    mode = AgentMode.chat;
    expect(() => access.handle('agent.mode', 'a'), refusal('refused'));
    expect(mode, AgentMode.chat);
    devices['a'] = devices['a']!.copyWith(canRunAgent: true);
    expect(access.handle('agent.mode', 'a')['mode'], 'agent');
    expect(mode, AgentMode.agent);
  });
}
