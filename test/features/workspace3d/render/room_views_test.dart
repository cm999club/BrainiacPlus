// Task 8 del piano O2-follow: le viste salvate della stanza (Ingresso,
// Dall'alto, Core, ogni postazione) come pose pure della camera.
import 'dart:math' as math;

import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_painter.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_views.dart';
import 'package:brainiac_plus/features/workspace3d/scene/base_room.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/editing.dart';
import 'package:flutter_test/flutter_test.dart';

/// La distanza di [c] dal segmento [a]–[b].
double _segmentDistance(Vec3 a, Vec3 b, Vec3 c) {
  final d = b - a;
  final len2 = d.dot(d);
  final t = len2 == 0 ? 0.0 : ((c - a).dot(d) / len2).clamp(0.0, 1.0);
  return (a + d * t - c).length;
}

void main() {
  group('viewCamera', () {
    test('Ingresso è Home', () {
      expect(viewCamera(RoomView.entrance), OrbitCamera.home);
    });

    test('Dall\'alto: i quattro angoli del pavimento dentro lo schermo con '
        'almeno 16 px, a 1440×900 e a 1000×700; quasi dall\'alto e fuori '
        'dall\'orbita', () {
      final cam = viewCamera(RoomView.overhead);
      expect(cam.pitch, lessThan(math.pi / 2));
      expect(cam.beyondOrbit, isTrue);
      for (final (w, h) in const [(1440.0, 900.0), (1000.0, 700.0)]) {
        for (final x in const [-kRoomHalf, kRoomHalf]) {
          for (final z in const [-kRoomHalf, kRoomHalf]) {
            final at = cam.project(Vec3(x, 0, z), w, h);
            expect(at, isNotNull, reason: '($x, $z) a $w×$h');
            expect(at!.x, inInclusiveRange(16, w - 16), reason: '$x,$z $w');
            expect(at.y, inInclusiveRange(16, h - 16), reason: '$x,$z $h');
          }
        }
      }
    });

    test('Core: davanti al Core, dentro l\'orbita', () {
      final cam = viewCamera(RoomView.core);
      expect(cam.target, kCorePosition);
      expect(cam.beyondOrbit, isFalse);
      expect(cam.distance, 4.5);
      expect(cam.pitch, closeTo(0.2, 1e-9));
    });

    test('le parole delle viste', () {
      expect(roomViewWords(RoomView.entrance), 'Ingresso');
      expect(roomViewWords(RoomView.overhead), 'Dall\'alto');
      expect(roomViewWords(RoomView.core), 'Core');
    });
  });

  group('stationCamera', () {
    void check(Placement p) {
      final cam = stationCamera(p);
      final why = 'postazione a ${p.pos}';
      expect(cam.beyondOrbit, isFalse, reason: why);
      final clear = _segmentDistance(cam.eye, cam.target, kCorePosition);
      expect(
        clear > 1.3 || cam.pitch == OrbitCamera.maxPitch,
        isTrue,
        reason: '$why: a ${clear.toStringAsFixed(2)} m dal Core',
      );
      // Il Core davanti al piano vicino: lo sprite si disegna.
      expect(cam.project(RoomShell.core, 1440, 900), isNotNull, reason: why);
      expect(cam.target.y, closeTo(p.pos.y + 0.3, 1e-9), reason: why);
      expect(cam.distance, 4.5, reason: why);
    }

    test('ogni posto dell\'ufficio', () {
      for (final p in officeSeats(12)) {
        check(p);
      }
    });

    test('200 posizioni a caso nella stanza (seme fisso)', () {
      final random = math.Random(8);
      var n = 0;
      while (n < 200) {
        final x = (random.nextDouble() * 2 - 1) * 3.6;
        final z = (random.nextDouble() * 2 - 1) * 3.6;
        // Dentro il Core nessuna postazione entra (il validatore).
        if (math.sqrt(x * x + z * z) < kCoreKeepOut + 0.6) continue;
        check(Placement(pos: Vec3(x, 0.9, z)));
        n++;
      }
    });

    test('una postazione davanti di lato: guarda dal suo lato', () {
      final cam = stationCamera(const Placement(pos: Vec3(3, 0.9, 1)));
      expect(cam.yaw, greaterThan(0));
      expect(cam.pitch, closeTo(0.45, 1e-9));
    });
  });

  group('lerpCamera', () {
    final a = viewCamera(RoomView.core);
    final b = viewCamera(RoomView.overhead);

    test('agli estremi è l\'una o l\'altra', () {
      expect(lerpCamera(a, b, 0), a);
      expect(lerpCamera(a, b, 1), b);
    });

    test('a metà nessun valore esce dall\'intervallo fra le due', () {
      final m = lerpCamera(a, b, 0.5);
      void between(double v, double x, double y, String what) {
        expect(
          v,
          inInclusiveRange(math.min(x, y), math.max(x, y)),
          reason: what,
        );
      }

      between(m.yaw, a.yaw, b.yaw, 'yaw');
      between(m.pitch, a.pitch, b.pitch, 'pitch');
      between(m.distance, a.distance, b.distance, 'distance');
      between(m.fovY, a.fovY, b.fovY, 'fovY');
      between(m.target.x, a.target.x, b.target.x, 'target.x');
      between(m.target.y, a.target.y, b.target.y, 'target.y');
      between(m.target.z, a.target.z, b.target.z, 'target.z');
    });
  });

  group('coreSpriteMax', () {
    test('360 px nell\'orbita, 96 da Dall\'alto, in mezzo durante il volo', () {
      expect(coreSpriteMax(OrbitCamera.home), 360);
      expect(coreSpriteMax(viewCamera(RoomView.overhead)), 96);
      final mid = coreSpriteMax(
        lerpCamera(OrbitCamera.home, viewCamera(RoomView.overhead), 0.5),
      );
      expect(mid, greaterThan(96));
      expect(mid, lessThan(360));
    });
  });
}
