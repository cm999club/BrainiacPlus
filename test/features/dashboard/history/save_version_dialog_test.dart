// «Salva versione» (spec 2026-12-27-save-version): the files, the message,
// the preview of a file and every road to GitHub.
import 'dart:io';

import 'package:brainiac_plus/core/git_history/diff_model.dart';
import 'package:brainiac_plus/core/git_history/history_reader.dart';
import 'package:brainiac_plus/core/git_history/save_and_update.dart';
import 'package:brainiac_plus/core/git_history/time_travel.dart';
import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/github/gh_publisher.dart';
import 'package:brainiac_plus/core/services/github/github_destination.dart';
import 'package:brainiac_plus/core/services/github/project_repo.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:brainiac_plus/features/dashboard/history/history_providers.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/save_version_dialog.dart';
import 'package:brainiac_plus/features/dashboard/history/widgets/save_version/file_preview_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'history_fakes.dart';

Future<ProcessRunResult> _no(List<String> _) async =>
    const ProcessRunResult.failed('no');

class _Publisher extends GhPublisher {
  _Publisher({this.pushStderr, this.origin = true})
    : super(gh: (_, _) async => const ProcessRunResult.ok(''), git: _no);
  String? pushStderr;
  bool origin;
  final did = <String>[];

  @override
  Future<OutgoingFacts> inspect(String root, {required bool first}) async =>
      OutgoingFacts(
        repo: ProjectRepo(
          isGitRoot: true,
          hasOrigin: origin,
          repo: origin ? 'me/app' : null,
        ),
        branch: 'main',
        commits: const [
          OutgoingCommit(
            sha: 'abcdef1234',
            authorName: 'Persona',
            authorEmail: 'persona@example.it',
            committerEmail: 'persona@example.it',
            subject: 'feat: add a',
          ),
        ],
      );

  @override
  Future<String?> publishRefusal(
    String root,
    String name,
    OutgoingFacts f,
  ) async => null;

  ProcessRunResult get _answer => pushStderr == null
      ? const ProcessRunResult.ok('')
      : ProcessRunResult(exitCode: 1, stdout: '', stderr: pushStderr!);

  @override
  Future<ProcessRunResult> push(String root, String branch) async {
    did.add('push $branch');
    return _answer;
  }

  @override
  Future<ProcessRunResult> publish(
    String root,
    String name, {
    required bool private,
  }) async {
    did.add('create $name ${private ? 'private' : 'public'}');
    return _answer;
  }

  @override
  Future<ProcessRunResult> publishThroughApi(
    String root,
    String name,
    String branch, {
    required String owner,
    required bool private,
  }) async {
    did.add('api $owner/$name ${private ? 'private' : 'public'}');
    return _answer;
  }

  @override
  Future<ProcessRunResult> connect(String root, String repo) async {
    did.add('connect $repo');
    origin = true;
    return const ProcessRunResult.ok('');
  }

  @override
  Future<({String? url, String? error})> openPullRequest(
    String root,
    String repo, {
    required String head,
    required String base,
    required String title,
    String body = '',
  }) async {
    did.add('pr $head > $base: $title');
    return (url: 'https://github.com/$repo/pull/7', error: null);
  }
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

HistoryFakes _fakes({List<WorkingChange>? changes, FakeReader? reader}) =>
    HistoryFakes(
      reader:
          reader ??
          FakeReader(
            commits: [commit('c1', 'feat: first')],
            changes:
                changes ??
                [
                  _c('lib/a.dart'),
                  _c('notes.md', code: '??'),
                  _c('.env', code: '??', secret: true),
                ],
          ),
      answer: 'feat: add a\n\nBecause.',
    );

final _opened = <Uri>[];

Future<void> _open(
  WidgetTester t,
  HistoryFakes f, {
  _Publisher? publisher,
  String path = kRoot,
  bool publish = false,
  Size size = const Size(1200, 900),
}) async {
  _opened.clear();
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        ...f.overrides,
        historyPublisherProvider.overrideWithValue(publisher ?? _Publisher()),
        ghAuthProvider.overrideWith(
          (ref) async => const GhAuth(installed: true, activeLogin: 'me'),
        ),
        githubOpenUrlProvider.overrideWithValue((uri) async {
          _opened.add(uri);
          return true;
        }),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () =>
                    showSaveVersion(context, path, publish: publish),
                child: const Text('apri'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('apri'));
  await t.pumpAndSettle();
}

final _fields = find.descendant(
  of: find.byType(FilePreviewDialog),
  matching: find.byType(TextField),
);

Finder _k(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester t, String key) async {
  await t.ensureVisible(_k(key));
  await t.pumpAndSettle();
  await t.tap(_k(key));
  await t.pumpAndSettle();
}

String _text(WidgetTester t, String key) =>
    t.widget<TextField>(_k(key)).controller!.text;

ButtonStyleButton _button(WidgetTester t, String key) =>
    t.widget<ButtonStyleButton>(
      find.descendant(
        of: _k(key),
        matching: find.bySubtype<ButtonStyleButton>(),
      ),
    );

bool _on(WidgetTester t, String key) => _button(t, key).onPressed != null;

void main() {
  group('the files', () {
    testWidgets('a secret stays out and has no tick', (t) async {
      final f = _fakes();
      await _open(t, f);
      expect(_k('hist.save.locked..env'), findsOneWidget);
      expect(_k('hist.save.file..env'), findsNothing);
      expect(
        find.text('Chiavi e password non entrano mai in una versione.'),
        findsOneWidget,
      );
      expect(find.text('2 di 3 file nella versione'), findsOneWidget);
    });

    testWidgets('only the ticked files are saved, with name and details', (
      t,
    ) async {
      final f = _fakes();
      await _open(t, f);
      await _tap(t, 'hist.save.file.notes.md');
      await _tap(t, 'hist.save.ok');
      expect(f.save.calls, ['save lib/a.dart | feat: add a\n\nBecause.']);
      expect(find.byType(SaveVersionDialog), findsNothing);
      expect(find.text('Versione salvata.'), findsOneWidget);
    });

    testWidgets('an ignored file is out, and leaves git only when asked', (
      t,
    ) async {
      final f = _fakes(
        changes: [_c('a.dart'), _c('build/out.js', ignored: true)],
      );
      await _open(t, f);
      expect(find.text('1 di 2 file nella versione'), findsOneWidget);
      await _tap(t, 'hist.save.stopFollowing');
      await _tap(t, 'hist.save.ok');
      expect(f.save.calls.single, endsWith('| unfollow build/out.js'));
    });

    testWidgets('search and filter narrow the list, not the version', (
      t,
    ) async {
      final f = _fakes();
      await _open(t, f);
      await t.enterText(_k('hist.save.search'), 'NOTE');
      await t.pumpAndSettle();
      expect(_k('hist.save.open.notes.md'), findsOneWidget);
      expect(_k('hist.save.open.lib/a.dart'), findsNothing);
      expect(find.text('2 di 3 file nella versione'), findsOneWidget);
      await _tap(t, 'hist.save.search.clear');
      await _tap(t, 'hist.save.filter.modified');
      expect(_k('hist.save.open.notes.md'), findsNothing);
      expect(_k('hist.save.open.lib/a.dart'), findsOneWidget);
    });

    testWidgets('nothing ticked: the button says why it is off', (t) async {
      final f = _fakes();
      await _open(t, f);
      await _tap(t, 'hist.save.all');
      expect(_on(t, 'hist.save.ok'), isFalse);
      await _tap(t, 'hist.save.all');
      expect(_on(t, 'hist.save.ok'), isTrue);
    });

    testWidgets('«Ignora» writes .gitignore in the project', (t) async {
      final dir = Directory.systemTemp.createTempSync('save_version');
      addTearDown(() => dir.deleteSync(recursive: true));
      final f = _fakes();
      await _open(t, f, path: dir.path);
      await _tap(t, 'hist.save.menu.notes.md');
      await _tap(t, 'hist.save.menu.ignore.notes.md');
      expect(File('${dir.path}/.gitignore').readAsStringSync(), '/notes.md\n');
      expect(_k('hist.save.notice'), findsOneWidget);
    });

    testWidgets('a refusal is said in the dialog, which stays', (t) async {
      final f = _fakes();
      f.save.next = const TravelRefused('niente da fare');
      await _open(t, f);
      await _tap(t, 'hist.save.ok');
      expect(_k('hist.save.error'), findsOneWidget);
      expect(find.text('niente da fare'), findsOneWidget);
    });

    testWidgets('a narrow window has everything, without overflow', (t) async {
      final f = _fakes();
      await _open(t, f, size: const Size(620, 700));
      expect(t.takeException(), isNull);
      await _tap(t, 'hist.save.where.github');
      expect(t.takeException(), isNull);
      expect(_on(t, 'hist.save.ok'), isTrue);
    });
  });

  group('the message', () {
    testWidgets('is proposed from the diff: a name and its details', (t) async {
      final f = _fakes();
      await _open(t, f);
      expect(_text(t, 'hist.save.message'), 'feat: add a');
      expect(_text(t, 'hist.save.details'), 'Because.');
      expect(f.llm.asked.single.first.content, contains('commit messages'));
    });

    testWidgets('In italiano asks again, and the old text comes back', (
      t,
    ) async {
      final f = _fakes();
      await _open(t, f);
      await t.enterText(_k('hist.save.message'), 'il mio nome');
      f.llm.answer = 'feat: aggiunta a';
      await _tap(t, 'hist.save.italian');
      expect(f.llm.asked.last.first.content, contains('in italiano'));
      expect(_text(t, 'hist.save.message'), 'feat: aggiunta a');
      await _tap(t, 'hist.save.restore');
      expect(_text(t, 'hist.save.message'), 'il mio nome');
    });

    testWidgets('closing over a text the person wrote asks first', (t) async {
      final f = _fakes();
      await _open(t, f);
      await t.enterText(_k('hist.save.message'), 'il mio nome');
      await t.pump();
      await _tap(t, 'hist.save.close');
      expect(_k('discard-confirm'), findsOneWidget);
    });
  });

  group('the preview', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('save_preview'));
    tearDown(() => dir.deleteSync(recursive: true));

    HistoryFakes withFiles() {
      File('${dir.path}/a.dart').writeAsStringSync('var one = 1;\n');
      File('${dir.path}/notes.md').writeAsStringSync('# Titolo\n\nciao\n');
      File('${dir.path}/.env').writeAsStringSync('KEY=topsecret\n');
      const stat = FileStat(path: 'a.dart', added: 1, removed: 1);
      return _fakes(
        reader: FakeReader(
          changes: [
            _c('a.dart'),
            _c('gone.txt', code: ' D'),
            _c('notes.md', code: '??'),
            _c('.env', code: '??', secret: true),
          ],
          stats: {
            kWorkingTree: const [stat],
          },
          saved: {'gone.txt': 'com\'era\n'},
          diffs: {
            '$kWorkingTree:a.dart': parseUnifiedDiff(
              'diff --git a/a.dart b/a.dart\n--- a/a.dart\n+++ b/a.dart\n'
              '@@ -1 +1 @@\n-var one = 0;\n+var one = 1;\n',
            ).single,
          },
        ),
      );
    }

    testWidgets('a click opens the document, then its changes with search', (
      t,
    ) async {
      final f = withFiles();
      await _open(t, f, path: dir.path);
      await _tap(t, 'hist.save.open.a.dart');
      expect(_k('hist.preview.done'), findsOneWidget);
      expect(find.textContaining('var one = 1;'), findsWidgets);
      await _tap(t, 'hist.preview.search');
      expect(find.byType(EditableText), findsWidgets);
      await _tap(t, 'hist.preview.tab.changes');
      await t.enterText(_k('hist.preview.find'), 'ONE');
      await t.pumpAndSettle();
      expect(find.text('1 di 2'), findsOneWidget);
      await _tap(t, 'hist.preview.nextHit');
      expect(find.text('2 di 2'), findsOneWidget);
    });

    testWidgets('Ctrl+F searches from the start, before any click', (t) async {
      final f = withFiles();
      Future<void> ctrlF() async {
        await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyF);
        await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await t.pumpAndSettle();
      }

      await _open(t, f, path: dir.path);
      await ctrlF();
      expect(
        t.widget<TextField>(_k('hist.save.search')).focusNode!.hasFocus,
        isTrue,
      );
      await _tap(t, 'hist.save.open.a.dart');
      final before = _fields.evaluate().length;
      await ctrlF();
      expect(_fields.evaluate().length, greaterThan(before));
    });

    testWidgets('the next file, a deleted one, says what it was', (t) async {
      final f = withFiles();
      await _open(t, f, path: dir.path);
      await _tap(t, 'hist.save.open.a.dart');
      await _tap(t, 'hist.preview.next');
      expect(
        find.textContaining('Questo file è stato eliminato'),
        findsOneWidget,
      );
      expect(find.textContaining('com\'era'), findsWidgets);
    });

    testWidgets('a secret is not shown', (t) async {
      final f = withFiles();
      await _open(t, f, path: dir.path);
      await _tap(t, 'hist.save.open..env');
      expect(find.textContaining('topsecret'), findsNothing);
      expect(find.textContaining('non lo mostro'), findsOneWidget);
    });

    testWidgets('its tick is the one of the list', (t) async {
      final f = withFiles();
      await _open(t, f, path: dir.path);
      await _tap(t, 'hist.save.open.a.dart');
      await _tap(t, 'hist.preview.in');
      await _tap(t, 'hist.preview.done');
      expect(t.widget<Checkbox>(_k('hist.save.file.a.dart')).value, isFalse);
    });
  });

  group('GitHub', () {
    testWidgets('saves, shows what leaves, pushes only on yes', (t) async {
      final f = _fakes();
      final pub = _Publisher();
      await _open(t, f, publisher: pub);
      await _tap(t, 'hist.save.where.github');
      expect(find.text('Privato'), findsWidgets);
      await _tap(t, 'hist.save.ok');
      expect(f.save.calls, hasLength(1));
      expect(pub.did, isEmpty);
      expect(find.text('me/app'), findsOneWidget);
      expect(find.text('feat: add a'), findsOneWidget);
      await _tap(t, 'hist.publish.confirm');
      expect(pub.did, ['push main']);
      await _tap(t, 'hist.publish.open');
      expect('${_opened.single}', 'https://github.com/me/app/tree/main');
    });

    testWidgets('«Non ora» pushes nothing, the version stays', (t) async {
      final f = _fakes();
      final pub = _Publisher();
      await _open(t, f, publisher: pub, publish: true);
      await _tap(t, 'hist.save.ok');
      await _tap(t, 'hist.publish.notNow');
      expect(pub.did, isEmpty);
      expect(f.save.calls, hasLength(1));
      expect(find.text('Versione salvata, non pubblicata.'), findsOneWidget);
    });

    testWidgets('a rejected push is explained, and a retry asks again', (
      t,
    ) async {
      final f = _fakes();
      final pub = _Publisher(
        pushStderr: ' ! [rejected] main -> main (fetch first)',
      );
      await _open(t, f, publisher: pub, publish: true);
      await _tap(t, 'hist.save.ok');
      await _tap(t, 'hist.publish.confirm');
      expect(find.text(kPushBehindText), findsOneWidget);
      pub.pushStderr = null;
      await _tap(t, 'hist.publish.retry');
      expect(pub.did, hasLength(1));
      await _tap(t, 'hist.publish.confirm');
      expect(_k('hist.publish.ok'), findsOneWidget);
    });

    testWidgets('a public repository is said in capitals, twice', (t) async {
      final f = _fakes()
        ..destination = () => const GithubDestination(
          state: DestinationState.ready,
          login: 'me',
          repo: 'me/app',
          isPrivate: false,
          branch: 'main',
          defaultBranch: 'main',
        );
      await _open(t, f, publish: true);
      expect(find.text('PUBBLICO'), findsWidgets);
      await _tap(t, 'hist.save.ok');
      expect(find.text('PUBBLICO'), findsOneWidget);
      expect(find.text('Chiunque su internet.'), findsOneWidget);
    });

    testWidgets('a branch can open its pull request, only if ticked', (
      t,
    ) async {
      final f = _fakes()
        ..destination = () => const GithubDestination(
          state: DestinationState.ready,
          login: 'me',
          repo: 'me/app',
          isPrivate: true,
          branch: 'prova',
          defaultBranch: 'main',
        );
      final pub = _Publisher();
      await _open(t, f, publisher: pub, publish: true);
      await _tap(t, 'hist.save.ok');
      await _tap(t, 'hist.publish.pr');
      await _tap(t, 'hist.publish.confirm');
      expect(pub.did.last, 'pr main > main: feat: add a');
      await _tap(t, 'hist.publish.openPr');
      expect('${_opened.single}', 'https://github.com/me/app/pull/7');
    });

    GithubDestination none({bool viaApp = false, bool canCreate = true}) =>
        GithubDestination(
          state: DestinationState.noRepository,
          login: 'me',
          viaApp: viaApp,
          branch: 'main',
          canCreate: canCreate,
        );

    testWidgets('a new repository is private unless told otherwise', (t) async {
      final f = _fakes()..destination = none;
      final pub = _Publisher(origin: false);
      await _open(t, f, publisher: pub, publish: true);
      expect(_text(t, 'hist.save.repoName'), 'app');
      await _tap(t, 'hist.save.ok');
      expect(find.text('repository nuovo'), findsOneWidget);
      await _tap(t, 'hist.publish.confirm');
      expect(pub.did, ['create app private']);
    });

    testWidgets('the app with the permission creates it through the API', (
      t,
    ) async {
      final f = _fakes()..destination = () => none(viaApp: true);
      final pub = _Publisher(origin: false);
      await _open(t, f, publisher: pub, publish: true);
      await _tap(t, 'hist.save.repoPublic');
      await _tap(t, 'hist.save.ok');
      await _tap(t, 'hist.publish.confirm');
      expect(pub.did, ['api me/app public']);
    });

    testWidgets('without the permission github.com opens filled in', (t) async {
      final f = _fakes()
        ..destination = () => none(viaApp: true, canCreate: false);
      await _open(t, f, publish: true);
      expect(_on(t, 'hist.save.ok'), isFalse);
      await _tap(t, 'hist.save.createOnGithub');
      expect(_opened.single.path, '/new');
      expect(_opened.single.queryParameters['name'], 'app');
      expect(_opened.single.queryParameters['visibility'], 'private');
    });

    testWidgets('signed out: the way in is here, saving still works', (
      t,
    ) async {
      final f = _fakes()
        ..destination = () => const GithubDestination(
          state: DestinationState.signedOut,
          repo: 'me/app',
          branch: 'main',
        );
      await _open(t, f, publish: true);
      expect(_k('hist.save.signIn'), findsOneWidget);
      expect(_on(t, 'hist.save.ok'), isFalse);
      await _tap(t, 'hist.save.where.local');
      expect(_on(t, 'hist.save.ok'), isTrue);
    });

    testWidgets('GitHub ahead: update first', (t) async {
      final f = _fakes();
      f.reader.ahead = const AheadBehind(
        ahead: 0,
        behind: 2,
        upstream: 'origin/main',
      );
      await _open(t, f, publish: true);
      expect(_k('hist.save.update'), findsOneWidget);
      expect(_on(t, 'hist.save.ok'), isFalse);
    });

    testWidgets('nothing to save, versions waiting: only publishing', (
      t,
    ) async {
      final f = _fakes(changes: []);
      f.reader.ahead = const AheadBehind(
        ahead: 2,
        behind: 0,
        upstream: 'origin/main',
      );
      final pub = _Publisher();
      await _open(t, f, publisher: pub, publish: true);
      expect(_k('hist.save.message'), findsNothing);
      await _tap(t, 'hist.save.ok');
      await _tap(t, 'hist.publish.confirm');
      expect(f.save.calls, isEmpty);
      expect(pub.did, ['push main']);
    });

    for (final state in DestinationState.values) {
      testWidgets('${state.name} draws, wide and narrow', (t) async {
        final f = _fakes()
          ..destination = () => GithubDestination(
            state: state,
            login: 'me',
            repo: 'me/app',
            host: 'example.org',
            branch: 'main',
            overSsh: true,
            defaultBranch: 'main',
          );
        await _open(t, f, publish: true);
        expect(t.takeException(), isNull);
        expect(_k('hist.save.github.${state.name}'), findsOneWidget);
        t.view.physicalSize = const Size(560, 640);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  });
}
