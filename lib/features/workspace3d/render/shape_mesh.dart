/// Le forme semplici fatte di triangoli, in Dart puro.
///
/// Ogni triangolo porta la sua normale verso l'esterno, calcolata dalla
/// forma (non dall'ordine dei vertici): il disegno la usa per scartare le
/// facce girate e per l'ombreggiatura.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../assets/glb_reader.dart';
import '../math/vec3.dart';
import '../office/workstation_parts.dart';
import '../scene/components.dart';
import '../scene/entity.dart';
import '../scene/validator.dart' show kPlaceholderSize;
import 'room_counters.dart';
import 'room_quality.dart';

class Tri {
  final Vec3 a;
  final Vec3 b;
  final Vec3 c;

  /// Verso l'esterno, lunghezza 1.
  final Vec3 normal;

  /// Si vede da entrambi i lati (un piano).
  final bool twoSided;

  /// Il colore del file (0xAARRGGBB) per un triangolo di un modello; null
  /// per le forme, che prendono il colore dal loro `Finish`.
  final int? argb;

  /// La luce propria del triangolo (un modello che brilla da sé), in più
  /// di quella dell'oggetto: 0 = niente.
  final double glow;

  const Tri(
    this.a,
    this.b,
    this.c,
    this.normal, {
    this.twoSided = false,
    this.argb,
    this.glow = 0,
  });

  Vec3 get centroid =>
      Vec3((a.x + b.x + c.x) / 3, (a.y + b.y + c.y) / 3, (a.z + b.z + c.z) / 3);

  /// La normale della faccia piatta, girata dallo stesso lato di
  /// [normal]: decide se la faccia guarda la camera. [normal] è quella
  /// della superficie liscia e serve alla luce; vicino al contorno di una
  /// sfera le due non sono d'accordo, e scartare con la liscia lascia buchi.
  Vec3 get faceNormal {
    final f = (b - a).cross(c - a).normalized();
    return f.dot(normal) < 0 ? f * -1 : f;
  }
}

/// Cosa fa il disegno su Canvas (R1) di ogni tipo di componente. Lo switch
/// è esaustivo: un tipo nuovo non compila finché qui non si decide.
enum R1Support { drawn, placeholder, ignored }

///
/// Un `DataBinding` è disegnato: il pittore ne legge l'aspetto vivo
/// (altezza che solo restringe, bagliore, visibile o no) e la scritta è un
/// widget sopra la stanza; senza una forma non disegna niente da sé. Lo
/// stesso per una `Label3d`: la scritta è un widget proiettato sopra
/// l'oggetto, che Orca legge; da sola non fa un oggetto.
R1Support r1Support(SceneComponent c) => switch (c) {
  Placement() ||
  Shape() ||
  Finish() ||
  Workstation() ||
  Furniture() ||
  Label3d() ||
  WallPanel() ||
  DataBinding() => R1Support.drawn,
  MeshRef() => R1Support.placeholder,
  UnknownComponent() => R1Support.ignored,
};

/// La forma da disegnare per [e]: la sua, o un cubo segnaposto se ha solo
/// un componente che R1 non sa disegnare; null se non c'è niente da
/// disegnare, o se lo disegnano le sue parti (una postazione, un arredo).
Shape? drawableShapeOf(SceneEntity e) {
  if (e.get<Workstation>() != null || e.get<Furniture>() != null) return null;
  // Un pannello lo disegna il suo strato di widget, sulla parete.
  if (e.get<WallPanel>() != null) return null;
  final shape = e.get<Shape>();
  if (shape != null) return shape;
  final placeholder = e.components.values.any(
    (c) => r1Support(c) == R1Support.placeholder,
  );
  return placeholder
      ? const Shape(
          size: Vec3(kPlaceholderSize, kPlaceholderSize, kPlaceholderSize),
        )
      : null;
}

/// I triangoli di [shape] messi al posto di [place], in metri della stanza.
/// Spicchi e anelli vengono **solo** da [detail] (`room_quality.dart`): con
/// meno spicchi la forma resta dentro la stessa scatola.
List<Tri> shapeTris(
  Shape shape,
  Placement place, {
  RoomTierSpec detail = kFullDetail,
}) {
  assert(() {
    RoomCounters.shapeTris++;
    return true;
  }());
  final local = switch (shape.shape) {
    ShapeKind.box => _box(shape.size),
    ShapeKind.plane => _plane(shape.size),
    ShapeKind.cylinder => _cylinder(shape.size, detail.cylinder),
    ShapeKind.sphere => _sphere(shape.size, detail.sphereLon, detail.sphereLat),
    ShapeKind.torus => _torus(shape.size, detail.torusMajor, detail.torusMinor),
  };
  Vec3 move(Vec3 v) => (v * place.scale).rotateY(place.rotY) + place.pos;
  return [
    for (final t in local)
      Tri(
        move(t.a),
        move(t.b),
        move(t.c),
        t.normal.rotateY(place.rotY),
        twoSided: t.twoSided,
      ),
  ];
}

/// Una parte di una postazione e i suoi triangoli, già al loro posto.
typedef WorkstationPartTris = ({WorkstationPart part, List<Tri> tris});

/// Le parti che una testa piccola lascia: da lontano non si vedono.
const kSmallHeadDropped = {'glasses', 'headphones', 'antenna', 'antennaTip'};

/// I triangoli di ogni parte di [station] messi al posto di [place]: ogni
/// parte è una forma il cui centro (l'offset nell'ingombro) si scala e si
/// gira con la postazione, e la forma con lei. Restano tutte nella scatola
/// che il validatore vede (`aabbOf`).
///
/// [detail] dà gli spicchi; con [smallHead] (la testa sotto `headMinPx`
/// sullo schermo) la testa ha la sfera di «Essenziale» e gli accessori
/// ([kSmallHeadDropped]) non ci sono. Il corpo resta.
List<WorkstationPartTris> workstationTris(
  Workstation station,
  Placement place, {
  RoomTierSpec detail = kFullDetail,
  bool smallHead = false,
}) => [
  for (final part in workstationParts(station.body, station.desk))
    if (!smallHead || !kSmallHeadDropped.contains(part.role))
      (
        part: part,
        tris: shapeTris(
          Shape(shape: part.shape, size: part.size),
          Placement(
            pos: place.pos + (part.offset * place.scale).rotateY(place.rotY),
            rotY: place.rotY,
            scale: place.scale,
          ),
          detail: smallHead && part.role == 'head' ? kEssentialDetail : detail,
        ),
      ),
];

final _uprights = Expando<GlbModel>();

/// [model] in piedi: un personaggio esportato con l'asse z in alto (la
/// scatola è più alta in z che in y, e non più larga) si gira di un quarto
/// attorno a x; gli altri restano come sono.
GlbModel _upright(GlbModel model) {
  final size = model.size;
  if (!(size.z > 1.25 * size.y && size.z >= size.x)) return model;
  return _uprights[model] ??= GlbModel(
    parts: [
      for (final p in model.parts)
        MeshPart(
          positions: Float32List.fromList([
            for (var i = 0; i + 2 < p.positions.length; i += 3) ...[
              p.positions[i],
              p.positions[i + 2],
              -p.positions[i + 1],
            ],
          ]),
          indices: p.indices,
          argb: p.argb,
          doubleSided: p.doubleSided,
          colors: p.colors,
          emissive: p.emissive,
        ),
    ],
    min: Vec3(model.min.x, model.min.z, -model.max.y),
    max: Vec3(model.max.x, model.max.z, -model.min.y),
  );
}

/// I triangoli dell'avatar [source] di una postazione messa in [place]: in
/// piedi dietro la scrivania, coi piedi a terra, grande quanto entra in
/// [kAvatarBox] (per la statura [stature] del corpo), senza deformarsi.
List<Tri> avatarTris(GlbModel source, Placement place, double stature) {
  final model = _upright(source);
  final size = model.size;
  if (size.x <= 0 || size.y <= 0 || size.z <= 0) return const [];
  final tall = stature.isFinite ? stature.clamp(0.5, 1.0).toDouble() : 1.0;
  final fit = math.min(
    math.min(kAvatarBox.x / size.x, kAvatarBox.y * tall / size.y),
    kAvatarBox.z / size.z,
  );
  final centre = kAvatarFeet + Vec3(0, size.y * fit / 2, 0);
  return meshTris(
    model,
    Placement(
      pos: place.pos + (centre * place.scale).rotateY(place.rotY),
      rotY: place.rotY,
      scale: fit * place.scale,
    ),
  );
}

/// Una parte di un arredo e i suoi triangoli, già al loro posto.
typedef FurniturePartTris = ({FurniturePart part, List<Tri> tris});

/// I triangoli di ogni parte di [furniture] messi al posto di [place],
/// come per una postazione: il centro di ogni parte (l'offset
/// nell'ingombro) si scala e si gira con l'arredo, e la forma con lei.
/// Restano tutte nella scatola che il validatore vede (`aabbOf`), a ogni
/// livello di [detail].
///
/// Le parti si toccano (il validatore lo vuole): dove una faccia sta
/// contro un cubo vicino non si vede, e senza z-buffer l'ordine del
/// pittore la disegnerebbe sopra il cubo accanto (un cuneo scuro nella
/// sua cima). Così una faccia di un cubo perde la parte coperta da un
/// altro cubo, e un triangolo di un'altra forma che sta tutto dentro un
/// cubo vicino non si disegna.
List<FurniturePartTris> furnitureTris(
  Furniture furniture,
  Placement place, {
  RoomTierSpec detail = kFullDetail,
}) {
  // Le scatole dei cubi, nello spazio dell'arredo (prima di scala e
  // rotazione: le parti girano tutte insieme, restano allineate).
  final boxes = <int, ({Vec3 min, Vec3 max})>{
    for (final (i, p) in furniture.parts.indexed)
      if (p.shape == ShapeKind.box)
        i: (min: p.offset - p.size * 0.5, max: p.offset + p.size * 0.5),
  };
  Vec3 move(Vec3 v) => (v * place.scale).rotateY(place.rotY) + place.pos;
  return [
    for (final (i, part) in furniture.parts.indexed)
      (
        part: part,
        tris: [
          for (final t in _partLocalTris(part, i, boxes, detail))
            Tri(
              move(t.a),
              move(t.b),
              move(t.c),
              t.normal.rotateY(place.rotY),
              twoSided: t.twoSided,
            ),
        ],
      ),
  ];
}

/// Quanto vicino conta come «a contatto», in metri.
const double _touch = 1e-6;

/// I triangoli della parte [i] nello spazio dell'arredo, senza quello che
/// i cubi vicini ([boxes], per indice di parte) coprono.
List<Tri> _partLocalTris(
  FurniturePart part,
  int i,
  Map<int, ({Vec3 min, Vec3 max})> boxes,
  RoomTierSpec detail,
) {
  final others = [
    for (final e in boxes.entries)
      if (e.key != i) e.value,
  ];
  if (part.shape == ShapeKind.box) {
    assert(() {
      RoomCounters.shapeTris++;
      return true;
    }());
    return _openBox(boxes[i]!, others);
  }
  final whole = shapeTris(
    Shape(shape: part.shape, size: part.size),
    Placement(pos: part.offset),
    detail: detail,
  );
  if (others.isEmpty) return whole;
  bool inside(Vec3 v, ({Vec3 min, Vec3 max}) b) =>
      v.x >= b.min.x - _touch &&
      v.x <= b.max.x + _touch &&
      v.y >= b.min.y - _touch &&
      v.y <= b.max.y + _touch &&
      v.z >= b.min.z - _touch &&
      v.z <= b.max.z + _touch;
  return [
    for (final t in whole)
      if (!others.any(
        (b) => inside(t.a, b) && inside(t.b, b) && inside(t.c, b),
      ))
        t,
  ];
}

/// Le facce del cubo [box] senza le parti che stanno contro un altro cubo
/// di [others]: ogni faccia è un rettangolo da cui si tolgono quelli dei
/// cubi appoggiati lì, e quello che resta si fa a quadrati.
List<Tri> _openBox(
  ({Vec3 min, Vec3 max}) box,
  List<({Vec3 min, Vec3 max})> others,
) {
  double at(Vec3 v, int axis) => switch (axis) {
    0 => v.x,
    1 => v.y,
    _ => v.z,
  };
  Vec3 point(int axis, double w, double a, double b) {
    final c = [0.0, 0.0, 0.0];
    c[axis] = w;
    c[(axis + 1) % 3] = a;
    c[(axis + 2) % 3] = b;
    return Vec3(c[0], c[1], c[2]);
  }

  final out = <Tri>[];
  for (var axis = 0; axis < 3; axis++) {
    final u = (axis + 1) % 3, v = (axis + 2) % 3;
    for (final sign in const [-1, 1]) {
      final w = at(sign < 0 ? box.min : box.max, axis);
      var pieces = [
        (
          u0: at(box.min, u),
          u1: at(box.max, u),
          v0: at(box.min, v),
          v1: at(box.max, v),
        ),
      ];
      for (final o in others) {
        // Appoggiato da fuori su questa faccia.
        final face = at(sign < 0 ? o.max : o.min, axis);
        if ((face - w).abs() > _touch) continue;
        final cover = (
          u0: at(o.min, u),
          u1: at(o.max, u),
          v0: at(o.min, v),
          v1: at(o.max, v),
        );
        pieces = [for (final p in pieces) ..._minus(p, cover)];
      }
      final n = point(axis, sign.toDouble(), 0, 0);
      for (final p in pieces) {
        out.addAll(
          _quad(
            point(axis, w, p.u0, p.v0),
            point(axis, w, p.u1, p.v0),
            point(axis, w, p.u1, p.v1),
            point(axis, w, p.u0, p.v1),
            n,
          ),
        );
      }
    }
  }
  return out;
}

typedef _Rect = ({double u0, double u1, double v0, double v1});

/// [r] senza [c]: fino a quattro rettangoli, mai di area zero.
List<_Rect> _minus(_Rect r, _Rect c) {
  final u0 = math.max(r.u0, c.u0), u1 = math.min(r.u1, c.u1);
  final v0 = math.max(r.v0, c.v0), v1 = math.min(r.v1, c.v1);
  if (u1 - u0 <= _touch || v1 - v0 <= _touch) return [r];
  return [
    if (u0 - r.u0 > _touch) (u0: r.u0, u1: u0, v0: r.v0, v1: r.v1),
    if (r.u1 - u1 > _touch) (u0: u1, u1: r.u1, v0: r.v0, v1: r.v1),
    if (v0 - r.v0 > _touch) (u0: u0, u1: u1, v0: r.v0, v1: v0),
    if (r.v1 - v1 > _touch) (u0: u0, u1: u1, v0: v1, v1: r.v1),
  ];
}

/// I triangoli di [model] messi al posto di [place]: il centro della sua
/// scatola sta in `place.pos`, come per le forme. Le normali vengono
/// dall'ordine dei vertici (glTF: antiorario = davanti); i triangoli senza
/// area si saltano.
List<Tri> meshTris(GlbModel model, Placement place) {
  final c = model.center;
  Vec3 move(Vec3 v) => ((v - c) * place.scale).rotateY(place.rotY) + place.pos;
  final out = <Tri>[];
  for (final part in model.parts) {
    final p = part.positions;
    Vec3 at(int i) => Vec3(p[3 * i], p[3 * i + 1], p[3 * i + 2]);
    final idx = part.indices;
    final colors = part.colors;
    for (var i = 0; i + 2 < idx.length; i += 3) {
      final a = move(at(idx[i])), b = move(at(idx[i + 1]));
      final cc = move(at(idx[i + 2]));
      final n = (b - a).cross(cc - a);
      if (n.length < 1e-12) continue;
      out.add(
        Tri(
          a,
          b,
          cc,
          n.normalized(),
          twoSided: part.doubleSided,
          // Facce piatte: il colore del triangolo è la media dei suoi tre
          // vertici.
          argb: colors == null
              ? part.argb
              : _meanArgb(
                  colors[idx[i]],
                  colors[idx[i + 1]],
                  colors[idx[i + 2]],
                ),
          glow: part.emissive,
        ),
      );
    }
  }
  return out;
}

/// La media di tre colori 0xAARRGGBB, canale per canale.
int _meanArgb(int a, int b, int c) {
  var out = 0;
  for (var shift = 0; shift < 32; shift += 8) {
    final sum = (a >> shift & 0xff) + (b >> shift & 0xff) + (c >> shift & 0xff);
    out |= ((sum / 3).round() & 0xff) << shift;
  }
  return out;
}

List<Tri> _quad(Vec3 a, Vec3 b, Vec3 c, Vec3 d, Vec3 n, {bool two = false}) => [
  Tri(a, b, c, n, twoSided: two),
  Tri(a, c, d, n, twoSided: two),
];

List<Tri> _box(Vec3 s) {
  final x = s.x / 2, y = s.y / 2, z = s.z / 2;
  Vec3 v(double i, double j, double k) => Vec3(i * x, j * y, k * z);
  return [
    ..._quad(
      v(1, -1, -1),
      v(1, 1, -1),
      v(1, 1, 1),
      v(1, -1, 1),
      const Vec3(1, 0, 0),
    ),
    ..._quad(
      v(-1, -1, 1),
      v(-1, 1, 1),
      v(-1, 1, -1),
      v(-1, -1, -1),
      const Vec3(-1, 0, 0),
    ),
    ..._quad(
      v(-1, 1, -1),
      v(-1, 1, 1),
      v(1, 1, 1),
      v(1, 1, -1),
      const Vec3(0, 1, 0),
    ),
    ..._quad(
      v(-1, -1, 1),
      v(-1, -1, -1),
      v(1, -1, -1),
      v(1, -1, 1),
      const Vec3(0, -1, 0),
    ),
    ..._quad(
      v(-1, -1, 1),
      v(1, -1, 1),
      v(1, 1, 1),
      v(-1, 1, 1),
      const Vec3(0, 0, 1),
    ),
    ..._quad(
      v(1, -1, -1),
      v(-1, -1, -1),
      v(-1, 1, -1),
      v(1, 1, -1),
      const Vec3(0, 0, -1),
    ),
  ];
}

List<Tri> _plane(Vec3 s) {
  final x = s.x / 2, z = s.z / 2;
  return _quad(
    Vec3(-x, 0, -z),
    Vec3(x, 0, -z),
    Vec3(x, 0, z),
    Vec3(-x, 0, z),
    const Vec3(0, 1, 0),
    two: true,
  );
}

List<Tri> _cylinder(Vec3 s, int n) {
  final rx = s.x / 2, rz = s.z / 2, h = s.y / 2;
  final tris = <Tri>[];
  Vec3 rim(int i, double y) {
    final a = 2 * math.pi * i / n;
    return Vec3(rx * math.cos(a), y, rz * math.sin(a));
  }

  for (var i = 0; i < n; i++) {
    final mid = 2 * math.pi * (i + 0.5) / n;
    final side = Vec3(math.cos(mid) / rx, 0, math.sin(mid) / rz).normalized();
    tris.addAll(
      _quad(rim(i, -h), rim(i + 1, -h), rim(i + 1, h), rim(i, h), side),
    );
    tris.add(Tri(Vec3(0, h, 0), rim(i, h), rim(i + 1, h), const Vec3(0, 1, 0)));
    tris.add(
      Tri(Vec3(0, -h, 0), rim(i + 1, -h), rim(i, -h), const Vec3(0, -1, 0)),
    );
  }
  return tris;
}

List<Tri> _sphere(Vec3 s, int lon, int lat) {
  final r = Vec3(s.x / 2, s.y / 2, s.z / 2);
  Vec3 at(int i, int j) {
    final theta = 2 * math.pi * i / lon;
    final phi = math.pi * j / lat - math.pi / 2;
    return Vec3(
      r.x * math.cos(phi) * math.cos(theta),
      r.y * math.sin(phi),
      r.z * math.cos(phi) * math.sin(theta),
    );
  }

  Vec3 normalAt(Vec3 p) => Vec3(
    p.x / (r.x * r.x),
    p.y / (r.y * r.y),
    p.z / (r.z * r.z),
  ).normalized();
  final tris = <Tri>[];
  for (var i = 0; i < lon; i++) {
    for (var j = 0; j < lat; j++) {
      final a = at(i, j),
          b = at(i + 1, j),
          c = at(i + 1, j + 1),
          d = at(i, j + 1);
      if (j > 0) {
        final t = Tri(a, b, c, Vec3.zero);
        tris.add(Tri(a, b, c, normalAt(t.centroid)));
      }
      if (j < lat - 1) {
        final t = Tri(a, c, d, Vec3.zero);
        tris.add(Tri(a, c, d, normalAt(t.centroid)));
      }
    }
  }
  return tris;
}

/// Un toro che sta esattamente nella scatola [s]: anello largo s.x e
/// profondo s.z (ellittico se diversi), tubo alto al massimo s.y. Così il
/// validatore, che guarda la scatola, vede quello che si disegna.
List<Tri> _torus(Vec3 s, int major, int minor) {
  final rx = s.x / 2, rz = s.z / 2;
  final tube = math.min(s.y / 2, math.min(rx, rz));
  final ringX = rx - tube, ringZ = rz - tube;
  Vec3 at(double u, double v) {
    final k = tube * math.cos(v);
    return Vec3(
      (ringX + k) * math.cos(u),
      tube * math.sin(v),
      (ringZ + k) * math.sin(u),
    );
  }

  Vec3 normal(double u, double v) {
    final radial = Vec3(math.cos(u) / rx, 0, math.sin(u) / rz).normalized();
    return (radial * math.cos(v) + Vec3(0, math.sin(v), 0)).normalized();
  }

  final tris = <Tri>[];
  for (var i = 0; i < major; i++) {
    for (var j = 0; j < minor; j++) {
      final u0 = 2 * math.pi * i / major, u1 = 2 * math.pi * (i + 1) / major;
      final v0 = 2 * math.pi * j / minor, v1 = 2 * math.pi * (j + 1) / minor;
      final a = at(u0, v0), b = at(u1, v0), c = at(u1, v1), d = at(u0, v1);
      final n = normal((u0 + u1) / 2, (v0 + v1) / 2);
      tris.add(Tri(a, b, c, n));
      tris.add(Tri(a, c, d, n));
    }
  }
  return tris;
}
