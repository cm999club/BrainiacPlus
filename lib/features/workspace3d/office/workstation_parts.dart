/// Le parti di una postazione dell'ufficio: scrivania, sedia e corpo.
///
/// La scena non ha gerarchie (un componente per tipo) e il disegno non ha
/// un buffer di profondità: una postazione è quindi un componente solo,
/// con un solo ingombro ([kWorkstationSize]) che il validatore vede, e le
/// sue parti stanno tutte dentro, con [kWorkstationMargin] di margine, e
/// si toccano senza mai compenetrarsi. Lo garantisce un test di proprietà
/// su ogni combinazione di corpo e scrivania.
///
/// Coordinate locali: il centro dell'ingombro è in (0,0,0), la y va da
/// −0,9 a +0,9; la scrivania sta verso +z, la sedia verso −z, e l'agente
/// guarda la scrivania (+z). Dart puro.
library;

import '../math/vec3.dart';
import '../scene/components.dart';
import 'body_spec.dart';

/// L'ingombro di una postazione, in metri, prima di `Placement.scale`.
const kWorkstationSize = Vec3(1.4, 1.8, 1.2);

/// Lo spazio lasciato libero fra le parti e l'ingombro.
const kWorkstationMargin = 0.02;

/// I ruoli delle parti che sono il corpo (il resto è l'arredo): il disegno
/// tinge questi con lo stato dell'agente.
const kBodyRoles = {
  'torso',
  'chest',
  'arm',
  'forearm',
  'thigh',
  'shin',
  'pedestal',
  'base',
  'column',
  'rotor',
  'neck',
  'scarf',
  'head',
  'visor',
  'glasses',
  'headphones',
  'antenna',
  'antennaTip',
};

/// I ruoli della sedia: con un avatar, che sta in piedi, non si disegna.
const kChairRoles = {'chairFoot', 'chairColumn', 'seat', 'chairBack'};

/// Dove sta un avatar nell'ingombro della postazione: i piedi a terra,
/// dietro la scrivania, entro questa scatola (larghezza, altezza,
/// profondità in metri prima di `Placement.scale`).
const kAvatarBox = Vec3(1.36, 1.6, 0.46);

/// Il centro della base dell'avatar nell'ingombro.
const kAvatarFeet = Vec3(0, -0.9 + kWorkstationMargin, -0.36);

/// Una parte: la sua forma e misura (come `Shape`), il suo centro
/// nell'ingombro, il colore (come `Finish`) e cosa è.
class WorkstationPart {
  final ShapeKind shape;
  final Vec3 size;
  final Vec3 offset;
  final HudToken token;
  final double emissive;
  final String role;

  const WorkstationPart({
    required this.shape,
    required this.size,
    required this.offset,
    required this.token,
    this.emissive = 0,
    required this.role,
  });

  @override
  bool operator ==(Object other) =>
      other is WorkstationPart &&
      other.shape == shape &&
      other.size == size &&
      other.offset == offset &&
      other.token == token &&
      other.emissive == emissive &&
      other.role == role;

  @override
  int get hashCode => Object.hash(shape, size, offset, token, emissive, role);

  @override
  String toString() => 'WorkstationPart($role, $shape, $size @ $offset)';
}

// Le quote, nell'ingombro interno (margine già tolto).
const double _floor = -0.9 + kWorkstationMargin;
const double _deskTop = _floor + 0.74;
const double _seatTop = _floor + 0.46;
const double _bodyZ = -0.25;

/// Le parti della postazione con il corpo [body] e la scrivania [desk].
/// Un corpo fuori dai limiti (letto da un file più nuovo o rovinato) si
/// disegna lo stesso: statura riportata nei limiti, i primi due accessori.
List<WorkstationPart> workstationParts(BodySpec body, DeskStyle desk) {
  final parts = <WorkstationPart>[];
  void add(
    String role,
    ShapeKind shape,
    Vec3 lo,
    Vec3 hi,
    HudToken token, [
    double emissive = 0,
  ]) {
    parts.add(
      WorkstationPart(
        shape: shape,
        size: hi - lo,
        offset: lo.lerp(hi, 0.5),
        token: token,
        emissive: emissive,
        role: role,
      ),
    );
  }

  // Un box e il suo gemello specchiato su x.
  void mirrored(
    String role,
    ShapeKind shape,
    double x0,
    double x1,
    double y0,
    double y1,
    double z0,
    double z1,
    HudToken token, [
    double emissive = 0,
  ]) {
    add(role, shape, Vec3(-x1, y0, z0), Vec3(-x0, y1, z1), token, emissive);
    add(role, shape, Vec3(x0, y0, z0), Vec3(x1, y1, z1), token, emissive);
  }

  _desk(desk, add);

  final s = body.stature.isFinite
      ? body.stature.clamp(BodySpec.minStature, BodySpec.maxStature).toDouble()
      : BodySpec.maxStature;
  final accessories = body.sortedAccessories.take(BodySpec.maxAccessories);
  final primary = body.primary, secondary = body.secondary;
  final accent = body.accent;
  const cz = _bodyZ;

  // La base del corpo e il tronco: seduti per umanoide e robot, sospesi
  // sopra un piedistallo per drone e astratto.
  final double torsoTop;
  switch (body.archetype) {
    case BodyArchetype.humanoid || BodyArchetype.robot:
      final robot = body.archetype == BodyArchetype.robot;
      _chair(add);
      // Gambe: cosce sulla seduta, stinchi davanti alla seduta.
      final th = (robot ? 0.18 : 0.16) * s;
      final td = (robot ? 0.26 : 0.24) * s;
      final front = cz + td / 2;
      mirrored(
        'shin',
        ShapeKind.box,
        0.035,
        0.125,
        _floor,
        _seatTop,
        -0.02,
        0.03,
        secondary,
      );
      mirrored(
        'thigh',
        ShapeKind.box,
        0.035,
        0.125,
        _seatTop,
        _seatTop + 0.1,
        front,
        0.03,
        secondary,
      );
      torsoTop = _seatTop + 0.42 * s;
      add(
        'torso',
        robot ? ShapeKind.box : ShapeKind.cylinder,
        Vec3(-th, _seatTop, cz - td / 2),
        Vec3(th, torsoTop, cz + td / 2),
        primary,
      );
      if (robot) {
        add(
          'chest',
          ShapeKind.box,
          Vec3(-0.08 * s, _seatTop + 0.23 * s, front),
          Vec3(0.08 * s, _seatTop + 0.33 * s, front + 0.02 * s),
          accent,
          0.5,
        );
      }
      final armShape = robot ? ShapeKind.cylinder : ShapeKind.box;
      mirrored(
        'arm',
        armShape,
        th,
        th + 0.07 * s,
        _seatTop + 0.10 * s,
        _seatTop + 0.38 * s,
        cz - 0.035 * s,
        cz + 0.035 * s,
        primary,
      );
      mirrored(
        'forearm',
        ShapeKind.box,
        th,
        th + 0.07 * s,
        _seatTop + 0.10 * s,
        _seatTop + 0.16 * s,
        cz + 0.035 * s,
        0.0,
        secondary,
      );
    case BodyArchetype.drone:
      const base = _seatTop + 0.1;
      add(
        'pedestal',
        ShapeKind.cylinder,
        const Vec3(-0.15, _floor, cz - 0.15),
        const Vec3(0.15, _floor + 0.03, cz + 0.15),
        accent,
        0.4,
      );
      torsoTop = base + 0.26 * s;
      add(
        'torso',
        ShapeKind.sphere,
        Vec3(-0.15 * s, base, cz - 0.15 * s),
        Vec3(0.15 * s, torsoTop, cz + 0.15 * s),
        primary,
      );
      mirrored(
        'rotor',
        ShapeKind.cylinder,
        0.15 * s,
        0.31 * s,
        base + 0.10 * s,
        base + 0.13 * s,
        cz - 0.08 * s,
        cz + 0.08 * s,
        secondary,
      );
    case BodyArchetype.abstract:
      const base = _seatTop + 0.1;
      add(
        'base',
        ShapeKind.cylinder,
        const Vec3(-0.18, _floor, cz - 0.18),
        const Vec3(0.18, _floor + 0.04, cz + 0.18),
        secondary,
      );
      add(
        'column',
        ShapeKind.cylinder,
        const Vec3(-0.03, _floor + 0.04, cz - 0.03),
        const Vec3(0.03, base, cz + 0.03),
        secondary,
      );
      torsoTop = base + 0.1 * s;
      add(
        'torso',
        ShapeKind.torus,
        Vec3(-0.17 * s, base, cz - 0.17 * s),
        Vec3(0.17 * s, torsoTop, cz + 0.17 * s),
        primary,
        0.3,
      );
  }

  // Collo, o la sciarpa al suo posto.
  final headBase = torsoTop + 0.06 * s;
  final neck = accessories.contains(BodyAccessory.scarf) ? 0.11 * s : 0.04 * s;
  add(
    accessories.contains(BodyAccessory.scarf) ? 'scarf' : 'neck',
    ShapeKind.cylinder,
    Vec3(-neck, torsoTop, cz - neck),
    Vec3(neck, headBase, cz + neck),
    accessories.contains(BodyAccessory.scarf) ? accent : secondary,
  );

  // La testa.
  final (hw, hh, hd) = switch (body.head) {
    BodyHead.sphere => (0.12 * s, 0.24 * s, 0.12 * s),
    BodyHead.cube => (0.11 * s, 0.22 * s, 0.11 * s),
    BodyHead.visor => (0.11 * s, 0.24 * s, 0.11 * s),
  };
  final headTop = headBase + hh;
  add(
    'head',
    body.head == BodyHead.sphere ? ShapeKind.sphere : ShapeKind.box,
    Vec3(-hw, headBase, cz - hd),
    Vec3(hw, headTop, cz + hd),
    primary,
  );
  final eye = headBase + hh * 0.58;
  var faceZ = cz + hd;
  if (body.head == BodyHead.visor) {
    add(
      'visor',
      ShapeKind.box,
      Vec3(-0.09 * s, eye - 0.03 * s, faceZ),
      Vec3(0.09 * s, eye + 0.03 * s, faceZ + 0.02 * s),
      accent,
      0.8,
    );
    faceZ += 0.02 * s;
  }

  // Gli accessori, fuori dalla testa e a contatto con lei.
  for (final a in accessories) {
    switch (a) {
      case BodyAccessory.glasses:
        add(
          'glasses',
          ShapeKind.box,
          Vec3(-0.08 * s, eye - 0.02 * s, faceZ),
          Vec3(0.08 * s, eye + 0.02 * s, faceZ + 0.02 * s),
          accent,
          0.3,
        );
      case BodyAccessory.headphones:
        final y0 = headBase + hh * 0.3;
        mirrored(
          'headphones',
          ShapeKind.sphere,
          hw,
          hw + 0.05 * s,
          y0,
          y0 + 0.1 * s,
          cz - 0.05 * s,
          cz + 0.05 * s,
          accent,
        );
      case BodyAccessory.antenna:
        final tip = headTop + 0.12 * s;
        add(
          'antenna',
          ShapeKind.cylinder,
          Vec3(-0.01 * s, headTop, cz - 0.01 * s),
          Vec3(0.01 * s, tip, cz + 0.01 * s),
          secondary,
        );
        add(
          'antennaTip',
          ShapeKind.sphere,
          Vec3(-0.025 * s, tip, cz - 0.025 * s),
          Vec3(0.025 * s, tip + 0.05 * s, cz + 0.025 * s),
          accent,
          0.7,
        );
      case BodyAccessory.scarf:
        break; // già al posto del collo
    }
  }
  return List.unmodifiable(parts);
}

typedef _Add =
    void Function(
      String role,
      ShapeKind shape,
      Vec3 lo,
      Vec3 hi,
      HudToken token, [
      double emissive,
    ]);

void _desk(DeskStyle desk, _Add add) {
  const z0 = 0.05, z1 = 0.55;
  switch (desk) {
    case DeskStyle.classic:
      add(
        'desk',
        ShapeKind.box,
        const Vec3(-0.6, _deskTop - 0.04, z0),
        const Vec3(0.6, _deskTop, z1),
        HudToken.panel,
      );
      for (final x in const [-0.58, 0.54]) {
        for (final z in const [0.07, 0.49]) {
          add(
            'deskLeg',
            ShapeKind.box,
            Vec3(x, _floor, z),
            Vec3(x + 0.04, _deskTop - 0.04, z + 0.04),
            HudToken.panel,
          );
        }
      }
      add(
        'monitorStand',
        ShapeKind.cylinder,
        const Vec3(-0.03, _deskTop, 0.39),
        const Vec3(0.03, _deskTop + 0.1, 0.45),
        HudToken.panel,
      );
      add(
        'monitor',
        ShapeKind.box,
        const Vec3(-0.25, _deskTop + 0.1, 0.405),
        const Vec3(0.25, _deskTop + 0.4, 0.435),
        HudToken.accent,
        0.6,
      );
    case DeskStyle.console:
      add(
        'desk',
        ShapeKind.box,
        const Vec3(-0.6, _floor, z0),
        const Vec3(0.6, _deskTop, z1),
        HudToken.panel,
      );
      add(
        'keyboard',
        ShapeKind.box,
        const Vec3(-0.25, _deskTop, 0.12),
        const Vec3(0.25, _deskTop + 0.02, 0.27),
        HudToken.indigo,
        0.2,
      );
      add(
        'monitor',
        ShapeKind.box,
        const Vec3(-0.5, _deskTop, 0.48),
        const Vec3(0.5, _deskTop + 0.22, 0.51),
        HudToken.accent,
        0.6,
      );
    case DeskStyle.floating:
      add(
        'desk',
        ShapeKind.box,
        const Vec3(-0.6, _deskTop - 0.04, z0),
        const Vec3(0.6, _deskTop, z1),
        HudToken.panel,
        0.15,
      );
      add(
        'emitter',
        ShapeKind.box,
        const Vec3(-0.5, _floor, 0.1),
        const Vec3(0.5, _floor + 0.02, 0.5),
        HudToken.accent,
        0.5,
      );
      add(
        'monitor',
        ShapeKind.box,
        const Vec3(-0.25, _deskTop + 0.06, 0.42),
        const Vec3(0.25, _deskTop + 0.36, 0.44),
        HudToken.accent,
        0.6,
      );
  }
}

void _chair(_Add add) {
  const cz = _bodyZ;
  add(
    'chairFoot',
    ShapeKind.cylinder,
    const Vec3(-0.2, _floor, cz - 0.2),
    const Vec3(0.2, _floor + 0.06, cz + 0.2),
    HudToken.panel,
  );
  add(
    'chairColumn',
    ShapeKind.cylinder,
    const Vec3(-0.04, _floor + 0.06, cz - 0.04),
    const Vec3(0.04, _seatTop - 0.06, cz + 0.04),
    HudToken.panel,
  );
  add(
    'seat',
    ShapeKind.box,
    const Vec3(-0.25, _seatTop - 0.06, -0.475),
    const Vec3(0.25, _seatTop, -0.025),
    HudToken.panel,
  );
  add(
    'chairBack',
    ShapeKind.box,
    const Vec3(-0.25, _seatTop, -0.525),
    const Vec3(0.25, _seatTop + 0.55, -0.475),
    HudToken.panel,
  );
}
