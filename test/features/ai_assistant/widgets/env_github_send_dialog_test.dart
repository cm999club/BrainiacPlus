import 'dart:math';

import 'dart:async';

import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:brainiac_plus/core/services/github/gh_secrets.dart';
import 'package:brainiac_plus/core/services/github/github_env_sync_store.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_github_ops.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_github_send_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _repoName = 'cm999club/arborurbano';
const _prod = GhEnvLevel.environment('production');
final _at = DateTime.utc(2026, 11, 20, 10);

typedef _Sent = ({
  GhEnvLevel level,
  String name,
  SentKind kind,
  String value,
  List<String> names,
});

class _Ops implements EnvGithubOps {
  _Ops(this.byLevel);

  final Map<GhEnvLevel, EnvGithubSnapshot> byLevel;
  final sends = <_Sent>[];
  final reads = <GhEnvLevel?>[];
  final failFor = <String, String>{};
  (GhEnvLevel?, String?)? remembered;

  /// When set, every send waits for it.
  Completer<void>? sendHold;

  /// When set, a read waits for it.
  Completer<void>? hold;

  @override
  Future<EnvGithubSnapshot> read(
    String projectPath, {
    GhEnvLevel? level,
  }) async {
    reads.add(level);
    await hold?.future;
    return byLevel[level ?? const GhEnvLevel.repository()]!;
  }

  @override
  Future<List<String>> environments(String repo) async => const ['production'];

  @override
  Future<SendOutcome> send(
    String repo,
    GhEnvLevel level,
    String name,
    SentKind kind,
    String value, {
    List<String> names = const [],
  }) async {
    await sendHold?.future;
    sends.add((
      level: level,
      name: name,
      kind: kind,
      value: value,
      names: names,
    ));
    final error = failFor[name];
    return SendOutcome(name, error: error);
  }

  @override
  void rememberChoice(String repo, {GhEnvLevel? level, String? fileSecret}) =>
      remembered = (level, fileSecret);

  @override
  Future<void> openSettings(String repo) async {}
  @override
  Future<void> openPage(Uri page) async {}

  @override
  Future<bool> installGh() async => false;
}

final _saved = ProjectEnvFile.parse(
  'API_KEY=new-key\nURL=https://local\nmy.key=x\nPORT=3000\n',
);

EnvGithubSnapshot _snapshot(GhEnvLevel level) => EnvGithubSnapshot(
  reach: GithubReach.ready,
  login: 'cm999club',
  repo: _repoName,
  level: level,
  secrets: [
    GhSecretRow('API_KEY', _at),
    GhSecretRow('ENV_FILE_B64', DateTime.utc(2026, 7, 18, 12)),
  ],
  variables: [GhVariableRow('URL', 'https://remote', _at)],
  sync: RepoSync(
    sent: {
      RepoSync.keyOf(level, 'API_KEY'): fingerprintOf(
        'old-key',
        kind: SentKind.secret,
        at: _at,
        random: Random(3),
      ),
    },
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(_Ops, List<bool>)> open(
    WidgetTester tester, {
    ProjectEnvFile? Function()? readDisk,
    EnvGithubSnapshot Function(GhEnvLevel level)? snapshot,
    ProjectEnvFile? saved,
  }) async {
    final make = snapshot ?? _snapshot;
    final ops = _Ops({
      const GhEnvLevel.repository(): make(const GhEnvLevel.repository()),
      _prod: make(_prod),
    });
    final results = <bool>[];
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async => results.add(
                  await showEnvGithubSendDialog(
                    context,
                    ops: ops,
                    projectPath: '/p',
                    snapshot: make(const GhEnvLevel.repository()),
                    saved: saved ?? _saved,
                    readDisk: readDisk,
                  ),
                ),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    return (ops, results);
  }

  bool? checked(WidgetTester tester, String name) =>
      tester.widget<Checkbox>(find.byKey(ValueKey('env-gh-check-$name'))).value;

  String summary(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey('env-gh-summary'))).data!;

  testWidgets('preselection and refusals', (tester) async {
    await open(tester);
    expect(checked(tester, 'API_KEY'), isTrue);
    // Post-merge review GH-3: only what this PC sent and changed since is
    // preselected; a GitHub variable that differs may be CI's own value.
    expect(checked(tester, 'URL'), isFalse);
    expect(checked(tester, 'PORT'), isFalse);
    expect(checked(tester, 'my.key'), isFalse);
    final refused = tester.widget<Checkbox>(
      find.byKey(const ValueKey('env-gh-check-my.key')),
    );
    expect(refused.onChanged, isNull);
    expect(
      find.text('nome non valido per GitHub (lettere, cifre e _; non GITHUB_)'),
      findsOneWidget,
    );
    expect(find.text('GitHub: segreto, da aggiornare'), findsOneWidget);
    expect(find.text('GitHub: variabile, diversa'), findsOneWidget);
    expect(find.text('non su GitHub'), findsOneWidget);
    expect(
      find.text('I segreti non si rileggono: li usano solo i workflow.'),
      findsOneWidget,
    );
    expect(
      find.text('Le variabili si leggono in chiaro da chi vede il repo.'),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('env-gh-check-URL')));
    await tester.pump();
    expect(
      find.text('Le variabili si leggono in chiaro da chi vede il repo.'),
      findsOneWidget,
    );
  });

  testWidgets('per-name send, in .env order, values from the saved file', (
    tester,
  ) async {
    final (ops, results) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('env-gh-check-URL')));
    await tester.pump();
    expect(
      summary(tester),
      'Manda a GitHub come cm999club: 1 segreto (API_KEY) e 1 variabile '
      '(URL) → cm999club/arborurbano, repository.',
    );
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pumpAndSettle();

    expect(ops.sends.map((s) => (s.name, s.kind, s.value)), [
      ('API_KEY', SentKind.secret, 'new-key'),
      ('URL', SentKind.variable, 'https://local'),
    ]);
    expect(find.text('✓ API_KEY'), findsOneWidget);
    expect(find.text('✓ URL'), findsOneWidget);
    expect(ops.remembered, (const GhEnvLevel.repository(), null));

    expect(find.text('Chiudi'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('a variable can become a secret', (tester) async {
    final (ops, _) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('env-gh-check-URL')));
    await tester.pump();
    expect(find.byKey(const ValueKey('env-gh-left-in-clear')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('env-gh-kind-URL')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('segreto').last);
    await tester.pumpAndSettle();
    expect(
      summary(tester),
      'Manda a GitHub come cm999club: 2 segreti (API_KEY, URL) → '
      'cm999club/arborurbano, repository.',
    );
    expect(
      find.text('Le variabili si leggono in chiaro da chi vede il repo.'),
      findsNothing,
    );
    // Post-merge review GH-7: the variable is not deleted, and says so.
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('env-gh-left-in-clear')))
          .data,
      'Su GitHub resta anche la variabile URL, in chiaro: si toglie da '
      'GitHub.',
    );
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pumpAndSettle();
    expect(ops.sends.last.kind, SentKind.secret);
  });

  // Review of 7a8aa9c6, P10: GitHub keeps names in capitals, a .env may
  // not; the notice matches them as GitHub does.
  testWidgets('a lowercase .env name over a GitHub variable still warns', (
    tester,
  ) async {
    EnvGithubSnapshot lower(GhEnvLevel level) => EnvGithubSnapshot(
      reach: GithubReach.ready,
      login: 'cm999club',
      repo: _repoName,
      level: level,
      variables: [GhVariableRow('API_KEY', 'old', _at)],
    );
    await open(
      tester,
      snapshot: lower,
      saved: ProjectEnvFile.parse('api_key=new\n'),
    );
    await tester.tap(find.byKey(const ValueKey('env-gh-check-api_key')));
    await tester.pump();
    final kind = tester
        .widget<DropdownButton<SentKind>>(
          find.byKey(const ValueKey('env-gh-kind-api_key')),
        )
        .value;
    if (kind != SentKind.secret) {
      await tester.tap(find.byKey(const ValueKey('env-gh-kind-api_key')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('segreto').last);
      await tester.pumpAndSettle();
    }
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('env-gh-left-in-clear')))
          .data,
      'Su GitHub resta anche la variabile api_key, in chiaro: si toglie da '
      'GitHub.',
    );
  });

  // Post-merge review F3: a cloud key is a secret by default, and a public
  // repo is named next to the variables.
  testWidgets('a cloud key defaults to secret; a public repo says so', (
    tester,
  ) async {
    EnvGithubSnapshot public(GhEnvLevel level) => EnvGithubSnapshot(
      reach: GithubReach.ready,
      login: 'cm999club',
      repo: _repoName,
      isPublic: true,
      level: level,
      variables: [
        GhVariableRow('ANTHROPIC_API_KEY', 'sk-ant-old-0000', _at),
        GhVariableRow('URL', 'https://remote', _at),
      ],
    );
    final (ops, _) = await open(
      tester,
      snapshot: public,
      saved: ProjectEnvFile.parse(
        'ANTHROPIC_API_KEY=sk-ant-new-0001\nURL=https://local\n',
      ),
    );
    expect(checked(tester, 'ANTHROPIC_API_KEY'), isFalse);
    expect(
      tester
          .widget<DropdownButton<SentKind>>(
            find.byKey(const ValueKey('env-gh-kind-ANTHROPIC_API_KEY')),
          )
          .value,
      SentKind.secret,
    );
    expect(
      tester
          .widget<DropdownButton<SentKind>>(
            find.byKey(const ValueKey('env-gh-kind-URL')),
          )
          .value,
      SentKind.variable,
    );
    await tester.tap(find.byKey(const ValueKey('env-gh-check-URL')));
    await tester.pump();
    expect(
      find.text(
        'Il repo è pubblico: le variabili le legge chiunque, in chiaro.',
      ),
      findsOneWidget,
    );
    expect(ops.sends, isEmpty);
  });

  // Post-merge review F8: Orca hears which variable each control is for.
  testWidgets('each checkbox and kind menu names its variable', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('env-gh-check-API_KEY')))
          .label,
      contains('API_KEY'),
    );
    expect(
      tester
          .getSemantics(find.byKey(const ValueKey('env-gh-kind-API_KEY')))
          .label,
      contains('API_KEY'),
    );
    semantics.dispose();
  });

  // Post-merge review F4 (d): publishing is a click, never Ctrl+Enter.
  testWidgets('Ctrl+Enter never sends', (tester) async {
    final (ops, _) = await open(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.pumpAndSettle();
    expect(ops.sends, isEmpty);
    expect(find.byKey(const ValueKey('env-gh-go')), findsOneWidget);
  });

  // Post-merge review F4 (e): a send under way is not cut by ✕.
  testWidgets('✕ does not close the dialog while names are sent', (
    tester,
  ) async {
    final (ops, results) = await open(tester);
    final gate = Completer<void>();
    ops.sendHold = gate;
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('workspace3d.panel.close')),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('env-gh-summary')), findsOneWidget);
    expect(results, isEmpty);
    gate.complete();
    await tester.pumpAndSettle();
    expect(ops.sends.map((s) => s.name), ['API_KEY']);
  });

  testWidgets('whole file: one secret, the written lines, the names', (
    tester,
  ) async {
    final (ops, _) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('env-gh-mode-file')));
    await tester.pumpAndSettle();
    // In a file any name may go: my.key is choosable now.
    for (final n in ['API_KEY', 'URL', 'PORT', 'my.key']) {
      if (checked(tester, n) != true) {
        await tester.tap(find.byKey(ValueKey('env-gh-check-$n')));
        await tester.pump();
      }
    }
    await tester.tap(find.byKey(const ValueKey('env-gh-check-my.key')));
    await tester.pumpAndSettle();
    expect(
      summary(tester),
      'Manda a GitHub come cm999club: il segreto ENV_FILE_B64 con un file di '
      '3 variabili → cm999club/arborurbano, repository. Sostituisce '
      "quello che c'è (aggiornato il 18/07/2026).",
    );
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pumpAndSettle();
    expect(ops.sends, hasLength(1));
    final sent = ops.sends.single;
    expect(sent.name, 'ENV_FILE_B64');
    expect(sent.kind, SentKind.file);
    expect(sent.value, 'API_KEY=new-key\nURL=https://local\nPORT=3000\n');
    expect(sent.names, ['API_KEY', 'URL', 'PORT']);
    expect(find.text('✓ ENV_FILE_B64'), findsOneWidget);
    expect(ops.remembered, (const GhEnvLevel.repository(), 'ENV_FILE_B64'));
  });

  testWidgets('whole file: a bad secret name stops it', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('env-gh-mode-file')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('env-gh-check-PORT')));
    await tester.enterText(
      find.byKey(const ValueKey('env-gh-file-name')),
      'MY-FILE',
    );
    await tester.pumpAndSettle();
    expect(find.text('nome del segreto non valido per GitHub'), findsOneWidget);
    final go = find.byKey(const ValueKey('env-gh-go'));
    await tester.tap(go, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.textContaining('✓'), findsNothing);
  });

  testWidgets('failure keeps going', (tester) async {
    final (ops, results) = await open(tester);
    ops.failFor['API_KEY'] = 'HTTP 403: Forbidden';
    await tester.tap(find.byKey(const ValueKey('env-gh-check-URL')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pumpAndSettle();
    expect(ops.sends.map((s) => s.name), ['API_KEY', 'URL']);
    expect(find.text('✗ API_KEY — HTTP 403: Forbidden'), findsOneWidget);
    expect(find.text('✓ URL'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('nothing chosen: Manda is off, Annulla returns false', (
    tester,
  ) async {
    final (ops, results) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('env-gh-check-API_KEY')));
    await tester.pumpAndSettle();
    expect(summary(tester), 'Niente da mandare.');
    await tester.tap(
      find.byKey(const ValueKey('env-gh-go')),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(ops.sends, isEmpty);
    await tester.tap(find.byKey(const ValueKey('env-gh-cancel')));
    await tester.pumpAndSettle();
    expect(results, [false]);
  });

  testWidgets('environment: read again, sends carry the level', (tester) async {
    final (ops, _) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('env-gh-level')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ambiente production').last);
    await tester.pumpAndSettle();
    expect(ops.reads, contains(_prod));
    expect(
      summary(tester),
      contains('→ cm999club/arborurbano, ambiente production.'),
    );
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pumpAndSettle();
    expect(ops.sends.map((s) => s.level).toSet(), {_prod});
    expect(ops.remembered?.$1, _prod);
  });

  testWidgets('closing with ✕ after a send still reports it', (tester) async {
    final (ops, results) = await open(tester);
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pumpAndSettle();
    expect(ops.sends, isNotEmpty);
    await tester.tap(find.byKey(const ValueKey('workspace3d.panel.close')));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('a .env changed on disk stops the send', (tester) async {
    final (ops, results) = await open(
      tester,
      readDisk: () => ProjectEnvFile.parse('API_KEY=rotated\n'),
    );
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pumpAndSettle();
    expect(ops.sends, isEmpty);
    expect(
      find.text(
        'Il .env è cambiato sul disco: chiudi e ricarica il pannello prima '
        'di mandarlo.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('env-gh-cancel')));
    await tester.pumpAndSettle();
    expect(results, [false]);
  });

  testWidgets('the same file on disk sends', (tester) async {
    final (ops, _) = await open(tester, readDisk: () => _saved);
    await tester.tap(find.byKey(const ValueKey('env-gh-check-URL')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pumpAndSettle();
    expect(ops.sends, hasLength(2));
  });

  testWidgets('the level menu is off while a level is read', (tester) async {
    final (ops, _) = await open(tester);
    ops.hold = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('env-gh-level')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ambiente production').last);
    await tester.pump();
    final menu = tester.widget<DropdownButton<String>>(
      find.byKey(const ValueKey('env-gh-level')),
    );
    expect(menu.onChanged, isNull);
    ops.hold!.complete();
    await tester.pumpAndSettle();
    final after = tester.widget<DropdownButton<String>>(
      find.byKey(const ValueKey('env-gh-level')),
    );
    expect(after.onChanged, isNotNull);
  });
}
