// The task card drawn in PNG, to look at what the tests assert: one picture
// per state, wide and at 320 px, closed and with the details open.
//
//   mkdir -p /abs/folder && RUN_CARD_PNG=/abs/folder \
//     flutter test test/features/ai_assistant/run_card_png_test.dart
//
// Without RUN_CARD_PNG the group is skipped. `flutter test` draws with Skia
// in software: these are not the app's pixels.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/instagram/instagram_publication.dart';
import 'package:brainiac_plus/core/providers/inference_activity_provider.dart';
import 'package:brainiac_plus/core/services/context_window_service.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/services/inference_activity.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_activity.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/chat_view_prefs.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/neural_dashboard.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/run_card_live.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/run_card_text.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_publisher.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_instagram.dart';

Future<void> _loadFonts() async {
  final manifest =
      jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final entry in manifest.cast<Map<String, Object?>>()) {
    final loader = FontLoader(entry['family']! as String);
    for (final font in (entry['fonts']! as List).cast<Map>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
  final files = [
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
  ].where((f) => File(f).existsSync());
  for (final family in ['Roboto', 'FlutterTest', 'monospace']) {
    final loader = FontLoader(family);
    for (final f in files) {
      loader.addFont(
        Future.value(ByteData.sublistView(File(f).readAsBytesSync())),
      );
    }
    await loader.load();
  }
}

const _gpu = GpuMetrics(
  cardId: 'card1',
  busyPercent: 97,
  vramUsedBytes: 23 * 1024 * 1024 * 1024,
  vramTotalBytes: 32 * 1024 * 1024 * 1024,
);

void main() {
  final dir = Platform.environment['RUN_CARD_PNG'];

  group('run card PNG', skip: dir == null, () {
    setUpAll(_loadFonts);
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<void> shoot(
      WidgetTester tester,
      String name, {
      double width = 720,
      bool details = false,
      RunCardGpuWork work = const RunCardGpuWork(),
      InstagramJob? post,
      List<Map<String, Object?>> events = const [],
      bool ended = false,
    }) async {
      tester.view.physicalSize = Size(width * 2, 700);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final meter = InferenceActivity(now: () => tester.binding.clock.now());
      final scope = InferenceScope(ScopeKind.task);
      final call = await scope.run(
        () async => meter.begin(
          url: LocalAiPresets.llamacppBaseUrl,
          model: 'qwen3.8-27b',
          streaming: true,
        ),
      );
      final now = DateTime.now();
      final key = GlobalKey();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            inferenceActivityProvider.overrideWithValue(meter),
            contextWindowServiceProvider.overrideWithValue(
              ContextWindowService(
                fetcher: (_) async => '[{"id":0,"n_ctx":65536}]',
              ),
            ),
            runCardGpuWorkProvider.overrideWithValue(work),
            if (post != null)
              instagramPublisherProvider.overrideWith(
                (ref) => HeldInstagramPublisher(ref, post),
              ),
            runDetailsOpenProvider.overrideWith(
              (ref) => RunDetailsNotifier(open: details),
            ),
            gpuMetricsProvider.overrideWith(
              (ref) => GpuMetricsNotifier.withoutPolling(
                ref.read(gpuMetricsServiceProvider),
                initial: _gpu,
              ),
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData.dark(),
            home: ColoredBox(
              color: Neon.deep,
              child: Align(
                alignment: Alignment.topCenter,
                child: RepaintBoundary(
                  key: key,
                  child: Material(
                    color: Neon.deep,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: NeuralDashboard(
                        activity: AgentActivity(
                          startedAt: now.subtract(const Duration(seconds: 273)),
                          lastStepAt: now.subtract(const Duration(seconds: 8)),
                          stepCount: 7,
                          phase: AgentPhase.writing,
                          currentFile: 'lib/screens/home_page.dart',
                          filesWritten: const {'a', 'b'},
                          filesRead: const {'c', 'd', 'e'},
                          commandsRun: 2,
                          verifyPending: true,
                          autopilotLine:
                              'Autopilota · segmento 2 di 12 · 4 di 180 min '
                              '· 12K di 600K token',
                          inferenceScope: scope,
                        ),
                        onOpenGrafana: () {},
                        stop: StopTaskButton(onStop: () {}),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      for (final e in events) {
        call.onEvent(e);
        await tester.pump(const Duration(milliseconds: 100));
      }
      if (ended) call.end(CallEnd.ok);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await box.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
      if (!ended) call.end(CallEnd.ok);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }

    Map<String, Object?> delta(Map<String, Object?> d) => {
      'choices': [
        {'delta': d},
      ],
    };
    final thought = delta({
      'reasoning_content':
          'La pagina iniziale deve mostrare prima le lezioni di oggi',
    });
    final writing = [
      thought,
      for (var i = 0; i < 12; i++) delta({'content': 'parola '}),
      {
        'choices': <Object>[],
        'usage': {'prompt_tokens': 12900, 'completion_tokens': 480},
      },
    ];
    final generate = [
      thought,
      delta({
        'tool_calls': [
          {
            'function': {'name': 'generate', 'arguments': '{}'},
          },
        ],
      }),
    ];
    const video = RunCardGpuWork(
      stage: RunGenerationStage.running,
      video: true,
      at: 12,
      of: 20,
      text: RunTextModel.paused,
    );

    for (final (suffix, width) in [('', 720.0), ('-320', 320.0)]) {
      testWidgets('reads$suffix', (t) async {
        await shoot(
          t,
          'legge$suffix',
          width: width,
          events: [
            {
              'choices': <Object>[],
              'prompt_progress': {
                'total': 1000,
                'cache': 0,
                'processed': 410,
                'time_ms': 900,
              },
            },
          ],
        );
      });
      testWidgets('writes$suffix', (t) async {
        await shoot(t, 'scrive$suffix', width: width, events: writing);
        await shoot(
          t,
          'scrive-dettagli$suffix',
          width: width,
          events: writing,
          details: true,
        );
      });
      testWidgets('publishes$suffix', (t) async {
        await shoot(
          t,
          'instagram$suffix',
          width: width,
          events: writing,
          ended: true,
          post: InstagramJob(
            post: kFakeInstagramPost,
            fromChat: true,
            stage: InstagramStage.sending,
            sent: 0.42,
          ),
        );
      });
      testWidgets('generates$suffix', (t) async {
        await shoot(
          t,
          'genera$suffix',
          width: width,
          events: generate,
          ended: true,
          work: video,
        );
        await shoot(
          t,
          'torna$suffix',
          width: width,
          events: generate,
          ended: true,
          work: const RunCardGpuWork(text: RunTextModel.resuming),
        );
      });
    }
  });
}
