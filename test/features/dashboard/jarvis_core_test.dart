import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_core.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

JarvisPresence _presence({int running = 0, int queued = 0}) => JarvisPresence(
  mood: running > 0 ? JarvisMood.thinking : JarvisMood.idle,
  line: 'test',
  queued: queued,
  running: running,
);

Future<void> _pumpCore(WidgetTester tester, double size) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: JarvisCore(presence: _presence(), size: size),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

TextStyle _style(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style!;

/// The labels inside the sphere: either gone, or every corner of each one
/// inside the orb at its smallest breath (radius 0.44 × 0.97 of half the
/// size, see `_DuskSpherePainter`).
void expectReadoutInsideOrb(WidgetTester tester, Finder core) {
  final box = tester.getRect(core);
  final radius = box.shortestSide / 2 * 0.44 * 0.97;
  for (final label in ['BRAINIAC', 'PRONTO', 'AGENTI', '—']) {
    final found = find.descendant(of: core, matching: find.text(label));
    if (found.evaluate().isEmpty) continue;
    final r = tester.getRect(found);
    for (final corner in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
      expect(
        (corner - box.center).distance,
        lessThanOrEqualTo(radius),
        reason:
            '$label at $r spills out of the orb ($radius px around '
            '${box.center})',
      );
    }
  }
}

void main() {
  testWidgets('renders the center readout: agent count while working', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: JarvisCore(presence: _presence(running: 2, queued: 1)),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('3'), findsOneWidget);
    expect(find.text('AGENTI'), findsOneWidget);
    expect(find.text('BRAINIAC'), findsOneWidget);
  });

  testWidgets('idle shows the em-dash readout', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: JarvisCore(presence: _presence())),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('—'), findsOneWidget);
    expect(find.text('PRONTO'), findsOneWidget);
  });

  testWidgets('reduced motion: the clock is frozen, widget still renders', (
    tester,
  ) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(
            body: Center(child: JarvisCore(presence: _presence(running: 1))),
          ),
        ),
      ),
    );
    // With animations disabled nothing keeps scheduling frames: pumpAndSettle
    // must terminate — that IS the assertion.
    await tester.pumpAndSettle();
    expect(find.byType(JarvisCore), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets('at 240 px the readout is the one of always', (tester) async {
    await _pumpCore(tester, 240);

    expect(_style(tester, 'BRAINIAC').fontSize, 11);
    expect(_style(tester, 'BRAINIAC').letterSpacing, 4);
    expect(_style(tester, '—').fontSize, 26);
    expect(_style(tester, 'PRONTO').fontSize, 9);
    expect(_style(tester, 'PRONTO').letterSpacing, 2.5);
  });

  testWidgets('a smaller sphere shrinks its readout with it', (tester) async {
    await _pumpCore(tester, 200);

    expect(_style(tester, 'BRAINIAC').fontSize, closeTo(11 * 200 / 240, 1e-9));
    expect(_style(tester, '—').fontSize, closeTo(26 * 200 / 240, 1e-9));
    expect(_style(tester, 'PRONTO').fontSize, closeTo(9 * 200 / 240, 1e-9));
  });

  testWidgets('below readoutMinSize the readout leaves and the orb stays, '
      'down to the smallest Core', (tester) async {
    for (final size in [JarvisCore.readoutMinSize - 1, 72.0, 48.0]) {
      await _pumpCore(tester, size);

      expect(tester.takeException(), isNull, reason: '$size px');
      expect(find.text('BRAINIAC'), findsNothing, reason: '$size px');
      expect(find.text('PRONTO'), findsNothing, reason: '$size px');
      expect(find.text('—'), findsNothing, reason: '$size px');
      expect(tester.getSize(find.byType(JarvisCore)), Size.square(size));
      expectReadoutInsideOrb(tester, find.byType(JarvisCore));
    }
  });

  group('maxFps', () {
    Future<int> paintsIn60Frames(WidgetTester tester, Widget core) async {
      await tester.pumpWidget(MaterialApp(home: Center(child: core)));
      await tester.pump(const Duration(milliseconds: 100));
      final before = JarvisCore.debugPaints;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final painted = JarvisCore.debugPaints - before;
      await tester.pumpWidget(const SizedBox());
      return painted;
    }

    testWidgets('at 30 the sphere paints at most 31 times in 60 frames', (
      tester,
    ) async {
      final painted = await paintsIn60Frames(
        tester,
        JarvisCore(presence: _presence(), maxFps: 30),
      );
      expect(painted, lessThanOrEqualTo(31));
      expect(painted, greaterThan(20), reason: 'it still breathes');
    });

    testWidgets('a new rate takes over at once: 30 then 15 (the room '
        'stepping down to «Bilanciata»)', (tester) async {
      Widget at(int fps) => MaterialApp(
        home: Center(
          child: JarvisCore(presence: _presence(), maxFps: fps),
        ),
      );
      await tester.pumpWidget(at(30));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(at(15));
      await tester.pump(const Duration(milliseconds: 100));
      final before = JarvisCore.debugPaints;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final painted = JarvisCore.debugPaints - before;
      await tester.pumpWidget(const SizedBox());
      expect(painted, lessThanOrEqualTo(16));
      expect(painted, greaterThan(10), reason: 'it still breathes');
    });

    testWidgets('a voice level changing ~17 times a second does not paint '
        'beyond the rate (the room at «Bilanciata», 15)', (tester) async {
      Widget at(double level) => MaterialApp(
        home: Center(
          child: JarvisCore(presence: _presence(), maxFps: 15, level: level),
        ),
      );
      await tester.pumpWidget(at(0));
      await tester.pump(const Duration(milliseconds: 100));
      final before = JarvisCore.debugPaints;
      for (var i = 0; i < 60; i++) {
        // Every 4 frames of 16 ms (~64 ms) a new level, as the ear sends.
        if (i % 4 == 0) await tester.pumpWidget(at(0.2 + (i % 8) / 20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final painted = JarvisCore.debugPaints - before;
      await tester.pumpWidget(const SizedBox());
      expect(painted, lessThanOrEqualTo(16));
      expect(painted, greaterThan(10), reason: 'it still breathes');
    });

    testWidgets('the level still shows: the tick after a new level paints it', (
      tester,
    ) async {
      Widget at(double level) => MaterialApp(
        home: Center(
          child: JarvisCore(presence: _presence(), maxFps: 30, level: level),
        ),
      );
      await tester.pumpWidget(at(0));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(at(0.8));
      await tester.pump(const Duration(milliseconds: 40));
      final painter =
          tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: find.byType(JarvisCore),
                      matching: find.byType(CustomPaint),
                    ),
                  )
                  .painter!
              as dynamic;
      expect(painter.level, 0.8);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('without it, the board keeps one paint per frame', (
      tester,
    ) async {
      final painted = await paintsIn60Frames(
        tester,
        JarvisCore(presence: _presence()),
      );
      expect(painted, 60);
    });

    testWidgets('reduced motion, system animations off or a muted route '
        'stop the timer: no paints', (tester) async {
      expect(
        await paintsIn60Frames(
          tester,
          JarvisCore(presence: _presence(), maxFps: 30, reduceMotion: true),
        ),
        0,
      );
      expect(
        await paintsIn60Frames(
          tester,
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: JarvisCore(presence: _presence(), maxFps: 30),
          ),
        ),
        0,
      );
      expect(
        await paintsIn60Frames(
          tester,
          TickerMode(
            enabled: false,
            child: JarvisCore(presence: _presence(), maxFps: 30),
          ),
        ),
        0,
      );
    });
  });
}
