// Ollama's list, Qwen among its models (the user, 2026-12-28): what each row
// says and what a tap saves and restarts.
import 'dart:async';

import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/engine_deck/ollama_family_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../support/engine_control_fakes.dart';
import '../engine_test_harness.dart';

const _normale = '/m/Qwen3.8-27B-UD-Q4_K_XL.gguf';
const _qwenInUse = ExtendedAppSettings(aiBackendPreset: 'llamacpp');
const _list = OllamaFamilyModels(shown: LocalAiBackend.llamacpp);

EngineLive _up({bool qwen = false, bool ollama = false}) => EngineLive(
  up: {
    LocalAiBackend.ollama: ollama,
    LocalAiBackend.ds4: false,
    LocalAiBackend.llamacpp: qwen,
  },
);

OllamaInstalledModel _model(
  String name, {
  List<String> can = const ['completion'],
}) =>
    OllamaInstalledModel(name: name, sizeBytes: 5200000000, capabilities: can);

Finder _qwen(String name) => find.byKey(ValueKey('qwen-model.item.$name'));
Finder _ollama(String name) => find.byKey(ValueKey('ollama-model.item.$name'));
Finder _in(Finder row, String text) =>
    find.descendant(of: row, matching: find.text(text));

Future<void> _tap(WidgetTester t, Finder row) async {
  await t.tap(row);
  await t.pump();
  await t.pump();
}

void main() {
  group('Qwen', () {
    testWidgets('its four GGUFs, the one loaded in use', (t) async {
      await pumpEnginePart(
        t,
        _list,
        settings: _qwenInUse,
        live: _up(qwen: true),
        qwenLoaded: _normale,
      );
      await t.pump();
      for (final m in QwenModel.values) {
        expect(_in(_qwen(m.name), m.listName), findsOneWidget);
      }
      expect(_in(_qwen('normale'), 'Caricato'), findsOneWidget);
      expect(_in(_qwen('normale'), 'In uso'), findsOneWidget);
      expect(find.text('In uso'), findsOneWidget);
    });

    testWidgets('off, the chosen one waits for the next start', (t) async {
      await pumpEnginePart(
        t,
        _list,
        settings: _qwenInUse.copyWith(qwenModel: 'turbo'),
      );
      expect(_in(_qwen('turbo'), 'Al prossimo avvio'), findsOneWidget);
      expect(find.text('Caricato'), findsNothing);
    });

    testWidgets('a file from a terminal is named, and no row is in use', (
      t,
    ) async {
      await pumpEnginePart(
        t,
        _list,
        settings: _qwenInUse,
        live: _up(qwen: true),
        qwenLoaded: '/x/Other-Q8_0.gguf',
      );
      await t.pump();
      expect(find.textContaining('Other-Q8_0.gguf'), findsOneWidget);
      expect(find.text('In uso'), findsNothing);
    });

    testWidgets('off, a tap saves the model and the engine, and starts '
        'nothing', (t) async {
      final control = FakeEngineControl();
      final c = await pumpEnginePart(
        t,
        _list,
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'ollama',
          ollamaModelName: 'qwen3:8b',
        ),
        control: control,
      );
      await _tap(t, _qwen('abliterated'));
      final s = c.read(extendedSettingsProvider);
      expect(
        (s.aiBackendPreset, s.qwenModel, s.ollamaModelName),
        ('llamacpp', 'abliterated', 'qwen3:8b'),
      );
      expect(control.calls, isEmpty);
    });

    testWidgets('up with another GGUF, it is restarted after the save', (
      t,
    ) async {
      final control = FakeEngineControl()
        ..holds['start llamacpp'] = Completer();
      final c = await pumpEnginePart(
        t,
        _list,
        settings: _qwenInUse,
        live: _up(qwen: true),
        qwenLoaded: _normale,
        control: control,
      );
      await t.pump();
      await _tap(t, _qwen('abliterated'));
      expect(control.calls, ['stop llamacpp', 'start llamacpp']);
      expect(c.read(extendedSettingsProvider).qwenModel, 'abliterated');
      // Held: no other pick until it is done.
      await _tap(t, _qwen('turbo'));
      expect(c.read(extendedSettingsProvider).qwenModel, 'abliterated');
      control.holds['start llamacpp']!.complete((ok: true, message: 'Ok.'));
      await t.pump();
    });

    testWidgets('a restart that fails keeps the choice, and says so', (
      t,
    ) async {
      final control = FakeEngineControl()
        ..answers['start llamacpp'] = (ok: false, message: 'Porta occupata.');
      final c = await pumpEnginePart(
        t,
        _list,
        settings: _qwenInUse,
        live: _up(qwen: true),
        qwenLoaded: _normale,
        control: control,
      );
      await t.pump();
      await _tap(t, _qwen('turbo'));
      await t.pumpAndSettle();
      expect(c.read(extendedSettingsProvider).qwenModel, 'turbo');
      expect(find.textContaining('La scelta resta salvata'), findsOneWidget);
    });

    testWidgets('it asks before a restart only when Qwen has work', (t) async {
      for (final busy in LocalAiBackend.values) {
        final control = FakeEngineControl();
        final c = await pumpEnginePart(
          t,
          _list,
          settings: _qwenInUse,
          live: _up(qwen: true),
          qwenLoaded: _normale,
          control: control,
          work: {
            busy: const [
              RunningWorkItem(label: 'Compito della chat', state: 'in corso'),
            ],
          },
        );
        await t.pump();
        await _tap(t, _qwen('abliterated'));
        await t.pumpAndSettle();
        if (busy != LocalAiBackend.llamacpp) {
          expect(find.text('Riavviare Qwen?'), findsNothing);
          continue;
        }
        expect(find.text('Riavviare Qwen?'), findsOneWidget);
        expect(control.calls, isEmpty);
        await t.tap(find.text('Annulla'));
        await t.pumpAndSettle();
        expect(control.calls, isEmpty);
        expect(
          c.read(extendedSettingsProvider).qwenModel,
          isNot('abliterated'),
        );
      }
    });

    testWidgets('the facts of a GGUF open under its row', (t) async {
      await pumpEnginePart(t, _list);
      expect(find.text('Memoria'), findsNothing);
      await t.tap(
        find.descendant(
          of: _qwen('abliterated'),
          matching: find.byType(IconButton),
        ),
      );
      await t.pumpAndSettle();
      for (final group in ['Memoria', 'Prestazioni', 'Comportamento']) {
        expect(_in(_qwen('abliterated'), group), findsOneWidget);
      }
    });

    testWidgets('a computer without Qwen lists Ollama\'s models alone', (
      t,
    ) async {
      await pumpEnginePart(
        t,
        const OllamaFamilyModels(shown: LocalAiBackend.ollama),
        scripts: false,
        live: _up(ollama: true),
        ollamaModels: [_model('gemma3:12b')],
      );
      await t.pump();
      expect(find.text('Qwen'), findsNothing);
      expect(_qwen('normale'), findsNothing);
      expect(_ollama('gemma3:12b'), findsOneWidget);
    });
  });

  group('Ollama', () {
    Future<ProviderContainer> pump(
      WidgetTester t, {
      String? saved,
      bool up = true,
      List<OllamaInstalledModel> models = const [],
      List<RunningWorkItem> allWork = const [],
      String preset = 'ollama',
    }) async {
      final c = await pumpEnginePart(
        t,
        _list,
        settings: ExtendedAppSettings(
          aiBackendPreset: preset,
          ollamaModelName: saved,
        ),
        live: _up(ollama: up),
        ollamaModels: models,
        allWork: allWork,
      );
      await t.pump();
      return c;
    }

    testWidgets('a tap saves its model and makes Ollama answer', (t) async {
      final c = await pump(
        t,
        preset: 'llamacpp',
        models: [_model('gemma3:12b')],
      );
      await _tap(t, _ollama('gemma3:12b'));
      final s = c.read(extendedSettingsProvider);
      expect((s.aiBackendPreset, s.ollamaModelName), ('ollama', 'gemma3:12b'));
      expect(_in(_ollama('gemma3:12b'), 'In uso'), findsOneWidget);
    });

    testWidgets('a change of server with work going on asks first', (t) async {
      final c = await pump(
        t,
        preset: 'llamacpp',
        models: [_model('gemma3:12b')],
        allWork: const [
          RunningWorkItem(label: 'Risposta della chat', state: 'in corso'),
        ],
      );
      await _tap(t, _ollama('gemma3:12b'));
      await t.pumpAndSettle();
      expect(find.text('Usare gemma3:12b?'), findsOneWidget);
      await t.tap(find.text('Annulla'));
      await t.pumpAndSettle();
      expect(c.read(extendedSettingsProvider).aiBackendPreset, 'llamacpp');
    });

    testWidgets('«qwen3» saved is «qwen3:latest» installed', (t) async {
      await pump(t, saved: 'qwen3', models: [_model('qwen3:latest')]);
      expect(find.textContaining('non installato'), findsNothing);
      expect(_in(_ollama('qwen3:latest'), 'In uso'), findsOneWidget);
    });

    testWidgets('a saved model it lacks is said; embeddings are left out', (
      t,
    ) async {
      await pump(
        t,
        saved: 'gone:7b',
        models: [
          _model('gemma3:12b'),
          _model('nomic-embed', can: ['embedding']),
        ],
      );
      expect(find.text('gone:7b (non installato)'), findsOneWidget);
      expect(_ollama('nomic-embed'), findsNothing);
    });

    testWidgets('off, the saved model stays and the list says why it is '
        'short', (t) async {
      await pump(t, saved: 'gemma3:12b', up: false);
      expect(_in(_ollama('gemma3:12b'), 'In uso'), findsOneWidget);
      expect(find.textContaining('Ollama non risponde'), findsOneWidget);
    });

    testWidgets('on with nothing to chat with, it says so', (t) async {
      await pump(t);
      expect(
        find.textContaining('Nessun modello di chat installato'),
        findsOneWidget,
      );
    });

    testWidgets('a long list folds, with the chosen one in sight', (t) async {
      await pump(
        t,
        saved: 'm9',
        models: [for (var i = 0; i < 10; i++) _model('m$i')],
      );
      expect(_ollama('m9'), findsOneWidget);
      expect(_ollama('m5'), findsNothing);
      await t.tap(find.text('Mostra tutti (10)'));
      await t.pumpAndSettle();
      expect(_ollama('m5'), findsOneWidget);
    });
  });

  testWidgets('while the controller holds Qwen its rows cannot be picked', (
    t,
  ) async {
    final control = FakeEngineControl()..holds['start llamacpp'] = Completer();
    final c = await pumpEnginePart(
      t,
      _list,
      settings: _qwenInUse,
      control: control,
    );
    unawaited(
      c.read(engineControllerProvider.notifier).start(LocalAiBackend.llamacpp),
    );
    await t.pump();
    final before = c.read(extendedSettingsProvider).qwenModel;
    await _tap(t, _qwen('turbo'));
    expect(c.read(extendedSettingsProvider).qwenModel, before);
    control.holds['start llamacpp']!.complete((ok: true, message: 'Ok.'));
    await t.pump();
  });
}
