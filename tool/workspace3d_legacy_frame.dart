/// Il lavoro di `ScenePainter.paint` com'era prima della passata unica
/// (fino al commit d6241297), in Dart puro e congelato: il termine di
/// paragone del banco (`tool/workspace3d_bench.dart`) e del test di parità
/// (`test/features/workspace3d/render/room_frame_test.dart`).
///
/// Stessa sequenza di allora, per **un** lato del Core: per ogni triangolo
/// centroide, normale della faccia, `toView` del centroide e dei tre
/// vertici, `clipToNear`, un record, la luce; poi l'ordine per profondità e
/// `projectView`. Al posto di `Color` i canali in double (come
/// `Color.lerp`/`Color.from`) arrotondati a ARGB solo alla fine, come fa
/// `ui.Vertices`; al posto di `Offset` una coppia `(x, y)`. Le forme si
/// fanno con le stesse funzioni di `shape_mesh.dart`, in cache come allora.
///
/// Non si tocca: se il pittore cambia, questo resta com'era.
library;

import 'dart:math' as math;

import 'package:brainiac_plus/features/workspace3d/assets/glb_reader.dart';
import 'package:brainiac_plus/features/workspace3d/live/live_readings.dart';
import 'package:brainiac_plus/features/workspace3d/office/status_tint.dart';
import 'package:brainiac_plus/features/workspace3d/office/workstation_parts.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/shape_mesh.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';

/// Un colore coi canali in double, da 0 a 1, come `Color`.
typedef LegacyRgba = ({double a, double r, double g, double b});

/// Quello che il pittore di allora passava a `ui.Vertices`: tre punti e tre
/// colori uguali per triangolo, più la profondità del centroide di ogni
/// triangolo (per confrontare l'ordine).
typedef LegacyFrame = ({
  List<(double, double)> positions,
  List<int> colors,
  List<double> depths,
});

final _light = const Vec3(0.4, 1, 0.6).normalized();

LegacyRgba _rgba(int argb) => (
  a: ((argb >> 24) & 0xff) / 255,
  r: ((argb >> 16) & 0xff) / 255,
  g: ((argb >> 8) & 0xff) / 255,
  b: (argb & 0xff) / 255,
);

int _byte(double x) => (x * 255.0).round().clamp(0, 255);

int _argb(LegacyRgba c) =>
    _byte(c.a) << 24 | _byte(c.r) << 16 | _byte(c.g) << 8 | _byte(c.b);

double _lerp(double a, double b, double t) => a * (1.0 - t) + b * t;

/// `ScenePainter.shade` di allora.
LegacyRgba legacyShade(LegacyRgba base, Vec3 normal, double emissive) {
  final lambert = normal.dot(_light).clamp(0.0, 1.0);
  final k = (0.35 + 0.65 * lambert + emissive * 0.5).clamp(0.0, 1.2);
  double ch(double v) => (v * k).clamp(0.0, 1.0);
  return (a: base.a, r: ch(base.r), g: ch(base.g), b: ch(base.b));
}

/// `ScenePainter.partLook` di allora.
({LegacyRgba color, double emissive}) legacyPartLook(
  WorkstationPart part,
  StatusTint? tint,
  List<int> tokenArgb,
) {
  final base = _rgba(tokenArgb[part.token.index]);
  if (tint == null || !kBodyRoles.contains(part.role)) {
    return (color: base, emissive: part.emissive);
  }
  final t = _rgba(tokenArgb[tint.token.index]);
  final m = tint.mix;
  return (
    color: (
      a: _lerp(base.a, t.a, m).clamp(0.0, 1.0),
      r: _lerp(base.r, t.r, m).clamp(0.0, 1.0),
      g: _lerp(base.g, t.g, m).clamp(0.0, 1.0),
      b: _lerp(base.b, t.b, m).clamp(0.0, 1.0),
    ),
    emissive: part.emissive + tint.emissive,
  );
}

final _meshes = Expando<List<Tri>>('legacy.mesh');
final _stations = Expando<List<WorkstationPartTris>>('legacy.station');
final _models = Expando<(GlbModel, List<Tri>)>('legacy.model');
final _lowered = Expando<(List<Tri>, Map<int, List<Tri>>)>('legacy.lowered');

Placement _place(SceneEntity e) => e.get<Placement>() ?? const Placement();

List<Tri> _lowerTris(List<Tri> tris, double f) {
  if (tris.isEmpty || f >= 1) return tris;
  var base = double.infinity;
  for (final t in tris) {
    for (final v in [t.a, t.b, t.c]) {
      if (v.y < base) base = v.y;
    }
  }
  Vec3 squash(Vec3 v) => Vec3(v.x, base + (v.y - base) * f, v.z);
  return [
    for (final t in tris)
      Tri(
        squash(t.a),
        squash(t.b),
        squash(t.c),
        Vec3(t.normal.x * f, t.normal.y, t.normal.z * f).normalized(),
        twoSided: t.twoSided,
        argb: t.argb,
      ),
  ];
}

/// `entityDrawOf` di allora, coi canali al posto di `Color`.
({List<Tri> tris, LegacyRgba base, double emissive, bool fileColors})? _drawOf(
  SceneEntity e,
  Map<String, GlbModel> models,
  BindingLook? look,
  List<int> tokenArgb,
) {
  if (e.get<Workstation>() != null) return null;
  final level = look?.level;
  final target = level == null ? null : look!.target;
  if (target == BindingTarget.visible && level == 0) return null;
  final mesh = e.get<Shape>() == null ? e.get<MeshRef>() : null;
  final model = mesh == null ? null : models[mesh.assetId];
  final shape = model == null ? drawableShapeOf(e) : null;
  if (model == null && shape == null) return null;
  final placeholder = model == null && e.get<Shape>() == null;
  final finish = e.get<Finish>();
  final fileColors = model != null && finish == null;
  final LegacyRgba base;
  if (placeholder) {
    final soft = _rgba(tokenArgb[HudToken.violetSoft.index]);
    base = (a: 0.6, r: soft.r, g: soft.g, b: soft.b);
  } else {
    base = _rgba(tokenArgb[(finish ?? const Finish()).token.index]);
  }
  final emissive = target == BindingTarget.emissive
      ? level! / 10
      : (placeholder ? 0.0 : (finish?.emissive ?? 0.0));
  List<Tri> tris;
  if (model != null) {
    final cached = _models[e];
    if (cached != null && identical(cached.$1, model)) {
      tris = cached.$2;
    } else {
      tris = meshTris(model, _place(e));
      _models[e] = (model, tris);
    }
  } else {
    tris = _meshes[e] ??= shapeTris(shape!, _place(e));
  }
  if (target == BindingTarget.scaleY) {
    var cached = _lowered[e];
    if (cached == null || !identical(cached.$1, tris)) {
      cached = (tris, <int, List<Tri>>{});
      _lowered[e] = cached;
    }
    final all = tris;
    tris = cached.$2[level!] ??= _lowerTris(all, math.max(level, 0.5) / 10);
  }
  return (tris: tris, base: base, emissive: emissive, fileColors: fileColors);
}

/// Un lato del Core ([far]: più lontano di [coreDepth]) dipinto come
/// faceva `ScenePainter.paint`.
LegacyFrame legacyPaint({
  required OrbitCamera camera,
  required double width,
  required double height,
  required List<SceneEntity> entities,
  required bool far,
  required double coreDepth,
  required List<int> tokenArgb,
  Map<String, GlbModel> models = const {},
  Map<String, StatusTint> tints = const {},
  Map<String, BindingLook> looks = const {},
}) {
  final w = width, h = height;
  final positions = <(double, double)>[];
  final colors = <int>[];
  final depths = <double>[];
  if (w <= 0 || h <= 0 || entities.isEmpty) {
    return (positions: positions, colors: colors, depths: depths);
  }
  final eye = camera.eye;

  final faces = <(double, List<ViewPoint>, LegacyRgba)>[];
  void addFaces(
    List<Tri> tris,
    LegacyRgba base,
    double emissive, {
    bool fileColors = false,
  }) {
    for (final t in tris) {
      final centroid = t.centroid;
      final toEye = eye - centroid;
      var n = t.normal;
      if (t.faceNormal.dot(toEye) <= 0) {
        if (!t.twoSided) continue;
        n = n * -1;
      }
      final depth = camera.toView(centroid).depth;
      if ((depth > coreDepth) != far) continue;
      final view = clipToNear([
        camera.toView(t.a),
        camera.toView(t.b),
        camera.toView(t.c),
      ]);
      if (view.length < 3) continue;
      final color = fileColors && t.argb != null ? _rgba(t.argb!) : base;
      faces.add((depth, view, legacyShade(color, n, emissive)));
    }
  }

  for (final e in entities) {
    final station = e.get<Workstation>();
    if (station != null) {
      final parts = _stations[e] ??= workstationTris(station, _place(e));
      final tint = tints[e.id];
      for (final (:part, :tris) in parts) {
        final look = legacyPartLook(part, tint, tokenArgb);
        addFaces(tris, look.color, look.emissive);
      }
      continue;
    }
    final draw = _drawOf(e, models, looks[e.id], tokenArgb);
    if (draw == null) continue;
    addFaces(draw.tris, draw.base, draw.emissive, fileColors: draw.fileColors);
  }
  if (faces.isEmpty) {
    return (positions: positions, colors: colors, depths: depths);
  }
  faces.sort((a, b) => b.$1.compareTo(a.$1));

  for (final (depth, poly, color) in faces) {
    final argb = _argb(color);
    final pts = [for (final v in poly) camera.projectView(v, w, h)!];
    for (var i = 1; i + 1 < pts.length; i++) {
      for (final q in [pts[0], pts[i], pts[i + 1]]) {
        positions.add((q.x, q.y));
        colors.add(argb);
      }
      depths.add(depth);
    }
  }
  return (positions: positions, colors: colors, depths: depths);
}
