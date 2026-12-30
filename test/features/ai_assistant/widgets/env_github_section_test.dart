import 'dart:math';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/git_hosts/publish_destination.dart';
import 'package:brainiac_plus/core/widgets/glass/glass_kit.dart';
import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:brainiac_plus/core/services/github/gh_secrets.dart';
import 'package:brainiac_plus/core/services/github/github_env_plan.dart';
import 'package:brainiac_plus/core/services/github/github_env_sync_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_github_ops.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_github_section.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _at = DateTime.utc(2026, 11, 23, 21);

SentRecord _fp(String v, {SentKind kind = SentKind.secret, List<String>? n}) =>
    fingerprintOf(
      v,
      kind: kind,
      at: _at,
      names: n ?? const [],
      random: Random(2),
    );

void main() {
  final saved = ProjectEnvFile.parse(
    'API_KEY=new\nOTHER=o\nURL=https://x\nLOCAL=l\n',
  );

  final ready = EnvGithubSnapshot(
    reach: GithubReach.ready,
    login: 'cm999club',
    repo: 'cm999club/arborurbano',
    secrets: [
      GhSecretRow('API_KEY', _at),
      GhSecretRow('OTHER', _at),
      GhSecretRow('A_ONLY', _at),
      GhSecretRow('B_ONLY', _at),
      GhSecretRow('C_ONLY', _at),
      GhSecretRow('D_ONLY', _at),
      GhSecretRow('E_ONLY', _at),
      GhSecretRow('ENV_FILE_B64', _at),
    ],
    variables: [GhVariableRow('URL', 'https://x', _at)],
    sync: RepoSync(
      sent: {
        'repo|API_KEY': _fp('old'),
        'repo|OTHER': _fp('o'),
        'repo|ENV_FILE_B64': _fp(
          'URL=https://x\n',
          kind: SentKind.file,
          n: const ['URL', 'LOCAL'],
        ),
      },
    ),
  );

  Future<List<String>> pump(
    WidgetTester tester,
    EnvGithubSnapshot? snapshot, {
    bool loading = false,
    bool dirty = false,
  }) async {
    final taps = <String>[];
    tester.view.physicalSize = const Size(900, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EnvGithubSection(
            snapshot: snapshot,
            loading: loading,
            saved: saved,
            dirty: dirty,
            onSend: () => taps.add('send'),
            onRecheck: () => taps.add('recheck'),
            onOpen: () => taps.add('open'),
            onInstall: () => taps.add('install'),
          ),
        ),
      ),
    );
    await tester.pump();
    return taps;
  }

  testWidgets('mentre legge', (tester) async {
    await pump(tester, null);
    expect(find.text('Leggo GitHub…'), findsOneWidget);
    await pump(tester, ready, loading: true);
    expect(find.text('Leggo GitHub…'), findsOneWidget);
  });

  testWidgets('gh fuori dalle cartelle di sistema: lo dice', (tester) async {
    await pump(
      tester,
      const EnvGithubSnapshot(
        reach: GithubReach.ghMissing,
        error: "C'è /home/x/.local/bin/gh, ma i valori partono solo con un gh",
      ),
    );
    expect(find.textContaining('/home/x/.local/bin/gh'), findsOneWidget);
    expect(find.text('gh non è installato.'), findsNothing);
    expect(find.byKey(const ValueKey('env-gh-install')), findsOneWidget);
  });

  testWidgets('su un altro servizio: lo dice, col suo logo e la sua pagina', (
    tester,
  ) async {
    final place = PublishPlace.host(GitServer.gitlabCom, GitHostKind.gitlab);
    final taps = await pump(
      tester,
      EnvGithubSnapshot(
        reach: GithubReach.elsewhere,
        place: place,
        page: Uri.parse('https://gitlab.com/a/b/-/settings/ci_cd'),
      ),
    );
    expect(find.text('GITLAB'), findsOneWidget);
    expect(find.textContaining('Il progetto è su GitLab.'), findsOneWidget);
    expect(find.textContaining('gh '), findsNothing);
    await tester.tap(find.text('Apri le variabili su GitLab'));
    expect(taps, ['open']);
    await pump(
      tester,
      EnvGithubSnapshot(reach: GithubReach.elsewhere, place: place),
    );
    expect(find.byKey(const ValueKey('env-gh-elsewhere')), findsNothing);
  });

  testWidgets('gh mancante: un clic lo installa', (tester) async {
    final taps = await pump(
      tester,
      const EnvGithubSnapshot(reach: GithubReach.ghMissing),
    );
    expect(find.text('gh non è installato.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('env-gh-install')));
    expect(taps, ['install']);
  });

  testWidgets('non collegato, senza repo, errore', (tester) async {
    await pump(tester, const EnvGithubSnapshot(reach: GithubReach.notLoggedIn));
    expect(
      find.textContaining('GitHub non è collegato: accedi da'),
      findsOneWidget,
    );
    expect(find.text('gh auth login'), findsOneWidget);

    await pump(
      tester,
      const EnvGithubSnapshot(reach: GithubReach.noRepo, login: 'cm999club'),
    );
    expect(
      find.text('Il progetto non è ancora online: pubblicalo dalla card GIT.'),
      findsOneWidget,
    );

    await pump(
      tester,
      const EnvGithubSnapshot(
        reach: GithubReach.failed,
        repo: 'o/r',
        error: 'HTTP 403: Forbidden',
      ),
    );
    expect(find.text('HTTP 403: Forbidden'), findsOneWidget);
    expect(find.byKey(const ValueKey('env-gh-recheck')), findsOneWidget);
  });

  testWidgets('pronto: titolo, riepilogo, solo su GitHub, file intero', (
    tester,
  ) async {
    final taps = await pump(tester, ready);
    expect(
      find.text('GITHUB · cm999club/arborurbano · repository · come cm999club'),
      findsOneWidget,
    );
    expect(
      find.text('2 segreti e 1 variabile dal .env · 1 da aggiornare'),
      findsOneWidget,
    );
    expect(
      find.text('Solo su GitHub: A_ONLY, B_ONLY e altri 3'),
      findsOneWidget,
    );
    expect(
      find.text('ENV_FILE_B64 · file intero, 2 variabili · da aggiornare'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('env-gh-send')));
    await tester.tap(find.byKey(const ValueKey('env-gh-recheck')));
    await tester.tap(find.byKey(const ValueKey('env-gh-open')));
    expect(taps, ['send', 'recheck', 'open']);
  });

  testWidgets('niente dal .env su GitHub', (tester) async {
    await pump(
      tester,
      const EnvGithubSnapshot(
        reach: GithubReach.ready,
        login: 'x',
        repo: 'o/r',
        level: GhEnvLevel.environment('production'),
      ),
    );
    expect(
      find.text('GITHUB · o/r · ambiente production · come x'),
      findsOneWidget,
    );
    expect(find.text('Nessuna variabile del .env su GitHub'), findsOneWidget);
    expect(find.textContaining('Solo su GitHub'), findsNothing);
  });

  testWidgets('con modifiche non salvate «Manda a GitHub…» è spento', (
    tester,
  ) async {
    final taps = await pump(tester, ready, dirty: true);
    final button = tester.widget<GlassButton>(
      find.byKey(const ValueKey('env-gh-send')),
    );
    expect(button.onPressed, isNull);
    expect(find.text('Salva prima le modifiche'), findsOneWidget);
    expect(taps, isEmpty);
  });

  test('il riepilogo conta come il pannello', () {
    expect(
      githubSummary(const {
        'A': GithubRowState.secretCurrent,
        'B': GithubRowState.secretStale,
        'C': GithubRowState.variableDiffers,
        'D': GithubRowState.absent,
      }),
      '2 segreti e 1 variabile dal .env · 2 da aggiornare',
    );
    expect(
      githubSummary(const {'A': GithubRowState.secretUnknown}),
      '1 segreto dal .env',
    );
    expect(githubSummary(const {}), 'Nessuna variabile del .env su GitHub');
  });
}
