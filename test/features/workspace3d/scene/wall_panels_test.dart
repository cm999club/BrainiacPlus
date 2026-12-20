import 'dart:math' as math;

import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/scene/base_room.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:brainiac_plus/features/workspace3d/scene/wall_panels.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const panel = WallPanel('recap');

  test('le misure: uno schermo sottile largo quanto dice il pannello', () {
    expect(panelSizeOf(panel), const Vec3(1.6, 1.6 * kPanelAspect, 0.06));
    final box = aabbOf(
      SceneEntity(
        id: 'p',
        components: [hugWall(const Placement(), panel), panel],
      ),
    )!;
    expect(box.max.x - box.min.x, closeTo(1.6, 1e-9));
    expect(box.max.z - box.min.z, closeTo(0.06, 1e-9));
    expect(box.min.z, greaterThan(-kRoomHalf));
  });

  test('la parete la dice la rotazione', () {
    expect(wallOfRot(0), Wall.back);
    expect(wallOfRot(math.pi / 2), Wall.left);
    expect(wallOfRot(-math.pi / 2), Wall.right);
    expect(wallOfRot(0.3), Wall.back);
    expect(wallOfRot(2 * math.pi + 1.4), Wall.left);
    expect(wallOfRot(double.nan), Wall.back);
    for (final w in Wall.values) {
      expect(wallOfRot(wallRot(w)), w);
    }
  });

  test('«ruota» fa il giro delle tre pareti', () {
    expect(nextWall(Wall.back, left: true), Wall.left);
    expect(nextWall(Wall.left, left: true), Wall.right);
    expect(nextWall(Wall.back, left: false), Wall.right);
    expect(nextWall(Wall.right, left: false), Wall.left);
    expect(nextWall(Wall.left, left: false), Wall.back);
  });

  test('hugWall: appoggiato al muro, dritto, dentro la stanza', () {
    final back = hugWall(const Placement(pos: Vec3(1, 2, 0.5)), panel);
    expect(back.rotY, 0);
    expect(back.pos.x, 1);
    expect(back.pos.y, 2);
    expect(back.pos.z, closeTo(-kRoomHalf + 0.03 + kPanelGap, 1e-9));

    // Troppo di lato, troppo in alto: torna dentro.
    final far = hugWall(const Placement(pos: Vec3(9, 9, 0)), panel);
    expect(far.pos.x, closeTo(kRoomHalf - 0.8 - kPanelGap, 1e-9));
    expect(far.pos.y, closeTo(kRoomHeight - 0.48 - kPanelGap, 1e-9));
    final low = hugWall(const Placement(pos: Vec3(0, -3, 0)), panel);
    expect(low.pos.y, closeTo(kPanelFloor + 0.48, 1e-9));

    // A sinistra e a destra conta z, e il pannello guarda dentro.
    final left = hugWall(
      const Placement(pos: Vec3(2, 2, -1)),
      panel,
      wall: Wall.left,
    );
    expect(left.rotY, math.pi / 2);
    expect(left.pos.x, closeTo(-kRoomHalf + 0.03 + kPanelGap, 1e-9));
    expect(left.pos.z, -1);
    final right = hugWall(left, panel, wall: Wall.right);
    expect(right.pos.x, closeTo(kRoomHalf - 0.03 - kPanelGap, 1e-9));
    expect(right.rotY, -math.pi / 2);

    // Numeri rovinati non escono rovinati.
    final safe = hugWall(
      const Placement(pos: Vec3(double.nan, double.infinity, 0)),
      panel,
    );
    expect(safe.pos.isFinite, isTrue);

    // Ogni risultato sta nella stanza per il validatore.
    for (final p in [back, far, low, left, right, safe]) {
      final box = aabbOf(SceneEntity(id: 'p', components: [p, panel]))!;
      expect(box.min.x, greaterThanOrEqualTo(-kRoomHalf));
      expect(box.max.x, lessThanOrEqualTo(kRoomHalf));
      expect(box.min.z, greaterThanOrEqualTo(-kRoomHalf));
      expect(box.max.z, lessThanOrEqualTo(kRoomHalf));
      expect(box.min.y, greaterThanOrEqualTo(0));
      expect(box.max.y, lessThanOrEqualTo(kRoomHeight));
    }
  });

  test('un pannello ingrandito resta dentro', () {
    final big = hugWall(const Placement(pos: Vec3(3, 3, 0), scale: 4), panel);
    final box = aabbOf(SceneEntity(id: 'p', components: [big, panel]))!;
    expect(box.max.x, lessThanOrEqualTo(kRoomHalf));
    expect(box.min.x, greaterThanOrEqualTo(-kRoomHalf));
  });

  test('gli angoli: la faccia guarda dentro la stanza', () {
    final back = panelCorners(hugWall(const Placement(), panel), panel);
    // In alto a sinistra, in alto a destra, in basso a destra, in basso a
    // sinistra, visti da dentro (da +z).
    expect(back[0].x, lessThan(back[1].x));
    expect(back[0].y, greaterThan(back[3].y));
    expect(back[1].y, greaterThan(back[2].y));
    expect(back.every((c) => c.z > -kRoomHalf), isTrue);
    // Sulla parete sinistra «a destra» per chi guarda è verso il fondo.
    final left = panelCorners(
      hugWall(const Placement(), panel, wall: Wall.left),
      panel,
    );
    expect(left[1].z, lessThan(left[0].z));
    expect(left.every((c) => c.x > -kRoomHalf), isTrue);
    final right = panelCorners(
      hugWall(const Placement(), panel, wall: Wall.right),
      panel,
    );
    expect(right[1].z, greaterThan(right[0].z));
  });

  test('hitWall: dove il raggio tocca la parete', () {
    final hit = hitWall(
      const Vec3(0, 1, 5),
      const Vec3(0.1, 0.1, -1),
      Wall.back,
    );
    expect(hit!.z, closeTo(-kRoomHalf, 1e-9));
    expect(hit.x, closeTo(0.9, 1e-9));
    expect(hit.y, closeTo(1.9, 1e-9));
    // Alle spalle, o parallelo: niente.
    expect(
      hitWall(const Vec3(0, 1, 5), const Vec3(0, 0, 1), Wall.back),
      isNull,
    );
    expect(
      hitWall(const Vec3(0, 1, 5), const Vec3(0, 0, -1), Wall.left),
      isNull,
    );
    expect(
      hitWall(const Vec3(0, 1, 0), const Vec3(1, 0, 0), Wall.right)!.x,
      kRoomHalf,
    );
  });

  test('wallSpot: il primo posto libero, prima sulla sua parete', () {
    final start = hugWall(const Placement(pos: Vec3(0, 2, 0)), panel);
    expect(wallSpot(start, panel, (_) => true), start);
    // Il centro è preso: mezzo metro più in là, stessa parete e altezza.
    final beside = wallSpot(start, panel, (p) => p.pos.x.abs() > 0.1)!;
    expect(wallOfRot(beside.rotY), Wall.back);
    expect(beside.pos.x, 0.5);
    expect(beside.pos.y, 2);
    // La parete di fondo è piena: si passa a un'altra.
    final other = wallSpot(
      start,
      panel,
      (p) => wallOfRot(p.rotY) != Wall.back,
    )!;
    expect(wallOfRot(other.rotY), Wall.left);
    expect(wallSpot(start, panel, (_) => false), isNull);
  });
}
