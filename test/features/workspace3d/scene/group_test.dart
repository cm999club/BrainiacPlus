// L'op `group` (task 5 del giro dei concorrenti): un lotto di modifiche
// che si annulla in un passo. Ogni controllo che legge `entityId` la vede
// dentro (`flatOps`): un gruppo non aggira mai un blocco.
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/editing.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_codec.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:flutter_test/flutter_test.dart';

const tiles = {'core', 'cpu'};

SceneEntity cube(String id, Vec3 pos) => SceneEntity(
  id: id,
  components: [
    Placement(pos: pos),
    const Shape(),
  ],
);

Map<String, Object?> addJson(String id) =>
    AddEntity(cube(id, const Vec3(2, 0.25, 2))).toJson();

void main() {
  test('round trip: label e figli in ordine', () {
    final g = GroupOp('Duplica 2 oggetti', [
      AddEntity(cube('a', const Vec3(2, 0.25, 2))),
      const RenameEntity('a', 'Faro'),
      const RemoveEntity('b'),
    ]);
    final back = SceneOp.fromJson(g.toJson()) as GroupOp;
    expect(back.label, 'Duplica 2 oggetti');
    expect(back.entityId, '');
    expect(
      [for (final o in back.ops) o.toJson()],
      [for (final o in g.ops) o.toJson()],
    );
    expect(g.toJson()['op'], 'group');
  });

  test('un gruppo annidato, vuoto o con 129 figli è scritto male', () {
    expect(
      () => SceneOp.fromJson({
        'op': 'group',
        'label': 'x',
        'ops': [
          {
            'op': 'group',
            'label': 'y',
            'ops': [addJson('a')],
          },
        ],
      }),
      throwsFormatException,
    );
    expect(
      () => SceneOp.fromJson({'op': 'group', 'label': 'x', 'ops': []}),
      throwsFormatException,
    );
    expect(
      () => SceneOp.fromJson({
        'op': 'group',
        'label': 'x',
        'ops': [for (var i = 0; i < kMaxGroupOps + 1; i++) addJson('a$i')],
      }),
      throwsFormatException,
    );
    expect(
      () => SceneOp.fromJson({
        'op': 'group',
        'label': 'a\ncapo',
        'ops': [addJson('a')],
      }),
      throwsFormatException,
    );
    // Il tetto esatto si legge.
    expect(
      (SceneOp.fromJson({
                'op': 'group',
                'label': 'x',
                'ops': [for (var i = 0; i < kMaxGroupOps; i++) addJson('a$i')],
              })
              as GroupOp)
          .ops,
      hasLength(kMaxGroupOps),
    );
  });

  test('flatOps apre i gruppi in fila', () {
    final ops = [
      const RemoveEntity('x'),
      GroupOp('l', const [RemoveEntity('a'), RemoveEntity('b')]),
      const RemoveEntity('y'),
    ];
    expect([for (final o in flatOps(ops)) o.entityId], ['x', 'a', 'b', 'y']);
  });

  test('i figli contano nel tetto di uno strato: 4 999 + un gruppo da 2 '
      'è oltre', () {
    Map<String, Object?> layer(List<Object?> ops) => {
      'id': 'user',
      'origin': {'type': 'user'},
      'ops': ops,
    };
    final plain = [
      for (var i = 0; i < kMaxLayerOps - 1; i++) {'op': 'remove', 'id': 'x$i'},
    ];
    expect(
      SceneLayer.fromJson(
        layer([
          ...plain,
          {'op': 'remove', 'id': 'ultimo'},
        ]),
      ).ops,
      hasLength(kMaxLayerOps),
    );
    expect(
      () => SceneLayer.fromJson(
        layer([
          ...plain,
          {
            'op': 'group',
            'label': 'g',
            'ops': [
              {'op': 'remove', 'id': 'a'},
              {'op': 'remove', 'id': 'b'},
            ],
          },
        ]),
      ),
      throwsFormatException,
    );
  });

  test('resolve applica i figli in fila, come se fossero sciolti', () {
    SceneLayer user(List<SceneOp> ops) =>
        SceneLayer(id: 'user', origin: const UserOrigin(), ops: ops);
    final loose = <SceneOp>[
      AddEntity(cube('a', const Vec3(2, 0.25, 2))),
      const RenameEntity('a', 'Faro'),
      AddEntity(cube('b', const Vec3(-2, 0.25, 2))),
      const RemoveEntity('b'),
    ];
    final grouped = [GroupOp('lotto', loose)];
    final a = resolve(WorkspaceState(user: user(loose)));
    final b = resolve(WorkspaceState(user: user(grouped)));
    expect(b.hash, a.hash);
    expect(b.entities['a']!.name, 'Faro');
  });

  test('undoUser toglie il gruppo intero: è una modifica sola', () {
    final state = WorkspaceState.empty
        .withUserOp(AddEntity(cube('z', const Vec3(-2, 0.25, -2))))
        .withUserOp(
          GroupOp('Duplica 2 oggetti', [
            AddEntity(cube('a', const Vec3(2, 0.25, 2))),
            AddEntity(cube('b', const Vec3(-2, 0.25, 2))),
          ]),
        );
    expect(resolve(state).entities.keys, containsAll(['a', 'b', 'z']));
    final undone = resolve(state.undoUser());
    expect(undone.entities.keys.toSet(), {'core', 'z'});
  });

  group('validateOps vede dentro il gruppo', () {
    List<String> check(
      List<SceneOp> ops, {
      bool fromAgent = false,
      WorkspaceState? state,
    }) => [
      for (final i in validateOps(
        state ?? WorkspaceState.empty,
        ops,
        fromAgent: fromAgent,
        tileTypes: tiles,
      ))
        i.toString(),
    ];

    test('il Core dentro un gruppo resta bloccato', () {
      final issues = check([
        GroupOp('furbo', [
          AddEntity(cube('a', const Vec3(2, 0.25, 2))),
          AddEntity(cube('core', const Vec3(-2, 0.25, 2))),
        ]),
      ]);
      expect(issues, contains(contains('è bloccato')));
    });

    test('una proposta dell\'agente con un gruppo si rifiuta', () {
      final issues = check([
        GroupOp('lotto', [AddEntity(cube('a', const Vec3(2, 0.25, 2)))]),
      ], fromAgent: true);
      expect(issues, ['una proposta è già un lotto: niente gruppi dentro.']);
    });

    test('una postazione nel gruppo resta della persona', () {
      const ref = AgentRef(kind: AgentRefKind.generalist, projectPath: '/ws/p');
      final station = SceneEntity(
        id: 'postazione',
        components: [
          const Placement(pos: Vec3(2.5, 0.9, 2.5)),
          Workstation(agent: ref, body: BodySpec.forAgent(ref)),
        ],
      );
      final agentGroup = GroupOp('x', [AddEntity(station)]);
      expect(
        touchesWorkstation(agentGroup, resolve(WorkspaceState.empty)),
        isTrue,
      );
      expect(check([AddEntity(station)]), isEmpty);
      expect(
        check([
          GroupOp('x', [AddEntity(station)]),
        ]),
        isEmpty,
      );
    });

    test('aggiunge A e poi toglie A: lo stato finale è buono', () {
      expect(
        check([
          GroupOp('avanti e indietro', [
            AddEntity(cube('a', const Vec3(2, 0.25, 2))),
            const RemoveEntity('a'),
          ]),
        ]),
        isEmpty,
      );
    });

    test('due aggiunte del gruppo nello stesso posto si compenetrano', () {
      final issues = check([
        GroupOp('stesso posto', [
          AddEntity(cube('a', const Vec3(2, 0.25, 2))),
          AddEntity(cube('b', const Vec3(2, 0.25, 2))),
        ]),
      ]);
      expect(issues, contains(contains('si compenetra')));
    });

    test('un gruppo fatto a mano storto si rifiuta lo stesso', () {
      expect(
        check([GroupOp('vuoto', const [])]),
        contains(contains('un lotto')),
      );
      expect(
        check([
          GroupOp('fuori', [
            GroupOp('dentro', [AddEntity(cube('a', const Vec3(2, 0.25, 2)))]),
          ]),
        ]),
        contains(contains('un lotto')),
      );
    });
  });

  test('compactOps su 1 100 op con gruppi: stessa stanza, l\'ultimo '
      'gruppo ancora una modifica sola', () {
    final ops = <SceneOp>[
      for (var i = 0; i < 500; i++) ...[
        GroupOp('lotto $i', [
          AddEntity(cube('a', Vec3(2, 0.25, 2 + (i % 3) * 0.25))),
          AddEntity(cube('b', const Vec3(-2, 0.25, 2))),
        ]),
        SetComponent('a', Placement(pos: Vec3(2.5, 0.25, 1 + (i % 4) * 0.25))),
      ],
      for (var i = 0; i < 99; i++)
        SetComponent('b', Placement(pos: Vec3(-2.5, 0.25, (i % 5) * 0.25))),
      GroupOp('ultimo', const [RemoveEntity('a'), RemoveEntity('b')]),
    ];
    expect(ops, hasLength(1100));
    final short = compactOps(ops, keepTail: 200);
    SceneLayer layer(List<SceneOp> o) =>
        SceneLayer(id: 'user', origin: const UserOrigin(), ops: o);
    expect(short.length, lessThan(ops.length));
    expect(
      resolve(WorkspaceState(user: layer(short))).hash,
      resolve(WorkspaceState(user: layer(ops))).hash,
    );
    expect(short.last, same(ops.last));
    expect(short.last, isA<GroupOp>());
    // Nella parte vecchia i gruppi sono sciolti; la coda è intatta.
    expect(short.sublist(short.length - 200), ops.sublist(ops.length - 200));
  });

  test('uno strato con un gruppo si scrive con lo schema 2', () {
    SceneLayer layer(List<SceneOp> ops) =>
        SceneLayer(id: 'user', origin: const UserOrigin(), ops: ops);
    expect(
      layerSchemaVersion(
        layer([
          GroupOp('l', [AddEntity(cube('a', const Vec3(2, 0.25, 2)))]),
        ]),
      ),
      2,
    );
    final json = encodeLayer(
      layer([
        GroupOp('l', [AddEntity(cube('a', const Vec3(2, 0.25, 2)))]),
      ]),
    );
    expect(
      () => migrate(json, readsUpTo: 1),
      throwsA(isA<NewerSchemaException>()),
    );
    expect(decodeLayer(json).ops.single, isA<GroupOp>());
  });
}
