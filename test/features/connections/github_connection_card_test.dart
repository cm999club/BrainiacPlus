import 'dart:async';

import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/platform/package_service.dart';
import 'package:brainiac_plus/core/platform/system_installer.dart';
import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/github/github_app.dart';
import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/core/widgets/install/system_install_flow.dart';
import 'package:brainiac_plus/core/widgets/service_mark.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:brainiac_plus/features/connections/github_connection_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Runs implements ProcessRunner {
  _Runs(this.answer);
  final Future<ProcessRunResult> Function(String command) answer;

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) => answer('$executable ${args.join(' ')}');
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// The card over a fake gh that answers `auth status` with [statuses] in
  /// turn (the last one sticks): a status text, null for exit 127, or a
  /// whole [ProcessRunResult]. The calls given back are those alone: the
  /// last projects are asked apart.
  Future<List<List<String>>> pump(
    WidgetTester tester,
    List<Object?> statuses, {
    Future<PackageActionResult> Function()? install,
    HostOs os = HostOs.linux,
    List<String>? commands,
    String repos = '[]',
    Future<bool> Function(Uri)? openUrl,
    String? clientId,
  }) async {
    final calls = <List<String>>[];
    var i = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ghClientProvider.overrideWithValue(
            GhClient((args) async {
              if (args.first == 'api') return ProcessRunResult.ok(repos);
              calls.add(args);
              final s = statuses[i < statuses.length ? i : statuses.length - 1];
              i++;
              if (s is ProcessRunResult) return s;
              return s == null
                  ? const ProcessRunResult.failed('no gh', exitCode: 127)
                  : ProcessRunResult.ok(s as String);
            }),
          ),
          hostOsProvider.overrideWithValue(os),
          if (install != null)
            systemInstallerProvider.overrideWithValue(
              SystemInstaller(
                os: os,
                environment: const {
                  'LOCALAPPDATA': r'C:\Users\ada\AppData\Local',
                },
                isFile: (_) => true,
                runner: _Runs((command) async {
                  commands?.add(command);
                  return (await install()).ok
                      ? const ProcessRunResult.ok('')
                      : const ProcessRunResult.failed('no', exitCode: 1);
                }),
                apt: (names) {
                  commands?.add('apt ${names.join(' ')}');
                  return install();
                },
              ),
            ),
          if (openUrl != null) githubOpenUrlProvider.overrideWithValue(openUrl),
          if (clientId != null)
            githubAppClientIdProvider.overrideWithValue(clientId),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: GithubConnectionCard()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return calls;
  }

  const three =
      'github.com\n'
      '  ✓ Logged in to github.com account cm999club (keyring)\n'
      '  - Active account: true\n'
      '  - Token: gho_************************************\n'
      '  ✓ Logged in to github.com account other (keyring)\n'
      '  - Active account: false\n'
      '  - Token: gho_************************************\n';
  const one =
      'github.com\n'
      '  ✓ Logged in to github.com account cm999club (keyring)\n'
      '  - Active account: true\n';
  const out = 'You are not logged into any GitHub hosts.';

  testWidgets('logged in: the account, never the token', (tester) async {
    final calls = await pump(tester, [three]);
    expect(find.text('Collegato come cm999club'), findsOneWidget);
    expect(find.byKey(const ValueKey('gh.accounts')), findsOneWidget);
    expect(find.textContaining('gho_'), findsNothing);
    expect(find.textContaining('Token'), findsNothing);
    expect(find.byKey(const ValueKey('gh.install')), findsNothing);
    expect(calls, [
      ['auth', 'status'],
    ]);
  });

  testWidgets('logged in: GitHub\'s logo, the facts and the links', (
    tester,
  ) async {
    final opened = <Uri>[];
    await pump(
      tester,
      [three],
      openUrl: (u) async {
        opened.add(u);
        return true;
      },
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is ServiceMark && w.logos.contains(ServiceLogo.github),
      ),
      findsOneWidget,
    );
    expect(find.text('Collegato'), findsOneWidget);
    expect(find.text('@cm999club'), findsOneWidget);
    // No app token under flutter test: gh acts with its own login.
    expect(find.text('gh, dal terminale'), findsOneWidget);
    expect(find.byKey(const ValueKey('gh.row.expires')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('gh.profile')));
    await tester.tap(find.byKey(const ValueKey('gh.manage')));
    expect(opened, [
      Uri.parse('https://github.com/cm999club'),
      Uri.parse(kGithubAppAuthorizationsUrl),
    ]);

    // «Cambia account» shows the command, never runs it.
    expect(find.text('gh auth switch'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('gh.switch')));
    await tester.pumpAndSettle();
    expect(find.text('gh auth switch'), findsOneWidget);
  });

  testWidgets('the (i) opens what the link does and never does', (
    tester,
  ) async {
    await pump(tester, [out]);
    expect(find.text('Da collegare'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('info.github')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('info.dialog')), findsOneWidget);
    expect(find.text('GitHub in BrainiacPlus'), findsOneWidget);
    expect(find.text('Cosa non fa mai'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('info.close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('info.dialog')), findsNothing);
  });

  testWidgets('linked with gh alone: the app sign-in offered in plain sight', (
    tester,
  ) async {
    await pump(tester, [one]);
    expect(find.byKey(const ValueKey('gh.switch-to-app')), findsOneWidget);
    expect(find.text("Passa all'accesso dell'app"), findsOneWidget);
    expect(find.byKey(const ValueKey('ghapp.login')), findsNothing);
  });

  testWidgets('without the app registered, no offer to switch', (tester) async {
    await pump(tester, [one], clientId: '');
    expect(find.byKey(const ValueKey('gh.switch-to-app')), findsNothing);
  });

  testWidgets('one account: no line about switching', (tester) async {
    await pump(tester, [one]);
    expect(find.byKey(const ValueKey('gh.accounts')), findsNothing);
  });

  testWidgets('not logged in: the app login first, the terminal behind', (
    tester,
  ) async {
    await pump(tester, [out]);
    expect(find.text('GitHub non è collegato'), findsOneWidget);
    expect(find.byKey(const ValueKey('gh.signin')), findsOneWidget);
    expect(find.text('Accedi con GitHub'), findsOneWidget);
    expect(find.text('gh auth login'), findsNothing);
    expect(find.byKey(const ValueKey('gh.install')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('gh.other')));
    await tester.pumpAndSettle();
    expect(find.text('gh auth login'), findsOneWidget);
  });

  testWidgets('without the app registered, gh auth login in plain sight', (
    tester,
  ) async {
    await pump(tester, [out], clientId: '');
    expect(find.text('gh auth login'), findsOneWidget);
    expect(find.byKey(const ValueKey('gh.signin')), findsNothing);
    expect(find.byKey(const ValueKey('gh.other')), findsNothing);
  });

  testWidgets('gh timed out: unread, Ricontrolla, never gh auth login', (
    tester,
  ) async {
    final calls = await pump(tester, [
      const ProcessRunResult.failed('timeout', exitCode: 124),
      one,
    ]);
    expect(find.text('GitHub: stato non letto'), findsOneWidget);
    expect(find.text('GitHub non è collegato'), findsNothing);
    expect(find.text('gh auth login'), findsNothing);
    expect(find.byKey(const ValueKey('gh.install')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('gh.recheck')));
    await tester.pumpAndSettle();
    expect(find.text('Collegato come cm999club'), findsOneWidget);
    expect(calls, hasLength(2));
  });

  testWidgets('gh said nothing readable: unread, not «not logged in»', (
    tester,
  ) async {
    await pump(tester, [
      const ProcessRunResult(
        exitCode: 1,
        stdout: '',
        stderr: 'error connecting to api.github.com\n',
      ),
    ]);
    expect(find.text('GitHub: stato non letto'), findsOneWidget);
    expect(find.text('gh auth login'), findsNothing);
  });

  testWidgets('a failed Ricontrolla after a good read says so', (tester) async {
    final calls = await pump(tester, [
      one,
      const ProcessRunResult.failed('timeout', exitCode: 124),
      one,
    ]);
    expect(find.byKey(const ValueKey('gh.stale')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('gh.recheck')));
    await tester.pumpAndSettle();
    // The account read before stays, but the card does not pass it off
    // as fresh.
    expect(find.text('Collegato come cm999club'), findsOneWidget);
    expect(find.byKey(const ValueKey('gh.stale')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('gh.recheck')));
    // While gh is asked again the card says so, not «Riprova».
    await tester.pump();
    expect(find.byKey(const ValueKey('gh.rechecking')), findsOneWidget);
    expect(find.byKey(const ValueKey('gh.stale')), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gh.stale')), findsNothing);
    expect(calls, hasLength(3));
  });

  testWidgets('two failed Ricontrolla in a row keep the warning', (
    tester,
  ) async {
    await pump(tester, [
      one,
      const ProcessRunResult.failed('timeout', exitCode: 124),
    ]);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey('gh.recheck')));
      await tester.pumpAndSettle();
      expect(find.text('Collegato come cm999club'), findsOneWidget);
      expect(find.byKey(const ValueKey('gh.stale')), findsOneWidget);
    }
  });

  testWidgets('during a Ricontrolla the old state says it is being checked', (
    tester,
  ) async {
    final calls = <List<String>>[];
    final second = Completer<ProcessRunResult>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ghClientProvider.overrideWithValue(
            GhClient((args) {
              if (args.first == 'api') {
                return Future.value(const ProcessRunResult.ok('[]'));
              }
              calls.add(args);
              return calls.length == 1
                  ? Future.value(const ProcessRunResult.ok(one))
                  : second.future;
            }),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: GithubConnectionCard()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final recheck = find.byKey(const ValueKey('gh.recheck'));
    IconButton button() => tester.widget<IconButton>(recheck);
    expect(find.byKey(const ValueKey('gh.rechecking')), findsNothing);
    expect(button().onPressed, isNotNull);

    await tester.tap(recheck);
    await tester.pump();
    // The state read before stays, with a note that gh is being asked
    // again, and no second Ricontrolla meanwhile.
    expect(find.text('Collegato come cm999club'), findsOneWidget);
    expect(find.byKey(const ValueKey('gh.rechecking')), findsOneWidget);
    expect(find.text('Verifica in corso…'), findsOneWidget);
    expect(button().onPressed, isNull);
    await tester.tap(recheck, warnIfMissed: false);
    await tester.pump();
    expect(calls, hasLength(2));

    second.complete(const ProcessRunResult.ok(one));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gh.rechecking')), findsNothing);
    expect(button().onPressed, isNotNull);
    expect(calls, hasLength(2));
  });

  testWidgets('a Ricontrolla after a failed one: checking, then stale again', (
    tester,
  ) async {
    final third = Completer<ProcessRunResult>();
    var n = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ghClientProvider.overrideWithValue(
            GhClient((args) {
              if (args.first == 'api') {
                return Future.value(const ProcessRunResult.ok('[]'));
              }
              n++;
              return switch (n) {
                1 => Future.value(const ProcessRunResult.ok(one)),
                2 => Future.value(
                  const ProcessRunResult.failed('timeout', exitCode: 124),
                ),
                _ => third.future,
              };
            }),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: GithubConnectionCard()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final recheck = find.byKey(const ValueKey('gh.recheck'));
    await tester.tap(recheck);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gh.stale')), findsOneWidget);

    await tester.tap(recheck);
    await tester.pump();
    // No «Riprova con Ricontrolla» while the button is disabled.
    expect(find.text('Collegato come cm999club'), findsOneWidget);
    expect(find.byKey(const ValueKey('gh.rechecking')), findsOneWidget);
    expect(find.byKey(const ValueKey('gh.stale')), findsNothing);
    expect(tester.widget<IconButton>(recheck).onPressed, isNull);

    third.complete(const ProcessRunResult.failed('timeout', exitCode: 124));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gh.rechecking')), findsNothing);
    expect(find.byKey(const ValueKey('gh.stale')), findsOneWidget);
    expect(n, 3);
  });

  testWidgets('Ricontrolla asks gh again', (tester) async {
    final calls = await pump(tester, [out, one]);
    await tester.tap(find.byKey(const ValueKey('gh.recheck')));
    await tester.pumpAndSettle();
    expect(find.text('Collegato come cm999club'), findsOneWidget);
    expect(calls, hasLength(2));
  });

  testWidgets('not installed: one click installs gh, then opens the login', (
    tester,
  ) async {
    var installs = 0;
    final calls = await pump(
      tester,
      [null, out],
      install: () async {
        installs++;
        return const PackageActionResult(ok: true, message: 'gh installato.');
      },
    );
    expect(find.text('gh non è installato'), findsOneWidget);
    expect(find.text('sudo apt install gh'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('gh.other')));
    await tester.pumpAndSettle();
    expect(find.text('sudo apt install gh'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('gh.install-signin')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(installs, 0);

    await tester.tap(find.byKey(const ValueKey('gh.install-signin')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sys-install.confirm')));
    await tester.pumpAndSettle();
    expect(installs, 1);
    expect(find.text('GitHub non è collegato'), findsOneWidget);
    expect(calls, hasLength(2));
    // The login started right after: under flutter test there is no home
    // for the token, and the card says so.
    expect(
      find.text('Cartella home non trovata: accesso impossibile.'),
      findsOneWidget,
    );
  });

  testWidgets('without the app: install asks first, then reads gh again', (
    tester,
  ) async {
    var installs = 0;
    final calls = await pump(
      tester,
      [null, out],
      clientId: '',
      install: () async {
        installs++;
        return const PackageActionResult(ok: true, message: 'gh installato.');
      },
    );
    expect(find.text('sudo apt install gh'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('gh.install')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sys-install.confirm')));
    await tester.pumpAndSettle();
    expect(installs, 1);
    expect(find.text('GitHub non è collegato'), findsOneWidget);
    expect(calls, hasLength(2));
  });

  for (final (os, command, what) in [
    (HostOs.macos, 'brew install gh', 'install gh'),
    (HostOs.windows, 'winget install --id GitHub.cli -e', 'GitHub.cli'),
  ]) {
    testWidgets('${os.name}: shows and runs its own command, never apt', (
      tester,
    ) async {
      final commands = <String>[];
      await pump(
        tester,
        [null, out],
        os: os,
        commands: commands,
        install: () async => const PackageActionResult(ok: true, message: 'ok'),
      );
      await tester.tap(find.byKey(const ValueKey('gh.other')));
      await tester.pumpAndSettle();
      expect(find.text(command), findsOneWidget);
      expect(find.textContaining('apt'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('gh.install-signin')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('sys-install.confirm')));
      await tester.pumpAndSettle();
      expect(commands.single, contains(command.split(' ').first));
      expect(commands.single, contains(what));
    });
  }

  testWidgets('the last projects open on GitHub', (tester) async {
    final opened = <Uri>[];
    await pump(
      tester,
      [one],
      openUrl: (u) async {
        opened.add(u);
        return true;
      },
      repos:
          '[{"full_name":"cm999club/diario","html_url":'
          '"https://github.com/cm999club/diario","private":true,'
          '"default_branch":"main","pushed_at":"2026-12-28T10:00:00Z",'
          '"permissions":{"push":true}}]',
    );
    expect(find.text('Ultimi progetti'), findsOneWidget);
    await tester.tap(find.text('cm999club/diario'));
    expect(opened, [Uri.parse('https://github.com/cm999club/diario')]);
  });

  testWidgets('no projects there yet: it says so', (tester) async {
    await pump(tester, [one]);
    expect(find.text('Ultimi progetti'), findsOneWidget);
    expect(find.text('Ancora nessun progetto.'), findsOneWidget);
  });

  testWidgets('a cancelled install says so, and no login starts', (
    tester,
  ) async {
    await pump(
      tester,
      [null],
      install: () async =>
          const PackageActionResult(ok: false, cancelled: true, message: 'x'),
    );
    await tester.tap(find.byKey(const ValueKey('gh.install-signin')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sys-install.confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Installazione annullata.'), findsOneWidget);
    expect(
      find.text('Cartella home non trovata: accesso impossibile.'),
      findsNothing,
    );
  });
}
