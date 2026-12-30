import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/git_hosts/git_host.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/connections/connections_screen.dart';
import 'package:brainiac_plus/features/connections/gateway/gateway_providers.dart';
import 'package:brainiac_plus/features/connections/git/git_providers.dart';
import 'package:brainiac_plus/features/connections/local_services/local_services_section.dart';
import 'package:brainiac_plus/features/onboarding/widgets/github_step.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../dashboard/dashboard_png.dart' show loadDashboardPngFonts;
import 'git_page_harness.dart';

/// The pictures of «Git, GitHub e GitLab», for whoever reviews it: run with
/// `GIT_PNG`, the folder they go to; `GIT_PNG_ONLY` draws the ones whose name
/// starts so.
void main() {
  final out = Platform.environment['GIT_PNG'];
  final only = Platform.environment['GIT_PNG_ONLY'] ?? '';
  late GitPageHarness page;

  setUpAll(() async {
    if (out == null) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadDashboardPngFonts();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    page = GitPageHarness();
  });
  tearDown(() => page.dispose());

  const frame = ValueKey('png');
  Finder key(String k) => find.byKey(ValueKey(k));

  Future<void> open(
    WidgetTester tester,
    GitTab tab, {
    Size size = const Size(960, 1100),
    bool hub = false,
    String locale = 'it',
    Widget? home,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final nowhere = '${page.home.path}/none';
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...page.overrides,
          gitTabProvider.overrideWith((_) => tab),
          gatewayBinaryPathProvider.overrideWithValue(nowhere),
          localPortProbeProvider.overrideWithValue((_) async => false),
        ],
        child: RepaintBoundary(
          key: frame,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme,
            locale: Locale(locale),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            home:
                home ??
                ConnectionsScreen(
                  projectRoot: nowhere,
                  home: nowhere,
                  section: hub ? null : ConnectionsSection.git,
                ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(WidgetTester tester, String k) async {
    await tester.ensureVisible(key(k));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(key(k));
    for (var i = 0; i < 6; i++) {
      // What the tap asks of a server answers on the real loop.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> write(WidgetTester tester, String k, String text) async {
    await tester.ensureVisible(key(k));
    await tester.enterText(key(k), text);
    await tester.pump();
  }

  Future<void> draw(WidgetTester tester, String name) async {
    FocusManager.instance.primaryFocus?.unfocus();
    // Pictures decode on a real thread, and arrive at the next frame.
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(frame),
      );
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$out/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  void allConnected() {
    page
      ..onGithub()
      ..withKey()
      ..gitlab('gitlab.com')
      ..gitlab('gitlab.example.com', version: '19.5.2')
      ..gitea('git.example.org')
      ..store.put(page.account('gitlab.com'))
      ..store.put(page.account('gitlab.example.com'))
      ..store.put(page.account('git.example.org', kind: GitHostKind.gitea));
    File('${page.home.path}/.ssh/known_hosts').writeAsStringSync(
      'github.com ssh-ed25519 '
      'AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl\n',
    );
  }

  final scenes = <String, Future<void> Function(WidgetTester tester)>{
    '01-in-connessioni': (tester) {
      allConnected();
      return open(tester, GitTab.git, size: const Size(1400, 1000), hub: true);
    },
    '02-git-tutto-a-posto': (tester) {
      allConnected();
      return open(tester, GitTab.git, size: const Size(960, 2000));
    },
    '03-git-prima-volta': (tester) {
      page.git = {};
      return open(tester, GitTab.git, size: const Size(960, 1500));
    },
    '04-git-non-installato': (tester) {
      page
        ..git = null
        ..os = HostOs.windows;
      return open(tester, GitTab.git, size: const Size(960, 760));
    },
    '05-ssh-riconosci-gitlab': (tester) async {
      page
        ..withKey()
        ..ssh.greets = {
          'github.com': const ProcessRunResult(
            exitCode: 1,
            stdout: '',
            stderr: "Hi ada! You've successfully authenticated",
          ),
        };
      await open(tester, GitTab.git, size: const Size(960, 1600));
      await tap(tester, 'git.place.look.github.com');
      await tap(tester, 'git.place.trust.github.com');
      await tap(tester, 'git.place.look.gitlab.com');
    },
    '06-altro-server-gitea': (tester) async {
      page.gitea('git.example.org');
      await open(tester, GitTab.git, size: const Size(960, 1900));
      await tap(tester, 'git.others.add');
      await write(tester, 'git.form.address', 'git.example.org');
      await tap(tester, 'git.form.look');
    },
    '07-github-da-collegare': (tester) =>
        open(tester, GitTab.github, size: const Size(960, 620)),
    '08-github-collegato': (tester) {
      page.onGithub();
      return open(tester, GitTab.github, size: const Size(960, 980));
    },
    '09-github-installa-mac': (tester) async {
      page
        ..gh = null
        ..os = HostOs.macos;
      await open(tester, GitTab.github, size: const Size(960, 760));
      await tap(tester, 'gh.install-signin');
    },
    '10-gitlab-da-collegare': (tester) =>
        open(tester, GitTab.gitlab, size: const Size(960, 900)),
    '11-gitlab-server-tuo': (tester) async {
      page.gitlab('gitlab.example.com');
      await open(tester, GitTab.gitlab, size: const Size(960, 1060));
      await tap(tester, 'git.form.own');
      await write(tester, 'git.form.address', 'gitlab.example.com');
      await tap(tester, 'git.form.look');
      await write(tester, 'git.form.token', 'glpat-xxxxxxxxxxxxxxxxxxxx');
    },
    '12-gitlab-collegato': (tester) {
      allConnected();
      return open(tester, GitTab.gitlab, size: const Size(960, 1560));
    },
    '13-gitlab-token-in-scadenza': (tester) async {
      page
        ..gitlab('gitlab.com', expires: '2027-01-05')
        ..store.put(
          page.account('gitlab.com', until: DateTime.utc(2027, 1, 5)),
        );
      await open(tester, GitTab.gitlab, size: const Size(960, 1060));
      await tap(tester, 'git.account.renew.gitlab.com');
    },
    '14-gitlab-token-scaduto': (tester) async {
      page
        ..gitlab('gitlab.com')
        ..store.put(
          page.account('gitlab.com', until: DateTime.utc(2026, 12, 20)),
        );
      await open(tester, GitTab.gitlab, size: const Size(960, 1200));
      await tap(tester, 'git.account.change.gitlab.com');
    },
    '15-scollega': (tester) async {
      page
        ..gitlab('gitlab.com')
        ..store.put(page.account('gitlab.com'));
      await open(tester, GitTab.gitlab, size: const Size(960, 1060));
      await tap(tester, 'git.account.forget.gitlab.com');
    },
    '16-stretta': (tester) {
      allConnected();
      return open(tester, GitTab.gitlab, size: const Size(420, 1900));
    },
    '18-prima-configurazione': (tester) => open(
      tester,
      GitTab.git,
      size: const Size(1100, 860),
      home: Scaffold(
        backgroundColor: Neon.night,
        body: CosmicBackdrop(
          child: SafeArea(
            child: GithubStep(onNext: () {}, onBack: () {}),
          ),
        ),
      ),
    ),
    '17-github-token-gh': (tester) {
      page.gh = GitPageHarness.kGhIn;
      return open(tester, GitTab.github, size: const Size(960, 980));
    },
  };
  for (final MapEntry(key: name, value: scene) in scenes.entries) {
    testWidgets(name, (tester) async {
      await scene(tester);
      await draw(tester, name);
    }, skip: out == null || !name.startsWith(only));
  }
}
