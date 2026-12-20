// A chat task in a tool step has no open call: between two calls of the
// model it runs commands, and its next call goes to the engine in use. Every
// button that stops or restarts that engine asks first, and names it, as it
// does for a background task (review of feat/engine-deck, F1). The work is
// read as the app reads it, not handed to the page.
import 'package:brainiac_plus/core/services/ds4_model.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_models_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/ds4_model_dropdown.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_lifecycle_actions.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/gpu_block_note.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/engine_control_fakes.dart';
import 'engine_test_harness.dart';

const _ds4InUse = ExtendedAppSettings(aiBackendPreset: 'ds4');
const _ds4Up = EngineLive(up: {LocalAiBackend.ds4: true});
const _named = '• Compito della chat — in corso';

const _flash =
    'DeepSeek-V4-Flash-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-imatrix.gguf';
const _glm = 'GLM-5.3-Flash-Q2.gguf';

/// «Annulla» leaves DS4 as it is.
Future<void> _cancel(WidgetTester t, FakeEngineControl control) async {
  await t.tap(find.text('Annulla'));
  await t.pumpAndSettle();
  expect(control.calls, isEmpty);
}

void main() {
  group('a chat task between two calls is work on the engine in use', () {
    for (final (verb, question) in [
      ('Ferma DS4', 'Fermare DS4?'),
      ('Riavvia DS4', 'Riavviare DS4?'),
    ]) {
      testWidgets('«$verb» asks, naming it', (t) async {
        final control = FakeEngineControl();
        await pumpEnginePart(
          t,
          const EngineLifecycleActions(engine: LocalAiBackend.ds4, inUse: true),
          settings: _ds4InUse,
          live: _ds4Up,
          control: control,
          chatTasks: 1,
        );
        await t.tap(find.text(verb));
        await t.pumpAndSettle();
        expect(find.text(question), findsOneWidget);
        expect(find.textContaining(_named), findsOneWidget);
        await _cancel(t, control);
      });
    }

    testWidgets('a GGUF picked in DS4\'s menu that restarts it asks, naming '
        'it', (t) async {
      final control = FakeEngineControl();
      final c = await pumpEnginePart(
        t,
        const Ds4ModelDropdown(),
        settings: _ds4InUse,
        live: _ds4Up,
        control: control,
        ds4Disk: [
          for (final f in [_flash, _glm])
            Ds4DiskModel(file: f, bytes: 87 * 1000000000),
        ],
        ds4Loaded: (id: Ds4Model.fromFile(_flash)!.serverId, name: null),
        chatTasks: 1,
      );
      await t.tap(find.byKey(const ValueKey('ds4-model.trigger')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('ds4-model.item.disk.$_glm')));
      await t.pumpAndSettle();
      expect(find.text('Riavviare DS4?'), findsOneWidget);
      expect(find.textContaining(_named), findsOneWidget);
      await _cancel(t, control);
      expect(c.read(extendedSettingsProvider).ds4Model, '');
    });

    testWidgets('the «Ferma DS4» of a GPU note asks, naming it', (t) async {
      final control = FakeEngineControl();
      await pumpEnginePart(
        t,
        const GpuBlockNote(
          block: GpuBlock(
            message: 'DS4 tiene la GPU.',
            action: GpuFreeAction.stopDs4,
            actionLabel: 'Ferma DS4',
          ),
        ),
        settings: _ds4InUse,
        live: _ds4Up,
        control: control,
        chatTasks: 1,
      );
      await t.tap(find.text('Ferma DS4'));
      await t.pumpAndSettle();
      expect(find.text('Fermare DS4?'), findsOneWidget);
      expect(find.textContaining(_named), findsOneWidget);
      await _cancel(t, control);
    });

    testWidgets(
      'no chat task, nothing else on DS4: «Ferma DS4» stops at once',
      (t) async {
        final control = FakeEngineControl();
        await pumpEnginePart(
          t,
          const EngineLifecycleActions(engine: LocalAiBackend.ds4, inUse: true),
          settings: _ds4InUse,
          live: _ds4Up,
          control: control,
          chatTasks: 0,
        );
        await t.tap(find.text('Ferma DS4'));
        await t.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(control.calls, ['stop ds4']);
      },
    );
  });
}
