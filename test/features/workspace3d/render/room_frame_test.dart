import 'dart:typed_data';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/assets/glb_reader.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/status_tint.dart';
import 'package:brainiac_plus/features/workspace3d/office/workstation_parts.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_frame.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_quality.dart';
import 'package:brainiac_plus/features/workspace3d/render/scene_painter.dart'
    show hudTokenColor, kHudTokenArgb;
import 'package:brainiac_plus/features/workspace3d/scene/base_room.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../tool/workspace3d_bench.dart';
import '../../../../tool/workspace3d_legacy_frame.dart';

/// Un triangolo sullo schermo: tre punti in float32 (come li riceve
/// `ui.Vertices`) arrotondati a 1e-3 px, e il colore ARGB.
String _key(List<double> xy, int argb) =>
    [for (final v in xy) (v * 1000).round(), argb & 0xFFFFFFFF].join(',');

bool _offScreen(List<double> xy, double w, double h) {
  const m = 1e-3;
  final xs = [xy[0], xy[2], xy[4]], ys = [xy[1], xy[3], xy[5]];
  return xs.every((x) => x < -m) ||
      xs.every((x) => x > w + m) ||
      ys.every((y) => y < -m) ||
      ys.every((y) => y > h + m);
}

typedef _Shown = ({List<String> keys, List<double> depths});

/// I triangoli di prima, lontano poi vicino, senza quelli tutti fuori
/// dallo schermo (che non toccano un pixel).
_Shown _legacy(BenchScene scene, OrbitCamera camera) {
  final coreDepth = coreDepthOf(camera, kCorePosition);
  final keys = <String>[], depths = <double>[];
  for (final far in const [true, false]) {
    final f = legacyPaint(
      camera: camera,
      width: kBenchWidth,
      height: kBenchHeight,
      entities: scene.entities,
      far: far,
      coreDepth: coreDepth,
      tokenArgb: kBenchTokenArgb,
      models: scene.models,
    );
    for (var t = 0; t < f.depths.length; t++) {
      // In float32, come li riceve `ui.Vertices`.
      final xy = Float32List.fromList([
        for (var k = 0; k < 3; k++) ...[
          f.positions[3 * t + k].$1,
          f.positions[3 * t + k].$2,
        ],
      ]);
      if (_offScreen(xy, kBenchWidth, kBenchHeight)) continue;
      keys.add(_key(xy, f.colors[3 * t]));
      depths.add(f.depths[t]);
    }
  }
  return (keys: keys, depths: depths);
}

_Shown _frame(RoomFrame frame) {
  final keys = <String>[], depths = <double>[];
  for (var t = 0; t < frame.triangles; t++) {
    final xy = frame.positions.sublist(6 * t, 6 * t + 6);
    if (_offScreen(xy, kBenchWidth, kBenchHeight)) continue;
    keys.add(_key(xy, frame.colors[3 * t]));
    depths.add(frame.depths[t]);
  }
  return (keys: keys, depths: depths);
}

final _cameras = <String, OrbitCamera>{
  'Home': OrbitCamera.home,
  'yaw -1': OrbitCamera(yaw: -1),
  'yaw +1': OrbitCamera(yaw: 1),
  'pitch 0,08': OrbitCamera(pitch: 0.08),
  'pitch 0,7': OrbitCamera(pitch: 0.7),
  'distanza 4,5': OrbitCamera(distance: 4.5),
  'distanza 11': OrbitCamera(distance: 11),
};

SceneEntity _cube(String id, Vec3 pos, {Vec3 size = const Vec3(1, 1, 1)}) =>
    SceneEntity(
      id: id,
      components: [
        Placement(pos: pos),
        Shape(size: size),
      ],
    );

FrameInput _input(
  List<SceneEntity> entities, {
  OrbitCamera? camera,
  Map<String, StatusTint> tints = const {},
  Set<String> ghosts = const {},
}) => (
  camera: camera ?? OrbitCamera.home,
  width: kBenchWidth,
  height: kBenchHeight,
  core: kCorePosition,
  entities: entities,
  models: const {},
  tints: tints,
  looks: const {},
  tier: RoomTier.full,
  lightNav: false,
  ghosts: ghosts,
);

void main() {
  final scenes = benchScenes();

  test('i colori del banco sono quelli del tema', () {
    expect(kBenchTokenArgb, kHudTokenArgb);
    expect(kHudTokenArgb, [
      for (final t in HudToken.values) hudTokenColor(t).toARGB32(),
    ]);
  });

  group('parità col pittore di prima', () {
    for (final MapEntry(key: name, value: scene) in scenes.entries) {
      for (final MapEntry(key: label, value: camera) in _cameras.entries) {
        test('$name, $label: gli stessi triangoli nello stesso ordine', () {
          final before = _legacy(scene, camera);
          // Senza le riduzioni per distanza (testa piccola, oggetti
          // piccoli), che il pittore di prima non aveva.
          final frame = buildRoomFrame(
            benchInput(scene, camera),
            tokenArgb: kBenchTokenArgb,
            lod: false,
          );
          final after = _frame(frame);
          // Lo stesso multinsieme...
          expect(
            [...after.keys]..sort(),
            [...before.keys]..sort(),
            reason: 'triangoli diversi',
          );
          // ...nello stesso ordine, salvo fra profondità uguali.
          var i = 0;
          while (i < before.keys.length) {
            var j = i + 1;
            while (j < before.keys.length &&
                (before.depths[j] - before.depths[i]).abs() <= 1e-9) {
              j++;
            }
            expect(
              [...after.keys.sublist(i, j)]..sort(),
              [...before.keys.sublist(i, j)]..sort(),
              reason: 'ordine diverso alla posizione $i',
            );
            i = j;
          }
        });
      }
    }
  });

  group('divisione col Core', () {
    for (final MapEntry(key: label, value: camera) in _cameras.entries) {
      test('affollato, $label: lontano e vicino sono tutti, disgiunti', () {
        final frame = buildRoomFrame(
          benchInput(scenes['affollato']!, camera),
          tokenArgb: kBenchTokenArgb,
        );
        final core = coreDepthOf(camera, kCorePosition);
        final far = frame.positionsOf(CoreSide.far);
        final near = frame.positionsOf(CoreSide.near);
        expect(far.length + near.length, frame.positions.length);
        expect(far.length, frame.farTriangles * 6);
        expect(frame.colorsOf(CoreSide.far).length, frame.farTriangles * 3);
        expect(
          frame.colorsOf(CoreSide.near).length,
          (frame.triangles - frame.farTriangles) * 3,
        );
        expect(frame.farTriangles, greaterThan(0));
        expect(frame.triangles - frame.farTriangles, greaterThan(0));
        for (var t = 0; t < frame.triangles; t++) {
          if (t < frame.farTriangles) {
            expect(frame.depths[t], greaterThan(core));
          } else {
            expect(frame.depths[t], lessThanOrEqualTo(core));
          }
        }
      });
    }

    test('un oggetto accanto al Core si divide: dietro sotto, davanti '
        'sopra', () {
      final long = SceneEntity(
        id: 'trave',
        components: const [
          Placement(pos: Vec3(2.5, 0.25, 0)),
          Shape(size: Vec3(0.5, 0.5, 6)),
        ],
      );
      final frame = buildRoomFrame(_input([long]), tokenArgb: kHudTokenArgb);
      expect(frame.positionsOf(CoreSide.far), isNotEmpty);
      expect(frame.positionsOf(CoreSide.near), isNotEmpty);
    });
  });

  group('cache', () {
    test('lo stesso ingresso: la stessa fotografia', () {
      final cache = RoomFrameCache(tokenArgb: kBenchTokenArgb);
      final scene = scenes['affollato']!;
      final input = benchInput(scene, OrbitCamera.home);
      final a = cache.frameFor(input);
      expect(identical(cache.frameFor(input), a), isTrue);
      // Una lista nuova ma uguale: ancora la stessa.
      final copy = benchInput((
        entities: [...scene.entities],
        models: scene.models,
      ), OrbitCamera.home);
      expect(identical(cache.frameFor(copy), a), isTrue);
    });

    test('una tinta cambiata: fotografia nuova, il torso cambia colore', () {
      final cache = RoomFrameCache(tokenArgb: kBenchTokenArgb);
      final scene = scenes['affollato']!;
      final plain = cache.frameFor(benchInput(scene, OrbitCamera.home));
      final plainColors = Int32List.fromList(plain.colors);
      final tinted = cache.frameFor((
        camera: OrbitCamera.home,
        width: kBenchWidth,
        height: kBenchHeight,
        core: kCorePosition,
        entities: scene.entities,
        models: scene.models,
        tints: const {'postazione-0': StatusTint.failed},
        looks: const {},
        tier: RoomTier.full,
        lightNav: false,
        ghosts: const {},
      ));
      expect(identical(tinted, plain), isFalse);
      expect(tinted.triangles, plain.triangles);
      expect(tinted.colors, isNot(plainColors));
      // La fotografia di prima resta com'era.
      expect(plain.colors, plainColors);
    });

    test('la camera mossa: fotografia nuova', () {
      final cache = RoomFrameCache(tokenArgb: kBenchTokenArgb);
      final scene = scenes['affollato']!;
      final a = cache.frameFor(benchInput(scene, OrbitCamera.home));
      final b = cache.frameFor(
        benchInput(scene, OrbitCamera.home.orbit(0.1, 0)),
      );
      expect(identical(a, b), isFalse);
    });
  });

  group('cull e piano vicino', () {
    test('un cubo dietro la camera: scartato intero, zero triangoli', () {
      const cam = OrbitCamera.home;
      final behind = cam.eye + (cam.eye - cam.target).normalized() * 2;
      final frame = buildRoomFrame(
        _input([_cube('dietro', behind, size: const Vec3(0.5, 0.5, 0.5))]),
        tokenArgb: kHudTokenArgb,
      );
      expect(frame.stats.culled, 1);
      expect(frame.stats.entered, 0);
      expect(frame.triangles, 0);
    });

    test('un cubo fuori da un lato: scartato intero', () {
      final frame = buildRoomFrame(
        _input([_cube('lontano', const Vec3(40, 1, 0))]),
        tokenArgb: kHudTokenArgb,
      );
      expect(frame.stats.culled, 1);
      expect(frame.triangles, 0);
    });

    test('una lastra che passa sotto la camera si taglia al piano vicino, '
        'come prima', () {
      final camera = OrbitCamera(distance: 4.5, pitch: 0.08);
      final slab = SceneEntity(
        id: 'lastra',
        components: [
          Placement(pos: Vec3(0, 0.05, camera.eye.z - 1)),
          const Shape(size: Vec3(2, 0.1, 6)),
          const Finish(token: HudToken.danger),
        ],
      );
      final scene = (entities: [slab], models: const <String, GlbModel>{});
      final frame = buildRoomFrame(
        benchInput(scene, camera),
        tokenArgb: kBenchTokenArgb,
      );
      expect(frame.stats.clipped, greaterThan(0));
      expect(frame.positions.every((v) => v.isFinite), isTrue);
      for (var t = 0; t < frame.triangles; t++) {
        expect(frame.depths[t], isNot(isNaN));
      }
      final before = _legacy(scene, camera);
      expect([..._frame(frame).keys]..sort(), [...before.keys]..sort());
    });
  });

  test('i buffer riusati non crescono: 100 fotogrammi dell\'affollato', () {
    final buffers = FrameBuffers();
    final scene = scenes['affollato']!;
    final tour = benchTour(100);
    buildRoomFrame(
      benchInput(scene, tour.first),
      tokenArgb: kBenchTokenArgb,
      reuse: buffers,
    );
    final capacity = buffers.capacity;
    expect(capacity, greaterThan(0));
    for (final camera in tour) {
      buildRoomFrame(
        benchInput(scene, camera),
        tokenArgb: kBenchTokenArgb,
        reuse: buffers,
      );
    }
    expect(buffers.capacity, capacity);
  });

  group('colori in ARGB', () {
    int ch(int argb, int shift) => (argb >> shift) & 0xff;

    test('la luce: più chiaro verso la luce, mai oltre il pieno', () {
      const base = 0xFF6366F1;
      final up = shadeArgb(base, const Vec3(0, 1, 0), 0);
      final down = shadeArgb(base, const Vec3(0, -1, 0), 0);
      expect(ch(up, 0), greaterThan(ch(down, 0)));
      expect(ch(down, 0), (0xF1 * 0.35).round());
      final bright = shadeArgb(base, const Vec3(0, 1, 0), 1);
      expect(ch(bright, 0), lessThanOrEqualTo(255));
      expect(ch(bright, 24), 0xFF);
      expect(ch(shadeArgb(0x99A78BFA, const Vec3(0, 1, 0), 0), 24), 0x99);
    });

    const torso = WorkstationPart(
      shape: ShapeKind.box,
      size: Vec3(0.3, 0.4, 0.2),
      offset: Vec3.zero,
      token: HudToken.violet,
      role: 'torso',
    );
    const desk = WorkstationPart(
      shape: ShapeKind.box,
      size: Vec3(1, 0.05, 0.5),
      offset: Vec3.zero,
      token: HudToken.panel,
      role: 'desk',
    );

    test('senza tinta ogni parte ha il suo colore', () {
      final look = partLookArgb(torso, null, kHudTokenArgb);
      expect(look.argb, kHudTokenArgb[HudToken.violet.index]);
      expect(look.emissive, 0);
    });

    test('la tinta va sul corpo, mai sull\'arredo', () {
      final failed = partLookArgb(torso, StatusTint.failed, kHudTokenArgb);
      final violet = kHudTokenArgb[HudToken.violet.index];
      final danger = kHudTokenArgb[HudToken.danger.index];
      for (final shift in const [16, 8, 0]) {
        final want =
            (ch(violet, shift) * (1 - StatusTint.failed.mix) +
                    ch(danger, shift) * StatusTint.failed.mix)
                .round();
        expect(ch(failed.argb, shift), closeTo(want, 1));
      }
      expect(failed.emissive, StatusTint.failed.emissive);
      final still = partLookArgb(desk, StatusTint.failed, kHudTokenArgb);
      expect(still.argb, kHudTokenArgb[HudToken.panel.index]);
      expect(still.emissive, 0);
    });

    test('una postazione con la tinta: il torso cambia, la scrivania no', () {
      const agent = AgentRef(kind: AgentRefKind.generalist, projectPath: '/p');
      final station = SceneEntity(
        id: 'postazione',
        components: const [
          Placement(pos: Vec3(-2.5, 0.9, 2.5)),
          Workstation(
            agent: agent,
            body: BodySpec(archetype: BodyArchetype.robot),
          ),
        ],
      );
      final plain = buildRoomFrame(_input([station]), tokenArgb: kHudTokenArgb);
      final tinted = buildRoomFrame(
        _input([station], tints: const {'postazione': StatusTint.failed}),
        tokenArgb: kHudTokenArgb,
      );
      expect(tinted.triangles, plain.triangles);
      var changed = 0, same = 0;
      for (var i = 0; i < plain.colors.length; i++) {
        plain.colors[i] == tinted.colors[i] ? same++ : changed++;
      }
      expect(changed, greaterThan(0));
      expect(same, greaterThan(0));
    });

    test('un fantasma (l\'anteprima di un lotto) è lo stesso oggetto al '
        '45 % di opacità: stessi triangoli, stesso colore', () {
      const agent = AgentRef(kind: AgentRefKind.generalist, projectPath: '/p');
      final station = SceneEntity(
        id: 'postazione',
        components: const [
          Placement(pos: Vec3(-2.5, 0.9, 2.5)),
          Workstation(agent: agent, body: BodySpec()),
        ],
      );
      final cube = _cube('cubo', const Vec3(2.5, 0.5, 2.5));
      final plain = buildRoomFrame(
        _input([station, cube]),
        tokenArgb: kHudTokenArgb,
      );
      final ghosted = buildRoomFrame(
        _input([station, cube], ghosts: const {'postazione', 'cubo'}),
        tokenArgb: kHudTokenArgb,
      );
      expect(ghosted.triangles, plain.triangles);
      expect(ghosted.positions, plain.positions);
      for (var i = 0; i < plain.colors.length; i++) {
        final a = plain.colors[i], g = ghosted.colors[i];
        expect(g & 0xffffff, a & 0xffffff);
        expect(ch(g, 24), (ch(a, 24) * kGhostAlpha).round());
      }
      // Solo chi è fantasma: il cubo resta pieno.
      final one = buildRoomFrame(
        _input([station, cube], ghosts: const {'postazione'}),
        tokenArgb: kHudTokenArgb,
      );
      expect(one.colors.where((c) => ch(c, 24) == 0xff), isNotEmpty);
      expect(
        one.colors.where((c) => ch(c, 24) == (0xff * kGhostAlpha).round()),
        isNotEmpty,
      );
      // La cache vede i fantasmi.
      final cache = RoomFrameCache(tokenArgb: kHudTokenArgb);
      final a = cache.frameFor(_input([station, cube]));
      final b = cache.frameFor(_input([station, cube], ghosts: {'cubo'}));
      expect(identical(a, b), isFalse);
      expect(
        identical(b, cache.frameFor(_input([station, cube], ghosts: {'cubo'}))),
        isTrue,
      );
    });
  });
}
