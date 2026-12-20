import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_painter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Vec3', () {
    test('somma, differenza, prodotto scalare e vettoriale', () {
      const a = Vec3(1, 2, 3);
      const b = Vec3(4, 5, 6);
      expect(a + b, const Vec3(5, 7, 9));
      expect(b - a, const Vec3(3, 3, 3));
      expect(a.dot(b), 32);
      expect(
        const Vec3(1, 0, 0).cross(const Vec3(0, 1, 0)),
        const Vec3(0, 0, 1),
      );
      expect(const Vec3(3, 4, 0).length, 5);
      expect(const Vec3(0, 0, 2).normalized(), const Vec3(0, 0, 1));
      expect(Vec3.zero.normalized(), Vec3.zero);
      expect(a.lerp(b, 0.5), const Vec3(2.5, 3.5, 4.5));
    });
  });

  group('OrbitCamera', () {
    test('resta dentro i limiti: niente sotto il pavimento, niente dentro '
        'il Core', () {
      final c = OrbitCamera(yaw: 9, pitch: -3, distance: 0.1);
      expect(c.yaw, OrbitCamera.maxYaw);
      expect(c.pitch, OrbitCamera.minPitch);
      expect(c.distance, OrbitCamera.minDistance);
      expect(c.eye.y, greaterThan(0));

      final far = OrbitCamera.home.zoom(100).orbit(-9, 9);
      expect(far.distance, OrbitCamera.maxDistance);
      expect(far.yaw, OrbitCamera.minYaw);
      expect(far.pitch, OrbitCamera.maxPitch);
    });

    test('da Home guarda la stanza dal davanti e dall\'alto', () {
      final eye = OrbitCamera.home.eye;
      expect(eye.x, closeTo(0, 1e-9));
      expect(eye.y, greaterThan(OrbitCamera.home.target.y));
      expect(eye.z, greaterThan(RoomShell.half));
    });

    test('il bersaglio cade al centro dello schermo', () {
      final s = OrbitCamera.home.project(OrbitCamera.home.target, 800, 600)!;
      expect(s.x, closeTo(400, 1e-9));
      expect(s.y, closeTo(300, 1e-9));
      expect(s.depth, closeTo(OrbitCamera.home.distance, 1e-9));
    });

    test('destra è destra e su è su', () {
      const cam = OrbitCamera.home;
      final center = cam.project(cam.target, 800, 600)!;
      final right = cam.project(cam.target + const Vec3(1, 0, 0), 800, 600)!;
      final up = cam.project(cam.target + const Vec3(0, 1, 0), 800, 600)!;
      expect(right.x, greaterThan(center.x));
      expect(up.y, lessThan(center.y));
    });

    test('più lontano, più piccolo', () {
      const cam = OrbitCamera.home;
      final near = cam.project(const Vec3(1, 1.3, 2), 800, 600)!;
      final far = cam.project(const Vec3(1, 1.3, -2), 800, 600)!;
      expect((near.x - 400).abs(), greaterThan((far.x - 400).abs()));
    });

    test('un punto dietro la camera non si proietta', () {
      const cam = OrbitCamera.home;
      final behind = cam.eye + const Vec3(0, 0, 1);
      expect(cam.project(behind, 800, 600), isNull);
    });

    test('la parete di fondo guarda la camera; la parete destra, vista da '
        'fuori a destra, no', () {
      const cam = OrbitCamera.home;
      final back = RoomShell.faces[1];
      expect(cam.faces(back.corners.first, back.normal), isTrue);

      final aside = OrbitCamera(yaw: OrbitCamera.maxYaw, distance: 11);
      expect(aside.eye.x, greaterThan(RoomShell.half));
      final right = RoomShell.faces[3];
      expect(aside.faces(right.corners.first, right.normal), isFalse);
    });
  });

  group('fuori dall\'orbita (le viste salvate)', () {
    const overhead = OrbitCamera.preset(
      yaw: 0,
      pitch: 1.40,
      distance: 20,
      target: Vec3.zero,
      fovY: 0.5,
    );

    test('preset tiene i valori così come sono, e lo sa', () {
      expect(overhead.pitch, 1.40);
      expect(overhead.distance, 20);
      expect(overhead.fovY, 0.5);
      expect(overhead.beyondOrbit, isTrue);
      expect(OrbitCamera.home.beyondOrbit, isFalse);
      expect(OrbitCamera(yaw: 0.5, pitch: 0.6).beyondOrbit, isFalse);
    });

    test('il primo gesto riparte dall\'orbita allo stesso yaw: il più alto, '
        'il più lontano, con l\'obiettivo di Home', () {
      final o = overhead.toOrbit();
      expect(o.beyondOrbit, isFalse);
      expect(o.target, overhead.target);

      final turned = overhead.orbit(0.08, 0);
      expect(turned.pitch, OrbitCamera.maxPitch);
      expect(turned.distance, OrbitCamera.maxDistance);
      expect(turned.fovY, OrbitCamera.home.fovY);
      expect(turned.yaw, closeTo(0.08, 1e-12));

      expect(overhead.zoom(0.9), overhead.toOrbit().zoom(0.9));
      expect(overhead.zoom(0.9).distance, OrbitCamera.maxDistance * 0.9);
    });

    test('dentro l\'orbita orbit e zoom fanno come sempre', () {
      expect(
        OrbitCamera.home.orbit(0.08, 0),
        OrbitCamera(yaw: 0.08, pitch: OrbitCamera.home.pitch),
      );
    });
  });

  group('taglio al piano vicino', () {
    ViewPoint p(double depth) => (right: 0, up: 0, depth: depth);

    test('un poligono tutto davanti resta com\'è', () {
      final poly = [p(1), p(2), p(3)];
      expect(clipToNear(poly), poly);
    });

    test('tutto dietro: niente', () {
      expect(clipToNear([p(-1), p(-2), p(-3)]), isEmpty);
      expect(clipToNear(const []), isEmpty);
    });

    test('a metà: i vertici dietro diventano punti sul piano', () {
      final out = clipToNear([p(-1), p(2), p(3)]);
      expect(out.every((v) => v.depth >= OrbitCamera.near), isTrue);
      expect(out.length, 4);
    });

    test('segmenti', () {
      expect(clipSegmentToNear(p(1), p(2)), (p(1), p(2)));
      expect(clipSegmentToNear(p(-1), p(-2)), isNull);
      final cut = clipSegmentToNear(p(-1), p(2))!;
      expect(cut.$1.depth, OrbitCamera.near);
      expect(cut.$2, p(2));
      final back = clipSegmentToNear(p(2), p(-1))!;
      expect(back.$1, p(2));
      expect(back.$2.depth, OrbitCamera.near);
    });
  });

  group('RoomShell', () {
    test('pavimento e tre pareti, aperta davanti', () {
      expect(RoomShell.faces, hasLength(4));
      // Nessuna parete a z = +half: da lì si entra con lo sguardo.
      for (final f in RoomShell.faces) {
        expect(f.normal.z, isNot(-1));
      }
    });

    test('griglia di un metro: 7 righe per verso su un pavimento di 8', () {
      final floor = RoomShell.faces.first;
      expect(RoomShell.gridOf(floor), hasLength(14));
    });

    test('sulle pareti di 3,2 m le righe orizzontali stanno a 1, 2 e 3 m, '
        'non divise in parti uguali', () {
      final back = RoomShell.faces[1];
      final heights = RoomShell.gridOf(
        back,
      ).where((l) => l.$1.y == l.$2.y).map((l) => l.$1.y).toList()..sort();
      expect(heights, hasLength(3));
      for (var i = 0; i < 3; i++) {
        expect(heights[i], closeTo(i + 1.0, 1e-9));
      }
    });

    test('il Core sta dentro la stanza, sospeso', () {
      expect(RoomShell.core.y, greaterThan(RoomShell.coreDiameter / 2));
      expect(
        RoomShell.core.y + RoomShell.coreDiameter / 2,
        lessThan(RoomShell.height),
      );
    });
  });
}
