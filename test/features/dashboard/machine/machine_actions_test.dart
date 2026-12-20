import 'dart:async';

import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/engine_live.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:brainiac_plus/features/ai_assistant/services/inference_gate.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_expert_provider.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_expert.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_part.dart';
import 'package:brainiac_plus/features/dashboard/machine/machine_snapshot.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/expert_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/machine_actions.dart';
import 'package:brainiac_plus/features/settings/providers/engine_controller.dart';
import 'package:brainiac_plus/features/settings/providers/engines_live_provider.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/engine_control_fakes.dart';

class _Llm extends OllamaService {
  @override
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async* {
    yield '**Verdetto**: Urgente: il disco è pieno.\n\n**Cosa vedo**\n- 97 %';
  }
}

class _Collector extends MachineSnapshotCollector {
  _Collector(super.ref);

  @override
  Future<MachineSnapshot> collect(MachinePart part) async => MachineSnapshot(
    part: part,
    takenAt: DateTime(2026, 10, 26, 9),
    sections: const [
      SnapshotSection('Stato', ['/ 97 % pieno']),
    ],
  );
}

void main() {
  // Every stop and unload of the GPU page goes through the engine
  // controller to these doors: nothing reaches ds4ctl, qwenctl or Ollama.
  late FakeEngineControl control;

  setUp(() => control = FakeEngineControl());

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget child, {
    List<Override> extra = const [],
  }) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...engineControlOverrides(control: control),
          enginesLiveProvider.overrideWith(
            (ref) async => const EngineLive(up: {}),
          ),
          machineSnapshotCollectorProvider.overrideWith(_Collector.new),
          machineExpertServiceProvider.overrideWithValue(
            MachineExpert(
              llm: _Llm(),
              params: () => ModelParams.serverDefaults,
              gate: InferenceGate(),
            ),
          ),
          ...extra,
        ],
        child: MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    );
    await tester.pump();
    return ProviderScope.containerOf(tester.element(find.byType(Scaffold)));
  }

  testWidgets('l\'esperto: un clic, il verdetto colorato, il rapporto, e '
      'cosa gli è stato mostrato — senza asserzioni dentro il pannello', (
    tester,
  ) async {
    await pump(tester, const MachineExpertPanel(part: MachinePart.disk));

    expect(find.textContaining('non esegue niente'), findsOneWidget);
    await tester.tap(find.text('Analizza i dischi'));
    await tester.pumpAndSettle();

    expect(find.text('Urgente'), findsOneWidget);
    expect(find.text('Analisi finita'), findsOneWidget);
    expect(find.textContaining('il disco è pieno'), findsOneWidget);
    expect(find.text('Rifai l\'analisi'), findsOneWidget);

    await tester.tap(find.text('Cosa gli ho mostrato'));
    await tester.pumpAndSettle();
    expect(find.textContaining('- / 97 % pieno'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('«Copia istantanea» copia lo stesso testo che legge '
      'l\'esperto', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pump(tester, const MachineActionsBar(part: MachinePart.disk));

    await tester.tap(find.text('Copia istantanea'));
    await tester.pumpAndSettle();

    expect(copied.single, startsWith('# Disco: istantanea delle 09:00:00'));
    expect(find.text('Istantanea copiata.'), findsOneWidget);
  });

  group('liberare la GPU', () {
    testWidgets('solo quello che gira davvero diventa un\'azione', (
      tester,
    ) async {
      final actions = freeGpuActions(
        const EngineLive(
          up: {LocalAiBackend.llamacpp: true, LocalAiBackend.ds4: false},
          ollamaLoaded: [OllamaLoadedModel('gemma3:4b', 3 << 30)],
        ),
        qwenModel: QwenModel.normale,
      );
      expect(actions.map((a) => a.label), ['Ferma Qwen', 'Scarica gemma3:4b']);
      expect(freeGpuActions(null, qwenModel: QwenModel.normale), isEmpty);
    });

    // GiB written «GB», like this page's video memory meter, Ollama's
    // «Scarica» and the GGUF menu in Settings.
    String qwenBody(QwenModel q) => freeGpuActions(
      const EngineLive(up: {LocalAiBackend.llamacpp: true}),
      qwenModel: q,
    ).single.confirm!.body;

    test('«Ferma Qwen» says what the GGUF Qwen holds takes', () {
      expect(
        qwenBody(QwenModel.normale),
        startsWith('Qwen tiene circa 24,2\u202fGB della memoria video. '),
      );
      expect(
        qwenBody(QwenModel.abliterated),
        startsWith('Qwen tiene circa 26,8\u202fGB della memoria video. '),
      );
    });

    test('«Ferma Qwen» and the GGUF menu give Qwen the same figure', () {
      for (final q in QwenModel.values) {
        // «~24,2 GB» in the menu: «24,2».
        final figure = q.vram.substring(1).split(' ').first;
        expect(qwenBody(q), contains('circa $figure\u202fGB '), reason: q.name);
      }
    });

    testWidgets('«Ferma Qwen» chiede prima; «Annulla» non ferma niente', (
      tester,
    ) async {
      await pump(
        tester,
        MachineActionsBar(
          part: MachinePart.gpu,
          extra: freeGpuActions(
            const EngineLive(up: {LocalAiBackend.llamacpp: true}),
            qwenModel: QwenModel.normale,
          ),
        ),
      );

      await tester.tap(find.text('Ferma Qwen'));
      await tester.pumpAndSettle();
      expect(find.text('Fermare Qwen?'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(control.calls, isEmpty);

      await tester.tap(find.text('Ferma Qwen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ferma'));
      await tester.pumpAndSettle();
      expect(control.calls, ['stop llamacpp']);
      expect(find.text('Fatto.'), findsOneWidget);
    });

    testWidgets('«Scarica» un modello di Ollama passa dal controllo dei '
        'motori', (tester) async {
      await pump(
        tester,
        MachineActionsBar(
          part: MachinePart.gpu,
          extra: freeGpuActions(
            const EngineLive(
              up: {LocalAiBackend.ollama: true},
              ollamaLoaded: [OllamaLoadedModel('gemma3:4b', 3 << 30)],
            ),
            qwenModel: QwenModel.normale,
          ),
        ),
      );
      await tester.tap(find.text('Scarica gemma3:4b'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scarica'));
      await tester.pumpAndSettle();
      expect(control.calls, ['free unloadOllama gemma3:4b']);
      expect(find.text('Fatto.'), findsOneWidget);
    });
  });

  group('through the controller', () {
    testWidgets('«Ferma Qwen» of the GPU page goes through the controller', (
      t,
    ) async {
      await pump(
        t,
        MachineActionsBar(
          part: MachinePart.gpu,
          extra: freeGpuActions(
            const EngineLive(up: {LocalAiBackend.llamacpp: true}),
            qwenModel: QwenModel.normale,
          ),
        ),
      );
      await t.tap(find.text('Ferma Qwen'));
      await t.pumpAndSettle();
      await t.tap(find.text('Ferma'));
      await t.pumpAndSettle();
      expect(control.calls, ['stop llamacpp']);
      expect(find.text('Fatto.'), findsOneWidget);
    });

    // Review focus 2.
    testWidgets('«Ferma DS4» on the GPU page while the card restarts DS4: '
        'refused, ds4ctl sees one stop', (t) async {
      control.holds['stop ds4'] = Completer();
      final container = await pump(
        t,
        MachineActionsBar(
          part: MachinePart.gpu,
          extra: freeGpuActions(
            const EngineLive(up: {LocalAiBackend.ds4: true}),
            qwenModel: QwenModel.normale,
          ),
        ),
      );
      unawaited(
        container
            .read(engineControllerProvider.notifier)
            .restart(LocalAiBackend.ds4),
      );
      await t.pump();
      await t.tap(find.text('Ferma DS4'));
      await t.pumpAndSettle();
      await t.tap(find.text('Ferma'));
      await t.pumpAndSettle();
      expect(
        find.text('DS4: c\'è già un\'azione in corso (Riavvio…).'),
        findsOneWidget,
      );
      expect(control.calls.where((c) => c == 'stop ds4'), hasLength(1));
      control.holds['stop ds4']!.complete((ok: true, message: 'DS4 fermato.'));
      await t.pumpAndSettle();
    });
  });
}
