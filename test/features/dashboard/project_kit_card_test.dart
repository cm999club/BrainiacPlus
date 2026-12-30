import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/widgets/project_logo.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_research_link.dart';
import 'package:brainiac_plus/features/connections/google/google_parts.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_kit_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/kit/kit_lens.dart';
import 'package:brainiac_plus/features/dashboard/widgets/project_kit_card.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

/// Counts the reads the card's provider makes through [KitSources].
class _CountingSources extends KitSources {
  int reads = 0;

  @override
  String description(String projectPath) {
    reads++;
    return super.description(projectPath);
  }

  @override
  List<String> rules(String projectPath) {
    reads++;
    return super.rules(projectPath);
  }

  @override
  List<String> skills(String projectPath) {
    reads++;
    return super.skills(projectPath);
  }

  @override
  List<String> notes(String projectPath) {
    reads++;
    return super.notes(projectPath);
  }

  @override
  List<String> agents(String projectPath) {
    reads++;
    return super.agents(projectPath);
  }

  @override
  List<String> sources(String projectPath) {
    reads++;
    return super.sources(projectPath);
  }

  @override
  List<String> envNames(String projectPath) {
    reads++;
    return super.envNames(projectPath);
  }

  @override
  KitDatabase? database(String projectPath) {
    reads++;
    return super.database(projectPath);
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
  late List<(String, Offset?)> taken;
  late List<String> back;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('kit_card');
    opened = [];
    reapplied = 0;
    poppedOut = 0;
    taken = [];
    back = [];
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
    double width = 420,
    double? maxHeight,
    bool collapsed = false,
    Set<String> detached = const {},
    Set<String> windows = const {},
    bool canDetach = true,
    Locale locale = const Locale('it'),
    double textScale = 1,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: overrides,
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              // A rail: the card has the height it wants.
              child: SingleChildScrollView(
                child: SizedBox(
                  width: width,
                  child: ProjectKitCard(
                    projectPath: dir.path,
                    onOpen: opened.add,
                    onReapply: canReapply ? () => reapplied++ : null,
                    onPopOut: canPopOut ? () => poppedOut++ : null,
                    detached: detached,
                    windows: windows,
                    onDetach: canDetach
                        ? (id, {at}) => taken.add((id, at))
                        : null,
                    onReattach: back.add,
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
    await tester.pump();
  }

  Finder tab(String id) => find.byKey(ValueKey('kit.section.$id'));
  Finder groupTab(String id) => find.byKey(ValueKey('kit.group.$id'));
  final primary = find.byKey(const ValueKey('kit.primary'));

  Future<void> tap(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pump();
  }

  /// The tabs on show, left to right.
  List<String> tabs(WidgetTester tester) => [
    for (final e
        in find
            .byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith('kit.section.'),
            )
            .evaluate())
      (e.widget.key! as ValueKey<String>).value.substring(12),
  ];

  group('the tabs', () {
    testWidgets('three groups; the project first, without its name', (
      tester,
    ) async {
      save(identity());
      await pump(tester);
      expect(tabs(tester), ['identity', 'description', 'plan', 'settings']);
      // The page says the name and the tagline already.
      expect(find.text('Palestra Pro'), findsNothing);
      expect(find.text('Iscritti, abbonamenti, tornello'), findsNothing);

      await tap(tester, groupTab('agent'));
      expect(tabs(tester), [
        'rules',
        'skills',
        'memory',
        'subagents',
        'sources',
      ]);
    });

    testWidgets('the bar is at the centre of the panel', (tester) async {
      await pump(tester, width: 900);
      final card = tester.getRect(find.byType(ProjectKitCard));
      final all = tester
          .getRect(tab('identity'))
          .expandToInclude(tester.getRect(tab('settings')));
      expect(all.center.dx, moreOrLessEquals(card.center.dx, epsilon: 1));
    });

    testWidgets('the services are the ones in use; the others are behind '
        '«Aggiungi»', (tester) async {
      await pump(tester);
      await tap(tester, groupTab('services'));
      expect(tabs(tester), ['add']);
      expect(find.byKey(const ValueKey('kit.add.database')), findsOneWidget);
      expect(find.byKey(const ValueKey('kit.add.env')), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('kit.add.env')));
      expect(opened, ['env']);

      write('.env', 'STRIPE_KEY=not-to-be-seen');
      write('supabase/config.toml', 'project_id = "x"');
      await pump(tester);
      await tap(tester, groupTab('services'));
      expect(tabs(tester), ['database', 'env', 'add']);
      expect(find.byKey(const ValueKey('kit.add.env')), findsNothing);
      // The names of the variables, never a value.
      await tap(tester, tab('env'));
      expect(find.text('STRIPE_KEY'), findsOneWidget);
      expect(find.textContaining('not-to-be-seen'), findsNothing);
    });

    testWidgets('a project of files has nothing to start', (tester) async {
      const ProjectManifest(
        type: 'creative',
        recipe: 'creative.empty',
        kind: ProjectKind.generic,
      ).save(dir.path);
      await pump(tester);
      expect(tabs(tester), ['identity', 'description', 'plan']);
    });

    testWidgets('a tab says what it holds; its button, or a second tap, '
        'opens it', (tester) async {
      write('.brainiac/description.md', 'Un gestionale');
      write('.brainiac/plan.md', '- [x] Uno\n- [ ] Due\n- [ ] Tre\n');
      await pump(tester);
      expect(find.text('Due'), findsOneWidget, reason: 'it opens on the plan');
      expect(find.textContaining('1 di 3 fatti'), findsOneWidget);

      await tap(tester, tab('description'));
      expect(find.text('Un gestionale'), findsOneWidget);
      expect(opened, isEmpty, reason: 'the first tap only chooses');
      await tap(tester, primary);
      expect(opened, ['description']);
      await tap(tester, tab('description'));
      expect(opened, ['description', 'description']);
    });

    testWidgets('it opens on what the agent misses most', (tester) async {
      await pump(tester);
      expect(find.textContaining('Da scrivere'), findsOneWidget);
      await tap(tester, primary);
      expect(opened, ['description']);
    });

    testWidgets('every section has its icon, its words and a button that '
        'opens it', (tester) async {
      await pump(tester);
      for (final (where, id) in [
        ('project', 'identity'),
        ('project', 'plan'),
        ('project', 'settings'),
        ('agent', 'rules'),
        ('agent', 'skills'),
        ('agent', 'memory'),
        ('agent', 'subagents'),
        ('agent', 'sources'),
      ]) {
        await tap(tester, groupTab(where));
        await tap(tester, tab(id));
        opened.clear();
        expect(find.text(italianL10n.kitWhat(id)), findsOneWidget, reason: id);
        await tap(tester, primary);
        expect(opened, [id]);
      }
    });

    testWidgets('the sources are Gemini Notebook, with its own icon: no tick '
        'before a notebook is linked, the pages all the same', (tester) async {
      write(
        '.brainiac/sources.json',
        '[{"id":"a","url":"https://a.example.org",'
            '"title":"Orari","provider":"manual","excerpt":"","usedBy":[],'
            '"addedAt":"2026-12-30T00:00:00.000Z"}]',
      );
      await pump(tester, width: 600);
      await tap(tester, groupTab('agent'));
      await tap(tester, tab('sources'));
      Finder inTab(Finder f) =>
          find.descendant(of: tab('sources'), matching: f);
      expect(inTab(find.byType(GoogleArt)), findsOneWidget);
      expect(inTab(find.text('Gemini Notebook')), findsOneWidget);
      expect(inTab(find.byIcon(AppIcons.check)), findsNothing);
      expect(find.text('Orari'), findsOneWidget);
      expect(find.textContaining('Da collegare · 1 pagina'), findsOneWidget);
      expect(
        find.descendant(of: primary, matching: find.text('Collega')),
        findsOneWidget,
      );

      const ProjectResearchLinkService().save(
        dir.path,
        const ResearchLink(notebookId: 'nb-a', notebookTitle: 'Corsi'),
      );
      ProviderScope.containerOf(
        tester.element(find.byType(ProjectKitCard)),
      ).invalidate(kitStatusProvider(dir.path));
      await tester.pump();
      await tester.pump();
      expect(inTab(find.byIcon(AppIcons.check)), findsOneWidget);
      expect(find.text('Corsi'), findsOneWidget);
      expect(find.textContaining('Collegato · 1 pagina'), findsOneWidget);
    });

    testWidgets('a narrow Kit writes «Notebook» on the tab and says it whole '
        'to a screen reader', (tester) async {
      await pump(tester, width: 340);
      await tap(tester, groupTab('agent'));
      expect(
        find.descendant(of: tab('sources'), matching: find.text('Notebook')),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp('^Gemini Notebook: ')),
        findsOneWidget,
      );
    });

    testWidgets('a group comes back on the tab it was left on', (tester) async {
      await pump(tester);
      await tap(tester, groupTab('agent'));
      await tap(tester, tab('memory'));
      await tap(tester, groupTab('project'));
      await tap(tester, groupTab('agent'));
      expect(find.text(italianL10n.kitWhat('memory')), findsOneWidget);
    });

    testWidgets('the arrows move the lens and Enter opens', (tester) async {
      await pump(tester);
      await tap(tester, tab('identity'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text(italianL10n.kitWhat('plan')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(opened, ['plan']);
      // Past the ends it goes round.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.byKey(const ValueKey('kit-empty')), findsOneWidget);
    });

    testWidgets('a screen reader hears the name, the state and which is '
        'chosen', (tester) async {
      final handle = tester.ensureSemantics();
      write('.brainiac/plan.md', '- [x] Uno\n- [ ] Due\n');
      write('.brainiac/description.md', 'x');
      await pump(tester);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Piano: 1 di 2 fatti')),
        isSemantics(isButton: true, isSelected: true, hasTapAction: true),
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('Brand: Da creare')),
        isSemantics(isButton: true, isSelected: false, hasTapAction: true),
      );
      handle.dispose();
    });
  });

  group('the brand', () {
    testWidgets('logo, six colours and the contrast', (tester) async {
      save(identity());
      await pump(tester);
      await tap(tester, tab('identity'));
      expect(find.byType(ProjectLogo), findsOneWidget);
      expect(findTooltip('primary · #6366F1'), findsOneWidget);
      expect(findTooltip('text.light · #111827'), findsOneWidget);
      expect(find.text('AAA'), findsOneWidget);
    });

    testWidgets('changed and not applied: it comes first, and its button '
        'applies it again', (tester) async {
      save(identity(applied: {'readme': 'deadbeef'}));
      await pump(tester);
      expect(find.textContaining('Da riapplicare'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('kit-stale')));
      expect(reapplied, 1);
      expect(opened, isEmpty);
      await tap(tester, find.byKey(const ValueKey('kit.open')));
      expect(opened, ['identity']);
    });

    testWidgets('with nothing to apply it with, the button opens it', (
      tester,
    ) async {
      save(identity(applied: {'readme': 'deadbeef'}));
      await pump(tester, canReapply: false);
      expect(find.byKey(const ValueKey('kit-stale')), findsNothing);
      await tap(tester, primary);
      expect(opened, ['identity']);
    });

    testWidgets('a file that does not read is not «da creare»', (tester) async {
      write('.brainiac/identity.json', '{ nope');
      await pump(tester);
      expect(find.byKey(const ValueKey('kit-corrupt')), findsOneWidget);
      expect(find.textContaining('File illeggibile'), findsOneWidget);
      await tap(tester, primary);
      expect(opened, ['identity']);
    });

    testWidgets('a link says it is one', (tester) async {
      write('elsewhere.json', '{}');
      Directory('${dir.path}/.brainiac').createSync();
      Link(
        '${dir.path}/.brainiac/identity.json',
      ).createSync('${dir.path}/elsewhere.json');
      await pump(tester);
      expect(find.textContaining('collegamento simbolico'), findsOneWidget);
    }, skip: Platform.isWindows);
  });

  group('detaching', () {
    testWidgets('«Stacca» takes out the section on show', (tester) async {
      await pump(tester);
      await tap(tester, tab('plan'));
      await tap(tester, find.byKey(const ValueKey('kit.detach')));
      expect(taken, [('plan', null)]);
    });

    testWidgets('a tab dragged out goes where it is let go; back over the '
        'Kit it stays', (tester) async {
      await pump(tester);
      final from = tester.getCenter(tab('plan'));
      Future<void> drag(Offset to) async {
        final g = await tester.startGesture(from);
        await g.moveTo(from + const Offset(0, 30));
        await g.moveTo(to);
        await tester.pump();
        await g.up();
        await tester.pump();
      }

      await drag(from + const Offset(20, 40));
      expect(taken, isEmpty);
      await drag(const Offset(600, 450));
      expect(taken, [('plan', const Offset(600, 450))]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a detached section says where it is and comes back', (
      tester,
    ) async {
      await pump(tester, detached: {'plan'}, windows: {'plan'});
      await tap(tester, tab('plan'));
      expect(find.text(italianL10n.kitInWindow), findsOneWidget);
      expect(find.byKey(const ValueKey('kit.detach')), findsNothing);
      await tap(tester, find.byKey(const ValueKey('kit.front')));
      expect(opened, ['plan']);
      await tap(tester, find.text('Riaggancia'));
      expect(back, ['plan']);

      // On the page as a tile there is nothing to bring forward.
      await pump(tester, detached: {'plan'});
      await tap(tester, tab('plan'));
      expect(find.text(italianL10n.kitInTile), findsOneWidget);
      expect(find.byKey(const ValueKey('kit.front')), findsNothing);
    });

    testWidgets('no «Stacca» where nothing can be detached', (tester) async {
      await pump(tester, canDetach: false);
      expect(find.byKey(const ValueKey('kit.detach')), findsNothing);
      expect(find.byType(Draggable<String>), findsNothing);
    });
  });

  group('while the status is not there', () {
    testWidgets('it says it is reading', (tester) async {
      await pump(
        tester,
        overrides: [
          kitStatusProvider.overrideWith(
            (ref, path) => Completer<KitStatus>().future,
          ),
        ],
      );
      expect(find.byKey(const ValueKey('kit-skeleton')), findsOneWidget);
      expect(primary, findsNothing);
    });

    testWidgets('an error claims nothing, and the sections still open', (
      tester,
    ) async {
      await pump(
        tester,
        overrides: [
          kitStatusProvider.overrideWith(
            (ref, path) async => throw StateError('disk gone'),
          ),
        ],
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('kit-error')), findsOneWidget);
      expect(find.textContaining('Da scrivere'), findsNothing);
      await tap(tester, tab('description'));
      await tap(tester, primary);
      expect(opened, ['description']);
    });

    testWidgets('a refresh keeps the last status on show', (tester) async {
      write('.brainiac/plan.md', '- [ ] Uno\n');
      write('.brainiac/description.md', 'x');
      await pump(tester);
      ProviderScope.containerOf(
        tester.element(find.byType(ProjectKitCard)),
      ).invalidate(kitStatusProvider(dir.path));
      await tester.pump();
      expect(find.byKey(const ValueKey('kit-skeleton')), findsNothing);
      expect(find.text('Uno'), findsOneWidget);
    });
  });

  testWidgets('the disk is read once: not by a rebuild, a tap or a change of '
      'group', (tester) async {
    write('.brainiac/description.md', 'Prima');
    final sources = _CountingSources();
    final ids = _CountingIdentityService();
    await pump(
      tester,
      overrides: [
        kitSourcesProvider.overrideWithValue(sources),
        projectIdentityServiceProvider.overrideWithValue(ids),
      ],
    );
    expect(sources.reads, 11);
    expect(ids.loads, 1);
    final io = _CountingIO();
    await IOOverrides.runWithIOOverrides(() async {
      await tap(tester, tab('description'));
      await tap(tester, groupTab('agent'));
      await tap(tester, tab('memory'));
      await tap(tester, groupTab('services'));
    }, io);
    expect(io.files, 0);
    expect(io.directories, 0);
    expect(sources.reads, 11);

    ProviderScope.containerOf(
      tester.element(find.byType(ProjectKitCard)),
    ).invalidate(kitStatusProvider(dir.path));
    await tester.pump();
    await tester.pump();
    expect(sources.reads, 22);
    expect(ids.loads, 1, reason: 'the identity is the shared one');
  });

  group('the room it has', () {
    double cardHeight(WidgetTester tester) =>
        tester.getSize(find.byType(ProjectKitCard)).height;

    // The rail decides before anything is laid out, from this count.
    for (final width in [260.0, 340.0, 420.0, 700.0]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('$width px, text at $scale: as tall as counted', (
          tester,
        ) async {
          save(identity(applied: {'readme': 'deadbeef'}));
          await pump(tester, width: width, textScale: scale, canPopOut: true);
          final counted = KitCardLayout.fullHeight(
            cardWidth: width,
            textScaler: TextScaler.linear(scale),
          );
          final real = cardHeight(tester);
          expect(counted, greaterThanOrEqualTo(real));
          expect(counted, lessThanOrEqualTo(real + 8));
          expect(tester.takeException(), isNull);
        });
      }
    }

    for (final locale in AppLocalizations.supportedLocales) {
      testWidgets('nothing overflows at 260 px in $locale', (tester) async {
        write('.env', 'A_VERY_LONG_NAME_FOR_A_VARIABLE_OF_THE_PROJECT=1');
        await pump(tester, width: 260, locale: locale, textScale: 1.3);
        for (final g in ['project', 'agent', 'services']) {
          await tap(tester, groupTab(g));
          for (final id in tabs(tester)) {
            await tap(tester, tab(id));
            expect(tester.takeException(), isNull, reason: '$g $id');
          }
        }
      });
    }

    testWidgets('low: the bar alone, where a tap opens at once', (
      tester,
    ) async {
      save(identity(applied: {'readme': 'deadbeef'}));
      await pump(tester);
      final full = cardHeight(tester);
      await pump(tester, maxHeight: full - 20);
      expect(cardHeight(tester), lessThan(full * 0.65));
      expect(primary, findsNothing);
      await tap(tester, tab('plan'));
      expect(opened, ['plan']);
      // What the sheet would have offered is an icon beside the groups.
      await tap(tester, find.byKey(const ValueKey('kit-stale')));
      expect(reapplied, 1);
      save(identity());
      await pump(tester, maxHeight: full - 20);
      await tap(tester, tab('plan'));
      await tap(tester, find.byKey(const ValueKey('kit.detach')));
      expect(taken, [('plan', null)]);
      await tap(tester, groupTab('services'));
      await tester.tap(tab('add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Database').last);
      await tester.pumpAndSettle();
      expect(opened.last, 'database');
    });

    testWidgets('lower still: the title row, with the dot and the pop-out', (
      tester,
    ) async {
      save(identity(applied: {'readme': 'deadbeef'}));
      await pump(tester, maxHeight: 0, collapsed: true, canPopOut: true);
      expect(find.byKey(const ValueKey('kit-collapsed')), findsOneWidget);
      expect(find.byType(KitLens), findsNothing);
      expect(cardHeight(tester), lessThanOrEqualTo(48));
      await tap(tester, find.byKey(const ValueKey('kit-stale-dot')));
      expect(reapplied, 1);
      await tap(tester, findTooltip('Fai fluttuare il Kit'));
      expect(poppedOut, 1);
    });

    test('the rail: what it gives, and when the card gives way', () {
      expect(KitCardLayout.fullRoom(700, panelsBelow: true), 700 - 120 * 2 - 8);
      expect(KitCardLayout.fullRoom(379, panelsBelow: true), 0);
      expect(KitCardLayout.fullRoom(300, panelsBelow: false), 300);
      expect(KitCardLayout.collapses(329, panelsBelow: true), isTrue);
      expect(KitCardLayout.collapses(330, panelsBelow: true), isFalse);
      expect(KitCardLayout.collapses(200, panelsBelow: false), isFalse);
    });
  });
}
