import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/widgets/brand_home_button.dart';
import 'package:brainiac_plus/core/widgets/page_nav.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

void main() {
  final calls = <String>[];
  late ShellHandle shell;
  setUp(() {
    calls.clear();
    shell = ShellHandle(
      selectTab: (t, {settingsTab}) => calls.add('tab:$t'),
      goHome: () => calls.add('home'),
      route: () => null,
    );
    NavigationService().attachShell(shell);
  });
  tearDown(() => NavigationService().detachShell(shell));

  Future<GlobalKey<NavigatorState>> pushPage(WidgetTester t) async {
    final navKey = GlobalKey<NavigatorState>();
    await t.pumpWidget(
      MaterialApp(navigatorKey: navKey, home: const Text('below')),
    );
    navKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const PageEscapeScope(
          child: Scaffold(body: Row(children: [PageNavCluster()])),
        ),
      ),
    );
    await t.pumpAndSettle();
    return navKey;
  }

  testWidgets('a pushed page: the hamburger, a labelled back arrow, then '
      'the brand', (t) async {
    await pushPage(t);
    // Without this the nine pushed pages could only go back: no chat, no
    // settings, no way to see whether an agent was running.
    expect(findTooltip('Apri il menu'), findsOneWidget);
    expect(findTooltip('Indietro (Esc)'), findsOneWidget);
    expect(find.byType(BrandHomeButton), findsOneWidget);

    await t.tap(findTooltip('Indietro (Esc)'));
    await t.pumpAndSettle();
    expect(find.text('below'), findsOneWidget);
  });

  testWidgets('Esc goes back on a pushed page', (t) async {
    await pushPage(t);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('below'), findsOneWidget);
    expect(calls, isEmpty, reason: 'back, not home');
  });

  testWidgets('nothing to go back to: no arrow, the hamburger and the '
      'brand stay', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Row(children: [PageNavCluster()])),
      ),
    );
    expect(findTooltip('Indietro (Esc)'), findsNothing);
    expect(findTooltip('Apri il menu'), findsOneWidget);
    expect(find.byType(BrandHomeButton), findsOneWidget);
  });

  group('canLeave', () {
    Future<void> pushPageAsking(
      WidgetTester t,
      Future<bool> Function()? canLeave,
    ) async {
      final navKey = GlobalKey<NavigatorState>();
      await t.pumpWidget(
        MaterialApp(navigatorKey: navKey, home: const Text('below')),
      );
      navKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: Row(children: [PageNavCluster(canLeave: canLeave)]),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets('left out, the brand goes home at once', (t) async {
      await pushPageAsking(t, null);
      await t.tap(find.byType(BrandHomeButton));
      expect(calls, ['home']);
      await t.pumpAndSettle();
      expect(find.text('below'), findsOneWidget);
    });

    testWidgets('a «no» keeps the page: the brand does not go home', (t) async {
      var asked = 0;
      await pushPageAsking(t, () async {
        asked++;
        return false;
      });
      await t.tap(find.byType(BrandHomeButton));
      await t.pumpAndSettle();
      expect(asked, 1);
      expect(calls, isEmpty);
      expect(find.text('below'), findsNothing, reason: 'still on the page');
    });

    testWidgets('a «yes» goes home', (t) async {
      var asked = 0;
      await pushPageAsking(t, () async {
        asked++;
        return true;
      });
      await t.tap(find.byType(BrandHomeButton));
      await t.pumpAndSettle();
      expect(asked, 1);
      expect(calls, ['home']);
      expect(find.text('below'), findsOneWidget);
    });
  });
}
