import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:brainiac_plus/features/dashboard/widgets/new_project/new_project_button.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<int Function()> pump(WidgetTester tester, {bool large = false}) async {
    var presses = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: NewProjectButton(large: large, onPressed: () => presses++),
          ),
        ),
      ),
    );
    return () => presses;
  }

  testWidgets('says what it does and its keys, and a press opens', (
    tester,
  ) async {
    final presses = await pump(tester);
    expect(find.text('Nuovo progetto'), findsOneWidget);
    // The same keys the help sheet lists for «Nuovo progetto».
    expect(find.text('Ctrl+N'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('np.button')));
    expect(presses(), 1);
  });

  testWidgets('one button to a screen reader, with its keys as the hint', (
    tester,
  ) async {
    await pump(tester);
    final handle = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.byType(NewProjectButton)),
      matchesSemantics(label: 'Nuovo progetto', hint: 'Ctrl+N', isButton: true),
    );
    handle.dispose();
  });

  testWidgets('the ink is the night: white on the orange would not read', (
    tester,
  ) async {
    await pump(tester, large: true);
    final label = tester.widget<Text>(find.text('Nuovo progetto'));
    expect(label.style!.color, Neon.night);
    expect(tester.getSize(find.byKey(const ValueKey('np.button'))).height, 44);
  });
}
