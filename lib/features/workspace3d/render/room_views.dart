/// Le viste salvate della stanza (piano
/// `docs/superpowers/plans/2026-11-13-workspace-office-o2-follow.md`,
/// task 8): Ingresso, Dall'alto, Core e ogni postazione, come pose pure
/// della camera. Dart puro: lo schermo vola fra una posa e l'altra con
/// [lerpCamera], i test le misurano coi numeri.
///
/// Scelte di Claude su delega (2026-11-13):
/// - **Ingresso è Home**: due viste quasi uguali confondono.
/// - **Dall'alto** è una sola vista, quasi ortografica (obiettivo stretto,
///   da lontano): «Isometrica» e «Pianta» della spec diventano questa.
///   Sta fuori dall'orbita; il primo gesto riparte da
///   [OrbitCamera.toOrbit] allo stesso yaw.
/// - **Postazione**: guarda la postazione dal suo lato, alzando lo
///   sguardo finché il Core non sta in mezzo (vedi [stationCamera]).
library;

import 'dart:math' as math;

import '../scene/base_room.dart' show kCorePosition;
import '../scene/components.dart' show Placement;
import 'room_camera.dart';

/// Le viste fisse della stanza; le postazioni si aggiungono a queste.
enum RoomView { entrance, overhead, core }

/// Quanto dura il volo da una vista all'altra.
const kViewFlight = Duration(milliseconds: 360);

/// «Dall'alto»: quasi in verticale, da 22 m, con un obiettivo stretto
/// (prospettiva debole). Tutto il pavimento sta nello schermo anche a
/// 1000×700. *Scelta di Claude su delega (2026-11-13):* il bersaglio sta
/// 0,9 m verso chi guarda, non al centro (il piano diceva 20 m e il
/// centro): così la stanza sale e la fila davanti non resta sotto la
/// striscia «Ufficio», che copre il fondo dello schermo.
const kOverheadCamera = OrbitCamera.preset(
  yaw: 0,
  pitch: 1.40,
  distance: 22,
  target: Vec3(0, 0, 0.9),
  fovY: 0.5,
);

/// La posa della vista [v].
OrbitCamera viewCamera(RoomView v) => switch (v) {
  RoomView.entrance => OrbitCamera.home,
  RoomView.overhead => kOverheadCamera,
  RoomView.core => OrbitCamera(
    yaw: 0,
    pitch: 0.2,
    distance: 4.5,
    target: kCorePosition,
  ),
};

/// Il nome della vista [v], com'è nel menu «Vista».
String roomViewWords(RoomView v) => switch (v) {
  RoomView.entrance => 'Ingresso',
  RoomView.overhead => 'Dall\'alto',
  RoomView.core => 'Core',
};

/// Quanto sopra il centro della postazione guarda la camera: verso il
/// piano della scrivania e l'agente, non verso le gambe.
const double _stationLift = 0.3;

/// Da quanto lontano si guarda una postazione: la distanza più corta
/// dell'orbita, così il primo gesto non salta.
const double _stationDistance = 4.5;

/// Il segmento occhio→postazione passa almeno a questa distanza dal
/// centro del Core (raggio 1,2 m), o il Core copre la postazione.
const double _coreClear = 1.3;

/// La posa che guarda la postazione in [p]: il bersaglio al centro
/// dell'ingombro alzato di 0,3 m, a 4,5 m. Lo yaw guarda dal lato dove sta
/// la postazione (`atan2(x, 6)`), poi ±0,25; l'inclinazione sale da 0,45 a
/// 0,7 a passi di 0,05. Il primo candidato col Core fuori dallo sguardo
/// vince; se nessuno, dall'alto dell'orbita (0,7) allo yaw di partenza.
/// Sempre dentro l'orbita: il primo gesto della persona non salta.
OrbitCamera stationCamera(Placement p) {
  final target = p.pos + const Vec3(0, _stationLift, 0);
  final base = math
      .atan2(p.pos.x, 6)
      .clamp(OrbitCamera.minYaw, OrbitCamera.maxYaw);
  final yaws = [
    base,
    (base + 0.25).clamp(OrbitCamera.minYaw, OrbitCamera.maxYaw),
    (base - 0.25).clamp(OrbitCamera.minYaw, OrbitCamera.maxYaw),
  ];
  for (var step = 0; step <= 5; step++) {
    final pitch = 0.45 + step * 0.05;
    for (final yaw in yaws) {
      final cam = OrbitCamera(
        yaw: yaw,
        pitch: pitch,
        distance: _stationDistance,
        target: target,
      );
      if (_clearOfCore(cam.eye, target)) return cam;
    }
  }
  return OrbitCamera(
    yaw: base,
    pitch: OrbitCamera.maxPitch,
    distance: _stationDistance,
    target: target,
  );
}

/// Il segmento [a]–[b] passa lontano dal Core.
bool _clearOfCore(Vec3 a, Vec3 b) {
  final d = b - a;
  final len2 = d.dot(d);
  final t = len2 == 0
      ? 0.0
      : ((kCorePosition - a).dot(d) / len2).clamp(0.0, 1.0);
  return (a + d * t - kCorePosition).length > _coreClear;
}

/// La posa a [t] (0…1) fra [a] e [b]: yaw, inclinazione, distanza e
/// obiettivo in linea retta, il bersaglio pure. Niente limiti a metà
/// strada: un volo verso «Dall'alto» passa fuori dall'orbita.
OrbitCamera lerpCamera(OrbitCamera a, OrbitCamera b, double t) {
  if (t <= 0) return a;
  if (t >= 1) return b;
  double mix(double x, double y) => x + (y - x) * t;
  return OrbitCamera.preset(
    yaw: mix(a.yaw, b.yaw),
    pitch: mix(a.pitch, b.pitch),
    distance: mix(a.distance, b.distance),
    target: a.target.lerp(b.target, t),
    fovY: mix(a.fovY, b.fovY),
  );
}

/// Il lato più grande dello sprite del Core nell'orbita, in pixel.
const double kCoreSpriteMax = 360;

/// Il lato più grande dello sprite del Core da «Dall'alto»: le postazioni
/// vicine non spariscono sotto.
const double kCoreSpriteOverhead = 96;

/// Fin dove può crescere lo sprite del Core visto da [c]: 360 px
/// nell'orbita, 96 da «Dall'alto», in proporzione con l'inclinazione
/// durante il volo (niente salti).
double coreSpriteMax(OrbitCamera c) {
  final span = kOverheadCamera.pitch - OrbitCamera.maxPitch;
  final over = ((c.pitch - OrbitCamera.maxPitch) / span).clamp(0.0, 1.0);
  return kCoreSpriteMax + (kCoreSpriteOverhead - kCoreSpriteMax) * over;
}
