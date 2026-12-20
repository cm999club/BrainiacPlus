import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSink implements IOSink {
  final StringBuffer received = StringBuffer();
  @override
  void write(Object? obj) => received.write(obj);
  @override
  Future<void> close() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeProcess implements Process {
  final _exit = Completer<int>();
  final _FakeSink sink = _FakeSink();
  ProcessSignal? killedWith;

  void complete([int code = 0]) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Future<int> get exitCode => _exit.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killedWith = signal;
    complete(0);
    return true;
  }

  @override
  IOSink get stdin => sink;

  @override
  Stream<List<int>> get stdout => const Stream.empty();

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  int get pid => 99;
}

void main() {
  group('speakable', () {
    test('strips fenced code, backticks and markdown furniture', () {
      final t = VoiceOutputService.speakable(
        'Fatto! ```dart\nvoid main() {}\n``` Ora `x` è **pronto**.',
      );
      expect(t, contains('(codice omesso)'));
      expect(t, isNot(contains('void main')));
      expect(t, isNot(contains('`')));
      expect(t, isNot(contains('**')));
    });

    test('caps essays at maxSpokenChars', () {
      final t = VoiceOutputService.speakable('parola ' * 300);
      expect(
        t.length,
        lessThanOrEqualTo(VoiceOutputService.maxSpokenChars + 1),
      );
      expect(t, endsWith('…'));
    });
  });

  group('shouldSpeakTransition', () {
    test('parla solo quando la generazione FINISCE con una risposta', () {
      expect(
        shouldSpeakTransition(
          enabled: true,
          wasLoading: true,
          isLoading: false,
          lastMessageRole: 'assistant',
        ),
        isTrue,
      );
      // Ogni altra combinazione tace.
      expect(
        shouldSpeakTransition(
          enabled: false,
          wasLoading: true,
          isLoading: false,
          lastMessageRole: 'assistant',
        ),
        isFalse,
      );
      expect(
        shouldSpeakTransition(
          enabled: true,
          wasLoading: false,
          isLoading: false,
          lastMessageRole: 'assistant',
        ),
        isFalse,
      );
      expect(
        shouldSpeakTransition(
          enabled: true,
          wasLoading: true,
          isLoading: true,
          lastMessageRole: 'assistant',
        ),
        isFalse,
      );
      expect(
        shouldSpeakTransition(
          enabled: true,
          wasLoading: true,
          isLoading: false,
          lastMessageRole: 'user',
        ),
        isFalse,
      );
    });
  });

  group('speak', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('tts'));
    tearDown(() => tmp.deleteSync(recursive: true));

    VoiceOutputService withTooling(
      Directory home,
      Future<Process> Function(String, List<String>) spawn,
    ) {
      File('${home.path}/ai/piper/piper/piper').createSync(recursive: true);
      File(
        '${home.path}/ai/piper/voices/it_IT-paola-medium.onnx',
      ).createSync(recursive: true);
      return VoiceOutputService(
        home: home.path,
        tmpDir: tmp.path,
        spawn: spawn,
      );
    }

    test(
      'sintesi su stdin, poi il player parte sul wav; stop lo uccide',
      () async {
        final home = Directory('${tmp.path}/home')..createSync();
        final synth = _FakeProcess();
        final player = _FakeProcess();
        final spawned = <(String, List<String>)>[];
        var call = 0;
        final svc = withTooling(home, (exe, args) async {
          spawned.add((exe, args));
          return ++call == 1 ? synth : player;
        });

        synth.complete(0);
        final ok = await svc.speak('Ciao, **sono** il Core.');
        expect(ok, isTrue);
        expect(svc.isSpeaking, isTrue);
        expect(synth.sink.received.toString(), 'Ciao, sono il Core.');
        expect(spawned.first.$2, containsAllInOrder(['--model']));
        // Il player riceve il wav prodotto dalla sintesi.
        expect(spawned.last.$2.single, spawned.first.$2.last);

        await svc.stop();
        expect(svc.isSpeaking, isFalse);
        expect(player.killedWith, ProcessSignal.sigterm);
      },
    );

    test('mute DURANTE la sintesi: nessuna voce raggiunge le casse', () async {
      final home = Directory('${tmp.path}/home_mute')..createSync();
      final synth = _FakeProcess();
      var playerSpawned = false;
      final svc = withTooling(home, (exe, args) async {
        if (exe.endsWith('piper')) return synth;
        playerSpawned = true;
        return _FakeProcess();
      });

      final speaking = svc.speak('una risposta lunga');
      // L'utente spegne l'altoparlante mentre piper sta ancora lavorando.
      await svc.stop();
      synth.complete(0);
      expect(await speaking, isFalse);
      expect(
        playerSpawned,
        isFalse,
        reason: 'il Core ha parlato dopo essere stato zittito',
      );
    });

    test('tooling assente: false senza spawn, hint esplicito', () async {
      final svc = VoiceOutputService(
        home: '/nonexistent',
        tmpDir: tmp.path,
        spawn: (_, _) async => fail('non deve spawnare'),
      );
      expect(await svc.speak('ciao'), isFalse);
      expect(svc.detect().missingHint, contains('piper'));
    });

    test('testo solo-codice: nulla da dire, nessuna sintesi', () async {
      final home = Directory('${tmp.path}/home2')..createSync();
      final svc = withTooling(
        home,
        (_, _) async => fail('muto = niente processi'),
      );
      // speakable() lo riduce a "(codice omesso)" — che è comunque parlabile;
      // il caso davvero muto è la stringa vuota.
      expect(await svc.speak('   '), isFalse);
    });
  });
}
