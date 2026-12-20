// The project page drawn to PNG with Brainiac free over it, one file per
// state of the project. On demand:
//
//   mkdir -p /abs/folder && PROJECT_BRAINIAC_PNG=/abs/folder \
//     flutter test test/features/dashboard/project_brainiac_png_test.dart
//
// Without PROJECT_BRAINIAC_PNG the group is skipped.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/providers/inference_telemetry_provider.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_run_controller.dart';
import 'package:brainiac_plus/features/dashboard/screens/project_detail_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/git_runner_fakes.dart';
import 'dashboard_fakes.dart' show FixedSettings;
import 'dashboard_png.dart' show loadDashboardPngFonts;

class _NoTools extends ToolchainProbe {
  _NoTools() : super(env: const {}, jdkCandidates: const <String>[]);

  @override
  Future<ToolCheck> check(String id, {String? min}) async =>
      ToolCheck(id, ToolState.missing, need: min);
}

/// A run state frozen on [state], for the picture.
class _FixedRun extends ProjectRunController {
  _FixedRun(ProjectRunState state) {
    this.state = state;
  }
}

void main() {
  final dir = Platform.environment['PROJECT_BRAINIAC_PNG'];

  group(
    'PNG of the project page with Brainiac',
    () {
      late Directory proj;
      setUpAll(loadDashboardPngFonts);
      setUp(() {
        SharedPreferences.setMockInitialValues({});
        proj = Directory.systemTemp.createTempSync('demo');
        Directory('${proj.path}/lib').createSync(recursive: true);
        File('${proj.path}/lib/main.dart').writeAsStringSync('void main() {}');
        File('${proj.path}/pubspec.yaml').writeAsStringSync(
          'name: demo\ndependencies:\n  flutter:\n    sdk: flutter\n',
        );
      });
      tearDown(() => proj.deleteSync(recursive: true));

      final scenarios = <String, (ProjectRunState?, ExtendedAppSettings)>{
        'prima': (null, const ExtendedAppSettings(coreOverlayEnabled: false)),
        'calma': (null, const ExtendedAppSettings()),
        'comando': (
          const ProjectRunState(
            running: true,
            output: 'flutter build linux\n',
            outcome: RunOutcome.running,
          ),
          const ExtendedAppSettings(),
        ),
        'errore': (
          const ProjectRunState(
            output: 'lib/main.dart:3:1: Error: Expected a declaration.\n',
            exitCode: 1,
            outcome: RunOutcome.failed,
          ),
          const ExtendedAppSettings(),
        ),
        'fatto': (
          const ProjectRunState(
            output: 'Built build/linux/x64/release/bundle\n',
            exitCode: 0,
            outcome: RunOutcome.succeeded,
          ),
          const ExtendedAppSettings(),
        ),
      };

      for (final MapEntry(key: name, value: (run, settings))
          in scenarios.entries) {
        testWidgets(name, (tester) async {
          // PROJECT_BRAINIAC_SIZE=960x1000 draws a half screen.
          final wh =
              (Platform.environment['PROJECT_BRAINIAC_SIZE'] ?? '1440x900')
                  .split('x')
                  .map(double.parse)
                  .toList();
          final size = Size(wh[0], wh[1]);
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          const frame = ValueKey('project.png');
          final project = WorkspaceProject(
            name: 'demo',
            path: proj.path,
            hasLib: true,
          );
          final container = ProviderContainer(
            overrides: [
              projectCommandRunnerProvider.overrideWithValue((cmd) async => ''),
              projectGitRunnerProvider.overrideWithValue(
                gitAnswering((cmd) async => ''),
              ),
              toolchainProbeProvider.overrideWithValue(_NoTools()),
              ollamaAvailabilityProvider.overrideWith((ref) => false),
              backendStatusProvider.overrideWith(
                (ref) async => (primary: false, fallback: false),
              ),
              inferenceTelemetryProvider.overrideWith(
                (ref) => InferenceTelemetryNotifier(
                  ref.watch(inferenceTelemetryServiceProvider),
                  pollInterval: null,
                ),
              ),
              sourceGraphScannerProvider.overrideWithValue(
                const SourceGraphScanner(inIsolate: false),
              ),
              extendedSettingsProvider.overrideWith(
                (ref) => FixedSettings(settings),
              ),
              if (run != null)
                projectRunProvider(
                  proj.path,
                ).overrideWith((ref) => _FixedRun(run)),
            ],
          );
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: RepaintBoundary(
                key: frame,
                child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: AppTheme.darkTheme,
                  darkTheme: AppTheme.darkTheme,
                  themeMode: ThemeMode.dark,
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(disableAnimations: true),
                    child: child!,
                  ),
                  home: ProjectDetailScreen(project: project),
                ),
              ),
            ),
          );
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
              find.byKey(frame),
            );
            final image = await boundary.toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            File(
              p.join(dir!, 'progetto-$name.png'),
            ).writeAsBytesSync(bytes!.buffer.asUint8List());
            image.dispose();
          });
          await tester.pumpWidget(const SizedBox());
          container.dispose();
          await tester.pump(const Duration(minutes: 3));
        });
      }
    },
    skip: dir == null ? 'set PROJECT_BRAINIAC_PNG=<folder> to draw them' : null,
  );
}
