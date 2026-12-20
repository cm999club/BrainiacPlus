import 'package:brainiac_plus/core/window/screen_capture.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('nothing mounted, nothing to capture', (tester) async {
    expect(await captureAppScreen(), isNull);
  });

  testWidgets('captures the app at the asked width, as a PNG', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const AppScreenCapture(child: ColoredBox(color: Color(0xFF7C3AED))),
    );
    final shot = await tester.runAsync(
      () => captureAppScreen(targetWidth: 200),
    );
    expect(shot, isNotNull);
    expect(shot!.width, 200);
    expect(shot.height, 400);
    expect(shot.png.sublist(1, 4), 'PNG'.codeUnits);
  });

  testWidgets('a picture that stays too heavy is not sent', (tester) async {
    await tester.pumpWidget(
      const AppScreenCapture(child: ColoredBox(color: Color(0xFF000000))),
    );
    final shot = await tester.runAsync(
      () => captureAppScreen(targetWidth: 200, maxBytes: 10),
    );
    expect(shot, isNull);
  });
}
