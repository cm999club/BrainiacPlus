/// I pannelli alle pareti, in Dart puro: quanto è grande un pannello, dove
/// sta su una parete, e i suoi quattro angoli nello spazio.
///
/// Un pannello è uno schermo sottile largo `WallPanel.width`; su quale
/// parete sta lo dice la sua rotazione (di fondo 0, sinistra un quarto di
/// giro, destra l'altro), e [hugWall] lo tiene appoggiato lì qualunque
/// spostamento gli si chieda.
library;

import 'dart:math' as math;

import '../math/vec3.dart';
import 'base_room.dart';
import 'components.dart';

/// L'altezza di un pannello rispetto alla larghezza.
const double kPanelAspect = 0.6;

/// Lo spessore di un pannello, in metri.
const double kPanelDepth = 0.06;

/// Quanto resta fra il pannello e il muro, il pavimento, il soffitto e gli
/// spigoli.
const double kPanelGap = 0.01;

/// Il bordo basso di un pannello non scende sotto questa quota: sotto ci
/// stanno le scrivanie.
const double kPanelFloor = 0.4;

/// L'altezza a cui nasce un pannello (il suo centro).
const double kPanelHeight = 2.0;

/// Le misure di [panel]: larghezza, altezza, spessore.
Vec3 panelSizeOf(WallPanel panel) =>
    Vec3(panel.width, panel.width * kPanelAspect, kPanelDepth);

/// La rotazione di un pannello appeso a [wall]: guarda dentro la stanza.
double wallRot(Wall wall) => switch (wall) {
  Wall.back => 0,
  Wall.left => math.pi / 2,
  Wall.right => -math.pi / 2,
};

/// La parete che la rotazione [rotY] guarda: la più vicina delle tre.
Wall wallOfRot(double rotY) {
  if (!rotY.isFinite) return Wall.back;
  // Fra -π e π.
  final a = math.atan2(math.sin(rotY), math.cos(rotY));
  if (a > math.pi / 4) return Wall.left;
  if (a < -math.pi / 4) return Wall.right;
  return Wall.back;
}

/// La parete dopo [wall] girando verso sinistra (o verso destra): fondo,
/// sinistra, destra, in cerchio.
Wall nextWall(Wall wall, {required bool left}) {
  const round = [Wall.left, Wall.back, Wall.right];
  final i = round.indexOf(wall) + (left ? -1 : 1);
  return round[i % round.length];
}

/// [place] riportato sulla sua parete (quella di [wallOfRot], o [wall] se
/// data): appoggiato al muro, dritto, tutto dentro la stanza. Di [place]
/// restano la posizione lungo la parete, l'altezza e la scala, ognuna
/// stretta nei suoi limiti.
Placement hugWall(Placement place, WallPanel panel, {Wall? wall}) {
  final on = wall ?? wallOfRot(place.rotY);
  final scale = place.scale.isFinite ? place.scale.clamp(0.05, 4.0) : 1.0;
  final size = panelSizeOf(panel) * scale.toDouble();
  final reach = math.max(0.0, kRoomHalf - size.x / 2 - kPanelGap);
  final low = math.min(kPanelFloor, kRoomHeight / 2) + size.y / 2;
  final high = kRoomHeight - size.y / 2 - kPanelGap;
  double safe(double v) => v.isFinite ? v : 0;
  final along = safe(
    on == Wall.back ? place.pos.x : place.pos.z,
  ).clamp(-reach, reach).toDouble();
  final y = high < low
      ? kRoomHeight / 2
      : safe(place.pos.y).clamp(low, high).toDouble();
  final off = kRoomHalf - size.z / 2 - kPanelGap;
  return Placement(
    pos: switch (on) {
      Wall.back => Vec3(along, y, -off),
      Wall.left => Vec3(-off, y, along),
      Wall.right => Vec3(off, y, along),
    },
    rotY: wallRot(on),
    scale: scale.toDouble(),
  );
}

/// Gli angoli della faccia di [panel] messo in [place], nello spazio: in
/// alto a sinistra, in alto a destra, in basso a destra, in basso a
/// sinistra, per chi lo guarda da dentro la stanza.
List<Vec3> panelCorners(Placement place, WallPanel panel) {
  final size = panelSizeOf(panel) * place.scale;
  final hx = size.x / 2, hy = size.y / 2, front = size.z / 2;
  Vec3 at(double x, double y) =>
      Vec3(x, y, front).rotateY(place.rotY) + place.pos;
  return [at(-hx, hy), at(hx, hy), at(hx, -hy), at(-hx, -hy)];
}

/// Dove un raggio (da [origin], verso [dir]) tocca la parete [wall]; null
/// se le è parallelo o la parete gli sta dietro.
Vec3? hitWall(Vec3 origin, Vec3 dir, Wall wall) {
  final (from, speed, at) = switch (wall) {
    Wall.back => (origin.z, dir.z, -kRoomHalf),
    Wall.left => (origin.x, dir.x, -kRoomHalf),
    Wall.right => (origin.x, dir.x, kRoomHalf),
  };
  if (speed.abs() < 1e-9) return null;
  final t = (at - from) / speed;
  if (t <= 0) return null;
  return origin + dir * t;
}

/// Il primo posto a una parete dove [fits] dice di sì per [panel],
/// partendo da [start]: prima la sua parete, poi le altre (fondo, sinistra,
/// destra); su ognuna alla sua altezza e poi più in basso e più in alto,
/// allargandosi dal punto di partenza a passi di mezzo metro. Null se le
/// pareti sono piene.
Placement? wallSpot(
  Placement start,
  WallPanel panel,
  bool Function(Placement) fits,
) {
  final first = hugWall(start, panel);
  if (fits(first)) return first;
  final home = wallOfRot(first.rotY);
  final from = home == Wall.back ? first.pos.x : first.pos.z;
  for (final wall in [
    home,
    for (final w in const [Wall.back, Wall.left, Wall.right])
      if (w != home) w,
  ]) {
    for (final y in {first.pos.y, kPanelHeight, 1.3, 2.6}) {
      for (var step = 0; step <= 16; step++) {
        for (final side in step == 0 ? const [1] : const [1, -1]) {
          final along = (wall == home ? from : 0.0) + side * step * 0.5;
          if (along.abs() > kRoomHalf) continue;
          final p = hugWall(
            Placement(
              pos: wall == Wall.back ? Vec3(along, y, 0) : Vec3(0, y, along),
              scale: first.scale,
            ),
            panel,
            wall: wall,
          );
          if (fits(p)) return p;
        }
      }
    }
  }
  return null;
}
