import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:brainiac_plus/core/echo/echo_link.dart';
import 'package:brainiac_plus/core/echo/echo_store.dart';
import 'package:brainiac_plus/core/echo/echo_wire.dart';
import 'package:brainiac_plus/core/echo/end_of_speech.dart';
import 'package:brainiac_plus/core/echo/io/echo_discovery.dart';
import 'package:brainiac_plus/core/echo/io/echo_reply_server.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/credential_file_guard.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart';
import 'package:flutter_test/flutter_test.dart';

/// [ms] milliseconds of noise as loud as [level] (0..1).
Uint8List _sound(int ms, double level) {
  final random = Random(7);
  final out = Uint8List(ms * 32);
  final view = ByteData.sublistView(out);
  for (var i = 0; i < out.length; i += 2) {
    final v = (random.nextDouble() * 2 - 1) * level * 1.7 * 32767;
    view.setInt16(i, v.round().clamp(-32768, 32767), Endian.little);
  }
  return out;
}

void main() {
  group('messages', () {
    test('what is written is read back', () {
      final f = readPb(
        (PbWriter()
              ..number(1, 300)
              ..text(2, 'perché')
              ..fixed32(3, 0xfffffffe)
              ..float(4, 0.5)
              ..flag(5, true)
              ..flag(6, false)
              ..text(7, 'a')
              ..text(7, 'b'))
            .done(),
      );
      expect(f.numberOf(1), 300);
      expect(f.textOf(2), 'perché');
      expect(f.numberOf(3), 0xfffffffe);
      expect(f.field(4)!.float, 0.5);
      expect(f.flagOf(5), isTrue);
      expect(f.field(6), isNull);
      expect(f.all(7).map((x) => x.text), ['a', 'b']);
    });

    test('garbage from the network never throws', () {
      final random = Random(1);
      for (var i = 0; i < 2000; i++) {
        readPb(
          Uint8List.fromList(
            List.generate(random.nextInt(40), (_) => random.nextInt(256)),
          ),
        );
      }
      // A length far past the end, and a negative one.
      expect(readPb(Uint8List.fromList([0x0a, 0x7f, 1])), isEmpty);
      expect(
        readPb(Uint8List.fromList([0x0a, ...List.filled(9, 0xff), 1])),
        isEmpty,
      );
    });

    test('frames come whole whatever the pieces', () {
      final bytes = [
        ...EchoFrames.wrap([1, 2, 3]),
        ...EchoFrames.wrap([]),
        ...EchoFrames.wrap(List.filled(300, 9)),
      ];
      final frames = EchoFrames();
      final got = [
        for (final b in bytes) ...frames.add(Uint8List.fromList([b])),
      ];
      expect(got.map((f) => f.length), [3, 0, 300]);
      expect(
        () => EchoFrames().add(Uint8List.fromList([0, 1, 2])),
        throwsA(isA<EchoFrameException>()),
      );
    });
  });

  group('the end of a request', () {
    SpeechVerdict feed(EndOfSpeech ear, List<Uint8List> parts) {
      for (final p in parts) {
        for (var at = 0; at < p.length; at += 1600) {
          final v = ear.add(
            Uint8List.sublistView(p, at, min(at + 1600, p.length)),
          );
          if (v != SpeechVerdict.going) return v;
        }
      }
      return SpeechVerdict.going;
    }

    test('a sentence with a pause in it is one request', () {
      final ear = EndOfSpeech();
      expect(
        feed(ear, [
          Uint8List(25600), // the 800 ms of nothing hassmic opens with
          _sound(700, 0.05),
          _sound(500, 0.002),
          _sound(700, 0.05),
        ]),
        SpeechVerdict.going,
      );
      expect(feed(ear, [_sound(1200, 0.002)]), SpeechVerdict.ended);
    });

    test('over a fan the voice is still told apart', () {
      final ear = EndOfSpeech();
      expect(
        feed(ear, [_sound(3500, 0.012), _sound(1000, 0.12)]),
        SpeechVerdict.going,
      );
      expect(feed(ear, [_sound(1500, 0.012)]), SpeechVerdict.ended);
    });

    test('nobody speaks, and nobody stops', () {
      expect(feed(EndOfSpeech(), [_sound(7000, 0.002)]), SpeechVerdict.silent);
      final endless = [
        for (var i = 0; i < 30; i++) ...[_sound(700, 0.1), _sound(300, 0.002)],
      ];
      expect(feed(EndOfSpeech(), endless), SpeechVerdict.ended);
    });
  });

  test('only the home network is an Echo', () async {
    for (final h in ['192.168.1.20', '10.0.0.4', '172.20.1.1', 'echo.local']) {
      expect(isEchoHost(h), isTrue, reason: h);
    }
    for (final h in [
      '8.8.8.8',
      '172.32.0.1',
      'example.com',
      '192.168.1.20:80',
      '',
      'a b.local',
      '::1',
    ]) {
      expect(isEchoHost(h), isFalse, reason: h);
    }
    // A name of home that answers with an address outside is refused.
    await expectLater(
      resolveEchoHost(
        'echo.local',
        lookup: (_) async => [InternetAddress('8.8.8.8')],
      ),
      throwsA(isA<SocketException>()),
    );
    expect(
      (await resolveEchoHost(
        'echo.local',
        lookup: (_) async => [InternetAddress('192.168.1.9')],
      )).address,
      '192.168.1.9',
    );
  });

  test('the TXT record of an Echo', () {
    final t = echoTxt([
      'mac=aabb\nfriendly_name=Echo cucina\nplatform=hassmic',
    ]);
    expect(t['platform'], 'hassmic');
    expect(t['friendly_name'], 'Echo cucina');
    expect(echoTxt(['garbage', '=x']), isEmpty);
  });

  group('the linked Echos', () {
    late Directory home;
    late EchoStore store;
    final key = Uint8List.fromList(List.generate(32, (i) => i));
    setUp(() {
      home = Directory.systemTemp.createTempSync('bp-echo');
      store = EchoStore(home.path);
    });
    tearDown(() => home.deleteSync(recursive: true));

    test('are kept in a private file', () async {
      expect(store.read(), isEmpty);
      await store.write([
        EchoDevice(name: 'Cucina', host: '192.168.1.5', key: key),
      ]);
      final d = store.read().single;
      expect((d.name, d.host, d.port), ('Cucina', '192.168.1.5', kEchoApiPort));
      expect(d.key, key);
      if (!Platform.isWindows) {
        expect(store.dir.statSync().mode & 0x1ff, 0x1c0);
        expect(
          File('${store.dir.path}/devices.json').statSync().mode & 0x1ff,
          0x180,
        );
      }
    });

    test('a ruined file, a link or an address outside is no Echo', () async {
      store.dir.createSync(recursive: true);
      final f = File('${store.dir.path}/devices.json')..writeAsStringSync('{');
      expect(store.read(), isEmpty);
      f.writeAsStringSync(
        '[{"name":"x","host":"8.8.8.8","key":"${'A' * 43}="}, 3]',
      );
      expect(store.read(), isEmpty);
      f.deleteSync();
      if (Platform.isWindows) return;
      Link(f.path).createSync('${home.path}/elsewhere');
      expect(store.read(), isEmpty);
    });

    test('their keys are a secret of the app', () async {
      await store.write([
        EchoDevice(name: 'Cucina', host: '192.168.1.5', key: key),
      ]);
      expect(gatewayKnownSecrets(home.path), containsAll(store.knownSecrets()));
      expect(store.knownSecrets(), hasLength(1));
      expect(isGatewaySecretPath('/h/.brainiac/echo/devices.json'), isTrue);
      expect(isGatewaySecretPath('/h/.brainiac/echoes'), isFalse);
      expect(
        credentialFileNamedIn('cat ~/.brainiac/echo/devices.json'),
        isNotNull,
      );
    });
  });

  group('the spoken answers', () {
    final home = InternetAddress.loopbackIPv4;
    final wav = Uint8List.fromList(List.generate(1000, (i) => i % 251));

    Future<(int, List<int>)> get(Uri url, {String method = 'GET'}) async {
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      try {
        final r = await (await client.openUrl(method, url)).close();
        return (r.statusCode, [await for (final b in r) ...b]);
      } finally {
        client.close(force: true);
      }
    }

    test('only its Echo, only its address', () async {
      final server = EchoReplyServer(port: 0);
      addTearDown(server.close);
      final url = await server.publish(wav, local: home, reader: home);
      final (status, body) = await get(url);
      expect(status, 200);
      expect(body, wav);
      expect((await get(url.replace(path: '/'))).$1, 404);
      expect((await get(url.replace(path: '/echo/${'A' * 32}.wav'))).$1, 404);
      expect((await get(url, method: 'POST')).$1, 404);
      final others = await server.publish(
        wav,
        local: home,
        reader: InternetAddress('192.168.1.77'),
      );
      expect((await get(others)).$1, 404);
      expect(others.path, isNot(url.path));
    });

    test('nothing listens when no answer waits', () async {
      final server = EchoReplyServer(
        port: 0,
        keep: const Duration(milliseconds: 80),
      );
      addTearDown(server.close);
      final url = await server.publish(wav, local: home, reader: home);
      expect(server.listening, [home.address]);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(server.listening, isEmpty);
      await expectLater(get(url), throwsA(isA<SocketException>()));
      // And the next answer opens it again.
      final next = await server.publish(wav, local: home, reader: home);
      expect((await get(next)).$1, 200);
    });

    test('a taken port is not the end', () async {
      final busy = await ServerSocket.bind(home, 0);
      addTearDown(busy.close);
      final server = EchoReplyServer(port: busy.port);
      addTearDown(server.close);
      final url = await server.publish(wav, local: home, reader: home);
      expect(url.port, isNot(busy.port));
      expect((await get(url)).$1, 200);
    });
  });
}
