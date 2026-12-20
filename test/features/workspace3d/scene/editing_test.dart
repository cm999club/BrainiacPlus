import 'dart:math' as math;

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/workstation_parts.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_camera.dart';
import 'package:brainiac_plus/features/workspace3d/render/room_painter.dart'
    show RoomShell;
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/editing.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:flutter_test/flutter_test.dart';

SceneEntity cube(String id, Vec3 pos) => SceneEntity(
  id: id,
  components: [
    Placement(pos: pos),
    const Shape(),
  ],
);

void main() {
  test('snap: il multiplo più vicino, senza code di arrotondamento', () {
    expect(snap(0.1), 0.0);
    expect(snap(0.13), 0.25);
    expect(snap(0.1 + 0.2, 0.1), 0.3);
    expect(snap(-0.38), -0.5);
  });

  test('movedBy: griglia, passo di rotazione, scala mai sotto il passo', () {
    final p = movedBy(
      const Placement(pos: Vec3(1.1, 0.25, -2.3), rotY: 0.1, scale: 1),
      dx: kGridStep,
      dRot: kRotStep,
      scaleBy: 1.1,
    );
    // Solo x è mossa: solo x va sulla griglia.
    expect(p.pos, const Vec3(1.25, 0.25, -2.3));
    expect(movedBy(p, dz: 0.25).pos.z, -2.0);
    // 0,1 + 15° = 20,7° → sul passo più vicino, 15°.
    expect(p.rotY, closeTo(kRotStep, 1e-6));
    expect(p.scale, 1.1);
    expect(movedBy(p, scaleBy: 0.001).scale, kScaleStep);
  });

  test('movedBy: la rotazione resta fra -π e π', () {
    var p = const Placement();
    for (var i = 0; i < 30; i++) {
      p = movedBy(p, dRot: kRotStep);
      expect(p.rotY.abs(), lessThanOrEqualTo(math.pi + 1e-6));
    }
  });

  test('freshId salta gli id presi', () {
    expect(freshId('cubo', const []), 'cubo');
    expect(freshId('cubo', ['cubo', 'cubo-2']), 'cubo-3');
  });

  test('freeSpot: il primo posto dove l\'oggetto sta, mai sul Core', () {
    final state = WorkspaceState().withUserOp(
      AddEntity(cube('a', const Vec3(0, 0.25, 2.5))),
    );
    final probe = cube('b', const Vec3(0, 0.25, 2.5));
    bool fits(Placement p) => validateOps(
      state,
      [AddEntity(probe.withComponent(p))],
      fromAgent: false,
      tileTypes: const {},
    ).isEmpty;
    final spot = freeSpot(probe.get<Placement>()!, fits)!;
    expect(spot.pos, isNot(const Vec3(0, 0.25, 2.5)));
    expect(fits(spot), isTrue);
    expect(spot.pos.y, 0.25);
    // Vicino a dove si voleva: entro un metro.
    expect((spot.pos - const Vec3(0, 0.25, 2.5)).length, lessThan(1.01));
  });

  test('freeSpot: stanza piena = null', () {
    expect(freeSpot(const Placement(), (_) => false), isNull);
  });

  test('compactOps: stessa stanza, meno modifiche, coda intatta', () {
    final ops = <SceneOp>[
      AddEntity(cube('a', const Vec3(2, 0.25, 2))),
      AddEntity(cube('b', const Vec3(-2, 0.25, 2))),
      for (var i = 0; i < 50; i++)
        SetComponent('a', Placement(pos: Vec3(2, 0.25, 2 + i * 0.01))),
      const SetComponent('b', Finish(token: HudToken.amber)),
      const RemoveEntity('b'),
      AddEntity(cube('b', const Vec3(-2, 0.25, -2))),
      for (var i = 0; i < 5; i++)
        SetComponent('a', Placement(pos: Vec3(2.5, 0.25, 2 + i * 0.25))),
    ];
    final short = compactOps(ops, keepTail: 5);
    expect(short.length, lessThan(ops.length));
    expect(short.sublist(short.length - 5), ops.sublist(ops.length - 5));
    SceneLayer layer(List<SceneOp> o) =>
        SceneLayer(id: 'user', origin: const UserOrigin(), ops: o);
    expect(
      resolve(WorkspaceState(user: layer(short))).hash,
      resolve(WorkspaceState(user: layer(ops))).hash,
    );
    expect(compactOps(ops.take(3).toList(), keepTail: 5), hasLength(3));
  });

  test('compactOps: aggiungi e togli lo stesso id mille volte resta corto', () {
    final ops = <SceneOp>[
      for (var i = 0; i < 1000; i++) ...[
        AddEntity(cube('cubo', Vec3(2, 0.25, 2 + (i % 3) * 0.25))),
        const SetComponent('cubo', Finish(token: HudToken.ok)),
        const RemoveEntity('cubo'),
      ],
      AddEntity(cube('cubo', const Vec3(-2, 0.25, 2))),
    ];
    final short = compactOps(ops, keepTail: 10);
    expect(short.length, lessThanOrEqualTo(13));
    SceneLayer layer(List<SceneOp> o) =>
        SceneLayer(id: 'user', origin: const UserOrigin(), ops: o);
    expect(
      resolve(WorkspaceState(user: layer(short))).hash,
      resolve(WorkspaceState(user: layer(ops))).hash,
    );
  });

  test(
    'compactOps: un oggetto dell\'agente tolto dalla persona resta tolto',
    () {
      final agent = SceneLayer(
        id: 'a1',
        origin: const AgentOrigin(runId: 'r', model: 'm'),
        ops: [AddEntity(cube('lampada', const Vec3(2, 0.25, 2)))],
      );
      final ops = <SceneOp>[
        const RemoveEntity('lampada'),
        for (var i = 0; i < 20; i++)
          SetComponent('x', Placement(pos: Vec3(i * 0.01, 0, 0))),
      ];
      SceneLayer layer(List<SceneOp> o) =>
          SceneLayer(id: 'user', origin: const UserOrigin(), ops: o);
      final full = resolve(
        WorkspaceState(agentLayers: [agent], user: layer(ops)),
      );
      final short = compactOps(ops, keepTail: 2);
      final compact = resolve(
        WorkspaceState(agentLayers: [agent], user: layer(short)),
      );
      expect(compact.entities.containsKey('lampada'), isFalse);
      expect(compact.hash, full.hash);
    },
  );

  test('scala piccola: Ingrandisci e Rimpicciolisci fanno almeno un passo', () {
    for (final start in [0.1, 0.15, 0.2, 0.25]) {
      final p = Placement(scale: start);
      expect(movedBy(p, scaleBy: 1.1).scale, greaterThan(start));
      final down = movedBy(p, scaleBy: 0.9).scale;
      expect(down, start <= kScaleStep + 1e-9 ? kScaleStep : lessThan(start));
    }
    expect(movedBy(const Placement(scale: 0.05), scaleBy: 0.9).scale, 0.05);
  });

  test('compactOps: annullare la coda ripassa per gli stati di sempre', () {
    final ops = <SceneOp>[
      AddEntity(cube('a', const Vec3(2.5, 0.25, 2.5))),
      const SetComponent('a', Placement(pos: Vec3(3.0, 0.25, 2.5))),
      for (var i = 0; i < 10; i++)
        SetComponent('b', Placement(pos: Vec3(i * 0.01, 0, 0))),
      const SetComponent('a', Placement(pos: Vec3(3.5, 0.25, 2.5))),
    ];
    final short = compactOps(ops, keepTail: 1);
    SceneLayer layer(List<SceneOp> o) =>
        SceneLayer(id: 'user', origin: const UserOrigin(), ops: o);
    double xAfterUndo(List<SceneOp> o) => resolve(
      WorkspaceState(user: layer(o.sublist(0, o.length - 1))),
    ).entities['a']!.get<Placement>()!.pos.x;
    expect(xAfterUndo(short), xAfterUndo(ops));
    expect(xAfterUndo(short), 3.0);
  });

  group('floorStep: le frecce secondo la camera', () {
    const yaws = [0.0, 0.5, -0.5, 0.9, -0.9, 1.0];

    void oneAxis(({double dx, double dz}) s) {
      final moved = [s.dx, s.dz].where((v) => v != 0).toList();
      expect(moved, hasLength(1), reason: '$s');
      expect(moved.single.abs(), kGridStep, reason: '$s');
    }

    for (final y in yaws) {
      test('yaw $y: «a destra» va a destra sullo schermo', () {
        final cam = OrbitCamera(yaw: y);
        final s = floorStep(right: 1, yaw: y);
        oneAxis(s);
        final o = cam.project(const Vec3(0, 0, 0), 1000, 700)!;
        final p = cam.project(Vec3(s.dx, 0, s.dz), 1000, 700)!;
        expect(p.x, greaterThan(o.x));
        final l = floorStep(right: -1, yaw: y);
        oneAxis(l);
        expect(cam.project(Vec3(l.dx, 0, l.dz), 1000, 700)!.x, lessThan(o.x));
      });

      test('yaw $y: «avanti» viene verso chi guarda', () {
        final cam = OrbitCamera(yaw: y);
        final s = floorStep(forward: 1, yaw: y);
        oneAxis(s);
        final o = cam.toView(const Vec3(0, 0, 0)).depth;
        expect(cam.toView(Vec3(s.dx, 0, s.dz)).depth, lessThan(o));
        final b = floorStep(forward: -1, yaw: y);
        oneAxis(b);
        expect(cam.toView(Vec3(b.dx, 0, b.dz)).depth, greaterThan(o));
      });
    }

    test('dal davanti è la griglia di sempre', () {
      expect(floorStep(right: 1, yaw: 0), (dx: kGridStep, dz: 0.0));
      expect(floorStep(forward: 1, yaw: 0), (dx: 0.0, dz: kGridStep));
    });
  });

  group('nomi e copie', () {
    test('nameForId: il numero dell\'id va nel nome', () {
      expect(nameForId('Cubo', 'cubo', 'cubo-3'), 'Cubo 3');
      expect(nameForId('Cubo', 'cubo', 'cubo'), 'Cubo');
      expect(nameForId('', 'cubo', 'cubo-2'), '');
      // Mai oltre gli 80 caratteri che il validatore accetta.
      final long = 'a' * 80;
      final named = nameForId(long, 'cubo', 'cubo-12');
      expect(named.length, lessThanOrEqualTo(80));
      expect(named, endsWith(' 12'));
    });

    test('copyBaseOf toglie il numero della copia', () {
      expect(copyBaseOf('cubo-3'), 'cubo');
      expect(copyBaseOf('cubo'), 'cubo');
      expect(copyBaseOf('lampada-da-terra'), 'lampada-da-terra');
    });

    test('copyNameOf toglie « n» solo se l\'id finisce con lo stesso -n', () {
      expect(copyNameOf(SceneEntity(id: 'cubo-2', name: 'Cubo 2')), 'Cubo');
      expect(copyNameOf(SceneEntity(id: 'cubo', name: 'Libreria')), 'Libreria');
      expect(copyNameOf(SceneEntity(id: 'fila', name: 'Fila 2')), 'Fila 2');
      expect(copyNameOf(SceneEntity(id: 'cubo-3', name: 'Libri')), 'Libri');
    });

    test(
      'cleanName: niente controlli, niente spazi ai lati, al massimo 80',
      () {
        expect(cleanName('  a\tb '), 'ab');
        expect(cleanName('   '), isNull);
        expect(cleanName(''), isNull);
        expect(cleanName('x' * 90), 'x' * 80);
        expect(cleanName('Riga\nnuova'), 'Riganuova');
        // Un'emoji tagliata a metà non resta rotta.
        final cut = cleanName('${'a' * 79}😀');
        expect(cut, 'a' * 79);
      },
    );
  });

  test('compactOps: un nome vecchio sparisce se un altro arriva dopo', () {
    final ops = <SceneOp>[
      AddEntity(cube('a', const Vec3(2, 0.25, 2))),
      const RenameEntity('a', 'Uno'),
      const SetComponent('a', Finish(token: HudToken.amber)),
      const RenameEntity('a', 'Due'),
      const RenameEntity('a', 'Tre'),
      for (var i = 0; i < 3; i++)
        SetComponent('a', Placement(pos: Vec3(2, 0.25, 2 + i * 0.25))),
    ];
    final short = compactOps(ops, keepTail: 3);
    final renames = short.whereType<RenameEntity>().toList();
    expect(renames.map((r) => r.name), ['Tre']);
    SceneLayer layer(List<SceneOp> o) =>
        SceneLayer(id: 'user', origin: const UserOrigin(), ops: o);
    expect(
      resolve(WorkspaceState(user: layer(short))).hash,
      resolve(WorkspaceState(user: layer(ops))).hash,
    );
    // Nella coda nessuno si tocca.
    final tail = <SceneOp>[
      const RenameEntity('a', 'X'),
      const RenameEntity('a', 'Y'),
    ];
    final all = compactOps([...ops, ...tail], keepTail: 2);
    expect(all.sublist(all.length - 2), tail);
    expect(all.whereType<RenameEntity>().map((r) => r.name), ['Tre', 'X', 'Y']);
  });

  group('groupSpot', () {
    test('due cubi che si toccano, stanza piena a sinistra: lo stesso '
        'spostamento per tutti e due, sulla griglia', () {
      // La metà sinistra della stanza piena di cubi (24, sotto il tetto
      // di 64 oggetti).
      var state = WorkspaceState.empty;
      var n = 0;
      for (var x = -3.5; x <= -1.5; x += 1) {
        for (var z = -3.5; z <= 3.5; z += 1) {
          state = state.withUserOp(
            AddEntity(cube('muro-${n++}', Vec3(x, 0.25, z))),
          );
        }
      }
      // Due cubi che si toccano, a destra del Core e davanti.
      final starts = [
        const Placement(pos: Vec3(1.5, 0.25, 2)),
        const Placement(pos: Vec3(2, 0.25, 2)),
      ];
      state = state
          .withUserOp(AddEntity(cube('a', starts[0].pos)))
          .withUserOp(AddEntity(cube('b', starts[1].pos)));
      List<SceneOp> copies(Vec3 d) => [
        for (final (i, p) in starts.indexed)
          AddEntity(cube('copia-$i', p.pos + d)),
      ];
      final delta = groupSpot(
        starts,
        (d) => validateOps(
          state,
          copies(d),
          fromAgent: false,
          tileTypes: const {'core'},
        ).isEmpty,
      );
      expect(delta, isNotNull);
      expect(delta, isNot(Vec3.zero));
      expect(delta!.y, 0);
      for (final v in [delta.x, delta.z]) {
        expect((v / kGridStep - (v / kGridStep).round()).abs(), lessThan(1e-9));
      }
      // Le copie stanno insieme a destra, alla stessa distanza fra loro.
      expect(
        validateOps(
          state,
          copies(delta),
          fromAgent: false,
          tileTypes: const {'core'},
        ),
        isEmpty,
      );
      // Un passo più vicino non c'era: il più corto possibile fra quelli
      // provati (al massimo mezzo metro per asse da quello trovato).
      expect(delta.x * delta.x + delta.z * delta.z, lessThanOrEqualTo(4));
    });

    test('senza posto: null; senza oggetti: null', () {
      expect(groupSpot(const [Placement()], (_) => false), isNull);
      expect(groupSpot(const [], (_) => true), isNull);
    });

    test('posizioni enormi o non finite (un file scritto a mano): null, '
        'mai un errore', () {
      for (final starts in [
        // 1e308 + 1e308 fa infinito nella media.
        const [
          Placement(pos: Vec3(1e308, 0, 0)),
          Placement(pos: Vec3(1e308, 0, 0)),
        ],
        const [Placement(pos: Vec3(0, 0, double.infinity))],
        const [Placement(pos: Vec3(double.nan, 0, 0))],
        const [Placement(pos: Vec3(1e300, 0, -1e300))],
      ]) {
        expect(groupSpot(starts, (d) => false), isNull, reason: '$starts');
      }
      // Fuori dalla stanza ma vicino: si riporta dentro come sempre.
      final d = groupSpot(const [
        Placement(pos: Vec3(40, 0, 0)),
      ], (d) => (40 + d.x).abs() <= 1);
      expect(d, isNotNull);
    });
  });

  test('compactOps: una coda di lotti grandi si accorcia, e il tetto non '
      'si raggiunge', () {
    // «Duplica» su 32 oggetti e «Svuota la stanza» (64 tolti), cento volte:
    // la coda per numero (200) sarebbe tutta di lotti.
    final ops = <SceneOp>[
      for (var round = 0; round < 100; round++) ...[
        GroupOp('Duplica 32 oggetti', [
          for (var i = 0; i < 32; i++)
            AddEntity(cube('cubo-$i', Vec3(-3 + i * 0.2, 0.25, 2))),
        ]),
        GroupOp('Svuota la stanza', [
          for (var i = 0; i < 32; i++) RemoveEntity('cubo-$i'),
        ]),
      ],
    ];
    expect(flatCount(ops), 6400);
    final short = compactOps(ops);
    expect(flatCount(short), lessThanOrEqualTo(2000));
    // La coda resta intera, a lotti, entro le mille modifiche.
    final tail = short.sublist(short.length - 30);
    expect(tail, ops.sublist(ops.length - 30));
    SceneLayer layer(List<SceneOp> o) =>
        SceneLayer(id: 'user', origin: const UserOrigin(), ops: o);
    expect(
      resolve(WorkspaceState(user: layer(short))).hash,
      resolve(WorkspaceState(user: layer(ops))).hash,
    );
  });

  test('officeSeats(12): dodici posti distinti, ognuno girato verso il '
      'Core, nessuna coppia che si compenetra, tutti validi', () {
    final seats = officeSeats(12);
    expect(seats, hasLength(12));
    expect({for (final s in seats) s.pos}, hasLength(12));
    for (final s in seats) {
      // Il davanti della postazione (+z locale) punta al Core.
      final forward = const Vec3(0, 0, 1).rotateY(s.rotY);
      final toCore = Vec3(-s.pos.x, 0, -s.pos.z).normalized();
      expect(forward.dot(toCore), closeTo(1, 1e-9), reason: '${s.pos}');
      expect(s.pos.x / kGridStep, closeTo((s.pos.x / kGridStep).round(), 1e-9));
      expect(s.pos.z / kGridStep, closeTo((s.pos.z / kGridStep).round(), 1e-9));
    }
    // Messe tutte insieme, come persona: niente da ridire.
    var state = WorkspaceState.empty;
    for (final (i, s) in seats.indexed) {
      final ref = AgentRef(
        kind: AgentRefKind.project,
        projectPath: '/ws/p',
        agentId: 'a$i',
      );
      state = state.withUserOp(
        AddEntity(
          SceneEntity(
            id: 'postazione-$i',
            components: [
              s,
              Workstation(agent: ref, body: BodySpec.forAgent(ref)),
            ],
          ),
        ),
      );
    }
    expect(validateScene(resolve(state), tileTypes: const {'core'}), isEmpty);
    final boxes = [
      for (final s in seats)
        aabbOf(
          SceneEntity(
            id: 'x',
            components: [
              s,
              Workstation(
                agent: const AgentRef(
                  kind: AgentRefKind.generalist,
                  projectPath: '/ws/p',
                ),
                body: const BodySpec(),
              ),
            ],
          ),
        )!,
    ];
    for (var i = 0; i < boxes.length; i++) {
      for (var j = i + 1; j < boxes.length; j++) {
        expect(boxes[i].overlaps(boxes[j]), isFalse, reason: '$i e $j');
      }
    }
    // Dalla camera di partenza, i primi otto né sotto né sopra il Core: il
    // loro ingombro sullo schermo non tocca il disco del Core (il primo,
    // il generalista, in vista). Gli ultimi due sono quelli dietro.
    const w = 1440.0, h = 900.0;
    const cam = OrbitCamera.home;
    final core = cam.project(RoomShell.core, w, h)!;
    final radius = RoomShell.coreDiameter * cam.focal(h) / core.depth / 2;
    double covered(Placement s) {
      var minX = double.infinity, maxX = -double.infinity;
      var minY = double.infinity, maxY = -double.infinity;
      const size = kWorkstationSize;
      for (final dx in [-1, 1]) {
        for (final dy in [-1, 1]) {
          for (final dz in [-1, 1]) {
            final v =
                Vec3(
                  dx * size.x / 2,
                  dy * size.y / 2,
                  dz * size.z / 2,
                ).rotateY(s.rotY) +
                s.pos;
            final p = cam.project(v, w, h)!;
            minX = math.min(minX, p.x);
            maxX = math.max(maxX, p.x);
            minY = math.min(minY, p.y);
            maxY = math.max(maxY, p.y);
          }
        }
      }
      var inside = 0;
      for (var i = 0; i <= 20; i++) {
        for (var j = 0; j <= 20; j++) {
          final x = minX + (maxX - minX) * i / 20 - core.x;
          final y = minY + (maxY - minY) * j / 20 - core.y;
          if (x * x + y * y < radius * radius) inside++;
        }
      }
      return inside / 441;
    }

    expect(covered(seats.first), 0, reason: 'il generalista si vede');
    for (final s in seats.take(8)) {
      expect(covered(s), lessThan(0.1), reason: '${s.pos}');
    }
    for (final s in seats.skip(10)) {
      expect(s.pos.x, 0, reason: 'dietro il Core, per ultimi');
      expect(s.pos.z, lessThan(0));
    }
    expect(officeSeats(3), seats.take(3).toList());
    expect(officeSeats(0), isEmpty);
    expect(officeSeats(40), hasLength(12));
    expect(kWorkstationSize.y / 2, seats.first.pos.y);
  });
}
