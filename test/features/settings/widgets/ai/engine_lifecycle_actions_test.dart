import 'dart:async';

import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service_control.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_lifecycle_actions.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/engine_control_fakes.dart';
import 'engine_test_harness.dart';

void main() {
  group('EngineLifecycleActions', () {
    testWidgets('DS4 up: «Ferma DS4» and «Riavvia DS4», neither primary; '
        'down: «Avvia DS4», primary only when in use', (t) async {
      await pumpEnginePart(
        t,
        const EngineLifecycleActions(engine: LocalAiBackend.ds4),
        live: const EngineLive(up: {LocalAiBackend.ds4: true}),
      );
      expect(find.text('Ferma DS4'), findsOneWidget);
      expect(find.text('Riavvia DS4'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
      await pumpEnginePart(
        t,
        const EngineLifecycleActions(engine: LocalAiBackend.ds4, inUse: true),
      );
      expect(find.widgetWithText(FilledButton, 'Avvia DS4'), findsOneWidget);
      await pumpEnginePart(
        t,
        const EngineLifecycleActions(engine: LocalAiBackend.ds4),
      );
      expect(find.text('Avvia DS4'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
    });

    testWidgets('Ferma with work only on another engine stops DS4 at once', (
      t,
    ) async {
      final control = FakeEngineControl();
      await pumpEnginePart(
        t,
        const EngineLifecycleActions(engine: LocalAiBackend.ds4),
        live: const EngineLive(up: {LocalAiBackend.ds4: true}),
        control: control,
        work: {
          LocalAiBackend.llamacpp: const [
            RunningWorkItem(label: 'Ricerca', state: 'in corso'),
          ],
        },
      );
      await t.tap(find.text('Ferma DS4'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(control.calls, ['stop ds4']);
    });

    testWidgets('work on DS4: «Fermare DS4?» with the list; Annulla stops '
        'nothing', (t) async {
      final control = FakeEngineControl();
      await pumpEnginePart(
        t,
        const EngineLifecycleActions(engine: LocalAiBackend.ds4),
        live: const EngineLive(up: {LocalAiBackend.ds4: true}),
        control: control,
        work: {
          LocalAiBackend.ds4: const [
            RunningWorkItem(label: 'Risposta della chat', state: 'in corso'),
          ],
        },
      );
      await t.tap(find.text('Ferma DS4'));
      await t.pumpAndSettle();
      expect(find.text('Fermare DS4?'), findsOneWidget);
      expect(
        find.textContaining(
          'Fermare DS4 interrompe il lavoro in corso:\n'
          '• Risposta della chat — in corso',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Annulla'));
      await t.pumpAndSettle();
      expect(control.calls, isEmpty);
    });

    testWidgets('Ollama always asks before Ferma and Riavvia, and says the '
        'password comes next', (t) async {
      final ollama = FakeOllamaServiceControl();
      await pumpEnginePart(
        t,
        const EngineLifecycleActions(engine: LocalAiBackend.ollama),
        live: const EngineLive(up: {LocalAiBackend.ollama: true}),
        ollama: ollama,
      );
      await t.tap(find.text('Ferma Ollama'));
      await t.pumpAndSettle();
      expect(find.text('Fermare Ollama?'), findsOneWidget);
      expect(
        find.textContaining(
          'Poi il sistema chiede la password di '
          'amministratore.',
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Ferma'));
      await t.pumpAndSettle();
      await t.tap(find.text('Riavvia Ollama'));
      await t.pumpAndSettle();
      expect(find.text('Riavviare Ollama?'), findsOneWidget);
      expect(
        find.textContaining('Per qualche secondo Ollama non risponde.'),
        findsOneWidget,
      );
      await t.tap(find.text('Riavvia'));
      await t.pumpAndSettle();
      expect(ollama.verbs, ['stop', 'restart']);
    });

    testWidgets('«Ferma Ollama» without work says what stopping costs it: in '
        'use, as the reserve, or neither', (t) async {
      const inUse = 'Fermare Ollama ferma la chat finché non lo riavvii.';
      // Review UX-2 / F4: in use, Ollama has a reserve too (DS4 by default).
      const inUseToDs4 =
          'Finché non lo riavvii la chat passa a DS4, se risponde; se no '
          'resta senza risposta.';
      const inUseToQwen =
          'Finché non lo riavvii la chat passa a Qwen, se risponde; se no '
          'resta senza risposta.';
      const reserve =
          'Ollama fa da riserva agli altri motori: fermo, se il motore in uso '
          'non risponde la chat resta senza risposta.';
      for (final (preset, failover, fallback, lead) in [
        ('ollama', true, null, inUseToDs4),
        ('ollama', true, 'llamacpp', inUseToQwen),
        ('ollama', false, null, inUse),
        ('ds4', true, null, reserve),
        ('ds4', false, null, null),
      ]) {
        await pumpEnginePart(
          t,
          const EngineLifecycleActions(engine: LocalAiBackend.ollama),
          settings: ExtendedAppSettings(
            aiBackendPreset: preset,
            aiFailoverEnabled: failover,
            aiFallbackBackend: fallback,
          ),
          live: const EngineLive(up: {LocalAiBackend.ollama: true}),
        );
        await t.tap(find.text('Ferma Ollama'));
        await t.pumpAndSettle();
        for (final sentence in [inUse, inUseToDs4, inUseToQwen, reserve]) {
          expect(
            find.textContaining(sentence),
            sentence == lead ? findsOneWidget : findsNothing,
            reason: '$preset, failover $failover',
          );
        }
        expect(
          find.textContaining(
            'Poi il sistema chiede la password di '
            'amministratore.',
          ),
          findsOneWidget,
        );
        await t.tap(find.text('Annulla'));
        await t.pumpAndSettle();
      }
    });

    testWidgets('a pull of an Ollama model is work: «Fermare Ollama?» names '
        'it', (t) async {
      await pumpEnginePart(
        t,
        const EngineLifecycleActions(engine: LocalAiBackend.ollama),
        live: const EngineLive(up: {LocalAiBackend.ollama: true}),
        work: {
          LocalAiBackend.ollama: const [
            RunningWorkItem(
              label: 'Scaricamento di qwen3:32b',
              state: 'in corso',
            ),
          ],
        },
      );
      await t.tap(find.text('Ferma Ollama'));
      await t.pumpAndSettle();
      expect(
        find.textContaining(
          'Fermare Ollama interrompe il lavoro in corso:\n'
          '• Scaricamento di qwen3:32b — in corso',
        ),
        findsOneWidget,
      );
    });

    testWidgets('while the controller works, one busy button: a DS4 already '
        'answering mid-start stays «Avvio…»', (t) async {
      final control = FakeEngineControl()..holds['start ds4'] = Completer();
      final c = await pumpEnginePart(
        t,
        const EngineLifecycleActions(engine: LocalAiBackend.ds4),
        live: const EngineLive(up: {LocalAiBackend.ds4: true}),
        control: control,
      );
      unawaited(
        c.read(engineControllerProvider.notifier).start(LocalAiBackend.ds4),
      );
      await t.pump();
      expect(find.byKey(const ValueKey('engine.ds4.busy')), findsOneWidget);
      expect(find.text('Avvio…'), findsOneWidget);
      expect(find.text('Ferma DS4'), findsNothing);
      control.holds['start ds4']!.complete((ok: true, message: 'DS4 avviato.'));
      await t.pump();
    });

    testWidgets('no buttons for Ollama without its unit, or for '
        'Personalizzato', (t) async {
      await pumpEnginePart(
        t,
        const Column(
          children: [
            EngineLifecycleActions(engine: LocalAiBackend.ollama),
            EngineLifecycleActions(engine: LocalAiBackend.custom),
          ],
        ),
        unit: OllamaUnit.missing,
      );
      expect(find.byType(SettingsAction), findsNothing);
    });

    testWidgets('the last outcome: grey when it worked or was cancelled, red '
        'when it failed', (t) async {
      final ollama = FakeOllamaServiceControl()
        ..answer = const PackageActionResult(
          ok: false,
          cancelled: true,
          message: 'Autenticazione annullata: non ho fatto niente.',
        );
      final c = await pumpEnginePart(
        t,
        const EngineOutcomeLine(engine: LocalAiBackend.ollama),
        ollama: ollama,
      );
      final controller = c.read(engineControllerProvider.notifier);
      Color? ink() => t
          .widget<SelectableText>(
            find.byKey(const ValueKey('engine.ollama.outcome')),
          )
          .style
          ?.color;
      await controller.stop(LocalAiBackend.ollama);
      await t.pump();
      expect(ink(), Colors.white.withValues(alpha: 0.6));
      ollama.answer = const PackageActionResult(
        ok: false,
        message: 'Non sono riuscito a fermare Ollama (codice 1).',
      );
      await controller.stop(LocalAiBackend.ollama);
      await t.pump();
      expect(ink(), SettingsText.errorColor);
    });

    // Review UX-8: the pressed button gave way to a disabled one, the focus
    // fell to the previous control, and the outcome came in silence.
    testWidgets('pressed from the keyboard, «Avvia DS4» keeps the focus with '
        'the actions and gives it back to the first button; Orca hears the '
        'start and the outcome', (t) async {
      final heard = _hearing(t);
      final control = FakeEngineControl()..holds['start ds4'] = Completer();
      await pumpEnginePart(
        t,
        Column(
          children: [
            TextButton(onPressed: () {}, child: const Text('Prima')),
            const EngineLifecycleActions(
              engine: LocalAiBackend.ds4,
              inUse: true,
            ),
          ],
        ),
        settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
        control: control,
      );
      bool focusIn(Finder f) {
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused == null) return false;
        final target = t.element(f);
        if (focused == target) return true;
        var inside = false;
        focused.visitAncestorElements((e) {
          inside = e == target;
          return !inside;
        });
        return inside;
      }

      Focus.of(t.element(find.text('Avvia DS4'))).requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      await t.pump();
      expect(find.text('Avvio…'), findsOneWidget);
      expect(focusIn(find.byType(EngineLifecycleActions)), isTrue);
      expect(focusIn(find.text('Prima')), isFalse);
      control.holds['start ds4']!.complete((ok: true, message: 'DS4 avviato.'));
      await t.pumpAndSettle();
      expect(
        focusIn(find.byKey(const ValueKey('engine.ds4.start'))),
        isTrue,
        reason: 'the focus is back on the first button',
      );
      expect(
        heard,
        containsAllInOrder(['Avvio di DS4 in corso', 'DS4 avviato.']),
      );
    });
  });
}

/// What the screen reader is told, in order: every announcement sent on
/// `SystemChannels.accessibility` (engine_deck_test.dart's `hearing`).
List<String> _hearing(WidgetTester t) {
  final heard = <String>[];
  final messenger = t.binding.defaultBinaryMessenger;
  messenger.setMockDecodedMessageHandler<Object?>(
    SystemChannels.accessibility,
    (message) async {
      if (message case {
        'type': 'announce',
        'data': {'message': final Object text},
      }) {
        heard.add('$text');
      }
      return null;
    },
  );
  addTearDown(
    () => messenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      null,
    ),
  );
  return heard;
}
