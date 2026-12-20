import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/device_link/relay/relay_address.dart';
import 'package:brainiac_plus/features/phone/direct/phone_direct_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Un canale finto: tiene quello che il telefono manda e lascia far finta
/// che il computer risponda.
class _FakeChannel extends RTCDataChannel {
  final sent = <Uint8List>[];
  var closed = false;
  RTCDataChannelState _state = RTCDataChannelState.RTCDataChannelOpen;

  @override
  RTCDataChannelState? get state => _state;
  @override
  int? get id => 1;
  @override
  String? get label => 'c0';
  @override
  int? get bufferedAmount => 0;

  @override
  Future<void> send(RTCDataChannelMessage message) async {
    sent.add(Uint8List.fromList(message.binary));
  }

  @override
  Future<void> close() async {
    closed = true;
    _state = RTCDataChannelState.RTCDataChannelClosed;
  }

  void fromPc(List<int> bytes) => onMessage?.call(
    RTCDataChannelMessage.fromBinary(Uint8List.fromList(bytes)),
  );

  void closeFromPc() {
    _state = RTCDataChannelState.RTCDataChannelClosed;
    onDataChannelState?.call(_state);
  }
}

/// Due capi di un socket TCP sul loopback.
Future<(Socket, Socket)> _socketPair() async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final accepted = server.first;
  final client = await Socket.connect(
    InternetAddress.loopbackIPv4,
    server.port,
  );
  final other = await accepted;
  await server.close();
  return (client, other);
}

void main() {
  group('pipeDirectChannel', () {
    test('i byte vanno nel canale a pezzi da 16 KiB, e tornano', () async {
      final (app, bridge) = await _socketPair();
      final channel = _FakeChannel();
      final piping = pipeDirectChannel(bridge, channel);

      final payload = Uint8List.fromList(
        List.generate(50 * 1024, (i) => i % 251),
      );
      app.add(payload);
      await app.flush();
      final received = <int>[];
      final sub = app.listen(received.addAll);
      // Il computer risponde.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      channel.fromPc([1, 2, 3]);
      await Future<void>.delayed(const Duration(milliseconds: 200));

      expect(channel.sent.every((m) => m.length <= directChunk), isTrue);
      expect(channel.sent.expand((m) => m).toList(), payload);
      expect(received, [1, 2, 3]);

      // Il canale si chiude dal computer: il socket si chiude.
      channel.closeFromPc();
      await piping;
      await sub.asFuture<void>().timeout(const Duration(seconds: 2));
      expect(channel.closed, isTrue);
      app.destroy();
    });

    test('il socket si chiude: il canale si chiude', () async {
      final (app, bridge) = await _socketPair();
      final channel = _FakeChannel();
      final piping = pipeDirectChannel(bridge, channel);
      await app.close();
      await piping.timeout(const Duration(seconds: 2));
      expect(channel.closed, isTrue);
    });
  });

  group('PhoneDirectLink', () {
    test('non si apre: null, e per un minuto non si riprova', () async {
      var created = 0;
      var now = DateTime(2026, 12, 8, 18);
      final link = PhoneDirectLink(
        signal: (_) async => fail('nessuna offerta senza collegamento'),
        createPeer: (_) async {
          created++;
          throw StateError('niente libwebrtc nei test');
        },
        now: () => now,
      );
      expect(await link.localPort(), isNull);
      expect(link.lastFailure, isA<StateError>());
      expect(await link.localPort(), isNull);
      expect(created, 1);
      now = now.add(const Duration(minutes: 2));
      expect(await link.localPort(), isNull);
      expect(created, 2);
    });
  });

  group('resolveLinkAddress', () {
    tearDown(() => directLinkLocalPort = null);

    test('il segnaposto diretto diventa il ponte locale', () async {
      directLinkLocalPort = () async => 40123;
      expect(await resolveLinkAddress(directMarkerHost, directMarkerPort), (
        host: '127.0.0.1',
        port: 40123,
      ));
    });

    test('senza strada diretta: null, si passa oltre', () async {
      directLinkLocalPort = () async => null;
      expect(
        await resolveLinkAddress(directMarkerHost, directMarkerPort),
        isNull,
      );
      directLinkLocalPort = null;
      expect(
        await resolveLinkAddress(directMarkerHost, directMarkerPort),
        isNull,
      );
    });
  });
}
