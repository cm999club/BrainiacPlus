import 'dart:io';

import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/widgets/bar/island_bar.dart';
import 'package:brainiac_plus/core/widgets/service_mark.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_sessions_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/screens/ai_chat_screen.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_presence_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/cloud_engine_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/cloud/cloud_bridge_support.dart' as cloud;
import '../../support/find_tooltip.dart';
import '../../support/find_model_logo.dart';

class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

void main() {
  late Directory dir;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('ai_chat_screen');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  testWidgets('the clear-chat button speaks Italian', (tester) async {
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
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AiChatScreen()),
      ),
    );
    await tester.pump();

    expect(findTooltip('Svuota la chat'), findsOneWidget);
    expect(findTooltip('Clear chat'), findsNothing);

    // Come negli altri test della chat: via l'albero, scadono i timer di
    // rete a tempo finto, e il contenitore si chiude dentro il test.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });

  testWidgets('the subtitle names the model with its logo', (tester) async {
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
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AiChatScreen()),
      ),
    );
    await tester.pump();

    final bar = find.byType(IslandBar);
    expect(
      find.descendant(
        of: bar,
        matching: findModelLogo(ModelMaker.deepseek, size: 20),
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });

  testWidgets('in un progetto cloud: il modello cloud, il chip e la card', (
    tester,
  ) async {
    final project = Directory('${dir.path}/alfa')..createSync();
    final store = CloudEngineStore(home: dir.path)
      ..write(
        project.path,
        ProjectCloudEngine(
          provider: CloudProviderId.anthropic,
          model: 'claude-opus-5-5',
          acceptedAt: DateTime(2026, 11, 1),
        ),
      );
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
        activeProjectProvider.overrideWith((ref) => project.path),
        cloudEngineStoreProvider.overrideWithValue(store),
        cloudSpendLedgerProvider.overrideWithValue(cloud.MemoryLedger()),
        cloudClockProvider.overrideWithValue(() => DateTime(2026, 11, 21, 12)),
      ],
    );
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AiChatScreen()),
      ),
    );
    await tester.pump();

    final bar = find.byType(IslandBar);
    expect(
      find.descendant(of: bar, matching: find.text('claude-opus-5-5 · cloud')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: bar, matching: find.byType(ServiceMark)),
      findsOneWidget,
    );
    expect(
      find.text('claude-opus-5-5 · cloud · 0,00 / 20,00 \$'),
      findsOneWidget,
    );

    container
        .read(cloudCapNoticesProvider.notifier)
        .raise(
          CloudCapNotice(
            projectPath: CloudEngineStore.keyFor(project.path),
            capUsd: 20,
            spentUsd: 20.4,
          ),
        );
    await tester.pump();
    expect(find.text('Alza il tetto'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
    container.dispose();
  });
}
