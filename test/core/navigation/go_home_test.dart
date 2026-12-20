import 'dart:async';

import 'package:brainiac_plus/core/navigation/go_home.dart';
import 'package:brainiac_plus/core/navigation/leave_guards.dart';
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/widgets/brand_home_button.dart';
import 'package:brainiac_plus/features/settings/screens/modern_settings_screen.dart';
import 'package:brainiac_plus/features/settings/settings_tabs.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

/// A shell that records what it was asked to do.
class _FakeShell {
  final calls = <String>[];
  ModalRoute<dynamic>? route;
  late final handle = ShellHandle(
    selectTab: (tab, {settingsTab}) =>
        calls.add('tab:$tab${settingsTab == null ? '' : '/$settingsTab'}'),
    goHome: () => calls.add('home'),
    route: () => route,
  );
}

/// A page that registers itself as the shell, like DashboardScreen.
class _ShellPage extends StatefulWidget {
  final _FakeShell shell;
  const _ShellPage(this.shell);
  @override
  State<_ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends State<_ShellPage> {
  @override
  void initState() {
    super.initState();
    widget.shell.route = null;
    NavigationService().attachShell(widget.shell.handle);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.shell.route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    NavigationService().detachShell(widget.shell.handle);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Text('shell');
}

void main() {
  late _FakeShell shell;

  setUp(() {
    shell = _FakeShell();
    NavigationService().attachShell(shell.handle);
  });
  tearDown(() => NavigationService().detachShell(shell.handle));

  Widget host(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('the brand is a button that leads to the dashboard', (t) async {
    await t.pumpWidget(host(const Center(child: BrandHomeButton())));
    expect(find.text('BRAINIAC'), findsOneWidget);
    expect(find.text('PLUS'), findsOneWidget);
    expect(findTooltip('Torna alla plancia'), findsOneWidget);

    await t.tap(find.byType(BrandHomeButton));
    expect(shell.calls, ['home']);
  });

  testWidgets('compact: mark only, still a way home', (t) async {
    await t.pumpWidget(
      host(const Center(child: BrandHomeButton(compact: true))),
    );
    expect(find.text('BRAINIAC'), findsNothing);
    await t.tap(find.byType(BrandHomeButton));
    expect(shell.calls, ['home']);
  });

  testWidgets('Esc in a DashboardEscapeScope goes home', (t) async {
    await t.pumpWidget(
      host(const DashboardEscapeScope(child: Text('settings'))),
    );
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(shell.calls, ['home']);
  });

  testWidgets('Esc in a text field only leaves the field; a second Esc '
      'goes home', (t) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      host(DashboardEscapeScope(child: TextField(controller: controller))),
    );
    await t.pump();
    await t.tap(find.byType(TextField));
    await t.enterText(find.byType(TextField), '/home/me/models');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(shell.calls, isEmpty);
    expect(controller.text, '/home/me/models');

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(shell.calls, ['home']);
  });

  testWidgets('settings top bar: brand and X both go home, narrow keeps '
      'the mark', (t) async {
    await t.pumpWidget(host(const SettingsTopBar()));
    await t.tap(findTooltip('Torna alla plancia (Esc)'));
    await t.tap(find.byType(BrandHomeButton));
    expect(shell.calls, ['home', 'home']);

    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(host(const SettingsTopBar()));
    expect(find.text('BRAINIAC'), findsNothing);
    expect(find.byType(BrandHomeButton), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  group('shell registry', () {
    testWidgets('a second shell pushed and popped leaves the first one '
        'working (it used to wipe its callback: brand, X, Esc and voice '
        'went dead until restart)', (t) async {
      NavigationService().detachShell(shell.handle);
      final root = _FakeShell();
      final pushed = _FakeShell();
      final navKey = GlobalKey<NavigatorState>();
      await t.pumpWidget(
        MaterialApp(navigatorKey: navKey, home: _ShellPage(root)),
      );
      navKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => _ShellPage(pushed)),
      );
      await t.pumpAndSettle();
      expect(NavigationService().shell, same(pushed.handle));

      navKey.currentState!.pop();
      await t.pumpAndSettle();
      expect(NavigationService().shell, same(root.handle));

      // Not awaited on purpose: with nobody to ask, the jump is done before
      // the call returns, and the next line is what says so.
      unawaited(NavigationService().goHome(navKey.currentContext!));
      expect(root.calls, ['home']);
    });

    testWidgets('home pops down to the SHELL, not to the first route — on '
        'Android the first route is the phone screen', (t) async {
      NavigationService().detachShell(shell.handle);
      final android = _FakeShell();
      final navKey = GlobalKey<NavigatorState>();
      await t.pumpWidget(
        MaterialApp(navigatorKey: navKey, home: const Text('phone mic')),
      );
      navKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => _ShellPage(android)),
      );
      navKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('a page')),
        ),
      );
      await t.pumpAndSettle();

      await NavigationService().goHome(navKey.currentContext!);
      await t.pumpAndSettle();
      expect(find.text('shell'), findsOneWidget);
      expect(find.text('phone mic'), findsNothing);
      expect(android.calls, ['home']);
      NavigationService().detachShell(android.handle);
    });

    testWidgets('a page pushed on top is closed on the way home', (t) async {
      final navKey = GlobalKey<NavigatorState>();
      await t.pumpWidget(
        MaterialApp(navigatorKey: navKey, home: const Text('root')),
      );
      navKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              const Scaffold(body: Center(child: BrandHomeButton())),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byType(BrandHomeButton));
      await t.pumpAndSettle();
      expect(find.text('root'), findsOneWidget);
      expect(shell.calls, ['home']);
    });
  });

  group('routes that live inside the shell', () {
    testWidgets('/settings/ai and /dashboard switch the shell, no copy is '
        'pushed', (t) async {
      final navKey = GlobalKey<NavigatorState>();
      final pushed = <String?>[];
      await t.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: const Text('root'),
          onGenerateRoute: (s) {
            pushed.add(s.name);
            return MaterialPageRoute<void>(builder: (_) => const Text('page'));
          },
        ),
      );
      final ctx = navKey.currentContext!;
      await AppRoutes.navigateTo<void>(ctx, AppRoutes.settingsAI);
      await AppRoutes.navigateTo<void>(ctx, AppRoutes.dashboard);
      await AppRoutes.navigateTo<void>(
        ctx,
        AppRoutes.settings,
        arguments: SettingsTab.voice,
      );
      await t.pumpAndSettle();

      expect(pushed, isEmpty);
      expect(shell.calls, [
        'tab:4/${SettingsTab.engine}',
        'home',
        'tab:4/${SettingsTab.voice}',
      ]);

      // A pushed route answers when it is popped, and this one stays.
      unawaited(AppRoutes.navigateTo<void>(ctx, AppRoutes.knowledgeGraph));
      await t.pumpAndSettle();
      expect(pushed, [AppRoutes.knowledgeGraph]);
    });

    test('without a shell they are ordinary routes', () {
      expect(AppRoutes.shellTabFor(AppRoutes.knowledgeGraph, null), isNull);
      expect(
        AppRoutes.shellTabFor(AppRoutes.settingsAppearance, null)!.tab,
        NavigationService.tabSettings,
      );
    });
  });

  // Every jump that takes the open pages away asks the pages that have
  // something to lose first: the chat header's «Impostazioni del motore», the
  // model-down banner and the agent's chips (AppRoutes.navigateTo), the
  // brands (goToDashboard), the sidebar (navigateToTab).
  group('the leave guards are asked', () {
    late List<String> asked;
    late bool allow;
    late BuildContext context;

    Future<void> pumpGuarded(WidgetTester t) async {
      asked = [];
      allow = false;
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Builder(
              builder: (c) {
                context = c;
                return const Text('page');
              },
            ),
          ),
        ),
      );
      final remove = ProviderScope.containerOf(context)
          .read(leaveGuardsProvider)
          .register(() async {
            asked.add('page');
            return allow;
          });
      addTearDown(remove);
    }

    final jumps = <String, Future<void> Function(BuildContext)>{
      'navigateToTab': (c) async =>
          NavigationService().navigateToTab(c, NavigationService.tabSettings),
      'goToDashboard': (c) async => goToDashboard(c),
      'AppRoutes.navigateTo(settingsAI)': (c) async =>
          AppRoutes.navigateTo<void>(c, AppRoutes.settingsAI),
    };
    for (final MapEntry(key: name, value: jump) in jumps.entries) {
      testWidgets('$name: a page that says no keeps it; yes lets it go', (
        t,
      ) async {
        await pumpGuarded(t);
        await jump(context);
        await t.pump();
        expect(asked, ['page'], reason: name);
        expect(shell.calls, isEmpty, reason: name);

        allow = true;
        await jump(context);
        await t.pump();
        expect(asked, ['page', 'page'], reason: name);
        expect(shell.calls, hasLength(1), reason: name);
      });
    }

    /// Voice and the phone link navigate from the app's root navigator:
    /// [context] stands in for it.
    void fromTheRoot() {
      final before = NavigationService().rootContext;
      NavigationService().rootContext = () => context;
      addTearDown(() => NavigationService().rootContext = before);
    }

    testWidgets('voice and the phone link (navigateFromAnywhere) ask too: a '
        'no keeps the shell where it is, a yes lets it go', (t) async {
      await pumpGuarded(t);
      fromTheRoot();

      final kept = NavigationService().navigateFromAnywhere(
        NavigationService.tabSettings,
      );
      await t.pump();
      expect(asked, ['page']);
      expect(shell.calls, isEmpty);
      expect(await kept, isFalse);

      allow = true;
      final moved = NavigationService().navigateFromAnywhere(
        NavigationService.tabSettings,
      );
      await t.pump();
      expect(asked, ['page', 'page']);
      expect(shell.calls, ['tab:${NavigationService.tabSettings}']);
      expect(await moved, isTrue);
    });

    testWidgets('navigateFromAnywhere with nobody to ask jumps at once, as '
        'before', (t) async {
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Builder(
              builder: (c) {
                context = c;
                return const Text('page');
              },
            ),
          ),
        ),
      );
      fromTheRoot();

      final moved = NavigationService().navigateFromAnywhere(
        NavigationService.tabDashboard,
      );
      expect(shell.calls, ['home'], reason: 'done before it returns');
      expect(await moved, isTrue);
    });

    testWidgets('navigateFromAnywhere without a root navigator switches the '
        'tab in place: it pops nothing, so it has nothing to ask', (t) async {
      await pumpGuarded(t);
      final before = NavigationService().rootContext;
      NavigationService().rootContext = () => null;
      addTearDown(() => NavigationService().rootContext = before);

      expect(
        await NavigationService().navigateFromAnywhere(
          NavigationService.tabSettings,
        ),
        isTrue,
      );
      expect(asked, isEmpty);
      expect(shell.calls, ['tab:${NavigationService.tabSettings}']);
    });
  });
}
