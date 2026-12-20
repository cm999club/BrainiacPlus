import 'dart:async';

import 'package:brainiac_plus/routes/route_generator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// The app's navigator observer used to write «[PUSH] None → /» and
/// «[POP] …» to stdout on every navigation, release builds included
/// (debugPrint is not stripped there). Nothing consumed those lines: the
/// observer stays — main.dart installs it — and says nothing.
void main() {
  /// Everything [body] prints, through debugPrint or print.
  Future<List<String>> captured(Future<void> Function() body) async {
    final lines = <String>[];
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) => lines.add(message ?? '');
    try {
      await runZoned(
        body,
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) => lines.add(line),
        ),
      );
    } finally {
      debugPrint = original;
    }
    return lines;
  }

  Route<void> route(String? name) => MaterialPageRoute<void>(
    settings: RouteSettings(name: name),
    builder: (_) => const SizedBox(),
  );

  test('push, pop, replace and remove print nothing', () async {
    final observer = AppRouteObserver();
    final lines = await captured(() async {
      final home = route('/');
      final detail = route('/detail');
      observer
        ..didPush(home, null)
        ..didPush(detail, home)
        ..didPop(detail, home)
        ..didReplace(newRoute: route('/other'), oldRoute: home)
        ..didRemove(home, null);
    });
    expect(lines, isEmpty);
  });

  testWidgets('a real navigation through the app observer prints nothing', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    final lines = <String>[];
    // Restored inside the body: the binding checks its debug variables
    // before any tearDown runs.
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) => lines.add(message ?? '');
    try {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [AppRouteObserver()],
          routes: {
            '/': (_) => const Text('home'),
            '/detail': (_) => const Text('detail'),
          },
        ),
      );
      navigator.currentState!.pushNamed('/detail');
      await tester.pumpAndSettle();
      expect(find.text('detail'), findsOneWidget);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    } finally {
      debugPrint = original;
    }

    expect(
      lines.where((l) => l.contains('[PUSH]') || l.contains('[POP]')),
      isEmpty,
    );
  });
}
