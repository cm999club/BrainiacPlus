import 'package:brainiac_plus/core/services/notification_service.dart'
    show navigatorKey;
import 'package:brainiac_plus/features/devices/widgets/allow_agent_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<Future<bool>> ask(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigatorKey, home: const Scaffold()),
    );
    final answer = askAllowAgent('Honor', timeout: const Duration(minutes: 10));
    await tester.pumpAndSettle();
    expect(find.text('«Honor» chiede di far lavorare l\'agente'), findsOne);
    return answer;
  }

  testWidgets('sì solo col clic su «Consenti»', (tester) async {
    final answer = await ask(tester);
    await tester.tap(find.byKey(const ValueKey('devices.agent.confirm')));
    await tester.pumpAndSettle();
    expect(await answer, isTrue);
  });

  testWidgets('un Invio che si stava battendo non consente niente', (
    tester,
  ) async {
    final answer = await ask(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
  });

  testWidgets('senza risposta si chiude e vale no', (tester) async {
    final answer = await ask(tester);
    await tester.pump(const Duration(minutes: 10));
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
    expect(find.byType(AllowAgentDialog), findsNothing);
  });
}
