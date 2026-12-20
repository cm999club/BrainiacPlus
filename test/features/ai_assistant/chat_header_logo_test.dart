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
import 'chat_send_harness.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// The chat's header names the model that answers, with its maker's logo
/// (spec 2026-11-20-model-logos-everywhere-design.md); what Orca reads of
/// the title does not change.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the header shows the logo before the model, and Orca reads '
      'the title as before', (tester) async {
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

    final title = find.textContaining('Assistente  ·');
    expect(title, findsOneWidget);
    // Inside the title's one line, before the model's name.
    expect(
      find.descendant(
        of: title,
        matching: findModelLogo(ModelMaker.deepseek, size: 14),
      ),
      findsOneWidget,
    );
    // The header is one node for Orca: the title is its first line, read
    // as before, and the logo adds nothing to it.
    expect(
      find.bySemanticsLabel(RegExp(r'^Assistente  ·  deepseek-v4-flash\n')),
      findsOneWidget,
    );

    semantics.dispose();
    await tearDownPanel(tester, h);
  });

  // The engine dots' logos add 36 px to the one-row header: between 640 and
  // 700 px of layout the title column had nothing left and the row
  // overflowed (review, 2026-11-20). Layout width = view width - 48.
  for (final layoutWidth in [650.0, 670.0, 690.0]) {
    testWidgets('the header does not overflow at $layoutWidth px', (
      tester,
    ) async {
      tester.view.physicalSize = Size(layoutWidth + 48, 1800);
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
