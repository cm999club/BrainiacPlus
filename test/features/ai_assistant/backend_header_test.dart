import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';
import '../../support/find_model_logo.dart';

/// Seeds the settings state without touching real storage (same convention
/// as runtime_hero_card_test.dart).
class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  required ExtendedAppSettings settings,
  String? activeUrl,
  ({bool primary, bool? fallback})? status,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extendedSettingsProvider.overrideWith((ref) => _SeedSettings(settings)),
        activeBackendUrlProvider.overrideWith((ref) => activeUrl),
        if (status != null)
          backendStatusProvider.overrideWith((ref) async => status),
      ],
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const ds4Settings = ExtendedAppSettings(aiBackendPreset: 'ds4');

  group('ActiveBackendChip', () {
    testWidgets('hidden before the first reply (null active url)', (
      tester,
    ) async {
      await _pump(tester, const ActiveBackendChip(), settings: ds4Settings);

      expect(find.byType(Text), findsNothing);
    });

    testWidgets('sul primario non si vede affatto: i pallini accanto '
        'portano già nome e salute, e il backend finiva scritto tre volte '
        'nella stessa striscia', (tester) async {
      await _pump(
        tester,
        const ActiveBackendChip(),
        settings: ds4Settings,
        activeUrl: LocalAiPresets.ds4BaseUrl,
      );

      expect(find.text('DwarfStar (DS4)'), findsNothing);
      expect(find.textContaining('riserva'), findsNothing);
    });

    testWidgets('fallback served → label carries the reserve marker', (
      tester,
    ) async {
      await _pump(
        tester,
        const ActiveBackendChip(),
        settings: ds4Settings,
        activeUrl: LocalAiPresets.ollamaBaseUrl,
      );

      expect(find.text('Ollama · riserva'), findsOneWidget);
      expect(find.textContaining('failover'), findsNothing);
    });
  });

  group('BackendStatusDots', () {
    testWidgets('renders one labelled dot per backend', (tester) async {
      await _pump(
        tester,
        const BackendStatusDots(),
        settings: ds4Settings,
        status: (primary: true, fallback: false),
      );

      // Compact labels (spec: "● DS4  ● Ollama") so the chat header's title
      // is not squeezed into wrapping.
      expect(find.text('DS4'), findsOneWidget);
      expect(find.text('Ollama'), findsOneWidget);
    });

    testWidgets('no fallback configured → a single dot', (tester) async {
      await _pump(
        tester,
        const BackendStatusDots(),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9999',
          customModelName: 'm',
        ),
        status: (primary: true, fallback: null),
      );

      expect(find.text('http://127.0.0.1:9999'), findsOneWidget);
      expect(find.text('Ollama'), findsNothing);
    });

    testWidgets(
      'failover disabled → the fallback dot is present but marked off',
      (tester) async {
        await _pump(
          tester,
          const BackendStatusDots(),
          settings: const ExtendedAppSettings(
            aiBackendPreset: 'ds4',
            aiFailoverEnabled: false,
          ),
          status: (primary: true, fallback: null),
        );

        // The dot still names the fallback backend...
        expect(find.text('Ollama'), findsOneWidget);
        // ...but explains it is disabled, not down.
        expect(findTooltip('motore di riserva disattivato'), findsOneWidget);
      },
    );
  });

  group('i loghi dei modelli', () {
    testWidgets('each engine dot carries the logo of the model it runs', (
      tester,
    ) async {
      await _pump(
        tester,
        const BackendStatusDots(),
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ds4',
          aiFallbackModel: 'gemma3:12b',
        ),
        status: (primary: true, fallback: true),
      );
      expect(findModelLogo(ModelMaker.deepseek, size: 14), findsOneWidget);
      expect(findModelLogo(ModelMaker.google, size: 14), findsOneWidget);
      // The names stay as they were.
      expect(find.text('DS4'), findsOneWidget);
      expect(find.text('Ollama'), findsOneWidget);
    });
  });
}
