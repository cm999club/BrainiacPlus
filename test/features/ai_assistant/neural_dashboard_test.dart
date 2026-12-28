import 'package:brainiac_plus/core/instagram/instagram_publication.dart';
import 'package:brainiac_plus/core/providers/inference_activity_provider.dart';
import 'package:brainiac_plus/core/services/context_window_service.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_view_prefs.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/neural_dashboard.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/reasoning_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/run_card_live.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/run_card_text.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_publisher.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_instagram.dart';

const _qwen = LocalAiPresets.llamacppBaseUrl;
const _model = 'qwen3.8-27b';

/// The meter under the card, on the test's fake clock: `tester.pump(d)`
/// moves both the frame timer and the call's elapsed time.
class _Rig {
  _Rig(this.tester)
    : meter = InferenceActivity(now: () => tester.binding.clock.now());

  final WidgetTester tester;
  final InferenceActivity meter;
  final scope = InferenceScope(ScopeKind.task);

  /// The window every url gets from the fake server: `/slots` says
  /// [nCtx]; a null server is down, so the preset answers.
  int? nCtx = 65536;
  late final windows = ContextWindowService(
    fetcher: (uri) async {
      final n = nCtx;
      if (n == null || uri.path != '/slots') throw Exception('404');
      return '[{"id":0,"n_ctx":$n}]';
    },
  );

  Future<InferenceCall> begin({
    String url = _qwen,
    bool streaming = true,
    InferenceScope? inScope,
  }) => (inScope ?? scope).run(
    () async => meter.begin(url: url, model: _model, streaming: streaming),
  );

  /// Eleven one-character pieces, 100 ms apart: 10 tok/s live, 1 s of
  /// generation, 11 tokens.
  Future<void> stream(InferenceCall call, {String text = 'x'}) async {
    for (var i = 0; i < 11; i++) {
      call.onEvent({
        'choices': [
          {
            'delta': {'content': text},
          },
        ],
      });
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  AgentActivity activity({
    AgentPhase phase = AgentPhase.thinking,
    int stepCount = 2,
    Set<String> filesWritten = const {},
    Set<String> filesRead = const {},
    int commandsRun = 0,
    int mapLookups = 0,
    bool verifyPending = false,
    String? currentFile,
    String? reasoning,
    String? autopilotLine,
    DateTime? waitUntil,
    DateTime? lastStepAt,
    InferenceScope? scope,
    bool noScope = false,
  }) => AgentActivity(
    startedAt: tester.binding.clock.now(),
    phase: phase,
    stepCount: stepCount,
    filesWritten: filesWritten,
    filesRead: filesRead,
    commandsRun: commandsRun,
    mapLookups: mapLookups,
    verifyPending: verifyPending,
    currentFile: currentFile,
    reasoning: reasoning,
    autopilotLine: autopilotLine,
    waitUntil: waitUntil,
    lastStepAt: lastStepAt,
    inferenceScope: noScope ? null : (scope ?? this.scope),
  );

  Future<void> mount(
    AgentActivity a, {
    GpuMetrics? gpu,
    VoidCallback? onGrafana,
    bool details = true,
    RunCardGpuWork work = const RunCardGpuWork(),
    InstagramJob? post,
    Widget? stop,
  }) => tester.pumpWidget(
    ProviderScope(
      overrides: [
        inferenceActivityProvider.overrideWithValue(meter),
        contextWindowServiceProvider.overrideWithValue(windows),
        runCardGpuWorkProvider.overrideWithValue(work),
        if (post != null)
          instagramPublisherProvider.overrideWith(
            (ref) => HeldInstagramPublisher(ref, post),
          ),
        runDetailsOpenProvider.overrideWith(
          (ref) => RunDetailsNotifier(open: details),
        ),
        // Niente timer reali: il provider GPU ne fa partire uno da 2 s.
        gpuMetricsProvider.overrideWith(
          (ref) => GpuMetricsNotifier.withoutPolling(
            ref.read(gpuMetricsServiceProvider),
            initial: gpu,
          ),
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: NeuralDashboard(
            activity: a,
            onOpenGrafana: onGrafana,
            stop: stop,
          ),
        ),
      ),
    ),
  );

  /// A frame of the meter, then a frame of the tree.
  Future<void> frame() async {
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
  }

  Future<void> unmount() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }
}

Color? _colorOf(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style?.color;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const gpu = GpuMetrics(
    cardId: 'card1',
    busyPercent: 99,
    vramUsedBytes: 24 * 1024 * 1024 * 1024,
    vramTotalBytes: 32 * 1024 * 1024 * 1024,
  );

  group('riga 1 — dove è la run', () {
    testWidgets('senza chiamata parla la fase del passo, in italiano', (
      tester,
    ) async {
      final rig = _Rig(tester);
      await rig.mount(
        rig.activity(
          phase: AgentPhase.writing,
          currentFile: 'lib/arcobaleno_animation.dart',
          filesWritten: {'lib/arcobaleno_animation.dart'},
        ),
      );
      await tester.pump();
      expect(find.text('Ha scritto'), findsOneWidget);
      expect(find.text('passo 3'), findsOneWidget);
      expect(find.text('arcobaleno_animation.dart  lib'), findsOneWidget);
      expect(find.text('1 scritto'), findsOneWidget);
      expect(find.text('writing'), findsNothing);
      await rig.unmount();
    });

    testWidgets('«avvio» prima del primo passo, «N passi» a compito fatto', (
      tester,
    ) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity(stepCount: 0));
      await tester.pump();
      expect(find.text('Avvio'), findsOneWidget);
      expect(find.text('passo 1'), findsOneWidget);
      await rig.mount(rig.activity(phase: AgentPhase.done, stepCount: 7));
      await tester.pump();
      expect(find.text('Fatto'), findsOneWidget);
      expect(find.text('7 passi'), findsOneWidget);
      await rig.unmount();
    });

    testWidgets('la chiamata aperta della run detta l\'etichetta: legge, '
        'ragiona, scrive, prepara lo strumento', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity());
      final call = await rig.begin();
      await rig.frame();
      expect(find.text('Legge il contesto'), findsOneWidget);
      expect(find.text('Valuta'), findsNothing);

      call.onEvent({
        'choices': [
          {
            'delta': {'reasoning_content': 'penso'},
          },
        ],
      });
      await rig.frame();
      expect(find.text('Ragiona'), findsOneWidget);

      call.onEvent({
        'choices': [
          {
            'delta': {'content': 'scrivo'},
          },
        ],
      });
      await rig.frame();
      expect(find.text('Scrive'), findsOneWidget);

      call.onEvent({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'function': {'name': 'write_file', 'arguments': '{'},
                },
              ],
            },
          },
        ],
      });
      await rig.frame();
      expect(find.text('Scrive un file'), findsOneWidget);
      call.end(CallEnd.ok);
      await rig.unmount();
    });

    testWidgets('chiamata chiusa dopo l\'ultimo passo: gli strumenti girano', (
      tester,
    ) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity(lastStepAt: tester.binding.clock.now()));
      await tester.pump(const Duration(seconds: 1));
      final call = await rig.begin();
      call.onEvent({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'function': {'name': 'run', 'arguments': '{}'},
                },
              ],
            },
          },
        ],
      });
      call.end(CallEnd.ok);
      await rig.frame();
      expect(find.text('Esegue il comando'), findsOneWidget);
      await rig.unmount();
    });

    testWidgets('«aspetta il motore» vince su tutto', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(
        rig.activity(
          waitUntil: tester.binding.clock.now().add(
            const Duration(seconds: 30),
          ),
        ),
      );
      final call = await rig.begin();
      await rig.stream(call);
      await rig.frame();
      expect(find.text('Aspetta il motore'), findsOneWidget);
      expect(find.text('Scrive'), findsNothing);
      call.end(CallEnd.ok);
      await rig.unmount();
    });

    testWidgets('i badge «riserva» e «al limite»', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity());
      final call = await rig.begin();
      await rig.frame();
      expect(find.text('riserva'), findsNothing);
      expect(find.text('al limite'), findsNothing);
      call.servedBy(LocalAiPresets.ollamaBaseUrl, 'qwen3:32b', reserve: true);
      await rig.frame();
      expect(find.text('riserva'), findsOneWidget);
      call.onEvent({
        'choices': [
          {
            'delta': {'content': 'x'},
            'finish_reason': 'length',
          },
        ],
      });
      await rig.frame();
      expect(find.text('al limite'), findsOneWidget);
      call.end(CallEnd.ok);
      await rig.unmount();
    });
  });

  group('riga 2 — il motore, adesso', () {
    testWidgets('con una velocità: «~10 tok/s» e i token della chiamata; mai '
        'un «0 tok/s»', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity());
      final call = await rig.begin();
      await rig.frame();
      expect(find.textContaining('tok/s'), findsNothing);
      await rig.stream(call);
      await rig.frame();
      expect(find.text('~10 tok/s'), findsOneWidget);
      expect(find.text('~11 tok'), findsOneWidget);
      for (final t in tester.widgetList<Text>(find.byType(Text))) {
        expect(t.data ?? '', isNot(matches(RegExp(r'\b0([.,]0)? tok/s'))));
      }
      call.end(CallEnd.ok);
      await rig.unmount();
    });

    testWidgets('senza velocità: «legge il contesto» col tempo, poi «in '
        'silenzio» in ambra', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity());
      final call = await rig.begin();
      await rig.frame();
      expect(find.textContaining('legge il contesto 0,'), findsOneWidget);
      await rig.stream(call);
      await rig.frame();
      expect(find.textContaining('in silenzio'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.text('in silenzio da 3 s'), findsOneWidget);
      expect(_colorOf(tester, 'in silenzio da 3 s'), HudTheme.amber);
      expect(find.textContaining('tok/s'), findsNothing);
      call.end(CallEnd.ok);
      await rig.unmount();
    });

    testWidgets('fra due chiamate: «ultima» con la sua fonte', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity());
      final call = await rig.begin();
      await rig.stream(call);
      call.end(CallEnd.ok);
      await rig.frame();
      expect(find.text('ultima ~11 tok/s'), findsOneWidget);
      expect(find.text('~10 tok/s'), findsNothing);
      await rig.unmount();
    });

    testWidgets('la finestra di contesto: nascosta su Ollama, colorata '
        'all\'80 e al 95 %', (tester) async {
      final rig = _Rig(tester)..nCtx = 1000;
      await rig.mount(rig.activity(), gpu: gpu);
      var call = await rig.begin(url: LocalAiPresets.ollamaBaseUrl);
      call.onEvent({
        'choices': [],
        'usage': {'prompt_tokens': 700, 'completion_tokens': 100},
      });
      await rig.frame();
      await tester.pump();
      expect(find.byKey(const ValueKey('runCard.context')), findsNothing);
      // Hidden means gone: the GPU chip follows the tokens chip at the
      // Wrap's own 12 px, with no hole where the window would have been.
      final tokensRight = tester
          .getRect(find.textContaining(RegExp(r'^~?100 tok$')))
          .right;
      final gpuLeft = tester.getRect(find.byIcon(AppIcons.cpu)).left;
      expect(gpuLeft - tokensRight, closeTo(12, 0.01));
      call.end(CallEnd.ok);

      call = await rig.begin();
      call.onEvent({
        'choices': [],
        'usage': {'prompt_tokens': 500, 'completion_tokens': 100},
      });
      await rig.frame();
      await tester.pump();
      expect(find.byKey(const ValueKey('runCard.context')), findsOneWidget);
      expect(find.text('600/1k'), findsOneWidget);
      expect(_colorOf(tester, '600/1k'), isNot(HudTheme.amber));
      expect(_colorOf(tester, '600/1k'), isNot(HudTheme.danger));

      call.onEvent({
        'choices': [],
        'usage': {'prompt_tokens': 700, 'completion_tokens': 100},
      });
      await rig.frame();
      expect(_colorOf(tester, '800/1k'), HudTheme.amber);

      call.onEvent({
        'choices': [],
        'usage': {'prompt_tokens': 850, 'completion_tokens': 100},
      });
      await rig.frame();
      expect(_colorOf(tester, '950/1k'), HudTheme.danger);
      call.end(CallEnd.ok);
      await rig.unmount();
    });

    testWidgets('senza /slots la finestra è quella del preset', (tester) async {
      final rig = _Rig(tester)..nCtx = null;
      await rig.mount(rig.activity());
      final call = await rig.begin();
      call.onEvent({
        'choices': [],
        'usage': {'prompt_tokens': 12000, 'completion_tokens': 500},
      });
      await rig.frame();
      await tester.pump();
      expect(find.text('12,5k/65,5k'), findsOneWidget);
      call.end(CallEnd.ok);
      await rig.unmount();
    });

    testWidgets('GPU e VRAM come prima, e aprono Grafana', (tester) async {
      final rig = _Rig(tester);
      var opened = 0;
      await rig.mount(rig.activity(), gpu: gpu, onGrafana: () => opened++);
      await tester.pump();
      expect(find.text('99% · 24G/32G'), findsOneWidget);
      await tester.tap(find.text('99% · 24G/32G'));
      expect(opened, 1);
      await rig.unmount();
    });

    testWidgets('la chiamata di un altro ambito non si vede', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity());
      final other = InferenceScope(ScopeKind.research);
      final call = await rig.begin(inScope: other);
      await rig.stream(call);
      await rig.frame();
      expect(find.textContaining('tok/s'), findsNothing);
      expect(find.textContaining('legge il contesto'), findsNothing);
      expect(find.text('Valuta'), findsOneWidget);
      call.end(CallEnd.ok);
      await rig.frame();
      expect(find.textContaining('ultima'), findsNothing);
      await rig.unmount();
    });
  });

  group('riga 3 — il lavoro della run', () {
    testWidgets('«2 scritti · 19 letti · mappa ×3 · 3 comandi · verifica in '
        'sospeso» e i token del compito', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(
        rig.activity(
          filesWritten: {'a', 'b'},
          filesRead: {for (var i = 0; i < 19; i++) 'f$i'},
          mapLookups: 3,
          commandsRun: 3,
          verifyPending: true,
        ),
      );
      final call = await rig.begin();
      call.onEvent({
        'choices': [],
        'usage': {'prompt_tokens': 182000, 'completion_tokens': 9400},
      });
      call.end(CallEnd.ok);
      await rig.frame();
      expect(find.text('2 scritti'), findsOneWidget);
      expect(find.text('19 letti'), findsOneWidget);
      expect(find.text('mappa ×3'), findsOneWidget);
      expect(find.byKey(const ValueKey('activity.mapLookups')), findsOneWidget);
      expect(find.text('3 comandi'), findsOneWidget);
      expect(find.text('verifica in sospeso'), findsOneWidget);
      expect(find.text('token 182k → 9,4k'), findsOneWidget);
      expect(find.textContaining('steps'), findsNothing);
      await rig.unmount();
    });

    testWidgets('un solo comando', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity(commandsRun: 1));
      await tester.pump();
      expect(find.text('1 comando'), findsOneWidget);
      await rig.unmount();
    });
  });

  group('riga 4 — il ragionamento sul posto', () {
    const thought =
        'prima riga del pensiero\nquindi il test deve coprire il '
        'caso vuoto';

    testWidgets('solo con un pensiero; un tocco apre il pannello espanso con '
        'la coda, la sua testata lo richiude', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity());
      final call = await rig.begin();
      await rig.frame();
      expect(find.textContaining('ragionando'), findsNothing);
      expect(find.byType(ReasoningPanel), findsNothing);

      call.onEvent({
        'choices': [
          {
            'delta': {'reasoning_content': thought},
          },
        ],
      });
      await tester.pump(const Duration(seconds: 14));
      await tester.pump();
      // The frame's phase lands on 13 or 14 s: the meter publishes once a
      // second while the call thinks.
      final live = find.textContaining(RegExp(r'^sta ragionando · 1[34] s$'));
      expect(live, findsOneWidget);
      expect(find.textContaining('coprire il caso vuoto'), findsOneWidget);
      expect(find.byType(ReasoningPanel), findsNothing);

      await tester.tap(live);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ReasoningPanel), findsOneWidget);
      expect(find.text(thought), findsOneWidget);
      expect(find.text('Sta ragionando'), findsOneWidget);

      // The answer arrives: the row says it reasoned, the panel stays open.
      call.onEvent({
        'choices': [
          {
            'delta': {'content': 'la risposta'},
          },
        ],
      });
      await rig.frame();
      expect(find.byType(ReasoningPanel), findsOneWidget);
      expect(find.text('Ha ragionato'), findsOneWidget);

      await tester.tap(find.text('Ha ragionato'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ReasoningPanel), findsNothing);
      expect(
        find.textContaining(RegExp(r'^ha ragionato · 1[34] s$')),
        findsOneWidget,
      );
      call.end(CallEnd.ok);
      await rig.unmount();
    });

    testWidgets('il pensiero resta leggibile mentre gli strumenti girano, '
        'e una chiamata che non pensa non lo cancella', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity());
      var call = await rig.begin();
      call.onEvent({
        'choices': [
          {
            'delta': {'reasoning_content': thought},
          },
        ],
      });
      await tester.pump(const Duration(seconds: 2));
      call.end(CallEnd.ok);
      await rig.frame();
      expect(find.text('ha ragionato · 2 s'), findsOneWidget);
      call = await rig.begin();
      call.onEvent({
        'choices': [
          {
            'delta': {'content': 'solo testo'},
          },
        ],
      });
      await rig.frame();
      expect(find.text('ha ragionato · 2 s'), findsOneWidget);
      call.end(CallEnd.ok);
      await rig.unmount();
    });

    testWidgets('senza misuratore, il <think> dell\'ultimo passo', (
      tester,
    ) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity(reasoning: 'ragiono dal passo'));
      await tester.pump();
      expect(find.text('ha ragionato'), findsOneWidget);
      expect(find.text('ragiono dal passo'), findsOneWidget);
      await rig.unmount();
    });
  });

  group('i dettagli', () {
    testWidgets('chiusi di serie: in vista la fase, il tempo, il lavoro e ciò '
        'che chiede attenzione; un tocco li apre e la scelta resta', (
      tester,
    ) async {
      final rig = _Rig(tester);
      await rig.mount(
        rig.activity(
          filesWritten: {'a', 'b'},
          filesRead: {'c'},
          verifyPending: true,
          autopilotLine: 'Autopilota · segmento 2 di 8',
        ),
        gpu: gpu,
        details: false,
        stop: const Text('ferma'),
      );
      final call = await rig.begin();
      await rig.stream(call);
      await rig.frame();
      expect(find.text('Scrive'), findsOneWidget);
      expect(find.text('~10 tok/s'), findsOneWidget);
      expect(find.text('2 scritti'), findsOneWidget);
      expect(find.text('verifica in sospeso'), findsOneWidget);
      expect(find.text('ferma'), findsOneWidget);
      expect(find.text('1 letto'), findsNothing);
      expect(find.text('99% · 24G/32G'), findsNothing);
      expect(find.textContaining('Autopilota'), findsNothing);

      await tester.tap(find.text('Dettagli'));
      await rig.frame();
      expect(find.text('1 letto'), findsOneWidget);
      expect(find.text('99% · 24G/32G'), findsOneWidget);
      expect(find.text('Autopilota · segmento 2 di 8'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kRunDetailsPrefKey), 'true');
      await tester.tap(find.text('Dettagli'));
      await rig.frame();
      expect(find.text('1 letto'), findsNothing);
      call.end(CallEnd.ok);
      await rig.unmount();
    });

    testWidgets('il contesto quasi pieno si vede anche a dettagli chiusi', (
      tester,
    ) async {
      final rig = _Rig(tester)..nCtx = 1000;
      await rig.mount(rig.activity(), details: false);
      final call = await rig.begin();
      call.onEvent({
        'choices': [],
        'usage': {'prompt_tokens': 500, 'completion_tokens': 100},
      });
      await rig.frame();
      await tester.pump();
      expect(find.textContaining('contesto al'), findsNothing);
      call.onEvent({
        'choices': [],
        'usage': {'prompt_tokens': 750, 'completion_tokens': 100},
      });
      await rig.frame();
      expect(_colorOf(tester, 'contesto al 85 %'), HudTheme.amber);
      call.end(CallEnd.ok);
      await rig.unmount();
    });

    testWidgets('la barra: piena quanto la generazione, vuota se nessuno '
        'conta', (tester) async {
      final rig = _Rig(tester);
      double? bar() => tester
          .widget<LinearProgressIndicator>(
            find.byKey(const ValueKey('runCard.progress')),
          )
          .value;
      await rig.mount(rig.activity(), details: false);
      await tester.pump();
      expect(bar(), 0);
      await rig.unmount();
      await rig.mount(
        rig.activity(),
        details: false,
        work: const RunCardGpuWork(
          stage: RunGenerationStage.running,
          at: 5,
          of: 20,
          text: RunTextModel.paused,
        ),
      );
      await tester.pump();
      expect(bar(), 0.25);
      expect(find.text("Genera l'immagine"), findsOneWidget);
      expect(find.text('5 di 20'), findsOneWidget);
      await rig.unmount();
    });
  });

  group('un post per Instagram', () {
    InstagramJob job(InstagramStage stage, {bool fromChat = true}) =>
        InstagramJob(
          post: kFakeInstagramPost,
          fromChat: fromChat,
          stage: stage,
          sent: 0.426,
        );
    double? bar(WidgetTester tester) => tester
        .widget<LinearProgressIndicator>(
          find.byKey(const ValueKey('runCard.progress')),
        )
        .value;

    testWidgets('mentre esce, la card dice a che punto è e quanto è partito', (
      tester,
    ) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity(), post: job(InstagramStage.sending));
      expect(find.text('Mando il video a Instagram'), findsOneWidget);
      expect(find.text('Verso @casa.di.prova · reel.mp4'), findsOneWidget);
      expect(find.text('42 %'), findsOneWidget);
      expect(bar(tester), 0.426);
      await rig.unmount();
      await rig.mount(rig.activity(), post: job(InstagramStage.processing));
      expect(find.text('Instagram lo prepara'), findsOneWidget);
      expect(find.text('42 %'), findsNothing);
      expect(bar(tester), 0);
      await rig.unmount();
    });

    testWidgets('quello della pagina, o di un\'altra run, non è suo', (
      tester,
    ) async {
      final rig = _Rig(tester);
      final quiet = rig.activity(phase: AgentPhase.writing);
      await rig.mount(
        quiet,
        post: job(InstagramStage.sending, fromChat: false),
      );
      expect(find.text('Ha scritto'), findsOneWidget);
      await rig.unmount();
      await rig.mount(
        rig.activity(
          phase: AgentPhase.writing,
          scope: InferenceScope(ScopeKind.background),
        ),
        post: job(InstagramStage.sending),
      );
      expect(find.text('Ha scritto'), findsOneWidget);
      await rig.unmount();
    });
  });

  group('la card', () {
    testWidgets('a 320 × 800 con tutti i dati non va in overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final rig = _Rig(tester);
      await rig.mount(
        rig.activity(
          stepCount: 12,
          currentFile:
              'lib/features/ai_assistant/widgets/chat/neural_dashboard_with_a_long_name.dart',
          filesWritten: {'a', 'b'},
          filesRead: {for (var i = 0; i < 19; i++) 'f$i'},
          mapLookups: 3,
          commandsRun: 1,
          verifyPending: true,
          autopilotLine: 'Autopilota · segmento 2 di 8 · 12 di 90 min',
        ),
        gpu: gpu,
      );
      final call = await rig.begin();
      call.servedBy(_qwen, _model, reserve: true);
      call.onEvent({
        'choices': [
          {
            'delta': {
              'reasoning_content':
                  'un pensiero lungo che continua\nquindi il test deve '
                  'coprire il caso vuoto e anche quello pieno fino in fondo',
            },
          },
        ],
      });
      await rig.stream(call);
      call.onEvent({
        'choices': [
          {
            'delta': {
              'tool_calls': [
                {
                  'function': {
                    'name':
                        'write_file_with_a_very_long_tool_name_for_overflow',
                    'arguments': '{"path": "x"}',
                  },
                },
              ],
            },
            'finish_reason': 'length',
          },
        ],
        'usage': {'prompt_tokens': 62000, 'completion_tokens': 1200},
      });
      await rig.frame();
      await tester.pump();
      expect(find.text('riserva'), findsOneWidget);
      expect(find.text('al limite'), findsOneWidget);
      expect(
        find.text('Autopilota · segmento 2 di 8 · 12 di 90 min'),
        findsOneWidget,
      );
      // Compact: the call's tokens leave the row for the speed's tooltip.
      expect(find.textContaining(' tok'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.textContaining('ha ragionato'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ReasoningPanel), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Compact and silent: the speed chip has no number, yet the call's
      // tokens stay in its tooltip.
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      final silent = find.textContaining(RegExp(r'^in silenzio da \d+ s$'));
      expect(silent, findsOneWidget);
      expect(find.textContaining(RegExp(r' tok$')), findsNothing);
      final tooltip = tester.widget<Tooltip>(
        find.ancestor(of: silent, matching: find.byType(Tooltip)),
      );
      expect(tooltip.message, contains('1,2k token finora'));
      expect(tester.takeException(), isNull);
      call.end(CallEnd.ok);
      await rig.unmount();
    });

    testWidgets('compatta e senza numero di velocità: i token della chiamata '
        'restano in vista', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final rig = _Rig(tester);
      await rig.mount(rig.activity());
      final call = await rig.begin();
      // One piece: under 500 ms of generation the meter has no speed yet.
      call.onEvent({
        'choices': [
          {
            'delta': {'content': 'x'},
          },
        ],
      });
      await rig.frame();
      expect(find.textContaining('tok/s'), findsNothing);
      expect(find.text('~1 tok'), findsOneWidget);
      expect(tester.takeException(), isNull);
      call.end(CallEnd.ok);
      await rig.unmount();
    });

    testWidgets('dice quanto margine resta all\'autopilota', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(
        rig.activity(
          stepCount: 1,
          autopilotLine: 'Autopilota · segmento 2 di 8 · 12 di 90 min',
        ),
      );
      await tester.pump();
      expect(
        find.text('Autopilota · segmento 2 di 8 · 12 di 90 min'),
        findsOneWidget,
      );
      await rig.unmount();
    });

    testWidgets('la spina ha il suo RepaintBoundary', (tester) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity());
      await tester.pump();
      expect(
        tester.widget(find.byKey(const ValueKey('runCard.spine'))),
        isA<RepaintBoundary>(),
      );
      await rig.unmount();
    });

    testWidgets('l\'orologio e l\'ascolto muoiono allo smontaggio', (
      tester,
    ) async {
      final rig = _Rig(tester);
      await rig.mount(rig.activity(stepCount: 0, noScope: true));
      await tester.pump(const Duration(seconds: 1));
      final call = await rig.begin();
      await tester.pump(const Duration(milliseconds: 250));
      expect(rig.meter.frameRunning, isTrue);
      // Replacing the tree disposes the dashboard; a leaked Timer would throw.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
      expect(rig.meter.frameRunning, isFalse);
      call.end(CallEnd.ok);
    });
  });
}
