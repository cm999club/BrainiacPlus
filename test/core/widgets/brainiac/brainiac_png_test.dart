// Before/after pictures of Brainiac («lei») where she lives: the first-run
// tour and the empty chat, each drawn with her switch off (as the app was
// before her) and on. The dashboard's Core has its own PNGs
// (DASHBOARD_PNG, test/features/dashboard/dashboard_png_test.dart).
//
//   mkdir -p /abs/folder && BRAINIAC_PNG=/abs/folder \
//     flutter test test/core/widgets/brainiac/brainiac_png_test.dart
//
// Without BRAINIAC_PNG the group is skipped. Files are named
// `<surface>-<prima|dopo>.png`.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/voice_input_service.dart';
import 'package:brainiac_plus/core/services/voice_output_service.dart';
import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/brainiac/brainiac_figure.dart';
import 'package:brainiac_plus/core/widgets/brainiac/brainiac_lines.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/chat/ai_chat_panel.dart';
import 'package:brainiac_plus/features/onboarding/controllers/setup_wizard_controller.dart';
import 'package:brainiac_plus/features/onboarding/screens/setup_wizard_screen.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:brainiac_plus/features/settings/providers/voice_status_provider.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../features/ai_assistant/chat_send_harness.dart';
import '../../../features/dashboard/dashboard_png.dart';
import '../../../features/onboarding/wizard_test_utils.dart';

const _frame = ValueKey('brainiac.png');

Future<void> _shoot(WidgetTester tester, String dir, String name) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 400));
  await tester.runAsync(() async {
    for (final e in find.byType(Image).evaluate()) {
      await precacheImage((e.widget as Image).image, e);
    }
  });
  await tester.pump();
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_frame),
    );
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File(
      p.join(dir, '$name.png'),
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Widget _app(Widget home) => RepaintBoundary(
  key: _frame,
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.lightTheme,
    darkTheme: AppTheme.darkTheme,
    themeMode: ThemeMode.dark,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: child!,
    ),
    home: home,
  ),
);

void main() {
  final dir = Platform.environment['BRAINIAC_PNG'];

  group('PNG of Brainiac, before and after', () {
    setUpAll(loadDashboardPngFonts);
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('every state of the Core, on one sheet', (tester) async {
      tester.view.physicalSize = const Size(1800, 1060);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      JarvisPresence presence({
        bool? up = true,
        int running = 0,
        int queued = 0,
        bool voice = false,
        bool engaged = false,
        bool failover = false,
        List<String> vitals = const [],
      }) => derivePresence(
        backendUp: up,
        failover: failover,
        fallbackLabel: failover ? 'Ollama' : null,
        queued: queued,
        running: running,
        backendLabel: 'Qwen',
        vitals: vitals,
        voiceAnswering: voice,
        voiceEngaged: engaged,
      );
      final t = italianL10n;
      final states = <(String, JarvisPresence, double, bool)>[
        ('Avvio', presence(up: null), 0, false),
        ('Pronta', presence(), 0, false),
        ('In ascolto', presence(engaged: true), 0.7, false),
        ('Risponde a voce', presence(voice: true), 0, false),
        ('Al lavoro', presence(running: 2, queued: 1), 0, false),
        ('In coda', presence(queued: 3), 0, false),
        ('Motore spento', presence(up: false), 0, false),
        ('Riserva attiva', presence(failover: true), 0, false),
        (
          'Disco quasi pieno',
          presence(vitals: ['Disco al 97%: libera spazio']),
          0,
          false,
        ),
        ('A riposo', presence(), 0, true),
      ];
      Widget card((String, JarvisPresence, double, bool) s) {
        final (title, p, level, rest) = s;
        return Container(
          margin: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
          ),
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              Text(
                title.toUpperCase(),
                style: const TextStyle(
                  color: Neon.lilac,
                  fontSize: 12,
                  letterSpacing: 1.4,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Expanded(
                child: Center(
                  child: BrainiacFigure(
                    pose: rest
                        ? BrainiacPose.riposo
                        : brainiacPoseForMood(p.mood.name),
                    mood: brainiacMoodOf(
                      p.mood.name,
                      warming: p.line == t.jpSensors,
                      listening: p.line == t.jpListening,
                    ),
                    level: level,
                    height: 330,
                    utterance: rest ? null : p.line,
                  ),
                ),
              ),
              SizedBox(
                height: 40,
                child: Text(
                  rest
                      ? 'Due minuti di quiete: si rannicchia nel logo'
                      : p.line,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.8),
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        );
      }

      await tester.pumpWidget(
        _app(
          Scaffold(
            backgroundColor: Neon.night,
            body: CosmicBackdrop(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    for (final row in [states.sublist(0, 5), states.sublist(5)])
                      Expanded(
                        child: Row(
                          children: [
                            for (final s in row) Expanded(child: card(s)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await _shoot(tester, dir!, 'core-stati');
    });

    for (final step in [0, 1, 5]) {
      for (final on in [false, true]) {
        testWidgets('wizard step $step, guide $on', (tester) async {
          tester.view.physicalSize = const Size(1440, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final container = ProviderContainer(
            overrides: [
              extendedSettingsProvider.overrideWith(
                (ref) => FixedSettings(
                  ExtendedAppSettings(
                    brainiacGuideEnabled: on,
                    brandVoiceEnabled: false,
                  ),
                ),
              ),
              ghAuthProvider.overrideWith(
                (ref) async => const GhAuth(installed: true),
              ),
              backendStatusProvider.overrideWith(
                (ref) async => (primary: true, fallback: null),
              ),
              voiceStatusProvider.overrideWith(
                (ref) async => const VoiceStatus(
                  input: VoiceTooling(),
                  output: TtsTooling(),
                  mic: MicDiagnosis(health: MicHealth.none, sources: []),
                ),
              ),
              linuxAutostartControllerProvider.overrideWith(
                (ref) => FixedAutostartController(null),
              ),
              ds4ControlServiceProvider.overrideWithValue(
                Ds4ControlService(
                  isLinux: true,
                  home: '/fake',
                  pathExists: (_) => false,
                ),
              ),
            ],
          );
          addTearDown(container.dispose);
          for (var i = 0; i < step; i++) {
            container.read(setupWizardControllerProvider.notifier).nextStep();
          }
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: _app(
                Builder(
                  builder: (context) {
                    // The page view opens on page 0: jump to the step.
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      for (final e in find.byType(PageView).evaluate()) {
                        (e.widget as PageView).controller?.jumpToPage(step);
                      }
                    });
                    return const SetupWizardScreen();
                  },
                ),
              ),
            ),
          );
          await _shoot(
            tester,
            dir!,
            'tour-tappa${step + 1}-${on ? 'dopo' : 'prima'}',
          );
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(minutes: 3));
        });
      }
    }

    for (final project in [false, true]) {
      for (final on in [false, true]) {
        testWidgets('chat, project $project, guide $on', (tester) async {
          tester.view.physicalSize = const Size(1100, 820);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final h = ChatHarness.create(
            extra: [
              extendedSettingsProvider.overrideWith(
                (ref) => FixedSettings(
                  ExtendedAppSettings(
                    aiBackendPreset: 'ds4',
                    brainiacGuideEnabled: on,
                  ),
                ),
              ),
              if (!project) activeProjectProvider.overrideWith((ref) => null),
            ],
          );
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: h.container,
              // The chat lives on the cosmic backdrop in the app.
              child: _app(
                const Scaffold(
                  backgroundColor: Neon.night,
                  body: CosmicBackdrop(child: AiChatPanel(lockScope: true)),
                ),
              ),
            ),
          );
          await _shoot(
            tester,
            dir!,
            'chat-${project ? 'progetto' : 'libera'}-${on ? 'dopo' : 'prima'}',
          );
          await tearDownPanel(tester, h);
        });
      }
    }
  }, skip: dir == null ? 'set BRAINIAC_PNG=<folder> to draw them' : null);
}
