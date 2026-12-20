import 'dart:convert';
import 'dart:math' as math;

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/workstation_parts.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:flutter_test/flutter_test.dart';

const tiles = {'core', 'cpu'};

AgentRef sub(String id, {String path = '/home/me/progetto'}) =>
    AgentRef(kind: AgentRefKind.project, projectPath: path, agentId: id);

AgentRef generalist(String path) =>
    AgentRef(kind: AgentRefKind.generalist, projectPath: path);

Workstation station(AgentRef agent, {BodySpec? body, DeskStyle? desk}) =>
    Workstation(
      agent: agent,
      body: body ?? BodySpec.forAgent(agent),
      desk: desk ?? DeskStyle.classic,
    );

/// Una postazione appoggiata a terra in [x], [z].
SceneEntity seat(
  String id,
  Workstation w, {
  double x = 2.5,
  double z = 2.5,
  double scale = 1,
  double rotY = 0,
}) => SceneEntity(
  id: id,
  name: id,
  components: [
    Placement(pos: Vec3(x, 0.9 * scale, z), scale: scale, rotY: rotY),
    w,
  ],
);

WorkspaceState stateOf(List<SceneEntity> entities) {
  var s = WorkspaceState.empty;
  for (final e in entities) {
    s = s.withUserOp(AddEntity(e));
  }
  return s;
}

List<SceneIssue> issuesOf(
  List<SceneEntity> entities, {
  SceneBudgets budgets = const SceneBudgets(),
}) => validateScene(
  resolve(stateOf(entities)),
  tileTypes: tiles,
  budgets: budgets,
);

Matcher hasIssue(String part) =>
    contains(isA<SceneIssue>().having((i) => '$i', 'testo', contains(part)));

void main() {
  group('codec', () {
    test('va e torna dal JSON uguale, con ogni scrivania', () {
      for (final desk in DeskStyle.values) {
        final w = Workstation(
          agent: sub('revisore'),
          body: const BodySpec(
            archetype: BodyArchetype.robot,
            head: BodyHead.visor,
            primary: HudToken.violet,
            accessories: {BodyAccessory.antenna, BodyAccessory.glasses},
            stature: 0.85,
          ),
          desk: desk,
        );
        final back = SceneComponent.fromJson(
          jsonDecode(jsonEncode(w.toJson())),
        );
        expect(back, isA<Workstation>());
        expect(back, w);
        expect(back.hashCode, w.hashCode);
      }
    });

    test('kind «workstation»; la scrivania classica non si scrive', () {
      final w = station(generalist('/home/me/p'));
      expect(w.kind, 'workstation');
      final json = w.toJson();
      expect(json['kind'], 'workstation');
      expect(json.containsKey('desk'), isFalse);
      expect(json['agent'], {
        'kind': 'generalist',
        'projectPath': '/home/me/p',
      });
      expect(
        station(generalist('/p'), desk: DeskStyle.floating).toJson()['desk'],
        'floating',
      );
    });

    test('una build vecchia la conserva intera come UnknownComponent', () {
      final w = station(sub('grafico'), desk: DeskStyle.console);
      final json = jsonDecode(jsonEncode(w.toJson())) as Map<String, Object?>;
      // Quello che fa una build che non conosce «workstation».
      final old = UnknownComponent(json['kind'] as String, json);
      final written = jsonDecode(jsonEncode(old.toJson()));
      expect(written, json);
      // E tornata a una build nuova è di nuovo la stessa postazione.
      expect(SceneComponent.fromJson(written as Map<String, Object?>), w);
    });

    test('un campo del tipo sbagliato è un errore leggibile', () {
      final good = station(sub('a')).toJson();
      expect(
        () => SceneComponent.fromJson({...good, 'agent': 'x'}),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('«agent»'),
          ),
        ),
      );
      expect(
        () => SceneComponent.fromJson({
          ...good,
          'agent': {'kind': 'registry', 'projectPath': '/p'},
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('riservato'),
          ),
        ),
      );
      expect(
        () => SceneComponent.fromJson({...good, 'body': null}),
        throwsFormatException,
      );
      expect(
        () => SceneComponent.fromJson({...good, 'desk': 'sofa'}),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('classic, console, floating'),
          ),
        ),
      );
      expect(
        () => SceneComponent.fromJson({
          ...good,
          'body': {'head': 'triangle'},
        }),
        throwsFormatException,
      );
    });

    test('dentro un oggetto, va e torna con la sua posizione', () {
      final e = seat('postazione-1', station(sub('a')));
      final back = SceneEntity.fromJson(jsonDecode(jsonEncode(e.toJson())));
      expect(back, e);
      expect(back.get<Workstation>()!.agent, sub('a'));
    });
  });

  group('aabbOf', () {
    test('l\'ingombro fisso, per la scala', () {
      final box = aabbOf(seat('p', station(sub('a')), scale: 0.5))!;
      expect(box.max.x - box.min.x, closeTo(kWorkstationSize.x * 0.5, 1e-9));
      expect(box.max.y - box.min.y, closeTo(kWorkstationSize.y * 0.5, 1e-9));
      expect(box.max.z - box.min.z, closeTo(kWorkstationSize.z * 0.5, 1e-9));
      expect(box.min.y, closeTo(0, 1e-9));
    });

    test('il corpo non cambia l\'ingombro', () {
      final small = aabbOf(
        seat(
          'p',
          station(
            sub('a'),
            body: const BodySpec(archetype: BodyArchetype.drone, stature: 0.8),
          ),
        ),
      )!;
      final big = aabbOf(
        seat(
          'p',
          station(
            sub('a'),
            body: const BodySpec(
              accessories: {BodyAccessory.antenna, BodyAccessory.headphones},
            ),
            desk: DeskStyle.console,
          ),
        ),
      )!;
      expect(small.min, big.min);
      expect(small.max, big.max);
    });

    test('ruotata: gonfiata come le altre forme', () {
      final box = aabbOf(seat('p', station(sub('a')), rotY: math.pi / 2))!;
      expect(box.max.x - box.min.x, closeTo(kWorkstationSize.z, 1e-9));
      expect(box.max.z - box.min.z, closeTo(kWorkstationSize.x, 1e-9));
      final diag = aabbOf(seat('p', station(sub('a')), rotY: math.pi / 4))!;
      final c = math.cos(math.pi / 4);
      expect(
        diag.max.x - diag.min.x,
        closeTo(c * (kWorkstationSize.x + kWorkstationSize.z), 1e-9),
      );
    });

    test('la postazione vince su una forma o un modello sullo stesso '
        'oggetto', () {
      final e = SceneEntity(
        id: 'p',
        components: [
          const Placement(pos: Vec3(2.5, 0.9, 2.5)),
          const Shape(size: Vec3(0.1, 0.1, 0.1)),
          station(sub('a')),
        ],
      );
      final box = aabbOf(e)!;
      expect(box.max.x - box.min.x, closeTo(kWorkstationSize.x, 1e-9));
      final withMesh = SceneEntity(
        id: 'q',
        components: [
          const Placement(pos: Vec3(2.5, 0.9, 2.5)),
          MeshRef('a' * 64),
          station(sub('b')),
        ],
      );
      expect(
        meshShapeOf(withMesh, {'a' * 64: const AssetShape(Vec3(3, 3, 3), 9)}),
        isNull,
      );
    });
  });

  group('validateScene', () {
    test('una postazione buona non ha problemi', () {
      expect(
        issuesOf([
          seat('p1', station(sub('a'))),
          seat('p2', station(generalist('/home/me/progetto')), x: -2.5),
        ]),
        isEmpty,
      );
    });

    test('un agente con una forma sbagliata', () {
      for (final bad in [
        sub('a', path: 'relativo/progetto'),
        sub('a', path: '/home/me/../etc'),
        sub('a', path: '/${'x' * 600}'),
        sub('A maiuscola'),
        sub('..'),
        const AgentRef(kind: AgentRefKind.project, projectPath: '/p'),
        const AgentRef(
          kind: AgentRefKind.generalist,
          projectPath: '/p',
          agentId: 'a',
        ),
      ]) {
        expect(
          issuesOf([seat('p', station(bad, body: const BodySpec()))]),
          hasIssue('agente'),
          reason: '$bad',
        );
      }
    });

    test('al massimo due accessori', () {
      expect(
        issuesOf([
          seat(
            'p',
            station(
              sub('a'),
              body: const BodySpec(
                accessories: {
                  BodyAccessory.antenna,
                  BodyAccessory.glasses,
                  BodyAccessory.scarf,
                },
              ),
            ),
          ),
        ]),
        hasIssue('al massimo 2 accessori'),
      );
    });

    test('statura fra 0,8 e 1', () {
      for (final s in [0.5, 1.2, double.nan]) {
        expect(
          issuesOf([seat('p', station(sub('a'), body: BodySpec(stature: s)))]),
          hasIssue('statura'),
          reason: '$s',
        );
      }
    });

    test('una postazione sola per agente: la seconda per id è di troppo', () {
      final issues = issuesOf([
        seat('b-seconda', station(sub('a')), x: -2.5),
        seat('a-prima', station(sub('a'))),
      ]);
      expect(issues, hasLength(1));
      expect(issues.single.entityId, 'b-seconda');
      expect('${issues.single}', contains('«a-prima»'));
      // Lo stesso id in un altro progetto è un altro agente.
      expect(
        issuesOf([
          seat('p1', station(sub('a'))),
          seat('p2', station(sub('a', path: '/altro')), x: -2.5),
        ]),
        isEmpty,
      );
    });

    test('al massimo 12 postazioni (SceneBudget.workstations)', () {
      expect(const SceneBudgets().workstations, 12);
      final three = [
        seat('p1', station(generalist('/a')), x: -2.5),
        seat('p2', station(generalist('/b'))),
        seat('p3', station(generalist('/c')), z: -2.5),
      ];
      final issues = issuesOf(
        three,
        budgets: const SceneBudgets(workstations: 2),
      );
      expect(issues.map((i) => i.budget), [SceneBudget.workstations]);
      expect(
        '${issues.single}',
        contains('troppe postazioni: 3, al massimo 2'),
      );
      expect(issuesOf(three), isEmpty);
    });

    test('l\'ingombro fisso conta per stanza, Core e compenetrazioni', () {
      expect(
        issuesOf([seat('p', station(sub('a')), x: 3.5)]),
        hasIssue('esce dalla stanza'),
      );
      expect(
        issuesOf([seat('p', station(sub('a')), x: 1.4, z: 0)]),
        hasIssue('troppo vicino al Core'),
      );
      expect(
        issuesOf([
          seat('p1', station(sub('a'))),
          seat('p2', station(sub('b')), x: 2.5 - 1.3),
        ]),
        hasIssue('si compenetra con «p1»'),
      );
      // Una accanto all'altra, a contatto: va bene.
      expect(
        issuesOf([
          seat('p1', station(sub('a'))),
          seat('p2', station(sub('b')), x: 2.5 - kWorkstationSize.x),
        ]),
        isEmpty,
      );
    });
  });

  group('validateOps', () {
    final placed = stateOf([seat('mia', station(sub('a')))]);

    test('l\'agente non aggiunge, cambia né toglie una postazione', () {
      final ops = <SceneOp>[
        AddEntity(seat('nuova', station(sub('b')), x: -2.5)),
        SetComponent('mia', station(sub('a'), desk: DeskStyle.console)),
        const SetComponent('mia', Placement(pos: Vec3(-2.5, 0.9, -2.5))),
        const SetComponent('mia', Finish(token: HudToken.amber)),
        const RemoveComponent('mia', 'workstation'),
        const RemoveEntity('mia'),
        AddEntity(
          SceneEntity(
            id: 'mia',
            components: const [
              Placement(pos: Vec3(2.5, 0.25, 2.5)),
              Shape(),
            ],
          ),
        ),
        SetComponent('lampada', station(sub('c'))),
      ];
      final withLamp = placed.withUserOp(
        AddEntity(
          SceneEntity(
            id: 'lampada',
            components: const [
              Placement(pos: Vec3(-2.5, 0.25, 2.5)),
              Shape(),
            ],
          ),
        ),
      );
      for (final op in ops) {
        final issues = validateOps(
          withLamp,
          [op],
          fromAgent: true,
          tileTypes: tiles,
        );
        expect(issues, hasLength(1), reason: op.toJson().toString());
        expect(issues.single.message, contains('postazione'));
        expect(issues.single.entityId, op.entityId);
      }
    });

    test('la persona sì', () {
      expect(
        validateOps(
          placed,
          [
            SetComponent('mia', station(sub('a'), desk: DeskStyle.floating)),
            AddEntity(seat('nuova', station(sub('b')), x: -2.5)),
          ],
          fromAgent: false,
          tileTypes: tiles,
        ),
        isEmpty,
      );
      expect(
        validateOps(
          placed,
          const [RemoveEntity('mia')],
          fromAgent: false,
          tileTypes: tiles,
        ),
        isEmpty,
      );
    });

    test('l\'agente arreda ancora intorno alle postazioni', () {
      expect(
        validateOps(
          placed,
          [
            AddEntity(
              SceneEntity(
                id: 'pianta',
                components: const [
                  Placement(pos: Vec3(-2.5, 0.25, -2.5)),
                  Shape(),
                ],
              ),
            ),
          ],
          fromAgent: true,
          tileTypes: tiles,
        ),
        isEmpty,
      );
    });

    test('una postazione oltre il tetto si rifiuta alla posa', () {
      final issues = validateOps(
        placed,
        [AddEntity(seat('nuova', station(sub('b')), x: -2.5))],
        fromAgent: false,
        tileTypes: tiles,
        budgets: const SceneBudgets(workstations: 1),
      );
      expect(issues.map((i) => i.budget), [SceneBudget.workstations]);
      // Togliere da una stanza già oltre il tetto si può.
      final over = stateOf([
        seat('p1', station(sub('a'))),
        seat('p2', station(sub('b')), x: -2.5),
      ]);
      expect(
        validateOps(
          over,
          const [RemoveEntity('p1')],
          fromAgent: false,
          tileTypes: tiles,
          budgets: const SceneBudgets(workstations: 1),
        ),
        isEmpty,
      );
    });

    test('una seconda postazione per lo stesso agente si rifiuta', () {
      final issues = validateOps(
        placed,
        [AddEntity(seat('nuova', station(sub('a')), x: -2.5))],
        fromAgent: false,
        tileTypes: tiles,
      );
      expect(issues.single.entityId, 'nuova');
      expect(issues.single.message, contains('già una postazione'));
    });
  });
}
