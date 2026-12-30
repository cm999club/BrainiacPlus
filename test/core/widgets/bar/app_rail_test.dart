import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/widgets/bar/app_rail.dart';
import 'package:brainiac_plus/core/widgets/bar/bar_metrics.dart';
import 'package:brainiac_plus/core/widgets/bar/core_panel.dart';
import 'package:brainiac_plus/core/widgets/bar/rail_frame.dart';
import 'package:brainiac_plus/core/window/window_chrome.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/background_agents_panel.dart';
import 'package:brainiac_plus/features/companion/companion_host.dart';
import 'package:brainiac_plus/features/companion/core_providers.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/bar_bench.dart';
import '../../../support/find_tooltip.dart';

const _linux = TargetPlatformVariant({TargetPlatform.linux});

/// The Binario: where you go, on every page of the computer, and how the
/// machine is doing.
void main() {
  final shellCalls = <String>[];
  final pushed = <String?>[];
  late ShellHandle shell;
  ModalRoute<dynamic>? home;

  setUp(() {
    shellCalls.clear();
    pushed.clear();
    home = null;
    shell = ShellHandle(
      selectTab: (t, {settingsTab}) => shellCalls.add('tab:$t'),
      goHome: () => shellCalls.add('home'),
      openChat: () => shellCalls.add('chat'),
      route: () => home,
    );
  });
  tearDown(() => NavigationService().detachShell(shell));

  final nav = GlobalKey<NavigatorState>();

  Future<void> pump(
    WidgetTester tester, {
    List<Override>? overrides,
    Size window = const Size(1440, 900),
    bool host = true,
    bool attach = true,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (attach && NavigationService().shell != shell) {
      NavigationService().attachShell(shell);
    }
    Widget app = MaterialApp(
      navigatorKey: nav,
      theme: AppTheme.darkTheme.copyWith(platform: defaultTargetPlatform),
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: textScale,
        maxScaleFactor: textScale,
        child: child!,
      ),
      onGenerateRoute: (settings) {
        if (settings.name != '/') pushed.add(settings.name);
        return MaterialPageRoute<void>(
          settings: settings,
          builder: (context) {
            if (settings.name == '/') home = ModalRoute.of(context);
            return Scaffold(
              body: SafeArea(
                child: SizedBox.expand(
                  key: ValueKey('page ${settings.name}'),
                  child: Text('page ${settings.name}'),
                ),
              ),
            );
          },
        );
      },
    );
    if (host) app = BarHost(child: app);
    await tester.pumpWidget(
      ProviderScope(overrides: overrides ?? barOverrides(), child: app),
    );
    await tester.pumpAndSettle();
  }

  bool lit(WidgetTester tester, String label) => tester
      .getSemantics(find.bySemanticsLabel(RegExp('^$label')))
      .getSemanticsData()
      .flagsCollection
      .isSelected
      .toBoolOrNull()!;

  group('where it is', () {
    testWidgets('at the left of the page, which starts after it', (
      tester,
    ) async {
      await pump(tester);
      final rail = tester.getRect(find.byType(AppRail));
      expect(rail.left, BarMetrics.margin);
      expect(rail.width, BarMetrics.railWidth);
      expect(rail.bottom, 900 - BarMetrics.margin);
      expect(
        tester.getRect(find.byKey(const ValueKey('page /'))).left,
        BarMetrics.railInset,
      );
    }, variant: _linux);

    testWidgets('the same on a pushed page, at the same place', (tester) async {
      await pump(tester);
      final at = tester.getRect(find.byType(AppRail));
      nav.currentState!.pushNamed(AppRoutes.packages).ignore();
      await tester.pumpAndSettle();
      expect(find.byType(AppRail), findsOneWidget);
      expect(tester.getRect(find.byType(AppRail)), at);
    }, variant: _linux);

    testWidgets('not on the phone, not in a window of its own, not before '
        'there is a dashboard to go to', (tester) async {
      await pump(tester, host: false);
      expect(find.byType(AppRail), findsNothing);
      NavigationService().detachShell(shell);
      await tester.pumpWidget(const SizedBox());
      await pump(tester, attach: false);
      expect(find.byType(AppRail), findsNothing);
      expect(
        tester.getRect(find.byKey(const ValueKey('page /'))).left,
        0,
        reason: 'and its room is not kept',
      );
    }, variant: _linux);

    testWidgets('fits the smallest window, with larger letters too', (
      tester,
    ) async {
      for (final scale in [1.0, 2.0]) {
        await pump(tester, window: const Size(800, 600), textScale: scale);
        expect(tester.takeException(), isNull, reason: '×$scale');
        final rail = tester.getRect(find.byType(AppRail));
        final last = tester.getRect(find.text('SSD'));
        expect(last.bottom, lessThan(rail.bottom), reason: '×$scale');
      }
    }, variant: _linux);
  });

  group('where it goes', () {
    testWidgets('Plancia, Progetti, Chat: one click each', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Chat'));
      await tester.pumpAndSettle();
      expect(shellCalls.last, 'chat');
      await tester.tap(find.text('Progetti'));
      await tester.pumpAndSettle();
      expect(pushed, [AppRoutes.projects]);
      await tester.tap(find.text('Plancia'));
      await tester.pumpAndSettle();
      expect(shellCalls.last, 'home');
    }, variant: _linux);

    testWidgets('Agenti opens their panel over the page', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Agenti'));
      await tester.pumpAndSettle();
      expect(find.byType(BackgroundAgentsPanel), findsOneWidget);
      expect(pushed, isEmpty);
    }, variant: _linux);

    testWidgets('on the list of projects a second click pushes nothing', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.text('Progetti'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Progetti'));
      await tester.pumpAndSettle();
      expect(pushed, [AppRoutes.projects]);
    }, variant: _linux);

    testWidgets('the place you are in is lit, and said', (tester) async {
      final semantics = tester.ensureSemantics();
      await pump(tester);
      expect(lit(tester, 'Plancia'), isTrue);
      expect(lit(tester, 'Chat'), isFalse);
      shell.view.value = (tab: NavigationService.tabDashboard, chat: true);
      await tester.pumpAndSettle();
      expect(lit(tester, 'Plancia'), isFalse);
      expect(lit(tester, 'Chat'), isTrue);
      await tester.tap(find.text('Progetti'));
      await tester.pumpAndSettle();
      expect(lit(tester, 'Progetti'), isTrue);
      expect(lit(tester, 'Chat'), isFalse);
      semantics.dispose();
    }, variant: _linux);

    testWidgets('the Core opens its panel, and closes it', (tester) async {
      await pump(tester);
      await tester.tap(find.byType(CoreBall).last);
      await tester.pumpAndSettle();
      expect(find.byType(CorePanel), findsOneWidget);
      await tester.tap(find.byType(CoreBall).last);
      await tester.pumpAndSettle();
      expect(find.byType(CorePanel), findsNothing);
    }, variant: _linux);
  });

  group('what it says', () {
    testWidgets('with the Core on the desktop there is no other one here, '
        'only the way to call it', (tester) async {
      await pump(
        tester,
        overrides: [
          ...barOverrides(),
          coreOutsideProvider.overrideWithValue(true),
        ],
      );
      expect(find.byType(CoreBall), findsNothing);
      final element = tester.element(find.byType(AppRail).last);
      final container = ProviderScope.containerOf(element);
      await tester.tap(find.text('Core').last);
      await tester.pump();
      expect(find.byType(CorePanel), findsNothing);
      expect(container.read(coreCallsProvider), 1);
    }, variant: _linux);

    testWidgets('agents at work are counted; the ones that wait for you come '
        'first', (tester) async {
      await pump(tester);
      expect(findTooltip('Nessun agente al lavoro'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pump(
        tester,
        overrides: barOverrides(agents: (waiting: 0, working: 3)),
      );
      expect(findTooltip('3 agenti al lavoro'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pump(
        tester,
        overrides: barOverrides(agents: (waiting: 1, working: 3)),
      );
      expect(findTooltip('1 agente aspetta te'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('3'), findsNothing);
    }, variant: _linux);

    testWidgets('a number nobody measured is «—», never a zero', (
      tester,
    ) async {
      await pump(tester);
      expect(find.text('—'), findsNWidgets(4));
      expect(find.text('0%'), findsNothing);
    }, variant: _linux);

    testWidgets('CPU, RAM, GPU and SSD, red over 90', (tester) async {
      await pump(
        tester,
        overrides: barOverrides(
          metrics: barMetrics(cpu: 37, memory: 92, disk: 63),
          gpu: const GpuMetrics(cardId: 'card0', busyPercent: 80),
        ),
      );
      Color? ink(String text) =>
          tester.widget<Text>(find.text(text)).style?.color;
      expect(ink('37%'), Colors.white);
      expect(ink('92%'), HudTheme.danger);
      expect(ink('80%'), HudTheme.amber);
      expect(ink('63%'), Colors.white);

      await tester.tap(find.text('RAM'));
      await tester.pumpAndSettle();
      expect(pushed, [AppRoutes.ramDetail]);
      // Already there: nothing to push.
      await tester.tap(find.text('RAM'));
      await tester.pumpAndSettle();
      expect(pushed, [AppRoutes.ramDetail]);
    }, variant: _linux);
  });

  group('the lights of a Mac', () {
    const channel = MethodChannel('test/rail_lights');
    final said = <Object?>[];

    setUp(() {
      said.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'placeLights') said.add(call.arguments);
            return call.method == 'state'
                ? {'custom': true, 'maximized': false}
                : null;
          });
    });
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    testWidgets('at the top of the Binario while there is one, then back to '
        'macOS', (tester) async {
      final chrome = WindowChrome(
        channel: channel,
        platform: TargetPlatform.macOS,
      );
      await tester.pumpWidget(
        RailLights(chrome: chrome, child: const SizedBox()),
      );
      await chrome.start();
      await tester.pump();
      expect(said, isEmpty, reason: 'the wizard: no Binario yet');
      NavigationService().attachShell(shell);
      await tester.pump();
      expect(said, [
        [BarMetrics.lightsX, BarMetrics.lightsY],
      ]);
      NavigationService().detachShell(shell);
      await tester.pump();
      expect(said.last, isNull);
      expect(said, hasLength(2));
    });

    testWidgets('said again when the runner answers late', (tester) async {
      NavigationService().attachShell(shell);
      final chrome = WindowChrome(
        channel: channel,
        platform: TargetPlatform.macOS,
      );
      await tester.pumpWidget(
        RailLights(chrome: chrome, child: const SizedBox()),
      );
      expect(said, isEmpty);
      await chrome.start();
      await tester.pump();
      expect(said, [
        [BarMetrics.lightsX, BarMetrics.lightsY],
      ]);
    });
  });
}
