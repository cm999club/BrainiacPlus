import 'package:brainiac_plus/core/window/window_chrome.dart';
import 'package:brainiac_plus/core/window/window_corners.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late WindowChrome chrome;

  setUp(() {
    chrome = WindowChrome(
      channel: const MethodChannel('test_window_chrome'),
      platform: TargetPlatform.linux,
    );
  });

  Future<void> pump(WidgetTester tester) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: WindowCorners(chrome: chrome, child: const SizedBox.expand()),
    ),
  );

  testWidgets('clips with a 12 px radius when custom and not maximized', (
    tester,
  ) async {
    chrome.state.value = const WindowChromeState(
      custom: true,
      maximized: false,
    );
    await pump(tester);
    final clip = tester.widget<ClipRRect>(find.byType(ClipRRect));
    expect(clip.borderRadius, BorderRadius.circular(12));
    expect(WindowCorners.radius, 12);
  });

  testWidgets('no clip when maximized', (tester) async {
    chrome.state.value = const WindowChromeState(custom: true, maximized: true);
    await pump(tester);
    expect(find.byType(ClipRRect), findsNothing);
  });

  testWidgets('no clip when the window keeps its system bar', (tester) async {
    chrome.state.value = const WindowChromeState(
      custom: false,
      maximized: false,
    );
    await pump(tester);
    expect(find.byType(ClipRRect), findsNothing);
  });

  testWidgets('no clip on macOS and Windows: they round their windows, and '
      'ours would leave four black corners', (tester) async {
    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      chrome = WindowChrome(
        channel: const MethodChannel('test_window_chrome'),
        platform: platform,
      )..state.value = const WindowChromeState(custom: true, maximized: false);
      await pump(tester);
      expect(find.byType(ClipRRect), findsNothing, reason: platform.name);
    }
  });

  testWidgets('follows maximize and restore', (tester) async {
    chrome.state.value = const WindowChromeState(
      custom: true,
      maximized: false,
    );
    await pump(tester);
    expect(find.byType(ClipRRect), findsOneWidget);
    chrome.state.value = chrome.state.value.copyWith(maximized: true);
    await tester.pump();
    expect(find.byType(ClipRRect), findsNothing);
  });
}
