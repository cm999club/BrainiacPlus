import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/widgets/project_logo.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_kit_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/project_kit_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

/// Counts the reads the card's provider makes through [KitSources].
class _CountingSources extends KitSources {
  int reads = 0;

  @override
  bool hasDescription(String projectPath) {
    reads++;
    return super.hasDescription(projectPath);
  }

  @override
  bool hasRules(String projectPath) {
    reads++;
    return super.hasRules(projectPath);
  }

  @override
  PlanChecklist? plan(String projectPath) {
    reads++;
    return super.plan(projectPath);
  }

  @override
  ProjectManifest? manifest(String projectPath) {
    reads++;
    return super.manifest(projectPath);
  }

  @override
  ProjectKind kindOf(String projectPath) {
    reads++;
    return super.kindOf(projectPath);
  }
}

/// Counts the reads of `identity.json`.
class _CountingIdentityService extends ProjectIdentityService {
  int loads = 0;

  @override
  ProjectIdentity? load(String projectPath) {
    loads++;
    return super.load(projectPath);
  }
}

/// Counts the `File`s and `Directory`s made while it is installed.
base class _CountingIO extends IOOverrides {
  int files = 0;
  int directories = 0;

  @override
  File createFile(String path) {
    files++;
    return super.createFile(path);
  }

  @override
  Directory createDirectory(String path) {
    directories++;
    return super.createDirectory(path);
  }
}

void main() {
  late Directory dir;
  late List<String> opened;
  late int reapplied;
  late int poppedOut;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('kit_card');
    opened = [];
    reapplied = 0;
    poppedOut = 0;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  ProjectIdentity identity({
    String name = 'Palestra Pro',
    String tagline = 'Iscritti, abbonamenti, tornello',
    String text = '#111827',
    Map<String, String> applied = const {},
  }) => ProjectIdentity.defaults(name: name, primary: BrandColor('#6366F1'))
      .copyWith(
        tagline: tagline,
        secondary: BrandColor('#7C3AED'),
        accent: BrandColor('#FB923C'),
        background: SchemePair(
          light: BrandColor('#FFFFFF'),
          dark: BrandColor('#1E1B4B'),
        ),
        surface: SchemePair(
          light: BrandColor('#F4F4F5'),
          dark: BrandColor('#2A2550'),
        ),
        text: SchemePair(light: BrandColor(text), dark: BrandColor('#F4F4F5')),
        applied: applied,
      );

  void save(ProjectIdentity i) =>
      const ProjectIdentityService().save(dir.path, i);

  void write(String relative, String text) {
    File('${dir.path}/$relative')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
  }

  Future<void> pump(
    WidgetTester tester, {
    List<Override> overrides = const [],
    bool canReapply = true,
    bool canPopOut = false,
    double width = 340,
    double? maxHeight,
    bool collapsed = false,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: overrides,
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: SingleChildScrollView(
                  child: ProjectKitCard(
                    projectPath: dir.path,
                    onOpen: opened.add,
                    onReapply: canReapply ? () => reapplied++ : null,
                    onPopOut: canPopOut ? () => poppedOut++ : null,
                    maxHeight: maxHeight,
                    collapsed: collapsed,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  group('without an identity', () {
    testWidgets('says so, and offers the Identità panel from the same line', (
      tester,
    ) async {
      await pump(tester);
      expect(find.text('KIT'), findsOneWidget);
      final empty = find.byKey(const ValueKey('kit-empty'));
      expect(empty, findsOneWidget);
      expect(
        find.descendant(
          of: empty,
          matching: find.text('Nessuna identità: aprila da Identità'),
        ),
        findsOneWidget,
      );
      // The monogram stands for the project: the first letter of its folder.
      final letter = ProjectLogo.monogram(null, dir.path);
      expect(
        find.descendant(
          of: find.byType(ProjectLogo),
          matching: find.text(letter),
        ),
        findsOneWidget,
      );
      // No palette, no stale row.
      expect(find.byKey(const ValueKey('kit-stale')), findsNothing);
      expect(find.byKey(const ValueKey('kit-swatches')), findsNothing);

      await tester.tap(empty);
      expect(opened, ['identity']);
    });

    testWidgets('still tells what the description, rules and plan are', (
      tester,
    ) async {
      write('.brainiac/description.md', 'Gestionale per palestre');
      await pump(tester);
      expect(find.text('Descrizione ✓'), findsOneWidget);
      expect(find.text('Regole –'), findsOneWidget);
      expect(find.text('Piano –'), findsOneWidget);
    });

    testWidgets('a corrupt identity.json is not «nessuna identità»', (
      tester,
    ) async {
      write('.brainiac/identity.json', '{ nope');
      await pump(tester);
      expect(find.byKey(const ValueKey('kit-empty')), findsNothing);
      final corrupt = find.byKey(const ValueKey('kit-corrupt'));
      expect(corrupt, findsOneWidget);
      expect(
        find.descendant(
          of: corrupt,
          matching: find.text('identity.json illeggibile'),
        ),
        findsOneWidget,
      );
      await tester.tap(corrupt);
      expect(opened, ['identity']);
    });

    testWidgets('an identity.json behind a symbolic link says so, not '
        '«illeggibile» nor «nessuna identità»', (tester) async {
      final elsewhere = Directory.systemTemp.createTempSync('kit_card_away');
      addTearDown(() => elsewhere.deleteSync(recursive: true));
      expect(
        const ProjectIdentityService().save(elsewhere.path, identity()),
        isTrue,
      );
      Directory('${dir.path}/.brainiac').createSync();
      Link(
        '${dir.path}/.brainiac/identity.json',
      ).createSync('${elsewhere.path}/.brainiac/identity.json');
      await pump(tester);
      expect(find.byKey(const ValueKey('kit-empty')), findsNothing);
      final corrupt = find.byKey(const ValueKey('kit-corrupt'));
      expect(
        find.descendant(
          of: corrupt,
          matching: find.text('identity.json: collegamento simbolico'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('illeggibile'), findsNothing);
    });
  });

  group('with an identity', () {
    setUp(() => save(identity()));

    testWidgets('logo, name and tagline', (tester) async {
      await pump(tester);
      expect(find.byKey(const ValueKey('kit-empty')), findsNothing);
      expect(find.text('Palestra Pro'), findsOneWidget);
      expect(find.text('Iscritti, abbonamenti, tornello'), findsOneWidget);
      final logo = tester.widget<ProjectLogo>(find.byType(ProjectLogo));
      expect(logo.size, 40);
      expect(logo.identity?.name, 'Palestra Pro');
    });

    testWidgets('six swatches of 18 px, each with its role and hex', (
      tester,
    ) async {
      await pump(tester);
      final tips = {
        'primary · #6366F1': const Color(0xFF6366F1),
        'secondary · #7C3AED': const Color(0xFF7C3AED),
        'accent · #FB923C': const Color(0xFFFB923C),
        'background.light · #FFFFFF': const Color(0xFFFFFFFF),
        'surface.light · #F4F4F5': const Color(0xFFF4F4F5),
        'text.light · #111827': const Color(0xFF111827),
      };
      for (final MapEntry(key: tip, value: color) in tips.entries) {
        final swatch = findTooltip(tip);
        expect(swatch, findsOneWidget, reason: tip);
        final box = find.descendant(
          of: swatch,
          matching: find.byType(DecoratedBox),
        );
        expect(tester.getSize(box.first), const Size(18, 18), reason: tip);
        final decoration =
            tester.widget<DecoratedBox>(box.first).decoration as BoxDecoration;
        expect(decoration.color, color, reason: tip);
      }
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('kit-swatches')),
          matching: find.byType(Tooltip),
        ),
        // Six swatches and the contrast badge.
        findsNWidgets(7),
      );
    });

    testWidgets('a colour the identity leaves out is an empty swatch, '
        'not a missing one', (tester) async {
      save(identity().copyWith(secondary: null, accent: null));
      await pump(tester);
      expect(findTooltip('secondary · non impostato'), findsOneWidget);
      expect(findTooltip('accent · non impostato'), findsOneWidget);
    });

    testWidgets('the contrast badge grades text on background', (tester) async {
      await pump(tester);
      // #111827 on #FFFFFF is 17.9:1.
      expect(find.text('AAA'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Tooltip &&
              (w.message ?? '').startsWith('Contrasto testo/sfondo 17.'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('«Solo scuro»: the dark swatches, and the dark text on the '
        'dark background graded', (tester) async {
      save(
        identity().copyWith(
          schemes: ColorSchemes.dark,
          // #6B7280 on #1E1B4B is about 3.4:1: a fail; the light pair, the
          // one a light card would grade, is 17.9:1.
          text: SchemePair(
            light: BrandColor('#111827'),
            dark: BrandColor('#6B7280'),
          ),
        ),
      );
      await pump(tester);
      expect(findTooltip('background.dark · #1E1B4B'), findsOneWidget);
      expect(findTooltip('surface.dark · #2A2550'), findsOneWidget);
      expect(findTooltip('text.dark · #6B7280'), findsOneWidget);
      expect(findTooltip('background.light · #FFFFFF'), findsNothing);
      expect(find.text('✗'), findsOneWidget);
      expect(find.text('AAA'), findsNothing);
    });

    testWidgets('AA between 4.5 and 7, ✗ below 4.5', (tester) async {
      save(identity(text: '#767676')); // 4.54:1 on white
      await pump(tester);
      expect(find.text('AA'), findsOneWidget);
      expect(find.text('AAA'), findsNothing);

      save(identity(text: '#CCCCCC')); // 1.6:1
      await pump(tester);
      expect(find.text('✗'), findsOneWidget);
      expect(find.text('AA'), findsNothing);
    });

    testWidgets('chips for the description, the rules and the plan', (
      tester,
    ) async {
      write('.brainiac/description.md', 'Gestionale per palestre');
      const ProjectPlanService().save(
        dir.path,
        PlanChecklist(
          goal: null,
          steps: [
            for (var i = 0; i < 8; i++) PlanStep('passo $i', done: i < 3),
          ],
        ),
      );
      await pump(tester);
      expect(find.text('Descrizione ✓'), findsOneWidget);
      expect(find.text('Regole –'), findsOneWidget);
      expect(find.text('Piano 3/8'), findsOneWidget);
    });

    testWidgets('the run command in monospace with the port, and the kind', (
      tester,
    ) async {
      const ProjectManifest(
        type: 'mobile',
        recipe: 'mobile.flutter',
        kind: ProjectKind.flutter,
        port: 8080,
        run: 'flutter run -d linux',
      ).save(dir.path);
      await pump(tester);
      final run = find.text('flutter run -d linux · :8080');
      expect(run, findsOneWidget);
      expect(tester.widget<Text>(run).style?.fontFamily, 'monospace');
      expect(find.text('FLUTTER'), findsOneWidget);
    });

    testWidgets('a manifest without a port: the command alone; without a '
        'command: the kind says what it is and nothing is invented', (
      tester,
    ) async {
      const ProjectManifest(
        type: 'cli',
        recipe: 'cli.rust',
        kind: ProjectKind.rust,
        run: 'cargo run',
      ).save(dir.path);
      await pump(tester);
      expect(find.text('cargo run'), findsOneWidget);
      expect(find.text('RUST'), findsOneWidget);

      File('${dir.path}/.brainiac/project.json').deleteSync();
      write('Cargo.toml', '[package]\nname = "x"\n');
      await pump(tester);
      expect(find.text('RUST'), findsOneWidget);
      expect(find.textContaining('cargo run'), findsNothing);
      expect(find.text('Nessun comando di avvio salvato'), findsOneWidget);
    });

    testWidgets('the sections come first: identity, stale row, the section '
        'chips, then swatches and the run line', (tester) async {
      save(identity(applied: {'readme': 'deadbeef'}));
      const ProjectManifest(
        type: 'mobile',
        recipe: 'mobile.flutter',
        kind: ProjectKind.flutter,
        port: 8080,
        run: 'flutter run -d linux',
      ).save(dir.path);
      await pump(tester, width: 520);
      double top(Finder f) => tester.getTopLeft(f.first).dy;
      final ys = [
        top(find.text('Palestra Pro')),
        top(find.byKey(const ValueKey('kit-stale'))),
        top(find.byKey(const ValueKey('kit.section.identity'))),
        top(find.byKey(const ValueKey('kit-swatches'))),
        top(find.text('flutter run -d linux · :8080')),
      ];
      expect(ys, orderedEquals([...ys]..sort()));
      // Strictly below each other: the first four rows do not share a line.
      for (var i = 1; i < 4; i++) {
        expect(ys[i], greaterThan(ys[i - 1]), reason: 'row $i');
      }
    });

    testWidgets('four section chips say their state, in order, and open '
        'their own panel; the run line opens the settings', (tester) async {
      await pump(tester);
      final chips = find.byType(ActionChip);
      expect(chips, findsNWidgets(4));
      final labels = [
        for (final c in tester.widgetList<ActionChip>(chips))
          (c.label as Text).data,
      ];
      // One chip per section, its state in the label: no second row of
      // pills naming the same sections again.
      expect(labels, ['Brand', 'Descrizione –', 'Regole –', 'Piano –']);
      for (final label in labels) {
        await tester.tap(find.widgetWithText(ActionChip, label!));
      }
      await tester.tap(find.byKey(const ValueKey('kit.run')));
      expect(opened, ['identity', 'description', 'rules', 'plan', 'settings']);
    });
  });

  group('the stale row', () {
    testWidgets('appears when the ledger holds a fingerprint the identity '
        'no longer has, and «Riapplica» asks to apply again', (tester) async {
      final base = identity();
      save(
        base.copyWith(
          applied: {
            'readme': 'deadbeef',
            'flutter.theme': base.fingerprintFor('flutter.theme'),
          },
        ),
      );
      await pump(tester);
      final row = find.byKey(const ValueKey('kit-stale'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(
          of: row,
          matching: find.text('Identità modificata, non applicata · Riapplica'),
        ),
        findsOneWidget,
      );
      await tester.tap(row);
      expect(reapplied, 1);
    });

    testWidgets('is amber', (tester) async {
      save(identity().copyWith(applied: {'readme': 'deadbeef'}));
      await pump(tester);
      final row = tester.widget<Material>(
        find.byKey(const ValueKey('kit-stale')),
      );
      final side = (row.shape! as RoundedRectangleBorder).side;
      expect(side.color.toARGB32() & 0xFFFFFF, 0xF59E0B);
    });

    testWidgets('is not there when every fingerprint is current, or the '
        'identity was never applied', (tester) async {
      final base = identity();
      save(
        base.copyWith(
          applied: {'flutter.theme': base.fingerprintFor('flutter.theme')},
        ),
      );
      await pump(tester);
      expect(find.byKey(const ValueKey('kit-stale')), findsNothing);

      save(base);
      await pump(tester);
      expect(find.byKey(const ValueKey('kit-stale')), findsNothing);
    });

    testWidgets('says it, but offers no «Riapplica», without an action to '
        'run', (tester) async {
      save(identity().copyWith(applied: {'readme': 'deadbeef'}));
      await pump(tester, canReapply: false);
      final row = find.byKey(const ValueKey('kit-stale'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(
          of: row,
          matching: find.text('Identità modificata, non applicata'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Riapplica'), findsNothing);
    });
  });

  group('while the status is not there', () {
    testWidgets('a skeleton while it loads', (tester) async {
      await pump(
        tester,
        overrides: [
          kitStatusProvider.overrideWith(
            (ref, path) => Completer<KitStatus>().future,
          ),
        ],
      );
      expect(find.byKey(const ValueKey('kit-skeleton')), findsOneWidget);
      expect(find.byKey(const ValueKey('kit-empty')), findsNothing);
      expect(find.text('Descrizione –'), findsNothing);
    });

    testWidgets('an error says «Kit non disponibile»: no claim about the '
        'identity or the files, and the actions still work', (tester) async {
      await pump(
        tester,
        overrides: [
          kitStatusProvider.overrideWith(
            (ref, path) async => throw StateError('disk gone'),
          ),
        ],
      );
      await tester.pump(); // the failed future settles
      final error = find.byKey(const ValueKey('kit-error'));
      expect(error, findsOneWidget);
      expect(
        find.descendant(of: error, matching: find.text('Kit non disponibile')),
        findsOneWidget,
      );
      // Not «nessuna identità»: nobody looked.
      expect(find.byKey(const ValueKey('kit-empty')), findsNothing);
      expect(find.textContaining('Nessuna identità'), findsNothing);
      expect(find.text('Descrizione –'), findsNothing);
      expect(find.text('Regole –'), findsNothing);
      expect(find.text('Piano –'), findsNothing);
      await tester.tap(find.widgetWithText(ActionChip, 'Regole'));
      expect(opened, ['rules']);
    });

    testWidgets('the files are read synchronously: the first frame already '
        'has the status, no skeleton', (tester) async {
      save(identity());
      await pump(tester);
      expect(find.byKey(const ValueKey('kit-skeleton')), findsNothing);
      expect(find.text('Palestra Pro'), findsOneWidget);
    });

    testWidgets('a refresh keeps showing the last status, no flicker', (
      tester,
    ) async {
      save(identity());
      await pump(tester);
      expect(find.text('Palestra Pro'), findsOneWidget);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(ProjectKitCard)),
      );
      c.invalidate(kitStatusProvider(dir.path));
      await tester.pump(); // the rebuild is in flight
      expect(find.byKey(const ValueKey('kit-skeleton')), findsNothing);
      expect(find.text('Palestra Pro'), findsOneWidget);
    });
  });

  group('the disk', () {
    testWidgets('is not touched by build: rebuilding, tapping and scrolling '
        'read nothing more, and a file that changes is not noticed until '
        'someone invalidates', (tester) async {
      save(identity());
      write('.brainiac/description.md', 'Prima');
      final sources = _CountingSources();
      final ids = _CountingIdentityService();
      final tick = ValueNotifier(0);
      addTearDown(tick.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            kitSourcesProvider.overrideWithValue(sources),
            projectIdentityServiceProvider.overrideWithValue(ids),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ValueListenableBuilder<int>(
                  valueListenable: tick,
                  builder: (context, _, _) =>
                      ProjectKitCard(projectPath: dir.path, onOpen: opened.add),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Descrizione ✓'), findsOneWidget);
      expect(sources.reads, 5);
      expect(ids.loads, 1);

      File('${dir.path}/.brainiac/description.md').deleteSync();
      write('.brainiac/rules.md', 'Nuove regole');
      // Not even the dart:io objects are made while it rebuilds, taps and
      // scrolls: the seams above only see the reads that go through them.
      final io = _CountingIO();
      await IOOverrides.runWithIOOverrides(() async {
        for (var i = 0; i < 5; i++) {
          tick.value++;
          await tester.pump();
        }
        await tester.tap(find.byKey(const ValueKey('kit.section.plan')));
        await tester.pump();
        await tester.drag(
          find.byType(SingleChildScrollView).first,
          const Offset(0, -50),
        );
        await tester.pump();
      }, io);
      expect(io.files, 0, reason: 'no File made by a rebuild');
      expect(io.directories, 0, reason: 'no Directory made by a rebuild');
      expect(sources.reads, 5);
      expect(ids.loads, 1);
      expect(find.text('Descrizione ✓'), findsOneWidget);
      expect(find.text('Regole –'), findsOneWidget);

      ProviderScope.containerOf(
        tester.element(find.byType(ProjectKitCard)),
      ).invalidate(kitStatusProvider(dir.path));
      await tester.pump();
      await tester.pump();
      expect(find.text('Descrizione –'), findsOneWidget);
      expect(find.text('Regole ✓'), findsOneWidget);
      expect(sources.reads, 10);
      // The identity is the shared one: the card never asks for it itself.
      expect(ids.loads, 1);
    });

    testWidgets('a save of the Identità panel shows at once, with no '
        'invalidate', (tester) async {
      await pump(tester);
      expect(find.byKey(const ValueKey('kit-empty')), findsOneWidget);
      final c = ProviderScope.containerOf(
        tester.element(find.byType(ProjectKitCard)),
      );
      await c.read(projectIdentityProvider(dir.path).notifier).save(identity());
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('kit-empty')), findsNothing);
      expect(find.text('Palestra Pro'), findsOneWidget);
    });
  });

  group('compact, when the rail has no room', () {
    /// A height no full card fits in.
    const none = 100.0;

    testWidgets('one short row of state, and the actions: no swatches, no '
        'run line, no tagline, no stale row', (tester) async {
      save(identity(applied: {'readme': 'deadbeef'}));
      write('.brainiac/description.md', 'x');
      const ProjectManifest(
        type: 'mobile',
        recipe: 'mobile.flutter',
        kind: ProjectKind.flutter,
        port: 8080,
        run: 'flutter run -d linux',
      ).save(dir.path);
      await pump(tester, maxHeight: none);
      expect(find.byKey(const ValueKey('kit-compact')), findsOneWidget);
      expect(find.text('KIT'), findsOneWidget);
      expect(find.text('Palestra Pro'), findsOneWidget);
      expect(find.text('Descrizione ✓'), findsOneWidget);
      expect(find.text('Regole –'), findsOneWidget);
      expect(find.text('Piano –'), findsOneWidget);
      expect(find.byType(ActionChip), findsNWidgets(4));
      expect(find.byKey(const ValueKey('kit-swatches')), findsNothing);
      expect(find.text('Iscritti, abbonamenti, tornello'), findsNothing);
      expect(find.textContaining('flutter run'), findsNothing);
      expect(find.byKey(const ValueKey('kit-stale')), findsNothing);
      // The logo is the small one.
      expect(tester.widget<ProjectLogo>(find.byType(ProjectLogo)).size, 24);
    });

    testWidgets('is a fraction of the full card', (tester) async {
      save(identity());
      write('.brainiac/description.md', 'x');
      await pump(tester);
      final full = tester.getSize(find.byType(ProjectKitCard)).height;
      await pump(tester, maxHeight: none);
      final compact = tester.getSize(find.byType(ProjectKitCard)).height;
      expect(compact, lessThan(full * 0.6), reason: '$compact of $full');
      expect(compact, lessThanOrEqualTo(135));
    });

    testWidgets('a stale identity is an amber dot with a tooltip, not a '
        'row', (tester) async {
      save(identity(applied: {'readme': 'deadbeef'}));
      await pump(tester, maxHeight: none);
      final dot = find.byKey(const ValueKey('kit-stale-dot'));
      expect(dot, findsOneWidget);
      expect(
        find.ancestor(
          of: dot,
          matching: find.byWidgetPredicate(
            (w) =>
                w is Tooltip &&
                (w.message ?? '').startsWith(
                  'Identità modificata, non applicata',
                ),
          ),
        ),
        findsOneWidget,
      );
      final box = tester.widget<DecoratedBox>(dot).decoration as BoxDecoration;
      expect(box.color!.toARGB32() & 0xFFFFFF, 0xF59E0B);
      expect(box.shape, BoxShape.circle);
    });

    testWidgets('no dot while every fingerprint is current', (tester) async {
      final base = identity();
      save(
        base.copyWith(
          applied: {'flutter.theme': base.fingerprintFor('flutter.theme')},
        ),
      );
      await pump(tester, maxHeight: none);
      expect(find.byKey(const ValueKey('kit-compact')), findsOneWidget);
      expect(find.byKey(const ValueKey('kit-stale-dot')), findsNothing);
    });

    testWidgets('the dot asks to apply again, when there is something to '
        'apply with', (tester) async {
      save(identity(applied: {'readme': 'deadbeef'}));
      await pump(tester, maxHeight: none);
      await tester.tap(find.byKey(const ValueKey('kit-stale-dot')));
      expect(reapplied, 1);

      await pump(tester, maxHeight: none, canReapply: false);
      expect(find.byKey(const ValueKey('kit-stale-dot')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kit-stale-dot')));
      expect(reapplied, 1);
    });

    testWidgets('the four sections scroll sideways in a narrow rail and every '
        'one still opens its panel', (tester) async {
      save(identity());
      await pump(tester, maxHeight: none, width: 240);
      expect(tester.takeException(), isNull);
      final row = find.byWidgetPredicate(
        (w) =>
            w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
      );
      expect(row, findsWidgets);
      for (final (id, label) in kitPanels) {
        final chip = find.byKey(ValueKey('kit.section.$id'));
        await tester.ensureVisible(chip);
        await tester.pump();
        await tester.tap(chip);
        expect(opened.last, id, reason: label);
      }
      expect(opened, [for (final (id, _) in kitPanels) id]);
    });

    testWidgets('without an identity it says so in one word and opens the '
        'panel', (tester) async {
      await pump(tester, maxHeight: none);
      expect(find.byKey(const ValueKey('kit-compact')), findsOneWidget);
      final empty = find.byKey(const ValueKey('kit-empty'));
      expect(empty, findsOneWidget);
      expect(
        find.descendant(of: empty, matching: find.text('Nessuna identità')),
        findsOneWidget,
      );
      await tester.tap(empty);
      expect(opened, ['identity']);
    });

    testWidgets('a corrupt identity.json is still said, and an error too', (
      tester,
    ) async {
      write('.brainiac/identity.json', '{ nope');
      await pump(tester, maxHeight: none);
      expect(find.byKey(const ValueKey('kit-corrupt')), findsOneWidget);
      expect(find.byKey(const ValueKey('kit-empty')), findsNothing);

      await pump(
        tester,
        maxHeight: none,
        overrides: [
          kitStatusProvider.overrideWith(
            (ref, path) async => throw StateError('disk gone'),
          ),
        ],
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('kit-error')), findsOneWidget);
      expect(find.byType(ActionChip), findsNWidgets(4));
    });

    testWidgets('a long name ellipsizes, and the pills still fit a 260 px '
        'column', (tester) async {
      save(
        identity(
          name: 'Un nome davvero molto lungo per la palestra di quartiere',
          applied: {'readme': 'deadbeef'},
        ),
      );
      write('.brainiac/description.md', 'x');
      await pump(tester, maxHeight: none, width: 260, canPopOut: true);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('kit-stale-dot')), findsOneWidget);
    });

    testWidgets('the pop-out stays', (tester) async {
      await pump(tester, maxHeight: none, canPopOut: true);
      await tester.tap(findTooltip('Fai fluttuare il Kit'));
      expect(poppedOut, 1);
    });
  });

  group('collapsed, when the rail is shorter still', () {
    testWidgets('the title row alone: the stale dot asks to apply again, and '
        'the pop-out stays', (tester) async {
      save(identity(applied: {'readme': 'deadbeef'}));
      await pump(tester, maxHeight: 0, collapsed: true, canPopOut: true);
      expect(find.byKey(const ValueKey('kit-collapsed')), findsOneWidget);
      expect(find.text('KIT'), findsOneWidget);
      expect(find.byKey(const ValueKey('kit-compact')), findsNothing);
      expect(find.byType(ActionChip), findsNothing);
      expect(find.byType(ProjectLogo), findsNothing);
      expect(
        tester.getSize(find.byType(ProjectKitCard)).height,
        lessThanOrEqualTo(48),
      );

      await tester.tap(find.byKey(const ValueKey('kit-stale-dot')));
      expect(reapplied, 1);
      await tester.tap(findTooltip('Fai fluttuare il Kit'));
      expect(poppedOut, 1);
    });

    testWidgets('no dot while every fingerprint is current', (tester) async {
      save(identity());
      await pump(tester, maxHeight: 0, collapsed: true);
      expect(find.byKey(const ValueKey('kit-collapsed')), findsOneWidget);
      expect(find.byKey(const ValueKey('kit-stale-dot')), findsNothing);
    });

    test('a rail under 330 px collapses the card, when the map and git are '
        'below it', () {
      expect(KitCardLayout.collapses(329, panelsBelow: true), isTrue);
      expect(KitCardLayout.collapses(330, panelsBelow: true), isFalse);
      // Alone in the rail, the card has all of it.
      expect(KitCardLayout.collapses(200, panelsBelow: false), isFalse);
    });
  });

  group('compact or full', () {
    /// The status the card reads for [i] and [manifest].
    KitStatus statusOf(
      ProjectIdentity? i, {
      bool hasDescription = false,
      String? run,
      int? port,
      ProjectKind kind = ProjectKind.unknown,
    }) => KitStatus(
      identity: i,
      hasDescription: hasDescription,
      runCommand: run,
      port: port,
      kind: kind,
      staleGenerators: i == null ? const [] : staleGeneratorsOf(i),
    );

    testWidgets('full while the room holds it, compact the moment it does '
        'not', (tester) async {
      final base = identity();
      save(base);
      const width = 340.0;
      final fits = KitCardLayout.fullHeight(
        cardWidth: width,
        status: statusOf(base),
      );
      await pump(tester, width: width, maxHeight: fits);
      expect(find.byKey(const ValueKey('kit-compact')), findsNothing);
      expect(find.byKey(const ValueKey('kit-swatches')), findsOneWidget);

      await pump(tester, width: width, maxHeight: fits - 1);
      expect(find.byKey(const ValueKey('kit-compact')), findsOneWidget);
      expect(find.byKey(const ValueKey('kit-swatches')), findsNothing);
    });

    testWidgets('a stale row makes the full card taller, so it goes compact '
        'sooner', (tester) async {
      final base = identity();
      save(base);
      final room = KitCardLayout.fullHeight(
        cardWidth: 520,
        status: statusOf(base),
      );
      await pump(tester, width: 520, maxHeight: room);
      expect(find.byKey(const ValueKey('kit-compact')), findsNothing);

      save(base.copyWith(applied: {'readme': 'deadbeef'}));
      await pump(tester, width: 520, maxHeight: room);
      expect(find.byKey(const ValueKey('kit-compact')), findsOneWidget);
    });

    testWidgets('large text makes the full card taller, so it goes compact '
        'sooner', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final base = identity();
      save(base);
      const width = 340.0;
      // What the full card takes with the text at its normal size.
      final room = KitCardLayout.fullHeight(
        cardWidth: width,
        status: statusOf(base),
      );
      await pump(tester, width: width, maxHeight: room);
      expect(find.byKey(const ValueKey('kit-compact')), findsOneWidget);
    });

    testWidgets('no limit means full', (tester) async {
      save(identity());
      await pump(tester);
      expect(find.byKey(const ValueKey('kit-compact')), findsNothing);
    });

    // The rail decides before anything is laid out, from this count. It must
    // never be under what the card really takes — or the map and git are
    // starved again — and not so far over that the full card never shows.
    // The test font is one em per character, the widest there is, so what
    // the count promises holds for every font.
    group('the count is an upper bound of the real height', () {
      final cases = <String, KitStatus Function(ProjectIdentity base)>{
        // A folder with no toolchain marker reads as «generico».
        'identity, nothing else': (b) => statusOf(b, kind: ProjectKind.generic),
        'stale, a described project that runs': (b) => statusOf(
          b.copyWith(applied: {'readme': 'deadbeef'}),
          hasDescription: true,
          run: 'flutter run -d linux',
          port: 8080,
          kind: ProjectKind.flutter,
        ),
        'a long run command': (b) => statusOf(
          b,
          run: 'flutter run -d linux --dart-define=ENV=production --verbose',
          port: 8080,
          kind: ProjectKind.flutter,
        ),
      };
      for (final MapEntry(key: name, value: make) in cases.entries) {
        for (final width in [260.0, 340.0, 420.0, 520.0, 700.0]) {
          testWidgets('$name, $width px wide', (tester) async {
            final base = identity();
            final status = make(base);
            save(status.identity!);
            if (status.hasDescription) write('.brainiac/description.md', 'x');
            if (status.runCommand != null) {
              ProjectManifest(
                type: 'mobile',
                recipe: 'mobile.flutter',
                kind: status.kind,
                port: status.port,
                run: status.runCommand,
              ).save(dir.path);
            }
            await pump(tester, width: width);
            final real = tester.getSize(find.byType(ProjectKitCard)).height;
            final counted = KitCardLayout.fullHeight(
              cardWidth: width,
              status: status,
            );
            expect(counted, greaterThanOrEqualTo(real), reason: 'under-counts');
            expect(counted, lessThanOrEqualTo(real * 1.2 + 10), reason: 'over');
          });
        }
      }

      // Large text: the count follows the scale, and still bounds the card.
      for (final MapEntry(key: name, value: make) in cases.entries) {
        for (final width in [260.0, 340.0, 520.0]) {
          testWidgets('$name, $width px wide, text at 1.3', (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = 1.3;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            final base = identity();
            final status = make(base);
            save(status.identity!);
            if (status.hasDescription) write('.brainiac/description.md', 'x');
            if (status.runCommand != null) {
              ProjectManifest(
                type: 'mobile',
                recipe: 'mobile.flutter',
                kind: status.kind,
                port: status.port,
                run: status.runCommand,
              ).save(dir.path);
            }
            await pump(tester, width: width);
            final real = tester.getSize(find.byType(ProjectKitCard)).height;
            final counted = KitCardLayout.fullHeight(
              cardWidth: width,
              status: status,
              textScaler: const TextScaler.linear(1.3),
            );
            expect(counted, greaterThanOrEqualTo(real), reason: 'under-counts');
            expect(counted, lessThanOrEqualTo(real * 1.2 + 10), reason: 'over');
          });
        }
      }

      for (final width in [260.0, 340.0, 520.0]) {
        testWidgets('no identity, $width px wide', (tester) async {
          await pump(tester, width: width);
          final real = tester.getSize(find.byType(ProjectKitCard)).height;
          final counted = KitCardLayout.fullHeight(
            cardWidth: width,
            status: statusOf(null),
          );
          expect(counted, greaterThanOrEqualTo(real), reason: 'under-counts');
          expect(counted, lessThanOrEqualTo(real * 1.2 + 10), reason: 'over');
        });
      }
    });

    test('it grows with what the card shows and shrinks with the width it '
        'has', () {
      final base = identity();
      double h(double w, KitStatus? st) =>
          KitCardLayout.fullHeight(cardWidth: w, status: st);
      final plain = statusOf(base);
      final stale = statusOf(base.copyWith(applied: {'x': 'y'}));
      expect(h(520, stale), greaterThan(h(520, plain)));
      expect(h(300, plain), greaterThan(h(520, plain)));
      expect(h(520, statusOf(null)), lessThanOrEqualTo(h(520, plain)));
      expect(h(520, null), lessThan(h(520, plain)), reason: 'no files read');
    });

    test('the room is what the rail leaves once the map and git keep 120 '
        'px each and a gap', () {
      expect(KitCardLayout.fullRoom(700, panelsBelow: true), 700 - 120 * 2 - 8);
      expect(KitCardLayout.fullRoom(380, panelsBelow: true), 132);
      // Below 380 px a rail has no room for a full card at all.
      expect(KitCardLayout.fullRoom(379, panelsBelow: true), 0);
      expect(KitCardLayout.fullRoom(300, panelsBelow: true), 0);
      // With nothing below, the whole rail.
      expect(KitCardLayout.fullRoom(300, panelsBelow: false), 300);
    });
  });

  group('the frame', () {
    testWidgets('the pop-out is offered when the host can float the card', (
      tester,
    ) async {
      await pump(tester);
      expect(findTooltip('Fai fluttuare il Kit'), findsNothing);

      await pump(tester, canPopOut: true);
      await tester.tap(findTooltip('Fai fluttuare il Kit'));
      expect(poppedOut, 1);
    });

    testWidgets('the content alone, for a floating window, has no frame', (
      tester,
    ) async {
      save(identity());
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: ProjectKitContent(
                projectPath: dir.path,
                onOpen: opened.add,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('KIT'), findsNothing);
      expect(find.text('Palestra Pro'), findsOneWidget);
      expect(find.byType(ActionChip), findsNWidgets(4));
    });

    testWidgets('everything at once fits a 260 px column without overflow', (
      tester,
    ) async {
      final base = identity(
        name: 'Un nome davvero molto lungo per la palestra',
      );
      save(base.copyWith(applied: {'readme': 'deadbeef'}));
      write('.brainiac/description.md', 'x');
      const ProjectManifest(
        type: 'mobile',
        recipe: 'mobile.flutter',
        kind: ProjectKind.flutter,
        port: 8080,
        run: 'flutter run -d linux --dart-define=ENV=production --verbose',
      ).save(dir.path);
      await pump(tester, width: 260, canPopOut: true);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('kit-stale')), findsOneWidget);
    });
  });
}
