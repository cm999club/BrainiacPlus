/// Unire forme della stanza in un arredo ([Furniture]): «Salva come
/// arredo…» della scelta multipla.
///
/// Da 2 a [kFurnitureMaxParts] forme, girate tutte allo stesso modo, che si
/// toccano (il grafo dei contatti è connesso). Le parti si scrivono nel
/// riferimento della rotazione comune: la scala di ognuna entra in misura e
/// offset, il colore viene dal suo `Finish`; l'ingombro è la scatola che le
/// contiene e il `Placement` sta al suo centro. Ogni parte resta dove era
/// la sua forma.
///
/// Dart puro.
library;

import 'dart:math' as math;

import '../math/vec3.dart';
import 'components.dart';
import 'editing.dart' show cleanName;
import 'entity.dart';
import 'validator.dart' show Aabb;

/// Due rotazioni più vicine di così (a meno di giri interi) sono la stessa.
const _sameAngle = 1e-6;

/// Due forme più vicine di così si toccano.
const _touch = 1e-6;

/// L'arredo fatto da [picked] col nome [name] (pulito, «Arredo» se vuoto),
/// o il perché no, in parole per la persona.
({SceneEntity? entity, String? why}) furnitureFrom(
  List<SceneEntity> picked, {
  required String name,
}) {
  ({SceneEntity? entity, String? why}) no(String why) =>
      (entity: null, why: why);
  if (picked.length < 2) return no('Un arredo si fa con almeno due forme.');
  for (final e in picked) {
    if (e.get<Shape>() == null ||
        e.get<Workstation>() != null ||
        e.get<Furniture>() != null ||
        e.get<MeshRef>() != null ||
        e.get<WallPanel>() != null) {
      return no('Un arredo si fa solo con forme.');
    }
  }
  if (picked.length > kFurnitureMaxParts) {
    return no(
      'Un arredo ha al massimo $kFurnitureMaxParts forme: ne hai scelte '
      '${picked.length}.',
    );
  }
  for (final e in picked) {
    final extra = e.components.values.any(
      (c) => c is! Placement && c is! Shape && c is! Finish,
    );
    if (extra) {
      return no(
        '«${e.name.isEmpty ? e.id : e.name}» ha una scritta o un valore '
        'vivo: un arredo tiene solo forma e colore.',
      );
    }
  }
  final places = [
    for (final e in picked) e.get<Placement>() ?? const Placement(),
  ];
  final rot = places.first.rotY;
  for (final p in places.skip(1)) {
    var d = (p.rotY - rot) % (2 * math.pi);
    if (d > math.pi) d -= 2 * math.pi;
    if (d.abs() > _sameAngle) {
      return no('Ruota le forme allo stesso modo prima di unirle.');
    }
  }

  // Ogni forma nel riferimento della rotazione comune, attorno al posto
  // della prima: centro e misure (la scala dentro). L'altezza resta quella
  // della stanza (la rotazione non la tocca): un arredo fatto di forme
  // appoggiate a terra resta a terra, senza arrotondamenti sotto lo zero.
  final first = places.first.pos;
  final origin = Vec3(first.x, 0, first.z);
  final centers = <Vec3>[];
  final sizes = <Vec3>[];
  for (final (i, e) in picked.indexed) {
    final p = places[i];
    final c = (p.pos - origin).rotateY(-rot);
    centers.add(Vec3(c.x, p.pos.y, c.z));
    sizes.add(e.get<Shape>()!.size * p.scale);
  }
  final boxes = [
    for (var i = 0; i < centers.length; i++)
      Aabb(centers[i] - sizes[i] * 0.5, centers[i] + sizes[i] * 0.5),
  ];
  for (var i = 0; i < boxes.length; i++) {
    for (var j = i + 1; j < boxes.length; j++) {
      if (boxes[i].overlaps(boxes[j])) {
        return no('Le forme non devono compenetrarsi.');
      }
    }
  }
  if (!_connected(boxes)) return no('Le forme devono toccarsi.');

  var min = boxes.first.min, max = boxes.first.max;
  for (final b in boxes.skip(1)) {
    min = Vec3(
      math.min(min.x, b.min.x),
      math.min(min.y, b.min.y),
      math.min(min.z, b.min.z),
    );
    max = Vec3(
      math.max(max.x, b.max.x),
      math.max(max.y, b.max.y),
      math.max(max.z, b.max.z),
    );
  }
  final mid = min.lerp(max, 0.5);
  final parts = [
    for (final (i, e) in picked.indexed)
      () {
        final finish = e.get<Finish>() ?? const Finish();
        return FurniturePart(
          shape: e.get<Shape>()!.shape,
          size: sizes[i],
          offset: centers[i] - mid,
          token: finish.token,
          emissive: finish.emissive,
        );
      }(),
  ];
  final clean = cleanName(name) ?? 'Arredo';
  return (
    entity: SceneEntity(
      id: 'arredo',
      name: clean,
      components: [
        Placement(pos: origin + mid.rotateY(rot), rotY: rot),
        Furniture(size: max - min, parts: List.unmodifiable(parts)),
      ],
    ),
    why: null,
  );
}

/// Se ogni scatola di [boxes] è legata alle altre da una catena di
/// contatti (si toccano su una faccia, uno spigolo o un punto).
bool _connected(List<Aabb> boxes) {
  bool touch(Aabb a, Aabb b) =>
      a.min.x <= b.max.x + _touch &&
      a.max.x >= b.min.x - _touch &&
      a.min.y <= b.max.y + _touch &&
      a.max.y >= b.min.y - _touch &&
      a.min.z <= b.max.z + _touch &&
      a.max.z >= b.min.z - _touch;
  final seen = {0};
  final todo = [0];
  while (todo.isNotEmpty) {
    final i = todo.removeLast();
    for (var j = 0; j < boxes.length; j++) {
      if (!seen.contains(j) && touch(boxes[i], boxes[j])) {
        seen.add(j);
        todo.add(j);
      }
    }
  }
  return seen.length == boxes.length;
}
