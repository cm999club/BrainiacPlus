import 'dart:io';

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/connections/git/git_providers.dart';
import 'package:brainiac_plus/features/connections/git/git_section.dart';
import 'package:brainiac_plus/features/connections/git/git_ssh_sections.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/git_hosts/fake_git_host.dart';
import 'git_page_harness.dart';

/// gitlab.com's real Ed25519 host key, as `ssh-keyscan` says it.
const _gitlabKey =
    'ssh-ed25519 '
    'AAAAC3NzaC1lZDI1NTE5AAAAIAfuCHKVTjquxvt6CM6tdG4SLp1Btn/nOeHHE5UOzRdf';

void main() {
  late GitPageHarness page;
  late List<String> copied;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    page = GitPageHarness();
    copied = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    await page.dispose();
  });

  Finder key(String k) => find.byKey(ValueKey(k));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 3)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<ProviderContainer> open(WidgetTester tester, GitTab tab) async {
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final scope = ProviderContainer(
      overrides: [...page.overrides, gitTabProvider.overrideWith((_) => tab)],
    );
    addTearDown(scope.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: const MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: GitSection())),
        ),
      ),
    );
    await settle(tester);
    return scope;
  }

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k));
    await tester.tap(key(k));
    await settle(tester);
  }

  Future<void> write(WidgetTester tester, String k, String text) async {
    await tester.enterText(key(k), text);
    await tester.pump();
  }

  String said(WidgetTester tester, String k) =>
      tester.widget<Text>(key(k)).data!;

  group('the three tiles', () {
    testWidgets('say how each one is doing and open it', (tester) async {
      page
        ..onGithub()
        ..gitlab('gitlab.com')
        ..store.put(page.account('gitlab.com'));
      await open(tester, GitTab.git);
      expect(said(tester, 'git.state.git'), 'Firma Ada Rossi');
      expect(said(tester, 'git.state.github'), '@ada');
      expect(said(tester, 'git.state.gitlab'), '@ada su gitlab.com');
      expect(key('git.signer'), findsOne);

      await tap(tester, 'git.pick.github');
      expect(key('gh.card'), findsOne);
      expect(key('git.signer'), findsNothing);
      await tap(tester, 'git.pick.gitlab');
      expect(key('git.account.gitlab.com'), findsOne);
    });

    testWidgets('the token that ended comes before everything', (tester) async {
      page.store
        ..put(page.account('gitlab.com'))
        ..put(
          page.account('gitlab.example.com', until: DateTime.utc(2026, 12, 1)),
        );
      await open(tester, GitTab.git);
      expect(
        said(tester, 'git.state.gitlab'),
        'Token scaduto: gitlab.example.com',
      );
    });

    testWidgets('without the ones left out, the first is open', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: page.overrides,
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: GitSection(tabs: [GitTab.github, GitTab.gitlab]),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      expect(key('git.pick.git'), findsNothing);
      expect(key('gh.card'), findsOne);
      await tap(tester, 'git.pick.gitlab');
      expect(key('git.gitlab.first'), findsOne);
    });
  });

  group('who signs', () {
    testWidgets('writes only what changed', (tester) async {
      await open(tester, GitTab.git);
      await write(tester, 'git.signer.name', 'Ada R.');
      await tap(tester, 'git.signer.save');
      expect(page.git, {
        'user.name': 'Ada R.',
        'user.email': 'ada@example.com',
        'init.defaultbranch': 'main',
      });
      expect(
        find.text(
          'Salvato: vale dalla prossima versione, in tutti i progetti.',
        ),
        findsOne,
      );
      expect(said(tester, 'git.state.git'), 'Firma Ada R.');
    });

    testWidgets('refuses an address that is not one, and an empty name', (
      tester,
    ) async {
      await open(tester, GitTab.git);
      await write(tester, 'git.signer.email', 'ada.example.com');
      await tap(tester, 'git.signer.save');
      expect(find.textContaining('Questa email non è completa'), findsOne);
      await write(tester, 'git.signer.email', 'ada@example.com');
      await write(tester, 'git.signer.name', ' ');
      await tap(tester, 'git.signer.save');
      expect(find.text('Scrivi il nome con cui firmare.'), findsOne);
      expect(page.git!['user.name'], 'Ada Rossi');
      expect(page.git!['user.email'], 'ada@example.com');
    });

    testWidgets('offers the private addresses of the accounts', (tester) async {
      page
        ..onGithub()
        ..gitlab('gitlab.com')
        ..store.put(page.account('gitlab.com'));
      await open(tester, GitTab.git);
      expect(key('git.signer.private.GitHub'), findsOne);
      await tap(tester, 'git.signer.private.gitlab.com');
      await tap(tester, 'git.signer.save');
      expect(page.git!['user.email'], '7-ada@users.noreply.gitlab.com');
      // The one in use is offered no more.
      expect(key('git.signer.private.gitlab.com'), findsNothing);
    });

    for (final (os, command) in [
      (HostOs.linux, 'sudo apt install git'),
      (HostOs.macos, 'brew install git'),
      (HostOs.windows, 'winget install --id Git.Git -e'),
    ]) {
      testWidgets('without git: one click installs it on ${os.name}', (
        tester,
      ) async {
        page
          ..git = null
          ..os = os;
        await open(tester, GitTab.git);
        expect(said(tester, 'git.state.git'), 'Git non è installato');
        expect(find.text(command), findsOne);
        await tap(tester, 'git.install');
        expect(page.installed, isEmpty);
        await tap(tester, 'sys-install.confirm');
        expect(page.installed, ['git']);
        expect(key('git.signer.name'), findsOne);
        expect(said(tester, 'git.state.git'), 'Git non sa chi firma');
      });
    }
  });

  group('the keys', () {
    testWidgets('makes the first, and shows only its public half', (
      tester,
    ) async {
      await open(tester, GitTab.git);
      await tap(tester, 'git.key.make');
      expect(key('git.key.id_ed25519'), findsOne);
      expect(
        find.text('Chiave creata. Ora aggiungila ai tuoi account.'),
        findsOne,
      );
      await tap(tester, 'git.key.copy.id_ed25519');
      expect(copied.single, startsWith('ssh-ed25519 AAAA'));
      expect(copied.single, isNot(contains('private')));
    });

    testWidgets('GitHub gets it by hand: copied, and its page open', (
      tester,
    ) async {
      page.withKey();
      await open(tester, GitTab.git);
      await tap(tester, 'git.key.give.id_ed25519.GitHub');
      expect(copied.single, startsWith('ssh-ed25519 AAAA'));
      expect(page.opened, [Uri.parse(kGithubNewKeyPage)]);
    });

    testWidgets('a connected GitLab gets it from here, after a yes', (
      tester,
    ) async {
      final server = page.gitlab('gitlab.com');
      page
        ..withKey()
        ..store.put(page.account('gitlab.com'));
      await open(tester, GitTab.git);
      await tap(tester, 'git.key.give.id_ed25519.gitlab.com');
      expect(server.lines, isNot(contains('POST /api/v4/user/keys')));
      await tap(tester, 'git.key.add.go');
      expect(server.lines, contains('POST /api/v4/user/keys'));
      expect(find.text('Chiave aggiunta a gitlab.com.'), findsOne);
    });

    testWidgets('a key the server has already is no fault', (tester) async {
      final server = page.gitlab('gitlab.com');
      server.answers['POST /api/v4/user/keys'] = json({
        'message': {
          'fingerprint_sha256': ['has already been taken'],
        },
      }, status: 400);
      page
        ..withKey()
        ..store.put(page.account('gitlab.com'));
      await open(tester, GitTab.git);
      await tap(tester, 'git.key.give.id_ed25519.gitlab.com');
      await tap(tester, 'git.key.add.go');
      expect(find.text('gitlab.com conosce già questa chiave.'), findsOne);
    });

    testWidgets('a key without its private half is not offered around', (
      tester,
    ) async {
      page.withKey('id_ed25519', false);
      await open(tester, GitTab.git);
      expect(key('git.key.id_ed25519'), findsOne);
      expect(key('git.key.give.id_ed25519.GitHub'), findsNothing);
    });
  });

  group('the servers one knows', () {
    File known() => File('${page.home.path}/.ssh/known_hosts');

    testWidgets('nothing is trusted before the yes; then it tries to enter', (
      tester,
    ) async {
      page.ssh
        ..shows = {
          'gitlab.com': [_gitlabKey],
        }
        ..greets = {
          'gitlab.com': const ProcessRunResult.ok('Welcome to GitLab, @ada!'),
        };
      await open(tester, GitTab.git);
      expect(pill(tester, 'git.place.state.gitlab.com'), 'Mai visto');
      await tap(tester, 'git.place.look.gitlab.com');
      expect(known().existsSync(), isFalse);
      await tap(tester, 'git.place.trust.gitlab.com');
      expect(known().readAsStringSync(), contains('gitlab.com ssh-ed25519 '));
      expect(pill(tester, 'git.place.state.gitlab.com'), 'Riconosciuto');
      expect(find.text('Si entra, come ada.'), findsOne);
    });

    testWidgets('who answers as codeberg.org with another key is refused', (
      tester,
    ) async {
      page.ssh.shows = {
        'codeberg.org': [
          'ssh-ed25519 '
              'AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl',
        ],
      };
      await open(tester, GitTab.git);
      await write(tester, 'git.place.address', 'codeberg.org');
      await tap(tester, 'git.place.add');
      await tap(tester, 'git.place.look.codeberg.org');
      expect(find.textContaining('non ha le chiavi di codeberg.org'), findsOne);
      expect(key('git.place.trust.codeberg.org'), findsNothing);
      expect(known().existsSync(), isFalse);
    });

    testWidgets('a server of one\'s own: the app shows, the person compares', (
      tester,
    ) async {
      page.ssh.shows = {
        'git.example.org': [_gitlabKey],
      };
      await open(tester, GitTab.git);
      await write(tester, 'git.place.address', 'git.example.org');
      await tap(tester, 'git.place.add');
      await tap(tester, 'git.place.look.git.example.org');
      expect(find.textContaining('SHA256:'), findsWidgets);
      await tap(tester, 'git.place.trust.git.example.org');
      expect(known().readAsStringSync(), contains('git.example.org ssh-ed'));
    });

    testWidgets('an address that is none says so', (tester) async {
      await open(tester, GitTab.git);
      await write(tester, 'git.place.address', '-oProxyCommand=x');
      await tap(tester, 'git.place.add');
      expect(find.text('Non riconosco questo indirizzo.'), findsOne);
    });

    testWidgets('a key here that is not the published one asks to look', (
      tester,
    ) async {
      Directory('${page.home.path}/.ssh').createSync();
      // GitLab's key written as GitHub's.
      known().writeAsStringSync('github.com $_gitlabKey\n');
      await open(tester, GitTab.git);
      expect(
        find.textContaining('La chiave scritta qui per github.com'),
        findsOne,
      );
      expect(key('git.place.try.github.com'), findsNothing);
      expect(key('git.place.look.github.com'), findsOne);
    });
  });

  group('connecting', () {
    testWidgets('gitlab.com: the page with the token ready, then in', (
      tester,
    ) async {
      page.gitlab('gitlab.com');
      await open(tester, GitTab.gitlab);
      await tap(tester, 'git.form.make');
      expect(page.opened.single.host, 'gitlab.com');
      expect(page.opened.single.queryParameters['scopes'], 'api');
      await tap(tester, 'git.form.connect');
      expect(find.text('Incolla qui il token.'), findsOne);

      await write(tester, 'git.form.token', '  glpat-MINE\n');
      await tap(tester, 'git.form.connect');
      final kept = page.store.read().single;
      expect(kept.token, 'glpat-MINE');
      expect(kept.username, 'ada');
      expect(kept.expiresAt, DateTime.utc(2027, 6, 20));
      expect(key('git.account.gitlab.com'), findsOne);
      expect(find.textContaining('glpat-'), findsNothing);
    });

    testWidgets('a wrong token stays in the field, and nothing is kept', (
      tester,
    ) async {
      page.gitlab('gitlab.com');
      await open(tester, GitTab.gitlab);
      await write(tester, 'git.form.token', 'wrong');
      await tap(tester, 'git.form.connect');
      expect(find.textContaining('Il token non è valido'), findsOne);
      expect(page.store.read(), isEmpty);
    });

    testWidgets('a server of one\'s own is found by a project\'s address', (
      tester,
    ) async {
      page.gitlab('gitlab.example.com');
      await open(tester, GitTab.gitlab);
      await tap(tester, 'git.form.own');
      await write(
        tester,
        'git.form.address',
        'https://gitlab.example.com/studio/sito',
      );
      await tap(tester, 'git.form.look');
      expect(find.text('Trovato: GitLab su gitlab.example.com.'), findsOne);
      await write(tester, 'git.form.token', 'glpat-A');
      await tap(tester, 'git.form.connect');
      expect(page.store.read().single.server.label, 'gitlab.example.com');
    });

    testWidgets('a Gitea typed under GitLab lands among the other servers', (
      tester,
    ) async {
      page.gitea('git.example.org');
      final scope = await open(tester, GitTab.gitlab);
      await tap(tester, 'git.form.own');
      await write(tester, 'git.form.address', 'git.example.org');
      await tap(tester, 'git.form.look');
      await write(tester, 'git.form.token', 'abc');
      await tap(tester, 'git.form.connect');
      expect(scope.read(gitTabProvider), GitTab.git);
      expect(key('git.account.git.example.org'), findsOne);
    });

    testWidgets('GitHub\'s address leads to its tab', (tester) async {
      final scope = await open(tester, GitTab.git);
      await tap(tester, 'git.others.add');
      await write(tester, 'git.form.address', 'github.com/ada/x');
      await tap(tester, 'git.form.look');
      expect(key('git.form.github'), findsOne);
      expect(page.asked.where((a) => a.contains('github.com')), isEmpty);
      await tester.tap(find.text('Vai a GitHub'));
      await settle(tester);
      expect(scope.read(gitTabProvider), GitTab.github);
    });

    testWidgets('a plain git server asks name, password and a project', (
      tester,
    ) async {
      page.servers['git.casa.example'] = FakeGitHost({
        'GET /orto.git/info/refs': (r) =>
            r.headers['Authorization'] == 'Basic YWRhOnNlY3JldA=='
            ? http.Response(
                'ok',
                200,
                headers: {
                  'content-type': 'application/x-git-upload-pack-advertisement',
                },
              )
            : http.Response('', 401),
      });
      await open(tester, GitTab.git);
      await tap(tester, 'git.others.add');
      await write(tester, 'git.form.address', 'https://git.casa.example');
      await tap(tester, 'git.form.look');
      await write(tester, 'git.form.user', 'ada');
      await write(tester, 'git.form.repo', 'orto');
      await write(tester, 'git.form.token', 'nope');
      await tap(tester, 'git.form.connect');
      expect(page.store.read(), isEmpty);
      await write(tester, 'git.form.token', 'secret');
      await tap(tester, 'git.form.connect');
      expect(page.store.read().single.kind, GitHostKind.other);
      expect(find.text('Solo mandare e scaricare versioni'), findsOne);
    });

    testWidgets('http in clear is refused before any call', (tester) async {
      await open(tester, GitTab.git);
      await tap(tester, 'git.others.add');
      await write(tester, 'git.form.address', 'http://git.example.org');
      await tap(tester, 'git.form.look');
      expect(key('git.form.found'), findsNothing);
      expect(page.asked.where((a) => a.contains('git.example.org')), isEmpty);
    });
  });

  group('an account', () {
    testWidgets('renews its token after a yes, and keeps the new one', (
      tester,
    ) async {
      final server = page.gitlab('gitlab.com');
      page.store.put(page.account('gitlab.com'));
      await open(tester, GitTab.gitlab);
      await tap(tester, 'git.account.renew.gitlab.com');
      expect(server.lines.where((l) => l.contains('rotate')), isEmpty);
      await tap(tester, 'git.renew.go');
      expect(server.lines.where((l) => l.contains('rotate')), hasLength(1));
      final kept = page.store.read().single;
      expect(kept.token, 'glpat-NEW');
      expect(kept.expiresAt, DateTime.utc(2027, 12, 29));
      expect(find.textContaining('Token rinnovato'), findsOne);
    });

    for (final revoke in [true, false]) {
      testWidgets('forgotten ${revoke ? 'and revoked there' : 'only here'}', (
        tester,
      ) async {
        final server = page.gitlab('gitlab.com');
        page.store.put(page.account('gitlab.com'));
        await open(tester, GitTab.gitlab);
        await tap(tester, 'git.account.forget.gitlab.com');
        if (!revoke) await tap(tester, 'git.forget.revoke');
        await tap(tester, 'git.forget.go');
        expect(page.store.read(), isEmpty);
        expect(
          server.lines.where((l) => l.startsWith('DELETE')),
          hasLength(revoke ? 1 : 0),
        );
        expect(key('git.gitlab.first'), findsOne);
      });
    }

    testWidgets('a revoke the server refuses is said, and it is gone here', (
      tester,
    ) async {
      final server = page.gitlab('gitlab.com');
      server.answers['DELETE /api/v4/personal_access_tokens/self'] = json({
        'message': 'boom',
      }, status: 500);
      page.store.put(page.account('gitlab.com'));
      await open(tester, GitTab.gitlab);
      await tap(tester, 'git.account.forget.gitlab.com');
      await tap(tester, 'git.forget.go');
      expect(page.store.read(), isEmpty);
      expect(find.textContaining('il token è ancora valido'), findsOne);
    });

    testWidgets('a token over: no renewing, a new one in its place', (
      tester,
    ) async {
      page
        ..gitlab('gitlab.com')
        ..store.put(
          page.account('gitlab.com', until: DateTime.utc(2026, 12, 20)),
        );
      await open(tester, GitTab.gitlab);
      expect(pill(tester, 'git.account.state.gitlab.com'), 'Token scaduto');
      expect(find.textContaining('Il token è scaduto'), findsOne);
      expect(key('git.account.renew.gitlab.com'), findsNothing);
      await tap(tester, 'git.account.change.gitlab.com');
      // The server is known: only the token is asked for.
      expect(key('git.form.address'), findsNothing);
      await write(tester, 'git.form.token', 'glpat-FRESH');
      await tap(tester, 'git.form.connect');
      expect(page.store.read().single.token, 'glpat-FRESH');
      expect(pill(tester, 'git.account.state.gitlab.com'), 'Collegato');
    });

    testWidgets('a token that may only push says what it cannot do', (
      tester,
    ) async {
      page
        ..gitlab('gitlab.com')
        ..store.put(page.account('gitlab.com', scopes: ['write_repository']));
      await open(tester, GitTab.gitlab);
      expect(find.text('Solo mandare e scaricare versioni'), findsOne);
      expect(find.textContaining('non crea progetti'), findsOne);
    });

    testWidgets('its last projects open on the server', (tester) async {
      page
        ..gitlab('gitlab.com')
        ..store.put(page.account('gitlab.com'));
      await open(tester, GitTab.gitlab);
      await tap(tester, 'git.repo.ada/ricettario');
      expect(page.opened, [Uri.parse('https://gitlab.com/ada/ricettario')]);
    });

    testWidgets('a server that does not answer keeps the account', (
      tester,
    ) async {
      page.store.put(page.account('gitlab.com'));
      await open(tester, GitTab.gitlab);
      expect(pill(tester, 'git.account.state.gitlab.com'), 'Non risponde');
      expect(page.store.read(), hasLength(1));
    });
  });
}

/// The word of a pill.
String pill(WidgetTester tester, String k) => tester
    .widget<Text>(
      find.descendant(of: find.byKey(ValueKey(k)), matching: find.byType(Text)),
    )
    .data!;
