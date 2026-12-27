// «Salva versione» drawn to PNG, every state, with made-up projects.
//
//   mkdir -p /abs/folder && HISTORY_PNG=/abs/folder \
//     flutter test test/features/dashboard/history/save_version_png_test.dart
//
// Without HISTORY_PNG the group is skipped.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/git_history/diff_model.dart';
import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/github/gh_publisher.dart';
import 'package:brainiac_plus/core/services/github/github_destination.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/dashboard/history/history_providers.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/save_version_dialog.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../dashboard_png.dart' show loadDashboardPngFonts;
import 'history_fakes.dart';

const _menu = '''
class Menu {
  final piatti = <Piatto>[];

  double totale() =>
      piatti.fold(0, (somma, p) => somma + p.prezzo);

  List<Piatto> delGiorno(DateTime oggi) => [
    for (final p in piatti)
      if (p.giorni.contains(oggi.weekday)) p,
  ];
}
''';

const _readme = '''
# Trattoria Aurora

Il sito della trattoria: menu del giorno, prenotazioni, contatti.

## Da fare

- [x] Prezzi dal foglio
- [ ] Foto dei piatti

| Giorno | Orario |
| --- | --- |
| Sabato | 12:00 - 23:30 |
''';

class _Publisher extends GhPublisher {
  _Publisher({this.origin = true, this.stderr})
    : super(
        gh: (_, _) async => const ProcessRunResult.ok(''),
        git: (_) async => const ProcessRunResult.failed('no'),
      );
  final bool origin;
  final String? stderr;

  ProcessRunResult get _answer => stderr == null
      ? const ProcessRunResult.ok('')
      : ProcessRunResult(exitCode: 1, stdout: '', stderr: stderr!);

  @override
  Future<OutgoingFacts> inspect(String root, {required bool first}) async =>
      OutgoingFacts(
        repo: ProjectRepo(
          isGitRoot: true,
          hasOrigin: origin,
          repo: origin ? 'aurora-dev/trattoria' : null,
        ),
        branch: 'menu-del-giorno',
        commits: [
          for (final s in const [
            'Menu del giorno e prezzi dal foglio',
            'Pagina delle prenotazioni',
            'Colori del Kit',
          ])
            OutgoingCommit(
              sha: 'abcdef1234',
              authorName: 'Aurora',
              authorEmail: 'aurora@example.org',
              committerEmail: 'aurora@example.org',
              subject: s,
            ),
        ],
      );

  @override
  Future<String?> publishRefusal(
    String root,
    String name,
    OutgoingFacts f,
  ) async => null;

  @override
  Future<ProcessRunResult> push(String root, String branch) async => _answer;

  @override
  Future<ProcessRunResult> publish(
    String root,
    String name, {
    required bool private,
  }) async => _answer;
}

WorkingChange _c(
  String path, {
  String code = ' M',
  bool secret = false,
  bool ignored = false,
}) => WorkingChange(
  path: path,
  code: code,
  untracked: code == '??',
  secret: secret,
  ignored: ignored,
);

GithubDestination _to(
  DestinationState state, {
  bool? isPrivate = true,
  String branch = 'menu-del-giorno',
  bool viaApp = true,
  bool canCreate = false,
  GhBranchPr? pr,
}) => GithubDestination(
  state: state,
  login: state == DestinationState.signedOut ? null : 'aurora-dev',
  viaApp: viaApp,
  repo: state == DestinationState.noRepository ? null : 'aurora-dev/trattoria',
  host: 'github.com',
  isPrivate: isPrivate,
  branch: branch,
  defaultBranch: 'main',
  canCreate: canCreate,
  pr: pr,
);

void main() {
  final out = Platform.environment['HISTORY_PNG'];
  late Directory home;
  late String root;

  HistoryFakes fakes(GithubDestination destination, {AheadBehind? ahead}) {
    const stats = [
      FileStat(path: 'README.md', added: 9, removed: 2),
      FileStat(path: 'lib/menu.dart', added: 6, removed: 1),
      FileStat(path: 'lib/prezzi.dart', added: 41, removed: 12),
      FileStat(path: 'lib/pagine/orari.dart', added: 0, removed: 58),
      FileStat(path: 'lib/pagine/prenota.dart', added: 124, removed: 0),
      FileStat(path: 'assets/insegna.png'),
      FileStat(path: '.gitignore', added: 2, removed: 0),
      FileStat(path: 'build/registro.txt', added: 310, removed: 12),
    ];
    return HistoryFakes(
      reader: FakeReader(
        branch: 'menu-del-giorno',
        ahead: ahead,
        commits: [commit('c1', 'Pagina delle prenotazioni')],
        changes: [
          _c('README.md'),
          _c('.gitignore'),
          _c('lib/menu.dart'),
          _c('lib/prezzi.dart'),
          _c('lib/pagine/prenota.dart', code: '??'),
          _c('lib/pagine/orari.dart', code: ' D'),
          _c('assets/insegna.png', code: '??'),
          _c('build/registro.txt', ignored: true),
          _c('.env', code: '??', secret: true),
        ],
        stats: {kWorkingTree: stats},
        saved: {'lib/pagine/orari.dart': '// Gli orari, com\'erano.\n'},
        diffs: {
          '$kWorkingTree:lib/menu.dart': parseUnifiedDiff(
            'diff --git a/lib/menu.dart b/lib/menu.dart\n'
            '--- a/lib/menu.dart\n+++ b/lib/menu.dart\n'
            '@@ -1,6 +1,11 @@\n class Menu {\n'
            '   final piatti = <Piatto>[];\n \n'
            '-  double totale() => 0;\n'
            '+  double totale() =>\n'
            '+      piatti.fold(0, (somma, p) => somma + p.prezzo);\n+\n'
            '+  List<Piatto> delGiorno(DateTime oggi) => [\n'
            '+    for (final p in piatti)\n'
            '+      if (p.giorni.contains(oggi.weekday)) p,\n'
            '+  ];\n }\n',
          ).single,
        },
      ),
      answer:
          'Menu del giorno e prezzi dal foglio\n\n'
          'La pagina mostra solo i piatti di oggi.\n'
          'Le prenotazioni hanno una pagina loro.',
    )..destination = () => destination;
  }

  Future<void> draw(
    WidgetTester t,
    String name,
    HistoryFakes f, {
    Future<void> Function()? act,
    bool publish = false,
    Size size = const Size(1280, 860),
    _Publisher? publisher,
  }) async {
    const frame = ValueKey('save.png');
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...f.overrides,
          historyPublisherProvider.overrideWithValue(publisher ?? _Publisher()),
        ],
        child: RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme.copyWith(
              textTheme: AppTheme.darkTheme.textTheme.apply(
                fontFamilyFallback: const ['GlyphFallback'],
              ),
            ),
            home: Scaffold(
              backgroundColor: HudTheme.background,
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      showSaveVersion(context, root, publish: publish),
                  child: const Text(
                    'apri',
                    style: TextStyle(color: Colors.transparent),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('apri'));
    await t.pumpAndSettle();
    await act?.call();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.runAsync(() async {
      final b = t.renderObject<RenderRepaintBoundary>(find.byKey(frame));
      final image = await b.toImage(pixelRatio: 1.5);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  group('save version PNG', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    setUpAll(() async {
      await loadDashboardPngFonts();
      // ✦ and ↓: the test engine has no fallback of its own.
      const glyphs = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf';
      if (File(glyphs).existsSync()) {
        final bytes = File(glyphs).readAsBytesSync();
        await (FontLoader(
          'GlyphFallback',
        )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      }
      home = Directory.systemTemp.createTempSync('save_png');
      root = '${home.path}/trattoria-aurora';
      void put(String path, String text) => File('$root/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
      put('lib/menu.dart', _menu);
      put('README.md', _readme);
      put('.env', 'CHIAVE=x\n');
    });
    tearDownAll(() => home.deleteSync(recursive: true));

    Future<void> tap(WidgetTester t, String key) async {
      final it = find.byKey(ValueKey(key));
      await t.ensureVisible(it);
      await t.pumpAndSettle();
      await t.tap(it);
      await t.pumpAndSettle();
    }

    final ready = _to(DestinationState.ready);

    testWidgets('choose', (t) => draw(t, '01-scegli', fakes(ready)));
    testWidgets(
      'search',
      (t) => draw(
        t,
        '02-cerca',
        fakes(ready),
        act: () =>
            t.enterText(find.byKey(const ValueKey('hist.save.search')), 'men'),
      ),
    );
    testWidgets(
      'menu',
      (t) => draw(
        t,
        '03-menu-file',
        fakes(ready),
        act: () => tap(t, 'hist.save.menu.lib/pagine/prenota.dart'),
      ),
    );
    testWidgets(
      'narrow',
      (t) => draw(
        t,
        '04-finestra-stretta',
        fakes(ready),
        size: const Size(620, 900),
      ),
    );
    testWidgets(
      'document',
      (t) => draw(
        t,
        '05-anteprima-documento',
        fakes(ready),
        act: () => tap(t, 'hist.save.open.lib/menu.dart'),
      ),
    );
    testWidgets(
      'changes',
      (t) => draw(
        t,
        '06-anteprima-modifiche-cerca',
        fakes(ready),
        act: () async {
          await tap(t, 'hist.save.open.lib/menu.dart');
          await tap(t, 'hist.preview.tab.changes');
          await t.enterText(
            find.byKey(const ValueKey('hist.preview.find')),
            'piatti',
          );
        },
      ),
    );
    testWidgets(
      'markdown',
      (t) => draw(
        t,
        '07-anteprima-impaginata',
        fakes(ready),
        act: () async {
          await tap(t, 'hist.save.open.README.md');
          await tap(t, 'hist.preview.tab.rendered');
        },
      ),
    );
    testWidgets(
      'deleted',
      (t) => draw(
        t,
        '08-anteprima-eliminato',
        fakes(ready),
        act: () => tap(t, 'hist.save.open.lib/pagine/orari.dart'),
      ),
    );
    testWidgets(
      'secret',
      (t) => draw(
        t,
        '09-anteprima-segreto',
        fakes(ready),
        act: () async {
          await t.enterText(
            find.byKey(const ValueKey('hist.save.search')),
            'env',
          );
          await t.pumpAndSettle();
          await tap(t, 'hist.save.open..env');
        },
      ),
    );

    for (final (name, d, ahead) in [
      ('10-github-privato', ready, null),
      (
        '11-github-pubblico',
        _to(DestinationState.ready, isPrivate: false, branch: 'main'),
        const AheadBehind(ahead: 2, behind: 0, upstream: 'origin/main'),
      ),
      (
        '12-github-da-aggiornare',
        ready,
        const AheadBehind(ahead: 0, behind: 3, upstream: 'origin/main'),
      ),
      ('13-github-accedi', _to(DestinationState.signedOut), null),
      (
        '14-github-nuovo-repository',
        _to(DestinationState.noRepository, viaApp: false, canCreate: true),
        null,
      ),
      ('15-github-nuovo-a-mano', _to(DestinationState.noRepository), null),
      (
        '16-github-app-senza-accesso',
        _to(DestinationState.appNotAllowed),
        null,
      ),
      ('17-github-sola-lettura', _to(DestinationState.readOnly), null),
      ('18-github-non-risponde', _to(DestinationState.unreachable), null),
    ]) {
      testWidgets(
        name,
        (t) => draw(t, name, fakes(d, ahead: ahead), publish: true),
      );
    }

    testWidgets(
      'confirm',
      (t) => draw(
        t,
        '19-conferma',
        fakes(ready),
        publish: true,
        act: () => tap(t, 'hist.save.ok'),
      ),
    );
    testWidgets(
      'confirm public',
      (t) => draw(
        t,
        '20-conferma-pubblico-nuovo',
        fakes(
          _to(DestinationState.noRepository, viaApp: false, canCreate: true),
        ),
        publish: true,
        publisher: _Publisher(origin: false),
        act: () async {
          await tap(t, 'hist.save.repoPublic');
          await tap(t, 'hist.save.ok');
        },
      ),
    );
    for (final (name, stderr) in [
      ('21-pubblicata', null),
      ('22-non-arrivata', 'fatal: Could not resolve host: github.com'),
    ]) {
      testWidgets(
        name,
        (t) => draw(
          t,
          name,
          fakes(ready),
          publish: true,
          publisher: _Publisher(stderr: stderr),
          act: () async {
            await tap(t, 'hist.save.ok');
            await tap(t, 'hist.publish.confirm');
          },
        ),
      );
    }
  }, skip: out == null ? 'set HISTORY_PNG=<folder> to draw them' : null);
}
