import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/echo/echo_link.dart';
import 'package:brainiac_plus/core/echo/io/echo_reply_server.dart';
import 'package:brainiac_plus/core/services/ambient_listening.dart'
    show wavFromPcm16;
import 'package:flutter_test/flutter_test.dart';

/// The app's side against the real program of the Echos, `hassmic`, built
/// for this computer (`make build/hassmic-host` in a clone of
/// `Gamer92000/echo-dot-assist`):
///
/// ```bash
/// ECHO_LIVE=/path/to/echo-dot-assist flutter test test/live/echo_live_check_test.dart
/// ```
///
/// No Echo and no model needed: the program plays a recording as its
/// microphone, SIGUSR1 is its wake word, and what it would play goes to a
/// file.
void main() {
  final repo = Platform.environment['ECHO_LIVE'];

  test(
    'pairs, listens, answers, announces, and forgets',
    () async {
      final dir = Directory.systemTemp.createTempSync('bp-echo-live');
      addTearDown(() => dir.deleteSync(recursive: true));
      Future<int> freePort() async {
        final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final p = s.port;
        await s.close();
        return p;
      }

      final port = await freePort(), web = await freePort();
      Directory('${dir.path}/state').createSync();
      Directory('${dir.path}/models').createSync();
      File('${dir.path}/addrs').writeAsStringSync('127.0.0.1\n');
      final played = File('${dir.path}/played.raw');
      final daemon = await Process.start(
        '$repo/build/hassmic-host',
        ['-P', 'esphome', '-p', '$port', '-n', 'Echo cucina', '-L'] +
            ['-W', '$web'],
        environment: {
          'HASSMIC_STATE': '${dir.path}/state',
          'HASSMIC_SETTINGS': '${dir.path}/settings',
          'HASSMIC_CAP': '$repo/testdata/alexa_espeak.raw',
          'HASSMIC_PLAY': played.path,
          'HASSMIC_MDNS_FILE': '${dir.path}/mdns',
          'HASSMIC_ARB_ADDR': '127.255.255.255',
          'HASSMIC_MODELS': '${dir.path}/models',
          'HASSMIC_CLOCK_SYNCED': '0',
          'HASSMIC_FAKE_ADDRS': '${dir.path}/addrs',
        },
      );
      addTearDown(daemon.kill);
      final log = StringBuffer();
      daemon.stdout.listen((b) => log.write(String.fromCharCodes(b)));
      daemon.stderr.listen((b) => log.write(String.fromCharCodes(b)));
      addTearDown(() => printOnFailure('$log'));

      final home = InternetAddress.loopbackIPv4;
      for (var i = 0; ; i++) {
        try {
          (await Socket.connect(home, port)).destroy();
          break;
        } on SocketException {
          if (i > 50) rethrow;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }

      // A new Echo takes our key, and from then on nothing else.
      final paired = await pairEcho(home, port: port);
      expect(paired.name, 'Echo cucina');
      await expectLater(
        pairEcho(home, port: port),
        throwsA(isA<EchoAlreadyPairedException>()),
      );
      // Typing the key it already has works too.
      expect(
        (await pairEcho(home, port: port, key: paired.key)).key,
        paired.key,
      );

      final server = EchoReplyServer(port: 0);
      addTearDown(server.close);
      final brain = _Brain();
      final link = EchoLink(
        await EchoChannel.open(home, port: port, key: paired.key),
        brain: brain,
        publish: (wav, channel) => server.publish(
          wav,
          local: channel.localAddress,
          reader: channel.remoteAddress,
        ),
      );
      addTearDown(link.close);
      Future<void> until(bool Function(EchoStatus s) ok) async {
        if (ok(link.status)) return;
        await link.changes.firstWhere(ok).timeout(const Duration(seconds: 15));
      }

      await until((s) => s.volume != null && s.muted != null);
      expect(link.status.name, 'Echo cucina');
      expect(link.status.version, isNotEmpty);
      expect(link.status.webPort, web);
      expect(link.status.muted, isFalse);

      link.setVolume(0.4);
      await until((s) => (s.volume! - 0.4).abs() < 0.02);
      link.setMuted(true);
      await until((s) => s.muted!);
      link.setMuted(false);
      await until((s) => !s.muted!);
      link.identify();

      // A request: wake word, voice, end of speech, answer.
      Process.killPid(daemon.pid, ProcessSignal.sigusr1);
      await until((s) => s.phase == EchoPhase.listening);
      final pcm = await brain.heard.future.timeout(const Duration(seconds: 25));
      expect(pcm.length, greaterThan(16000));
      await until((s) => s.phase == EchoPhase.idle);
      // What the Echo played, silence and its own tones aside: every byte of
      // the tone below, which has no zero in it.
      const whole = 22050;
      int loudBytes() => played.existsSync()
          ? played.readAsBytesSync().where((b) => b != 0).length
          : 0;
      for (var i = 0; i < 40 && loudBytes() < whole; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      expect(loudBytes(), greaterThanOrEqualTo(whole));

      // An announcement, played to its end.
      expect(await link.announce('La cena è pronta'), isTrue);
      expect(brain.said, ['Sono le otto.', 'La cena è pronta']);
      expect(loudBytes(), greaterThanOrEqualTo(whole * 2));
      expect('$log', contains('reply:'));

      link.close();
      await link.closed;
      expect(await unpairEcho(home, port: port, key: paired.key), isTrue);
      expect((await pairEcho(home, port: port)).key, isNot(paired.key));
    },
    skip: repo == null ? 'set ECHO_LIVE to a built echo-dot-assist' : false,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

class _Brain implements EchoBrain {
  final heard = Completer<Uint8List>();
  final said = <String>[];

  @override
  Future<String?> transcribe(Uint8List pcm) async {
    heard.complete(pcm);
    return 'che ore sono';
  }

  @override
  Future<String?> answer(String request) async => 'Sono le otto.';

  @override
  Future<Uint8List?> speak(String text) async {
    said.add(text);
    // Half a second at the rate of piper's Italian voices.
    final pcm = Uint8List(22050);
    final view = ByteData.sublistView(pcm);
    for (var i = 0; i < pcm.length ~/ 2; i++) {
      view.setInt16(i * 2, (i ~/ 25).isEven ? 8000 : -8000, Endian.little);
    }
    return wavFromPcm16(pcm, sampleRate: 22050);
  }

  @override
  String get stillThinking => 'Ci penso.';
  @override
  String get failed => 'Non ci riesco.';
}
