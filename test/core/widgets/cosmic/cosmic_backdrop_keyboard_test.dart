import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Il cielo «Neon cosmico» resta fermo quando si apre la tastiera: il
/// contenuto si accorcia sopra i tasti, nebulosa e stelle no.
void main() {
  Widget screen({bool resize = true}) => MaterialApp(
    home: Scaffold(
      resizeToAvoidBottomInset: resize,
      body: const CosmicBackdrop(
        child: SafeArea(
          child: Column(
            children: [
              Expanded(child: SizedBox.expand(key: ValueKey('content'))),
              TextField(),
            ],
          ),
        ),
      ),
    ),
  );

  Rect sky(WidgetTester tester) =>
      tester.getRect(find.byKey(CosmicBackdrop.skyKey));
  Rect content(WidgetTester tester) =>
      tester.getRect(find.byKey(const ValueKey('content')));

  void keyboard(WidgetTester tester, double logical) {
    tester.view.viewInsets = FakeViewPadding(
      bottom: logical * tester.view.devicePixelRatio,
    );
  }

  testWidgets('il cielo non cambia misura né posto con la tastiera', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(screen());
    final before = sky(tester);
    final contentBefore = content(tester);
    expect(before.height, 780);

    keyboard(tester, 300);
    await tester.pump();

    expect(sky(tester), before, reason: 'il cielo è rimasto dov’era');
    expect(
      content(tester).height,
      contentBefore.height - 300,
      reason: 'il contenuto invece sale sopra la tastiera',
    );
    expect(tester.takeException(), isNull);

    keyboard(tester, 0);
    await tester.pump();
    expect(sky(tester), before);
  });

  testWidgets('uno Scaffold che non si accorcia non allunga il cielo', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(screen(resize: false));
    final before = sky(tester);
    keyboard(tester, 300);
    await tester.pump();
    expect(sky(tester), before);
  });

  testWidgets('dentro un riquadro più piccolo dello schermo resta com’è', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: SizedBox(
            width: 400,
            height: 300,
            child: CosmicBackdrop(child: SizedBox.expand()),
          ),
        ),
      ),
    );
    expect(sky(tester).size, const Size(400, 300));
  });
}
