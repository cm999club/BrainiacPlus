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
  });

  testWidgets('the large one fills its place, and says its keys only where '
      'the name still fits', (tester) async {
    Future<void> at(double width) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: NewProjectButton(large: true, onPressed: () {}),
            ),
          ),
        ),
      ),
    );
    final button = find.byKey(const ValueKey('np.button'));

    await at(400);
    expect(tester.getSize(button), const Size(400, 72));
    expect(find.text('Ctrl+N'), findsOneWidget);

    await at(260);
    expect(tester.getSize(button), const Size(260, 72));
    expect(find.text('Ctrl+N'), findsNothing);
    expect(find.text('Nuovo progetto'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
