import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart';
import 'package:flutter_test/flutter_test.dart';

const _fullInput = VoiceTooling(
  recorder: '/usr/bin/pw-record',
  whisper: '/home/u/ai/whisper.cpp/build/bin/whisper-cli',
  model: '/home/u/ai/whisper.cpp/models/ggml-small.bin',
);

const _fullOutput = TtsTooling(
  piper: '/home/u/ai/piper/piper/piper',
  voice: '/home/u/ai/piper/voices/it_IT-paola-medium.onnx',
  player: '/usr/bin/pw-play',
);

const _realMic = MicDiagnosis(
  health: MicHealth.ok,
  sources: [AudioSource(id: 'mic', label: 'Microfono', isMonitor: false)],
);

const _onlyMonitors = MicDiagnosis(
  health: MicHealth.onlyMonitors,
  sources: [AudioSource(id: 'hdmi.monitor', label: 'HDMI', isMonitor: true)],
);

VoiceStatus _status({
  VoiceTooling input = _fullInput,
  TtsTooling output = _fullOutput,
  MicDiagnosis mic = _realMic,
  String? chosen,
}) =>
    VoiceStatus(input: input, output: output, mic: mic, chosenDeviceId: chosen);

void main() {
  group('canListen', () {
    test('serve sia il tooling sia un microfono vero', () {
      expect(_status().canListen, isTrue);
      expect(_status(input: const VoiceTooling()).canListen, isFalse);
      expect(_status(mic: _onlyMonitors).canListen, isFalse);
    });

    test(
      'una sorgente scelta a mano viene rispettata, anche se è un monitor',
      () {
        // Registrare le casse è una scelta legittima (catturare un video, per
        // esempio): se l'utente l'ha indicata esplicitamente non la scavalchiamo.
        expect(
          _status(mic: _onlyMonitors, chosen: 'hdmi.monitor').canListen,
          isTrue,
        );
      },
    );

    test('senza whisper la scelta manuale non basta', () {
      expect(
        _status(input: const VoiceTooling(), chosen: 'mic').canListen,
        isFalse,
      );
    });
  });

  group('headline', () {
    test('descrive le quattro combinazioni in modo distinto', () {
      final headlines = {
        _status().headline,
        _status(output: const TtsTooling()).headline,
        _status(mic: _onlyMonitors).headline,
        _status(
          input: const VoiceTooling(),
          output: const TtsTooling(),
        ).headline,
      };
      expect(headlines, hasLength(4));
    });

    // Diceva «il Core risponde a voce» guardando solo gli strumenti, sopra
    // l'interruttore «Leggi le risposte ad alta voce» spento: il titolo
    // promette solo quel che gli strumenti garantiscono.
    test('con tutto a posto dice che la voce è pronta, senza promettere '
        'risposte a voce', () {
      expect(_status().headline, contains('Voce pronta'));
      expect(_status().headline, isNot(contains('risponde a voce')));
    });

    test('senza microfono dice che non può sentirti', () {
      expect(_status(mic: _onlyMonitors).headline, contains('sentirti'));
    });
  });

  group('sorgenti selezionabili', () {
    AudioSource src(String id, {bool monitor = false}) =>
        AudioSource(id: id, label: id, isMonitor: monitor);

    test('un dispositivo salvato e poi scollegato resta nell\'elenco, '
        'segnalato come assente', () {
      // Senza questo il menu aveva un valore che non corrispondeva a nessuna
      // voce: assertion di Flutter, e l'intero pannello Voce non si apriva.
      final s = VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: MicDiagnosis(health: MicHealth.ok, sources: [src('integrato')]),
        chosenDeviceId: 'cuffie-usb-scollegate',
      );

      final ids = s.pickableSources.map((x) => x.id).toList();
      expect(ids, contains('cuffie-usb-scollegate'));
      expect(
        s.pickableSources
            .firstWhere((x) => x.id == 'cuffie-usb-scollegate')
            .label,
        contains('non collegata'),
      );
    });

    test('una sorgente elencata due volte compare una volta sola', () {
      // L'altro modo in cui il menu andava in assertion: due voci con lo
      // stesso valore.
      final s = VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: MicDiagnosis(
          health: MicHealth.ok,
          sources: [src('mic'), src('mic'), src('altro')],
        ),
      );

      expect(s.pickableSources.map((x) => x.id), ['mic', 'altro']);
    });

    test('il dispositivo scelto ed esistente non viene duplicato', () {
      final s = VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: MicDiagnosis(health: MicHealth.ok, sources: [src('mic')]),
        chosenDeviceId: 'mic',
      );

      expect(s.pickableSources, hasLength(1));
      expect(s.pickableSources.single.label, isNot(contains('non collegata')));
    });

    test('senza scelta esplicita l\'elenco è quello del sistema', () {
      final s = VoiceStatus(
        input: _fullInput,
        output: _fullOutput,
        mic: MicDiagnosis(health: MicHealth.ok, sources: [src('a'), src('b')]),
      );
      expect(s.pickableSources.map((x) => x.id), ['a', 'b']);
    });
  });
}
