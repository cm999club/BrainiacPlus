import 'dart:typed_data';

import 'package:brainiac_plus/core/services/ambient_listening.dart';
import 'package:brainiac_plus/core/services/audio_source.dart';
import 'package:flutter_test/flutter_test.dart';

/// Feeds a run of frames at one loudness and collects the events.
List<SpeechEvent> feed(SpeechSegmenter s, List<(double, int)> runs) {
  final events = <SpeechEvent>[];
  for (final (rms, count) in runs) {
    for (var i = 0; i < count; i++) {
      final e = s.add(rms);
      if (e != null) events.add(e);
    }
  }
  return events;
}

void main() {
  _conversationTests();
  _levelMeterTests();
  _orphanTests();
  group('VAD: dove comincia e dove finisce il parlato', () {
    SpeechSegmenter make() => SpeechSegmenter(
      threshold: 0.02,
      minSpeechFrames: 3,
      silenceFrames: 5,
      maxSegmentFrames: 50,
    );

    test('il silenzio non apre niente: è il caso normale della giornata', () {
      expect(feed(make(), [(0.001, 200)]), isEmpty);
    });

    test('una frase apre e chiude un segmento', () {
      final events = feed(make(), [(0.001, 10), (0.2, 20), (0.001, 10)]);
      expect(events, [SpeechEvent.started, SpeechEvent.ended]);
    });

    test('un colpo secco non è parlato', () {
      // Una porta che sbatte è un frame o due. Senza questa soglia, whisper
      // verrebbe svegliato da ogni rumore della stanza.
      expect(feed(make(), [(0.001, 5), (0.9, 2), (0.001, 20)]), isEmpty);
    });

    test('una pausa fra due parole non chiude la frase', () {
      final events = feed(make(), [
        (0.2, 10),
        (0.001, 3), // pausa più corta della soglia di silenzio
        (0.2, 10),
        (0.001, 10),
      ]);
      expect(events, [SpeechEvent.started, SpeechEvent.ended]);
    });

    test('chi non smette mai di parlare viene comunque chiuso', () {
      // Una televisione accesa non deve far crescere un segmento all'infinito.
      final events = feed(make(), [(0.3, 200)]);
      expect(events.first, SpeechEvent.started);
      expect(events, contains(SpeechEvent.ended));
    });

    test('dopo un segmento il segmentatore è pronto per il successivo', () {
      final s = make();
      feed(s, [(0.2, 10), (0.001, 10)]);
      expect(s.inSpeech, isFalse);

      final events = feed(s, [(0.2, 10), (0.001, 10)]);
      expect(events, [SpeechEvent.started, SpeechEvent.ended]);
    });

    test('reset() abbandona un segmento a metà', () {
      final s = make();
      feed(s, [(0.2, 10)]);
      expect(s.inSpeech, isTrue);
      s.reset();
      expect(s.inSpeech, isFalse);
    });
  });

  group('loudness', () {
    test('il silenzio digitale è zero', () {
      expect(rmsOf(Int16List.fromList(List.filled(100, 0))), 0);
    });

    test('un segnale a fondo scala è circa 1', () {
      expect(
        rmsOf(Int16List.fromList(List.filled(100, 32767))),
        closeTo(1.0, 0.01),
      );
    });

    test('un blocco vuoto non fa dividere per zero', () {
      expect(rmsOf(Int16List(0)), 0);
    });

    test('i byte grezzi diventano campioni con il segno giusto', () {
      // -1 little-endian, poi 256.
      final samples = pcm16From(Uint8List.fromList([0xFF, 0xFF, 0x00, 0x01]));
      expect(samples, [-1, 256]);
    });
  });

  group('wake word', () {
    test('il nome scritto giusto sveglia', () {
      expect(hasWakeWord('ciao Brainiac, che ore sono?'), isTrue);
    });

    test('sveglia anche quando whisper lo sbaglia, che è la norma', () {
      // Un nome inventato viene trascritto a orecchio: pretendere
      // l'ortografia esatta sarebbe una wake word che non funziona.
      for (final heard in [
        'brainiak',
        'braniac',
        'brainiack',
        'brainiac,',
        'BRAINIAC!',
        'brain iac',
      ]) {
        expect(hasWakeWord('ehi $heard ci sei'), isTrue, reason: heard);
      }
    });

    test('gli accenti non lo confondono', () {
      expect(hasWakeWord('bràiniac'), isTrue);
    });

    test('una parola qualsiasi non sveglia', () {
      for (final other in [
        'buongiorno come stai',
        'apri il terminale',
        'branzino',
        '',
        '   ',
      ]) {
        expect(hasWakeWord(other), isFalse, reason: '«$other»');
      }
    });

    test('la tolleranza non è così larga da svegliarsi su tutto', () {
      // «bravi» dista poco ma non è il nome: due lettere di tolleranza sono
      // il compromesso, e questo test è dove si vede se cresce troppo.
      expect(hasWakeWord('bravi tutti'), isFalse);
    });
  });

  group('distanza di edit', () {
    test('casi base', () {
      expect(editDistance('', ''), 0);
      expect(editDistance('abc', 'abc'), 0);
      expect(editDistance('', 'abc'), 3);
      expect(editDistance('abc', ''), 3);
    });

    test('una sostituzione, una inserzione, una cancellazione', () {
      expect(editDistance('brainiac', 'brainiak'), 1);
      expect(editDistance('brainiac', 'braniac'), 1);
      expect(editDistance('brainiac', 'brainiacs'), 1);
    });

    test('è simmetrica', () {
      expect(editDistance('gatto', 'ratto'), editDistance('ratto', 'gatto'));
    });
  });

  group('WAV per whisper', () {
    test('l\'intestazione dice quello che deve dire', () {
      final pcm = Uint8List.fromList(List.filled(1000, 0));
      final wav = wavFromPcm16(pcm);

      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
      expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
      expect(wav.length, 44 + pcm.length);

      final view = ByteData.sublistView(wav);
      expect(view.getUint32(24, Endian.little), 16000, reason: 'sample rate');
      expect(view.getUint16(22, Endian.little), 1, reason: 'canali');
      expect(view.getUint16(34, Endian.little), 16, reason: 'bit');
      expect(view.getUint32(40, Endian.little), pcm.length);
    });

    test('un WAV vuoto resta un file valido', () {
      final wav = wavFromPcm16(Uint8List(0));
      expect(wav.length, 44);
      expect(ByteData.sublistView(wav).getUint32(4, Endian.little), 36);
    });
  });
}

void _conversationTests() {
  group('togliere il nome dalla frase', () {
    test('nome più richiesta: resta la richiesta', () {
      expect(stripWakeWord('Brainiac, che ore sono?'), 'che ore sono');
    });

    test('solo il nome: non resta niente da chiedere', () {
      // Mandare «brainiac» al modello sarebbe una risposta a niente.
      expect(stripWakeWord('Brainiac'), isEmpty);
      expect(stripWakeWord('ehi Brainiac!'), isEmpty);
      expect(stripWakeWord('ok brainiak'), isEmpty);
    });

    test('anche il nome storpiato viene tolto', () {
      expect(stripWakeWord('braniac apri il terminale'), 'apri il terminale');
      expect(stripWakeWord('brain iac come stai'), 'come stai');
    });

    test('una frase senza nome resta intera', () {
      expect(stripWakeWord('che tempo fa domani'), 'che tempo fa domani');
    });
  });

  group('finestra di conversazione', () {
    test('chiusa finché non viene aperta', () {
      var now = DateTime(2026);
      final w = ConversationWindow(
        duration: const Duration(seconds: 10),
        now: () => now,
      );
      expect(w.isOpen, isFalse);
    });

    test('aperta, il seguito conta come rivolto all\'assistente', () {
      var now = DateTime(2026);
      final w = ConversationWindow(
        duration: const Duration(seconds: 10),
        now: () => now,
      );

      w.open();
      now = now.add(const Duration(seconds: 9));
      expect(w.isOpen, isTrue);
    });

    test('scaduta, si torna a pretendere il nome', () {
      var now = DateTime(2026);
      final w = ConversationWindow(
        duration: const Duration(seconds: 10),
        now: () => now,
      );

      w.open();
      now = now.add(const Duration(seconds: 11));
      expect(w.isOpen, isFalse);
    });

    test(
      'ogni scambio la prolunga: una conversazione vera non scade a metà',
      () {
        var now = DateTime(2026);
        final w = ConversationWindow(
          duration: const Duration(seconds: 10),
          now: () => now,
        );

        w.open();
        now = now.add(const Duration(seconds: 8));
        w.open();
        now = now.add(const Duration(seconds: 8));
        expect(w.isOpen, isTrue);
      },
    );

    test('chiuderla a mano ha effetto immediato', () {
      var now = DateTime(2026);
      final w = ConversationWindow(
        duration: const Duration(seconds: 10),
        now: () => now,
      );
      w.open();
      w.close();
      expect(w.isOpen, isFalse);
    });
  });
}

void _levelMeterTests() {
  group('livello della voce', () {
    test('il silenzio resta zero, senza strisciare verso l\'alto', () {
      final m = LevelMeter();
      for (var i = 0; i < 50; i++) {
        m.add(0);
      }
      expect(m.value, 0);
    });

    test('sale subito quando parli', () {
      // Attacco rapido: se il Core rispondesse con mezzo secondo di ritardo
      // non sembrerebbe che ti ascolta, sembrerebbe che ci pensa su.
      final m = LevelMeter();
      m.add(0.2);
      expect(m.value, greaterThan(0.5));
    });

    test('scende piano quando smetti', () {
      final m = LevelMeter();
      for (var i = 0; i < 5; i++) {
        m.add(0.2);
      }
      final peak = m.value;

      m.add(0);
      // Un rilascio lento è ciò che rende il movimento una voce e non uno
      // sfarfallio: dopo un solo frame di silenzio è ancora quasi su.
      expect(m.value, lessThan(peak));
      expect(m.value, greaterThan(peak * 0.8));
    });

    test('non supera mai il fondo scala, per quanto forte sia il suono', () {
      final m = LevelMeter();
      for (var i = 0; i < 20; i++) {
        m.add(1.0);
      }
      expect(m.value, lessThanOrEqualTo(1.0));
    });

    test('torna esattamente a zero, non a un residuo che resta acceso', () {
      final m = LevelMeter();
      m.add(0.3);
      for (var i = 0; i < 400; i++) {
        m.add(0);
      }
      expect(m.value, 0);
    });

    test('reset() lo azzera subito', () {
      final m = LevelMeter()..add(0.5);
      m.reset();
      expect(m.value, 0);
    });
  });
}

void _orphanTests() {
  group('registratori orfani', () {
    RecorderProcess proc(int pid, String cmd, {required bool parentIsApp}) =>
        (pid: pid, commandLine: cmd, parentIsApp: parentIsApp);

    const ours =
        '/usr/bin/pw-record --raw --target mic --rate 16000 '
        '--channels 1 --format s16 -';

    test('un registratore nostro con il padre morto va ucciso', () {
      // Osservato due volte dal vero: l'app muore, pw-record viene riadottato
      // da systemd e resta a tenere il microfono.
      expect(orphanedRecorders([proc(10, ours, parentIsApp: false)]), [10]);
    });

    test('quello dell\'app viva non si tocca', () {
      expect(orphanedRecorders([proc(11, ours, parentIsApp: true)]), isEmpty);
    });

    test('una registrazione dell\'utente non è nostra, e resta viva', () {
      // La riga che rende sicuro tutto il meccanismo: uccidere la
      // registrazione di qualcun altro perché è pw-record sarebbe
      // imperdonabile.
      for (final altrui in [
        'pw-record concerto.wav',
        'pw-record --rate 48000 --channels 2 intervista.wav',
        'pw-record --raw --rate 44100 --format s16 podcast.raw',
      ]) {
        expect(
          orphanedRecorders([proc(12, altrui, parentIsApp: false)]),
          isEmpty,
          reason: altrui,
        );
      }
    });

    test('fra tanti processi sceglie solo i propri orfani', () {
      final victims = orphanedRecorders([
        proc(1, ours, parentIsApp: true),
        proc(2, ours, parentIsApp: false),
        proc(3, 'pw-record musica.wav', parentIsApp: false),
        proc(4, ours, parentIsApp: false),
      ]);
      expect(victims, [2, 4]);
    });

    test('nessun processo, nessuna vittima', () {
      expect(orphanedRecorders(const []), isEmpty);
    });
  });
}
