// The Kit of a project drawn to PNG: the page with its Kit card, the
// gallery's «Kit del progetto» group, and the Kit's panels, to look at them.
//
//   mkdir -p /abs/folder && KIT_PNG=/abs/folder \
//     flutter test test/features/dashboard/kit_png_test.dart
//
// Without KIT_PNG the test is skipped. Files: kit-<scene>.png.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/providers/inference_telemetry_provider.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_model.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_store.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/project_detail_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';
import '../../support/git_runner_fakes.dart';
import 'dashboard_png.dart' show loadDashboardPngFonts;

class _NoTools extends ToolchainProbe {
  _NoTools() : super(env: const {}, jdkCandidates: const <String>[]);

  @override
  Future<ToolCheck> check(String id, {String? min}) async =>
      ToolCheck(id, ToolState.missing, need: min);
}

final _overrides = <Override>[
  projectCommandRunnerProvider.overrideWithValue((cmd) async => ''),
  projectGitRunnerProvider.overrideWithValue(gitAnswering((cmd) async => '')),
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
];

/// The panels of the Kit to draw one by one, from the gallery. Kept in one
/// place: the reorganisation changes which ids there are.
const _panels = String.fromEnvironment('KIT_PANELS');

void main() {
  final dir = Platform.environment['KIT_PNG'];

  void writeProject(String root) {
    Directory('$root/lib').createSync(recursive: true);
    File('$root/lib/main.dart').writeAsStringSync('void main() {}');
    File('$root/pubspec.yaml').writeAsStringSync(
      'name: demo\ndependencies:\n  flutter:\n    sdk: flutter\n',
    );
    File('$root/.brainiac/description.md')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('Gestione delle prenotazioni di una palestra.\n');
    File('$root/.brainiac/rules.md').writeAsStringSync('- Rispondi breve.\n');
    File('$root/.brainiac/plan.md').writeAsStringSync(
      '- [x] Schermata di accesso\n- [x] Elenco corsi\n- [ ] Prenota\n'
      '- [ ] Pagamenti\n',
    );
    for (final rel in [
      'identity/logos/mono.svg',
      'identity/graphics/banner.webp',
      'identity/fonts/Inter.woff2',
    ]) {
      File('$root/.brainiac/$rel')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(const [0]);
    }
    File(
      '$root/.brainiac/identity/fonts.json',
    ).writeAsStringSync('{"display": {"family": "Inter", "source": "google"}}');
    const ProjectIdentityStore().save(
      root,
      ProjectIdentity.defaults(
        name: 'Palestra Pro',
        primary: BrandColor('#6366F1'),
      ).copyWith(tagline: 'Prenoti in due tocchi'),
    );
  }

  Future<void> shoot(WidgetTester t, String name) async {
    // Real file IO lands outside fake time.
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await t.pump(const Duration(milliseconds: 50));
    }
    await t.runAsync(() async {
      final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('kit.png')),
      );
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/kit-$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> openGallery(WidgetTester t) async {
    await t.tap(findTooltip('Altro'));
    await t.pumpAndSettle();
    await t.tap(find.text('Aggiungi una scheda…'));
    await t.pumpAndSettle();
  }

  Future<void> select(WidgetTester t, String id) async {
    final card = find.byKey(ValueKey('gallery.entry.$id'));
    await t.scrollUntilVisible(
      card,
      160,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('gallery.list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.pump();
    await t.tap(card);
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('the Kit of a project, drawn', skip: dir == null, (t) async {
    SharedPreferences.setMockInitialValues({});
    await loadDashboardPngFonts();
    t.view.physicalSize = const Size(1600, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final root = Directory.systemTemp.createTempSync('kit_png');
    addTearDown(() => root.deleteSync(recursive: true));
    writeProject(root.path);

    Future<void> page() async {
      await t.pumpWidget(const SizedBox());
      // Each scene from the page as it starts: no window of the last one.
      final saved = File('${root.path}/.brainiac/workspace.json');
      if (saved.existsSync()) saved.deleteSync();
      await t.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('kit.png'),
          child: ProviderScope(
            overrides: _overrides,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: ThemeMode.dark,
              home: ProjectDetailScreen(
                project: WorkspaceProject(
                  name: 'palestra_pro',
                  path: root.path,
                  hasLib: true,
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
    }

    await page();
    await shoot(t, 'page');

    await openGallery(t);
    final first = _panels.isEmpty ? 'identity' : _panels.split(',').first;
    await select(t, first);
    await shoot(t, 'gallery');

    for (final id in (_panels.isEmpty ? 'kit,identity,brand' : _panels).split(
      ',',
    )) {
      await page();
      await openGallery(t);
      await select(t, id);
      await t.tap(find.byKey(const ValueKey('gallery.add')));
      await t.pump(const Duration(milliseconds: 400));
      await shoot(t, 'panel-$id');
      // The Brand panel's second face.
      final files = find.byKey(const ValueKey('brand.tab.files'));
      if (files.evaluate().isNotEmpty) {
        await t.tap(files);
        await t.pump(const Duration(milliseconds: 300));
        await shoot(t, 'panel-$id-files');
      }
    }
    await t.pump(const Duration(seconds: 2));
    await t.pumpWidget(const SizedBox());
  });
}
