import 'dart:ui';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/office_live_layer.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const ref = AgentRef(kind: AgentRefKind.generalist, projectPath: '/p');

SceneEntity station(String id, Vec3 pos, {double scale = 1}) => SceneEntity(
  id: id,
  components: [
    Placement(pos: pos, scale: scale),
    const Workstation(agent: ref, body: BodySpec()),
  ],
);

/// Conta quante volte si dipinge il pittore dell'overlay.
Future<int> paintsDuring(Future<void> Function() body) async {
  var count = 0;
  debugOnProfilePaint = (o) {
    if (o is RenderCustomPaint && o.painter is OfficeLivePainter) count++;
  };
  try {
    await body();
  } finally {
    debugOnProfilePaint = null;
  }
  return count;
}

void main() {
  group('i segni', () {
    test('solo chi lavora o serve te ha un segno animato', () {
      final e = station('s', const Vec3(0, 0.9, 2.5));
      expect(liveMarkOf(e, PresenceKind.working)?.kind, PresenceKind.working);
      expect(liveMarkOf(e, PresenceKind.needsYou)?.kind, PresenceKind.needsYou);
      for (final kind in PresenceKind.values) {
        if (kind == PresenceKind.working || kind == PresenceKind.needsYou) {
          continue;
        }
        expect(liveMarkOf(e, kind), isNull, reason: '$kind');
      }
      // Niente postazione, niente segno.
      expect(
        liveMarkOf(
          SceneEntity(id: 'x', components: const [Placement()]),
          PresenceKind.working,
        ),
        isNull,
      );
      expect(liveMarkOf(null, PresenceKind.working), isNull);
    });

    test('l\'anello sta sul pavimento della postazione, il filo arriva '
        'sopra di lei, e crescono con la scala', () {
      final small = liveMarkOf(
        station('s', const Vec3(1, 0.9, 2.5)),
        PresenceKind.working,
      )!;
      expect(small.floor, const Vec3(1, 0, 2.5));
      expect(small.top.y, greaterThan(1.8));
      expect(small.top.x, 1);
      final big = liveMarkOf(
        station('s', const Vec3(1, 1.08, 2.5), scale: 1.2),
        PresenceKind.working,
      )!;
      expect(big.radius, greaterThan(small.radius));
      expect(big.floor.y, closeTo(0, 1e-9));
    });

    test(
      'i puntini del filo vanno dal Core alla postazione e ricominciano',
      () {
        final at0 = threadDots(0);
        expect(at0, hasLength(kThreadDots));
        for (final f in [...at0, ...threadDots(0.4), ...threadDots(7.9)]) {
          expect(f, inInclusiveRange(0.0, 1.0));
        }
        expect(threadDots(0.2), isNot(at0));
        expect(threadDots(1 / kThreadSpeed), at0.map((f) => closeTo(f, 1e-9)));
      },
    );

    test('ridisegna se cambiano camera o segni, non per una lista nuova '
        'uguale', () {
      final clock = ValueNotifier<double>(0);
      addTearDown(clock.dispose);
      final marks = [
        liveMarkOf(
          station('s', const Vec3(0, 0.9, 2.5)),
          PresenceKind.working,
        )!,
      ];
      OfficeLivePainter p(List<LiveMark> m, [OrbitCamera? c]) =>
          OfficeLivePainter(
            camera: c ?? OrbitCamera.home,
            marks: m,
            clock: clock,
          );
      expect(p(marks).shouldRepaint(p([...marks])), isFalse);
      expect(p(marks).shouldRepaint(p(const [])), isTrue);
      expect(
        p(marks).shouldRepaint(p(marks, OrbitCamera.home.orbit(0.1, 0))),
        isTrue,
      );
    });

    test('dipinge anello, filo e puntini senza errori, anche fuori vista', () {
      final clock = ValueNotifier<double>(0.3);
      addTearDown(clock.dispose);
      final recorder = PictureRecorder();
      OfficeLivePainter(
        camera: OrbitCamera.home,
        marks: [
          liveMarkOf(
            station('a', const Vec3(-2.5, 0.9, 2.5)),
            PresenceKind.working,
          )!,
          liveMarkOf(
            station('b', const Vec3(2.5, 0.9, 2.5)),
            PresenceKind.needsYou,
          )!,
          // Dietro la camera: non si proietta, non si disegna.
          liveMarkOf(
            station('c', const Vec3(0, 0.9, 40)),
            PresenceKind.working,
          )!,
        ],
        clock: clock,
      ).paint(Canvas(recorder), const Size(800, 600));
      recorder.endRecording().dispose();
    });
  });

  group('l\'orologio', () {
    final working = [
      liveMarkOf(station('s', const Vec3(0, 0.9, 2.5)), PresenceKind.working)!,
    ];

    Widget layer({
      List<LiveMark> marks = const [],
      bool animate = true,
      int liveFps = 30,
      bool disableAnimations = false,
      bool tickerMode = true,
    }) => MediaQuery(
      data: MediaQueryData(
        size: const Size(800, 600),
        disableAnimations: disableAnimations,
      ),
      child: TickerMode(
        enabled: tickerMode,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: OfficeLiveLayer(
            camera: ValueNotifier(OrbitCamera.home),
            marks: marks,
            animate: animate,
            liveFps: liveFps,
          ),
        ),
      ),
    );

    Future<int> framesOf(WidgetTester tester, Widget w) async {
      await tester.pumpWidget(w);
      await tester.pump();
      return paintsDuring(() async {
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      });
    }

    testWidgets('a riposo non gira e non si ridisegna niente', (tester) async {
      expect(await framesOf(tester, layer()), 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('mentre qualcuno lavora gira, a circa 30 fotogrammi al '
        'secondo', (tester) async {
      final paints = await framesOf(tester, layer(marks: working));
      // Dieci passi da 50 ms: uno per passo, mai due (≤ 30 fps).
      expect(paints, inInclusiveRange(8, 10));
      // Gira ancora: fra 33 ms chiede il fotogramma dopo.
      await tester.binding.delayed(kLiveFrame);
      expect(tester.binding.hasScheduledFrame, isTrue);

      // Finito il lavoro, si ferma.
      expect(await framesOf(tester, layer()), 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('a 60 Hz chiede circa 30 fotogrammi al secondo, non uno '
        'per vsync', (tester) async {
      await tester.pumpWidget(layer(marks: working));
      await tester.pump();
      var asked = 0;
      final paints = await paintsDuring(() async {
        // Un secondo di vsync: si disegna solo se qualcuno ha chiesto.
        for (var i = 0; i < 60; i++) {
          await tester.binding.delayed(const Duration(microseconds: 16667));
          if (tester.binding.hasScheduledFrame) {
            asked++;
            await tester.pump();
          }
        }
      });
      // Un Ticker acceso ne chiedeva uno a ogni vsync (60), anche saltando
      // il disegno: tutta la pipeline dell'app a 60-144 Hz.
      expect(asked, inInclusiveRange(28, 32));
      expect(paints, inInclusiveRange(28, 32));
    });

    testWidgets('fermo col risparmio energetico: i segni restano, fermi', (
      tester,
    ) async {
      expect(await framesOf(tester, layer(marks: working, animate: false)), 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(find.byType(CustomPaint), findsOneWidget);
    });

    testWidgets('«Bilanciata»: circa 15 fotogrammi al secondo', (tester) async {
      await tester.pumpWidget(layer(marks: working, liveFps: 15));
      await tester.pump();
      var asked = 0;
      final paints = await paintsDuring(() async {
        for (var i = 0; i < 60; i++) {
          await tester.binding.delayed(const Duration(microseconds: 16667));
          if (tester.binding.hasScheduledFrame) {
            asked++;
            await tester.pump();
          }
        }
      });
      expect(asked, inInclusiveRange(13, 16));
      expect(paints, inInclusiveRange(13, 16));
    });

    testWidgets('«Essenziale» (0 al secondo): i segni restano, fermi nello '
        'stato finale', (tester) async {
      await tester.pumpWidget(layer(marks: working));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final painter =
          tester.widget<CustomPaint>(find.byType(CustomPaint)).painter!
              as OfficeLivePainter;
      expect(painter.clock.value, greaterThan(0));
      await tester.pumpWidget(layer(marks: working, liveFps: 0));
      await tester.pump();
      expect(painter.clock.value, 0, reason: 'lo stato finale definito');
      expect(await framesOf(tester, layer(marks: working, liveFps: 0)), 0);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(find.byType(CustomPaint), findsOneWidget);
    });

    testWidgets('fermo con le animazioni tolte dal sistema', (tester) async {
      expect(
        await framesOf(tester, layer(marks: working, disableAnimations: true)),
        0,
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('fermo quando la rotta non si vede (TickerMode)', (
      tester,
    ) async {
      expect(
        await framesOf(tester, layer(marks: working, tickerMode: false)),
        0,
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('riparte quando torna il lavoro', (tester) async {
      await framesOf(tester, layer(marks: working, animate: false));
      expect(await framesOf(tester, layer(marks: working)), greaterThan(0));
    });
  });
}
