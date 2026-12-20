import 'dart:async';

import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:flutter_test/flutter_test.dart';

/// A source with no process behind it at all — which is the whole point of
/// the seam: the pipeline can now be driven from anywhere, including a phone.
class FakeAudioSource implements AudioSource {
  final _frames = StreamController<List<int>>.broadcast();
  bool _open = false;
  var closed = 0;

  @override
  final String label;

  /// Refuses to start, the way a missing recorder or a refused connection
  /// would.
  final bool refuseToOpen;

  FakeAudioSource({this.label = 'sorgente finta', this.refuseToOpen = false});

  void emit(List<int> bytes) => _frames.add(bytes);
  Future<void> endOnItsOwn() => _frames.close();

  @override
  Stream<List<int>> get frames => _frames.stream;
  @override
  bool get isOpen => _open;
  @override
  Future<bool> open() async {
    if (refuseToOpen) return false;
    return _open = true;
  }

  @override
  Future<void> close() async {
    _open = false;
    closed++;
  }
}

List<int> frames(double level, int count) {
  final value = (level * 32767).round().clamp(-32768, 32767);
  final out = <int>[];
  for (var f = 0; f < count; f++) {
    for (var i = 0; i < AmbientListener.frameBytes ~/ 2; i++) {
      out
        ..add(value & 0xFF)
        ..add((value >> 8) & 0xFF);
    }
  }
  return out;
}

void main() {
  group('la pipeline gira su una sorgente qualsiasi', () {
    test('una sorgente senza processi alimenta VAD e trascrizione', () async {
      // È questo che rende possibile il telefono: nessun pw-record, nessun
      // Process finto, solo byte che arrivano da qualche parte.
      final source = FakeAudioSource();
      final heard = <AmbientHeard>[];
      final listener = AmbientListener(
        source: source,
        transcribe: (path) async => 'brainiac ci sei',
        segmenter: SpeechSegmenter(
          threshold: 0.02,
          minSpeechFrames: 3,
          silenceFrames: 5,
          maxSegmentFrames: 200,
        ),
        watchExitSignals: false,
      );
      listener.heard.listen(heard.add);

      expect(await listener.start(), isTrue);
      source
        ..emit(frames(0.3, 30))
        ..emit(frames(0.0, 10));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(heard.single.transcript, 'brainiac ci sei');
      expect(heard.single.addressed, isTrue);
      await listener.dispose();
    });

    test(
      'una sorgente che rifiuta di aprirsi viene ammessa, non simulata',
      () async {
        final listener = AmbientListener(
          source: FakeAudioSource(refuseToOpen: true),
          transcribe: (path) async => null,
          watchExitSignals: false,
        );

        expect(await listener.start(), isFalse);
        expect(listener.isListening, isFalse);
        await listener.dispose();
      },
    );

    test('fermarsi chiude la sorgente, qualunque essa sia', () async {
      final source = FakeAudioSource();
      final listener = AmbientListener(
        source: source,
        transcribe: (path) async => null,
        watchExitSignals: false,
      );

      await listener.start();
      await listener.stop();

      expect(source.closed, 1);
      expect(listener.isListening, isFalse);
      await listener.dispose();
    });

    test('una sorgente che muore da sola lo dichiara', () async {
      // Vale per il registratore ucciso e varrà per il telefono che esce
      // dalla rete: la pipeline non deve continuare a dirsi in ascolto.
      final source = FakeAudioSource();
      var ended = 0;
      final listener = AmbientListener(
        source: source,
        transcribe: (path) async => null,
        watchExitSignals: false,
      );
      listener.ended.listen((_) => ended++);

      await listener.start();
      await source.endOnItsOwn();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(listener.isListening, isFalse);
      expect(ended, 1);
      await listener.dispose();
    });
  });

  group('la sorgente locale promette un formato preciso', () {
    test('gli argomenti dichiarano 16 kHz mono s16', () {
      // A qualsiasi altra frequenza il VAD legge rumore: il formato non è
      // una preferenza, è un contratto fra le due estremità.
      final args = ProcessAudioSource().arguments;
      expect(args, containsAllInOrder(['--rate', '16000']));
      expect(args, containsAllInOrder(['--channels', '1']));
      expect(args, containsAllInOrder(['--format', 's16']));
      expect(args, contains('--raw'));
    });

    test('senza dispositivo scelto non passa --target', () {
      expect(ProcessAudioSource().arguments, isNot(contains('--target')));
    });

    test('con un dispositivo scelto lo nomina', () {
      final args = ProcessAudioSource(deviceId: 'cuffie').arguments;
      expect(args, containsAllInOrder(['--target', 'cuffie']));
    });

    test('ha un'
        "'"
        'etichetta leggibile: l'
        "'"
        'orecchio deve dire da dove ascolta', () {
      expect(ProcessAudioSource().label, isNotEmpty);
      expect(
        FakeAudioSource(label: 'telefono di Genna').label,
        'telefono di Genna',
      );
    });
  });
}
