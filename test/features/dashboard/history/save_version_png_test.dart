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
import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/git_host_api.dart';
import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/github/gh_publisher.dart';
import 'package:brainiac_plus/core/services/github/github_destination.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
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
import '../../../core/git_hosts/fake_git_host.dart';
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
  Future<String?> firstPushRefusal(String root, OutgoingFacts f) async => null;

  @override
  Future<ProcessRunResult> connectTo(String root, Uri remote) async =>
      const ProcessRunResult.ok('');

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

PublishDestination _to(
  DestinationState state, {
  PublishPlace place = PublishPlace.github,
  RepoVisibility? visibility = RepoVisibility.private,
  String branch = 'menu-del-giorno',
  bool viaApp = true,
  bool canCreate = false,
  GitHostRequest? request,
  bool overSsh = false,
  bool noOrigin = false,
}) => PublishDestination(
  state: state,
  login:
      state == DestinationState.signedOut || state == DestinationState.elsewhere
      ? null
      : 'aurora-dev',
  viaApp: viaApp,
  place: place,
  repo: state == DestinationState.noRepository || noOrigin
      ? null
      : place.isGithub
      ? 'aurora-dev/trattoria'
      : 'studio/siti/trattoria',
  page: place.server?.at('studio/siti/trattoria'),
  host: place.server?.base.host ?? 'github.com',
  overSsh: overSsh,
  // Only a service that shows the repository says who reads it.
  visibility: switch (state) {
    DestinationState.ready ||
    DestinationState.readOnly ||
    DestinationState.archived => visibility,
    _ => null,
  },
  branch: branch,
  defaultBranch: 'main',
  canCreate: canCreate,
  request: request,
  owners: !place.isGithub && canCreate
      ? const [
          GitHostOwner(path: 'aurora-dev', isPerson: true),
          GitHostOwner(path: 'studio', groupId: 3),
          GitHostOwner(path: 'studio/siti', groupId: 4),
        ]
      : const [],
);

final _studio = PublishPlace.host(
  GitServer.parse('git.studio-aurora.example'),
  GitHostKind.gitlab,
);
final _gitlabCom = PublishPlace.host(GitServer.gitlabCom, GitHostKind.gitlab);
final _codeberg = PublishPlace.host(
  GitServer.parse('codeberg.org'),
  GitHostKind.gitea,
);
final _forge = PublishPlace.host(
  GitServer.parse('git.casa.example'),
  GitHostKind.other,
);

GitHostAccount _account(PublishPlace p) => GitHostAccount(
  kind: p.kind!,
  server: p.server!,
  username: 'aurora-dev',
  userId: 7,
  token: 'x',
  scopes: const ['api'],
);

Map<String, Object?> _project(String path) => {
  'id': 3,
  'path_with_namespace': path,
  'web_url': '${_studio.server!.at(path)}',
  'visibility': 'internal',
  'default_branch': 'main',
  'permissions': {
    'project_access': {'access_level': 40},
  },
};

void main() {
  final out = Platform.environment['HISTORY_PNG'];
  late Directory home;
  late String root;

  HistoryFakes fakes(PublishDestination destination, {AheadBehind? ahead}) {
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
          ghAuthProvider.overrideWith(
            (ref) async =>
                const GhAuth(installed: true, activeLogin: 'aurora-dev'),
          ),
          githubOpenUrlProvider.overrideWithValue((_) async => true),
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
    for (final e in find.byType(Image).evaluate()) {
      await t.runAsync(() => precacheImage((e.widget as Image).image, e));
    }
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
        _to(
          DestinationState.ready,
          visibility: RepoVisibility.public,
          branch: 'main',
        ),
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

    // GitLab, Gitea and the servers of one's own.
    HistoryFakes on(
      PublishPlace place,
      PublishDestination d, {
      AheadBehind? ahead,
      bool fresh = false,
      bool connected = true,
    }) =>
        fakes(_to(DestinationState.noRepository, canCreate: true), ahead: ahead)
          ..places = fresh
              ? [PublishPlace.github, _studio, _gitlabCom, _codeberg, _forge]
              : [place]
          ..accounts = connected
              ? [
                  for (final p in [_studio, _codeberg, _forge]) _account(p),
                ]
              : const []
          ..there = {place: () => d};

    String key(PublishPlace p) => 'hist.save.where.${p.server!.label}';
    PublishDestination made(PublishPlace p, {bool canCreate = true}) =>
        _to(DestinationState.noRepository, place: p, canCreate: canCreate);

    testWidgets(
      'project on GitLab',
      (t) => draw(
        t,
        '30-gitlab-pronto',
        on(_studio, _to(DestinationState.ready, place: _studio)),
        publish: true,
      ),
    );
    testWidgets(
      'project on GitLab, its merge request',
      (t) => draw(
        t,
        '31-gitlab-richiesta-aperta',
        on(
          _studio,
          _to(
            DestinationState.ready,
            place: _studio,
            visibility: RepoVisibility.internal,
            request: GitHostRequest(
              number: 12,
              page: _studio.server!.at(
                'studio/siti/trattoria/-/merge_requests/12',
              ),
              title: 'Menu del giorno',
            ),
          ),
          ahead: const AheadBehind(
            ahead: 2,
            behind: 0,
            upstream: 'origin/menu-del-giorno',
          ),
        ),
        publish: true,
      ),
    );
    testWidgets(
      'a new project: where',
      (t) => draw(
        t,
        '32-dove-pubblicare',
        on(_studio, made(_studio), fresh: true),
        publish: true,
        size: const Size(1280, 1240),
      ),
    );
    testWidgets(
      'a new project on a GitLab of one\'s own',
      (t) => draw(
        t,
        '33-gitlab-nuovo',
        on(_studio, made(_studio), fresh: true),
        publish: true,
        size: const Size(1280, 1340),
        act: () async {
          await tap(t, key(_studio));
          await tap(t, 'hist.save.repoInternal');
        },
      ),
    );
    testWidgets(
      'its groups',
      (t) => draw(
        t,
        '34-gitlab-gruppi',
        on(_studio, made(_studio), fresh: true),
        publish: true,
        size: const Size(1280, 1340),
        act: () async {
          await tap(t, key(_studio));
          await tap(t, 'hist.save.owner');
        },
      ),
    );
    testWidgets(
      'gitlab.com, not connected',
      (t) => draw(
        t,
        '35-gitlab-da-collegare',
        on(
          _gitlabCom,
          _to(DestinationState.signedOut, place: _gitlabCom, noOrigin: true),
          fresh: true,
        ),
        publish: true,
        size: const Size(1280, 1240),
        act: () => tap(t, key(_gitlabCom)),
      ),
    );
    testWidgets(
      'connecting it, on top',
      (t) => draw(
        t,
        '36-gitlab-collega-sopra',
        on(
          _gitlabCom,
          _to(DestinationState.signedOut, place: _gitlabCom, noOrigin: true),
          fresh: true,
        ),
        publish: true,
        size: const Size(1280, 1000),
        act: () async {
          await tap(t, key(_gitlabCom));
          await tap(t, 'hist.save.connect');
        },
      ),
    );
    testWidgets(
      'a plain git server',
      (t) => draw(
        t,
        '37-server-git-indirizzo',
        on(_forge, made(_forge, canCreate: false), fresh: true),
        publish: true,
        size: const Size(1280, 1240),
        act: () async {
          await tap(t, key(_forge));
          await t.enterText(
            find.byKey(const ValueKey('hist.save.repoAddress')),
            'git@git.casa.example:aurora/trattoria.git',
          );
        },
      ),
    );
    for (final (name, state, place) in [
      ('38-gitlab-token-finito', DestinationState.tokenOver, _studio),
      ('39-gitlab-sola-lettura', DestinationState.readOnly, _studio),
      ('40-gitlab-non-risponde', DestinationState.unreachable, _studio),
      ('41-gitea-non-si-vede', DestinationState.notFound, _codeberg),
      ('42-server-sconosciuto', DestinationState.elsewhere, _forge),
      ('43-indirizzo-in-chiaro', DestinationState.notEncrypted, _forge),
    ]) {
      testWidgets(
        name,
        (t) =>
            draw(t, name, on(place, _to(state, place: place)), publish: true),
      );
    }
    testWidgets(
      'over ssh',
      (t) => draw(
        t,
        '44-gitlab-con-ssh',
        on(
          _studio,
          _to(
            DestinationState.signedOut,
            place: _studio,
            overSsh: true,
            visibility: null,
          ),
          connected: false,
        ),
        publish: true,
      ),
    );
    testWidgets(
      'confirm on GitLab',
      (t) => draw(
        t,
        '45-gitlab-conferma',
        on(_studio, _to(DestinationState.ready, place: _studio)),
        publish: true,
        act: () async {
          await tap(t, 'hist.save.ok');
          await tap(t, 'hist.publish.pr');
        },
      ),
    );
    testWidgets(
      'published on GitLab',
      (t) => draw(
        t,
        '46-gitlab-pubblicata',
        on(_studio, _to(DestinationState.ready, place: _studio))
          ..server = FakeGitHost({
            'GET /api/v4/projects/studio%2Fsiti%2Ftrattoria': json(
              _project('studio/siti/trattoria'),
            ),
            'POST /api/v4/projects/studio%2Fsiti%2Ftrattoria/merge_requests': json({
              'iid': 12,
              'web_url':
                  '${_studio.server!.at('studio/siti/trattoria/-/merge_requests/12')}',
            }, status: 201),
          }),
        publish: true,
        act: () async {
          await tap(t, 'hist.save.ok');
          await tap(t, 'hist.publish.pr');
          await tap(t, 'hist.publish.confirm');
          for (var i = 0; i < 6; i++) {
            await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
            await t.pumpAndSettle();
          }
        },
      ),
    );
    testWidgets(
      'refused by a protected branch',
      (t) => draw(
        t,
        '47-gitlab-ramo-protetto',
        on(_studio, _to(DestinationState.ready, place: _studio)),
        publish: true,
        publisher: _Publisher(
          stderr:
              'remote: GitLab: You are not allowed to push code to protected '
              'branches on this project.',
        ),
        act: () async {
          await tap(t, 'hist.save.ok');
          await tap(t, 'hist.publish.confirm');
        },
      ),
    );
    testWidgets(
      'narrow, on a new project',
      (t) => draw(
        t,
        '48-finestra-stretta-gitlab',
        on(_studio, made(_studio), fresh: true),
        publish: true,
        size: const Size(620, 1500),
        act: () => tap(t, key(_studio)),
      ),
    );
  }, skip: out == null ? 'set HISTORY_PNG=<folder> to draw them' : null);
}
