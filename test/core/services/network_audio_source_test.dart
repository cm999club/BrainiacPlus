import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/audio_handshake.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/network_audio_source.dart';
import 'package:flutter_test/flutter_test.dart';

final _phone = LinkedDevice(
  id: '7f3a9c1e',
  name: 'telefono di Genna',
  platform: DevicePlatform.android,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: DateTime(2026, 10, 25),
);

final _hello = jsonEncode({
  'v': 2,
  'type': 'stream',
  'deviceId': _phone.id,
  'token': _phone.token,
  'device': 'telefono di Genna',
  'rate': requiredSampleRate,
  'channels': requiredChannels,
  'format': requiredFormat,
});

void main() {
  late List<LinkedDevice> devices;
  late DeviceLinkServer server;
  late NetworkAudioSource source;

  setUp(() {
    devices = [_phone];
    server = DeviceLinkServer(
      bindAddresses: [InternetAddress.loopbackIPv4],
      devices: () => devices,
      invite: () => null,
      onPaired: (_) async {},
      port: 0,
    );
    source = NetworkAudioSource(server: server);
  });
  tearDown(() => server.dispose());

  test('senza dispositivi collegati l\'orecchio di rete non si apre', () async {
    devices = [];
    expect(await source.open(), isFalse);
    expect(source.isOpen, isFalse);
  });

  test('coi soli collegamenti di prima nemmeno: un legacy non si collega '
      'più, e l\'orecchio non aspetta un telefono che non entra', () async {
    devices = [
      LinkedDevice(
        id: 'legacy',
        name: 'telefono',
        platform: DevicePlatform.android,
        token: 'WXYZ6789',
        pairedAt: DateTime(2026, 8, 28),
        legacy: true,
      ),
    ];
    expect(await source.open(), isFalse);
    expect(source.isOpen, isFalse);
    expect(server.acceptingAudio, isFalse);
  });

  test('aperto = porta su E audio accettato', () async {
    expect(await source.open(), isTrue);
    expect(source.isOpen, isTrue);
    expect(server.acceptingAudio, isTrue);
  });

  test('chiuso: niente più audio, ma la porta resta per appaiare', () async {
    await source.open();
    await source.close();
    expect(source.isOpen, isFalse);
    expect(server.acceptingAudio, isFalse);
    expect(server.isOpen, isTrue);
  });

  test('spenta e riaccesa, la stessa sorgente riceve ancora audio', () async {
    // L'orecchio spento e riacceso riapre la STESSA sorgente: prima i
    // controller chiusi rendevano la porta sorda fino al riavvio.
    await source.open();
    await source.close();
    expect(await source.open(), isTrue);

    final frames = <List<int>>[];
    final names = <String?>[];
    source.frames.listen(frames.add);
    source.clientChanges.listen(names.add);

    final ws = await WebSocket.connect('ws://127.0.0.1:${source.boundPort}');
    ws.listen((_) {});
    ws.add(_hello);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    ws.add(<int>[9, 8]);
    await Future<void>.delayed(const Duration(milliseconds: 60));

    expect(frames.single, [9, 8]);
    expect(names, ['telefono di Genna']);
    expect(source.isStreaming, isTrue);
    expect(source.label, 'telefono di Genna');
    await ws.close();
  });
}
