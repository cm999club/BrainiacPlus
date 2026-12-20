import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_confirmation_dialog.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/risky_command_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// The app wires both global keys into MaterialApp (lib/main.dart). The
/// dialogs must open from there: the ScaffoldMessenger sits OUTSIDE the
/// Navigator, so a dialog launched from its context throws.
Widget _app() => MaterialApp(
  navigatorKey: navigatorKey,
  scaffoldMessengerKey: scaffoldMessengerKey,
  home: const Scaffold(body: SizedBox()),
);

void main() {
  testWidgets('MCP confirmation opens and «Allow once» approves', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    final answer = confirmMcpCallDialog('files', 'read', '{"path":"a"}');
    await tester.pumpAndSettle();

    expect(find.text('Permettere questa chiamata MCP?'), findsOneWidget);
    await tester.tap(find.text('Permetti una volta'));
    await tester.pumpAndSettle();
    expect(await answer, isTrue);
  });

  testWidgets('MCP confirmation: «Deny» is a no', (tester) async {
    await tester.pumpWidget(_app());
    final answer = confirmMcpCallDialog('files', 'read', '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nega'));
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
  });

  testWidgets('risky command dialog shows the command and the reason', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    final answer = confirmRiskyCommandDialog(
      'git reset --hard HEAD~3',
      'p=0.97',
    );
    await tester.pumpAndSettle();

    expect(find.text('git reset --hard HEAD~3'), findsOneWidget);
    expect(find.textContaining('p=0.97'), findsOneWidget);
    await tester.tap(find.text('Non eseguire'));
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
  });
}
