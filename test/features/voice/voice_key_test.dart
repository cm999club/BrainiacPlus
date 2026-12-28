import 'dart:io';

import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show composerPrefillProvider;
import 'package:brainiac_plus/features/ai_assistant/controllers/voice_capture_controller.dart';
import 'package:brainiac_plus/features/voice/voice_key.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeVoice extends VoiceInputService {
  _FakeVoice(this.transcript) : super(home: '/fake');
  final String? transcript;
  var started = 0;
  var cancelled = 0;

  @override
  VoiceTooling detect() =>
      const VoiceTooling(recorder: '/r', handy: '/usr/bin/handy');

  @override
  Future<MicDiagnosis> diagnose() async => const MicDiagnosis(
    health: MicHealth.ok,
    sources: [AudioSource(id: 'mic', label: 'Microfono', isMonitor: false)],
  );

  @override
  Future<bool> startRecording({String? deviceId}) async {
    started++;
    return true;
  }

  @override
  Future<void> cancel() async => cancelled++;

  @override
  Future<String?> stopAndTranscribe({String language = 'it'}) async =>
      transcript;
}

// P5 v2 Task 2: one key, Ctrl+M, in every section — not only in the chat.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(_FakeVoice, List<String>)> pump(
    WidgetTester tester, {
    String? transcript = 'apri i progetti',
    Widget? page,
  }) async {
    final svc = _FakeVoice(transcript);
    final heard = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          voiceInputServiceProvider.overrideWithValue(svc),
          voiceTranscriptHandlerProvider.overrideWithValue((text) async {
            heard.add(text);
            return '';
          }),
        ],
        child: MaterialApp(
          home: VoiceKeyHost(
            child: page ?? const Scaffold(body: Text('Impostazioni')),
          ),
        ),
      ),
    );
    await tester.pump();
    return (svc, heard);
  }

  Future<void> ctrlM(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    await tester.pump();
  }

  testWidgets('Ctrl+M listens with nothing focused, and says so', (
    tester,
  ) async {
    final (svc, _) = await pump(tester);
    await ctrlM(tester);
    expect(svc.started, 1);
    expect(find.byKey(const ValueKey('voice.pill')), findsOneWidget);
    expect(find.text('Ti ascolto…'), findsOneWidget);
  });

  testWidgets('the second Ctrl+M hands the words to the handler', (
    tester,
  ) async {
    final (_, heard) = await pump(tester);
    await ctrlM(tester);
    await ctrlM(tester);
    expect(heard, ['apri i progetti']);
    expect(find.byKey(const ValueKey('voice.pill')), findsNothing);
  });

  testWidgets('it works from inside a pushed page too', (tester) async {
    final (svc, _) = await pump(
      tester,
      page: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('Pacchetti')),
              ),
            ),
            child: const Text('vai'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('vai'));
    await tester.pumpAndSettle();
    await ctrlM(tester);
    expect(svc.started, 1);
    expect(find.byKey(const ValueKey('voice.pill')), findsOneWidget);
  });

  testWidgets('Esc while listening cancels: nothing is heard', (tester) async {
    final (svc, heard) = await pump(tester);
    await ctrlM(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    expect(svc.cancelled, 1);
    expect(heard, isEmpty);
    expect(find.byKey(const ValueKey('voice.pill')), findsNothing);
  });

  testWidgets('the microphone closes on its own: the pill goes, the app says '
      'so, and nothing is sent', (tester) async {
    final (svc, heard) = await pump(tester);
    await ctrlM(tester);
    svc.onCaptureEnded!(VoiceCaptureEnd.limit);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('voice.pill')), findsNothing);
    expect(
      find.text(
        'Ho chiuso il microfono dopo 5 minuti. '
        'Quello che ho sentito è nel campo della chat.',
      ),
      findsOneWidget,
    );
    expect(heard, isEmpty);
  });

  // Review P5, I1: the key is the app's — the focused widget never sees it.
  testWidgets('a focused widget does not get Ctrl+M', (tester) async {
    var seen = 0;
    final (svc, _) = await pump(
      tester,
      page: Scaffold(
        body: Focus(
          autofocus: true,
          onKeyEvent: (_, event) {
            if (event.logicalKey == LogicalKeyboardKey.keyM) seen++;
            return KeyEventResult.ignored;
          },
          child: const Text('editor'),
        ),
      ),
    );
    await tester.pump();
    await ctrlM(tester);
    expect(svc.started, 1);
    expect(seen, 0);
  });

  // Review P5, I2: a capture the mic button started ends in the composer,
  // for review, even when Ctrl+M stops it.
  testWidgets('the mic button\'s capture stopped with Ctrl+M goes to the '
      'composer, not to the router', (tester) async {
    final (_, heard) = await pump(tester);
    final element = tester.element(find.byType(VoiceKeyHost));
    final container = ProviderScope.containerOf(element);
    await container.read(voiceCaptureProvider.notifier).toggle();
    await tester.pump();
    await ctrlM(tester);
    expect(heard, isEmpty);
    expect(container.read(composerPrefillProvider), 'apri i progetti');
  });

  // Review P5, I4: two hosts (home + a pushed dashboard) toggle once.
  testWidgets('two hosts mounted: one press, one capture', (tester) async {
    final (svc, _) = await pump(
      tester,
      page: const VoiceKeyHost(child: Scaffold(body: Text('dentro'))),
    );
    await ctrlM(tester);
    expect(svc.started, 1);
  });

  // Review P5, I4: after the setup wizard the dashboard comes from the
  // routes table: it carries the key too.
  test('the home and dashboard routes carry the voice key', () {
    final src = File('lib/routes/app_routes.dart').readAsStringSync();
    for (final name in ['home: (context) {', 'dashboard: (context) {']) {
      final start = src.indexOf(name);
      expect(start, greaterThan(0), reason: name);
      final body = src.substring(start, src.indexOf('},', start));
      expect(body, contains('VoiceKeyHost'), reason: name);
    }
  });
}
