/// Il banco della CPU della stanza 3D, in Dart puro (niente `dart:ui`).
///
/// Cinque scene — `vuota` (solo la stanza base), `affollato` (6
/// postazioni su un anello di 3 m + una forma per tipo, come la PNG
/// «ufficio affollato»: 6 558 triangoli), `dodici` (12 postazioni), `tetto`
/// (12 postazioni + modelli sintetici fino a 40 000 triangoli), `arredi`
/// (`affollato` + 4 arredi da 8 parti, senza `legacy`) — e un giro
/// di camera di 120 pose (yaw da −1 a 1, pitch e distanza che oscillano).
/// 30 pose di riscaldamento, poi µs per fotogramma p50/p90 per variante:
/// `legacy` (il pittore di prima, `workspace3d_legacy_frame.dart`, chiamato
/// due volte come lo schermo: lontano e vicino) e `frame` (la passata unica,
/// `buildRoomFrame`, con i buffer riusati).
///
/// Con `--tier=full|balanced|essential|all` (predefinito `full`) il
/// fotogramma si misura per livello di dettaglio (`room_quality.dart`), con
/// `--light-nav` in navigazione leggera (le forme di «Essenziale» mentre la
/// camera si muove). Il `legacy` si misura solo per `full` senza
/// navigazione leggera (`--no-legacy` lo salta).
///
/// ```
/// dart compile exe tool/workspace3d_bench.dart -o build/workspace3d_bench
/// build/workspace3d_bench [--scene=affollato] [--laps=3] [--tier=all]
///   [--light-nav] [--no-legacy]
/// ```
///
/// Una riga JSON per scena e livello:
/// `{"bench":"workspace3d_cpu","scene":…,"tier":…,"light_nav":…,"tris":…,
/// "emitted_p50":…,"legacy_us_p50":…,…,"frame_us_p50":…,"frame_us_p90":…}`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/assets/glb_reader.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_frame.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_quality.dart';
import 'package:brainiac_plus/features/workspace3d/scene/base_room.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';

import 'workspace3d_legacy_frame.dart';

/// I colori dei token di `HudTheme`, per indice di `HudToken`: il banco non
/// può leggere il tema (è Flutter). `room_frame_test.dart` controlla che
/// siano gli stessi.
const kBenchTokenArgb = <int>[
  0xFFF4634E, // accent
  0xFF6366F1, // indigo
  0xFF7C3AED, // violet
  0xFFA78BFA, // violetSoft
  0xFFF59E0B, // amber
  0xFF4ADE80, // ok
  0xFFEF4444, // danger
  0xFF2A2550, // panel
];

/// Le misure dello schermo del banco.
const kBenchWidth = 1600.0;
const kBenchHeight = 900.0;

/// Una scena del banco: gli oggetti e i modelli letti.
typedef BenchScene = ({
  List<SceneEntity> entities,
  Map<String, GlbModel> models,
});

final _core = SceneEntity(
  id: 'core',
  name: 'Core',
  components: [Placement(pos: kCorePosition)],
);

SceneEntity _station(int i, int n, double radius) {
  final a = 2 * math.pi * i / n;
  final agent = AgentRef(
    kind: AgentRefKind.project,
    projectPath: '/banco',
    agentId: 'a$i',
  );
  return SceneEntity(
    id: 'postazione-$i',
    name: 'Postazione $i',
    components: [
      Placement(
        pos: Vec3(radius * math.sin(a), 0.9, radius * math.cos(a)),
        rotY: a + math.pi,
      ),
      Workstation(agent: agent, body: const BodySpec()),
    ],
  );
}

/// Una forma per tipo, fra le postazioni.
List<SceneEntity> _shapes() => [
  for (final (i, kind) in ShapeKind.values.indexed)
    SceneEntity(
      id: 'forma-${kind.name}',
      name: kind.name,
      components: [
        Placement(
          pos: Vec3(
            1.9 * math.sin(math.pi / 6 + i * math.pi / 3),
            kind == ShapeKind.plane ? 0.01 : 0.3,
            1.9 * math.cos(math.pi / 6 + i * math.pi / 3),
          ),
        ),
        Shape(shape: kind, size: const Vec3(0.6, 0.6, 0.6)),
        Finish(token: HudToken.values[i % HudToken.values.length]),
      ],
    ),
];

/// Un toro sintetico di `major × minor × 2` triangoli, girati verso
/// l'esterno, dentro un cubo di 0,8 m.
GlbModel syntheticModel({int major = 100, int minor = 50, int argb = 0}) {
  const ring = 0.28, tube = 0.12;
  final positions = Float32List(major * minor * 3);
  Vec3 at(int i, int j) {
    final u = 2 * math.pi * i / major, v = 2 * math.pi * j / minor;
    final k = ring + tube * math.cos(v);
    return Vec3(k * math.cos(u), tube * math.sin(v), k * math.sin(u));
  }

  for (var i = 0; i < major; i++) {
    for (var j = 0; j < minor; j++) {
      final p = at(i, j);
      final o = 3 * (i * minor + j);
      positions[o] = p.x;
      positions[o + 1] = p.y;
      positions[o + 2] = p.z;
    }
  }
  Vec3 vertex(int k) =>
      Vec3(positions[3 * k], positions[3 * k + 1], positions[3 * k + 2]);
  int id(int i, int j) => (i % major) * minor + (j % minor);
  final indices = <int>[];
  void tri(int a, int b, int c) {
    final pa = vertex(a), pb = vertex(b), pc = vertex(c);
    final n = (pb - pa).cross(pc - pa);
    final mid = (pa + pb + pc) * (1 / 3);
    final out = mid - Vec3(mid.x, 0, mid.z).normalized() * ring;
    indices.addAll(n.dot(out) >= 0 ? [a, b, c] : [a, c, b]);
  }

  for (var i = 0; i < major; i++) {
    for (var j = 0; j < minor; j++) {
      final a = id(i, j), b = id(i + 1, j);
      final c = id(i + 1, j + 1), d = id(i, j + 1);
      tri(a, b, c);
      tri(a, c, d);
    }
  }
  var min = const Vec3(double.infinity, double.infinity, double.infinity);
  var max = const Vec3(
    double.negativeInfinity,
    double.negativeInfinity,
    double.negativeInfinity,
  );
  for (var k = 0; k < major * minor; k++) {
    final p = vertex(k);
    min = Vec3(
      math.min(min.x, p.x),
      math.min(min.y, p.y),
      math.min(min.z, p.z),
    );
    max = Vec3(
      math.max(max.x, p.x),
      math.max(max.y, p.y),
      math.max(max.z, p.z),
    );
  }
  return GlbModel(
    parts: [
      MeshPart(
        positions: positions,
        indices: Uint32List.fromList(indices),
        argb: argb == 0 ? 0xFF6EC1E4 : argb,
      ),
    ],
    min: min,
    max: max,
  );
}

/// Un arredo da 8 parti (cubi, colonne e sfere da 0,3 m su due file da 4),
/// girato di [rotY], in [at].
SceneEntity benchFurniture(int i, Vec3 at, double rotY) {
  const kinds = [ShapeKind.box, ShapeKind.cylinder, ShapeKind.sphere];
  return SceneEntity(
    id: 'arredo-$i',
    name: 'Arredo $i',
    components: [
      Placement(pos: at, rotY: rotY),
      Furniture(
        size: const Vec3(1.2, 0.6, 0.3),
        parts: [
          for (var k = 0; k < 8; k++)
            FurniturePart(
              shape: kinds[k % kinds.length],
              size: const Vec3(0.3, 0.3, 0.3),
              offset: Vec3(-0.45 + 0.3 * (k % 4), k < 4 ? -0.15 : 0.15, 0),
              token: HudToken.values[k % HudToken.values.length],
            ),
        ],
      ),
    ],
  );
}

/// «affollato» più 4 arredi da 8 parti negli angoli: il costo dell'arredo
/// (giro dei concorrenti, task 6). Fuori da [benchScenes], che il test di
/// parità confronta col pittore di prima (che gli arredi non li conosce).
BenchScene furnitureBenchScene() => (
  entities: [
    ...benchScenes()['affollato']!.entities,
    for (final (i, corner) in const [
      Vec3(-3.2, 0.3, -3.2),
      Vec3(3.2, 0.3, -3.2),
      Vec3(-3.2, 0.3, 3.2),
      Vec3(3.2, 0.3, 3.2),
    ].indexed)
      benchFurniture(i, corner, i * math.pi / 4),
  ],
  models: const {},
);

/// Le quattro scene del banco, per nome.
Map<String, BenchScene> benchScenes() {
  final twelve = [for (var i = 0; i < 12; i++) _station(i, 12, 3.2)];
  final models = <String, GlbModel>{};
  final modelEntities = <SceneEntity>[];
  for (final (i, corner) in const [
    Vec3(-3.3, 0.5, -3.3),
    Vec3(3.3, 0.5, -3.3),
    Vec3(-3.3, 0.5, 3.3),
    Vec3(3.3, 0.5, 3.3),
  ].indexed) {
    final sha = '$i' * 64;
    models[sha] = syntheticModel(argb: kBenchTokenArgb[i]);
    modelEntities.add(
      SceneEntity(
        id: 'modello-$i',
        name: 'Modello $i',
        components: [
          Placement(pos: corner, rotY: i * 0.4),
          MeshRef(sha),
        ],
      ),
    );
  }
  return {
    'vuota': (entities: [_core], models: const {}),
    'affollato': (
      entities: [
        _core,
        for (var i = 0; i < 6; i++) _station(i, 6, 3),
        ..._shapes(),
      ],
      models: const {},
    ),
    'dodici': (entities: [_core, ...twelve], models: const {}),
    'tetto': (entities: [_core, ...twelve, ...modelEntities], models: models),
  };
}

/// Il giro di camera: [poses] pose, yaw da −1 a 1, pitch e distanza che
/// oscillano dentro i loro limiti.
List<OrbitCamera> benchTour([int poses = 120]) => [
  for (var i = 0; i < poses; i++)
    OrbitCamera(
      yaw: -1 + 2 * i / (poses - 1),
      pitch:
          OrbitCamera.minPitch +
          (OrbitCamera.maxPitch - OrbitCamera.minPitch) *
              (0.5 + 0.5 * math.sin(4 * math.pi * i / poses)),
      distance:
          OrbitCamera.minDistance +
          (OrbitCamera.maxDistance - OrbitCamera.minDistance) *
              (0.5 + 0.5 * math.cos(6 * math.pi * i / poses)),
    ),
];

FrameInput benchInput(
  BenchScene scene,
  OrbitCamera camera, {
  RoomTier tier = RoomTier.full,
  bool lightNav = false,
}) => (
  camera: camera,
  width: kBenchWidth,
  height: kBenchHeight,
  core: kCorePosition,
  entities: scene.entities,
  models: scene.models,
  tints: const {},
  looks: const {},
  tier: tier,
  lightNav: lightNav,
  ghosts: const {},
);

/// I due pittori di prima, lontano e vicino; restituisce i triangoli.
int legacyBoth(BenchScene scene, OrbitCamera camera) {
  final coreDepth = camera.toView(kCorePosition).depth;
  var n = 0;
  for (final far in const [true, false]) {
    n += legacyPaint(
      camera: camera,
      width: kBenchWidth,
      height: kBenchHeight,
      entities: scene.entities,
      far: far,
      coreDepth: coreDepth,
      tokenArgb: kBenchTokenArgb,
      models: scene.models,
    ).depths.length;
  }
  return n;
}

/// I triangoli di [scene], tutti: postazioni, forme e modelli, al livello
/// [tier] (con [smallHead], le postazioni con la testa piccola).
int sceneTriangles(
  BenchScene scene, {
  RoomTier tier = RoomTier.full,
  bool smallHead = false,
}) {
  var n = 0;
  for (final e in scene.entities) {
    final station = stationTrisOf(e, tier: tier, smallHead: smallHead);
    if (station != null) {
      for (final part in station) {
        n += part.tris.length;
      }
      continue;
    }
    if (furnitureTrisOf(e, tier: tier) case final parts?) {
      for (final part in parts) {
        n += part.tris.length;
      }
      continue;
    }
    n += entityLookOf(e, models: scene.models, tier: tier)?.tris.length ?? 0;
  }
  return n;
}

int _percentile(List<int> sorted, double p) =>
    sorted[((sorted.length - 1) * p).round()];

void main(List<String> args) {
  String? only;
  var laps = 3;
  var tiers = const [RoomTier.full];
  var lightNav = false;
  var legacyToo = true;
  for (final a in args) {
    if (a.startsWith('--scene=')) only = a.substring(8);
    if (a.startsWith('--laps=')) laps = int.parse(a.substring(7));
    if (a.startsWith('--tier=')) {
      final name = a.substring(7);
      tiers = name == 'all' ? RoomTier.values : [RoomTier.values.byName(name)];
    }
    if (a == '--light-nav') lightNav = true;
    if (a == '--no-legacy') legacyToo = false;
  }
  final tour = benchTour();
  final scenes = {...benchScenes(), 'arredi': furnitureBenchScene()};
  for (final MapEntry(key: name, value: scene) in scenes.entries) {
    if (only != null && only != name) continue;
    for (final tier in tiers) {
      // Il pittore di prima non conosce gli arredi: niente confronto.
      final withLegacy =
          legacyToo && tier == RoomTier.full && !lightNav && name != 'arredi';
      final buffers = FrameBuffers();
      FrameInput input(OrbitCamera c) =>
          benchInput(scene, c, tier: tier, lightNav: lightNav);
      // Riscaldamento: 30 pose, anche per le cache delle forme.
      for (var i = 0; i < 30; i++) {
        if (withLegacy) legacyBoth(scene, tour[i]);
        buildRoomFrame(
          input(tour[i]),
          tokenArgb: kBenchTokenArgb,
          reuse: buffers,
        );
      }
      final tris = sceneTriangles(
        scene,
        tier: lightNav ? RoomTier.essential : tier,
      );
      final legacy = <int>[], frame = <int>[], emitted = <int>[];
      final sw = Stopwatch();
      for (var lap = 0; lap < laps; lap++) {
        for (final camera in tour) {
          if (withLegacy) {
            sw
              ..reset()
              ..start();
            legacyBoth(scene, camera);
            legacy.add(sw.elapsedMicroseconds);
          }
          sw
            ..reset()
            ..start();
          final built = buildRoomFrame(
            input(camera),
            tokenArgb: kBenchTokenArgb,
            reuse: buffers,
          );
          frame.add(sw.elapsedMicroseconds);
          emitted.add(built.triangles);
        }
      }
      legacy.sort();
      frame.sort();
      emitted.sort();
      stdout.writeln(
        jsonEncode({
          'bench': 'workspace3d_cpu',
          'scene': name,
          'tier': tier.name,
          'light_nav': lightNav,
          'tris': tris,
          'emitted_p50': _percentile(emitted, 0.5),
          if (withLegacy) 'legacy_us_p50': _percentile(legacy, 0.5),
          if (withLegacy) 'legacy_us_p90': _percentile(legacy, 0.9),
          'frame_us_p50': _percentile(frame, 0.5),
          'frame_us_p90': _percentile(frame, 0.9),
        }),
      );
    }
  }
}
