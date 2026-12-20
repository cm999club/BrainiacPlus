import 'package:brainiac_plus/features/onboarding/widgets/identity_step.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('mostra identità e verità concrete, senza controlli', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: IdentityStep(onNext: () {}, onSkip: () {}),
        ),
      ),
    );

    expect(find.text('BRAINIAC'), findsOneWidget);
    expect(find.text('PLUS'), findsOneWidget);
    expect(find.textContaining('Parla ed esegue'), findsOneWidget);
    expect(find.textContaining('Progetti'), findsOneWidget);
    expect(find.textContaining('Automazioni'), findsOneWidget);
  });

  testWidgets('Inizia e Salta chiamano i rispettivi callback', (tester) async {
    var next = 0;
    var skip = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: IdentityStep(onNext: () => next++, onSkip: () => skip++),
        ),
      ),
    );

    await tester.tap(find.text('Inizia'));
    await tester.tap(find.text('Salta per ora'));

    expect(next, 1);
    expect(skip, 1);
  });
}
