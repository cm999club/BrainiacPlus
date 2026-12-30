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
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_engine_store.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_model.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_store.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_kit_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/project_detail_screen.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/kit/kit_lens.dart';
import 'package:brainiac_plus/features/settings/providers/llm_client_provider.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';
import '../../support/git_runner_fakes.dart';
import '../../support/precache_images.dart';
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

  // Once: a second load waits for ever on the first test's clock.
  setUpAll(() async {
    if (dir != null) await loadDashboardPngFonts();
  });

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

    // A tab taken out: a tile of its own beside the others.
    await t.tap(find.byKey(const ValueKey('kit.detach')));
    await t.pump(const Duration(milliseconds: 400));
    await shoot(t, 'page-detached');
    await page();

    await openGallery(t);
    final first = _panels.isEmpty ? 'identity' : _panels.split(',').first;
    await select(t, first);
    await shoot(t, 'gallery');

    for (final id in (_panels.isEmpty ? 'kit,identity' : _panels).split(',')) {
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

  // Every face of the Kit by itself: the groups, the states, the sizes.
  testWidgets('the Kit\'s glass, drawn', skip: dir == null, (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    const steps = [
      PlanStep('Schermata di accesso', done: true),
      PlanStep('Elenco dei corsi', done: true),
      PlanStep('Prenota un posto'),
      PlanStep('Pagamenti'),
    ];
    final brand = ProjectIdentity.defaults(
      name: 'Palestra Pro',
      primary: BrandColor('#F4634E'),
    );
    KitStatus going({
      List<String> stale = const [],
      String? notebook = 'Palestra Pro',
    }) => KitStatus(
      identity: brand.copyWith(applied: {'readme': 'x'}),
      staleGenerators: stale,
      description:
          'Gestione delle prenotazioni di una palestra: corsi, posti '
          'liberi, abbonamenti e promemoria ai clienti.',
      plan: steps,
      runCommand: 'flutter run -d linux',
      port: 8080,
      kind: ProjectKind.flutter,
      rules: const ['Rispondi breve', 'Usa Riverpod', 'Un test per funzione'],
      skills: const ['Interfacce', 'Revisione del codice'],
      notes: const ['I corsi durano 50 minuti'],
      sources: const ['Documentazione di Flutter', 'Orari dei corsi'],
      notebook: notebook,
      database: KitDatabase.local,
      envNames: const ['SUPABASE_URL', 'SUPABASE_KEY', 'STRIPE_KEY'],
      craftApps: const ['PhotoCraft'],
      engine: ProjectCloudEngine(
        provider: CloudProviderId.anthropic,
        model: 'claude-opus-5-6',
        acceptedAt: DateTime(2026),
      ),
    );

    Future<void> kit(
      String name,
      KitStatus? status, {
      Size size = const Size(560, 260),
      String? tap,
      String? group,
      Set<String> out = const {},
      Locale locale = const Locale('it'),
    }) async {
      t.view.physicalSize = size * 2;
      await t.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('kit.png'),
          child: ProviderScope(
            key: UniqueKey(),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              locale: locale,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: KitLens(
                  projectPath: '/palestra',
                  status: status,
                  reading: status == null,
                  onOpen: (_) {},
                  onReapply: () {},
                  detached: out,
                  windows: out,
                  onDetach: (_, {at}) {},
                  onReattach: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      if (group != null) {
        await t.tap(find.byKey(ValueKey('kit.group.$group')));
        await t.pump();
      }
      if (tap != null) {
        await t.tap(find.byKey(ValueKey('kit.section.$tap')));
        await t.pump();
      }
      // The logo of a service is a file: it lands outside fake time.
      await precacheShownImages(t);
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await t.pump();
      await t.runAsync(() async {
        final image = await t
            .renderObject<RenderRepaintBoundary>(
              find.byKey(const ValueKey('kit.png')),
            )
            .toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          '$dir/lens-$name.png',
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }

    await kit('nuovo', const KitStatus());
    await kit('piano', going());
    await kit('brand', going(), tap: 'identity');
    await kit('avvio', going(), tap: 'settings');
    await kit('brand-da-riapplicare', going(stale: const ['readme']));
    await kit('agente', going(), group: 'agent');
    await kit('agente-squadra', going(), group: 'agent', tap: 'subagents');
    for (final (name, status) in [
      ('nuovo', const KitStatus()),
      ('da-collegare', going(notebook: null)),
      ('collegato', going()),
    ]) {
      await kit('notebook-$name', status, group: 'agent', tap: 'sources');
    }
    await kit('servizi', going(), group: 'services');
    await kit('servizi-motore', going(), group: 'services', tap: 'engine');
    await kit('servizi-vuoti', const KitStatus(), group: 'services');
    await kit('staccata', going(), out: {'plan'});
    await kit('lettura', null);
    const narrow = Size(330, 310);
    await kit('stretto', going(), size: narrow);
    await kit('stretto-agente', going(), size: narrow, group: 'agent');
    await kit(
      'stretto-notebook',
      going(),
      size: narrow,
      group: 'agent',
      tap: 'sources',
    );
    await kit('basso', going(), size: const Size(560, 150));
    await kit('alto', going(), size: const Size(420, 420), tap: 'plan');
    for (final l in ['en', 'es', 'pt', 'zh']) {
      await kit(
        'lingua-$l',
        going(),
        size: const Size(420, 260),
        group: 'agent',
        locale: Locale(l),
      );
    }
    await t.pumpWidget(const SizedBox());
  });
}
