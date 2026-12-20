import 'dart:typed_data';

import 'package:brainiac_plus/core/services/brand_apply/brand_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/flutter_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/kit_review_rows.dart';
import 'package:brainiac_plus/core/services/brand_apply/readme_generator.dart';
import 'package:brainiac_plus/core/services/brand_apply/web_generators.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:flutter_test/flutter_test.dart';

import 'brand_test_support.dart';

const _theme = FlutterThemeGenerator();
const _readme = ReadmeGenerator();
const _nextIcons = NextIconsGenerator();
const _flutterIcons = FlutterIconsGenerator();

Uint8List _png() => Uint8List.fromList([1, 2, 3]);

/// [identity] with the ledger saying [id] was applied from [from] (the
/// identity as it was then): up to date when [from] fingerprints like it
/// does now.
ProjectIdentity ledgerOf(
  ProjectIdentity identity,
  String id, {
  ProjectIdentity? from,
}) => identity.copyWith(
  applied: {...identity.applied, id: (from ?? identity).fingerprintFor(id)},
);

void main() {
  final identity = palestra();
  final moved = identity.copyWith(accent: hex('#00FF00'));

  group('kitRowState', () {
    test('a file that is not there yet is «nuovo», whatever the ledger', () {
      final applied = ledgerOf(identity, 'flutter.theme');
      for (final id in [null, identity, applied]) {
        expect(
          kitRowState(
            _theme,
            const FileChange.text('lib/brand/brand_tokens.dart', 'x'),
            id,
          ),
          KitRowState.added,
        );
      }
      expect(
        kitRowState(
          _flutterIcons,
          FileChange.bytes('web/favicon.png', _png()),
          ledgerOf(identity, 'flutter.icons'),
        ),
        KitRowState.added,
      );
    });

    test('a binary file that is there and differs, or cannot be read, is '
        '«sovrascrivo», whatever the ledger', () {
      final change = FileChange.bytes('web/favicon.png', _png(), existed: true);
      for (final id in [null, identity, ledgerOf(identity, 'flutter.icons')]) {
        expect(kitRowState(_flutterIcons, change, id), KitRowState.overwrite);
        expect(
          kitRowState(
            _flutterIcons,
            change,
            id,
            currentBytes: (_) => Uint8List.fromList([9, 9]),
          ),
          KitRowState.overwrite,
        );
        expect(
          kitRowState(_flutterIcons, change, id, currentBytes: (_) => null),
          KitRowState.overwrite,
        );
      }
    });

    test('a binary file byte for byte what is on disk is «identico»', () {
      final change = FileChange.bytes('web/favicon.png', _png(), existed: true);
      String? asked;
      expect(
        kitRowState(
          _flutterIcons,
          change,
          identity,
          currentBytes: (path) {
            asked = path;
            return Uint8List.fromList([1, 2, 3]);
          },
        ),
        KitRowState.identical,
      );
      expect(asked, 'web/favicon.png');
    });

    test(
      'a new binary file is never «identico», and the disk is not asked',
      () {
        var asked = false;
        expect(
          kitRowState(
            _flutterIcons,
            FileChange.bytes('web/favicon.png', _png()),
            identity,
            currentBytes: (_) {
              asked = true;
              return _png();
            },
          ),
          KitRowState.added,
        );
        expect(asked, isFalse);
      },
    );

    test('a text file whose new text is the current text is «identico», '
        'header or not', () {
      for (final text in ['// $kitHeaderText\nsame', 'same']) {
        for (final id in [null, ledgerOf(identity, 'flutter.theme')]) {
          expect(
            kitRowState(
              _theme,
              FileChange.text(
                'lib/brand/brand_tokens.dart',
                text,
                previous: text,
              ),
              id,
            ),
            KitRowState.identical,
          );
        }
      }
      expect(
        kitRowState(
          _readme,
          const FileChange.text('README.md', 'same', previous: 'same'),
          ledgerOf(identity, 'readme'),
        ),
        KitRowState.identical,
      );
    });

    test('a text file the ledger never saw is «sovrascrivo»', () {
      const change = FileChange.text(
        'lib/brand/brand_tokens.dart',
        'new',
        previous: '// $kitHeaderText\nold',
      );
      expect(kitRowState(_theme, change, null), KitRowState.overwrite);
      expect(kitRowState(_theme, change, identity), KitRowState.overwrite);
      // An entry of another generator is no entry of this one.
      expect(
        kitRowState(_theme, change, ledgerOf(identity, 'readme')),
        KitRowState.overwrite,
      );
    });

    test('the identity moved on since the last write: «sovrascrivo» — the '
        'difference is the new identity', () {
      const change = FileChange.text(
        'lib/brand/brand_tokens.dart',
        'new',
        previous: '// $kitHeaderText\nold',
      );
      final stale = ledgerOf(moved, 'flutter.theme', from: identity);
      expect(kitRowState(_theme, change, stale), KitRowState.overwrite);
    });

    test('a file that carries the Kit header is never «salto»: edited under '
        'it or not, current ledger or not, it is «sovrascrivo»', () {
      const change = FileChange.text(
        'lib/brand/brand_tokens.dart',
        'new',
        previous: '// $kitHeaderText\nedited',
      );
      for (final id in [
        null,
        identity,
        ledgerOf(identity, 'flutter.theme'),
        ledgerOf(moved, 'flutter.theme', from: identity),
      ]) {
        expect(kitRowState(_theme, change, id), KitRowState.overwrite);
      }
      // Also the tokens of the web stacks, with their own paths.
      for (final (generator, path) in [
        (const ViteTokensGenerator() as BrandGenerator, 'src/brand/tokens.css'),
        (const NextTokensGenerator(), 'src/app/brand.css'),
        (const AstroTokensGenerator(), 'src/styles/brand.css'),
        (const StaticTokensGenerator(), 'css/brand.css'),
      ]) {
        expect(
          kitRowState(
            generator,
            FileChange.text(
              path,
              'new',
              previous: '/* $kitHeaderText */\nedited',
            ),
            ledgerOf(identity, generator.id),
          ),
          KitRowState.overwrite,
          reason: generator.id,
        );
      }
    });

    test('the README region edited since the last write is «salto»; the '
        'README of an identity that moved is not', () {
      const change = FileChange.text('README.md', 'new', previous: 'old');
      expect(
        kitRowState(_readme, change, ledgerOf(identity, 'readme')),
        KitRowState.skipped,
      );
      expect(
        kitRowState(_readme, change, ledgerOf(moved, 'readme', from: identity)),
        KitRowState.overwrite,
      );
      expect(kitRowState(_readme, change, identity), KitRowState.overwrite);
    });

    test('a README edited since the last write stays «salto» after a PNG '
        'swap: the region names the path, which did not move', () {
      const logo = IdentityLogo(
        png: 'identity/logo.png',
        width: 512,
        height: 512,
        pngDigest: 'aaaaaaaa',
      );
      final before = identity.copyWith(logo: logo);
      final swapped = ledgerOf(
        identity.copyWith(logo: logo.copyWith(pngDigest: 'bbbbbbbb')),
        'readme',
        from: before,
      );
      expect(
        kitRowState(
          _readme,
          const FileChange.text(
            'README.md',
            'region\n',
            previous: 'region, edited\n',
          ),
          swapped,
        ),
        KitRowState.skipped,
      );
    });

    test('web/manifest.json edited since the last write is «salto»; that of '
        'an identity that moved is not', () {
      const change = FileChange.text(
        'web/manifest.json',
        '{"new":1}',
        previous: '{"old":1}',
      );
      expect(
        kitRowState(_flutterIcons, change, ledgerOf(identity, 'flutter.icons')),
        KitRowState.skipped,
      );
      expect(
        kitRowState(
          _flutterIcons,
          change,
          // The icons do not read the accent: a new primary is what moves
          // their fingerprint.
          ledgerOf(
            identity.copyWith(primary: hex('#112233')),
            'flutter.icons',
            from: identity,
          ),
        ),
        KitRowState.overwrite,
      );
      expect(
        kitRowState(_flutterIcons, change, identity),
        KitRowState.overwrite,
      );
    });

    test('a Kit-owned file that lost its header is «salto», whatever the '
        'ledger says', () {
      const change = FileChange.text(
        'lib/brand/brand_tokens.dart',
        'new',
        previous: 'class BrandTokens { /* mine */ }',
      );
      for (final id in [
        null,
        ledgerOf(moved, 'flutter.theme', from: identity),
        ledgerOf(identity, 'flutter.theme'),
      ]) {
        expect(kitRowState(_theme, change, id), KitRowState.skipped);
      }
    });

    test('the Kit-owned path is the one the generator planned, not the one '
        'in the map: app/brand.css of a Next project without src/', () {
      const change = FileChange.text(
        'app/brand.css',
        'new',
        previous: '.mine { color: red; }',
      );
      final stale = ledgerOf(moved, 'next.tokens', from: identity);
      expect(
        kitRowState(const NextTokensGenerator(), change, stale),
        KitRowState.skipped,
      );
      // And with its header it is the Kit's, to overwrite.
      expect(
        kitRowState(
          const NextTokensGenerator(),
          const FileChange.text(
            'app/brand.css',
            'new',
            previous: '/* $kitHeaderText */\nold',
          ),
          stale,
        ),
        KitRowState.overwrite,
      );
    });

    test('a deletion is «cancello»', () {
      expect(
        kitRowState(
          _nextIcons,
          const FileChange.delete('src/app/favicon.ico'),
          identity,
        ),
        KitRowState.delete,
      );
    });

    test('the labels', () {
      expect(KitRowState.added.label, 'nuovo');
      expect(KitRowState.overwrite.label, 'sovrascrivo');
      expect(KitRowState.delete.label, 'cancello');
      expect(KitRowState.identical.label, 'identico');
      expect(
        KitRowState.skipped.label,
        'salto perché modificato dopo l\'ultima applicazione',
      );
    });
  });

  group('deletionPartner', () {
    test('favicon.ico goes with the icon.png beside it', () {
      expect(
        deletionPartner(const FileChange.delete('src/app/favicon.ico')),
        'src/app/icon.png',
      );
      expect(
        deletionPartner(const FileChange.delete('app/favicon.ico')),
        'app/icon.png',
      );
      expect(
        deletionPartner(const FileChange.delete('favicon.ico')),
        'icon.png',
      );
    });

    test('nothing else is tied, and nothing that is not a deletion', () {
      expect(
        deletionPartner(const FileChange.delete('src/app/other.ico')),
        isNull,
      );
      expect(
        deletionPartner(const FileChange.text('src/app/favicon.ico', 'x')),
        isNull,
      );
    });
  });

  group('kitRows', () {
    final nextPlan = KitProposal(
      changes: [
        FileChange.bytes('src/app/icon.png', _png()),
        FileChange.bytes('src/app/apple-icon.png', _png()),
        const FileChange.delete('src/app/favicon.ico'),
      ],
    );

    test('one row per change, in the order of the plans', () {
      final rows = kitRows([
        (
          _readme,
          const KitProposal(changes: [FileChange.text('README.md', 'x')]),
        ),
        (_nextIcons, nextPlan),
      ], identity);
      expect(
        [for (final r in rows) r.path],
        [
          'README.md',
          'src/app/icon.png',
          'src/app/apple-icon.png',
          'src/app/favicon.ico',
        ],
      );
      expect(rows.map((r) => r.generator.id), [
        'readme',
        'next.icons',
        'next.icons',
        'next.icons',
      ]);
    });

    test('«salto» rows start unticked, everything else ticked', () {
      final rows = kitRows([
        (
          _theme,
          const KitProposal(
            changes: [
              FileChange.text(
                'lib/brand/brand_tokens.dart',
                'x',
                previous: 'mine',
              ),
            ],
          ),
        ),
        (_nextIcons, nextPlan),
      ], identity);
      expect(
        [for (final r in rows) r.tickedByDefault],
        [false, true, true, true],
      );
      expect(rows.first.state, KitRowState.skipped);
    });

    test('the deletion knows the row of its icon.png', () {
      final rows = kitRows([(_nextIcons, nextPlan)], identity);
      expect(rows[2].partner, 0);
      expect(rows[0].partner, isNull);
      expect(rows[1].partner, isNull);
    });

    test('a deletion whose icon.png is not in the plan stands alone', () {
      final rows = kitRows([
        (
          _nextIcons,
          const KitProposal(
            changes: [FileChange.delete('src/app/favicon.ico')],
          ),
        ),
      ], identity);
      expect(rows.single.partner, isNull);
    });

    test('an icon.png of another generator is no partner', () {
      final rows = kitRows([
        (
          _flutterIcons,
          KitProposal(changes: [FileChange.bytes('src/app/icon.png', _png())]),
        ),
        (
          _nextIcons,
          const KitProposal(
            changes: [FileChange.delete('src/app/favicon.ico')],
          ),
        ),
      ], identity);
      expect(rows.last.partner, isNull);
    });

    test('no identity at all: nothing is «salto»', () {
      final rows = kitRows([
        (
          _readme,
          const KitProposal(
            changes: [FileChange.text('README.md', 'x', previous: 'y')],
          ),
        ),
      ], null);
      expect(rows.single.state, KitRowState.overwrite);
    });
  });

  group('kitSelected', () {
    final plans = [
      (
        _readme,
        const KitProposal(changes: [FileChange.text('README.md', 'x')]),
      ),
      (
        _nextIcons,
        KitProposal(
          changes: [
            FileChange.bytes('src/app/icon.png', _png()),
            FileChange.bytes('src/app/apple-icon.png', _png()),
            const FileChange.delete('src/app/favicon.ico'),
          ],
        ),
      ),
    ];

    List<String> paths(List<(BrandGenerator, List<FileChange>)> sel) => [
      for (final (_, changes) in sel)
        for (final c in changes) c.path,
    ];

    test('the ticked rows, grouped by generator, in order', () {
      final rows = kitRows(plans, identity);
      final sel = kitSelected(rows, {0, 1, 2, 3});
      expect(sel.map((e) => e.$1.id), ['readme', 'next.icons']);
      expect(paths(sel), [
        'README.md',
        'src/app/icon.png',
        'src/app/apple-icon.png',
        'src/app/favicon.ico',
      ]);
    });

    test('an unticked row is left out, a generator with none ticked too', () {
      final rows = kitRows(plans, identity);
      final sel = kitSelected(rows, {1});
      expect(sel.map((e) => e.$1.id), ['next.icons']);
      expect(paths(sel), ['src/app/icon.png']);
      expect(kitSelected(rows, {}), isEmpty);
    });

    test('unticking icon.png takes favicon.ico out with it, though it stays '
        'ticked', () {
      final rows = kitRows(plans, identity);
      final sel = kitSelected(rows, {0, 2, 3});
      expect(paths(sel), ['README.md', 'src/app/apple-icon.png']);
    });

    test('favicon.ico alone ticked with icon.png is a real deletion', () {
      final rows = kitRows(plans, identity);
      expect(paths(kitSelected(rows, {1, 3})), [
        'src/app/icon.png',
        'src/app/favicon.ico',
      ]);
      // And unticked on its own, it stays.
      expect(paths(kitSelected(rows, {1})), ['src/app/icon.png']);
    });
  });

  group('kitRows: «identico»', () {
    test('a row the disk already has starts unticked, a different one '
        'ticked', () {
      final rows = kitRows(
        [
          (
            _flutterIcons,
            KitProposal(
              changes: [
                FileChange.bytes('web/a.png', _png(), existed: true),
                FileChange.bytes(
                  'web/b.png',
                  Uint8List.fromList([7]),
                  existed: true,
                ),
                FileChange.bytes('web/c.png', _png()),
              ],
            ),
          ),
        ],
        identity,
        currentBytes: (path) => path == 'web/c.png' ? null : _png(),
      );
      expect(
        [for (final r in rows) r.state],
        [KitRowState.identical, KitRowState.overwrite, KitRowState.added],
      );
      expect([for (final r in rows) r.tickedByDefault], [false, true, true]);
    });

    test('without a way to read the disk nothing is «identico»', () {
      final rows = kitRows([
        (
          _flutterIcons,
          KitProposal(
            changes: [FileChange.bytes('web/a.png', _png(), existed: true)],
          ),
        ),
      ], identity);
      expect(rows.single.state, KitRowState.overwrite);
    });
  });

  group('kitLedgerHints', () {
    KitRow row(BrandGenerator g, KitRowState state, [int? partner]) => KitRow(
      generator: g,
      change: FileChange.bytes('f${state.name}', _png(), existed: true),
      state: state,
      partner: partner,
    );

    test('everything written: nothing held, nothing in sync on its own', () {
      final rows = [
        row(_flutterIcons, KitRowState.overwrite),
        row(_flutterIcons, KitRowState.added),
      ];
      final hints = kitLedgerHints(rows, {0, 1});
      expect(hints.held, isEmpty);
      expect(hints.inSync, isEmpty);
    });

    test('a normal row left unticked holds its generator', () {
      final rows = [
        row(_flutterIcons, KitRowState.overwrite),
        row(_flutterIcons, KitRowState.overwrite),
        row(_theme, KitRowState.overwrite),
      ];
      final hints = kitLedgerHints(rows, {0, 2});
      expect(hints.held, {'flutter.icons'});
    });

    test('a «salto» left unticked holds its generator: the user keeps the '
        'file, the chip stays stale', () {
      final rows = [
        row(_theme, KitRowState.skipped),
        row(_readme, KitRowState.overwrite),
      ];
      final hints = kitLedgerHints(rows, {1});
      expect(hints.held, {'flutter.theme'});
    });

    test('«identico» rows left unticked hold nothing', () {
      final rows = [
        row(_flutterIcons, KitRowState.overwrite),
        row(_flutterIcons, KitRowState.identical),
        row(_flutterIcons, KitRowState.identical),
      ];
      final hints = kitLedgerHints(rows, {0});
      expect(hints.held, isEmpty);
    });

    test('a generator whose rows are all «identico» is in sync: its ledger '
        'moves though nothing is written', () {
      final rows = [
        row(_flutterIcons, KitRowState.identical),
        row(_flutterIcons, KitRowState.identical),
        row(_theme, KitRowState.skipped),
      ];
      final hints = kitLedgerHints(rows, {});
      expect(hints.inSync, {'flutter.icons'});
      expect(hints.held, {'flutter.theme'});
    });

    test('a deletion dropped because its icon.png is unticked is a row left '
        'out: it holds the generator', () {
      final rows = [
        row(_nextIcons, KitRowState.identical),
        KitRow(
          generator: _nextIcons,
          change: const FileChange.delete('src/app/favicon.ico'),
          state: KitRowState.delete,
          partner: 0,
        ),
      ];
      // The deletion is ticked, its icon.png is not.
      final hints = kitLedgerHints(rows, {1});
      expect(hints.held, {'next.icons'});
      expect(hints.inSync, isEmpty);
    });

    test('a generator with a row written and another «identico»: neither '
        'held nor in sync, just recorded by the writer', () {
      final rows = [
        row(_theme, KitRowState.overwrite),
        row(_theme, KitRowState.identical),
      ];
      final hints = kitLedgerHints(rows, {0});
      expect(hints.held, isEmpty);
      expect(hints.inSync, isEmpty);
    });
  });

  group('a leftover favicon.svg proposed for deletion', () {
    const vite = ViteIconsGenerator();
    final plans = [
      (
        vite,
        KitProposal(
          changes: [
            FileChange.bytes('public/favicon.png', _png(), existed: true),
            const FileChange.delete('public/favicon.svg', suggested: true),
          ],
        ),
      ),
    ];

    test('starts unticked: it may be a file of the user\'s', () {
      final rows = kitRows(plans, identity, currentBytes: (_) => _png());
      expect(rows[1].state, KitRowState.delete);
      expect([for (final r in rows) r.tickedByDefault], [false, false]);
    });

    test('left unticked it holds nothing: the user chose to keep it', () {
      final rows = kitRows(plans, identity, currentBytes: (_) => _png());
      final hints = kitLedgerHints(rows, const {});
      expect(hints.held, isEmpty);
      expect(hints.inSync, {'vite.icons'});
    });

    test('another deletion still starts ticked', () {
      final rows = kitRows([
        (
          _nextIcons,
          KitProposal(
            changes: [
              FileChange.bytes('src/app/icon.png', _png()),
              const FileChange.delete('src/app/favicon.ico'),
            ],
          ),
        ),
      ], identity);
      expect(rows[1].tickedByDefault, isTrue);
    });
  });

  group('kitLedgerHints: a generator with nothing to propose', () {
    final stale = identity.copyWith(applied: {'flutter.icons': 'stalestal'});

    test('no changes, no notes and a stale entry: in sync, so the entry '
        'catches up', () {
      final hints = kitLedgerHints(
        const [],
        const {},
        plans: [(_flutterIcons, const KitProposal())],
        identity: stale,
      );
      expect(hints.inSync, {'flutter.icons'});
      expect(hints.held, isEmpty);
    });

    test('an entry already current, or none at all: nothing to record', () {
      for (final id in [identity, ledgerOf(identity, 'flutter.icons')]) {
        final hints = kitLedgerHints(
          const [],
          const {},
          plans: [(_flutterIcons, const KitProposal())],
          identity: id,
        );
        expect(hints.inSync, isEmpty, reason: '${id.applied}');
      }
    });

    test('a note — its own, or one another generator said first — is '
        'something left undone: not in sync', () {
      for (final proposal in const [
        KitProposal(notes: ['src è un collegamento simbolico: non toccato.']),
        KitProposal(
          repeated: ['src è un collegamento simbolico: non toccato.'],
        ),
      ]) {
        final hints = kitLedgerHints(
          const [],
          const {},
          plans: [(_flutterIcons, proposal)],
          identity: stale,
        );
        expect(hints.inSync, isEmpty);
      }
    });

    test('without the identity nothing is known to be stale', () {
      final hints = kitLedgerHints(
        const [],
        const {},
        plans: [(_flutterIcons, const KitProposal())],
      );
      expect(hints.inSync, isEmpty);
    });
  });

  group('round D: the ledger moves when it has to, and only then', () {
    const statics = StaticIconsGenerator();
    final stale = identity.copyWith(applied: {'static.icons': 'stalestal'});

    test('nothing but the no-PNG note, and nothing left on disk: in sync, so '
        'the entry of a logo removed after an Applica catches up', () {
      for (final proposal in const [
        KitProposal(notes: [noPngLogoNote]),
        KitProposal(repeated: [noPngLogoNote]),
      ]) {
        final hints = kitLedgerHints(
          const [],
          const {},
          plans: [(statics, proposal)],
          identity: stale,
        );
        expect(hints.inSync, {'static.icons'});
      }
    });

    test('the no-PNG note with another one: not in sync', () {
      final hints = kitLedgerHints(
        const [],
        const {},
        plans: [
          (
            statics,
            const KitProposal(
              notes: [noPngLogoNote, 'public è un collegamento: non toccato.'],
            ),
          ),
        ],
        identity: stale,
      );
      expect(hints.inSync, isEmpty);
    });

    test('a Kit icon offered for deletion and left unticked holds nothing: '
        'in sync', () {
      final plans = [
        (
          statics,
          const KitProposal(
            changes: [FileChange.delete('public/favicon.png', suggested: true)],
            notes: [noPngLogoNote],
          ),
        ),
      ];
      final rows = kitRows(plans, stale);
      expect(rows.single.tickedByDefault, isFalse);
      final hints = kitLedgerHints(
        rows,
        const {},
        plans: plans,
        identity: stale,
      );
      expect(hints.held, isEmpty);
      expect(hints.inSync, {'static.icons'});
    });

    test(
      'all «identico» with the entry already current: nothing to record',
      () {
        final current = ledgerOf(identity, 'readme');
        final rows = [
          KitRow(
            generator: _readme,
            change: const FileChange.text('README.md', 'x', previous: 'x'),
            state: KitRowState.identical,
          ),
        ];
        expect(
          kitLedgerHints(rows, const {}, identity: current).inSync,
          isEmpty,
        );
        // Missing or stale, the entry catches up.
        expect(kitLedgerHints(rows, const {}, identity: identity).inSync, {
          'readme',
        });
        expect(
          kitLedgerHints(
            rows,
            const {},
            identity: identity.copyWith(applied: {'readme': 'stalestal'}),
          ).inSync,
          {'readme'},
        );
      },
    );
  });

  group('staleIdenticalRows', () {
    List<KitRow> rowsOf(List<FileChange> changes) => [
      for (final c in changes)
        KitRow(generator: _readme, change: c, state: KitRowState.identical),
    ];

    List<int> stale(
      List<KitRow> rows, {
      String? Function(String)? text,
      Uint8List? Function(String)? bytes,
    }) => staleIdenticalRows(
      rows,
      currentText: text ?? (_) => null,
      currentBytes: bytes ?? (_) => null,
    );

    test('a text row whose file still holds the Kit text is not stale', () {
      final rows = rowsOf([
        const FileChange.text('README.md', 'same\n', previous: 'same\n'),
      ]);
      expect(stale(rows, text: (_) => 'same\n'), isEmpty);
    });

    test('a text row whose file changed since the plan is stale', () {
      final rows = rowsOf([
        const FileChange.text('README.md', 'same\n', previous: 'same\n'),
      ]);
      expect(stale(rows, text: (_) => 'edited\n'), [0]);
    });

    test('a file that is gone is no longer «identico»', () {
      final rows = rowsOf([
        const FileChange.text('README.md', 'same\n', previous: 'same\n'),
        FileChange.bytes('web/a.png', _png(), existed: true),
      ]);
      expect(stale(rows), [0, 1]);
    });

    test('a binary row is judged on the bytes now on disk', () {
      final rows = rowsOf([
        FileChange.bytes('web/a.png', _png(), existed: true),
        FileChange.bytes('web/b.png', _png(), existed: true),
      ]);
      expect(
        stale(
          rows,
          bytes: (path) =>
              path == 'web/a.png' ? _png() : Uint8List.fromList([9]),
        ),
        [1],
      );
    });

    test('rows that were not «identico» are left alone', () {
      final rows = [
        KitRow(
          generator: _readme,
          change: const FileChange.text(
            'README.md',
            'new\n',
            previous: 'old\n',
          ),
          state: KitRowState.overwrite,
        ),
      ];
      expect(stale(rows), isEmpty);
    });
  });

  group('pngSize', () {
    Uint8List header(int w, int h) => pngHeaderBytes(w, h);

    test('reads the size from the header', () {
      expect(pngSize(header(192, 192)), (width: 192, height: 192));
      expect(pngSize(header(512, 48)), (width: 512, height: 48));
    });

    test('anything that is not a PNG with a size has none', () {
      expect(pngSize(Uint8List(0)), isNull);
      expect(pngSize(Uint8List.fromList([1, 2, 3])), isNull);
      expect(pngSize(header(0, 10)), isNull);
      expect(pngSize(header(10, 0)), isNull);
      final jpeg = Uint8List(33)..setRange(0, 3, [0xFF, 0xD8, 0xFF]);
      expect(pngSize(jpeg), isNull);
    });
  });
}
