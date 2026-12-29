import 'package:brainiac_plus/core/window/page_title.dart';
import 'package:brainiac_plus/core/window/window_chrome.dart';
import 'package:brainiac_plus/core/window/window_controls.dart';
import 'package:brainiac_plus/core/widgets/bar/bar_glass.dart';
import 'package:brainiac_plus/core/widgets/bar/bar_metrics.dart';
import 'package:brainiac_plus/core/widgets/bar/island_bar.dart';
import 'package:brainiac_plus/core/widgets/bar/island_menu.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../support/bar_bench.dart';
import '../../../support/find_tooltip.dart';

/// The first row of every page: the Isola in the middle, what the page does
/// beside it, − ◾ × in their corner, and the rest moves the window, with the
/// gestures each system gives a title bar.
void main() {
  const channel = MethodChannel('test/island_bar');
  final calls = <MethodCall>[];
  List<String> names() => [for (final c in calls) c.method];

  /// A runner that hides the system's bar.
  void runner({bool custom = true, bool buttonsLeft = false}) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return call.method == 'state'
                ? {
                    'custom': custom,
                    'maximized': false,
                    'buttonsLeft': buttonsLeft,
                  }
                : null;
          });

  /// The runner speaks first.
  Future<void> say(WidgetTester tester, String method, Object? value) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, value),
          ),
          (_) {},
        );
    await tester.pump();
  }

  setUp(calls.clear);
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  Future<WindowChrome> pump(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.linux,
    Size window = const Size(1200, 700),
    String title = 'Automazioni',
    List<Widget> actions = const [],
    List<Widget> inside = const [],
  }) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chrome = WindowChrome(channel: channel, platform: platform);
    // Each one a new window.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      ProviderScope(
        overrides: barOverrides(),
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                IslandBar(
                  title: title,
                  chrome: chrome,
                  actions: actions,
                  inside: inside,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    calls.clear();
    return chrome;
  }

  Finder glass() => find
      .ancestor(
        of: find.byKey(const ValueKey('island.toggle')),
        matching: find.byType(BarGlass),
      )
      .first;
  Rect island(WidgetTester tester) => tester.getRect(glass());
  Rect controls(WidgetTester tester) =>
      tester.getRect(find.byType(WindowControls));

  /// A point of the row where nothing is drawn.
  Offset empty(WidgetTester tester) => Offset(
    (island(tester).right + controls(tester).left) / 2,
    BarMetrics.margin + BarMetrics.height / 2,
  );

  Future<TestGesture> press(
    WidgetTester tester,
    Offset at, {
    int buttons = kPrimaryButton,
    Duration time = Duration.zero,
  }) async {
    final gesture = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
      buttons: buttons,
    );
    await gesture.down(at, timeStamp: time);
    return gesture;
  }

  group('where the pieces are', () {
    testWidgets('with no runner of ours there is the Isola alone', (
      tester,
    ) async {
      await pump(tester);
      expect(find.byType(WindowControls), findsNothing);
      expect(island(tester).center.dx, 600);
    });

    testWidgets('− ◾ × in the corner at the right, big enough to hit', (
      tester,
    ) async {
      runner();
      await pump(tester);
      expect(controls(tester).right, 1200 - BarMetrics.margin);
      expect(controls(tester).top, BarMetrics.margin);
      for (final key in ['minimize', 'maximize', 'close']) {
        final size = tester.getSize(find.byKey(ValueKey('window.$key')));
        expect(size.shortestSide, greaterThanOrEqualTo(44), reason: key);
      }
      // The Isola in the middle of what is left.
      expect(
        island(tester).center.dx,
        moreOrLessEquals(
          (BarMetrics.margin + controls(tester).left - BarMetrics.margin) / 2,
        ),
      );
    });

    testWidgets('a desktop with the buttons at the left: × first, and it can '
        'change while the app runs', (tester) async {
      runner(buttonsLeft: true);
      final chrome = await pump(tester);
      double x(String key) =>
          tester.getCenter(find.byKey(ValueKey('window.$key'))).dx;
      expect(controls(tester).left, BarMetrics.margin);
      expect(x('close'), lessThan(x('minimize')));
      expect(x('minimize'), lessThan(x('maximize')));
      expect(island(tester).left, greaterThan(controls(tester).right));

      await say(tester, 'buttonsLeftChanged', false);
      expect(chrome.state.value.buttonsLeft, isFalse);
      expect(controls(tester).right, 1200 - BarMetrics.margin);
      expect(x('close'), greaterThan(x('maximize')));
    });

    testWidgets('a Mac draws its own lights: no buttons of ours, and their '
        'room at the left where there is no Binario', (tester) async {
      runner();
      await pump(
        tester,
        platform: TargetPlatform.macOS,
        window: const Size(360, 700),
        title: 'Un nome di pagina molto più lungo della finestra',
      );
      expect(find.byType(WindowControls), findsNothing);
      expect(
        island(tester).left,
        greaterThanOrEqualTo(WindowChrome.nativeControlsInset),
      );
    });

    testWidgets('the actions at the right of the Isola, on a line of their '
        'own when they would squeeze it', (tester) async {
      runner();
      Widget action(int i) => SizedBox(
        key: ValueKey('action$i'),
        width: 60,
        height: 44,
        child: const Placeholder(),
      );
      final actions = [for (var i = 0; i < 4; i++) action(i)];
      RenderIslandBar layout() => tester.renderObject<RenderIslandBar>(
        find.byWidgetPredicate((w) => w.runtimeType.toString() == '_BarLayout'),
      );

      await pump(tester, actions: actions);
      expect(layout().oneLine, isTrue);
      final first = tester.getRect(find.byKey(const ValueKey('action0')));
      final last = tester.getRect(find.byKey(const ValueKey('action3')));
      expect(first.left, greaterThan(island(tester).right));
      expect(last.right, lessThan(controls(tester).left));

      await pump(tester, actions: actions, window: const Size(700, 700));
      expect(tester.takeException(), isNull);
      expect(layout().oneLine, isFalse);
      expect(
        tester.getRect(find.byKey(const ValueKey('action0'))).top,
        greaterThan(island(tester).bottom),
      );
      expect(
        island(tester).width,
        lessThanOrEqualTo(controls(tester).left - BarMetrics.margin),
      );
    });

    testWidgets('a long name is cut, never under − ◾ ×', (tester) async {
      runner();
      await pump(
        tester,
        window: const Size(800, 600),
        title: 'Un progetto con un nome che non finisce più ' * 4,
      );
      expect(tester.takeException(), isNull);
      expect(island(tester).right, lessThan(controls(tester).left));
    });
  });

  group('the gestures of a title bar', () {
    testWidgets('on the empty stretch: drag moves, double click is the '
        'system\'s, the other button opens the window\'s menu', (tester) async {
      runner();
      await pump(tester);
      final at = empty(tester);

      final drag = await press(tester, at);
      await drag.moveBy(const Offset(20, 6));
      await drag.moveBy(const Offset(20, 6));
      await drag.up();
      expect(names(), ['startDrag'], reason: 'asked once');
      calls.clear();

      const t0 = Duration(seconds: 5);
      await (await press(
        tester,
        at,
        time: t0,
      )).up(timeStamp: t0 + const Duration(milliseconds: 40));
      expect(calls, isEmpty);
      const t1 = Duration(seconds: 5, milliseconds: 200);
      await (await press(
        tester,
        at,
        time: t1,
      )).up(timeStamp: t1 + const Duration(milliseconds: 40));
      expect(names(), ['titleDoubleClick']);
      calls.clear();

      final other = await press(tester, at, buttons: kSecondaryMouseButton);
      await other.up();
      expect(names(), ['showWindowMenu']);
      expect(find.byType(IslandMenu), findsNothing);
    });

    testWidgets('a Mac has no menu of the window under the other button', (
      tester,
    ) async {
      runner();
      await pump(tester, platform: TargetPlatform.macOS);
      final gesture = await press(
        tester,
        const Offset(1100, 40),
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      expect(calls, isEmpty);
    });

    testWidgets('the Isola is a handle too: pressed and moved it drags, '
        'pressed and released it opens', (tester) async {
      runner();
      await pump(tester);
      final name = tester.getCenter(find.text('Automazioni'));

      final drag = await press(tester, name);
      await drag.moveBy(const Offset(30, 0));
      await drag.up();
      await tester.pumpAndSettle();
      expect(names(), ['startDrag']);
      expect(find.byType(IslandMenu), findsNothing);
      calls.clear();

      final click = await press(tester, name);
      await click.up();
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.byType(IslandMenu), findsOneWidget);
    });

    testWidgets('the bare glass between the name and the arrow opens it too, '
        'and drags', (tester) async {
      runner();
      await pump(tester, title: 'Chat');
      final name = tester.getRect(find.text('Chat'));
      final arrow = tester.getRect(find.byKey(const ValueKey('island.toggle')));
      final bare = Offset((name.right + arrow.left) / 2, name.center.dy);
      expect(arrow.left - name.right, greaterThan(40), reason: 'there is some');

      final drag = await press(tester, bare);
      await drag.moveBy(const Offset(20, 0));
      await drag.up();
      await tester.pumpAndSettle();
      expect(names(), contains('startDrag'));
      expect(find.byType(IslandMenu), findsNothing);

      final click = await press(tester, bare);
      await click.up();
      await tester.pumpAndSettle();
      expect(find.byType(IslandMenu), findsOneWidget);
    });

    testWidgets('a button of the page is only itself', (tester) async {
      runner();
      var pressed = 0;
      await pump(
        tester,
        inside: [
          IconButton(
            tooltip: 'Avvia',
            onPressed: () => pressed++,
            icon: const Icon(Icons.play_arrow),
          ),
        ],
      );
      final at = tester.getCenter(findTooltip('Avvia'));
      final click = await press(tester, at);
      await click.up();
      await tester.pump();
      expect(pressed, 1);
      final drag = await press(tester, at);
      await drag.moveBy(const Offset(40, 0));
      await drag.up();
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.byType(IslandMenu), findsNothing);
    });

    testWidgets('a finger does not move the window', (tester) async {
      runner();
      await pump(tester);
      await tester.dragFrom(empty(tester), const Offset(60, 0));
      expect(calls, isEmpty);
    });
  });

  group('the square of Windows', () {
    testWidgets('the runner knows where it is drawn, and lights it', (
      tester,
    ) async {
      runner();
      await pump(tester, platform: TargetPlatform.windows);
      // The place goes out with the first frame, before the calls are
      // cleared: resize the window to hear it again.
      tester.view.physicalSize = const Size(1000, 700);
      await tester.pumpAndSettle();
      final square = tester.getRect(
        find.byKey(const ValueKey('window.maximize')),
      );
      expect(calls.last.method, 'maximizeZone');
      expect(calls.last.arguments, [
        square.left,
        square.top,
        square.width,
        square.height,
      ]);

      Color? face() => tester
          .widget<IconButton>(
            find.descendant(
              of: find.byKey(const ValueKey('window.maximize')),
              matching: find.byType(IconButton),
            ),
          )
          .style!
          .backgroundColor!
          .resolve(const {});
      expect(face(), Colors.transparent);
      await say(tester, 'maximizeHovered', true);
      expect(face(), isNot(Colors.transparent));
    });

    testWidgets('a dialog over the page takes the place back', (tester) async {
      runner();
      await pump(tester, platform: TargetPlatform.windows);
      final context = tester.element(find.byType(IslandBar));
      showDialog<void>(
        context: context,
        builder: (_) => const Dialog(child: Text('Sicuro?')),
      ).ignore();
      await tester.pumpAndSettle();
      expect(calls.last.method, 'maximizeZone');
      expect(calls.last.arguments, isNull);
      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      expect(calls.last.arguments, isNotNull);
    });

    testWidgets('Linux has no such thing', (tester) async {
      runner();
      await pump(tester);
      tester.view.physicalSize = const Size(1000, 700);
      await tester.pumpAndSettle();
      expect(names(), isNot(contains('maximizeZone')));
    });
  });

  group('for a screen reader and the keyboard', () {
    testWidgets('the name is the heading of the page, and opens the Isola', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pump(tester);
      expect(find.byType(PageTitle), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(IslandMenu), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('Ctrl+B and the commands from outside open the Isola of the '
        'page on screen', (tester) async {
      await pump(tester);
      IslandBar.openCurrent(tester.element(find.byType(IslandBar))).ignore();
      await tester.pumpAndSettle();
      expect(find.byType(IslandMenu), findsOneWidget);
      expect(find.text('Automazioni'), findsWidgets);
    });
  });
}
