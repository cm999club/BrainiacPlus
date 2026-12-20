// Il componente «Arredo» (piano del giro dei concorrenti, task 6): fino a
// otto forme in un ingombro solo. Il formato (round trip, e una build
// vecchia che lo conserva come sconosciuto), il validatore (parti dentro
// l'ingombro, che si toccano soltanto), l'unione di forme della stanza
// (`furnitureFrom`) con le sue frasi di rifiuto, e un test di proprietà
// come quello delle postazioni.
import 'dart:convert';
import 'dart:math' as math;

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_frame.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_quality.dart';
import 'package:brainiac_plus/features/workspace3d/render/shape_mesh.dart';
import 'package:brainiac_plus/features/workspace3d/live/live_readings.dart';
import 'package:brainiac_plus/features/workspace3d/scene/base_room.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/furniture.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../tool/workspace3d_bench.dart' show kBenchTokenArgb;

const tiles = {'core', 'cpu'};

WorkspaceState stateOf(List<SceneEntity> entities) {
  var s = WorkspaceState.empty;
  for (final e in entities) {
    s = s.withUserOp(AddEntity(e));
  }
  return s;
}

List<SceneIssue> issuesOf(List<SceneEntity> entities) =>
    validateScene(resolve(stateOf(entities)), tileTypes: tiles);

Matcher hasIssue(String part) =>
    contains(isA<SceneIssue>().having((i) => '$i', 'testo', contains(part)));

/// Una forma della stanza.
SceneEntity shape(
  String id,
  Vec3 pos, {
  ShapeKind kind = ShapeKind.box,
  Vec3 size = const Vec3(0.5, 0.5, 0.5),
  double rotY = 0,
  double scale = 1,
  HudToken token = HudToken.indigo,
  double emissive = 0,
}) => SceneEntity(
  id: id,
  name: id,
  components: [
    Placement(pos: pos, rotY: rotY, scale: scale),
    Shape(shape: kind, size: size),
    Finish(token: token, emissive: emissive),
  ],
);

/// Un arredo fatto a mano: due cubi da 0,5 uno sopra l'altro.
SceneEntity tower({
  List<FurniturePart>? parts,
  Vec3 size = const Vec3(0.5, 1, 0.5),
}) => SceneEntity(
  id: 'arredo',
  name: 'Arredo',
  components: [
    const Placement(pos: Vec3(2.5, 0.5, 2.5)),
    Furniture(
      size: size,
      parts:
          parts ??
          const [
            FurniturePart(offset: Vec3(0, -0.25, 0)),
            FurniturePart(
              offset: Vec3(0, 0.25, 0),
              token: HudToken.amber,
              emissive: 0.4,
            ),
          ],
    ),
  ],
);

/// La scatola di [part] nell'ingombro (coordinate locali).
Aabb partBox(FurniturePart part) =>
    Aabb(part.offset - part.size * 0.5, part.offset + part.size * 0.5);

/// Da 2 a 8 forme a caso (cubi, cilindri, sfere), ognuna appoggiata a una
/// faccia di una già messa, tutte girate di [rot], appoggiate a terra
/// attorno a (−2,6; 2,6), con una scala a caso (misura e scala si
/// compensano).
List<SceneEntity> randomTouching(math.Random r, double rot) {
  final n = 2 + r.nextInt(7);
  final centers = <Vec3>[];
  final sizes = <Vec3>[];
  double side() => 0.05 + 0.1 * r.nextDouble();
  centers.add(Vec3.zero);
  sizes.add(Vec3(side(), side(), side()));
  while (centers.length < n) {
    final j = r.nextInt(centers.length);
    final size = Vec3(side(), side(), side());
    final axis = r.nextInt(3);
    final sign = r.nextBool() ? 1.0 : -1.0;
    double along(Vec3 v) => [v.x, v.y, v.z][axis];
    final reach = sign * (along(sizes[j]) + along(size)) / 2;
    // Di lato un poco spostata, ma sempre faccia contro faccia.
    double slide(double a, double b) => (r.nextDouble() - 0.5) * (a + b) / 2;
    final c = centers[j];
    final at = Vec3(
      axis == 0 ? c.x + reach : c.x + slide(sizes[j].x, size.x),
      axis == 1 ? c.y + reach : c.y + slide(sizes[j].y, size.y),
      axis == 2 ? c.z + reach : c.z + slide(sizes[j].z, size.z),
    );
    final box = Aabb(at - size * 0.5, at + size * 0.5);
    final clash = [
      for (var k = 0; k < centers.length; k++)
        Aabb(centers[k] - sizes[k] * 0.5, centers[k] + sizes[k] * 0.5),
    ].any(box.overlaps);
    if (clash) continue;
    centers.add(at);
    sizes.add(size);
  }
  // Appoggiate a terra, col centro della scatola sopra (−2,6; 2,6).
  var min = const Vec3(double.infinity, double.infinity, double.infinity);
  var max = const Vec3(
    double.negativeInfinity,
    double.negativeInfinity,
    double.negativeInfinity,
  );
  for (var k = 0; k < n; k++) {
    final lo = centers[k] - sizes[k] * 0.5, hi = centers[k] + sizes[k] * 0.5;
    min = Vec3(
      math.min(min.x, lo.x),
      math.min(min.y, lo.y),
      math.min(min.z, lo.z),
    );
    max = Vec3(
      math.max(max.x, hi.x),
      math.max(max.y, hi.y),
      math.max(max.z, hi.z),
    );
  }
  // Un millimetro sopra il pavimento: l'arrotondamento non mette una forma
  // sotto.
  final shift = Vec3(-(min.x + max.x) / 2, 0.001 - min.y, -(min.z + max.z) / 2);
  const kinds = [ShapeKind.box, ShapeKind.cylinder, ShapeKind.sphere];
  const scales = [0.5, 1.0, 2.0];
  return [
    for (var k = 0; k < n; k++)
      () {
        final scale = scales[r.nextInt(scales.length)];
        return shape(
          'forma-$k',
          const Vec3(-2.6, 0, 2.6) + (centers[k] + shift).rotateY(rot),
          kind: kinds[r.nextInt(kinds.length)],
          size: sizes[k] * (1 / scale),
          scale: scale,
          rotY: rot,
          token: HudToken.values[r.nextInt(HudToken.values.length)],
          emissive: r.nextInt(3) / 2,
        );
      }(),
  ];
}

void main() {
  group('formato', () {
    test('round trip; solo i campi diversi dal predefinito', () {
      final e = tower();
      final f = e.get<Furniture>()!;
      final json = f.toJson();
      expect(json['kind'], 'furniture');
      final parts = json['parts']! as List;
      expect(parts.first, {
        'offset': [0.0, -0.25, 0.0],
      });
      expect(parts.last, {
        'offset': [0.0, 0.25, 0.0],
        'token': 'amber',
        'emissive': 0.4,
      });
      final back = SceneComponent.fromJson(
        (jsonDecode(jsonEncode(json)) as Map).cast<String, Object?>(),
      );
      expect(back, f);
      expect(back.hashCode, f.hashCode);
      final entity = SceneEntity.fromJson(
        (jsonDecode(jsonEncode(e.toJson())) as Map).cast<String, Object?>(),
      );
      expect(entity, e);
    });

    test('un campo del tipo sbagliato è un errore di formato', () {
      expect(
        () => SceneComponent.fromJson({'kind': 'furniture', 'parts': 'no'}),
        throwsFormatException,
      );
      expect(
        () => SceneComponent.fromJson({
          'kind': 'furniture',
          'parts': [
            {'shape': 'cono'},
          ],
        }),
        throwsFormatException,
      );
      expect(
        () => SceneComponent.fromJson({
          'kind': 'furniture',
          'parts': [42],
        }),
        throwsFormatException,
      );
    });

    test('una build vecchia lo legge come sconosciuto e lo riscrive '
        'identico; sconosciuto non si disegna', () {
      final e = tower();
      final json = (jsonDecode(jsonEncode(e.toJson())) as Map)
          .cast<String, Object?>();
      // La build vecchia: `furniture` non è fra i tipi che conosce.
      final old = SceneEntity(
        id: json['id']! as String,
        name: json['name']! as String,
        components: [
          for (final raw in json['components']! as List)
            if ((raw as Map)['kind'] == Furniture.kindName)
              UnknownComponent(
                Furniture.kindName,
                Map.unmodifiable(raw.cast<String, Object?>()),
              )
            else
              SceneComponent.fromJson(raw.cast<String, Object?>()),
        ],
      );
      expect(old.get<Furniture>(), isNull);
      expect(jsonEncode(old.toJson()), jsonEncode(e.toJson()));
      // Riletto da questa build torna un arredo.
      expect(
        SceneEntity.fromJson(
          (jsonDecode(jsonEncode(old.toJson())) as Map).cast<String, Object?>(),
        ),
        e,
      );
      expect(entityLookOf(old), isNull);
      final frame = buildRoomFrame((
        camera: OrbitCamera.home,
        width: 800,
        height: 600,
        core: kCorePosition,
        entities: [old],
        models: const {},
        tints: const {},
        looks: const {},
        tier: RoomTier.full,
        lightNav: false,
        ghosts: const {},
      ), tokenArgb: kBenchTokenArgb);
      expect(frame.triangles, 0);
    });
  });

  group('validatore', () {
    test('un arredo buono va; l\'ingombro è misura per scala, ruotato', () {
      expect(issuesOf([tower()]), isEmpty);
      final turned = SceneEntity(
        id: 'arredo',
        components: [
          const Placement(pos: Vec3(2.5, 0.5, 2.5), rotY: math.pi / 2),
          tower(size: const Vec3(0.5, 1, 1.2)).get<Furniture>()!,
        ],
      );
      final box = aabbOf(turned)!;
      expect(box.max.x - box.min.x, closeTo(1.2, 1e-9));
      expect(box.max.z - box.min.z, closeTo(0.5, 1e-9));
      expect(box.max.y - box.min.y, closeTo(1, 1e-9));
      final scaled = SceneEntity(
        id: 'arredo',
        components: [
          const Placement(pos: Vec3(2.5, 1, 2.5), scale: 2),
          tower().get<Furniture>()!,
        ],
      );
      expect(aabbOf(scaled)!.max.y, closeTo(2, 1e-9));
    });

    test('una parte che esce dall\'ingombro di 1 mm', () {
      final e = tower(
        parts: const [
          FurniturePart(offset: Vec3(0, -0.25, 0)),
          FurniturePart(offset: Vec3(0.001, 0.25, 0)),
        ],
      );
      expect(issuesOf([e]), hasIssue('una parte esce dall\'ingombro'));
    });

    test('due parti che si compenetrano', () {
      final e = tower(
        parts: const [
          FurniturePart(offset: Vec3(0, -0.25, 0)),
          FurniturePart(offset: Vec3(0, 0.2, 0), size: Vec3(0.5, 0.6, 0.5)),
        ],
      );
      expect(issuesOf([e]), hasIssue('due parti si compenetrano'));
    });

    test('da 1 a 8 parti, misure positive, luce fra 0 e 1', () {
      expect(
        issuesOf([tower(parts: const [])]),
        hasIssue('un arredo ha da 1 a 8 parti'),
      );
      final nine = [
        for (var i = 0; i < 9; i++)
          FurniturePart(
            size: const Vec3(0.1, 0.1, 0.1),
            offset: Vec3(-0.2 + 0.05 * i, 0, 0),
          ),
      ];
      expect(
        issuesOf([tower(parts: nine, size: const Vec3(0.5, 1, 0.5))]),
        hasIssue('un arredo ha da 1 a 8 parti'),
      );
      expect(
        issuesOf([
          tower(parts: const [FurniturePart(size: Vec3(-0.1, 0.2, 0.2))]),
        ]),
        hasIssue('le misure di una parte non vanno'),
      );
      expect(
        issuesOf([
          tower(parts: const [FurniturePart(emissive: 1.5)]),
        ]),
        hasIssue('la luce propria di una parte dev\'essere fra 0 e 1'),
      );
      expect(
        issuesOf([tower(size: const Vec3(9, 1, 0.5))]),
        hasIssue('le misure dell\'arredo non vanno'),
      );
    });

    test('con una forma sulla stessa entità vince l\'arredo', () {
      final e = tower().withComponent(const Shape(size: Vec3(3, 3, 3)));
      expect(baseSizeOf(e, const {}), const Vec3(0.5, 1, 0.5));
      expect(issuesOf([e]), isEmpty);
    });
  });

  group('furnitureFrom', () {
    test('tre cubi colorati in fila: tre parti coi loro colori, '
        'l\'ingombro le contiene, il posto al centro', () {
      final picked = [
        shape('a', const Vec3(-2.5, 0.25, 2.5), token: HudToken.violet),
        shape('b', const Vec3(-2, 0.25, 2.5), token: HudToken.amber),
        shape(
          'c',
          const Vec3(-2, 0.75, 2.5),
          token: HudToken.ok,
          emissive: 0.5,
        ),
      ];
      final made = furnitureFrom(picked, name: 'Arredo');
      expect(made.why, isNull);
      final e = made.entity!;
      expect(e.name, 'Arredo');
      final f = e.get<Furniture>()!;
      expect(f.size, const Vec3(1, 1, 0.5));
      expect(e.get<Placement>()!.pos, const Vec3(-2.25, 0.5, 2.5));
      expect(
        [for (final p in f.parts) p.token],
        [HudToken.violet, HudToken.amber, HudToken.ok],
      );
      expect(f.parts.last.emissive, 0.5);
      expect(f.parts.first.offset, const Vec3(-0.25, -0.25, 0));
      expect(e.components.keys.toSet(), {'placement', 'furniture'});
      expect(issuesOf([e]), isEmpty);
    });

    test('i rifiuti, con le loro frasi', () {
      const ref = AgentRef(kind: AgentRefKind.generalist, projectPath: '/p');
      final station = SceneEntity(
        id: 'postazione',
        components: [
          const Placement(pos: Vec3(-2, 0.9, 2.5)),
          Workstation(agent: ref, body: BodySpec.forAgent(ref)),
        ],
      );
      final a = shape('a', const Vec3(-2.5, 0.25, 2.5));
      expect(
        furnitureFrom([a, station], name: 'Arredo').why,
        'Un arredo si fa solo con forme.',
      );
      final model = SceneEntity(
        id: 'modello',
        components: [
          const Placement(pos: Vec3(-2, 0.25, 2.5)),
          MeshRef('a' * 64),
        ],
      );
      expect(
        furnitureFrom([a, model], name: 'Arredo').why,
        'Un arredo si fa solo con forme.',
      );
      expect(
        furnitureFrom([
          a,
          shape('b', const Vec3(-1.99, 0.25, 2.5)),
        ], name: 'Arredo').why,
        'Le forme devono toccarsi.',
      );
      expect(
        furnitureFrom([
          a,
          shape('b', const Vec3(-2, 0.25, 2.5), rotY: math.pi / 12),
        ], name: 'Arredo').why,
        'Ruota le forme allo stesso modo prima di unirle.',
      );
      final nine = [
        for (var i = 0; i < 9; i++)
          shape(
            'f$i',
            Vec3(-3 + 0.2 * i, 0.1, 2.5),
            size: const Vec3(0.2, 0.2, 0.2),
          ),
      ];
      expect(
        furnitureFrom(nine, name: 'Arredo').why,
        'Un arredo ha al massimo 8 forme: ne hai scelte 9.',
      );
      expect(
        furnitureFrom([a], name: 'Arredo').why,
        'Un arredo si fa con almeno due forme.',
      );
      final labelled = a.withComponent(const Label3d('Libri'));
      expect(
        furnitureFrom([
          labelled,
          shape('b', const Vec3(-2, 0.25, 2.5)),
        ], name: 'Arredo').why,
        '«a» ha una scritta o un valore vivo: un arredo tiene solo forma e '
        'colore.',
      );
    });

    test('un giro intero è la stessa rotazione', () {
      final made = furnitureFrom([
        shape('a', const Vec3(-2.5, 0.25, 2.5)),
        shape('b', const Vec3(-2, 0.25, 2.5), rotY: 2 * math.pi),
      ], name: 'Arredo');
      expect(made.why, isNull);
    });

    test('proprietà: 500 unioni a caso di forme che si toccano vanno '
        'tutte, dentro l\'ingombro, senza compenetrarsi', () {
      final r = math.Random(20261112);
      for (var trial = 0; trial < 500; trial++) {
        final rot = r.nextDouble() * 2 * math.pi;
        final picked = randomTouching(r, rot);
        final made = furnitureFrom(picked, name: 'Arredo');
        final why = 'caso $trial (${picked.length} forme, rotY $rot)';
        expect(made.why, isNull, reason: why);
        final e = made.entity!;
        expect(issuesOf([e]), isEmpty, reason: why);
        final f = e.get<Furniture>()!;
        final place = e.get<Placement>()!;
        expect(f.parts.length, picked.length, reason: why);
        // Ogni parte dove stava la sua forma.
        for (final (k, part) in f.parts.indexed) {
          final was = picked[k].get<Placement>()!.pos;
          final now =
              place.pos + (part.offset * place.scale).rotateY(place.rotY);
          expect((now - was).length, lessThan(1e-9), reason: why);
        }
        for (var i = 0; i < f.parts.length; i++) {
          for (var j = i + 1; j < f.parts.length; j++) {
            expect(
              partBox(f.parts[i]).overlaps(partBox(f.parts[j])),
              isFalse,
              reason: '$why: parti $i e $j',
            );
          }
        }
        final box = aabbOf(e)!;
        for (final (:part, :tris) in furnitureTris(f, place)) {
          expect(tris, isNotEmpty);
          for (final t in tris) {
            for (final v in [t.a, t.b, t.c]) {
              expect(
                v.x >= box.min.x - 1e-9 &&
                    v.x <= box.max.x + 1e-9 &&
                    v.y >= box.min.y - 1e-9 &&
                    v.y <= box.max.y + 1e-9 &&
                    v.z >= box.min.z - 1e-9 &&
                    v.z <= box.max.z + 1e-9,
                isTrue,
                reason: '$why: ${part.shape} esce con $v',
              );
            }
          }
        }
      }
    });
  });

  group('disegno', () {
    FrameInput input(
      List<SceneEntity> entities, {
      Map<String, BindingLook>? looks,
    }) => (
      camera: OrbitCamera.home,
      width: 1200,
      height: 800,
      core: kCorePosition,
      entities: entities,
      models: const {},
      tints: const {},
      looks: looks ?? const {},
      tier: RoomTier.full,
      lightNav: false,
      ghosts: const {},
    );

    test('le parti si disegnano coi loro colori, in cache per livello', () {
      final e = tower();
      final first = furnitureTrisOf(e)!;
      expect(identical(furnitureTrisOf(e), first), isTrue);
      expect(first.length, 2);
      expect(first.last.part.token, HudToken.amber);
      final frame = buildRoomFrame(input([e]), tokenArgb: kBenchTokenArgb);
      // Due cubi: 24 triangoli meno le due facce a contatto, che non si
      // vedono (20); almeno la metà rivolti alla camera.
      expect(frame.triangles, greaterThanOrEqualTo(6));
      expect(frame.stats.entered, 20);
      final colors = {for (final c in frame.colors) c & 0xffffff};
      expect(colors.length, greaterThan(1));
      expect(furnitureTrisOf(shape('x', const Vec3(2, 0.25, 2))), isNull);
    });

    test('le facce a contatto non si disegnano: tre cubi in fila perdono le '
        'quattro facce interne, nient\'altro', () {
      const row = Furniture(
        size: Vec3(1.5, 0.5, 0.5),
        parts: [
          FurniturePart(offset: Vec3(-0.5, 0, 0), token: HudToken.violet),
          FurniturePart(token: HudToken.amber),
          FurniturePart(offset: Vec3(0.5, 0, 0), token: HudToken.ok),
        ],
      );
      final parts = furnitureTris(row, const Placement(pos: Vec3(2, 0.25, 2)));
      expect([for (final p in parts) p.tris.length], [10, 8, 10]);
      // Nessun triangolo sui due piani di contatto (x = 1,75 e x = 2,25).
      for (final p in parts) {
        for (final t in p.tris) {
          final onContact = [
            1.75,
            2.25,
          ].any((x) => [t.a, t.b, t.c].every((v) => (v.x - x).abs() < 1e-9));
          expect(onContact, isFalse, reason: '${p.part.token}: $t');
        }
      }
    });

    test('un cubo più piccolo sopra uno grande: la cima grande perde solo '
        'il quadrato coperto', () {
      const stack = Furniture(
        size: Vec3(1, 0.75, 1),
        parts: [
          FurniturePart(size: Vec3(1, 0.5, 1), offset: Vec3(0, -0.125, 0)),
          FurniturePart(size: Vec3(0.25, 0.25, 0.25), offset: Vec3(0, 0.25, 0)),
        ],
      );
      final parts = furnitureTris(
        stack,
        const Placement(pos: Vec3(0, 0.375, 0)),
      );
      double area(Tri t) => (t.b - t.a).cross(t.c - t.a).length / 2;
      final bigTop = [
        for (final t in parts.first.tris)
          if (t.normal.y > 0.5) area(t),
      ].fold(0.0, (a, b) => a + b);
      expect(bigTop, closeTo(1 - 0.0625, 1e-9));
      // Il cubo piccolo: cinque facce, il fondo sta sulla cima grande.
      expect(parts.last.tris, hasLength(10));
      // Ruotato e scalato, le stesse aree in proporzione.
      final turned = furnitureTris(
        stack,
        const Placement(pos: Vec3(0, 0.75, 0), rotY: 0.7, scale: 2),
      );
      final turnedTop = [
        for (final t in turned.first.tris)
          if (t.normal.y > 0.5) area(t),
      ].fold(0.0, (a, b) => a + b);
      expect(turnedTop, closeTo(4 * (1 - 0.0625), 1e-9));
    });

    test('un valore vivo che lo nasconde: niente; che lo abbassa: più '
        'basso, mai fuori dall\'ingombro', () {
      final e = tower().withComponent(
        const DataBinding(
          source: BindingSource.cpu,
          target: BindingTarget.visible,
        ),
      );
      BindingLook look(BindingTarget target, int level) =>
          BindingLook(target: target, level: level, words: '');
      expect(
        buildRoomFrame(
          input([e], looks: {'arredo': look(BindingTarget.visible, 0)}),
          tokenArgb: kBenchTokenArgb,
        ).triangles,
        0,
      );
      final full = buildRoomFrame(
        input([e], looks: {'arredo': look(BindingTarget.scaleY, 10)}),
        tokenArgb: kBenchTokenArgb,
      );
      final half = buildRoomFrame(
        input([e], looks: {'arredo': look(BindingTarget.scaleY, 5)}),
        tokenArgb: kBenchTokenArgb,
      );
      double top(RoomFrame f) {
        var y = double.infinity;
        for (var i = 1; i < f.positions.length; i += 2) {
          y = math.min(y, f.positions[i]);
        }
        return y;
      }

      // Più bassa: il punto più alto sullo schermo scende (y cresce).
      expect(top(half), greaterThan(top(full) + 1));
    });
  });
}
