import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/widgets/glass/glass_kit.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_bridge_adapter.dart';
import 'package:brainiac_plus/core/services/cloud/cloud_provider.dart';
import 'package:brainiac_plus/core/services/cloud/project_env_file.dart';
import 'package:brainiac_plus/core/services/github/gh_secrets.dart';
import 'package:brainiac_plus/core/services/github/github_env_sync_store.dart';
import 'package:brainiac_plus/core/widgets/service_mark.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_git_ops.dart';
import 'package:brainiac_plus/core/services/env_vault/env_vault.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/env_github_ops.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/project/project_env_panel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_env_vault_ops.dart';

class _Git implements EnvGitOps {
  _Git({this.ignored = false, this.tracked = false});
  bool repo = true;
  bool ignored;
  bool tracked;
  int ignoredCalls = 0;
  int untrackCalls = 0;

  /// ignore() throws (a read-only .gitignore).
  bool ignoreFails = false;

  /// ignore() returns, but git still does not ignore the .env (a rule it
  /// does not apply).
  bool ignoreHasNoEffect = false;

  /// ignore() throws it: the .gitignore is a link.
  GitignoreIsLink? linkedGitignore;

  /// A .env.tmp of an older version is in the repository.
  bool leftoverTracked = false;
  int leftoverUntrackCalls = 0;

  /// What the .env held when ignore() ran.
  String? envAtIgnore;

  /// Runs once, at the next isRepo: something happens while git answers.
  void Function()? onRepo;

  /// When set, isRepo waits for it: a slow git.
  Completer<void>? gate;

  int repoCalls = 0;

  @override
  Future<bool> isRepo(String dir) async {
    repoCalls++;
    final meanwhile = onRepo;
    onRepo = null;
    meanwhile?.call();
    await gate?.future;
    return repo;
  }

  @override
  Future<bool> isIgnored(String dir) async => ignored;
  @override
  Future<bool> isTracked(String dir) async => tracked;
  @override
  Future<bool> isLeftoverTracked(String dir) async => leftoverTracked;
  @override
  Future<void> ignore(String dir) async {
    ignoredCalls++;
    envAtIgnore = File('$dir/.env').readAsStringSync();
    if (linkedGitignore case final link?) throw link;
    if (ignoreFails) throw const FileSystemException('sola lettura');
    if (!ignoreHasNoEffect) ignored = true;
  }

  @override
  Future<void> untrack(String dir) async {
    untrackCalls++;
    tracked = false;
  }

  @override
  Future<void> untrackLeftover(String dir) async {
    leftoverUntrackCalls++;
    leftoverTracked = false;
  }
}

const _key = 'sk-ant-test-panel-0001';

/// A GitHub that answers [snapshot] and records what is asked.
class _Github implements EnvGithubOps {
  _Github([this.snapshot = const EnvGithubSnapshot(reach: GithubReach.noRepo)]);

  EnvGithubSnapshot snapshot;
  int reads = 0;
  final sent = <(String, String)>[];

  /// When set, a read waits for it: GitHub is still being read.
  Completer<void>? hold;

  @override
  Future<EnvGithubSnapshot> read(
    String projectPath, {
    GhEnvLevel? level,
  }) async {
    reads++;
    await hold?.future;
    return snapshot;
  }

  @override
  Future<List<String>> environments(String repo) async => const [];

  @override
  Future<SendOutcome> send(
    String repo,
    GhEnvLevel level,
    String name,
    SentKind kind,
    String value, {
    List<String> names = const [],
  }) async {
    sent.add((name, value));
    return SendOutcome(name);
  }

  @override
  void rememberChoice(String repo, {GhEnvLevel? level, String? fileSecret}) {}

  @override
  Future<void> openSettings(String repo) async {}
  @override
  Future<void> openPage(Uri page) async {}

  @override
  Future<bool> installGh() async => false;
}

final _sentAt = DateTime.utc(2026, 11, 23, 12);

/// GitHub with ANTHROPIC_API_KEY as a secret sent with an older value and
/// PORT as a variable equal to the saved one.
EnvGithubSnapshot _readyGithub() => EnvGithubSnapshot(
  reach: GithubReach.ready,
  login: 'cm999club',
  repo: 'o/r',
  secrets: [GhSecretRow('ANTHROPIC_API_KEY', _sentAt)],
  variables: [GhVariableRow('PORT', '3000', _sentAt)],
  sync: RepoSync(
    sent: {
      'repo|ANTHROPIC_API_KEY': fingerprintOf(
        'sk-ant-old-0000',
        kind: SentKind.secret,
        at: _sentAt,
      ),
    },
  ),
);

void main() {
  late Directory project;
  late File env;

  setUp(() {
    // The dialog shell reads the power-save setting.
    SharedPreferences.setMockInitialValues({});
    project = Directory.systemTemp.createTempSync('env_panel');
    env = File('${project.path}/.env')
      ..writeAsStringSync('# chiavi\nANTHROPIC_API_KEY=$_key\nPORT=3000\n');
  });
  tearDown(() => project.deleteSync(recursive: true));

  /// «Salva» writes real files with real processes (stat, dd): the IO
  /// runs outside the fake clock, and the wait lasts until the panel says
  /// how it went (every save ends with words on screen), at most 3 s: a
  /// fixed pause is too short for a machine busy with the whole suite.
  Future<void> save(WidgetTester tester) async {
    String said() => [
      for (final t in tester.widgetList<Text>(find.byType(Text))) t.data,
    ].join('\n');
    final before = said();
    await tester.runAsync(() async {
      await tester.tap(find.text('Salva'));
    });
    for (var i = 0; i < 150 && said() == before; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }

  Future<_Git> pump(
    WidgetTester tester, {
    _Git? git,
    ValueNotifier<bool>? dirty,
    Future<KeyCheck> Function(CloudProvider, String)? verify,
    EnvGithubOps? github,
    FakeEnvVaultOps? vault,
  }) async {
    final g = git ?? _Git();
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: ProjectEnvPanel(
              projectPath: project.path,
              gitOps: g,
              dirty: dirty,
              verify: verify,
              githubOps: github ?? _Github(),
              vaultOps: vault ?? FakeEnvVaultOps(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return g;
  }

  // Post-merge review F7: a failed install says so.
  testWidgets('an install of age or gh that fails says so', (tester) async {
    await pump(
      tester,
      github: _Github(const EnvGithubSnapshot(reach: GithubReach.ghMissing)),
    );
    await tester.tap(find.byKey(const ValueKey('env-vault-install')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'age non si è installato: riprova, o installalo da un terminale.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('env-gh-install')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'gh non si è installato: riprova, o installalo da un terminale.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('le variabili in ordine, i valori mascherati', (tester) async {
    await pump(tester);
    expect(find.text('ANTHROPIC_API_KEY'), findsOneWidget);
    expect(find.text('PORT'), findsOneWidget);
    expect(find.text(_key), findsNothing);
    expect(find.text('••••••••'), findsNWidgets(2));
    await tester.tap(find.byKey(const ValueKey('env-reveal-PORT')));
    await tester.pumpAndSettle();
    expect(find.text('3000'), findsOneWidget);
    expect(find.text(_key), findsNothing);
  });

  testWidgets('aggiungere, cambiare e togliere, poi salvare', (tester) async {
    final dirty = ValueNotifier(false);
    await pump(tester, dirty: dirty);

    await tester.tap(find.byKey(const ValueKey('env-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('env-name-field')),
      'DEBUG',
    );
    await tester.enterText(find.byKey(const ValueKey('env-value-field')), '1');
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();
    expect(dirty.value, isTrue, reason: 'una bozza non salvata');

    await tester.tap(find.byKey(const ValueKey('env-edit-PORT')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('env-value-field')),
      '8080',
    );
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('env-delete-ANTHROPIC_API_KEY')),
    );
    await tester.pumpAndSettle();

    await save(tester);
    final saved = ProjectEnvFile.parse(env.readAsStringSync());
    expect(saved.valueOf('DEBUG'), '1');
    expect(saved.valueOf('PORT'), '8080');
    expect(saved.valueOf('ANTHROPIC_API_KEY'), isNull);
    expect(env.readAsStringSync(), startsWith('# chiavi\n'));
    expect(dirty.value, isFalse);
  });

  testWidgets('a pasted block brings its names in, over the old values', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('env-paste')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('env-paste-field')),
      '# commento\nPORT=9000\nexport HOST=localhost\n',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('env-paste-ok')));
    await tester.pumpAndSettle();
    await save(tester);
    final saved = ProjectEnvFile.parse(env.readAsStringSync());
    expect(saved.valueOf('PORT'), '9000');
    expect(saved.valueOf('HOST'), 'localhost');
    expect(saved.valueOf('ANTHROPIC_API_KEY'), _key);
  });

  testWidgets('what the example file asks for and is not there, by name', (
    tester,
  ) async {
    File(
      '${project.path}/.env.example',
    ).writeAsStringSync('PORT=1\nSMTP_HOST=valore-di-esempio\n');
    await pump(tester);
    expect(find.byKey(const ValueKey('env-missing-PORT')), findsNothing);
    expect(find.textContaining('valore-di-esempio'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('env-missing-SMTP_HOST')));
    await tester.pumpAndSettle();
    expect(find.textContaining('valore-di-esempio'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('env-value-field')),
      'posta',
    );
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('env-missing')), findsNothing);
  });

  testWidgets('a variable just removed comes back with its value', (
    tester,
  ) async {
    final dirty = ValueNotifier(false);
    await pump(tester, dirty: dirty);
    await tester.tap(find.byKey(const ValueKey('env-delete-PORT')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('env-row-PORT')), findsNothing);
    await tester.tap(find.text('Ripristina'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('env-row-PORT')), findsOneWidget);
  });

  // Review of 055dbb9e, evr3-panel-multiline-single-line-field: a one-line
  // field dropped every line break of a key pasted or edited there (a PEM),
  // and the copy and GitHub got the broken key.
  const oldPem =
      '-----BEGIN PRIVATE KEY-----\nMIIEold\n-----END PRIVATE KEY-----';
  const newPem =
      '-----BEGIN PRIVATE KEY-----\nMIIEnew1\nMIIEnew2\n'
      '-----END PRIVATE KEY-----';

  testWidgets('a value over several lines keeps its line breaks', (
    tester,
  ) async {
    env.writeAsStringSync('A=1\nPRIVATE_KEY="$oldPem"\nB=2\n');
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('env-edit-PRIVATE_KEY')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('env-value-field')),
      newPem,
    );
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();
    await save(tester);
    final saved = ProjectEnvFile.parse(env.readAsStringSync());
    expect(saved.valueOf('PRIVATE_KEY'), newPem);
    expect(saved.valueOf('A'), '1');
    expect(saved.valueOf('B'), '2');
  });

  testWidgets('Enter still confirms the value field', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('env-edit-PORT')));
    await tester.pumpAndSettle();
    // A field over several lines whose Enter key is «done», not a newline:
    // a desktop keyboard's Enter confirms, a paste keeps its breaks.
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('env-value-field')),
    );
    expect(field.textInputAction, TextInputAction.done);
    expect(field.maxLines, greaterThan(1));
    await tester.enterText(
      find.byKey(const ValueKey('env-value-field')),
      '8080',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('env-value-field')), findsNothing);
    await save(tester);
    expect(
      ProjectEnvFile.parse(env.readAsStringSync()).valueOf('PORT'),
      '8080',
    );
  });

  testWidgets('a key pasted into a new variable keeps its line breaks', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('env-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('env-name-field')),
      'PRIVATE_KEY',
    );
    await tester.enterText(
      find.byKey(const ValueKey('env-value-field')),
      newPem,
    );
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();
    await save(tester);
    expect(
      ProjectEnvFile.parse(env.readAsStringSync()).valueOf('PRIVATE_KEY'),
      newPem,
    );
  });

  // Review of cbfefde6, evr4-panel-trailing-break-kept: a value pasted with
  // its line end (wl-copy < key.txt) was saved as NAME="value\n", and a
  // Node app's Authorization header threw on it.
  testWidgets('a pasted value loses its trailing line break', (tester) async {
    env.writeAsStringSync('A=1\nPRIVATE_KEY="$oldPem"\nPORT=3000\n');
    await pump(tester);
    for (final (row, pasted) in [
      ('PORT', '8080\n'),
      ('PRIVATE_KEY', '$newPem\r\n\n'),
    ]) {
      await tester.tap(find.byKey(ValueKey('env-edit-$row')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('env-value-field')),
        pasted,
      );
      await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('env-add')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('env-name-field')),
      'OPENAI_API_KEY',
    );
    await tester.enterText(
      find.byKey(const ValueKey('env-value-field')),
      'sk-proj-made-up-0123\n',
    );
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();
    await save(tester);

    final text = env.readAsStringSync();
    expect(text, contains('\nPORT=8080\n'));
    expect(text, endsWith('\nOPENAI_API_KEY=sk-proj-made-up-0123\n'));
    final saved = ProjectEnvFile.parse(text);
    expect(saved.valueOf('PRIVATE_KEY'), newPem, reason: 'breaks inside stay');
  });

  testWidgets('un nome doppio lo dice', (tester) async {
    env.writeAsStringSync('NAME=a\nNAME=b\n');
    await pump(tester);
    expect(find.text('NAME compare due volte: vale l\'ultima'), findsOneWidget);
  });

  testWidgets('al primo salvataggio in un repo, .env va nel .gitignore', (
    tester,
  ) async {
    final git = await pump(tester, git: _Git(ignored: false));
    await tester.tap(find.byKey(const ValueKey('env-edit-PORT')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('env-value-field')), '1');
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();
    await save(tester);
    expect(git.ignoredCalls, 1);
  });

  testWidgets('un .env tracciato: l\'avviso e «Smetti di tracciarlo»', (
    tester,
  ) async {
    final git = await pump(tester, git: _Git(tracked: true));
    expect(
      find.text('.env è nel repository: la chiave finirebbe nei commit'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('env-untrack')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('env-untrack-confirm')));
    await tester.pumpAndSettle();
    expect(git.untrackCalls, 1);
    expect(
      find.text('.env è nel repository: la chiave finirebbe nei commit'),
      findsNothing,
    );
  });

  testWidgets('la chiave di Anthropic: il logo e «Verifica»', (tester) async {
    String? asked;
    await pump(
      tester,
      verify: (provider, key) async {
        asked = key;
        return KeyCheck.invalid;
      },
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('env-row-ANTHROPIC_API_KEY')),
        matching: find.byType(ServiceMark),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('env-verify-ANTHROPIC_API_KEY')),
    );
    await tester.pumpAndSettle();
    expect(asked, _key);
    expect(find.text('non valida'), findsOneWidget);
    expect(find.byKey(const ValueKey('env-verify-PORT')), findsNothing);
  });

  // Security review of 2026-11-23, F10, in this panel too: a check speaks
  // of the value it checked.
  // Security review of 2026-11-23, R4: a check still running when the
  // value changes says nothing when it comes back.
  testWidgets('una verifica che torna dopo un valore nuovo non si mostra', (
    tester,
  ) async {
    final answer = Completer<KeyCheck>();
    await pump(tester, verify: (_, _) => answer.future);
    await tester.tap(
      find.byKey(const ValueKey('env-verify-ANTHROPIC_API_KEY')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('env-edit-ANTHROPIC_API_KEY')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('env-value-field')),
      'sk-ant-test-panel-other',
    );
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();
    answer.complete(KeyCheck.valid);
    await tester.pumpAndSettle();
    expect(find.text('valida'), findsNothing);
  });

  testWidgets('un valore nuovo toglie l\'esito della verifica', (tester) async {
    await pump(tester, verify: (_, _) async => KeyCheck.valid);
    await tester.tap(
      find.byKey(const ValueKey('env-verify-ANTHROPIC_API_KEY')),
    );
    await tester.pumpAndSettle();
    expect(find.text('valida'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('env-edit-ANTHROPIC_API_KEY')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('env-value-field')),
      'sk-ant-test-panel-other',
    );
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();
    expect(find.text('valida'), findsNothing);
  });

  testWidgets('le chiavi degli altri servizi: «Verifica», e il logo se c\'è', (
    tester,
  ) async {
    env.writeAsStringSync(
      'OPENAI_API_KEY=sk-test-openai-0001\n'
      'GEMINI_API_KEY=test-gemini-0001\n'
      'OPENROUTER_API_KEY=sk-or-test-0001\n',
    );
    CloudProvider? asked;
    await pump(
      tester,
      verify: (provider, key) async {
        asked = provider;
        return KeyCheck.valid;
      },
    );
    Finder markIn(String name) => find.descendant(
      of: find.byKey(ValueKey('env-row-$name')),
      matching: find.byType(ServiceMark),
    );
    expect(markIn('OPENAI_API_KEY'), findsOneWidget);
    expect(markIn('GEMINI_API_KEY'), findsOneWidget);
    expect(markIn('OPENROUTER_API_KEY'), findsNothing);
    for (final name in [
      'OPENAI_API_KEY',
      'GEMINI_API_KEY',
      'OPENROUTER_API_KEY',
    ]) {
      expect(find.byKey(ValueKey('env-verify-$name')), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('env-verify-GEMINI_API_KEY')));
    await tester.pumpAndSettle();
    expect(asked?.id, CloudProviderId.gemini);
  });

  testWidgets('un .env cambiato sul disco non si sovrascrive', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('env-edit-PORT')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('env-value-field')), '1');
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();
    // Meanwhile an agent adds a variable.
    env.writeAsStringSync(
      '# chiavi\nANTHROPIC_API_KEY=$_key\nPORT=3000\nNEW=1\n',
    );
    await save(tester);
    expect(env.readAsStringSync(), contains('NEW=1'));
    expect(env.readAsStringSync(), contains('PORT=3000'));
    expect(
      find.text('Il .env è cambiato sul disco: ricaricalo prima di salvare'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('env-reload')));
    await tester.pumpAndSettle();
    expect(find.text('NEW'), findsOneWidget);
  });

  testWidgets('un .env che non si legge non si sovrascrive', (tester) async {
    final latin1 = [...'NOME=caff'.codeUnits, 0xE8, ...'\n'.codeUnits];
    env.writeAsBytesSync(latin1);
    await pump(tester);
    expect(
      find.text(
        'Il .env non si legge (non è testo UTF-8, o mancano i '
        'permessi): non lo modifico da qui.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('env-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('env-name-field')), 'X');
    await tester.enterText(find.byKey(const ValueKey('env-value-field')), '1');
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();
    await save(tester);
    expect(env.readAsBytesSync(), latin1);
  });

  // Security review of 2026-11-23, F9: git first, then the write, as in
  // «Motore AI».
  group('git prima della scrittura', () {
    const before = '# chiavi\nANTHROPIC_API_KEY=$_key\nPORT=3000\n';

    Future<void> setVar(WidgetTester tester, String name, String value) async {
      await tester.tap(find.byKey(const ValueKey('env-add')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('env-name-field')),
        name,
      );
      await tester.enterText(
        find.byKey(const ValueKey('env-value-field')),
        value,
      );
      await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
      await tester.pumpAndSettle();
    }

    // Security review of 2026-11-23, R7: a .env with another name (a hard
    // link) is refused before git is asked anything.
    testWidgets('un .env collegamento fisico non si scrive, e il pannello '
        'lo dice', (tester) async {
      final outside = Directory.systemTemp.createTempSync('env_panel_hard');
      addTearDown(() => outside.deleteSync(recursive: true));
      final shared = File('${outside.path}/shared.env')
        ..writeAsStringSync(before);
      env.deleteSync();
      Process.runSync('ln', [shared.path, env.path]);
      final git = await pump(tester, git: _Git());
      await setVar(tester, 'DEBUG', '1');
      await save(tester);
      expect(shared.readAsStringSync(), before);
      expect(git.ignoredCalls, 0);
      expect(
        find.text(
          'Il .env è un collegamento fisico a un altro file: salvando qui, '
          'quel file non cambierebbe. Il .env non è salvato.',
        ),
        findsOneWidget,
      );
    });

    // Security review of 2026-11-23, R2: git does not read a linked
    // .gitignore, and the panel says where it points.
    testWidgets('un .gitignore collegamento: il pannello dice dove punta', (
      tester,
    ) async {
      await pump(
        tester,
        git: _Git()
          ..linkedGitignore = const GitignoreIsLink('/altrove/gitignore'),
      );
      await setVar(tester, 'DEBUG', '1');
      await save(tester);
      expect(env.readAsStringSync(), before);
      expect(
        find.text(
          'Il .gitignore è un collegamento a /altrove/gitignore: git non lo '
          'legge. Il .env non è salvato.',
        ),
        findsOneWidget,
      );
    });

    // R3: a .env.tmp that an older version left in the repository.
    testWidgets('un .env.tmp nel repository: l\'avviso e «Smetti di '
        'tracciarlo»', (tester) async {
      final git = await pump(tester, git: _Git()..leftoverTracked = true);
      const warning =
          'Il repository tiene un .env.tmp lasciato da un salvataggio '
          'interrotto: può contenere chiavi';
      expect(find.text(warning), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('env-untrack-leftover')));
      await tester.pumpAndSettle();
      expect(find.text('Smettere di tracciare .env.tmp?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('env-untrack-confirm')));
      await tester.pumpAndSettle();
      expect(git.leftoverUntrackCalls, 1);
      expect(git.untrackCalls, 0);
      expect(find.text(warning), findsNothing);
    });

    testWidgets('il .gitignore si aggiorna prima di scrivere il .env', (
      tester,
    ) async {
      final git = await pump(tester, git: _Git());
      await setVar(tester, 'OPENAI_API_KEY', 'sk-proj-test-panel-0002');
      await save(tester);
      expect(git.envAtIgnore, before);
      expect(env.readAsStringSync(), contains('sk-proj-test-panel-0002'));
    });

    testWidgets('se il .gitignore non si aggiorna, il .env non si scrive', (
      tester,
    ) async {
      await pump(tester, git: _Git()..ignoreFails = true);
      await setVar(tester, 'OPENAI_API_KEY', 'sk-proj-test-panel-0002');
      await save(tester);
      expect(env.readAsStringSync(), before);
      expect(
        find.text('Il .gitignore non si aggiorna: il .env non è salvato.'),
        findsOneWidget,
      );
    });

    testWidgets('un .env tracciato non riceve una chiave cloud nuova', (
      tester,
    ) async {
      await pump(tester, git: _Git(tracked: true));
      await setVar(tester, 'OPENAI_API_KEY', 'sk-proj-test-panel-0002');
      await save(tester);
      expect(env.readAsStringSync(), before);
      expect(
        find.text(
          'Prima smetti di tracciare il .env: la chiave finirebbe nei '
          'commit.',
        ),
        findsOneWidget,
      );
    });

    // Test gaps of the review of 2026-11-23, each pinned by the wrong
    // variant that used to pass. W3b: changing a cloud key already in a
    // tracked .env is refused too (comparing names alone lets it through).
    testWidgets('un .env tracciato non riceve una chiave cloud cambiata', (
      tester,
    ) async {
      await pump(tester, git: _Git(tracked: true));
      await tester.tap(
        find.byKey(const ValueKey('env-edit-ANTHROPIC_API_KEY')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('env-value-field')),
        'sk-ant-test-CHANGED-0009',
      );
      await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
      await tester.pumpAndSettle();
      await save(tester);
      expect(env.readAsStringSync(), before);
    });

    // W3c: the .env is read again after git answers.
    testWidgets('una riga scritta mentre git risponde non si perde', (
      tester,
    ) async {
      final git = await pump(tester, git: _Git());
      await setVar(tester, 'DEBUG', '1');
      const agent = '${before}DATABASE_URL=postgres://localhost/app\n';
      git.onRepo = () => env.writeAsStringSync(agent);
      await save(tester);
      expect(env.readAsStringSync(), agent);
      expect(
        find.text('Il .env è cambiato sul disco: ricaricalo prima di salvare'),
        findsOneWidget,
      );
    });

    // W3d: after ignore(), git is asked again; a rule it does not apply
    // means nothing is written.
    testWidgets('se git non ignora il .env neanche dopo, non si scrive', (
      tester,
    ) async {
      await pump(tester, git: _Git()..ignoreHasNoEffect = true);
      await setVar(tester, 'OPENAI_API_KEY', 'sk-proj-test-panel-0002');
      await save(tester);
      expect(env.readAsStringSync(), before);
      expect(
        find.text('Il .gitignore non si aggiorna: il .env non è salvato.'),
        findsOneWidget,
      );
    });

    // W3f: a second «Salva» while the first waits for git does not start.
    testWidgets('un secondo «Salva» mentre git risponde non parte', (
      tester,
    ) async {
      final git = await pump(tester, git: _Git());
      await setVar(tester, 'DEBUG', '1');
      git.gate = Completer<void>();
      final asked = git.repoCalls;
      await tester.runAsync(() async {
        await tester.tap(find.text('Salva'));
        await tester.tap(find.text('Salva'));
        // Until the first save asks git, at most 3 s; then time for a
        // second one, were there one, to ask it too.
        for (var i = 0; i < 150 && git.repoCalls == asked; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      expect(git.repoCalls, asked + 1);
      await tester.runAsync(() async {
        git.gate!.complete();
        for (
          var i = 0;
          i < 150 && !env.readAsStringSync().contains('DEBUG');
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(env.readAsStringSync(), '${before}DEBUG=1\n');
    });

    // R6: once the .env stops being tracked, the refusal that asked for it
    // goes.
    testWidgets('«Smetti di tracciarlo» toglie il rifiuto che lo chiedeva', (
      tester,
    ) async {
      final git = await pump(tester, git: _Git(tracked: true));
      await setVar(tester, 'OPENAI_API_KEY', 'sk-proj-test-panel-0002');
      await save(tester);
      const refusal =
          'Prima smetti di tracciare il .env: la chiave finirebbe nei commit.';
      expect(find.text(refusal), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('env-untrack')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('env-untrack-confirm')));
      await tester.pumpAndSettle();
      expect(git.untrackCalls, 1);
      expect(find.text(refusal), findsNothing);
    });

    testWidgets('un .env tracciato: le altre variabili si salvano', (
      tester,
    ) async {
      final git = await pump(tester, git: _Git(tracked: true));
      await setVar(tester, 'DEBUG', '1');
      await save(tester);
      expect(env.readAsStringSync(), '${before}DEBUG=1\n');
      expect(git.ignoredCalls, 0, reason: 'a tracked file ignores rules');
    });
  });

  // Security review of 2026-11-23, F5: a .env that links outside the
  // project is neither replaced by a copy nor written through.
  testWidgets('un .env collegamento non si modifica da qui, e lo dice', (
    tester,
  ) async {
    final outside = Directory.systemTemp.createTempSync('env_panel_shared');
    addTearDown(() => outside.deleteSync(recursive: true));
    final shared = File('${outside.path}/shared.env')
      ..writeAsStringSync('PORT=3000\n');
    env.deleteSync();
    Link(env.path).createSync(shared.path);
    final git = await pump(tester);
    expect(
      find.text(
        'Il .env è un collegamento a ${shared.path}: non lo modifico da '
        'qui. Cambia le variabili in quel file.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('env-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('env-name-field')), 'X');
    await tester.enterText(find.byKey(const ValueKey('env-value-field')), '1');
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();
    await save(tester);
    expect(FileSystemEntity.isLinkSync(env.path), isTrue);
    expect(shared.readAsStringSync(), 'PORT=3000\n');
    // W1e: the panel stops before git, so the .gitignore is not touched.
    expect(git.ignoredCalls, 0);
  });

  test('i testi di una verifica', () {
    expect(keyCheckLabel(KeyCheck.valid), 'valida');
    expect(keyCheckLabel(KeyCheck.invalid), 'non valida');
    expect(keyCheckLabel(KeyCheck.offline), 'nessuna rete');
    expect(keyCheckLabel(KeyCheck.error), 'non verificabile ora');
    expect(kCloudKeyEnvVars, contains('ANTHROPIC_API_KEY'));
  });

  testWidgets('badges read GitHub', (tester) async {
    await pump(tester, github: _Github(_readyGithub()));
    expect(
      find.byKey(const ValueKey('env-gh-badge-ANTHROPIC_API_KEY')),
      findsOneWidget,
    );
    expect(find.text('GitHub: segreto, da aggiornare'), findsOneWidget);
    expect(find.text('GitHub: variabile, uguale'), findsOneWidget);
    expect(
      find.text('1 segreto e 1 variabile dal .env · 1 da aggiornare'),
      findsOneWidget,
    );
  });

  testWidgets('draft disables send and badges read the saved file', (
    tester,
  ) async {
    await pump(tester, github: _Github(_readyGithub()));
    await tester.tap(find.byKey(const ValueKey('env-edit-PORT')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('env-value-field')),
      '4000',
    );
    await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
    await tester.pumpAndSettle();

    final send = tester.widget<GlassButton>(
      find.byKey(const ValueKey('env-gh-send')),
    );
    expect(send.onPressed, isNull);
    expect(find.text('Salva prima le modifiche'), findsOneWidget);
    // The draft says 4000; GitHub is compared with the saved 3000.
    expect(find.text('GitHub: variabile, uguale'), findsOneWidget);
  });

  testWidgets('send dialog sends the saved values and reloads', (tester) async {
    final github = _Github(_readyGithub());
    await pump(tester, github: github);
    expect(github.reads, 1);
    await tester.tap(find.byKey(const ValueKey('env-gh-send')));
    await tester.pumpAndSettle();
    // The stale secret is preselected: «Manda 1».
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pumpAndSettle();
    expect(github.sent, [('ANTHROPIC_API_KEY', _key)]);
    await tester.tap(find.byKey(const ValueKey('env-gh-go')));
    await tester.pumpAndSettle();
    expect(github.reads, 2);
  });

  testWidgets('a project without GitHub says so', (tester) async {
    await pump(tester);
    expect(
      find.text('Il progetto non è ancora online: pubblicalo dalla card GIT.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('env-gh-badge-PORT')), findsNothing);
  });

  testWidgets('a .env changed on disk stops «Manda a GitHub…»', (tester) async {
    final github = _Github(_readyGithub());
    await pump(tester, github: github);
    // An agent rotates the key while the panel is open.
    env.writeAsStringSync('ANTHROPIC_API_KEY=sk-ant-rotated-0002\nPORT=3000\n');
    await tester.tap(find.byKey(const ValueKey('env-gh-send')));
    await tester.pumpAndSettle();
    expect(find.text('Manda a GitHub'), findsNothing);
    expect(
      find.text('Il .env è cambiato sul disco: ricaricalo prima di salvare'),
      findsOneWidget,
    );
    expect(github.sent, isEmpty);
  });

  testWidgets('a name GitHub has as secret and variable says so', (
    tester,
  ) async {
    final snapshot = _readyGithub();
    await pump(
      tester,
      github: _Github(
        EnvGithubSnapshot(
          reach: GithubReach.ready,
          login: snapshot.login,
          repo: snapshot.repo,
          secrets: [...snapshot.secrets, GhSecretRow('PORT', _sentAt)],
          variables: snapshot.variables,
          sync: snapshot.sync,
        ),
      ),
    );
    expect(
      find.text('GitHub: segreto, valore sconosciuto · anche variabile'),
      findsOneWidget,
    );
  });

  group('copia cifrata', () {
    const sameCopy = VaultStatus(
      VaultState.same,
      copyExists: true,
      envExists: true,
    );

    testWidgets('a save refreshes the copy, only if there is one', (
      tester,
    ) async {
      final vault = FakeEnvVaultOps(status_: sameCopy);
      await pump(tester, vault: vault);
      await tester.tap(find.byKey(const ValueKey('env-edit-PORT')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('env-value-field')),
        '4000',
      );
      await tester.tap(find.byKey(const ValueKey('env-dialog-ok')));
      await tester.pumpAndSettle();
      await save(tester);
      expect(vault.refreshes, [(false, true)]);
    });

    testWidgets('replacing a copy made with another key asks first', (
      tester,
    ) async {
      final vault = FakeEnvVaultOps(
        status_: const VaultStatus(
          VaultState.foreignKey,
          copyExists: true,
          envExists: true,
        ),
      );
      await pump(tester, vault: vault);
      await tester.tap(find.byKey(const ValueKey('env-vault-replace')));
      await tester.pumpAndSettle();
      expect(find.text('Sostituire la copia cifrata?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('env-vault-replace-keep')));
      await tester.pumpAndSettle();
      expect(vault.refreshes, isEmpty);

      await tester.tap(find.byKey(const ValueKey('env-vault-replace')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('env-vault-replace-go')));
      await tester.pumpAndSettle();
      expect(vault.refreshes, [(true, false)]);
    });

    // Post-merge review F2: «Aggiorna» writes the .env over the copy; names
    // only the copy holds leave it, and the person is told first.
    testWidgets('«Aggiorna» asks before names leave the copy', (tester) async {
      final vault = FakeEnvVaultOps(
        status_: const VaultStatus(
          VaultState.differs,
          diff: EnvNameDiff(back: ['B', 'C'], changed: ['A']),
          copyExists: true,
          envExists: true,
        ),
      );
      await pump(tester, vault: vault);
      await tester.tap(find.byKey(const ValueKey('env-vault-refresh')));
      await tester.pumpAndSettle();
      expect(find.text('Aggiornare la copia cifrata?'), findsOneWidget);
      expect(find.textContaining('B, C'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('env-vault-drop-keep')));
      await tester.pumpAndSettle();
      expect(vault.refreshes, isEmpty);

      await tester.tap(find.byKey(const ValueKey('env-vault-refresh')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('env-vault-drop-go')));
      await tester.pumpAndSettle();
      expect(vault.refreshes, [(false, false)]);
    });

    // Review of 7a8aa9c6, vault-f2-stale-status: the question came from
    // the state read when the panel opened, and the refresh checked nothing.
    testWidgets('«Aggiorna» asks from the state read now, and allows only '
        'those names', (tester) async {
      final vault = FakeEnvVaultOps(
        status_: const VaultStatus(
          VaultState.differs,
          diff: EnvNameDiff(changed: ['A']),
          copyExists: true,
          envExists: true,
        ),
      );
      await pump(tester, vault: vault);
      // An agent removes B from the .env while the panel stays open.
      vault.status_ = const VaultStatus(
        VaultState.differs,
        diff: EnvNameDiff(back: ['B'], changed: ['A']),
        copyExists: true,
        envExists: true,
      );
      await tester.tap(find.byKey(const ValueKey('env-vault-refresh')));
      await tester.pumpAndSettle();
      expect(find.text('Aggiornare la copia cifrata?'), findsOneWidget);
      expect(find.textContaining(': B.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('env-vault-drop-go')));
      await tester.pumpAndSettle();
      expect(vault.allowedDrops, [
        {'B'},
      ]);
    });

    testWidgets('a name that leaves after the question stops «Aggiorna»', (
      tester,
    ) async {
      final vault = FakeEnvVaultOps(
        status_: const VaultStatus(
          VaultState.differs,
          diff: EnvNameDiff(changed: ['A']),
          copyExists: true,
          envExists: true,
        ),
      )..refreshResult = const VaultRefreshResult(VaultRefresh.wouldDrop);
      await pump(tester, vault: vault);
      await tester.tap(find.byKey(const ValueKey('env-vault-refresh')));
      await tester.pumpAndSettle();
      expect(vault.allowedDrops, [<String>{}]);
      expect(find.textContaining('cambiato mentre decidevi'), findsOneWidget);
    });

    testWidgets('«Aggiorna» that drops no name does not ask', (tester) async {
      final vault = FakeEnvVaultOps(
        status_: const VaultStatus(
          VaultState.differs,
          diff: EnvNameDiff(changed: ['A'], gone: ['N']),
          copyExists: true,
          envExists: true,
        ),
      );
      await pump(tester, vault: vault);
      await tester.tap(find.byKey(const ValueKey('env-vault-refresh')));
      await tester.pumpAndSettle();
      expect(find.text('Aggiornare la copia cifrata?'), findsNothing);
      expect(vault.refreshes, [(false, false)]);
    });

    testWidgets('a first copy in a public repo asks first', (tester) async {
      final vault = FakeEnvVaultOps(
        status_: const VaultStatus(VaultState.noCopy, envExists: true),
      );
      final snapshot = _readyGithub();
      await pump(
        tester,
        vault: vault,
        github: _Github(
          EnvGithubSnapshot(
            reach: GithubReach.ready,
            login: snapshot.login,
            repo: snapshot.repo,
            isPublic: true,
          ),
        ),
      );
      expect(find.byKey(const ValueKey('env-vault-public')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('env-vault-refresh')));
      await tester.pumpAndSettle();
      expect(find.text('Creare la copia in un repo pubblico?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('env-vault-public-keep')));
      await tester.pumpAndSettle();
      expect(vault.refreshes, isEmpty);

      await tester.tap(find.byKey(const ValueKey('env-vault-refresh')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('env-vault-public-go')));
      await tester.pumpAndSettle();
      expect(vault.refreshes, [(false, false)]);
    });

    testWidgets('a private repo creates the copy without asking', (
      tester,
    ) async {
      final vault = FakeEnvVaultOps(
        status_: const VaultStatus(VaultState.noCopy, envExists: true),
      );
      await pump(tester, vault: vault, github: _Github(_readyGithub()));
      await tester.tap(find.byKey(const ValueKey('env-vault-refresh')));
      await tester.pumpAndSettle();
      expect(vault.refreshes, [(false, false)]);
    });

    testWidgets('a restore reloads the rows from disk', (tester) async {
      final vault = FakeEnvVaultOps(
        status_: const VaultStatus(
          VaultState.differs,
          diff: EnvNameDiff(back: ['NEW']),
          copyExists: true,
          envExists: true,
        ),
        restoreText: 'NEW=1\n',
      );
      await pump(tester, vault: vault);
      expect(find.text('NEW'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('env-vault-restore')));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('env-vault-restore-go')));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      expect(env.readAsStringSync(), 'NEW=1\n');
      expect(find.text('NEW'), findsOneWidget);
      expect(find.text('PORT'), findsNothing);
    });

    testWidgets('a restore waits for the draft to be saved', (tester) async {
      final vault = FakeEnvVaultOps(
        status_: const VaultStatus(
          VaultState.differs,
          diff: EnvNameDiff(back: ['NEW']),
          copyExists: true,
          envExists: true,
        ),
      );
      await pump(tester, vault: vault);
      await tester.tap(find.byKey(const ValueKey('env-delete-PORT')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('env-vault-restore')));
      await tester.pumpAndSettle();
      expect(
        find.text('Salva prima le modifiche, poi ripristina.'),
        findsOneWidget,
      );
      expect(vault.opens, 0);
    });
  });

  testWidgets('the state is read again after any key dialog', (tester) async {
    final vault = FakeEnvVaultOps(status_: const VaultStatus(VaultState.noKey));
    await pump(tester, vault: vault);
    final before = vault.statusReads;
    await tester.tap(find.byKey(const ValueKey('env-vault-create-key')));
    await tester.pumpAndSettle();
    // The fake cannot make a key: the dialog says so and closes «false».
    await tester.tap(find.byKey(const ValueKey('env-vault-done')));
    await tester.pumpAndSettle();
    expect(vault.statusReads, greaterThan(before));
  });

  testWidgets('«Crea la copia cifrata» waits to know if the repo is public', (
    tester,
  ) async {
    final vault = FakeEnvVaultOps(
      status_: const VaultStatus(VaultState.noCopy, envExists: true),
    );
    final snapshot = _readyGithub();
    final github = _Github(
      EnvGithubSnapshot(
        reach: GithubReach.ready,
        login: snapshot.login,
        repo: snapshot.repo,
        isPublic: true,
      ),
    )..hold = Completer<void>();
    await pump(tester, vault: vault, github: github);
    await tester.tap(find.byKey(const ValueKey('env-vault-refresh')));
    await tester.pump();
    expect(vault.refreshes, isEmpty);
    github.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Creare la copia in un repo pubblico?'), findsOneWidget);
    expect(vault.refreshes, isEmpty);
  });
}
