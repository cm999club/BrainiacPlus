/// Cosa c'è sotto il dito: il raggio della camera contro le scatole degli
/// oggetti e contro il pavimento. Dart puro.
library;

import 'dart:math' as math;

import '../live/live_readings.dart';
import '../scene/components.dart';
import '../scene/entity.dart';
import '../scene/validator.dart';
import 'room_camera.dart';

/// La distanza lungo [ray] a cui entra in [box]; null se non la tocca o la
/// tocca solo dietro l'origine. Il metodo delle lastre.
double? hitAabb(Ray ray, Aabb box) {
  var tMin = 0.0;
  var tMax = double.infinity;
  final o = [ray.origin.x, ray.origin.y, ray.origin.z];
  final d = [ray.dir.x, ray.dir.y, ray.dir.z];
  final lo = [box.min.x, box.min.y, box.min.z];
  final hi = [box.max.x, box.max.y, box.max.z];
  for (var i = 0; i < 3; i++) {
    if (d[i].abs() < 1e-12) {
      if (o[i] < lo[i] || o[i] > hi[i]) return null;
      continue;
    }
    var t1 = (lo[i] - o[i]) / d[i];
    var t2 = (hi[i] - o[i]) / d[i];
    if (t1 > t2) (t1, t2) = (t2, t1);
    tMin = math.max(tMin, t1);
    tMax = math.min(tMax, t2);
    if (tMin > tMax) return null;
  }
  return tMin;
}

/// L'oggetto più vicino che [ray] tocca, fra [entities]; null se nessuno.
/// [boxOf] dà la scatola di ognuno (null = non si può toccare).
String? pickEntity(
  Ray ray,
  Iterable<SceneEntity> entities,
  Aabb? Function(SceneEntity) boxOf,
) {
  String? best;
  var bestT = double.infinity;
  for (final e in entities) {
    final box = boxOf(e);
    if (box == null) continue;
    final t = hitAabb(ray, box);
    if (t != null && t < bestT) {
      bestT = t;
      best = e.id;
    }
  }
  return best;
}

/// Dove [ray] attraversa il piano orizzontale all'altezza [y]; null se è
/// parallelo o il piano sta dietro.
Vec3? hitPlaneY(Ray ray, double y) {
  if (ray.dir.y.abs() < 1e-9) return null;
  final t = (y - ray.origin.y) / ray.dir.y;
  if (t <= 0) return null;
  return ray.origin + ray.dir * t;
}

/// La scatola di [box] come si vede adesso col suo aspetto vivo [look]
/// (`DataBinding`), la stessa regola del pittore (`entityDrawOf`): si
/// sceglie ciò che si vede, mai il vuoto.
///
/// - `visible` al livello 0: non si disegna, e non si tocca (null);
/// - `scaleY`: alta `max(livello, 0,5)/10` della sua altezza, dalla base;
/// - il resto, o un livello che non si legge: la scatola salvata.
Aabb? liveBoxOf(Aabb? box, BindingLook? look) {
  final level = look?.level;
  if (box == null || look == null || level == null) return box;
  return switch (look.target) {
    BindingTarget.visible => level == 0 ? null : box,
    BindingTarget.scaleY => Aabb(
      box.min,
      Vec3(
        box.max.x,
        box.min.y + (box.max.y - box.min.y) * math.max(level, 0.5) / 10,
        box.max.z,
      ),
    ),
    BindingTarget.emissive || BindingTarget.labelText => box,
  };
}
