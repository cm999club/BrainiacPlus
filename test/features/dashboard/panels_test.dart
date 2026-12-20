import 'dart:async';

import 'package:brainiac_plus/features/dashboard/widgets/panels/floating_panel.dart';
import 'package:brainiac_plus/features/dashboard/widgets/panels/resizable_split.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

void main() {
  group('ResizableSplit', () {
    testWidgets('dragging the divider trades space between the panes', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 600,
              child: ResizableSplit(
                initialFraction: 0.5,
                first: Container(key: const Key('a'), color: Colors.red),
                second: Container(key: const Key('b'), color: Colors.blue),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      double widthOf(Key k) => tester.getSize(find.byKey(k)).width;
      final before = widthOf(const Key('a'));
      expect(before, closeTo(495, 5)); // ~ (1000 - 10) * 0.5

      // Drag the divider 150px to the right → first pane grows.
      await tester.drag(
        find.byKey(ResizableSplit.dividerKey),
        const Offset(150, 0),
      );
      await tester.pump();

      final after = widthOf(const Key('a'));
      expect(after, greaterThan(before + 100));
    });

    testWidgets('the divider cannot drag a pane past its min fraction', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              height: 600,
              child: ResizableSplit(
                initialFraction: 0.5,
                minFraction: 0.25,
                first: Container(key: const Key('a')),
                second: Container(key: const Key('b')),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Drag far left, well past the 25% floor.
      await tester.drag(
        find.byKey(ResizableSplit.dividerKey),
        const Offset(-900, 0),
      );
      await tester.pump();

      final w = tester.getSize(find.byKey(const Key('a'))).width;
      expect(w, closeTo(0.25 * (1000 - 10), 5));
    });
  });

  group('FloatingPanel', () {
    Widget host({
      required VoidCallback onDock,
      VoidCallback? onClose,
      Future<bool> Function()? canClose,
    }) {
      return MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              FloatingPanel(
                title: 'MAPPA DEL CODICE',
                icon: Icons.hub_outlined,
                onDock: onDock,
                onClose: onClose,
                canClose: canClose,
                child: const Text('panel body'),
              ),
            ],
          ),
        ),
      );
    }

    testWidgets('renders its title and body', (tester) async {
      await tester.pumpWidget(host(onDock: () {}));
      expect(find.text('MAPPA DEL CODICE'), findsOneWidget);
      expect(find.text('panel body'), findsOneWidget);
    });

    testWidgets('the dock button re-attaches the panel', (tester) async {
      var docked = false;
      await tester.pumpWidget(host(onDock: () => docked = true));
      await tester.tap(findTooltip('Riaggancia'));
      await tester.pump();
      expect(docked, isTrue);
    });

    testWidgets('dragging the title bar moves the window', (tester) async {
      await tester.pumpWidget(host(onDock: () {}));
      final before = tester.getTopLeft(find.text('panel body'));
      await tester.drag(find.text('MAPPA DEL CODICE'), const Offset(120, 60));
      await tester.pump();
      final after = tester.getTopLeft(find.text('panel body'));
      expect(after.dx, greaterThan(before.dx + 100));
      expect(after.dy, greaterThan(before.dy + 40));
    });

    testWidgets('the title bar cannot be dragged out of reach', (tester) async {
      await tester.pumpWidget(host(onDock: () {}));
      final stack = tester.getRect(find.byType(Stack).first);

      // Up and to the left, far past the edge.
      await tester.drag(
        find.text('MAPPA DEL CODICE'),
        const Offset(-3000, -3000),
      );
      await tester.pump();
      var bar = tester.getRect(find.text('MAPPA DEL CODICE'));
      expect(bar.top, greaterThanOrEqualTo(stack.top));

      // What is left on screen is enough to grab it again, and drag it down
      // and to the right: some of the bar is still on screen.
      await tester.dragFrom(
        Offset(stack.left + FloatingPanel.grip / 2, bar.center.dy),
        const Offset(5000, 5000),
      );
      await tester.pump();
      bar = tester.getRect(find.byIcon(Icons.hub_outlined));
      expect(bar.left, lessThan(stack.right));
      expect(bar.bottom, lessThanOrEqualTo(stack.bottom));
      expect(bar.left, greaterThan(stack.center.dx), reason: 'it moved');
    });

    test('a smaller window pulls the panel back in', () {
      const panel = Size(400, 300);
      expect(
        FloatingPanel.clampOffset(
          const Offset(1500, 900),
          panel,
          const Size(800, 600),
        ),
        const Offset(800 - FloatingPanel.grip, 600 - 38),
      );
      expect(
        FloatingPanel.clampOffset(
          const Offset(-900, -50),
          panel,
          const Size(800, 600),
        ),
        const Offset(FloatingPanel.grip - 400, 0),
      );
      // Inside the bounds nothing moves.
      expect(
        FloatingPanel.clampOffset(
          const Offset(100, 100),
          panel,
          const Size(800, 600),
        ),
        const Offset(100, 100),
      );
    });

    testWidgets('clicks beside the panel still reach the page underneath', (
      tester,
    ) async {
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => tapped = true,
                  ),
                ),
                FloatingPanel(
                  title: 'MAPPA DEL CODICE',
                  icon: Icons.hub_outlined,
                  onDock: () {},
                  child: const Text('panel body'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tapAt(const Offset(780, 580));
      expect(tapped, isTrue);
    });

    testWidgets('close is hidden until an onClose is provided', (tester) async {
      await tester.pumpWidget(host(onDock: () {}));
      expect(findTooltip('Chiudi'), findsNothing);

      var closed = false;
      await tester.pumpWidget(
        host(onDock: () {}, onClose: () => closed = true),
      );
      await tester.tap(findTooltip('Chiudi'));
      await tester.pump();
      expect(closed, isTrue);
    });
    group('canClose', () {
      testWidgets('left out, docking and closing act at once, in the tap', (
        tester,
      ) async {
        var docked = 0;
        var closed = 0;
        await tester.pumpWidget(
          host(onDock: () => docked++, onClose: () => closed++),
        );
        // No pump between the tap and the check: nothing was awaited.
        await tester.tap(findTooltip('Riaggancia'));
        expect(docked, 1);
        await tester.tap(findTooltip('Chiudi'));
        expect(closed, 1);
      });

      testWidgets('a «no» keeps the panel: neither dock nor close happen', (
        tester,
      ) async {
        var docked = 0;
        var closed = 0;
        var asked = 0;
        await tester.pumpWidget(
          host(
            onDock: () => docked++,
            onClose: () => closed++,
            canClose: () async {
              asked++;
              return false;
            },
          ),
        );
        await tester.tap(findTooltip('Riaggancia'));
        await tester.pump();
        await tester.tap(findTooltip('Chiudi'));
        await tester.pump();
        expect(asked, 2, reason: 'both buttons ask');
        expect(docked, 0);
        expect(closed, 0);
        expect(find.text('panel body'), findsOneWidget);
      });

      testWidgets('a «yes» lets it go, after the answer', (tester) async {
        var docked = 0;
        var closed = 0;
        final answer = Completer<bool>();
        await tester.pumpWidget(
          host(
            onDock: () => docked++,
            onClose: () => closed++,
            canClose: () => answer.future,
          ),
        );
        await tester.tap(findTooltip('Riaggancia'));
        await tester.pump();
        expect(docked, 0, reason: 'still being asked');

        answer.complete(true);
        await tester.pump();
        expect(docked, 1);
        expect(closed, 0);

        // Close asks the same question.
        await tester.tap(findTooltip('Chiudi'));
        await tester.pump();
        expect(closed, 1);
      });

      testWidgets('a second tap while the question is open does not ask '
          'again', (tester) async {
        var asked = 0;
        var docked = 0;
        final answer = Completer<bool>();
        await tester.pumpWidget(
          host(
            onDock: () => docked++,
            canClose: () {
              asked++;
              return answer.future;
            },
          ),
        );
        await tester.tap(findTooltip('Riaggancia'));
        await tester.tap(findTooltip('Riaggancia'));
        await tester.pump();
        expect(asked, 1);

        answer.complete(true);
        await tester.pump();
        expect(docked, 1, reason: 'one answer, one action');
      });

      testWidgets('after a «no» the panel can be asked again', (tester) async {
        var asked = 0;
        var yes = false;
        var docked = 0;
        await tester.pumpWidget(
          host(
            onDock: () => docked++,
            canClose: () async {
              asked++;
              return yes;
            },
          ),
        );
        await tester.tap(findTooltip('Riaggancia'));
        await tester.pump();
        expect(docked, 0);

        yes = true;
        await tester.tap(findTooltip('Riaggancia'));
        await tester.pump();
        expect(asked, 2);
        expect(docked, 1);
      });

      testWidgets('a panel that is gone when the answer comes is not '
          'docked', (tester) async {
        var docked = 0;
        final answer = Completer<bool>();
        await tester.pumpWidget(
          host(onDock: () => docked++, canClose: () => answer.future),
        );
        await tester.tap(findTooltip('Riaggancia'));
        await tester.pump();
        await tester.pumpWidget(const SizedBox());

        answer.complete(true);
        await tester.pump();
        expect(docked, 0);
      });
    });
  });
}
