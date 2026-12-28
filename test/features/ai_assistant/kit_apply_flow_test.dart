import 'dart:io';

import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/services/brand_apply/brand_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/project_file_writer.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart'
    show composerPrefillProvider;
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/kit_apply_flow.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_identity_panel.dart';
import 'package:brainiac_plus/features/dashboard/providers/brand_apply_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/project_kit_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../core/services/brand_apply/brand_test_support.dart';

/// A writer that refuses some paths.
class _Flaky extends ProjectFileWriter {
  final Set<String> refuse;

  _Flaky(super.root, this.refuse);

  @override
  Future<WriteOutcome> apply(List<FileChange> changes) async {
    final inner = await super.apply([
      for (final c in changes)
        if (!refuse.contains(c.path)) c,
    ]);
    return WriteOutcome(
      written: inner.written,
      failed: [
        ...inner.failed,
        for (final c in changes)
          if (refuse.contains(c.path)) c.path,
      ],
      reasons: {
        ...inner.reasons,
        for (final c in changes)
          if (refuse.contains(c.path)) c.path: 'cartella in sola lettura',
      },
    );
  }
}

/// An identity service whose saves can be made to fail, for a ledger that
/// cannot be written.
class _Refusing extends ProjectIdentityService {
  bool refuse = false;

  _Refusing();

  @override
  bool save(String projectPath, ProjectIdentity identity) =>
      !refuse && super.save(projectPath, identity);
}

void main() {
  late Directory dir;
  late String proj;
  late SourceChanges changes;
  late List<String> told;
  late int applied;
  const service = ProjectIdentityService();

  setUp(() {
    dir = tempDir('flow');
    proj = dir.path;
    changes = SourceChanges();
    told = [];
    changes.listen((c) => told.add(c.path));
    applied = 0;
  });

  void flutterProject() => ProjectManifest(
    type: 'mobile',
    recipe: 'mobile.flutter',
    kind: ProjectKind.flutter,
    targets: const ['android'],
  ).save(proj);

  ProjectIdentity seed({Map<String, String> applied = const {}}) {
    final id = palestra().copyWith(applied: applied);
    expect(service.save(proj, id), isTrue);
    return id;
  }

  /// A button that runs the flow, over the app's providers.
  Future<ProviderContainer> pump(
    WidgetTester t, {
    List<Override> overrides = const [],
    Widget Function(BuildContext context)? body,
  }) async {
    t.view.physicalSize = const Size(1200, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sourceChangesProvider.overrideWithValue(changes),
          brandApplyLogoLoaderProvider.overrideWithValue((_, _) async => null),
          ...overrides,
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder:
                  body ??
                  (context) => TextButton(
                    onPressed: () => applyKitToProject(
                      context,
                      projectPath: proj,
                      onApplied: () => applied++,
                    ),
                    child: const Text('go'),
                  ),
            ),
          ),
        ),
      ),
    );
    return ProviderScope.containerOf(t.element(find.byType(Scaffold)));
  }

  Future<void> run(WidgetTester t) async {
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
  }

  Future<void> applyIt(WidgetTester t) async {
    await t.tap(find.byKey(const Key('kit-apply')));
    await t.pumpAndSettle();
  }

  group('applyKitToProject', () {
    testWidgets('plans, reviews, writes and says how many files', (t) async {
      flutterProject();
      seed();
      await pump(t);
      await run(t);

      // The review lists the README and the theme of a Flutter app.
      expect(find.text('Applica al progetto'), findsOneWidget);
      expect(find.text('README · 1 file'), findsOneWidget);
      expect(find.text('Tema Flutter · 1 file'), findsOneWidget);

      await applyIt(t);

      expect(find.byKey(const Key('kit-apply')), findsNothing);
      expect(find.text('2 file scritti'), findsOneWidget);
      expect(File('$proj/README.md').existsSync(), isTrue);
      expect(File('$proj/lib/brand/brand_tokens.dart').existsSync(), isTrue);
      expect(applied, 1);
    });

    testWidgets('«Collega con l\'agente» drops the brief in the composer', (
      t,
    ) async {
      flutterProject();
      seed();
      final container = await pump(t);
      await run(t);
      await applyIt(t);

      expect(container.read(composerPrefillProvider), isNull);
      await t.tap(find.text('Collega con l\'agente'));
      await t.pump();

      final brief = container.read(composerPrefillProvider)!;
      expect(brief, contains('BrandTokens.light()'));
      expect(brief, contains('lib/brand/brand_tokens.dart'));
      expect(brief, contains('Palestra Pro'));
    });

    testWidgets('a file removed is counted as removed, not as written', (
      t,
    ) async {
      ProjectManifest(
        type: 'site',
        recipe: 'site.static',
        kind: ProjectKind.web,
      ).save(proj);
      // A favicon.svg from an SVG logo the identity no longer has: offered
      // for deletion, unticked, since the Kit applied the icons before.
      File('$proj/public/favicon.svg')
        ..createSync(recursive: true)
        ..writeAsStringSync('<svg xmlns="http://www.w3.org/2000/svg"/>');
      expect(
        service.save(
          proj,
          palestra().copyWith(
            logo: null,
            applied: const {'static.icons': 'stalestal'},
          ),
        ),
        isTrue,
      );
      await pump(t);
      await run(t);
      await t.tap(find.byKey(const ValueKey('kit-check:public/favicon.svg')));
      await t.pump();
      await applyIt(t);

      expect(File('$proj/public/favicon.svg').existsSync(), isFalse);
      expect(find.text('2 file scritti · 1 cancellato'), findsOneWidget);
    });

    testWidgets('a file that could not be written is counted and its reason '
        'is on the line below', (t) async {
      flutterProject();
      seed();
      await pump(
        t,
        overrides: [
          brandApplyWriterProvider.overrideWithValue(
            (root) => _Flaky(root, {'README.md'}),
          ),
        ],
      );
      await run(t);
      await applyIt(t);

      expect(find.text('1 file scritto · 1 non scritto'), findsOneWidget);
      expect(
        find.textContaining('README.md: cartella in sola lettura'),
        findsOneWidget,
      );
    });

    testWidgets('a stale plan is reported with its reason', (t) async {
      flutterProject();
      seed();
      await pump(t);
      await run(t);
      // The README appears while the review is open.
      File('$proj/README.md').writeAsStringSync('appeared\n');
      await applyIt(t);

      expect(find.text('1 file scritto · 1 non scritto'), findsOneWidget);
      expect(find.textContaining('creato dopo la proposta'), findsOneWidget);
      expect(File('$proj/README.md').readAsStringSync(), 'appeared\n');
    });

    testWidgets('nothing written: it says so and offers no agent button', (
      t,
    ) async {
      flutterProject();
      seed();
      await pump(
        t,
        overrides: [
          brandApplyWriterProvider.overrideWithValue(
            (root) =>
                _Flaky(root, {'README.md', 'lib/brand/brand_tokens.dart'}),
          ),
        ],
      );
      await run(t);
      await applyIt(t);

      expect(find.text('Nessun file scritto · 2 non scritti'), findsOneWidget);
      expect(find.text('Collega con l\'agente'), findsNothing);
    });

    testWidgets('an apply that only brings the ledger in line says the ledger '
        'moved', (t) async {
      flutterProject();
      seed();
      await pump(t);
      await run(t);
      await applyIt(t);
      expect(find.text('2 file scritti'), findsOneWidget);
      ScaffoldMessenger.of(
        t.element(find.byType(Scaffold)),
      ).removeCurrentSnackBar();
      await t.pumpAndSettle();

      // The files are what the Kit would write, but the README's entry in
      // the ledger is behind: «Applica» writes nothing and moves the entry.
      final now = service.load(proj)!;
      expect(
        service.save(
          proj,
          now.copyWith(applied: {...now.applied, 'readme': 'deadbeef'}),
        ),
        isTrue,
      );
      await run(t);
      await applyIt(t);

      expect(
        find.text('Nessun file scritto: registro aggiornato'),
        findsOneWidget,
      );
      expect(service.load(proj)!.applied['readme'], isNot('deadbeef'));
      expect(find.text('Collega con l\'agente'), findsNothing);
    });

    testWidgets('a ledger that could not be written is not said to have '
        'moved', (t) async {
      flutterProject();
      seed();
      final refusing = _Refusing();
      await pump(
        t,
        overrides: [projectIdentityServiceProvider.overrideWithValue(refusing)],
      );
      await run(t);
      await applyIt(t);
      ScaffoldMessenger.of(
        t.element(find.byType(Scaffold)),
      ).removeCurrentSnackBar();
      await t.pumpAndSettle();
      final now = service.load(proj)!;
      expect(
        service.save(
          proj,
          now.copyWith(applied: {...now.applied, 'readme': 'deadbeef'}),
        ),
        isTrue,
      );

      refusing.refuse = true;
      await run(t);
      await applyIt(t);

      expect(find.text('Nessun file scritto'), findsOneWidget);
      expect(
        find.textContaining('il registro delle applicazioni non è aggiornato'),
        findsOneWidget,
      );
      expect(service.load(proj)!.applied['readme'], 'deadbeef');
    });

    testWidgets('the brief says what was written and what was not', (t) async {
      flutterProject();
      seed();
      final container = await pump(
        t,
        overrides: [
          brandApplyWriterProvider.overrideWithValue(
            (root) => _Flaky(root, {'README.md'}),
          ),
        ],
      );
      await run(t);
      await applyIt(t);
      await t.tap(find.text('Collega con l\'agente'));
      await t.pump();

      final brief = container.read(composerPrefillProvider)!;
      expect(brief, contains('ha appena scritto: lib/brand/brand_tokens.dart'));
      expect(brief, isNot(contains('ha appena scritto: README.md')));
      expect(
        brief,
        contains('non ha scritto: README.md: cartella in sola lettura'),
      );
    });

    testWidgets('while it plans and reviews the app is busy; after, it is '
        'not', (t) async {
      flutterProject();
      seed();
      final container = await pump(t);
      expect(container.read(brandApplyBusyProvider), isFalse);
      await t.tap(find.text('go'));
      await t.pump();
      expect(container.read(brandApplyBusyProvider), isTrue);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('kit-apply')), findsOneWidget);
      expect(container.read(brandApplyBusyProvider), isTrue);

      await t.tap(find.byKey(const Key('kit-cancel')));
      await t.pumpAndSettle();
      expect(container.read(brandApplyBusyProvider), isFalse);
    });

    testWidgets('Annulla: no snackbar, no brief, nothing told', (t) async {
      flutterProject();
      seed();
      final container = await pump(t);
      await run(t);
      await t.tap(find.byKey(const Key('kit-cancel')));
      await t.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
      expect(container.read(composerPrefillProvider), isNull);
      expect(applied, 0);
      expect(File('$proj/README.md').existsSync(), isFalse);
      expect(told, isEmpty);
    });

    testWidgets('no identity: it says so and opens nothing', (t) async {
      flutterProject();
      await pump(t);
      await run(t);

      expect(find.byKey(const Key('kit-apply')), findsNothing);
      expect(find.textContaining('identità'), findsOneWidget);
      expect(applied, 0);
    });

    testWidgets('a project of an unknown stack gets the README and no '
        'agent button', (t) async {
      seed();
      await pump(t);
      await run(t);
      await applyIt(t);

      expect(find.text('1 file scritto'), findsOneWidget);
      expect(find.text('Collega con l\'agente'), findsNothing);
    });

    testWidgets('one at a time: a second call while the first is open does '
        'nothing', (t) async {
      flutterProject();
      seed();
      late BuildContext host;
      await pump(
        t,
        body: (context) {
          host = context;
          return const SizedBox();
        },
      );
      final first = applyKitToProject(host, projectPath: proj);
      final second = applyKitToProject(host, projectPath: proj);
      await second;
      await t.pumpAndSettle();
      expect(find.text('Applica al progetto'), findsOneWidget);

      await t.tap(find.byKey(const Key('kit-cancel')));
      await t.pumpAndSettle();
      await first;

      // And free again afterwards.
      final third = applyKitToProject(host, projectPath: proj);
      await t.pumpAndSettle();
      expect(find.text('Applica al progetto'), findsOneWidget);
      await t.tap(find.byKey(const Key('kit-cancel')));
      await t.pumpAndSettle();
      await third;
    });
  });

  group('a flow under way is visible on the buttons that start it', () {
    testWidgets('the identity panel\'s button is off and shows a spinner', (
      t,
    ) async {
      seed();
      await pump(
        t,
        overrides: [brandApplyBusyProvider.overrideWith((ref) => true)],
        body: (context) =>
            ProjectIdentityPanel(projectPath: proj, onApply: () => applied++),
      );
      final button = t.widget<OutlinedButton>(
        find.byKey(const Key('identity-apply')),
      );
      expect(button.onPressed, isNull);
      expect(find.byKey(const Key('identity-applying')), findsOneWidget);
    });

    testWidgets('and on when nothing is under way', (t) async {
      seed();
      await pump(
        t,
        body: (context) =>
            ProjectIdentityPanel(projectPath: proj, onApply: () => applied++),
      );
      final button = t.widget<OutlinedButton>(
        find.byKey(const Key('identity-apply')),
      );
      expect(button.onPressed, isNotNull);
      expect(find.byKey(const Key('identity-applying')), findsNothing);
      await t.tap(find.byKey(const Key('identity-apply')));
      expect(applied, 1);
    });

    testWidgets('the Kit card\'s stale row says it is applying and does not '
        'react', (t) async {
      seed(applied: {'readme': 'deadbeef'});
      await pump(
        t,
        overrides: [brandApplyBusyProvider.overrideWith((ref) => true)],
        body: (context) => SingleChildScrollView(
          child: ProjectKitCard(
            projectPath: proj,
            onOpen: (_) {},
            onReapply: () => applied++,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.textContaining('Applicazione in corso'), findsOneWidget);
      expect(find.textContaining('Riapplica'), findsNothing);
      await t.tap(find.byKey(const ValueKey('kit-stale-applying')));
      expect(applied, 0);
    });
  });

  group('the entry points', () {
    testWidgets('«Applica al progetto» in the identity panel opens the '
        'review', (t) async {
      flutterProject();
      seed();
      await pump(
        t,
        body: (context) => ProjectIdentityPanel(
          projectPath: proj,
          onApply: () => applyKitToProject(context, projectPath: proj),
        ),
      );
      await t.tap(find.text('Applica al progetto ▸'));
      await t.pumpAndSettle();
      expect(find.text('Applica al progetto'), findsOneWidget);
      expect(find.byKey(const Key('kit-apply')), findsOneWidget);
    });

    testWidgets('«Riapplica» on the Kit card opens the same review, and the '
        'stale row goes once it is applied', (t) async {
      flutterProject();
      final id = seed();
      seed(applied: {'readme': 'deadbeef'});
      expect(id, isNotNull);
      await pump(
        t,
        body: (context) => SingleChildScrollView(
          child: ProjectKitCard(
            projectPath: proj,
            onOpen: (_) {},
            onReapply: () => applyKitToProject(context, projectPath: proj),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('kit-stale')), findsOneWidget);

      await t.tap(find.byKey(const ValueKey('kit-stale')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('kit-apply')), findsOneWidget);
      await applyIt(t);
      await t.pumpAndSettle();

      expect(find.byKey(const ValueKey('kit-stale')), findsNothing);
    });
  });
}
