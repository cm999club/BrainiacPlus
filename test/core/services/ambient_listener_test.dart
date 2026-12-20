import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:flutter_test/flutter_test.dart';

/// A recorder whose "microphone" is whatever bytes the test pushes.
class _FakeRecorder implements Process {
  final _stdout = StreamController<List<int>>();
  var killed = false;

  void emit(List<int> bytes) => _stdout.add(bytes);
  Future<void> close() => _stdout.close();

  @override
  Stream<List<int>> get stdout => _stdout.stream;
  @override
  Stream<List<int>> get stderr => const Stream.empty();
  @override
  IOSink get stdin => throw UnimplementedError();
  @override
  Future<int> get exitCode async => 0;
  @override
  int get pid => 1;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    return true;
  }
}

/// One 20 ms frame at [level] (0..1).
Uint8List frame(double level) {
  final value = (level * 32767).round().clamp(-32768, 32767);
  final bytes = Uint8List(AmbientListener.frameBytes);
  final view = ByteData.sublistView(bytes);
  for (var i = 0; i < bytes.length ~/ 2; i++) {
    view.setInt16(i * 2, value, Endian.little);
  }
  return bytes;
}

Uint8List frames(double level, int count) {
  final out = BytesBuilder();
  for (var i = 0; i < count; i++) {
    out.add(frame(level));
  }
  return out.takeBytes();
}

void main() {
  _levelStreamTests();
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('bp-ambient'));
  tearDown(() => tmp.deleteSync(recursive: true));

  ({AmbientListener listener, _FakeRecorder recorder, List<String> seen})
  build({String? transcript, List<String>? sequence}) {
    final recorder = _FakeRecorder();
    final seen = <String>[];
    var call = 0;
    final listener = AmbientListener(
      source: ProcessAudioSource(spawn: (exe, args) async => recorder),
      transcribe: (path) async {
        seen.add(path);
        if (sequence != null) {
          return call < sequence.length ? sequence[call++] : null;
        }
        return transcript;
      },
      segmenter: SpeechSegmenter(
        threshold: 0.02,
        minSpeechFrames: 3,
        silenceFrames: 5,
        maxSegmentFrames: 200,
      ),
      tmpDir: tmp,
      watchExitSignals: false,
    );
    return (listener: listener, recorder: recorder, seen: seen);
  }

  test('stop e poi start: la stessa sorgente torna ad ascoltare', () async {
    // Orecchio spento e riacceso: il listener riusa la sorgente. Un
    // controller chiuso da close() finiva ogni nuova subscription subito,
    // e l'orecchio diceva «nessun microfono» fino al riavvio.
    final recorders = <_FakeRecorder>[];
    final heard = <AmbientHeard>[];
    final listener = AmbientListener(
      source: ProcessAudioSource(
        spawn: (exe, args) async {
          final r = _FakeRecorder();
          recorders.add(r);
          return r;
        },
      ),
      transcribe: (path) async => 'di nuovo qui',
      segmenter: SpeechSegmenter(
        threshold: 0.02,
        minSpeechFrames: 3,
        silenceFrames: 5,
        maxSegmentFrames: 200,
      ),
      tmpDir: tmp,
      watchExitSignals: false,
    );
    var died = false;
    listener.ended.listen((_) => died = true);
    listener.heard.listen(heard.add);

    expect(await listener.start(), isTrue);
    await listener.stop();
    expect(await listener.start(), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(died, isFalse);
    expect(listener.isListening, isTrue);

    recorders.last
      ..emit(frames(0.001, 5))
      ..emit(frames(0.3, 30))
      ..emit(frames(0.001, 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(heard.single.transcript, 'di nuovo qui');
    await listener.dispose();
  });

  test('il silenzio non fa mai partire whisper', () async {
    final h = build(transcript: 'niente');
    await h.listener.start();

    h.recorder.emit(frames(0.001, 100));
    await Future<void>.delayed(Duration.zero);

    expect(h.seen, isEmpty);
    await h.listener.dispose();
  });

  test('una frase viene trascritta una volta sola', () async {
    final h = build(transcript: 'ciao come stai');
    final heard = <AmbientHeard>[];
    h.listener.heard.listen(heard.add);
    await h.listener.start();

    h.recorder
      ..emit(frames(0.001, 5))
      ..emit(frames(0.3, 30))
      ..emit(frames(0.001, 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(h.seen, hasLength(1));
    expect(heard.single.transcript, 'ciao come stai');
    await h.listener.dispose();
  });

  test('senza il nome, ascolta ma non si considera interpellato', () async {
    final h = build(transcript: 'che tempo fa domani');
    final heard = <AmbientHeard>[];
    h.listener.heard.listen(heard.add);
    await h.listener.start();

    h.recorder
      ..emit(frames(0.3, 30))
      ..emit(frames(0.001, 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(heard.single.addressed, isFalse);
    await h.listener.dispose();
  });

  test('con il nome, si considera interpellato', () async {
    final h = build(transcript: 'brainiac apri il terminale');
    final heard = <AmbientHeard>[];
    h.listener.heard.listen(heard.add);
    await h.listener.start();

    h.recorder
      ..emit(frames(0.3, 30))
      ..emit(frames(0.001, 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(heard.single.addressed, isTrue);
    await h.listener.dispose();
  });

  test('un segmento troppo corto non arriva a whisper', () async {
    // Un colpo di tosse supera la soglia di volume ma non è una frase.
    final h = build(transcript: 'eh');
    await h.listener.start();

    h.recorder
      ..emit(frames(0.3, 5))
      ..emit(frames(0.001, 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(h.seen, isEmpty);
    await h.listener.dispose();
  });

  test(
    'i chunk arrivano spezzati a metà frame e non sfasano il flusso',
    () async {
      // Un pipe non consegna byte allineati ai frame: se il resto non viene
      // conservato, ogni chunk successivo verrebbe letto storto.
      final h = build(transcript: 'frase intera');
      final heard = <AmbientHeard>[];
      h.listener.heard.listen(heard.add);
      await h.listener.start();

      final speech = frames(0.3, 30);
      h.recorder
        ..emit(speech.sublist(0, 333))
        ..emit(speech.sublist(333))
        ..emit(frames(0.001, 10));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(heard, hasLength(1));
      await h.listener.dispose();
    },
  );

  test('una trascrizione vuota non genera un evento fantasma', () async {
    final h = build(transcript: '   ');
    final heard = <AmbientHeard>[];
    h.listener.heard.listen(heard.add);
    await h.listener.start();

    h.recorder
      ..emit(frames(0.3, 30))
      ..emit(frames(0.001, 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(heard, isEmpty);
    await h.listener.dispose();
  });

  test('due frasi di seguito sono due eventi', () async {
    final h = build(sequence: ['prima frase', 'seconda frase']);
    final heard = <AmbientHeard>[];
    h.listener.heard.listen(heard.add);
    await h.listener.start();

    for (var i = 0; i < 2; i++) {
      h.recorder
        ..emit(frames(0.3, 30))
        ..emit(frames(0.001, 10));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    expect(heard.map((h) => h.transcript), ['prima frase', 'seconda frase']);
    await h.listener.dispose();
  });

  test('fermarsi uccide il registratore e non lascia file in giro', () async {
    final h = build(transcript: 'qualcosa');
    await h.listener.start();

    h.recorder
      ..emit(frames(0.3, 30))
      ..emit(frames(0.001, 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await h.listener.stop();

    expect(h.recorder.killed, isTrue);
    expect(h.listener.isListening, isFalse);
    expect(tmp.listSync(), isEmpty);
  });

  test('un registratore che non parte viene ammesso, non simulato', () async {
    final listener = AmbientListener(
      source: ProcessAudioSource(
        spawn: (exe, args) async => throw ProcessException(exe, args, 'x'),
      ),
      transcribe: (path) async => null,
      tmpDir: tmp,
      watchExitSignals: false,
    );

    expect(await listener.start(), isFalse);
    expect(listener.isListening, isFalse);
    await listener.dispose();
  });

  test(
    'se il registratore muore da solo, smette di dirsi in ascolto',
    () async {
      // Trovato dal vero: uccidendo pw-record da fuori, l'indicatore restava
      // acceso su un microfono chiuso da minuti.
      final h = build(transcript: 'x');
      var ended = 0;
      h.listener.ended.listen((_) => ended++);
      await h.listener.start();
      expect(h.listener.isListening, isTrue);

      await h.recorder.close();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(h.listener.isListening, isFalse);
      expect(ended, 1);
      await h.listener.dispose();
    },
  );

  test('una fermata voluta non viene scambiata per una morte', () async {
    final h = build(transcript: 'x');
    var ended = 0;
    h.listener.ended.listen((_) => ended++);
    await h.listener.start();

    await h.listener.stop();
    await h.recorder.close();
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(ended, 0);
    await h.listener.dispose();
  });

  test('sospeso, non sente nemmeno una frase intera', () async {
    // Il ciclo che questo impedisce: il Core risponde a voce, il microfono
    // sente la risposta, whisper la trascrive, e se contiene il nome il Core
    // si risveglia da solo.
    final h = build(transcript: 'la mia stessa voce');
    final heard = <AmbientHeard>[];
    h.listener.heard.listen(heard.add);
    await h.listener.start();

    h.listener.suspend();
    h.recorder
      ..emit(frames(0.4, 40))
      ..emit(frames(0.001, 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(h.seen, isEmpty);
    expect(heard, isEmpty);
    await h.listener.dispose();
  });

  test('ripreso, torna a sentire', () async {
    final h = build(transcript: 'di nuovo qui');
    final heard = <AmbientHeard>[];
    h.listener.heard.listen(heard.add);
    await h.listener.start();

    h.listener.suspend();
    h.recorder.emit(frames(0.4, 20));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    h.listener.resume();

    h.recorder
      ..emit(frames(0.4, 30))
      ..emit(frames(0.001, 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(heard.map((e) => e.transcript), ['di nuovo qui']);
    await h.listener.dispose();
  });

  test('sospendere a metà frase butta via il pezzo raccolto', () async {
    // Altrimenti alla ripresa la coda della frase precedente si
    // incollerebbe all'inizio di quella nuova.
    final h = build(transcript: 'mezza frase');
    await h.listener.start();

    h.recorder.emit(frames(0.4, 20));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(h.listener.segmenter.inSpeech, isTrue);

    h.listener.suspend();
    expect(h.listener.segmenter.inSpeech, isFalse);

    h.recorder.emit(frames(0.001, 10));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(h.seen, isEmpty);
    await h.listener.dispose();
  });

  test('sospendere non chiude il microfono: riprendere è immediato', () async {
    final h = build(transcript: 'x');
    await h.listener.start();

    h.listener.suspend();

    expect(h.listener.isListening, isTrue);
    expect(h.listener.isSuspended, isTrue);
    expect(h.recorder.killed, isFalse);
    await h.listener.dispose();
  });
}

void _levelStreamTests() {
  group('il livello arriva al Core', () {
    test('sospendendo, il livello scende a zero: un microfono chiuso deve '
        'sembrare chiuso', () async {
      final recorder = _FakeRecorder();
      final listener = AmbientListener(
        source: ProcessAudioSource(spawn: (exe, args) async => recorder),
        transcribe: (path) async => null,
        watchExitSignals: false,
      );
      final levels = <double>[];
      listener.level.listen(levels.add);
      await listener.start();

      recorder.emit(frames(0.4, 12));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(levels.any((l) => l > 0), isTrue, reason: 'deve aver reagito');

      listener.suspend();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(levels.last, 0);

      await listener.dispose();
    });

    test('il silenzio non produce un livello acceso', () async {
      final recorder = _FakeRecorder();
      final listener = AmbientListener(
        source: ProcessAudioSource(spawn: (exe, args) async => recorder),
        transcribe: (path) async => null,
        watchExitSignals: false,
      );
      final levels = <double>[];
      listener.level.listen(levels.add);
      await listener.start();

      recorder.emit(frames(0.0, 30));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(levels.every((l) => l == 0), isTrue);
      await listener.dispose();
    });
  });
}
