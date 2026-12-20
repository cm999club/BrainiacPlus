import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_changes_provider.dart';
import 'package:brainiac_plus/core/services/brand_apply/brand_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/flutter_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/kit_review_rows.dart';
import 'package:brainiac_plus/core/services/brand_apply/project_file_writer.dart';
import 'package:brainiac_plus/core/services/brand_apply/readme_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/web_generators.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/dashboard/providers/brand_apply_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_identity_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../core/services/brand_apply/brand_test_support.dart';
import '../../fixtures/logo/logo_fixtures.dart';

const _theme = FlutterThemeGenerator();
const _readme = ReadmeGenerator();
const _flutterIcons = FlutterIconsGenerator();
const _nextIcons = NextIconsGenerator();

const _themePath = 'lib/brand/brand_tokens.dart';

/// A writer that refuses some paths, as a read-only folder would.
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
          if (refuse.contains(c.path)) c.path: 'scrittura non riuscita',
      },
    );
  }
}

/// A writer that waits to be let go.
class _Slow extends ProjectFileWriter {
  final Completer<void> gate;
  int calls = 0;

  _Slow(super.root, this.gate);

  @override
  Future<WriteOutcome> apply(List<FileChange> changes) async {
    calls++;
    await gate.future;
    return super.apply(changes);
  }
}

/// An identity service whose save fails.
class _CannotSave extends ProjectIdentityService {
  const _CannotSave();

  @override
  bool save(String projectPath, ProjectIdentity identity) => false;
}

Uint8List _bytes(int n) => Uint8List.fromList([n, n, n]);

void main() {
  // The logo tests decode PNGs on the engine.
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late String proj;
  late SourceChanges changes;
  late List<String> told;
  late List<String> reloaded;
  const service = ProjectIdentityService();

  setUp(() {
    dir = tempDir('apply');
    proj = dir.path;
    changes = SourceChanges();
    told = [];
    reloaded = [];
    changes.listen((c) => told.add(c.path));
  });

  BrandApplyController controller({
    ProjectFileWriter Function(String root)? writer,
    ProjectIdentityService identities = service,
    void Function(bool busy)? onBusyChanged,
  }) => BrandApplyController(
    identities: identities,
    writerFor: writer ?? ProjectFileWriter.new,
    sourceChanges: changes,
    onIdentityChanged: reloaded.add,
    onBusyChanged: onBusyChanged,
  );

  ProjectIdentity seed({Map<String, String> applied = const {}}) {
    final id = palestra().copyWith(applied: applied);
    expect(service.save(proj, id), isTrue);
    return id;
  }

  String read(String rel) => File(p.join(proj, rel)).readAsStringSync();
  bool exists(String rel) => File(p.join(proj, rel)).existsSync();
  Map<String, String> ledger() => service.load(proj)!.applied;

  group('apply: what is written', () {
    test('writes the selected changes and says which', () async {
      seed();
      final outcome = await controller().apply(proj, [
        (_readme, [const FileChange.text('README.md', '# Gym\n')]),
        (_theme, [const FileChange.text(_themePath, 'class A {}\n')]),
      ]);

      expect(outcome.written, ['README.md', _themePath]);
      expect(outcome.failed, isEmpty);
      expect(outcome.messages, isEmpty);
      expect(outcome.ok, isTrue);
      expect(read('README.md'), '# Gym\n');
      expect(read(_themePath), 'class A {}\n');
    });

    test('a file that is not in the selection is not touched', () async {
      seed();
      File('$proj/README.md').writeAsStringSync('mine\n');
      final outcome = await controller().apply(proj, [
        (_theme, [const FileChange.text(_themePath, 'x')]),
      ]);

      expect(outcome.written, [_themePath]);
      expect(read('README.md'), 'mine\n');
    });

    test('nothing selected: nothing written, nothing recorded', () async {
      seed();
      final outcome = await controller().apply(proj, const []);
      expect(outcome.written, isEmpty);
      expect(ledger(), isEmpty);
      expect(reloaded, isEmpty);
    });

    test('the notes of the plan travel with the outcome', () async {
      seed();
      final outcome = await controller().apply(
        proj,
        const [
          (_readme, [FileChange.text('README.md', 'x')]),
        ],
        notes: ['Una nota.', 'Altra.'],
      );
      expect(outcome.notes, ['Una nota.', 'Altra.']);
    });
  });

  group('apply: failures reach the user', () {
    test('a file edited since the plan is not overwritten, and the reason '
        'is in messages', () async {
      seed();
      File('$proj/README.md').writeAsStringSync('edited after\n');
      final outcome = await controller().apply(proj, [
        (_readme, [const FileChange.text('README.md', 'new', previous: 'old')]),
        (_theme, [const FileChange.text(_themePath, 'x')]),
      ]);

      expect(outcome.failed, ['README.md']);
      expect(outcome.written, [_themePath]);
      expect(outcome.messages, hasLength(1));
      expect(outcome.messages.single, contains('README.md'));
      expect(outcome.messages.single, contains('modificato dopo la proposta'));
      expect(read('README.md'), 'edited after\n');
      expect(outcome.ok, isFalse);
    });

    test('a file created since the plan says so', () async {
      seed();
      File('$proj/README.md').writeAsStringSync('appeared\n');
      final outcome = await controller().apply(proj, const [
        (_readme, [FileChange.text('README.md', 'new')]),
      ]);
      expect(outcome.messages.single, contains('creato dopo la proposta'));
      expect(read('README.md'), 'appeared\n');
    });
  });

  group('apply: the ledger', () {
    test('a generator whose every change was written is recorded', () async {
      final id = seed();
      final outcome = await controller().apply(proj, [
        (_theme, [const FileChange.text(_themePath, 'x')]),
      ]);

      expect(outcome.recorded, ['flutter.theme']);
      expect(ledger(), {'flutter.theme': id.fingerprintFor('flutter.theme')});
      expect(reloaded, [proj]);
    });

    test('the ledger gets flutter.theme only when all its changes were '
        'written: one failure and it keeps the old value', () async {
      final id = seed(applied: {'flutter.theme': 'oldoldol'});
      final outcome =
          await controller(
            writer: (root) => _Flaky(root, {'web/favicon.png'}),
          ).apply(proj, [
            (
              _theme,
              [
                const FileChange.text(_themePath, 'x'),
                const FileChange.text('lib/brand/more.dart', 'y'),
              ],
            ),
            (
              _flutterIcons,
              [
                FileChange.bytes('android/a.png', _bytes(1)),
                FileChange.bytes('web/favicon.png', _bytes(2)),
              ],
            ),
            (_readme, [const FileChange.text('README.md', 'z')]),
          ]);

      expect(outcome.failed, ['web/favicon.png']);
      expect(outcome.recorded, ['flutter.theme', 'readme']);
      expect(ledger(), {
        'flutter.theme': id.fingerprintFor('flutter.theme'),
        'readme': id.fingerprintFor('readme'),
      });
      expect(
        ledger().containsKey('flutter.icons'),
        isFalse,
        reason: 'one icon failed: the generator is not complete',
      );
    });

    test('a failure of the generator keeps its previous entry', () async {
      seed(applied: {'flutter.icons': 'keepkeep'});
      await controller(
        writer: (root) => _Flaky(root, {'web/favicon.png'}),
      ).apply(proj, [
        (_flutterIcons, [FileChange.bytes('web/favicon.png', _bytes(2))]),
      ]);
      expect(ledger(), {'flutter.icons': 'keepkeep'});
    });

    test('a generator with no change selected keeps its old value', () async {
      final id = seed(
        applied: {'readme': 'oldoldol', 'flutter.theme': 'older'},
      );
      await controller().apply(proj, [
        (_theme, [const FileChange.text(_themePath, 'x')]),
      ]);
      expect(ledger(), {
        'readme': 'oldoldol',
        'flutter.theme': id.fingerprintFor('flutter.theme'),
      });
    });

    test('the fingerprint is the identity the plan was made from', () async {
      seed();
      final planned = palestra().copyWith(primary: hex('#112233'));
      await controller().apply(proj, [
        (_theme, [const FileChange.text(_themePath, 'x')]),
      ], planned: planned);
      expect(
        ledger()['flutter.theme'],
        planned.fingerprintFor('flutter.theme'),
      );
      expect(
        ledger()['flutter.theme'],
        isNot(palestra().fingerprintFor('flutter.theme')),
      );
    });

    test('the rest of identity.json is kept as the user saved it', () async {
      seed();
      await controller().apply(proj, [
        (_readme, [const FileChange.text('README.md', 'x')]),
      ]);
      final after = service.load(proj)!;
      expect(after.name, 'Palestra Pro');
      expect(after.primary, hex('#6366F1'));
      expect(after.logo, isNotNull);
    });

    test('an identity.json that cannot be saved is said, not hidden', () async {
      seed();
      final outcome = await controller(identities: const _CannotSave()).apply(
        proj,
        [
          (_theme, [const FileChange.text(_themePath, 'x')]),
        ],
      );
      expect(outcome.written, [_themePath]);
      expect(outcome.recorded, isEmpty);
      expect(outcome.messages.single, contains('identity.json'));
    });

    test('no identity.json to record in is said too', () async {
      final outcome = await controller().apply(proj, [
        (_theme, [const FileChange.text(_themePath, 'x')]),
      ]);
      expect(outcome.written, [_themePath]);
      expect(outcome.messages.single, contains('identity.json'));
    });
  });

  group('apply: the ledger and what the review left out', () {
    test('a generator the review holds is not recorded though everything '
        'chosen was written', () async {
      final id = seed(applied: {'flutter.icons': 'keepkeep'});
      final outcome = await controller().apply(
        proj,
        [
          (_flutterIcons, [FileChange.bytes('web/a.png', _bytes(1))]),
          (_theme, [const FileChange.text(_themePath, 'x')]),
        ],
        held: {'flutter.icons'},
      );
      expect(outcome.written, ['web/a.png', _themePath]);
      expect(outcome.recorded, ['flutter.theme']);
      expect(ledger(), {
        'flutter.icons': 'keepkeep',
        'flutter.theme': id.fingerprintFor('flutter.theme'),
      });
    });

    test('a generator whose files are all what the identity says is '
        'recorded with nothing written', () async {
      final id = seed(applied: {'flutter.icons': 'stalestal'});
      var writerCalls = 0;
      final outcome = await controller(
        writer: (root) {
          writerCalls++;
          return ProjectFileWriter(root);
        },
      ).apply(proj, const [], inSync: {'flutter.icons'});

      expect(writerCalls, 0);
      expect(outcome.written, isEmpty);
      expect(outcome.failed, isEmpty);
      expect(outcome.recorded, ['flutter.icons']);
      expect(ledger(), {'flutter.icons': id.fingerprintFor('flutter.icons')});
      expect(reloaded, [proj]);
    });

    test(
      'in sync and written in the same go: both recorded, once each',
      () async {
        final id = seed();
        final outcome = await controller().apply(
          proj,
          [
            (_theme, [const FileChange.text(_themePath, 'x')]),
          ],
          inSync: {'flutter.icons'},
        );
        expect(outcome.recorded, ['flutter.theme', 'flutter.icons']);
        expect(ledger(), {
          'flutter.theme': id.fingerprintFor('flutter.theme'),
          'flutter.icons': id.fingerprintFor('flutter.icons'),
        });
      },
    );

    test('in sync uses the identity the plan was made from', () async {
      seed();
      final planned = palestra().copyWith(primary: hex('#112233'));
      await controller().apply(
        proj,
        const [],
        inSync: {'flutter.icons'},
        planned: planned,
      );
      expect(
        ledger()['flutter.icons'],
        planned.fingerprintFor('flutter.icons'),
      );
    });

    test('a failure still keeps the old value for that generator', () async {
      seed(applied: {'flutter.theme': 'keepkeep'});
      await controller(writer: (root) => _Flaky(root, {_themePath})).apply(
        proj,
        [
          (_theme, [const FileChange.text(_themePath, 'x')]),
        ],
        inSync: {'flutter.icons'},
      );
      expect(ledger()['flutter.theme'], 'keepkeep');
      expect(ledger().containsKey('flutter.icons'), isTrue);
    });
  });

  group('apply: entries of generators the review did not have', () {
    test('are dropped when the ledger is written: they are left from '
        'another stack', () async {
      seed(applied: {'vite.tokens': 'deadbeef', 'readme': 'old00000'});
      final outcome = await controller().apply(
        proj,
        const [
          (_readme, [FileChange.text('README.md', 'x')]),
        ],
        reviewed: const {'readme', 'flutter.theme'},
      );
      expect(outcome.recorded, ['readme']);
      expect(ledger().keys, ['readme']);
    });

    test('an entry of a generator that was reviewed but held stays', () async {
      seed(applied: {'flutter.theme': 'deadbeef', 'next.icons': 'c0ffee00'});
      await controller().apply(
        proj,
        const [
          (_readme, [FileChange.text('README.md', 'x')]),
        ],
        reviewed: const {'readme', 'flutter.theme'},
        held: const {'flutter.theme'},
      );
      expect(ledger(), {
        'flutter.theme': 'deadbeef',
        'readme': palestra().fingerprintFor('readme'),
      });
    });

    test('without a review to compare with, nothing is dropped', () async {
      seed(applied: {'vite.tokens': 'deadbeef'});
      await controller().apply(proj, const [
        (_readme, [FileChange.text('README.md', 'x')]),
      ]);
      expect(ledger().keys, containsAll(['vite.tokens', 'readme']));
    });
  });

  group('apply: removals', () {
    test('an executed deletion is in written and in removed; a refused one '
        'is in failed and not in removed', () async {
      seed();
      File('$proj/src/app/favicon.ico')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0]);
      final outcome = await controller().apply(proj, [
        (
          _nextIcons,
          [
            FileChange.bytes('src/app/icon.png', _bytes(1)),
            const FileChange.delete('src/app/favicon.ico'),
          ],
        ),
      ]);
      expect(outcome.written, ['src/app/icon.png', 'src/app/favicon.ico']);
      expect(outcome.removed, ['src/app/favicon.ico']);

      File('$proj/src/app/favicon.ico').writeAsBytesSync([0]);
      final refused = await controller().apply(proj, [
        (_nextIcons, [const FileChange.delete('src/app/favicon.ico')]),
      ]);
      expect(refused.removed, isEmpty);
      expect(refused.failed, ['src/app/favicon.ico']);
    });
  });

  group('busy', () {
    test('the app hears when an apply starts and ends, and when a flow '
        'does', () async {
      seed();
      final heard = <bool>[];
      final c = controller(onBusyChanged: heard.add);
      expect(c.tryBegin(), isTrue);
      expect(heard, [true]);
      expect(c.tryBegin(), isFalse);
      expect(heard, [true], reason: 'a refused begin changes nothing');

      await c.apply(proj, [
        (_readme, [const FileChange.text('README.md', 'x')]),
      ]);
      expect(heard, [true], reason: 'busy already, still busy after an apply');
      expect(c.busy, isTrue);

      c.end();
      expect(heard, [true, false]);
    });

    test('an apply alone is busy while it runs', () async {
      seed();
      final heard = <bool>[];
      final gate = Completer<void>();
      final c = controller(
        writer: (root) => _Slow(root, gate),
        onBusyChanged: heard.add,
      );
      final run = c.apply(proj, [
        (_readme, [const FileChange.text('README.md', 'x')]),
      ]);
      await pumpEventQueue();
      expect(heard, [true]);
      gate.complete();
      await run;
      expect(heard, [true, false]);
    });

    test('the provider exposes it', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(brandApplyBusyProvider), isFalse);
      final c = container.read(brandApplyControllerProvider);
      c.tryBegin();
      expect(container.read(brandApplyBusyProvider), isTrue);
      c.end();
      expect(container.read(brandApplyBusyProvider), isFalse);
    });
  });

  group('apply: the code map hears about it', () {
    test(
      'wroteFile once per written path, absolute, none for a failure',
      () async {
        seed();
        await controller(writer: (root) => _Flaky(root, {'b.txt'})).apply(
          proj,
          [
            (
              _theme,
              [
                const FileChange.text(_themePath, 'x'),
                const FileChange.text('b.txt', 'y'),
                FileChange.bytes('c.png', _bytes(3)),
              ],
            ),
          ],
        );
        expect(told, [p.join(proj, _themePath), p.join(proj, 'c.png')]);
      },
    );

    test('a deletion is a change the map should hear too', () async {
      seed();
      File('$proj/src/app/favicon.ico')
        ..createSync(recursive: true)
        ..writeAsBytesSync([0]);
      await controller().apply(proj, [
        (
          _nextIcons,
          [
            FileChange.bytes('src/app/icon.png', _bytes(1)),
            const FileChange.delete('src/app/favicon.ico'),
          ],
        ),
      ]);
      expect(told, contains(p.join(proj, 'src/app/favicon.ico')));
      expect(exists('src/app/favicon.ico'), isFalse);
    });

    test('the provider\'s controller tells the app\'s SourceChanges', () async {
      seed();
      final container = ProviderContainer(
        overrides: [sourceChangesProvider.overrideWithValue(changes)],
      );
      addTearDown(container.dispose);
      await container.read(brandApplyControllerProvider).apply(proj, const [
        (_readme, [FileChange.text('README.md', 'x')]),
      ]);
      expect(told, [p.join(proj, 'README.md')]);
    });
  });

  group('apply: favicon.ico goes only with its icon.png', () {
    FileChange ico() => const FileChange.delete('src/app/favicon.ico');

    void seedIco() => File('$proj/src/app/favicon.ico')
      ..createSync(recursive: true)
      ..writeAsBytesSync([0]);

    test('icon.png written: the deletion follows, after it', () async {
      seed();
      seedIco();
      final outcome = await controller().apply(proj, [
        (_nextIcons, [ico(), FileChange.bytes('src/app/icon.png', _bytes(1))]),
      ]);
      expect(outcome.written, ['src/app/icon.png', 'src/app/favicon.ico']);
      expect(exists('src/app/favicon.ico'), isFalse);
      expect(exists('src/app/icon.png'), isTrue);
    });

    test('icon.png fails: the .ico stays, and the user is told why', () async {
      seed();
      seedIco();
      final outcome =
          await controller(
            writer: (root) => _Flaky(root, {'src/app/icon.png'}),
          ).apply(proj, [
            (
              _nextIcons,
              [FileChange.bytes('src/app/icon.png', _bytes(1)), ico()],
            ),
          ]);
      expect(exists('src/app/favicon.ico'), isTrue);
      expect(outcome.written, isEmpty);
      expect(outcome.failed, ['src/app/icon.png', 'src/app/favicon.ico']);
      expect(
        outcome.messages.where((m) => m.startsWith('src/app/favicon.ico')),
        [contains('icon.png')],
      );
      expect(outcome.recorded, isEmpty);
    });

    test(
      'the deletion without its icon.png in the selection is not done',
      () async {
        seed();
        seedIco();
        final outcome = await controller().apply(proj, [
          (_nextIcons, [ico()]),
        ]);
        expect(exists('src/app/favicon.ico'), isTrue);
        expect(outcome.failed, ['src/app/favicon.ico']);
        expect(outcome.messages.single, contains('solo insieme a'));
      },
    );

    test('another deletion is not tied to anything', () async {
      seed();
      File('$proj/old.txt').writeAsStringSync('x');
      final outcome = await controller().apply(proj, const [
        (_readme, [FileChange.delete('old.txt')]),
      ]);
      expect(outcome.written, ['old.txt']);
    });
  });

  group('apply: one at a time', () {
    test('a second apply while one runs writes nothing and says so', () async {
      seed();
      final gate = Completer<void>();
      late _Slow slow;
      final c = controller(writer: (root) => slow = _Slow(root, gate));
      final first = c.apply(proj, [
        (_theme, [const FileChange.text(_themePath, 'x')]),
      ]);
      await pumpEventQueue();
      expect(c.busy, isTrue);

      final second = await c.apply(proj, [
        (_readme, [const FileChange.text('README.md', 'y')]),
      ]);
      expect(second.written, isEmpty);
      expect(second.messages.single, contains('in corso'));
      expect(exists('README.md'), isFalse);
      expect(slow.calls, 1);

      gate.complete();
      final done = await first;
      expect(done.written, [_themePath]);
      expect(c.busy, isFalse);
    });

    test('a failing apply lets the next one in', () async {
      seed();
      final c = controller(writer: (root) => throw StateError('boom'));
      await expectLater(
        c.apply(proj, const [
          (_readme, [FileChange.text('README.md', 'y')]),
        ]),
        throwsStateError,
      );
      expect(c.busy, isFalse);
    });

    test('the flow guard lets one in at a time', () {
      final c = controller();
      expect(c.tryBegin(), isTrue);
      expect(c.busy, isTrue);
      expect(c.tryBegin(), isFalse);
      c.end();
      expect(c.busy, isFalse);
      expect(c.tryBegin(), isTrue);
    });
  });

  group('plan and brief', () {
    void flutterProject() {
      ProjectManifest(
        type: 'mobile',
        recipe: 'mobile.flutter',
        kind: ProjectKind.flutter,
        targets: const ['android'],
      ).save(proj);
    }

    test('no identity, no plan', () async {
      flutterProject();
      expect(await controller().plan(proj), isNull);
    });

    test('plans every generator that applies, the README among them', () async {
      flutterProject();
      seed();
      final plan = (await controller().plan(proj))!;
      final plans = plan.plans;
      expect(plan.identity.name, 'Palestra Pro');
      expect(plans.map((e) => e.$1.id), contains('readme'));
      expect(plans.map((e) => e.$1.id), contains('flutter.theme'));
      final theme = plans.firstWhere((e) => e.$1.id == 'flutter.theme').$2;
      expect(theme.changes.single.path, _themePath);
      expect(theme.changes.single.previous, isNull);
    });

    test(
      'the plan sees the ledger: an edited tokens file comes back',
      () async {
        flutterProject();
        final id = seed();
        File('$proj/$_themePath')
          ..createSync(recursive: true)
          ..writeAsStringSync('class Mine {}\n');
        // The ledger has never seen it: left alone, with a note.
        var theme = (await controller().plan(
          proj,
        ))!.plans.firstWhere((e) => e.$1.id == 'flutter.theme').$2;
        expect(theme.changes, isEmpty);
        expect(theme.notes.join(), contains(_themePath));
        // Now it has: the file is the Kit's, edited.
        service.save(
          proj,
          id.copyWith(
            applied: {'flutter.theme': id.fingerprintFor('flutter.theme')},
          ),
        );
        theme = (await controller().plan(
          proj,
        ))!.plans.firstWhere((e) => e.$1.id == 'flutter.theme').$2;
        expect(theme.changes.single.previous, 'class Mine {}\n');
      },
    );

    test('a PNG saved with saveLogo reaches the icons: the plan has the '
        'launcher icons at 48…192 px', () async {
      flutterProject();
      Directory(
        p.join(proj, 'android/app/src/main/res'),
      ).createSync(recursive: true);
      seed();
      expect(
        await service.saveLogo(
          proj,
          await drawnPng(512, 512),
          fileName: 'logo.png',
        ),
        isTrue,
      );

      // The app's controller and its own logo loader (no test seam): the
      // file saveLogo wrote, read and decoded.
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final plan = (await container
          .read(brandApplyControllerProvider)
          .plan(proj))!;
      final icons = plan.plans.firstWhere((e) => e.$1.id == 'flutter.icons').$2;
      const sizes = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144};
      final launcher = {
        for (final c in icons.changes)
          if (c.path.endsWith('/ic_launcher.png')) c.path: pngSize(c.bytes!),
      };
      expect(launcher, {
        for (final e in {...sizes, 'xxxhdpi': 192}.entries)
          'android/app/src/main/res/mipmap-${e.key}/ic_launcher.png': (
            width: e.value,
            height: e.value,
          ),
      });
      expect(icons.notes.join(' '), isNot(contains('Nessun logo PNG')));
      // And the review lists them as new rows.
      final rows = kitRows(plan.plans, plan.identity);
      expect(
        rows.where(
          (r) =>
              r.generator.id == 'flutter.icons' &&
              r.state == KitRowState.added &&
              r.path.endsWith('/ic_launcher.png'),
        ),
        hasLength(5),
      );
    });

    test('an app whose manifest says @mipmap/launcher_icon: Applica writes '
        'launcher_icon.png, leaves ic_launcher.png alone, and records '
        'flutter.icons for those files only', () async {
      flutterProject();
      const res = 'android/app/src/main/res';
      File(p.join(proj, 'android/app/src/main/AndroidManifest.xml'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '<manifest xmlns:android="http://schemas.android.com/apk/res/android">\n'
          '    <application\n'
          '        android:label="app"\n'
          '        android:icon="@mipmap/launcher_icon">\n'
          '    </application>\n'
          '</manifest>\n',
        );
      // The template's icon, which this app no longer uses.
      File(p.join(proj, '$res/mipmap-hdpi/ic_launcher.png'))
        ..createSync(recursive: true)
        ..writeAsBytesSync([1, 2, 3]);
      seed();
      expect(
        await service.saveLogo(
          proj,
          await drawnPng(512, 512),
          fileName: 'logo.png',
        ),
        isTrue,
      );

      final c = controller();
      final plan = (await c.plan(proj))!;
      final icons = plan.plans.firstWhere((e) => e.$1.id == 'flutter.icons').$2;
      const densities = ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'];
      final expected = [
        for (final d in densities) '$res/mipmap-$d/launcher_icon.png',
      ];
      expect(icons.changes.map((c) => c.path), expected);
      expect(icons.notes, isEmpty);

      final outcome = await c.apply(proj, [
        (_flutterIcons, icons.changes),
      ], planned: plan.identity);
      expect(outcome.failed, isEmpty, reason: outcome.messages.join('; '));
      expect(outcome.written, expected);
      expect(outcome.recorded, ['flutter.icons']);
      expect(
        ledger()['flutter.icons'],
        plan.identity.fingerprintFor('flutter.icons'),
      );
      for (final path in expected) {
        expect(exists(path), isTrue, reason: path);
      }
      for (final d in densities.where((d) => d != 'hdpi')) {
        expect(exists('$res/mipmap-$d/ic_launcher.png'), isFalse);
      }
      expect(
        File(
          p.join(proj, '$res/mipmap-hdpi/ic_launcher.png'),
        ).readAsBytesSync(),
        [1, 2, 3],
      );
    });

    test('the brief for a Flutter project wires BrandTokens and ends with '
        'the notes', () async {
      flutterProject();
      seed();
      final c = controller();
      final plans = (await c.plan(proj))!.plans;
      final brief = c.briefFor(
        proj,
        plans: plans,
        outcome: const KitApplyOutcome(
          written: [_themePath],
          notes: ['Una nota del Kit.'],
        ),
      )!;
      expect(brief, contains('BrandTokens.light()'));
      expect(brief, contains(_themePath));
      expect(brief.trimRight(), endsWith('- Una nota del Kit.'));
    });

    test('nothing written, no brief: there is nothing to wire yet', () async {
      flutterProject();
      seed();
      final c = controller();
      final plans = (await c.plan(proj))!.plans;
      expect(
        c.briefFor(
          proj,
          plans: plans,
          outcome: const KitApplyOutcome(
            failed: ['README.md'],
            messages: ['README.md: x'],
          ),
        ),
        isNull,
      );
      expect(
        c.briefFor(proj, plans: plans, outcome: const KitApplyOutcome()),
        isNull,
      );
    });

    test('the brief says what was written, what was removed and what was '
        'not written', () async {
      flutterProject();
      seed();
      final c = controller();
      final plans = (await c.plan(proj))!.plans;
      final brief = c.briefFor(
        proj,
        plans: plans,
        outcome: const KitApplyOutcome(
          written: [_themePath, 'old.txt'],
          removed: ['old.txt'],
          failed: ['README.md'],
          messages: ['README.md: modificato dopo la proposta'],
        ),
      )!;
      expect(brief, contains('ha appena scritto: $_themePath'));
      expect(brief, isNot(contains('ha appena scritto: $_themePath, old.txt')));
      expect(brief, contains('ha rimosso: old.txt'));
      expect(brief, contains('README.md'));
      expect(brief, contains('non ha scritto'));
    });

    group('the brief links the icons that are on disk', () {
      void staticSite() => ProjectManifest(
        type: 'site',
        recipe: 'site.static',
        kind: ProjectKind.web,
      ).save(proj);

      String briefAfter(KitPlan plan, List<String> written) =>
          controller().briefFor(
            proj,
            plans: plan.plans,
            outcome: KitApplyOutcome(written: written),
          )!;

      test('no logo: no favicon link (the Kit wrote no icon)', () async {
        staticSite();
        service.save(proj, palestra().copyWith(logo: null));
        final plan = (await controller().plan(proj))!;
        final brief = briefAfter(plan, ['README.md', 'css/brand.css']);
        expect(brief, contains('css/brand.css'));
        expect(brief, isNot(contains('favicon')));
      });

      test(
        'a new favicon.png the review left unticked is not linked',
        () async {
          staticSite();
          seed();
          expect(
            await service.saveLogo(
              proj,
              await drawnPng(64, 64),
              fileName: 'logo.png',
            ),
            isTrue,
          );
          final plan = (await controller().plan(proj))!;
          final icons = plan.plans.firstWhere((e) => e.$1.id == 'static.icons');
          expect(
            icons.$2.changes.map((c) => c.path),
            contains('public/favicon.png'),
          );
          expect(
            briefAfter(plan, ['README.md', 'css/brand.css']),
            isNot(contains('favicon.png')),
          );
          expect(
            briefAfter(plan, ['README.md', 'public/favicon.png']),
            contains('href="public/favicon.png"'),
          );
        },
      );

      test('a leftover favicon.svg proposed for deletion is not linked, '
          'kept or removed', () async {
        staticSite();
        // The Kit applied the icons before: the ledger has their entry.
        service.save(
          proj,
          palestra().copyWith(
            logo: null,
            applied: const {'static.icons': 'stalestal'},
          ),
        );
        File(p.join(proj, 'public/favicon.svg'))
          ..createSync(recursive: true)
          ..writeAsStringSync('<svg/>');
        final plan = (await controller().plan(proj))!;
        final icons = plan.plans.firstWhere((e) => e.$1.id == 'static.icons');
        expect(icons.$2.changes.single.delete, isTrue);
        expect(
          briefAfter(plan, ['README.md', 'css/brand.css']),
          isNot(contains('favicon.svg')),
        );
      });
    });

    // The brief's App Router folder is nextAppDir's on the project, the one
    // the generators wrote to and identityBlock names.
    group('Next: the folder of the project, not a guess', () {
      void nextProject(String file) {
        ProjectManifest(
          type: 'web',
          recipe: 'fullstack.next',
          kind: ProjectKind.node,
        ).save(proj);
        File(p.join(proj, file))
          ..createSync(recursive: true)
          ..writeAsStringSync('export default function X() {}\n');
      }

      Future<String> briefAfterReadme() async {
        service.save(proj, palestra().copyWith(logo: null));
        final c = controller();
        final plan = (await c.plan(proj))!;
        return c.briefFor(
          proj,
          plans: plan.plans,
          outcome: const KitApplyOutcome(written: ['README.md']),
        )!;
      }

      test('app/ in the root and only the README written: the app/ folder, '
          'as identityBlock says', () async {
        nextProject('app/page.tsx');
        final brief = await briefAfterReadme();
        // No brand.css written: no @import step, but the folder is app/.
        expect(brief, contains('la cartella del layout è app)'));
        expect(brief, isNot(contains('src/app')));
      });

      test('the Pages Router: no App Router step', () async {
        nextProject('pages/index.tsx');
        final brief = await briefAfterReadme();
        expect(brief, isNot(contains('globals.css')));
        expect(brief, isNot(contains('layout.tsx')));
        expect(brief, isNot(contains('src/app')));
        expect(brief, contains('pages/_app'));
      });

      test('the Pages Router in src/pages: _app.tsx there, no root '
          'pages/', () async {
        nextProject('src/pages/index.tsx');
        final brief = await briefAfterReadme();
        expect(brief, contains('In src/pages/_app.tsx'));
        expect(brief, contains('non creare una cartella pages/ nella radice'));
        expect(brief, isNot(contains('In pages/_app')));
      });
    });

    test('a SvelteKit project with no logo gets the SvelteKit brief from the '
        'generator\'s note', () async {
      ProjectManifest(
        type: 'web',
        recipe: 'adopted.node.vite',
        kind: ProjectKind.node,
      ).save(proj);
      File(p.join(proj, 'package.json')).writeAsStringSync(
        '{"devDependencies": {"@sveltejs/kit": "^2.0.0", "vite": "^5.0.0"}}',
      );
      service.save(proj, palestra().copyWith(logo: null));
      final c = controller();
      final plan = (await c.plan(proj))!;
      final brief = c.briefFor(
        proj,
        plans: plan.plans,
        outcome: KitApplyOutcome(
          written: const ['README.md', 'src/brand/tokens.css'],
          notes: [for (final (_, p) in plan.plans) ...p.notes],
        ),
      )!;
      expect(brief, contains('src/routes/+layout.svelte'));
      expect(brief, isNot(contains('main.tsx')));
      expect(brief, isNot(contains('index.html')));
    });

    test('a project of no known stack has no brief', () async {
      seed();
      final c = controller();
      final plans = (await c.plan(proj))!.plans;
      expect(
        c.briefFor(
          proj,
          plans: plans,
          outcome: const KitApplyOutcome(written: ['README.md']),
        ),
        isNull,
      );
    });
  });

  group('the logo the icons are made from', () {
    ProjectIdentity withPng() => palestra().copyWith(
      logo: const IdentityLogo(png: 'identity/logo.png', width: 64, height: 64),
    );

    test('a PNG in the project is read and decoded', () async {
      File(p.join(proj, '.brainiac/identity/logo.png'))
        ..createSync(recursive: true)
        ..writeAsBytesSync(await drawnPng(64, 64));
      final logo = await readProjectLogo(proj, withPng());
      expect((logo?.width, logo?.height), (64, 64));
    });

    test('a PNG behind a symbolic link is not read', () async {
      final outside = tempDir('outside');
      final theirs = File(p.join(outside.path, 'logo.png'))
        ..writeAsBytesSync(await drawnPng(64, 64));
      Directory(p.join(proj, '.brainiac/identity')).createSync(recursive: true);
      Link(p.join(proj, '.brainiac/identity/logo.png')).createSync(theirs.path);
      expect(await readProjectLogo(proj, withPng()), isNull);
    });
  });

  group('provider', () {
    test('the identity the app holds follows the ledger', () async {
      seed();
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sub = container.listen(projectIdentityProvider(proj), (_, _) {});
      expect(sub.read()!.applied, isEmpty);

      await container.read(brandApplyControllerProvider).apply(proj, const [
        (_readme, [FileChange.text('README.md', 'x')]),
      ]);

      expect(sub.read()!.applied.keys, ['readme']);
    });
  });
}
