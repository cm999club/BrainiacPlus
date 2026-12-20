import 'package:brainiac_plus/core/emulator/phone_action_confirm.dart';
import 'package:brainiac_plus/core/emulator/phone_destructive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _spec = PhoneActionSpec(
  title: 'Disinstallare com.example.app?',
  target: 'ABR-NX1 (A9VC6R5313004164)',
  body: 'L\'app e i suoi dati vengono rimossi.',
  irreversible: 'Non si annulla: i dati dell\'app vanno persi.',
  goLabel: 'Disinstalla',
);

void main() {
  /// A page with «Apri» that asks [confirmPhoneAction] for [_spec]; each
  /// answer is appended to [answers].
  Future<List<bool>> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final answers = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const ValueKey('open'),
                onPressed: () async =>
                    answers.add(await confirmPhoneAction(context, _spec)),
                child: const Text('Apri'),
              ),
            ),
          ),
        ),
      ),
    );
    return answers;
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();
  }

  testWidgets('shows the title, the target and what cannot be undone', (
    tester,
  ) async {
    await pump(tester);
    await open(tester);
    expect(
      find.textContaining('Disinstallare com.example.app?'),
      findsOneWidget,
    );
    expect(find.textContaining('ABR-NX1 (A9VC6R5313004164)'), findsOneWidget);
    expect(find.textContaining('Non si annulla'), findsOneWidget);
  });

  testWidgets('cancel answers false', (tester) async {
    final answers = await pump(tester);
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('phone.action.cancel')));
    await tester.pumpAndSettle();
    expect(answers, [false]);
  });

  testWidgets('the go button answers true', (tester) async {
    final answers = await pump(tester);
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('phone.action.go')));
    await tester.pumpAndSettle();
    expect(answers, [true]);
  });

  testWidgets('Esc answers false', (tester) async {
    final answers = await pump(tester);
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(answers, [false]);
  });
}
