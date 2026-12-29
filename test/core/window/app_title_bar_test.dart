import 'package:brainiac_plus/core/window/app_title_bar.dart';
import 'package:brainiac_plus/core/window/window_chrome.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/window_chrome');
  late List<String> calls;

  /// A runner that answers like linux/runner/my_application.cc.
  void runner({bool custom = true, bool maximized = false}) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == 'state') {
            return {'custom': custom, 'maximized': maximized};
          }
          return null;
        });
  }

  setUp(() => calls = []);
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  var pressed = 0;

  Future<WindowChrome> pump(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.linux,
  }) async {
    pressed = 0;
    final chrome = WindowChrome(channel: channel, platform: platform);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              AppTitleBar(
                chrome: chrome,
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Avvia',
                      onPressed: () => pressed++,
                      icon: const Icon(Icons.play_arrow),
                    ),
                    const Expanded(child: Text('prova_fotografo')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    calls.clear();
    return chrome;
  }

  Future<void> click(
    WidgetTester tester,
    Offset at, {
    Duration time = Duration.zero,
  }) async {
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.down(at, timeStamp: time);
    await gesture.up(timeStamp: time + const Duration(milliseconds: 40));
    await tester.pump();
  }

  testWidgets('no runner behind the channel: no buttons, the row as it was', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('prova_fotografo'), findsOneWidget);
    expect(find.byKey(const ValueKey('window.close')), findsNothing);
  });

  testWidgets('the bar draws − ◾ ×, each with its name for Orca', (
    tester,
  ) async {
    runner();
    await pump(tester);
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel('Riduci a icona'), findsOneWidget);
    expect(find.bySemanticsLabel('Ingrandisci'), findsOneWidget);
    expect(find.bySemanticsLabel('Chiudi la finestra'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('each button asks the runner for its own thing', (tester) async {
    runner();
    await pump(tester);
    await tester.tap(find.byKey(const ValueKey('window.minimize')));
    await tester.tap(find.byKey(const ValueKey('window.maximize')));
    await tester.tap(find.byKey(const ValueKey('window.close')));
    await tester.pump();
    expect(calls, ['minimize', 'toggleMaximize', 'close']);
  });

  testWidgets('maximized, the middle button says it restores', (tester) async {
    runner();
    final chrome = await pump(tester);
    expect(findTooltip('Ingrandisci'), findsOneWidget);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('maximizedChanged', true),
          ),
          (_) {},
        );
    await tester.pump();
    expect(chrome.state.value.maximized, isTrue);
    expect(findTooltip('Ripristina'), findsOneWidget);
  });

  testWidgets('a drag on the title moves the window', (tester) async {
    runner();
    await pump(tester);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.down(tester.getCenter(find.text('prova_fotografo')));
    await gesture.moveBy(const Offset(30, 4));
    await gesture.moveBy(const Offset(30, 4));
    await gesture.up();
    await tester.pump();
    expect(calls, ['startDrag'], reason: 'one drag, asked once');
  });

  testWidgets('a drag from a button does not move the window', (tester) async {
    runner();
    await pump(tester);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.down(tester.getCenter(findTooltip('Avvia')));
    await gesture.moveBy(const Offset(30, 0));
    await gesture.up();
    await tester.pump();
    expect(calls, isEmpty);
  });

  testWidgets('a double click on the title is the system\'s, two slow clicks '
      'are nothing', (tester) async {
    runner();
    await pump(tester);
    final title = tester.getCenter(find.text('prova_fotografo'));
    await click(tester, title);
    await click(tester, title, time: const Duration(seconds: 2));
    expect(calls, isEmpty, reason: 'two clicks two seconds apart');
    await click(tester, title, time: const Duration(milliseconds: 2200));
    // The runner knows what the desktop does with it.
    expect(calls, ['titleDoubleClick']);
  });

  testWidgets('a double click on a button presses it, nothing else', (
    tester,
  ) async {
    runner();
    await pump(tester);
    final button = tester.getCenter(findTooltip('Avvia'));
    await click(tester, button);
    await click(tester, button, time: const Duration(milliseconds: 150));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    expect(pressed, 2);
  });

  testWidgets('a runner that draws its own bar: no buttons, no drag', (
    tester,
  ) async {
    runner(custom: false);
    await pump(tester);
    expect(find.byKey(const ValueKey('window.close')), findsNothing);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.down(tester.getCenter(find.text('prova_fotografo')));
    await gesture.moveBy(const Offset(40, 0));
    await gesture.up();
    await tester.pump();
    expect(calls, isEmpty);
  });

  double inset(WidgetTester tester) =>
      tester.getSize(find.byKey(const ValueKey('window.nativeInset'))).width;

  testWidgets('Linux: − ◾ × at the right, no gap at the left', (tester) async {
    runner();
    await pump(tester);
    expect(find.byKey(const ValueKey('window.close')), findsOneWidget);
    expect(inset(tester), 0);
  });

  group('macOS', () {
    testWidgets('no − ◾ ×: the traffic lights are the system\'s', (
      tester,
    ) async {
      runner();
      await pump(tester, platform: TargetPlatform.macOS);
      expect(find.byKey(const ValueKey('window.minimize')), findsNothing);
      expect(find.byKey(const ValueKey('window.maximize')), findsNothing);
      expect(find.byKey(const ValueKey('window.close')), findsNothing);
    });

    testWidgets('the row starts after the traffic lights', (tester) async {
      runner();
      await pump(tester, platform: TargetPlatform.macOS);
      expect(inset(tester), WindowChrome.nativeControlsInset);
      expect(
        tester.getTopLeft(findTooltip('Avvia')).dx,
        greaterThanOrEqualTo(WindowChrome.nativeControlsInset),
      );
    });

    testWidgets('a runner that draws its own bar: no gap', (tester) async {
      runner(custom: false);
      await pump(tester, platform: TargetPlatform.macOS);
      expect(inset(tester), 0);
    });

    testWidgets('a drag on the title still moves the window', (tester) async {
      runner();
      await pump(tester, platform: TargetPlatform.macOS);
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.down(tester.getCenter(find.text('prova_fotografo')));
      await gesture.moveBy(const Offset(30, 4));
      await gesture.up();
      await tester.pump();
      expect(calls, ['startDrag']);
    });

    testWidgets('a double click on the title does what macOS says', (
      tester,
    ) async {
      runner();
      await pump(tester, platform: TargetPlatform.macOS);
      final title = tester.getCenter(find.text('prova_fotografo'));
      await click(tester, title);
      await click(tester, title, time: const Duration(milliseconds: 150));
      expect(calls, ['titleDoubleClick']);
    });
  });
}
