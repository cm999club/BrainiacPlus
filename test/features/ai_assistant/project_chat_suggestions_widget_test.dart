import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// The empty chat must offer starting points that belong to THIS project —
/// its own skills first. Generic chips inside a real repo are what made the
/// assistant feel like it wasn't paying attention.
void main() {
  late Directory dir;
  late Directory project;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('chat_sugg');
    project = Directory('${dir.path}/motore_c')..createSync();
    // A C++ project (CMake ⇒ has a test command) with one user skill.
    File('${project.path}/CMakeLists.txt').writeAsStringSync('project(x)');
    File('${project.path}/.brainiac/skills/profila-il-motore.md')
      ..createSync(recursive: true)
      ..writeAsStringSync('Profila il motore con perf e riporta i top 10.');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets('le skill del progetto diventano il primo suggerimento', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) =>
              _SeedSettings(const ExtendedAppSettings(aiBackendPreset: 'ds4')),
        ),
        llmAvailabilityProvider.overrideWith((ref) async => true),
        llmAvailabilityRefreshProvider.overrideWithValue(
          const Duration(days: 1),
        ),
        backendStatusProvider.overrideWith(
          (ref) async => (primary: true, fallback: true),
        ),
        activeBackendUrlProvider.overrideWith((ref) => null),
        chatSessionsDirProvider.overrideWithValue(() async => dir),
        jarvisPresenceProvider.overrideWithValue(
          const JarvisPresence(
            mood: JarvisMood.idle,
            line: 'In ascolto',
            queued: 0,
            running: 0,
          ),
        ),
      ],
    );
    container.read(activeProjectProvider.notifier).state = project.path;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: AiChatPanel())),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // The user's own playbook, one tap away.
    expect(find.text('profila-il-motore'), findsOneWidget);
    // Project-aware, not the old hardcoded app chips.
    expect(find.text('Add battery widget'), findsNothing);
    expect(find.textContaining('architettura'), findsOneWidget);
    // CMake ⇒ ctest exists ⇒ the offer is honest.
    expect(find.text('Esegui i test'), findsOneWidget);
    // The opening line names the project, in the Core's voice.
    expect(find.textContaining('In ascolto su motore_c'), findsOneWidget);

    // Tapping the skill loads it into the composer for review (never sends).
    await tester.tap(find.text('profila-il-motore'));
    await tester.pump();
    expect(
      container.read(aiChatControllerProvider).messages,
      hasLength(1),
      reason:
          'una skill è l\'inizio di una richiesta, non l\'invio: '
          'la conversazione deve restare al solo saluto',
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });
}
