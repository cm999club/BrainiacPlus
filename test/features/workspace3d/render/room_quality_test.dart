// Il costo adattivo della stanza 3D: la tabella dei livelli (parità), la
// tassellazione che non esce mai dall'ingombro validato, la testa piccola,
// gli oggetti piccoli, la navigazione leggera e il governatore di
// «Automatico». Piano «giro dei concorrenti», task 3.
import 'dart:math' as math;

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_frame.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_quality.dart';
import 'package:brainiac_plus/features/workspace3d/render/shape_mesh.dart';
import 'package:brainiac_plus/features/workspace3d/scene/base_room.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../tool/workspace3d_bench.dart';

/// I numeri di oggi, livello per livello. Un numero che cambia cambia QUI,
/// apposta: questo è il test che dice «hai cambiato quanto costa la
/// stanza», non «hai cambiato una costante».
const _today = <RoomTier, List<num>>{
  // liveFps, coreFps, cilindro, sfera lon×lat, toro maggiore×minore,
  // testa minima px, oggetto minimo px.
  RoomTier.full: [30, 30, 24, 16, 10, 20, 10, 16, 2],
  RoomTier.balanced: [15, 15, 12, 12, 8, 12, 8, 16, 6],
  RoomTier.essential: [0, 0, 8, 8, 6, 8, 6, 16, 10],
};

List<num> _numbers(RoomTierSpec s) => [
  s.liveFps,
  s.coreFps,
  s.cylinder,
  s.sphereLon,
  s.sphereLat,
  s.torusMajor,
  s.torusMinor,
  s.headMinPx,
  s.itemMinPx,
];

const _eps = 1e-9;

void _inside(Vec3 v, Aabb box, String why) {
  expect(
    v.x,
    inInclusiveRange(box.min.x - _eps, box.max.x + _eps),
    reason: why,
  );
  expect(
    v.y,
    inInclusiveRange(box.min.y - _eps, box.max.y + _eps),
    reason: why,
  );
  expect(
    v.z,
    inInclusiveRange(box.min.z - _eps, box.max.z + _eps),
    reason: why,
  );
}

SceneEntity _station(String id, Placement place, BodySpec body) => SceneEntity(
  id: id,
  components: [
    place,
    Workstation(
      agent: AgentRef(
        kind: AgentRefKind.project,
        projectPath: '/banco',
        agentId: id,
      ),
      body: body,
    ),
  ],
);

FrameInput _input(
  List<SceneEntity> entities, {
  OrbitCamera camera = OrbitCamera.home,
  RoomTier tier = RoomTier.full,
  bool lightNav = false,
}) => (
  camera: camera,
  width: kBenchWidth,
  height: kBenchHeight,
  core: kCorePosition,
  entities: entities,
  models: const {},
  tints: const {},
  looks: const {},
  tier: tier,
  lightNav: lightNav,
  ghosts: const {},
);

void main() {
  group('la tabella', () {
    test('parità: i 27 numeri di oggi', () {
      expect(kRoomTiers.keys, RoomTier.values);
      for (final t in RoomTier.values) {
        expect(_numbers(kRoomTiers[t]!), _today[t], reason: t.name);
      }
      expect(identical(kFullDetail, kRoomTiers[RoomTier.full]), isTrue);
    });

    test('ogni livello costa meno di quello sopra', () {
      for (final (hi, lo) in [
        (RoomTier.full, RoomTier.balanced),
        (RoomTier.balanced, RoomTier.essential),
      ]) {
        final a = kRoomTiers[hi]!, b = kRoomTiers[lo]!;
        expect(b.liveFps, lessThan(a.liveFps));
        expect(b.cylinder, lessThan(a.cylinder));
        expect(b.sphereLon * b.sphereLat, lessThan(a.sphereLon * a.sphereLat));
        expect(
          b.torusMajor * b.torusMinor,
          lessThan(a.torusMajor * a.torusMinor),
        );
        expect(b.itemMinPx, greaterThan(a.itemMinPx));
      }
    });

    test('le parole dei livelli e delle scelte', () {
      expect(RoomTier.values.map(roomTierWords), [
        'Piena',
        'Bilanciata',
        'Essenziale',
      ]);
      expect(RoomQualityChoice.values.map(roomQualityChoiceWords), [
        'Automatico',
        'Piena',
        'Bilanciata',
        'Essenziale',
      ]);
    });

    test('i tempi del governatore', () {
      expect(kFrameBudgetMs, 16.7);
      expect(kStepDownAfter, const Duration(seconds: 2));
      expect(kStepUpAfter, const Duration(seconds: 10));
      expect(kLightNavHold, const Duration(milliseconds: 300));
    });
  });

  group('tassellazione dentro l\'ingombro', () {
    test('200 forme casuali, ogni livello: ogni vertice dentro aabbOf', () {
      final rnd = math.Random(20261112);
      double r(double lo, double hi) => lo + rnd.nextDouble() * (hi - lo);
      for (var i = 0; i < 200; i++) {
        final kind = ShapeKind.values[rnd.nextInt(ShapeKind.values.length)];
        final shape = Shape(
          shape: kind,
          size: Vec3(r(0.05, 3), r(0.01, 3), r(0.05, 3)),
        );
        final place = Placement(
          pos: Vec3(r(-4, 4), r(0, 3), r(-4, 4)),
          rotY: r(-math.pi, math.pi),
          scale: r(0.5, 2),
        );
        final box = aabbOf(SceneEntity(id: 'x', components: [place, shape]))!;
        for (final t in RoomTier.values) {
          for (final tri in shapeTris(shape, place, detail: kRoomTiers[t]!)) {
            for (final v in [tri.a, tri.b, tri.c]) {
              _inside(v, box, '$kind ${t.name} #$i');
            }
          }
        }
      }
    });

    test('50 postazioni casuali con la testa piccola: ogni parte dentro '
        'aabbOf', () {
      final rnd = math.Random(7);
      for (var i = 0; i < 50; i++) {
        final body = BodySpec(
          archetype:
              BodyArchetype.values[rnd.nextInt(BodyArchetype.values.length)],
          head: BodyHead.values[rnd.nextInt(BodyHead.values.length)],
          accessories: {
            for (final a in BodyAccessory.values)
              if (rnd.nextBool()) a,
          }.take(BodySpec.maxAccessories).toSet(),
          stature: BodySpec.statures[rnd.nextInt(BodySpec.statures.length)],
        );
        final place = Placement(
          pos: Vec3(rnd.nextDouble() * 6 - 3, 0.9, rnd.nextDouble() * 6 - 3),
          rotY: rnd.nextDouble() * 2 * math.pi,
          scale: 0.8 + rnd.nextDouble() * 0.4,
        );
        final e = _station('p$i', place, body);
        final box = aabbOf(e)!;
        for (final t in RoomTier.values) {
          for (final small in [false, true]) {
            for (final part in workstationTris(
              e.get<Workstation>()!,
              place,
              detail: kRoomTiers[t]!,
              smallHead: small,
            )) {
              for (final tri in part.tris) {
                for (final v in [tri.a, tri.b, tri.c]) {
                  _inside(v, box, '#$i ${t.name} small=$small');
                }
              }
            }
          }
        }
      }
    });

    test('la testa piccola: 8×6 e niente occhiali, cuffie né antenna', () {
      const body = BodySpec(
        head: BodyHead.sphere,
        accessories: {BodyAccessory.headphones, BodyAccessory.antenna},
      );
      final station = Workstation(
        agent: const AgentRef(kind: AgentRefKind.generalist, projectPath: '/b'),
        body: body,
      );
      const place = Placement(pos: Vec3(0, 0.9, 0));
      Map<String, int> roles(bool small) {
        final out = <String, int>{};
        for (final p in workstationTris(station, place, smallHead: small)) {
          out[p.part.role] = (out[p.part.role] ?? 0) + p.tris.length;
        }
        return out;
      }

      final full = roles(false), small = roles(true);
      expect(full.keys, containsAll(['headphones', 'antenna', 'antennaTip']));
      for (final dropped in kSmallHeadDropped) {
        expect(small.containsKey(dropped), isFalse, reason: dropped);
      }
      // Una sfera 8×6: 8 spicchi, 6 anelli, i poli a un triangolo.
      expect(small['head'], 8 * (2 * 6 - 2));
      expect(full['head'], 16 * (2 * 10 - 2));
      // Il resto del corpo non cambia.
      expect(small['torso'], full['torso']);
    });

    test('affollato: Bilanciata sotto il 70 % e Essenziale sotto il 45 % '
        'dei triangoli di Piena', () {
      final scene = benchScenes()['affollato']!;
      final full = sceneTriangles(scene);
      final balanced = sceneTriangles(scene, tier: RoomTier.balanced);
      final essential = sceneTriangles(scene, tier: RoomTier.essential);
      expect(full, 6558);
      expect(balanced / full, lessThan(0.70));
      expect(essential / full, lessThan(0.45));
    });
  });

  group('il fotogramma', () {
    final scene = benchScenes()['affollato']!;

    test('un livello più basso emette meno triangoli, e la navigazione '
        'leggera usa quelli di Essenziale', () {
      int emitted(RoomTier t, {bool light = false}) => buildRoomFrame(
        _input(scene.entities, tier: t, lightNav: light),
        tokenArgb: kBenchTokenArgb,
      ).triangles;
      final full = emitted(RoomTier.full);
      final balanced = emitted(RoomTier.balanced);
      final essential = emitted(RoomTier.essential);
      expect(balanced, lessThan(full));
      expect(essential, lessThan(balanced));
      expect(emitted(RoomTier.full, light: true), essential);
    });

    test('una postazione lontana ha la testa piccola, una vicina no', () {
      const body = BodySpec(
        head: BodyHead.sphere,
        accessories: {BodyAccessory.antenna},
      );
      const near = OrbitCamera.home;
      final far = OrbitCamera(yaw: 0, pitch: 0.28, distance: 11);
      // Lontana: in fondo alla stanza, con la camera indietro (la testa
      // sotto i 16 px).
      final e = _station(
        'p',
        const Placement(pos: Vec3(0, 0.9, -3.4), scale: 0.8),
        body,
      );
      final whole = sceneTriangles((entities: [e], models: const {}));
      final small = sceneTriangles((
        entities: [e],
        models: const {},
      ), smallHead: true);
      expect(small, lessThan(whole));
      FrameStats stats(SceneEntity x, OrbitCamera c, {bool lod = true}) =>
          buildRoomFrame(
            _input([x], camera: c),
            tokenArgb: kBenchTokenArgb,
            lod: lod,
          ).stats;
      expect(stats(e, far).entered, small);
      // Senza riduzioni per distanza (lod: false) resta intera.
      expect(stats(e, far, lod: false).entered, whole);
      // Da vicino (la stessa postazione davanti alla camera), intera.
      final close = _station(
        'p',
        const Placement(pos: Vec3(0, 0.9, 3.2), scale: 0.8),
        body,
      );
      expect(stats(close, near).entered, whole);
    });

    test('un oggetto piccolo da lontano non si disegna, una postazione '
        'sì', () {
      final pebble = SceneEntity(
        id: 'sasso',
        components: const [
          Placement(pos: Vec3(0, 0.05, -3.4)),
          Shape(size: Vec3(0.03, 0.03, 0.03)),
        ],
      );
      final far = OrbitCamera(yaw: 0, pitch: 0.28, distance: 11);
      final drawn = buildRoomFrame(
        _input([pebble], camera: far),
        tokenArgb: kBenchTokenArgb,
      );
      expect(drawn.triangles, greaterThan(0), reason: 'Piena: 2 px');
      final hidden = buildRoomFrame(
        _input([pebble], camera: far, tier: RoomTier.essential),
        tokenArgb: kBenchTokenArgb,
      );
      expect(hidden.triangles, 0);
      expect(hidden.stats.culled, 1);
      // Una postazione minuscola resta (ridotta).
      final tiny = _station(
        'p',
        const Placement(pos: Vec3(0, 0.9, -3.4), scale: 0.01),
        const BodySpec(),
      );
      expect(
        buildRoomFrame(
          _input([tiny], camera: far, tier: RoomTier.essential),
          tokenArgb: kBenchTokenArgb,
        ).stats.culled,
        0,
      );
    });

    test('la cache del fotogramma distingue livello e navigazione '
        'leggera', () {
      final cache = RoomFrameCache(tokenArgb: kBenchTokenArgb);
      final a = cache.frameFor(_input(scene.entities));
      expect(identical(cache.frameFor(_input(scene.entities)), a), isTrue);
      final b = cache.frameFor(_input(scene.entities, lightNav: true));
      expect(identical(b, a), isFalse);
      expect(b.triangles, lessThan(a.triangles));
      final c = cache.frameFor(_input(scene.entities, tier: RoomTier.balanced));
      expect(c.triangles, lessThan(a.triangles));
    });
  });

  group('il governatore di «Automatico»', () {
    const auto = RoomQualityChoice.auto;
    Duration s(double seconds) =>
        Duration(microseconds: (seconds * 1e6).round());

    ({RoomTier tier, TierReason reason})? step(
      RoomQualityGovernor g, {
      RoomQualityChoice choice = auto,
      bool powerSave = false,
      bool gpu = false,
      double p90 = 8,
      required double at,
    }) => g.update(
      choice: choice,
      powerSave: powerSave,
      gpuBusy: gpu,
      p90Ms: p90,
      now: s(at),
    );

    test('parte da Piena e, senza niente, resta lì in silenzio', () {
      final g = RoomQualityGovernor();
      expect(g.tier, RoomTier.full);
      expect(step(g, at: 0), isNull);
      expect(step(g, at: 30), isNull);
      expect(g.tier, RoomTier.full);
    });

    test('la GPU al lavoro: Bilanciata subito, e di nuovo Piena quando '
        'finisce', () {
      final g = RoomQualityGovernor();
      expect(step(g, gpu: true, at: 0), (
        tier: RoomTier.balanced,
        reason: TierReason.gpu,
      ));
      expect(step(g, gpu: true, at: 1), isNull);
      expect(step(g, at: 2), (
        tier: RoomTier.full,
        reason: TierReason.recovered,
      ));
    });

    test('il risparmio energetico: un gradino', () {
      final g = RoomQualityGovernor();
      expect(step(g, powerSave: true, at: 0), (
        tier: RoomTier.balanced,
        reason: TierReason.powerSave,
      ));
    });

    test('fotogrammi lenti per 2 s: un gradino; buoni per 10 s: su', () {
      final g = RoomQualityGovernor();
      for (var t = 0.0; t <= 1.9; t += 0.1) {
        expect(step(g, p90: 22, at: t), isNull, reason: 't=$t');
      }
      expect(step(g, p90: 22, at: 2.1), (
        tier: RoomTier.balanced,
        reason: TierReason.slow,
      ));
      // Ancora lenti: dopo altri 2 s un secondo gradino.
      expect(step(g, p90: 22, at: 3), isNull);
      expect(step(g, p90: 22, at: 4.2), (
        tier: RoomTier.essential,
        reason: TierReason.slow,
      ));
      // Mai oltre Essenziale.
      expect(step(g, p90: 22, at: 7), isNull);
      // Buoni per 9 s: niente; a 10,1 s un gradino su.
      const good = 10.0;
      for (var t = good; t <= good + 9; t += 0.5) {
        expect(step(g, p90: 10, at: t), isNull, reason: 't=$t');
      }
      expect(step(g, p90: 10, at: good + 10.1), (
        tier: RoomTier.balanced,
        reason: TierReason.recovered,
      ));
      expect(step(g, p90: 10, at: good + 15), isNull);
      expect(step(g, p90: 10, at: good + 20.2), (
        tier: RoomTier.full,
        reason: TierReason.recovered,
      ));
    });

    test('un fotogramma lento in mezzo a quelli buoni rimette il conto da '
        'capo', () {
      final g = RoomQualityGovernor();
      step(g, p90: 22, at: 0);
      step(g, p90: 22, at: 2.1);
      expect(g.tier, RoomTier.balanced);
      step(g, p90: 10, at: 3);
      step(g, p90: 22, at: 9);
      // Il conto dei buoni riparte da 9,1.
      expect(step(g, p90: 10, at: 9.1), isNull);
      expect(step(g, p90: 10, at: 14), isNull);
      expect(step(g, p90: 10, at: 19.2), isNotNull);
    });

    test('risparmio + GPU + lento: Essenziale e mai oltre', () {
      final g = RoomQualityGovernor();
      expect(
        step(g, powerSave: true, gpu: true, at: 0)?.tier,
        RoomTier.essential,
      );
      expect(step(g, powerSave: true, gpu: true, p90: 30, at: 1), isNull);
      expect(step(g, powerSave: true, gpu: true, p90: 30, at: 5), isNull);
      expect(g.tier, RoomTier.essential);
    });

    test('una scelta fissa vince sul governatore', () {
      final g = RoomQualityGovernor();
      expect(step(g, choice: RoomQualityChoice.full, gpu: true, at: 0), isNull);
      expect(g.tier, RoomTier.full);
      expect(step(g, choice: RoomQualityChoice.essential, gpu: true, at: 1), (
        tier: RoomTier.essential,
        reason: TierReason.choice,
      ));
      // Di nuovo Automatico: il governatore riprende da dov'è il mondo.
      expect(step(g, gpu: true, at: 2), (
        tier: RoomTier.balanced,
        reason: TierReason.choice,
      ));
    });

    test('update senza cambi restituisce null (niente annunci doppi)', () {
      final g = RoomQualityGovernor();
      expect(step(g, gpu: true, at: 0), isNotNull);
      for (var i = 1; i < 20; i++) {
        expect(step(g, gpu: true, at: i / 10), isNull);
      }
    });
  });
}
