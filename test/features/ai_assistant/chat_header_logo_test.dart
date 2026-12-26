import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_model_logo.dart';
import '../../support/find_tooltip.dart';
import 'chat_send_harness.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// The chat's header names the model that answers, with its maker's logo
/// (spec 2026-11-20-model-logos-everywhere-design.md), and fits every width
/// with the composer under it.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the header shows the logo before the model, and Orca reads '
      'the engine, the model and its state', (tester) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final h = ChatHarness.create(
      extra: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(const ExtendedAppSettings(aiBackendPreset: 'ds4')),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: const MaterialApp(
          home: Scaffold(body: AiChatPanel(lockScope: true)),
        ),
      ),
    );
    await tester.pump();

    final pill = find.byKey(const ValueKey('chat.engine'));
    expect(
      find.descendant(
        of: pill,
        matching: findModelLogo(ModelMaker.deepseek, size: 14),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: pill, matching: find.text('deepseek-v4-flash')),
      findsOneWidget,
    );
    // Orca hears the engine, the model and how it goes; the logo adds
    // nothing to it.
    expect(
      findTooltip('Motore: DwarfStar (DS4), modello deepseek-v4-flash, acceso'),
      findsOneWidget,
    );

    semantics.dispose();
    await tearDownPanel(tester, h);
  });

  // Narrow panels, and short ones where the composer keeps one row.
  for (final (layoutWidth, height) in [
    (272.0, 900.0),
    (330.0, 900.0),
    (440.0, 900.0),
    (610.0, 900.0),
    (650.0, 420.0),
    (690.0, 420.0),
    (1300.0, 420.0),
  ]) {
    testWidgets('the header does not overflow at $layoutWidth x $height', (
      tester,
    ) async {
      tester.view.physicalSize = Size(layoutWidth + 48, height);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final h = ChatHarness.create(
        extra: [
          extendedSettingsProvider.overrideWith(
            (ref) => _Seed(
              const ExtendedAppSettings(
                aiBackendPreset: 'llamacpp',
                ollamaModelName: 'qwen3:32b',
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: h.container,
          child: const MaterialApp(
            home: Scaffold(body: AiChatPanel(lockScope: true)),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tearDownPanel(tester, h);
    });
  }
}
