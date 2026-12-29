import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/core/widgets/page_nav.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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
        builder: (_) =>
            const PageEscapeScope(child: Scaffold(body: Text('page'))),
      ),
    );
    await t.pumpAndSettle();
    return navKey;
  }

  testWidgets('Esc goes back on a pushed page', (t) async {
    await pushPage(t);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('below'), findsOneWidget);
    expect(calls, isEmpty, reason: 'back, not home');
  });
}
