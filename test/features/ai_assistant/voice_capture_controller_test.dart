import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show composerPrefillProvider;
import 'package:brainiac_plus/features/ai_assistant/controllers/voice_capture_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeVoice extends VoiceInputService {
  final String? transcript;
  final bool ready;
  _FakeVoice({this.transcript, this.ready = true}) : super(home: '/fake');

  @override
  VoiceTooling detect() => ready
      ? const VoiceTooling(recorder: '/r', whisper: '/w', model: '/m')
      : const VoiceTooling();

  /// This fake's machine has a working microphone — the diagnosis gate is
  /// exercised on its own, in the service tests.
  @override
  Future<MicDiagnosis> diagnose() async => const MicDiagnosis(
    health: MicHealth.ok,
    sources: [AudioSource(id: 'mic', label: 'Microfono', isMonitor: false)],
  );

  @override
  Future<bool> startRecording({String? deviceId}) async => true;

  /// La lingua chiesta all'ultima trascrizione: è ciò che decide se
  /// l'italiano viene capito come italiano.
  String? askedLanguage;

  @override
  Future<String?> stopAndTranscribe({String language = 'it'}) async {
    askedLanguage = language;
    return transcript;
  }
}

void main() {
  // Il controller legge ora il dispositivo scelto dai settings.
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  ProviderContainer withVoice(VoiceInputService svc) {
    final c = ProviderContainer(
      overrides: [voiceInputServiceProvider.overrideWithValue(svc)],
    );
    addTearDown(c.dispose);
    return c;
  }

  test(
    'toggle → recording → toggle → transcript nel prefill del composer',
    () async {
      final c = withVoice(_FakeVoice(transcript: 'accendi il core'));
      final ctrl = c.read(voiceCaptureProvider.notifier);

      expect(await ctrl.toggle(), VoiceToggleResult.started);
      expect(c.read(voiceCaptureProvider), VoiceCaptureState.recording);

      expect(await ctrl.toggle(), VoiceToggleResult.transcribed);
      expect(c.read(voiceCaptureProvider), VoiceCaptureState.idle);
      expect(c.read(composerPrefillProvider), 'accendi il core');
    },
  );

  test('trascrizione vuota: empty, prefill intatto', () async {
    final c = withVoice(_FakeVoice(transcript: null));
    final ctrl = c.read(voiceCaptureProvider.notifier);
    await ctrl.toggle();
    expect(await ctrl.toggle(), VoiceToggleResult.empty);
    expect(c.read(composerPrefillProvider), isNull);
  });

  test('tooling mancante: missingTooling, stato fermo su idle', () async {
    final c = withVoice(_FakeVoice(ready: false));
    expect(
      await c.read(voiceCaptureProvider.notifier).toggle(),
      VoiceToggleResult.missingTooling,
    );
    expect(c.read(voiceCaptureProvider), VoiceCaptureState.idle);
  });

  test('in focus mode il trascritto non passa dal composer ma è disponibile '
      'sul controller', () async {
    // La chat a tutto schermo non ha un campo di testo che l'utente sta
    // guardando: riempirlo sarebbe scrivere in una stanza vuota.
    final c = withVoice(_FakeVoice(transcript: 'che ore sono'));
    final ctrl = c.read(voiceCaptureProvider.notifier);

    await ctrl.toggle(toComposer: false);
    expect(await ctrl.toggle(toComposer: false), VoiceToggleResult.transcribed);

    expect(ctrl.lastTranscript, 'che ore sono');
    expect(c.read(composerPrefillProvider), isNull);
  });

  test('il percorso normale continua a riempire il composer', () async {
    final c = withVoice(_FakeVoice(transcript: 'ciao'));
    final ctrl = c.read(voiceCaptureProvider.notifier);

    await ctrl.toggle();
    await ctrl.toggle();

    expect(c.read(composerPrefillProvider), 'ciao');
    expect(ctrl.lastTranscript, 'ciao');
  });

  test('il microfono si chiude da solo: lo stato lo segue, e le parole vanno '
      'nel composer anche se la voce era di Ctrl+M', () async {
    final voice = _FakeVoice(transcript: 'una frase lunga');
    final c = withVoice(voice);
    await c.read(voiceCaptureProvider.notifier).toggle(toComposer: false);
    expect(c.read(voiceCaptureProvider.notifier).recordingSince, isNotNull);

    voice.onCaptureEnded!(VoiceCaptureEnd.limit);
    await pumpEventQueue();

    expect(c.read(voiceCaptureProvider), VoiceCaptureState.idle);
    expect(c.read(voiceCaptureProvider.notifier).recordingSince, isNull);
    expect(c.read(composerPrefillProvider), 'una frase lunga');
    final ended = c.read(voiceCaptureEndedProvider)!;
    expect(ended.end, VoiceCaptureEnd.limit);
    expect(ended.wordsInChat, isTrue);
  });

  test('whisper riceve l\'italiano, non «auto»: indovinare la lingua da pochi '
      'secondi la sbaglia, e un italiano preso per spagnolo diventa una '
      'risposta in spagnolo', () async {
    final voice = _FakeVoice(transcript: 'buongiorno');
    final c = withVoice(voice);
    final ctrl = c.read(voiceCaptureProvider.notifier);

    await ctrl.toggle();
    await ctrl.toggle();

    expect(voice.askedLanguage, 'it');
    expect(voice.askedLanguage, isNot('auto'));
  });
}
