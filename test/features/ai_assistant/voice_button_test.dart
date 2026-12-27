import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/features/ai_assistant/models/chat_composition.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/voice_capture_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_input_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A voice pipeline that "hears" a fixed sentence — no mic, no whisper.
class _FakeVoice extends VoiceInputService {
  final String transcript;
  bool recording = false;
  _FakeVoice(this.transcript) : super(home: '/fake');

  @override
  VoiceTooling detect() => const VoiceTooling(
    recorder: '/fake/pw-record',
    whisper: '/fake/whisper-cli',
    model: '/fake/ggml-small.bin',
  );

  /// This fake's machine has a working microphone — the diagnosis gate is
  /// exercised on its own, in the service tests.
  @override
  Future<MicDiagnosis> diagnose() async => const MicDiagnosis(
    health: MicHealth.ok,
    sources: [AudioSource(id: 'mic', label: 'Microfono', isMonitor: false)],
  );

  @override
  Future<bool> startRecording({String? deviceId}) async {
    recording = true;
    return true;
  }

  @override
  Future<String?> stopAndTranscribe({String language = 'it'}) async {
    recording = false;
    return transcript;
  }
}

void main() {
  Future<void> pump(WidgetTester tester, VoiceInputService voice) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [voiceInputServiceProvider.overrideWithValue(voice)],
        child: MaterialApp(
          home: Scaffold(body: ChatInputBar(onSend: (ChatComposition _) {})),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('mic → parla → stop: il transcript finisce NEL campo, '
      'mai auto-inviato', (tester) async {
    var sent = 0;
    final voice = _FakeVoice('accendi il core');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [voiceInputServiceProvider.overrideWithValue(voice)],
        child: MaterialApp(
          home: Scaffold(body: ChatInputBar(onSend: (_) => sent++)),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byIcon(Icons.mic_none_rounded));
    await tester.pump();
    expect(voice.recording, isTrue);
    expect(find.byIcon(Icons.mic_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.mic_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('accendi il core'), findsOneWidget);
    expect(sent, 0, reason: 'la voce non deve MAI auto-inviare');
  });

  testWidgets('il tempo scorre anche se ad ascoltare non è stato il pulsante, '
      'e la barra se ne va col microfono', (tester) async {
    final voice = _FakeVoice('accendi il core');
    await pump(tester, voice);
    final c = ProviderScope.containerOf(
      tester.element(find.byType(ChatInputBar)),
    );
    // Ctrl+M, o un clic sul Core.
    await c.read(voiceCaptureProvider.notifier).toggle(toComposer: false);
    await tester.pump();
    expect(find.text('0:00'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('0:02'), findsOneWidget);

    voice.onCaptureEnded!(VoiceCaptureEnd.lost);
    await tester.pump();
    await tester.pump();
    expect(find.text('Sto ascoltando'), findsNothing);
    expect(find.text('accendi il core'), findsOneWidget);
  });

  testWidgets('dettato prima che il campo ci fosse: lo aspetta', (
    tester,
  ) async {
    final voice = _FakeVoice('apri i conti');
    final c = ProviderContainer(
      overrides: [voiceInputServiceProvider.overrideWithValue(voice)],
    );
    addTearDown(c.dispose);
    await c.read(voiceCaptureProvider.notifier).toggle();
    await c.read(voiceCaptureProvider.notifier).toggle();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          home: Scaffold(body: ChatInputBar(onSend: (ChatComposition _) {})),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('apri i conti'), findsOneWidget);
  });

  testWidgets('trascrizione vuota: snackbar onesta, campo intatto', (
    tester,
  ) async {
    final voice = _FakeVoice('');
    await pump(tester, voice);

    await tester.tap(find.byIcon(Icons.mic_none_rounded));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.mic_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Non ho colto nulla — riprova.'), findsOneWidget);
  });
}
