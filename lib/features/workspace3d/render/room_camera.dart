/// La geometria della stanza 3D: vettori, camera orbitale e proiezione
/// prospettica, in Dart puro.
///
/// Niente Flutter qui dentro, di proposito: è la parte che si prova coi
/// numeri (`test/features/workspace3d/room_camera_test.dart`) e che il
/// renderer su Canvas di oggi e un eventuale motore 3D di domani leggono
/// allo stesso modo. Unità in metri; y in alto, z verso chi guarda.
library;

import 'dart:math' as math;

import '../math/vec3.dart';

export '../math/vec3.dart';

/// Un punto visto dalla camera: [right] e [up] sul piano dell'immagine,
/// [depth] la distanza lungo lo sguardo (positiva davanti).
typedef ViewPoint = ({double right, double up, double depth});

/// Un punto sullo schermo, in pixel logici dall'angolo in alto a sinistra,
/// con la profondità che serve a scalare ciò che ci sta sopra.
typedef ScreenPoint = ({double x, double y, double depth});

/// Un raggio: parte da [origin] e va verso [dir] (lunghezza 1).
typedef Ray = ({Vec3 origin, Vec3 dir});

/// La camera che gira intorno al Core.
///
/// Tre numeri e basta — [yaw] (gira a destra e sinistra), [pitch] (guarda
/// dall'alto) e [distance] — sempre dentro i loro limiti: chi la muove non
/// deve poter finire sotto il pavimento o dentro il Core. Immutabile: ogni
/// gesto ne crea una nuova con [orbit] e [zoom]. Solo le viste salvate
/// ([OrbitCamera.preset], `room_views.dart`) stanno fuori dai limiti, e il
/// primo gesto le riporta dentro.
class OrbitCamera {
  /// Rotazione attorno all'asse verticale, in radianti; 0 = dal davanti.
  final double yaw;

  /// Inclinazione dall'orizzonte, in radianti; positiva = dall'alto.
  final double pitch;

  /// Distanza dal [target], in metri.
  final double distance;

  /// Il punto che la camera guarda: il Core.
  final Vec3 target;

  /// Apertura verticale dell'obiettivo, in radianti.
  final double fovY;

  static const double minYaw = -1.0;
  static const double maxYaw = 1.0;
  static const double minPitch = 0.08;
  static const double maxPitch = 0.7;
  static const double minDistance = 4.5;
  static const double maxDistance = 11;

  /// Il piano vicino: sotto questa profondità un punto non si disegna.
  static const double near = 0.1;

  /// Dove si torna con Home.
  static const home = OrbitCamera._(
    yaw: 0,
    pitch: 0.28,
    distance: 7.5,
    target: Vec3(0, 1.3, 0),
    fovY: 0.9,
  );

  const OrbitCamera._({
    required this.yaw,
    required this.pitch,
    required this.distance,
    required this.target,
    required this.fovY,
  });

  /// Una camera con i valori dati, riportati dentro i limiti.
  factory OrbitCamera({
    double yaw = 0,
    double pitch = 0.28,
    double distance = 7.5,
    Vec3 target = const Vec3(0, 1.3, 0),
    double fovY = 0.9,
  }) => OrbitCamera._(
    yaw: yaw.clamp(minYaw, maxYaw),
    pitch: pitch.clamp(minPitch, maxPitch),
    distance: distance.clamp(minDistance, maxDistance),
    target: target,
    fovY: fovY,
  );

  /// Una posa salvata, coi valori così come sono: anche fuori dai limiti
  /// dell'orbita (la vista «Dall'alto» guarda quasi in verticale, da
  /// lontano, con un obiettivo stretto). Solo le viste e i voli fra una
  /// vista e l'altra la usano; ogni gesto della persona riparte da
  /// [toOrbit].
  const OrbitCamera.preset({
    required this.yaw,
    required this.pitch,
    required this.distance,
    required this.target,
    required this.fovY,
  }) : assert(pitch < 1.46, 'mai in verticale: destra e su si perdono'),
       assert(distance <= 30, 'dentro la stanza, non nello spazio'),
       assert(fovY >= 0.3 && fovY <= 1.2, 'un obiettivo vero');

  /// Fuori dall'orbita della persona: un limite superato, o un obiettivo
  /// diverso da quello di Home (l'orbita ne ha uno solo; un volo fermato a
  /// metà fra due obiettivi ci torna al primo gesto).
  bool get beyondOrbit =>
      yaw < minYaw ||
      yaw > maxYaw ||
      pitch < minPitch ||
      pitch > maxPitch ||
      distance < minDistance ||
      distance > maxDistance ||
      fovY != home.fovY;

  /// La posa dell'orbita più vicina a questa: lo stesso yaw e lo stesso
  /// bersaglio, inclinazione e distanza riportate nei limiti, l'obiettivo
  /// di Home. Da «Dall'alto» è la più alta e la più lontana: la mezza
  /// altezza visibile passa da ~5,1 a ~5,3 m, niente salto di zoom.
  OrbitCamera toOrbit() => OrbitCamera(
    yaw: yaw,
    pitch: pitch,
    distance: distance,
    target: target,
    fovY: home.fovY,
  );

  /// Gira di [dYaw] e alza lo sguardo di [dPitch], dentro i limiti. Da una
  /// posa fuori dall'orbita parte da [toOrbit].
  OrbitCamera orbit(double dYaw, double dPitch) {
    final from = beyondOrbit ? toOrbit() : this;
    return OrbitCamera(
      yaw: from.yaw + dYaw,
      pitch: from.pitch + dPitch,
      distance: from.distance,
      target: from.target,
      fovY: from.fovY,
    );
  }

  /// Avvicina ([factor] < 1) o allontana ([factor] > 1), dentro i limiti.
  /// Da una posa fuori dall'orbita parte da [toOrbit].
  OrbitCamera zoom(double factor) {
    final from = beyondOrbit ? toOrbit() : this;
    return OrbitCamera(
      yaw: from.yaw,
      pitch: from.pitch,
      distance: from.distance * factor,
      target: from.target,
      fovY: from.fovY,
    );
  }

  /// Dove sta la camera.
  Vec3 get eye {
    final flat = distance * math.cos(pitch);
    return target +
        Vec3(
          flat * math.sin(yaw),
          distance * math.sin(pitch),
          flat * math.cos(yaw),
        );
  }

  Vec3 get _forward => (target - eye).normalized();
  Vec3 get _right => _forward.cross(const Vec3(0, 1, 0)).normalized();
  Vec3 get _up => _right.cross(_forward);

  /// [p] nello spazio della camera.
  ViewPoint toView(Vec3 p) {
    final d = p - eye;
    return (right: d.dot(_right), up: d.dot(_up), depth: d.dot(_forward));
  }

  /// Quanti pixel vale un metro a profondità 1, per uno schermo alto
  /// [height].
  double focal(double height) => (height / 2) / math.tan(fovY / 2);

  /// [v] sullo schermo [width]×[height]; null dietro il piano vicino.
  ScreenPoint? projectView(ViewPoint v, double width, double height) {
    if (v.depth < near) return null;
    final f = focal(height);
    return (
      x: width / 2 + v.right * f / v.depth,
      y: height / 2 - v.up * f / v.depth,
      depth: v.depth,
    );
  }

  /// [p] sullo schermo [width]×[height]; null dietro il piano vicino.
  ScreenPoint? project(Vec3 p, double width, double height) =>
      projectView(toView(p), width, height);

  /// Il raggio che parte dall'occhio e passa per il pixel ([x], [y]) di uno
  /// schermo [width]×[height]: l'inverso di [project].
  Ray rayAt(double x, double y, double width, double height) {
    final f = focal(height);
    final dir =
        _forward +
        _right * ((x - width / 2) / f) +
        _up * ((height / 2 - y) / f);
    return (origin: eye, dir: dir.normalized());
  }

  /// Se la faccia per [point] con normale [normal] guarda verso la camera.
  /// Una parete vista da dietro non si disegna: è così che la stanza si
  /// apre quando la camera ci gira intorno.
  bool faces(Vec3 point, Vec3 normal) => normal.dot(eye - point) > 0;

  @override
  bool operator ==(Object other) =>
      other is OrbitCamera &&
      other.yaw == yaw &&
      other.pitch == pitch &&
      other.distance == distance &&
      other.target == target &&
      other.fovY == fovY;

  @override
  int get hashCode => Object.hash(yaw, pitch, distance, target, fovY);
}

/// Taglia il poligono [points] (spazio camera) al piano vicino, alla
/// Sutherland–Hodgman: resta solo la parte davanti alla camera. Vuoto se
/// tutto il poligono è dietro.
List<ViewPoint> clipToNear(List<ViewPoint> points) {
  if (points.isEmpty) return const [];
  final out = <ViewPoint>[];
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    final aIn = a.depth >= OrbitCamera.near;
    final bIn = b.depth >= OrbitCamera.near;
    if (aIn) out.add(a);
    if (aIn != bIn) out.add(_atNear(a, b));
  }
  return out;
}

/// Taglia il segmento [a]–[b] (spazio camera) al piano vicino; null se è
/// tutto dietro.
(ViewPoint, ViewPoint)? clipSegmentToNear(ViewPoint a, ViewPoint b) {
  final aIn = a.depth >= OrbitCamera.near;
  final bIn = b.depth >= OrbitCamera.near;
  if (aIn && bIn) return (a, b);
  if (!aIn && !bIn) return null;
  final cut = _atNear(a, b);
  return aIn ? (a, cut) : (cut, b);
}

ViewPoint _atNear(ViewPoint a, ViewPoint b) {
  final t = (OrbitCamera.near - a.depth) / (b.depth - a.depth);
  return (
    right: a.right + (b.right - a.right) * t,
    up: a.up + (b.up - a.up) * t,
    depth: OrbitCamera.near,
  );
}
