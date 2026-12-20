import 'package:brainiac_plus/features/workspace3d/live/live_readings.dart';
import 'package:brainiac_plus/features/workspace3d/render/picking.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:flutter_test/flutter_test.dart';

SceneEntity cube(String id, Vec3 pos) => SceneEntity(
  id: id,
  components: [
    Placement(pos: pos),
    const Shape(),
  ],
);

void main() {
  const w = 800.0, h = 600.0;
  final cam = OrbitCamera(yaw: 0.3, pitch: 0.4);

  test('rayAt è l\'inverso di project', () {
    for (final p in const [
      Vec3(2, 0.25, 2),
      Vec3(-3, 2, -3),
      Vec3(0, 1.4, 0),
    ]) {
      final s = cam.project(p, w, h)!;
      final ray = cam.rayAt(s.x, s.y, w, h);
      final toP = (p - ray.origin).normalized();
      expect(toP.dot(ray.dir), closeTo(1, 1e-9));
      expect(ray.dir.length, closeTo(1, 1e-9));
    }
  });

  test('toccare un oggetto lo sceglie; il più vicino vince', () {
    final near = cube('vicino', const Vec3(1, 0.25, 3));
    final far = cube('lontano', const Vec3(-1, 0.25, -3));
    final s = cam.project(const Vec3(1, 0.25, 3), w, h)!;
    final ray = cam.rayAt(s.x, s.y, w, h);
    expect(pickEntity(ray, [far, near], aabbOf), 'vicino');

    // Un oggetto dietro l'altro, sulla stessa linea: vince il davanti.
    final eye = cam.eye;
    final dir = (const Vec3(1, 0.25, 3) - eye).normalized();
    final behind = cube('dietro', const Vec3(1, 0.25, 3) + dir * 2);
    expect(pickEntity(ray, [behind, near], aabbOf), 'vicino');
  });

  test('il vuoto non sceglie niente', () {
    final ray = cam.rayAt(2, 2, w, h);
    expect(pickEntity(ray, [cube('a', const Vec3(3, 0.25, 3))], aabbOf), null);
  });

  test('hitAabb: dentro la scatola vale 0, dietro null', () {
    const box = Aabb(Vec3(-1, -1, -1), Vec3(1, 1, 1));
    expect(hitAabb((origin: Vec3.zero, dir: const Vec3(1, 0, 0)), box), 0);
    expect(
      hitAabb((origin: const Vec3(3, 0, 0), dir: const Vec3(1, 0, 0)), box),
      isNull,
    );
    expect(
      hitAabb((origin: const Vec3(3, 0, 0), dir: const Vec3(-1, 0, 0)), box),
      closeTo(2, 1e-12),
    );
    // Parallelo a una faccia e fuori: null.
    expect(
      hitAabb((origin: const Vec3(0, 3, 0), dir: const Vec3(1, 0, 0)), box),
      isNull,
    );
  });

  test('hitPlaneY: il punto sul pavimento, null se parallelo o dietro', () {
    final p = hitPlaneY((
      origin: const Vec3(0, 2, 0),
      dir: const Vec3(0, -1, 1).normalized(),
    ), 0)!;
    expect(p.y, closeTo(0, 1e-12));
    expect(p.z, closeTo(2, 1e-12));
    expect(
      hitPlaneY((origin: const Vec3(0, 2, 0), dir: const Vec3(1, 0, 0)), 0),
      isNull,
    );
    expect(
      hitPlaneY((origin: const Vec3(0, 2, 0), dir: const Vec3(0, 1, 0)), 0),
      isNull,
    );
  });

  group('liveBoxOf: si sceglie ciò che si vede', () {
    const box = Aabb(Vec3(0, 0, 0), Vec3(1, 2, 1));
    BindingLook look(BindingTarget t, int? level) =>
        BindingLook(target: t, level: level, words: '');

    test('nascosto (visible a 0): niente da toccare', () {
      expect(liveBoxOf(box, look(BindingTarget.visible, 0)), isNull);
      expect(liveBoxOf(box, look(BindingTarget.visible, 1)), box);
      expect(liveBoxOf(box, look(BindingTarget.visible, null)), box);
    });

    test('abbassato (scaleY): la scatola alta quanto il disegno', () {
      final half = liveBoxOf(box, look(BindingTarget.scaleY, 5))!;
      expect(half.min, box.min);
      expect(half.max, const Vec3(1, 1, 1));
      // Livello 0: resta il filo che il pittore disegna.
      expect(liveBoxOf(box, look(BindingTarget.scaleY, 0))!.max.y, 0.1);
      expect(liveBoxOf(box, look(BindingTarget.scaleY, null)), box);
    });

    test('bagliore, scritta, nessun collegamento: la scatola salvata', () {
      expect(liveBoxOf(box, look(BindingTarget.emissive, 0)), box);
      expect(liveBoxOf(box, look(BindingTarget.labelText, 0)), box);
      expect(liveBoxOf(box, null), box);
      expect(liveBoxOf(null, look(BindingTarget.scaleY, 5)), isNull);
    });

    test('una lampada nascosta davanti non ruba il tocco a chi sta dietro', () {
      final lamp = cube('lampada', const Vec3(1, 0.25, 3));
      final eye = cam.eye;
      final dir = (const Vec3(1, 0.25, 3) - eye).normalized();
      final behind = cube('dietro', const Vec3(1, 0.25, 3) + dir * 2);
      final s = cam.project(const Vec3(1, 0.25, 3), w, h)!;
      final ray = cam.rayAt(s.x, s.y, w, h);
      final looks = {'lampada': look(BindingTarget.visible, 0)};
      expect(
        pickEntity(ray, [
          lamp,
          behind,
        ], (e) => liveBoxOf(aabbOf(e), looks[e.id])),
        'dietro',
      );
    });
  });
}
