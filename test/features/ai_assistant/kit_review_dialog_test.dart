import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/services/brand_apply/brand_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/flutter_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/project_file_writer.dart';
import 'package:brainiac_plus/core/services/brand_apply/readme_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/web_generators.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/kit_review_dialog.dart';
import 'package:brainiac_plus/features/dashboard/providers/brand_apply_provider.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../core/services/brand_apply/brand_test_support.dart';
import '../../fixtures/logo/logo_fixtures.dart' show drawnPng;

const _readme = ReadmeGenerator();
const _theme = FlutterThemeGenerator();
const _flutterIcons = FlutterIconsGenerator();
const _nextIcons = NextIconsGenerator();
const _nextTokens = NextTokensGenerator();

const _themePath = 'lib/brand/brand_tokens.dart';
const _ico = 'src/app/favicon.ico';
const _icon = 'src/app/icon.png';

/// A writer that waits to be let go.
class _Slow extends ProjectFileWriter {
  final Completer<void> gate;

  _Slow(super.root, this.gate);

  @override
  Future<WriteOutcome> apply(List<FileChange> changes) async {
    await gate.future;
    return super.apply(changes);
  }
}

void main() {
  late Directory dir;
  late String proj;
  late SourceChanges changes;
  late List<String> told;
  const service = ProjectIdentityService();

  setUp(() {
    dir = tempDir('review');
    proj = dir.path;
    changes = SourceChanges();
    told = [];
    changes.listen((c) => told.add(c.path));
  });

  ProjectIdentity seed({Map<String, String> applied = const {}}) {
    final id = palestra().copyWith(applied: applied);
    expect(service.save(proj, id), isTrue);
    return id;
  }

  String read(String rel) => File(p.join(proj, rel)).readAsStringSync();
  bool exists(String rel) => File(p.join(proj, rel)).existsSync();
  void write(String rel, String text) => File(p.join(proj, rel))
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  KitApplyOutcome? result;
  var closed = false;

  /// Opens the review over a button and leaves it on screen.
  Future<void> open(
    WidgetTester t,
    List<(BrandGenerator, KitProposal)> plans, {
    List<Override> overrides = const [],
    Size size = const Size(1200, 900),
    ProjectIdentity? identity,
  }) async {
    result = null;
    closed = false;
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          sourceChangesProvider.overrideWithValue(changes),
          ...overrides,
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showKitReview(
                    context,
                    projectPath: proj,
                    plans: plans,
                    identity: identity,
                  );
                  closed = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
  }

  /// The plan for the project, read with real IO (the logo file).
  Future<KitPlan> planOf(
    WidgetTester t,
    BrandApplyController controller,
  ) async => (await t.runAsync<KitPlan?>(() => controller.plan(proj)))!;

  Future<void> openPlan(WidgetTester t, KitPlan plan) =>
      open(t, plan.plans, identity: plan.identity);

  Finder row(String path) => find.byKey(ValueKey('kit-row:$path'));
  Finder check(String path) => find.byKey(ValueKey('kit-check:$path'));
  Finder inRow(String path, String text) =>
      find.descendant(of: row(path), matching: find.text(text));
  Finder preview() => find.byKey(const Key('kit-preview'));
  Finder inPreview(String text) =>
      find.descendant(of: preview(), matching: find.text(text));

  bool ticked(WidgetTester t, String path) =>
      t.widget<Checkbox>(check(path)).value ?? false;
  bool tickable(WidgetTester t, String path) =>
      t.widget<Checkbox>(check(path)).onChanged != null;

  Future<void> tick(WidgetTester t, String path) async {
    await t.tap(check(path));
    await t.pump();
  }

  Future<void> applyIt(WidgetTester t) async {
    await t.tap(find.byKey(const Key('kit-apply')));
    await t.pumpAndSettle();
  }

  bool applyEnabled(WidgetTester t) =>
      t.widget<FilledButton>(find.byKey(const Key('kit-apply'))).onPressed !=
      null;

  group('the rows', () {
    testWidgets('a new file, an overwritten one, grouped by generator with '
        'their file count', (t) async {
      seed();
      write('README.md', 'old\n');
      await open(t, [
        (
          _readme,
          const KitProposal(
            changes: [FileChange.text('README.md', 'new\n', previous: 'old\n')],
          ),
        ),
        (
          _theme,
          const KitProposal(
            changes: [FileChange.text(_themePath, 'class A {}')],
          ),
        ),
        (
          _flutterIcons,
          KitProposal(
            changes: [
              FileChange.bytes('web/a.png', pngHeaderBytes(16, 16)),
              FileChange.bytes('web/b.png', pngHeaderBytes(32, 32)),
            ],
          ),
        ),
      ]);

      expect(find.text('README · 1 file'), findsOneWidget);
      expect(find.text('Tema Flutter · 1 file'), findsOneWidget);
      expect(find.text('Icone Flutter · 2 file'), findsOneWidget);
      expect(inRow('README.md', 'sovrascrivo'), findsOneWidget);
      expect(inRow(_themePath, 'nuovo'), findsOneWidget);
      expect(inRow('web/a.png', 'nuovo'), findsOneWidget);
      for (final path in ['README.md', _themePath, 'web/a.png', 'web/b.png']) {
        expect(ticked(t, path), isTrue, reason: path);
      }
    });

    testWidgets('a binary row is «nuovo» or «sovrascrivo» by whether the '
        'file was there', (t) async {
      seed();
      await open(t, [
        (
          _flutterIcons,
          KitProposal(
            changes: [
              FileChange.bytes('web/a.png', pngHeaderBytes(16, 16)),
              FileChange.bytes(
                'web/b.png',
                pngHeaderBytes(32, 32),
                existed: true,
              ),
            ],
          ),
        ),
      ]);
      expect(inRow('web/a.png', 'nuovo'), findsOneWidget);
      expect(inRow('web/b.png', 'sovrascrivo'), findsOneWidget);
    });

    testWidgets('an overwritten text file shows its diff on the right', (
      t,
    ) async {
      seed();
      await open(t, [
        (
          _readme,
          const KitProposal(
            changes: [
              FileChange.text(
                'README.md',
                'uno\ndue\ntre\n',
                previous: 'uno\nx\ntre\n',
              ),
            ],
          ),
        ),
      ]);

      expect(preview(), findsOneWidget);
      expect(
        find.descendant(
          of: preview(),
          matching: find.byKey(const Key('diff-removed')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: preview(),
          matching: find.byKey(const Key('diff-added')),
        ),
        findsOneWidget,
      );
      expect(inPreview('due'), findsOneWidget);
      expect(inPreview('x'), findsOneWidget);
    });

    testWidgets('a new text file is shown all added; tapping another row '
        'shows that one', (t) async {
      seed();
      await open(t, [
        (
          _theme,
          const KitProposal(
            changes: [
              FileChange.text(_themePath, 'class A {}\n'),
              FileChange.text('lib/brand/b.dart', 'class B {}\n'),
            ],
          ),
        ),
      ]);

      expect(inPreview('class A {}'), findsOneWidget);
      expect(
        find.descendant(
          of: preview(),
          matching: find.byKey(const Key('diff-removed')),
        ),
        findsNothing,
      );
      await t.tap(row('lib/brand/b.dart'));
      await t.pump();
      expect(inPreview('class B {}'), findsOneWidget);
      expect(inPreview('class A {}'), findsNothing);
    });

    testWidgets('a binary shows its size and a thumbnail', (t) async {
      seed();
      await open(t, [
        (
          _flutterIcons,
          KitProposal(
            changes: [FileChange.bytes('web/a.png', pngHeaderBytes(192, 192))],
          ),
        ),
      ]);

      expect(inPreview('192×192 · 1 KB'), findsOneWidget);
      expect(
        find.descendant(
          of: preview(),
          matching: find.byKey(const Key('kit-thumbnail')),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a deletion says what it removes, and can be ticked', (
      t,
    ) async {
      seed();
      write(_ico, 'ico');
      await open(t, [
        (
          _nextIcons,
          KitProposal(
            changes: [
              FileChange.bytes(_icon, pngHeaderBytes(512, 512)),
              const FileChange.delete(_ico),
            ],
          ),
        ),
      ]);

      expect(inRow(_ico, 'cancello'), findsOneWidget);
      expect(ticked(t, _ico), isTrue);
      expect(tickable(t, _ico), isTrue);
      await t.tap(row(_ico));
      await t.pump();
      expect(inPreview('cancello: $_ico'), findsOneWidget);
    });

    testWidgets('a project already in line has nothing to write', (t) async {
      seed();
      await open(t, [(_readme, const KitProposal())]);
      expect(find.textContaining('Niente da scrivere'), findsOneWidget);
      expect(applyEnabled(t), isFalse);
    });
  });

  group('«salto»: a file of the Kit that is not the Kit\'s any more', () {
    const label = 'salto perché modificato dopo l\'ultima applicazione';

    testWidgets('a README region edited since the last Applica: unticked, '
        'labelled, tickable to take it back', (t) async {
      final id = seed();
      seed(applied: {'readme': id.fingerprintFor('readme')});
      write('README.md', 'edited by the user\n');
      await open(t, [
        (
          _readme,
          const KitProposal(
            changes: [
              FileChange.text(
                'README.md',
                '# Palestra Pro\n',
                previous: 'edited by the user\n',
              ),
            ],
          ),
        ),
      ]);

      expect(inRow('README.md', label), findsOneWidget);
      expect(ticked(t, 'README.md'), isFalse);
      expect(applyEnabled(t), isFalse);

      await tick(t, 'README.md');
      expect(ticked(t, 'README.md'), isTrue);
      await applyIt(t);
      expect(result!.written, ['README.md']);
      expect(read('README.md'), '# Palestra Pro\n');
    });

    testWidgets('a tokens file that still has its header is «sovrascrivo» '
        'and ticked, edited under it or not', (t) async {
      final id = seed();
      seed(applied: {'flutter.theme': id.fingerprintFor('flutter.theme')});
      write(_themePath, '// $kitHeaderText\nedited by the user\n');
      await open(t, [
        (
          _theme,
          const KitProposal(
            changes: [
              FileChange.text(
                _themePath,
                '// $kitHeaderText\nclass A {}\n',
                previous: '// $kitHeaderText\nedited by the user\n',
              ),
            ],
          ),
        ),
      ]);

      expect(inRow(_themePath, 'sovrascrivo'), findsOneWidget);
      expect(inRow(_themePath, label), findsNothing);
      expect(ticked(t, _themePath), isTrue);
    });

    testWidgets('a tokens file the user replaced (no header): unticked; left '
        'so, the file stays and the ledger keeps its old value', (t) async {
      seed(applied: {'flutter.theme': 'oldoldol'});
      const mine = 'class BrandTokens { /* mine now */ }\n';
      write(_themePath, mine);
      await open(t, [
        (
          _theme,
          const KitProposal(
            changes: [FileChange.text(_themePath, 'new', previous: mine)],
          ),
        ),
        (
          _readme,
          const KitProposal(changes: [FileChange.text('README.md', 'x')]),
        ),
      ]);
      expect(inRow(_themePath, label), findsOneWidget);
      expect(ticked(t, _themePath), isFalse);
      await applyIt(t);

      expect(result!.written, ['README.md']);
      expect(read(_themePath), mine);
      expect(service.load(proj)!.applied['flutter.theme'], 'oldoldol');
      expect(service.load(proj)!.applied.containsKey('readme'), isTrue);
    });

    testWidgets('a brand-new file is never a «salto»', (t) async {
      final id = seed();
      seed(applied: {'flutter.theme': id.fingerprintFor('flutter.theme')});
      await open(t, [
        (
          _theme,
          const KitProposal(changes: [FileChange.text(_themePath, 'x')]),
        ),
      ]);
      expect(inRow(_themePath, 'nuovo'), findsOneWidget);
      expect(ticked(t, _themePath), isTrue);
    });

    testWidgets('Next without src/: app/brand.css replaced by a file of the '
        'user\'s is «salto» though the ledger is stale', (t) async {
      seed(applied: {'next.tokens': 'oldoldol'});
      write('app/brand.css', '.mine { color: red; }\n');
      await open(t, [
        (
          _nextTokens,
          const KitProposal(
            changes: [
              FileChange.text(
                'app/brand.css',
                'new',
                previous: '.mine { color: red; }\n',
              ),
            ],
          ),
        ),
      ]);
      expect(inRow('app/brand.css', label), findsOneWidget);
      expect(ticked(t, 'app/brand.css'), isFalse);
    });

    testWidgets('with the real generators: a README region edited after '
        'Applica is «salto»; a tokens file edited under its header is '
        '«sovrascrivo»', (t) async {
      ProjectManifest(
        type: 'mobile',
        recipe: 'mobile.flutter',
        kind: ProjectKind.flutter,
        targets: const ['android'],
      ).save(proj);
      seed();
      final controller = BrandApplyController(sourceChanges: changes);
      // First Applica, everything.
      var plan = await planOf(t, controller);
      final rows = <(BrandGenerator, List<FileChange>)>[
        for (final (g, proposal) in plan.plans) (g, proposal.changes),
      ];
      final outcome = (await t.runAsync(() => controller.apply(proj, rows)))!;
      expect(outcome.ok, isTrue);
      expect(outcome.recorded, containsAll(['readme', 'flutter.theme']));

      // Somebody edits both afterwards.
      write(
        _themePath,
        read(_themePath).replaceFirst('class BrandTokens', 'class Mine'),
      );
      write('README.md', read('README.md').replaceFirst('Palestra Pro', 'Gym'));

      plan = await planOf(t, controller);
      await openPlan(t, plan);

      expect(inRow('README.md', label), findsOneWidget);
      expect(ticked(t, 'README.md'), isFalse);
      expect(inRow(_themePath, 'sovrascrivo'), findsOneWidget);
      expect(ticked(t, _themePath), isTrue);
    });

    testWidgets('with the real generators: a tokens file that lost its header '
        'is offered back, unticked', (t) async {
      ProjectManifest(
        type: 'mobile',
        recipe: 'mobile.flutter',
        kind: ProjectKind.flutter,
        targets: const ['android'],
      ).save(proj);
      final id = seed();
      seed(applied: {'flutter.theme': id.fingerprintFor('flutter.theme')});
      write(_themePath, 'class BrandTokens { /* mine now */ }\n');
      await openPlan(t, await planOf(t, BrandApplyController()));

      expect(inRow(_themePath, label), findsOneWidget);
      expect(ticked(t, _themePath), isFalse);
    });

    testWidgets('the identity the plan was made from decides, not the file '
        'as it is now', (t) async {
      // On disk the ledger is empty; the plan was made with it current.
      final id = seed();
      final planned = id.copyWith(
        applied: {'readme': id.fingerprintFor('readme')},
      );
      write('README.md', 'edited\n');
      await open(t, [
        (
          _readme,
          const KitProposal(
            changes: [
              FileChange.text('README.md', 'new', previous: 'edited\n'),
            ],
          ),
        ),
      ], identity: planned);
      expect(inRow('README.md', label), findsOneWidget);
    });
  });

  group('«identico»: the file already is what the Kit would write', () {
    Uint8List bytes(int n) => Uint8List.fromList([n, n, n]);

    List<(BrandGenerator, KitProposal)> icons() => [
      (
        _flutterIcons,
        KitProposal(
          changes: [
            FileChange.bytes('web/a.png', bytes(1), existed: true),
            FileChange.bytes('web/b.png', bytes(2), existed: true),
          ],
        ),
      ),
    ];

    void onDisk(String rel, Uint8List data) => File(p.join(proj, rel))
      ..createSync(recursive: true)
      ..writeAsBytesSync(data);

    testWidgets('a binary row equal to the file on disk is labelled, '
        'unticked, and the other rows are as usual', (t) async {
      seed();
      onDisk('web/a.png', bytes(1));
      onDisk('web/b.png', bytes(9));
      await open(t, icons());

      expect(inRow('web/a.png', 'identico'), findsOneWidget);
      expect(ticked(t, 'web/a.png'), isFalse);
      expect(inRow('web/b.png', 'sovrascrivo'), findsOneWidget);
      expect(ticked(t, 'web/b.png'), isTrue);
    });

    testWidgets('applied with an identico row left alone, the generator is '
        'still recorded: the files are what the identity says', (t) async {
      final id = seed(applied: {'flutter.icons': 'stalestal'});
      onDisk('web/a.png', bytes(1));
      onDisk('web/b.png', bytes(9));
      await open(t, icons());
      await applyIt(t);

      expect(result!.written, ['web/b.png']);
      expect(
        service.load(proj)!.applied['flutter.icons'],
        id.fingerprintFor('flutter.icons'),
      );
    });

    testWidgets('a project where every row is identico can still be applied: '
        'nothing is written and the stale ledger is cleared', (t) async {
      final id = seed(applied: {'flutter.icons': 'stalestal'});
      onDisk('web/a.png', bytes(1));
      onDisk('web/b.png', bytes(2));
      await open(t, icons());

      expect(ticked(t, 'web/a.png'), isFalse);
      expect(ticked(t, 'web/b.png'), isFalse);
      expect(applyEnabled(t), isTrue);
      await applyIt(t);

      expect(result!.written, isEmpty);
      expect(result!.recorded, ['flutter.icons']);
      expect(
        service.load(proj)!.applied['flutter.icons'],
        id.fingerprintFor('flutter.icons'),
      );
      expect(read('web/a.png').length, 3);
    });

    testWidgets('an identico binary file that changes while the review is '
        'open does not move the ledger, and the outcome says so', (t) async {
      seed(applied: {'flutter.icons': 'stalestal'});
      onDisk('web/a.png', bytes(1));
      onDisk('web/b.png', bytes(9));
      await open(t, icons());
      onDisk('web/a.png', bytes(5));
      await applyIt(t);

      expect(result!.written, ['web/b.png']);
      expect(result!.recorded, isEmpty);
      expect(service.load(proj)!.applied['flutter.icons'], 'stalestal');
      expect(result!.messages, ['web/a.png: modificato dopo la proposta']);
    });

    testWidgets('an identico text file that changes while the review is open '
        'is not counted in line', (t) async {
      seed();
      write('README.md', 'same\n');
      await open(t, [
        (
          _readme,
          const KitProposal(
            changes: [
              FileChange.text('README.md', 'same\n', previous: 'same\n'),
            ],
          ),
        ),
      ]);
      expect(applyEnabled(t), isTrue);
      write('README.md', 'edited meanwhile\n');
      await applyIt(t);

      expect(result!.written, isEmpty);
      expect(result!.recorded, isEmpty);
      expect(service.load(proj)!.applied['readme'], isNull);
      expect(read('README.md'), 'edited meanwhile\n');
      expect(result!.messages, ['README.md: modificato dopo la proposta']);
    });

    testWidgets('ticking an identico row writes it again', (t) async {
      seed();
      onDisk('web/a.png', bytes(1));
      onDisk('web/b.png', bytes(2));
      await open(t, icons());
      await tick(t, 'web/a.png');
      await applyIt(t);
      expect(result!.written, ['web/a.png']);
    });

    testWidgets('a text row whose new text is the current text is identico', (
      t,
    ) async {
      seed();
      write('README.md', 'same\n');
      await open(t, [
        (
          _readme,
          const KitProposal(
            changes: [
              FileChange.text('README.md', 'same\n', previous: 'same\n'),
            ],
          ),
        ),
      ]);
      expect(inRow('README.md', 'identico'), findsOneWidget);
      expect(ticked(t, 'README.md'), isFalse);
    });

    testWidgets('with the real generators: an identity change the files do '
        'not show leaves every text row «identico», and Applica brings the '
        'ledger back in line', (t) async {
      ProjectManifest(
        type: 'mobile',
        recipe: 'mobile.flutter',
        kind: ProjectKind.flutter,
        targets: const ['android'],
      ).save(proj);
      final id = seed();
      final controller = BrandApplyController(sourceChanges: changes);
      var plan = await planOf(t, controller);
      final first = (await t.runAsync(
        () => controller.apply(proj, [
          for (final (g, proposal) in plan.plans) (g, proposal.changes),
        ]),
      ))!;
      expect(first.recorded, containsAll(['readme', 'flutter.theme']));

      // A mono font: the theme's fingerprint moves, brand_tokens.dart does
      // not (it uses the body or display family only).
      final saved = service.load(proj)!;
      expect(
        service.save(
          proj,
          saved.copyWith(
            fonts: IdentityFonts(
              display: saved.fonts.display,
              body: saved.fonts.body,
              mono: 'JetBrains Mono',
            ),
          ),
        ),
        isTrue,
      );
      final now = service.load(proj)!;
      expect(
        now.applied['flutter.theme'],
        isNot(now.fingerprintFor('flutter.theme')),
      );
      expect(id.fingerprintFor('readme'), now.fingerprintFor('readme'));

      plan = await planOf(t, controller);
      await openPlan(t, plan);
      expect(inRow(_themePath, 'identico'), findsOneWidget);
      expect(inRow('README.md', 'identico'), findsOneWidget);
      expect(ticked(t, _themePath), isFalse);
      expect(applyEnabled(t), isTrue);

      await applyIt(t);
      expect(result!.written, isEmpty);
      expect(result!.recorded, contains('flutter.theme'));
      final after = service.load(proj)!;
      expect(
        after.applied['flutter.theme'],
        after.fingerprintFor('flutter.theme'),
      );
    });

    testWidgets('a generator with nothing to propose and a stale ledger '
        'entry: Applica clears the entry', (t) async {
      final id = seed(applied: {'flutter.icons': 'stalestal'});
      await open(t, [(_flutterIcons, const KitProposal())]);
      expect(applyEnabled(t), isTrue);
      await applyIt(t);
      expect(result!.written, isEmpty);
      expect(result!.recorded, ['flutter.icons']);
      expect(
        service.load(proj)!.applied['flutter.icons'],
        id.fingerprintFor('flutter.icons'),
      );
    });

    testWidgets('a generator that only noted why it did nothing keeps its '
        'stale entry', (t) async {
      seed(applied: {'flutter.icons': 'stalestal'});
      await open(t, [
        (_flutterIcons, const KitProposal(notes: ['web è un collegamento.'])),
      ]);
      expect(applyEnabled(t), isFalse);
    });
  });

  group('the ledger after a partial apply', () {
    List<(BrandGenerator, KitProposal)> two() => [
      (
        _flutterIcons,
        KitProposal(
          changes: [
            FileChange.bytes('web/a.png', pngHeaderBytes(16, 16)),
            FileChange.bytes('web/b.png', pngHeaderBytes(32, 32)),
          ],
        ),
      ),
      (_theme, const KitProposal(changes: [FileChange.text(_themePath, 'x')])),
    ];

    testWidgets('a normal row left unticked keeps the generator\'s old value; '
        'the others are recorded', (t) async {
      final id = seed(applied: {'flutter.icons': 'stalestal'});
      await open(t, two());
      await tick(t, 'web/b.png');
      await applyIt(t);

      expect(result!.written, ['web/a.png', _themePath]);
      expect(result!.recorded, ['flutter.theme']);
      final ledger = service.load(proj)!.applied;
      expect(ledger['flutter.icons'], 'stalestal');
      expect(ledger['flutter.theme'], id.fingerprintFor('flutter.theme'));
    });

    testWidgets('all rows ticked and written: the generator is recorded', (
      t,
    ) async {
      final id = seed(applied: {'flutter.icons': 'stalestal'});
      await open(t, two());
      await applyIt(t);
      expect(
        service.load(proj)!.applied['flutter.icons'],
        id.fingerprintFor('flutter.icons'),
      );
    });

    testWidgets('a deletion dropped because its icon.png is unticked keeps '
        'the old value', (t) async {
      seed(applied: {'next.icons': 'stalestal'});
      write(_ico, 'ico');
      await open(t, [
        (
          _nextIcons,
          KitProposal(
            changes: [
              FileChange.bytes(_icon, pngHeaderBytes(512, 512)),
              FileChange.bytes(
                'src/app/apple-icon.png',
                pngHeaderBytes(180, 180),
              ),
              const FileChange.delete(_ico),
            ],
          ),
        ),
      ]);
      await tick(t, _icon);
      await applyIt(t);
      expect(service.load(proj)!.applied['next.icons'], 'stalestal');
    });

    testWidgets('an entry of a generator that no longer applies is dropped '
        'with the next Applica', (t) async {
      seed(applied: {'vite.icons': 'deadbeef'});
      await open(t, [
        (
          _readme,
          const KitProposal(changes: [FileChange.text('README.md', 'x\n')]),
        ),
      ]);
      await applyIt(t);
      expect(service.load(proj)!.applied.keys, ['readme']);
    });
  });

  group('favicon.ico goes only with icon.png', () {
    List<(BrandGenerator, KitProposal)> next() => [
      (
        _nextIcons,
        KitProposal(
          changes: [
            FileChange.bytes(_icon, pngHeaderBytes(512, 512)),
            FileChange.bytes(
              'src/app/apple-icon.png',
              pngHeaderBytes(180, 180),
            ),
            const FileChange.delete(_ico),
          ],
        ),
      ),
    ];

    testWidgets('the row says so', (t) async {
      seed();
      write(_ico, 'ico');
      await open(t, next());
      expect(inRow(_ico, 'solo insieme a icon.png'), findsOneWidget);
      expect(inRow(_icon, 'solo insieme a icon.png'), findsNothing);
    });

    testWidgets('unticking icon.png takes the deletion with it: the .ico '
        'stays and cannot be ticked alone', (t) async {
      seed();
      write(_ico, 'ico');
      await open(t, next());

      await tick(t, _icon);
      expect(ticked(t, _icon), isFalse);
      expect(ticked(t, _ico), isFalse);
      expect(tickable(t, _ico), isFalse);

      await applyIt(t);
      expect(result!.written, ['src/app/apple-icon.png']);
      expect(exists(_ico), isTrue);
      expect(exists(_icon), isFalse);
    });

    testWidgets('icon.png back on: the deletion is back too', (t) async {
      seed();
      write(_ico, 'ico');
      await open(t, next());
      await tick(t, _icon);
      await tick(t, _icon);
      expect(ticked(t, _ico), isTrue);
      expect(tickable(t, _ico), isTrue);
    });

    testWidgets('unticking only the .ico keeps it', (t) async {
      seed();
      write(_ico, 'ico');
      await open(t, next());
      await tick(t, _ico);
      await applyIt(t);
      expect(result!.written, [_icon, 'src/app/apple-icon.png']);
      expect(exists(_ico), isTrue);
    });

    testWidgets('all three ticked: icon.png is written and the .ico goes', (
      t,
    ) async {
      seed();
      write(_ico, 'ico');
      await open(t, next());
      await applyIt(t);
      expect(result!.written, contains(_ico));
      expect(exists(_ico), isFalse);
      expect(exists(_icon), isTrue);
    });
  });

  group('Applica', () {
    List<(BrandGenerator, KitProposal)> two() => [
      (
        _readme,
        const KitProposal(changes: [FileChange.text('README.md', '# Gym\n')]),
      ),
      (
        _theme,
        const KitProposal(changes: [FileChange.text(_themePath, 'class A {}')]),
      ),
    ];

    testWidgets('writes the ticked rows and closes with the outcome', (
      t,
    ) async {
      final id = seed();
      await open(t, two());
      await applyIt(t);

      expect(closed, isTrue);
      expect(result!.written, ['README.md', _themePath]);
      expect(read('README.md'), '# Gym\n');
      expect(read(_themePath), 'class A {}');
      expect(find.byKey(const Key('kit-apply')), findsNothing);
      expect(service.load(proj)!.applied, {
        'readme': id.fingerprintFor('readme'),
        'flutter.theme': id.fingerprintFor('flutter.theme'),
      });
    });

    testWidgets('an unticked row keeps its file untouched, and out of the '
        'outcome', (t) async {
      seed();
      write('README.md', 'mine\n');
      await open(t, two());
      await tick(t, 'README.md');
      expect(ticked(t, 'README.md'), isFalse);
      await applyIt(t);

      expect(result!.written, [_themePath]);
      expect(read('README.md'), 'mine\n');
      expect(service.load(proj)!.applied.keys, ['flutter.theme']);
    });

    testWidgets('disabled with nothing ticked, enabled again with one', (
      t,
    ) async {
      seed();
      await open(t, two());
      await tick(t, 'README.md');
      await tick(t, _themePath);
      expect(applyEnabled(t), isFalse);
      await tick(t, _themePath);
      expect(applyEnabled(t), isTrue);
    });

    testWidgets('says how many are chosen', (t) async {
      seed();
      await open(t, two());
      expect(find.text('2 di 2 file'), findsOneWidget);
      await tick(t, 'README.md');
      expect(find.text('1 di 2 file'), findsOneWidget);
    });

    testWidgets('the code map hears about each written file', (t) async {
      seed();
      await open(t, two());
      await applyIt(t);
      expect(told, [p.join(proj, 'README.md'), p.join(proj, _themePath)]);
    });

    testWidgets('a file that changed since the plan is not overwritten and '
        'the reason comes back in the outcome', (t) async {
      seed();
      write('README.md', 'changed meanwhile\n');
      await open(t, [
        (
          _readme,
          const KitProposal(
            changes: [FileChange.text('README.md', 'new', previous: 'old')],
          ),
        ),
        (
          _theme,
          const KitProposal(changes: [FileChange.text(_themePath, 'x')]),
        ),
      ]);
      await applyIt(t);

      expect(closed, isTrue);
      expect(result!.failed, ['README.md']);
      expect(result!.messages.single, contains('modificato dopo la proposta'));
      expect(read('README.md'), 'changed meanwhile\n');
      expect(
        service.load(proj)!.applied.containsKey('readme'),
        isFalse,
        reason: 'its only file failed',
      );
    });

    testWidgets('Annulla closes with nothing and writes nothing', (t) async {
      seed();
      await open(t, two());
      await t.tap(find.byKey(const Key('kit-cancel')));
      await t.pumpAndSettle();

      expect(closed, isTrue);
      expect(result, isNull);
      expect(exists('README.md'), isFalse);
      expect(service.load(proj)!.applied, isEmpty);
    });

    testWidgets('while it writes, nothing can be pressed twice', (t) async {
      seed();
      final gate = Completer<void>();
      await open(
        t,
        two(),
        overrides: [
          brandApplyWriterProvider.overrideWithValue(
            (root) => _Slow(root, gate),
          ),
        ],
      );
      await t.tap(find.byKey(const Key('kit-apply')));
      await t.pump();

      expect(applyEnabled(t), isFalse);
      expect(
        t.widget<TextButton>(find.byKey(const Key('kit-cancel'))).onPressed,
        isNull,
      );
      expect(tickable(t, 'README.md'), isFalse);
      expect(closed, isFalse);

      gate.complete();
      await t.pumpAndSettle();
      expect(closed, isTrue);
      expect(result!.written, hasLength(2));
    });
  });

  group('the Note box', () {
    testWidgets('a note several generators report is shown once, and stays '
        'when every row is unticked', (t) async {
      seed();
      const note = 'src/app è un collegamento simbolico: non toccato.';
      await open(t, [
        (
          _nextTokens,
          const KitProposal(
            changes: [FileChange.text('src/app/brand.css', 'x')],
            notes: [note, 'Solo qui.'],
          ),
        ),
        (_nextIcons, const KitProposal(notes: [note])),
      ]);

      expect(find.byKey(const Key('kit-notes')), findsOneWidget);
      expect(find.text(note), findsOneWidget);
      expect(find.text('Solo qui.'), findsOneWidget);

      await tick(t, 'src/app/brand.css');
      expect(find.text(note), findsOneWidget);
      expect(find.text('Solo qui.'), findsOneWidget);
    });

    testWidgets('no notes, no box; the notes come back in the outcome', (
      t,
    ) async {
      seed();
      await open(t, [
        (
          _readme,
          const KitProposal(changes: [FileChange.text('README.md', 'x')]),
        ),
      ]);
      expect(find.byKey(const Key('kit-notes')), findsNothing);
      await applyIt(t);
      expect(result!.notes, isEmpty);
    });

    testWidgets('the outcome carries each note once', (t) async {
      seed();
      await open(t, [
        (
          _readme,
          const KitProposal(
            changes: [FileChange.text('README.md', 'x')],
            notes: ['Uguale.', 'Altra.'],
          ),
        ),
        (_theme, const KitProposal(notes: ['Uguale.'])),
      ]);
      await applyIt(t);
      expect(result!.notes, ['Uguale.', 'Altra.']);
    });
  });

  group('a phone-sized screen', () {
    testWidgets('lists and previews without overflowing', (t) async {
      seed();
      await open(t, [
        (
          _readme,
          const KitProposal(
            changes: [FileChange.text('README.md', 'x', previous: 'y')],
            notes: [
              'Una nota abbastanza lunga da andare a capo su uno schermo stretto.',
            ],
          ),
        ),
        (
          _theme,
          const KitProposal(
            changes: [
              FileChange.text(
                _themePath,
                'x',
                previous: 'class BrandTokens { /* mine now */ }',
              ),
            ],
          ),
        ),
        (
          _flutterIcons,
          KitProposal(
            changes: [
              FileChange.bytes(
                'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
                pngHeaderBytes(192, 192),
              ),
            ],
          ),
        ),
      ], size: const Size(400, 800));

      expect(t.takeException(), isNull);
      expect(
        inRow(
          _themePath,
          'salto perché modificato dopo l\'ultima applicazione',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('kit-apply')), findsOneWidget);
    });
  });

  group('a short window, large text, four notes', () {
    const icon = 'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png';
    List<(BrandGenerator, KitProposal)> plans() => [
      (
        _readme,
        const KitProposal(
          changes: [FileChange.text('README.md', 'x\ny\nz', previous: 'y')],
          notes: [
            'Una prima nota abbastanza lunga da andare a capo nel riquadro.',
            'Una seconda nota.',
          ],
        ),
      ),
      (
        _theme,
        const KitProposal(
          changes: [FileChange.text(_themePath, 'x')],
          notes: ['Una terza nota.', 'Una quarta nota, anche lei lunga.'],
        ),
      ),
      (
        _flutterIcons,
        KitProposal(
          changes: [FileChange.bytes(icon, pngHeaderBytes(192, 192))],
        ),
      ),
    ];

    Future<void> openShort(WidgetTester t, Size size) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      seed();
      await open(t, plans(), size: size);
    }

    /// Scrolls the list to [path]'s row and selects it.
    Future<void> select(WidgetTester t, String path) async {
      await t.scrollUntilVisible(
        row(path),
        40,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      // The drag's fling has to stop first, or the tap only stops it.
      await t.pumpAndSettle();
      await t.tap(row(path));
      await t.pump();
    }

    /// «Applica» is on screen, whole, inside the window.
    void expectApplyReachable(WidgetTester t, Size size) {
      final apply = t.getRect(find.byKey(const Key('kit-apply')));
      expect(apply.top, greaterThanOrEqualTo(0));
      expect(apply.bottom, lessThanOrEqualTo(size.height));
    }

    testWidgets('700×480: nothing overflows; the list and the notes stay, '
        'only the preview gives way', (t) async {
      const size = Size(700, 480);
      await openShort(t, size);

      expect(t.takeException(), isNull);
      expectApplyReachable(t, size);
      expect(find.byKey(const Key('kit-notes')), findsOneWidget);
      expect(row('README.md'), findsOneWidget);
      expect(t.getSize(find.byType(ListView).first).height, greaterThan(100));

      // Another row, another preview: still nothing overflows.
      await select(t, icon);
      expect(t.takeException(), isNull);
    });

    testWidgets('1000×480 (the wide layout): an icon preview fits too', (
      t,
    ) async {
      const size = Size(1000, 480);
      await openShort(t, size);
      await select(t, icon);

      expect(t.takeException(), isNull);
      expectApplyReachable(t, size);
      expect(find.byKey(const Key('kit-notes')), findsOneWidget);
      expect(find.byKey(const Key('kit-thumbnail')), findsOneWidget);
    });
  });

  group('round D: what the ledger needs, with the real generators', () {
    Future<KitApplyOutcome> applyAll(
      WidgetTester t,
      BrandApplyController controller,
    ) async {
      final plan = await planOf(t, controller);
      return (await t.runAsync(
        () => controller.apply(
          proj,
          [for (final (g, proposal) in plan.plans) (g, proposal.changes)],
          reviewed: {for (final (g, _) in plan.plans) g.id},
        ),
      ))!;
    }

    testWidgets('the PNG logo removed after an Applica: the Kit\'s icon is '
        'offered for deletion, unticked, and Applica brings static.icons '
        'back in line', (t) async {
      ProjectManifest(
        type: 'site',
        recipe: 'site.static',
        kind: ProjectKind.web,
      ).save(proj);
      expect(service.save(proj, palestra().copyWith(logo: null)), isTrue);
      final png = (await t.runAsync(() => drawnPng(64, 64)))!;
      expect(
        await t.runAsync(
          () => service.saveLogo(proj, png, fileName: 'logo.png'),
        ),
        isTrue,
      );
      final controller = BrandApplyController(sourceChanges: changes);
      final first = await applyAll(t, controller);
      expect(first.recorded, contains('static.icons'));
      expect(exists('public/favicon.png'), isTrue);

      expect(service.removeLogo(proj, kind: LogoKind.png), isTrue);
      final now = service.load(proj)!;
      expect(
        now.applied['static.icons'],
        isNot(now.fingerprintFor('static.icons')),
      );

      await openPlan(t, await planOf(t, controller));
      expect(inRow('public/favicon.png', 'cancello'), findsOneWidget);
      expect(ticked(t, 'public/favicon.png'), isFalse);
      expect(applyEnabled(t), isTrue);
      await applyIt(t);

      // Kept, as the user left it; the entry caught up all the same.
      expect(exists('public/favicon.png'), isTrue);
      final after = service.load(proj)!;
      expect(
        after.applied['static.icons'],
        after.fingerprintFor('static.icons'),
      );
    });

    testWidgets('a project already in line (an API, only the README, the '
        'entry current): «Niente da scrivere» and Applica off', (t) async {
      ProjectManifest(
        type: 'api',
        recipe: 'api.go',
        kind: ProjectKind.go,
      ).save(proj);
      seed();
      final controller = BrandApplyController(sourceChanges: changes);
      expect((await applyAll(t, controller)).recorded, ['readme']);

      await openPlan(t, await planOf(t, controller));
      expect(find.textContaining('Niente da scrivere'), findsOneWidget);
      expect(applyEnabled(t), isFalse);
    });
  });
}
