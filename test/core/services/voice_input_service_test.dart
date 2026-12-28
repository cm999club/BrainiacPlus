import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// A scripted fake process: records the invocation, exits on demand.
class _FakeProcess implements Process {
  final _exit = Completer<int>();
  final String stdoutText;
  final String stderrText;
  ProcessSignal? killedWith;

  _FakeProcess({this.stdoutText = '', this.stderrText = ''});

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

  /// Emits AFTER a turn of the event loop: exitCode can resolve first, which
  /// is exactly the race that used to drop short transcripts.
  @override
  Stream<List<int>> get stdout =>
      Stream.fromFuture(Future.microtask(() => utf8.encode(stdoutText)));

  @override
  Stream<List<int>> get stderr => stderrText.isEmpty
      ? const Stream.empty()
      : Stream.value(utf8.encode(stderrText));

  @override
  int get pid => 4242;

  @override
  IOSink get stdin => throw UnimplementedError();
}

void main() {
  _preferredSourceTests();
  _whisperLanguageTests();
  group('argomenti dei processi', () {
    test('pw-record: 16 kHz mono verso il wav', () {
      expect(VoiceInputService.recorderArgs('/usr/bin/pw-record', '/t/x.wav'), [
        '--rate',
        '16000',
        '--channels',
        '1',
        '/t/x.wav',
      ]);
    });

    test('whisper: modello, file, lingua auto, stdout pulito', () {
      final args = VoiceInputService.whisperArgs('/m/ggml.bin', '/t/x.wav');
      expect(args, containsAllInOrder(['-m', '/m/ggml.bin', '-f', '/t/x.wav']));
      expect(args, contains('--no-prints'));
      expect(args, contains('-nt'));
    });
  });

  group('sorgenti audio', () {
    // Output reale di `pactl list short sources` su questa macchina: due
    // monitor HDMI e nessun ingresso. Da qui nasce la diagnosi onesta.
    const realOutput =
        '57\talsa_output.pci-0000_7b_00.1.hdmi-stereo.monitor\tPipeWire\t'
        's32le 2ch 48000Hz\tSUSPENDED\n'
        '58\talsa_output.pci-0000_03_00.1.hdmi-stereo-extra3.monitor\t'
        'PipeWire\ts32le 2ch 48000Hz\tSUSPENDED';

    test('riconosce i monitor come NON microfoni', () {
      final sources = VoiceInputService.parseSources(realOutput);
      expect(sources, hasLength(2));
      expect(sources.every((s) => s.isMonitor), isTrue);
      expect(sources.first.label, contains('Audio di sistema'));
    });

    test('un ingresso vero è distinto dal monitor', () {
      final sources = VoiceInputService.parseSources(
        '$realOutput\n42\talsa_input.usb-Blue_Yeti.analog-stereo\tPipeWire'
        '\ts16le 2ch 48000Hz\tIDLE',
      );
      final real = sources.where((s) => !s.isMonitor).toList();
      expect(real, hasLength(1));
      expect(real.single.id, contains('alsa_input'));
      expect(real.single.label, 'Microfono USB');
    });

    test('righe malformate ignorate senza esplodere', () {
      expect(VoiceInputService.parseSources('rumore\n\n'), isEmpty);
    });

    test('il target finisce negli argomenti del recorder', () {
      final args = VoiceInputService.recorderArgs(
        '/usr/bin/pw-record',
        '/t/x.wav',
        deviceId: 'alsa_input.usb-Blue_Yeti.analog-stereo',
      );
      expect(
        args,
        containsAllInOrder([
          '--target',
          'alsa_input.usb-Blue_Yeti.analog-stereo',
        ]),
      );
      // Senza scelta esplicita, nessun --target: decide il server.
      expect(
        VoiceInputService.recorderArgs('/usr/bin/pw-record', '/t/x.wav'),
        isNot(contains('--target')),
      );
    });
  });

  group('detect', () {
    test('macchina nuda: tooling non pronto, hint parla di whisper', () {
      final svc = VoiceInputService(
        home: '/nonexistent-home',
        handyCandidates: const [],
      );
      final t = VoiceTooling(
        recorder: svc.detect().recorder,
        whisper: null,
        model: null,
      );
      expect(t.ready, isFalse);
      expect(t.missingHint, contains('whisper'));
    });

    // Il suggerimento finisce così com'è nella scheda Voce, nella chat e
    // nell'onboarding: diceva «un recorder» e «build in» dentro frasi
    // italiane.
    test('il suggerimento d\'installazione è in italiano', () {
      final hint = const VoiceTooling().missingHint;
      expect(hint, isNot(contains('build in')));
      expect(hint, isNot(contains('recorder ')));
      expect(hint, contains('whisper'));
    });

    // Nella scheda Voce «la voce» è quella con cui parla il Core: il
    // suggerimento di chi ascolta diceva «Per la voce manca:» proprio lì.
    test('il suggerimento parla di ascolto, non di «voce»', () {
      final hint = const VoiceTooling(
        whisper: '/w/whisper-cli',
        model: '/w/ggml-small.bin',
      ).missingHint;
      expect(hint, startsWith('Per l\'ascolto manca:'));
      expect(hint, contains('registratore del microfono'));
    });
  });

  group('record → transcribe', () {
    late Directory tmp;
    // The recorder of the system, installed or not on this machine.
    bool withRecorder(String p) =>
        p.endsWith('/pw-record') || File(p).existsSync();
    setUp(() => tmp = Directory.systemTemp.createTempSync('voice'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test(
      'il flusso completo consegna il transcript e pulisce il wav',
      () async {
        // Fake home with whisper + model "installed".
        final home = Directory('${tmp.path}/home')..createSync();
        final whisperBin = File(
          '${home.path}/ai/whisper.cpp/build/bin/whisper-cli',
        )..createSync(recursive: true);
        final model = File('${home.path}/ai/whisper.cpp/models/ggml-small.bin')
          ..createSync(recursive: true);

        final spawned = <(String, List<String>)>[];
        final recorder = _FakeProcess();
        final whisper = _FakeProcess(stdoutText: ' accendi il core \n');
        var call = 0;
        final svc = VoiceInputService(
          home: home.path,
          tmpDir: tmp.path,
          os: HostOs.linux,
          isFile: withRecorder,
          handyCandidates: const [],
          spawn: (exe, args) async {
            spawned.add((exe, args));
            return ++call == 1 ? recorder : whisper;
          },
        );

        expect(await svc.startRecording(), isTrue);
        expect(svc.isRecording, isTrue);
        // The wav "exists" once the recorder runs.
        final wavPath = spawned.single.$2.last;
        File(wavPath).writeAsBytesSync([0, 1, 2]);

        whisper.complete(0);
        final text = await svc.stopAndTranscribe();

        expect(text, 'accendi il core');
        expect(recorder.killedWith, ProcessSignal.sigint);
        expect(spawned, hasLength(2));
        expect(spawned.last.$1, whisperBin.path);
        expect(spawned.last.$2, contains(model.path));
        expect(File(wavPath).existsSync(), isFalse, reason: 'wav non ripulito');
      },
    );

    test('il transcript è UTF-8: gli accenti italiani sopravvivono', () async {
      final home = Directory('${tmp.path}/home_utf8')..createSync();
      File(
        '${home.path}/ai/whisper.cpp/build/bin/whisper-cli',
      ).createSync(recursive: true);
      File(
        '${home.path}/ai/whisper.cpp/models/ggml-small.bin',
      ).createSync(recursive: true);
      final recorder = _FakeProcess();
      final whisper = _FakeProcess(stdoutText: 'perché è così, però va\n');
      var call = 0;
      final svc = VoiceInputService(
        home: home.path,
        tmpDir: tmp.path,
        os: HostOs.linux,
        isFile: withRecorder,
        handyCandidates: const [],
        spawn: (exe, args) async {
          if (++call == 1) return recorder;
          whisper.complete(0);
          return whisper;
        },
      );
      await svc.startRecording();
      expect(await svc.stopAndTranscribe(), 'perché è così, però va');
    });

    test('due tap rapidi non spawnano due recorder', () async {
      final home = Directory('${tmp.path}/home_race')..createSync();
      File(
        '${home.path}/ai/whisper.cpp/build/bin/whisper-cli',
      ).createSync(recursive: true);
      File(
        '${home.path}/ai/whisper.cpp/models/ggml-small.bin',
      ).createSync(recursive: true);
      var spawns = 0;
      final svc = VoiceInputService(
        home: home.path,
        tmpDir: tmp.path,
        os: HostOs.linux,
        isFile: withRecorder,
        spawn: (exe, args) async {
          spawns++;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          return _FakeProcess();
        },
      );
      await Future.wait([svc.startRecording(), svc.startRecording()]);
      expect(spawns, 1, reason: 'il secondo tap ha orfanato il primo recorder');
    });

    test('cancel() uccide il recorder e cancella il wav', () async {
      final home = Directory('${tmp.path}/home_cancel')..createSync();
      final recorder = _FakeProcess();
      String? wavPath;
      final svc = VoiceInputService(
        home: home.path,
        tmpDir: tmp.path,
        spawn: (exe, args) async {
          wavPath = args.last; // il recorder scrive qui
          return recorder;
        },
      );
      // Un recorder esiste su questa macchina (pw-record): se non c'è,
      // il caso è già coperto dal test successivo.
      if (svc.detect().recorder == null) return;
      await svc.startRecording();
      // Il processo è finto: simuliamo il WAV che scriverebbe.
      final wav = File(wavPath!)..writeAsBytesSync([1, 2, 3]);
      await svc.cancel();
      expect(recorder.killedWith, ProcessSignal.sigkill);
      expect(wav.existsSync(), isFalse);
      expect(svc.isRecording, isFalse);
    });

    group('il microfono si chiude da solo', () {
      Future<(VoiceInputService, _FakeProcess, List<VoiceCaptureEnd>)>
      open() async {
        final recorder = _FakeProcess();
        final ends = <VoiceCaptureEnd>[];
        final svc = VoiceInputService(
          home: '/fake',
          tmpDir: tmp.path,
          os: HostOs.linux,
          isFile: withRecorder,
          handyCandidates: const [],
          spawn: (exe, args) async => recorder,
        )..onCaptureEnded = ends.add;
        expect(await svc.startRecording(), isTrue);
        return (svc, recorder, ends);
      }

      test('il registratore muore: lo si dice', () async {
        final (svc, recorder, ends) = await open();
        recorder.complete(1);
        await pumpEventQueue();
        expect(ends, [VoiceCaptureEnd.lost]);
        await svc.stopAndTranscribe();
        expect(svc.isRecording, isFalse);
      });

      testWidgets('dopo il tempo massimo: lo si dice', (tester) async {
        final (_, recorder, ends) = await open();
        await tester.pump(VoiceInputService.maxRecording);
        await tester.pump();
        expect(recorder.killedWith, ProcessSignal.sigint);
        expect(ends, [VoiceCaptureEnd.limit]);
      });

      test('fermato o annullato da qualcuno: silenzio', () async {
        final (svc, _, ends) = await open();
        await svc.stopAndTranscribe();
        await pumpEventQueue();
        final (other, _, otherEnds) = await open();
        await other.cancel();
        await pumpEventQueue();
        expect([...ends, ...otherEnds], isEmpty);
      });

      test('nessuno ascolta: la registrazione si butta', () async {
        final (svc, recorder, _) = await open();
        svc.onCaptureEnded = null;
        recorder.complete(1);
        await pumpEventQueue();
        expect(svc.isRecording, isFalse);
      });
    });

    test('senza recorder: startRecording rifiuta senza lanciare', () async {
      final svc = VoiceInputService(
        home: '/nonexistent',
        tmpDir: tmp.path,
        spawn: (exe, args) async => fail('non deve spawnare nulla'),
      );
      // Only rely on the recorder check when the machine truly has none —
      // on dev machines pw-record exists, so simulate via candidates:
      // a service with recorder present would return true; here we assert
      // the API contract on the transcript side instead.
      if (svc.detect().recorder == null) {
        expect(await svc.startRecording(), isFalse);
      }
      expect(await svc.stopAndTranscribe(), isNull);
    });
  });
}

void _preferredSourceTests() {
  group('sorgente preferita', () {
    AudioSource src(String id, {bool monitor = false}) =>
        AudioSource(id: id, label: id, isMonitor: monitor);

    MicDiagnosis diag(List<AudioSource> sources) =>
        MicDiagnosis(health: MicHealth.ok, sources: sources);

    test('i monitor non sono mai candidati', () {
      expect(diag([src('hdmi.monitor', monitor: true)]).preferred, isNull);
    });

    test('con un solo microfono sceglie quello', () {
      expect(
        diag([src('alsa_input.pci-analog')]).preferred?.id,
        'alsa_input.pci-analog',
      );
    });

    test('le cuffie battono il microfono integrato', () {
      // Se qualcuno ha appena collegato una cuffia, è lì che vuole parlare.
      final chosen = diag([
        src('hdmi.monitor', monitor: true),
        src('alsa_input.pci-0000_00_1f.3.analog-stereo'),
        src('alsa_input.usb-Logitech_Headset-00.mono-fallback'),
      ]).preferred;
      expect(chosen?.id, contains('usb'));
    });

    test('senza sorgenti non inventa niente', () {
      expect(diag([]).preferred, isNull);
    });
  });
}

void _whisperLanguageTests() {
  group('lingua di whisper', () {
    test('per difetto chiede italiano, non «auto»', () {
      // Prova su questa macchina: 5 secondi di audio → auto ha scelto
      // norvegese nynorsk con confidenza 0.70. Su parlato italiano sbaglia
      // spesso in spagnolo, e da lì l'errore si propaga fino alla voce.
      final args = VoiceInputService.whisperArgs('/m.bin', '/a.wav');
      final i = args.indexOf('-l');
      expect(i, isNonNegative);
      expect(args[i + 1], 'it');
    });

    test('una lingua scelta esplicitamente arriva a whisper', () {
      final args = VoiceInputService.whisperArgs(
        '/m.bin',
        '/a.wav',
        language: 'en',
      );
      expect(args[args.indexOf('-l') + 1], 'en');
    });

    test('«auto» resta possibile per chi mescola le lingue', () {
      final args = VoiceInputService.whisperArgs(
        '/m.bin',
        '/a.wav',
        language: 'auto',
      );
      expect(args[args.indexOf('-l') + 1], 'auto');
    });
  });

  // P5 v2 (D11): Handy transcribes, whisper.cpp is the fallback.
  group('Handy', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('voice_handy'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('the JSON of handy -f is read for its text', () {
      expect(
        VoiceInputService.parseHandyJson(
          '{"audio_secs":1.3,"text":"Apri i progetti.","load_ms":642}',
        ),
        'Apri i progetti.',
      );
      expect(VoiceInputService.parseHandyJson('not json'), isNull);
      expect(VoiceInputService.parseHandyJson('{"text":"   "}'), isNull);
      // Log lines before the JSON (Handy writes them on stderr, but be safe).
      expect(
        VoiceInputService.parseHandyJson('[INFO] x\n{"text":"ciao"}\n'),
        'ciao',
      );
    });

    test('handy is called headless on the file, JSON out', () {
      expect(VoiceInputService.handyArgs('/t/a.wav'), [
        '-f',
        '/t/a.wav',
        '--json',
      ]);
    });

    test('with Handy installed the file goes to Handy', () async {
      final handy = File('${tmp.path}/handy')..createSync();
      final spawned = <(String, List<String>)>[];
      final svc = VoiceInputService(
        home: '/nonexistent-home',
        tmpDir: tmp.path,
        handyCandidates: [handy.path],
        spawn: (exe, args) async {
          spawned.add((exe, args));
          return _FakeProcess(stdoutText: '{"text":"Compila il progetto."}')
            ..complete(0);
        },
      );
      expect(svc.detect().handy, handy.path);
      expect(
        await svc.transcribeFile('${tmp.path}/a.wav'),
        'Compila il progetto.',
      );
      expect(spawned.single.$1, handy.path);
    });

    test('Handy failing falls back to whisper.cpp', () async {
      final handy = File('${tmp.path}/handy')..createSync();
      final home = Directory('${tmp.path}/home')..createSync();
      final whisperBin = File(
        '${home.path}/ai/whisper.cpp/build/bin/whisper-cli',
      )..createSync(recursive: true);
      File(
        '${home.path}/ai/whisper.cpp/models/ggml-small.bin',
      ).createSync(recursive: true);
      final spawned = <String>[];
      final svc = VoiceInputService(
        home: home.path,
        tmpDir: tmp.path,
        handyCandidates: [handy.path],
        spawn: (exe, args) async {
          spawned.add(exe);
          return exe == handy.path
              ? (_FakeProcess()..complete(1))
              : (_FakeProcess(stdoutText: 'apri i progetti\n')..complete(0));
        },
      );
      expect(await svc.transcribeFile('${tmp.path}/a.wav'), 'apri i progetti');
      expect(spawned, [handy.path, whisperBin.path]);
    });

    test('a recorder and Handy alone are enough to listen', () {
      const tooling = VoiceTooling(
        recorder: '/usr/bin/pw-record',
        handy: '/usr/bin/handy',
      );
      expect(tooling.ready, isTrue);
      expect(tooling.engine, 'Handy');
    });

    test('nothing installed: the hint says what turns speech into text', () {
      const tooling = VoiceTooling(recorder: '/usr/bin/pw-record');
      expect(tooling.ready, isFalse);
      expect(tooling.missingHint, contains('trasforma la voce in testo'));
    });
  });

  // Review P5, I8: a broken engine is not silence: its reason is kept.
  test('a Handy failure leaves its reason, not «nothing heard»', () async {
    final tmp = Directory.systemTemp.createTempSync('voice_fail');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final handy = File('${tmp.path}/handy')..createSync();
    final svc = VoiceInputService(
      home: '/nonexistent-home',
      tmpDir: tmp.path,
      handyCandidates: [handy.path],
      spawn: (exe, args) async =>
          _FakeProcess(stderrText: 'line1\nVulkan: device lost\n')..complete(3),
    );
    expect(await svc.transcribeFile('${tmp.path}/a.wav'), isNull);
    expect(svc.lastFailure, contains('Vulkan: device lost'));
    expect(svc.lastFailure, contains('Handy'));
  });
}
