import 'dart:async';

import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/engine_vision.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_labels_it.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/last_failover_provider.dart';
import 'package:brainiac_plus/features/settings/providers/local_server_providers.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/routing_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/status_pill.dart';
import 'package:brainiac_plus/core/services/model_maker.dart';
import 'package:brainiac_plus/core/services/ollama_admin.dart';
import 'package:brainiac_plus/features/settings/providers/ollama_inventory_provider.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/widgets/model_logo.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../support/engine_control_fakes.dart';
import '../../../../support/find_model_logo.dart';
import '../../../../support/find_service_mark.dart';
import '../../images_fakes.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// A client whose generation probe answers what the test says, and
/// remembers where it was pointed.
class _ProbeClient extends OllamaService {
  _ProbeClient(String url, this.asked) : super(baseUrl: url);
  final List<String> asked;

  @override
  Future<GenerationProbe> probeGeneration({
    Duration timeout = const Duration(seconds: 120),
    String? modelOverride,
  }) async {
    asked.add('$baseUrl|$modelOverride');
    return GenerationProbe.ok(
      model: modelOverride ?? '',
      elapsed: const Duration(milliseconds: 800),
    );
  }
}

const _mistral = 'bartowski/Mistral-Small-24B-Instruct-2501-GGUF:Q4_K_M';

/// This machine on 2026-10-12: Qwen in use, Ollama up with three models,
/// the reserve model a GGUF name Ollama never had.
const _today = ExtendedAppSettings(
  aiBackendPreset: 'llamacpp',
  ollamaEndpoint: 'http://localhost:8080',
  ollamaModelName: _mistral,
);

const _installed = [
  'qwen3:32b',
  'qwen2.5-coder:32b-instruct-q4_K_M',
  'claude-3-5-sonnet-latest:latest',
];

Future<(ProviderContainer, List<String>)> _pump(
  WidgetTester tester, {
  ExtendedAppSettings settings = _today,
  EngineLive live = const EngineLive(
    up: {
      LocalAiBackend.ollama: true,
      LocalAiBackend.ds4: false,
      LocalAiBackend.llamacpp: true,
    },
  ),
  List<String> installed = _installed,
  FailoverEvent? lastFailover,
  // What Ollama's own API lists (`/api/tags` with `/api/show`): the image
  // reader is checked against it. Null: Ollama does not answer.
  List<OllamaInstalledModel>? ollamaModels,
  // What the chat engine says of itself about images: unknown is text only.
  EngineVision chatVision = EngineVision.unknown,
  // The reserve's Avvia / Ferma reach these doors, through the engine
  // controller; [work] is the work on each engine.
  FakeEngineControl? control,
  Map<LocalAiBackend, List<RunningWorkItem>> work = const {},
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(900, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final asked = <String>[];
  final container = ProviderContainer(
    overrides: [
      extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
      enginesLiveProvider.overrideWith((ref) async => live),
      // Qwen's `/props` does not answer: its GGUF is the saved choice.
      ...engineControlOverrides(
        control: control,
        probe: EngineProbe(getJson: (_) async => null),
      ),
      engineRunningWorkProvider.overrideWithValue((e) => work[e] ?? const []),
      ollamaAvailableModelsProvider.overrideWith(
        (ref, url) async => [
          for (final n in installed)
            OllamaModel(name: n, modifiedAt: DateTime(2026, 10, 1)),
        ],
      ),
      ollamaServiceFactoryProvider.overrideWithValue(
        (url) => _ProbeClient(url, asked),
      ),
      // No socket to 127.0.0.1:11434: who reads images is checked against
      // this list.
      ollamaAdminProvider.overrideWithValue(
        fakeOllamaAdmin(models: ollamaModels),
      ),
      ollamaInventoryRefreshProvider.overrideWithValue(null),
      chatEngineVisionProvider.overrideWith((ref) async => chatVision),
    ],
  );
  addTearDown(container.dispose);
  if (lastFailover != null) {
    container.read(lastFailoverProvider.notifier).record(lastFailover);
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: RoutingSection())),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return (container, asked);
}

Finder _hop(String key) => find.byKey(ValueKey('route-hop-$key'));

void main() {
  // A 1,3 «Compiti in background» riempiva i 170 px della sua colonna e
  // toccava «DwarfStar (DS4) · …» accanto, senza stacco: la colonna cresce
  // col testo, e uno stacco la separa dal valore.
  group('«Chi risponde» con il testo grande', () {
    Future<(double, double)> measure(WidgetTester tester, double scale) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      final (container, _) = await _pump(tester);
      final label = find.text('Compiti in background');
      final column = find.ancestor(of: label, matching: find.byType(SizedBox));
      final row = find.ancestor(of: label, matching: find.byType(Row)).first;
      final value = find
          .descendant(of: row, matching: find.byType(Expanded))
          .first;
      final columnRect = tester.getRect(column.first);
      final gap = tester.getTopLeft(value).dx - columnRect.right;
      // Via la prima sezione e il suo container prima della seconda.
      await tester.pumpWidget(const SizedBox());
      container.dispose();
      return (columnRect.width, gap);
    }

    testWidgets('la colonna cresce col testo, e lo stacco resta', (
      tester,
    ) async {
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final (normal, normalGap) = await measure(tester, 1);
      final (large, largeGap) = await measure(tester, 1.3);

      expect(large, moreOrLessEquals(normal * 1.3));
      expect(normalGap, greaterThanOrEqualTo(8));
      expect(largeGap, greaterThanOrEqualTo(8));
    });
  });

  testWidgets('two hops: the engine in use, then the reserve, each with its '
      'model and whether it answers', (tester) async {
    await _pump(tester);
    final primary = _hop('primary');
    final reserve = _hop('reserve');
    expect(
      find.descendant(of: primary, matching: find.text('Ollama · Qwen')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: primary, matching: find.text('qwen3.8-27b')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: primary, matching: find.text('Acceso')),
      findsOneWidget,
    );
    // In the hop's title, and as the choice in its engine menu.
    expect(
      find.descendant(of: reserve, matching: find.text('Ollama')),
      findsNWidgets(2),
    );
  });

  // 2026-12-29: across the page the two stops stand side by side, with who
  // answers under the engine in use; with large text, or in a narrow
  // section, one under the other.
  testWidgets('wide: the two stops side by side; large text or a narrow '
      'section: one under the other', (tester) async {
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pump(tester);
    Future<bool> beside(double width, double scale) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      tester.view.physicalSize = Size(width, 2400);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$width at $scale');
      final first = tester.getRect(_hop('primary'));
      final second = tester.getRect(_hop('reserve'));
      final who = tester.getRect(
        find.byKey(const ValueKey('route-who-answers')),
      );
      if (second.top == first.top) {
        expect(second.left, greaterThan(first.right));
        expect(who.left, first.left);
        expect(who.top, greaterThan(first.bottom));
        return true;
      }
      expect(second.top, greaterThan(first.bottom));
      return false;
    }

    expect(await beside(1200, 1), isTrue);
    expect(await beside(960, 1), isTrue);
    expect(await beside(940, 1), isFalse);
    expect(await beside(1200, 2), isFalse);
  });

  testWidgets('the 2026-10-11 state: the reserve asks Ollama for a model it '
      'does not have — said where the route is drawn, fixed in one tap', (
    tester,
  ) async {
    final (container, _) = await _pump(tester);
    expect(find.textContaining('Ollama non ha $_mistral'), findsOneWidget);
    await tester.tap(find.text('Usa qwen3:32b'));
    await tester.pump();
    final s = container.read(extendedSettingsProvider);
    expect(s.aiFallbackModel, 'qwen3:32b');
    // The Ollama/custom model is not touched: it is a different choice.
    expect(s.ollamaModelName, _mistral);
    await tester.pump();
    expect(find.textContaining('Ollama non ha'), findsNothing);
  });

  testWidgets('the reserve model is picked only among what Ollama lists', (
    tester,
  ) async {
    final (container, _) = await _pump(tester);
    await tester.tap(find.byKey(const ValueKey('route-reserve-model')));
    await tester.pumpAndSettle();
    // Only installed models in the menu: the saved GGUF name is not one.
    expect(find.text(_mistral).hitTestable(), findsNothing);
    await tester.tap(find.text('qwen2.5-coder:32b-instruct-q4_K_M').last);
    await tester.pumpAndSettle();
    expect(
      container.read(extendedSettingsProvider).aiFallbackModel,
      'qwen2.5-coder:32b-instruct-q4_K_M',
    );
  });

  testWidgets('choosing the reserve engine, or none', (tester) async {
    final (container, _) = await _pump(
      tester,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        aiFallbackModel: 'qwen3:32b',
      ),
    );
    await tester.tap(find.byKey(const ValueKey('route-reserve-engine')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DwarfStar (DS4)').last);
    await tester.pumpAndSettle();
    var s = container.read(extendedSettingsProvider);
    expect(s.aiFallbackBackend, 'ds4');
    expect(s.aiFailoverEnabled, isTrue);
    expect(s.aiTarget.fallbackBaseUrl, LocalAiPresets.ds4BaseUrl);

    await tester.tap(find.byKey(const ValueKey('route-reserve-engine')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nessuna').last);
    await tester.pumpAndSettle();
    s = container.read(extendedSettingsProvider);
    expect(s.aiFailoverEnabled, isFalse);
    expect(
      find.textContaining('se Qwen non risponde, la chat si ferma'),
      findsOneWidget,
    );
  });

  testWidgets('a DS4 reserve that is off says it serves only if already on', (
    tester,
  ) async {
    await _pump(
      tester,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        aiFallbackBackend: 'ds4',
      ),
    );
    expect(
      find.textContaining('serve da riserva solo se è già acceso'),
      findsOneWidget,
    );
  });

  testWidgets('the reserve\'s «Avvia DS4» goes through the controller and '
      'shows «Avvio…»', (t) async {
    final control = FakeEngineControl()..holds['start ds4'] = Completer();
    await _pump(
      t,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        aiFallbackBackend: 'ds4',
      ),
      live: const EngineLive(
        up: {
          LocalAiBackend.ollama: true,
          LocalAiBackend.ds4: false,
          LocalAiBackend.llamacpp: false,
        },
      ),
      control: control,
    );
    await t.tap(find.text('Avvia DS4'));
    await t.pump();
    // The button, and the reserve's pill beside it: one state for DS4.
    expect(
      find.descendant(
        of: find.byType(SettingsAction),
        matching: find.text('Avvio…'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.descendant(
          of: _hop('reserve'),
          matching: find.byType(StatusPill),
        ),
        matching: find.text('Avvio…'),
      ),
      findsOneWidget,
    );
    control.holds['start ds4']!.complete((ok: true, message: 'DS4 avviato.'));
    await t.pumpAndSettle();
    expect(control.calls, ['start ds4']);
    expect(find.text('DS4 avviato.'), findsOneWidget);
  });

  // Review K1 / F3: the engine cards said «Riavvio…» while PRINCIPALE said
  // «Acceso», then «Spento».
  testWidgets('PRINCIPALE says «Riavvio…» while the controller restarts '
      'the engine in use, as its card does', (t) async {
    final control = FakeEngineControl()..holds['stop ds4'] = Completer();
    final (container, _) = await _pump(
      t,
      settings: const ExtendedAppSettings(aiBackendPreset: 'ds4'),
      live: const EngineLive(
        up: {
          LocalAiBackend.ollama: true,
          LocalAiBackend.ds4: true,
          LocalAiBackend.llamacpp: false,
        },
      ),
      control: control,
    );
    String pill() => t
        .widget<StatusPill>(
          find
              .descendant(
                of: _hop('primary'),
                matching: find.byType(StatusPill),
              )
              .first,
        )
        .label;
    expect(pill(), 'Acceso');
    unawaited(
      container
          .read(engineControllerProvider.notifier)
          .restart(LocalAiBackend.ds4),
    );
    await t.pump();
    expect(pill(), 'Riavvio…');
    control.holds['stop ds4']!.complete((ok: true, message: 'Fatto.'));
    await t.pumpAndSettle();
    expect(pill(), 'Acceso');
  });

  testWidgets('the reserve\'s «Ferma DS4» with work on DS4 asks first', (
    t,
  ) async {
    final control = FakeEngineControl();
    await _pump(
      t,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'ollama',
        aiFallbackBackend: 'ds4',
      ),
      live: const EngineLive(
        up: {
          LocalAiBackend.ollama: true,
          LocalAiBackend.ds4: true,
          LocalAiBackend.llamacpp: false,
        },
      ),
      control: control,
      work: {
        LocalAiBackend.ds4: const [
          RunningWorkItem(label: 'Ricerca', state: 'in corso'),
        ],
      },
    );
    await t.tap(find.text('Ferma DS4'));
    await t.pumpAndSettle();
    expect(find.text('Fermare DS4?'), findsOneWidget);
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(control.calls, isEmpty);
  });

  testWidgets('a DS4 reserve beside Qwen says what Qwen\'s GGUF holds', (
    tester,
  ) async {
    await _pump(
      tester,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        aiFallbackBackend: 'ds4',
        qwenModel: 'abliterated',
      ),
    );
    await tester.pump();
    expect(
      find.text('Qwen tiene ~26,8 GB della GPU: DS4 non ci starebbe.'),
      findsOneWidget,
    );
  });

  testWidgets('«Prova» asks each hop for a real token, on its own engine and '
      'model', (tester) async {
    final (_, asked) = await _pump(
      tester,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        aiFallbackModel: 'qwen3:32b',
      ),
    );
    await tester.tap(
      find.descendant(of: _hop('reserve'), matching: find.text('Prova')),
    );
    await tester.pump();
    await tester.pump();
    expect(asked, ['${LocalAiPresets.ollamaBaseUrl}|qwen3:32b']);
    expect(
      find.descendant(
        of: _hop('reserve'),
        matching: find.textContaining('Generazione riuscita con qwen3:32b'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: _hop('primary'), matching: find.text('Prova')),
    );
    await tester.pump();
    await tester.pump();
    expect(asked.last, '${LocalAiPresets.llamacppBaseUrl}|qwen3.8-27b');
  });

  testWidgets('Ollama not answering: no model can be verified, and the '
      'route does not claim one is missing', (tester) async {
    await _pump(
      tester,
      live: const EngineLive(
        up: {LocalAiBackend.ollama: false, LocalAiBackend.llamacpp: true},
      ),
      installed: const [],
    );
    expect(find.textContaining('Ollama non ha'), findsNothing);
    expect(
      find.textContaining('Ollama non risponde: non posso vedere'),
      findsOneWidget,
    );
  });

  // «Installazione di Ollama» keeps only Installa and Aggiorna: the
  // downloads live in «Modelli di Ollama» (spec 2026-11-21-engine-deck,
  // §6.3).
  testWidgets('Ollama up with no model: where to get one', (tester) async {
    await _pump(tester, installed: const []);
    expect(
      find.text(
        'Ollama non ha modelli installati: scaricane uno in «Modelli di '
        'Ollama».',
      ),
      findsOneWidget,
    );
  });

  testWidgets('«Personalizzato» has no reserve, and says why', (tester) async {
    await _pump(
      tester,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'custom',
        ollamaEndpoint: 'http://127.0.0.1:9000',
        customModelName: 'mio',
      ),
    );
    expect(_hop('reserve'), findsNothing);
    expect(find.textContaining('non ha riserva'), findsOneWidget);
  });

  testWidgets('the last hand-over, with why the primary failed and how the '
      'reserve did', (tester) async {
    await _pump(
      tester,
      lastFailover: FailoverEvent(
        at: DateTime(2026, 10, 11, 17, 24),
        fromUrl: LocalAiPresets.llamacppBaseUrl,
        fromModel: LocalAiPresets.llamacppModel,
        toUrl: LocalAiPresets.ollamaBaseUrl,
        toModel: _mistral,
        cause: 'connessione rifiutata: il server non era acceso',
        outcome: FailoverOutcome.failed,
        failure: 'non ha il modello $_mistral',
      ),
    );
    expect(find.textContaining('11/10 17:24'), findsOneWidget);
    expect(
      find.textContaining('connessione rifiutata: il server non era acceso'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Ollama non ha il modello $_mistral'),
      findsOneWidget,
    );
  });

  testWidgets('no hand-over yet: it says so', (tester) async {
    await _pump(tester);
    expect(
      find.textContaining('Nessun passaggio alla riserva registrato'),
      findsOneWidget,
    );
  });

  testWidgets('who answers: chat, background tasks with per-agent models, '
      'images', (tester) async {
    final reviewer = AgentRegistry().agents.firstWhere(
      (a) => a.id == 'code_review',
    );
    await _pump(
      tester,
      settings: const ExtendedAppSettings(
        aiBackendPreset: 'llamacpp',
        aiFallbackModel: 'qwen3:32b',
        agentModelOverrides: {
          'code_review': AgentModelOverride(backendId: 'ds4'),
        },
      ),
    );
    final answers = find.byKey(const ValueKey('route-who-answers'));
    expect(
      find.descendant(of: answers, matching: find.text('Ollama · qwen3.8-27b')),
      findsWidgets,
    );
    expect(
      find.descendant(
        of: answers,
        matching: find.text(agentLabelIt(reviewer).$1),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: answers,
        matching: find.text('DwarfStar (DS4) · deepseek-v4-flash'),
      ),
      findsOneWidget,
    );
    // No reader: the image reaches the model only as a path, in the words
    // of the reader card's status line (readingStatusOf).
    expect(
      find.descendant(
        of: answers,
        matching: find.text('Nessuno: le immagini arrivano solo come percorso'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('non vengono inviate'), findsNothing);
  });

  // The row read Ollama's OpenAI list (`/v1/models`) to say whether the
  // reader was there, and nothing about whether it reads images. Now the
  // reader card's rule says it: the same words in both places.
  testWidgets('who answers images: a reader Ollama no longer has is named, '
      'with the warning', (tester) async {
    await _pump(
      tester,
      settings: _today.copyWith(ollamaVisionModel: 'gemma4:12b'),
      ollamaModels: const [
        OllamaInstalledModel(
          name: 'qwen3:32b',
          sizeBytes: 20201209344,
          capabilities: ['completion', 'tools', 'thinking'],
        ),
      ],
    );
    final answers = find.byKey(const ValueKey('route-who-answers'));
    expect(
      find.descendant(of: answers, matching: find.text('Ollama · gemma4:12b')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: answers,
        matching: find.text('Ollama non ha questo modello'),
      ),
      findsOneWidget,
    );
    // The logo of the reader it names.
    expect(
      find.descendant(
        of: answers,
        matching: findModelLogo(ModelMaker.google, size: 14),
      ),
      findsOneWidget,
    );
  });

  testWidgets('who answers images: a reader Ollama has and that reads, no '
      'warning', (tester) async {
    await _pump(
      tester,
      settings: _today.copyWith(ollamaVisionModel: 'gemma4:12b'),
      ollamaModels: const [
        OllamaInstalledModel(
          name: 'gemma4:12b',
          sizeBytes: 8021618941,
          capabilities: ['completion', 'vision'],
        ),
      ],
    );
    final answers = find.byKey(const ValueKey('route-who-answers'));
    expect(
      find.descendant(of: answers, matching: find.text('Ollama · gemma4:12b')),
      findsOneWidget,
    );
    expect(find.text('Ollama non ha questo modello'), findsNothing);
    expect(find.text('Legge solo testo'), findsNothing);
  });

  // Phase 3: a chat engine that declares vision reads attached images
  // itself, and the row names it, with the logo of its model.
  testWidgets('who answers images: the chat engine that reads them', (
    tester,
  ) async {
    await _pump(
      tester,
      settings: _today.copyWith(ollamaVisionModel: 'gemma4:12b'),
      chatVision: const EngineVision(true, VisionEvidence.llamaProps),
      ollamaModels: const [],
    );
    final answers = find.byKey(const ValueKey('route-who-answers'));
    expect(
      find.descendant(
        of: answers,
        matching: find.text('Qwen3.8 27B, il modello di chat'),
      ),
      findsOneWidget,
    );
    // The reader Ollama no longer has is not the one reading: no warning.
    expect(find.text('Ollama non ha questo modello'), findsNothing);
    expect(find.text('Ollama · gemma4:12b'), findsNothing);
  });

  // «Modelli per agente» sta nella scheda Agente, non accanto
  // all'instradamento: la nota dice il percorso intero, non solo il nome
  // della sezione, che qui non c'è.
  testWidgets('with no per-agent model, the note says where to choose one', (
    tester,
  ) async {
    await _pump(tester);
    final answers = find.byKey(const ValueKey('route-who-answers'));
    expect(kSettingsAgentModels, 'Impostazioni → Agente → Modelli per agente');
    expect(
      find.descendant(
        of: answers,
        matching: find.text(
          'Pianificatore e agenti: nessuno ha un modello proprio '
          '(si sceglie in $kSettingsAgentModels).',
        ),
      ),
      findsOneWidget,
    );
  });

  // Ogni hop mostra il logo ufficiale del servizio del suo motore (scelta
  // dell'utente, 2026-11-20 pomeriggio; Qwen tiene il suo), e il modello il
  // logo di chi l'ha fatto, accanto al suo nome. I menu dei modelli e «Chi
  // risponde» nominano modelli: il loro logo (spec
  // 2026-11-20-model-logos-everywhere-design.md).
  group('i loghi dei modelli', () {
    testWidgets("each hop shows its engine's logo, and the model's beside "
        'the model', (tester) async {
      await _pump(tester);
      final primary = _hop('primary');
      expect(
        find.descendant(
          of: primary,
          matching: findModelLogo(ModelMaker.qwen, size: 24),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: primary,
          matching: findModelLogo(ModelMaker.qwen, size: 14),
        ),
        findsOneWidget,
      );
      // The reserve runs on Ollama a Mistral GGUF: Ollama's llama on the
      // hop, not Mistral's logo.
      final reserve = _hop('reserve');
      expect(
        find.descendant(
          of: reserve,
          matching: findServiceMark([ServiceLogo.ollama], size: 24),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: reserve,
          matching: findModelLogo(ModelMaker.mistral, size: 24),
        ),
        findsNothing,
      );
    });

    testWidgets('the reserve engine menu: each engine with its official '
        'logo', (tester) async {
      await _pump(tester);
      await tester.tap(find.byKey(const ValueKey('route-reserve-engine')));
      await tester.pumpAndSettle();
      expect(
        findServiceMark([ServiceLogo.dwarfStar], size: 16),
        findsOneWidget,
      );
      expect(findModelLogo(ModelMaker.deepseek, size: 16), findsNothing);
      // A reserve is never Personalizzato: no item for it, so the trio is
      // never drawn at 16 px, where ChatGPT's knot smudges.
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is DropdownMenuItem<String> &&
              w.value == LocalAiBackend.custom.name,
        ),
        findsNothing,
      );
      expect(
        findServiceMark(const [
          ServiceLogo.claude,
          ServiceLogo.chatGpt,
          ServiceLogo.google,
        ]),
        findsNothing,
      );
    });

    testWidgets('Personalizzato as the primary: its three logos in the hop', (
      tester,
    ) async {
      await _pump(
        tester,
        settings: const ExtendedAppSettings(
          aiBackendPreset: 'custom',
          ollamaEndpoint: 'http://127.0.0.1:9000/v1',
          customModelName: 'qwen3:32b',
        ),
      );
      final primary = _hop('primary');
      expect(
        find.descendant(
          of: primary,
          matching: findServiceMark([
            ServiceLogo.claude,
            ServiceLogo.chatGpt,
            ServiceLogo.google,
          ], size: 24),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: primary,
          matching: findModelLogo(ModelMaker.qwen, size: 14),
        ),
        findsOneWidget,
      );

      // The hop's header still fits with twice the text.
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    // A model with no known maker, or none, keeps the brain in the logo's
    // place: drawing nothing put its name 20 px left of a known model's
    // (review, 2026-11-20).
    testWidgets("a hop's model line starts in one place for every model", (
      tester,
    ) async {
      /// How far [shown] starts into the primary hop's model line, with
      /// [glyph] before it.
      Future<double> nameStart(
        String? model,
        String shown,
        Finder glyph,
      ) async {
        // A fresh container for each model.
        await tester.pumpWidget(const SizedBox());
        await _pump(
          tester,
          settings: ExtendedAppSettings(
            aiBackendPreset: 'custom',
            ollamaEndpoint: 'http://127.0.0.1:9000/v1',
            customModelName: model,
          ),
        );
        final text = find.descendant(
          of: _hop('primary'),
          matching: find.text(shown),
        );
        final line = find.ancestor(of: text, matching: find.byType(Row)).first;
        expect(
          find.descendant(of: line, matching: glyph),
          findsOneWidget,
          reason: shown,
        );
        return tester.getTopLeft(text).dx - tester.getTopLeft(line).dx;
      }

      final brain = find.byIcon(AppIcons.brain);
      final known = await nameStart(
        'qwen3:32b',
        'qwen3:32b',
        findModelLogo(ModelMaker.qwen, size: 14),
      );
      expect(known, greaterThan(0));
      expect(await nameStart('foo-bar', 'foo-bar', brain), known);
      expect(await nameStart(null, 'nessun modello scelto', brain), known);
    });

    testWidgets('a DS4 reserve: DwarfStar on the hop, DeepSeek beside its '
        'model', (tester) async {
      await _pump(tester, settings: _today.copyWith(aiFallbackBackend: 'ds4'));
      final reserve = _hop('reserve');
      expect(
        find.descendant(
          of: reserve,
          matching: findServiceMark([ServiceLogo.dwarfStar], size: 24),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: reserve,
          matching: findModelLogo(ModelMaker.deepseek, size: 14),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the Ollama model menu: a logo for each known maker, none '
        'for a cloud name', (tester) async {
      await _pump(
        tester,
        settings: _today.copyWith(aiFallbackModel: 'qwen3:32b'),
      );
      await tester.tap(find.byKey(const ValueKey('route-reserve-model')));
      await tester.pumpAndSettle();
      Finder itemOf(String name) => find
          .ancestor(of: find.text(name).last, matching: find.byType(Row))
          .first;
      expect(
        find.descendant(
          of: itemOf('qwen2.5-coder:32b-instruct-q4_K_M'),
          matching: findModelLogo(ModelMaker.qwen, size: 16),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: itemOf('claude-3-5-sonnet-latest:latest'),
          matching: find.byType(ModelLogo),
        ),
        findsNothing,
      );
    });

    testWidgets('«Chi risponde»: the logo of each model that answers', (
      tester,
    ) async {
      await _pump(
        tester,
        settings: _today.copyWith(
          // DS4 runs the model chosen in its card (2026-11-20): the
          // reviewer on DS4 gets GLM 5.3 Flash.
          ds4Model: 'GLM-5.3-Flash-Q2.gguf',
          agentModelOverrides: const {
            'code_review': AgentModelOverride(
              backendId: 'ds4',
              model: 'glm-5.2',
            ),
          },
        ),
      );
      final who = find.byKey(const ValueKey('route-who-answers'));
      // Chat and background tasks: the global Qwen.
      expect(
        find.descendant(
          of: who,
          matching: findModelLogo(ModelMaker.qwen, size: 14),
        ),
        findsNWidgets(2),
      );
      // The reviewer's own engine: DS4, running GLM 5.3 Flash.
      expect(
        find.descendant(
          of: who,
          matching: findModelLogo(ModelMaker.zai, size: 14),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a long reserve model still fits a narrow section', (
      tester,
    ) async {
      const long = 'hf.co/unsloth/Qwen3-30B-A3B-Instruct-2507-GGUF:UD-Q4_K_XL';
      await _pump(
        tester,
        settings: _today.copyWith(aiFallbackModel: long),
        installed: [..._installed, long],
      );
      tester.view.physicalSize = const Size(360, 1800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // Ollama's llama on the hop; the model's logo on the model it names,
      // the choice of «Modello per Ollama».
      expect(
        find.descendant(
          of: _hop('reserve'),
          matching: findServiceMark([ServiceLogo.ollama], size: 24),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _hop('reserve'),
          matching: findModelLogo(ModelMaker.qwen, size: 16),
        ),
        findsOneWidget,
      );
    });
  });
}
