import 'dart:convert';

import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/scene/base_room.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_test/flutter_test.dart';

SceneEntity box(String id, double x) => SceneEntity(
  id: id,
  components: [
    Placement(pos: Vec3(x, 0.25, 2)),
    const Shape(),
  ],
);

SceneLayer agent(String id, List<SceneOp> ops) => SceneLayer(
  id: id,
  origin: const AgentOrigin(runId: 'run-1', model: 'llamacpp · qwen3.8-27b'),
  reason: 'una lampada',
  acceptedAt: DateTime.utc(2026, 11, 11),
  ops: ops,
);

void main() {
  test('solo la base: il Core al centro, e nient\'altro', () {
    final s = resolve(WorkspaceState.empty);
    expect(s.entities.keys, ['core']);
    expect(s.entities['core']!.get<Placement>()!.pos, kCorePosition);
    expect(s.skipped, isEmpty);
  });

  test('lo strato dopo vince; la persona vince su tutto', () {
    var state = WorkspaceState.empty.accept(
      agent('a1', [AddEntity(box('lampada', 1))]),
    );
    state = state.accept(
      agent('a2', [
        const SetComponent('lampada', Finish(token: HudToken.amber)),
      ]),
    );
    state = state.withUserOp(
      const SetComponent('lampada', Placement(pos: Vec3(-2, 0.25, 2))),
    );
    final lamp = resolve(state).entities['lampada']!;
    expect(lamp.get<Finish>()!.token, HudToken.amber);
    expect(lamp.get<Placement>()!.pos.x, -2);
  });

  test('uno strato spento non conta; riacceso torna; tolto sparisce', () {
    var state = WorkspaceState.empty.accept(
      agent('a1', [AddEntity(box('lampada', 1))]),
    );
    expect(
      resolve(state.toggle('a1', false)).entities,
      isNot(contains('lampada')),
    );
    expect(
      resolve(state.toggle('a1', false).toggle('a1', true)).entities,
      contains('lampada'),
    );
    state = state.drop('a1');
    expect(state.agentLayers, isEmpty);
    expect(resolve(state).entities.keys, ['core']);
  });

  test('una modifica su un oggetto che non c\'è viene saltata e detta', () {
    final state = WorkspaceState.empty
        .withUserOp(const SetComponent('fantasma', Label3d('x')))
        .withUserOp(const RemoveComponent('fantasma', 'label'))
        .withUserOp(const RemoveEntity('fantasma'));
    final s = resolve(state);
    expect(s.skipped, hasLength(3));
    expect(s.skipped.first, contains('«fantasma» non c\'è'));
  });

  test('il Core non si tocca da nessuno strato fuori dalla base', () {
    final state = WorkspaceState.empty
        .accept(agent('a1', [const RemoveEntity('core')]))
        .withUserOp(const SetComponent('core', Placement(pos: Vec3(3, 1, 3))));
    final s = resolve(state);
    expect(s.entities['core']!.get<Placement>()!.pos, kCorePosition);
    expect(s.skipped, hasLength(2));
    expect(s.skipped.first, contains('bloccato'));
  });

  test('annulla toglie l\'ultima modifica della persona', () {
    final one = WorkspaceState.empty.withUserOp(AddEntity(box('a', 1)));
    final two = one.withUserOp(AddEntity(box('b', -1)));
    expect(resolve(two.undoUser()).entities.keys, containsAll(['core', 'a']));
    expect(resolve(two.undoUser()).entities, isNot(contains('b')));
    expect(two.undoUser().seq, two.seq + 1);
    expect(
      identical(WorkspaceState.empty.undoUser(), WorkspaceState.empty),
      isTrue,
    );
  });

  test('stesso contenuto, stessa impronta; un cambio, impronta nuova', () {
    final a = WorkspaceState.empty
        .withUserOp(AddEntity(box('a', 1)))
        .withUserOp(AddEntity(box('b', -1)));
    final b = WorkspaceState.empty
        .withUserOp(AddEntity(box('b', -1)))
        .withUserOp(AddEntity(box('a', 1)));
    expect(resolve(a).hash, resolve(b).hash);
    final c = a.withUserOp(const SetComponent('a', Label3d('ciao')));
    expect(resolve(c).hash, isNot(resolve(a).hash));
  });

  test('due strati con lo stesso id non si accettano', () {
    final state = WorkspaceState.empty.accept(agent('a1', const []));
    expect(() => state.accept(agent('a1', const [])), throwsStateError);
    expect(() => state.accept(agent('user', const [])), throwsStateError);
  });

  test('uno strato va e torna dal JSON', () {
    final layer = agent('a1', [
      AddEntity(box('lampada', 1)),
      const SetComponent('lampada', Finish(emissive: 0.5)),
      const RemoveComponent('lampada', 'finish'),
      const RemoveEntity('lampada'),
    ]).copyWith(enabled: false);
    final back = SceneLayer.fromJson(jsonDecode(jsonEncode(layer.toJson())));
    expect(back.id, 'a1');
    expect(back.enabled, isFalse);
    expect(back.reason, 'una lampada');
    expect(back.acceptedAt, DateTime.utc(2026, 11, 11));
    expect((back.origin as AgentOrigin).model, 'llamacpp · qwen3.8-27b');
    expect(back.ops.map((o) => o.toJson()), layer.ops.map((o) => o.toJson()));
  });

  test('strati e modifiche malformati sono errori leggibili', () {
    // Un'op ben fatta ma sconosciuta è di una versione più nuova.
    expect(
      () => SceneOp.fromJson({'op': 'boom'}),
      throwsA(isA<UnknownOpException>()),
    );
    expect(() => SceneOp.fromJson({'op': 'Boom!'}), throwsFormatException);
    expect(() => SceneOp.fromJson({'op': 'add'}), throwsFormatException);
    expect(() => SceneOp.fromJson({'op': 'remove'}), throwsFormatException);
    expect(() => LayerOrigin.fromJson('x'), throwsFormatException);
    expect(
      () => LayerOrigin.fromJson({'type': 'ghost'}),
      throwsFormatException,
    );
    final ok = {
      'id': 'a',
      'origin': {'type': 'user'},
      'ops': <Object>[],
    };
    expect(SceneLayer.fromJson(ok).origin, isA<UserOrigin>());
    expect(
      SceneLayer.fromJson({
        ...ok,
        'origin': {'type': 'base'},
      }).origin,
      isA<BaseOrigin>(),
    );
    for (final bad in [
      {...ok, 'ops': 'x'},
      {
        ...ok,
        'ops': [1],
      },
      {...ok, 'enabled': 'yes'},
      {...ok, 'reason': 3},
      {...ok, 'acceptedAt': 'ieri'},
    ]) {
      expect(
        () => SceneLayer.fromJson(bad),
        throwsFormatException,
        reason: '$bad',
      );
    }
  });

  test('l\'ordine dei pezzi non cambia l\'impronta', () {
    final a = WorkspaceState.empty.withUserOp(AddEntity(box('a', 1)));
    // Rimettere lo stesso pezzo lo sposta in fondo all'elenco interno.
    final b = a.withUserOp(
      const SetComponent('a', Placement(pos: Vec3(1, 0.25, 2))),
    );
    expect(resolve(b).hash, resolve(a).hash);
  });

  test('un file che si dice «base» non sblocca il Core', () {
    final fake = SceneLayer(
      id: 'finto',
      origin: const BaseOrigin(),
      ops: const [RemoveEntity('core')],
    );
    final s = resolve(WorkspaceState.empty.accept(fake));
    expect(s.entities, contains('core'));
    expect(s.skipped.single, contains('bloccato'));
  });

  test('uno strato con troppe modifiche non si legge', () {
    expect(
      () => SceneLayer.fromJson({
        'id': 'a',
        'origin': {'type': 'user'},
        'ops': List.filled(kMaxLayerOps + 1, {'op': 'remove', 'id': 'x'}),
      }),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'm',
          contains('Troppe modifiche'),
        ),
      ),
    );
  });

  group('rename', () {
    test('rinomina sopra uno strato dell\'agente senza adottare l\'oggetto: '
        'spento lo strato, l\'oggetto se ne va', () {
      var state = WorkspaceState.empty
          .accept(agent('a1', [AddEntity(box('lampada', 1))]))
          .withUserOp(const RenameEntity('lampada', 'Faro'));
      expect(resolve(state).entities['lampada']!.name, 'Faro');
      expect(resolve(state).skipped, isEmpty);

      state = state.toggle('a1', false);
      final off = resolve(state);
      expect(off.entities.containsKey('lampada'), isFalse);
      expect(off.skipped, contains('«lampada» non c\'è (strato user)'));

      state = state.toggle('a1', true);
      expect(resolve(state).entities['lampada']!.name, 'Faro');
    });

    test('cambia solo il nome: gli stessi componenti', () {
      final dressed = SceneEntity(
        id: 'cubo',
        name: 'Cubo',
        components: const [
          Placement(pos: Vec3(2.5, 0.25, 2.5)),
          Shape(),
          Finish(token: HudToken.violet, emissive: 0.5),
          Label3d('Libri'),
          DataBinding(
            source: BindingSource.cpu,
            target: BindingTarget.emissive,
          ),
        ],
      );
      final s = resolve(
        WorkspaceState.empty
            .withUserOp(AddEntity(dressed))
            .withUserOp(const RenameEntity('cubo', 'Faro')),
      );
      final now = s.entities['cubo']!;
      expect(now.name, 'Faro');
      expect(mapEquals(now.components, dressed.components), isTrue);
      expect(dressed.renamed('Faro'), now);
    });

    test('il Core non si rinomina', () {
      final s = resolve(
        WorkspaceState.empty.withUserOp(const RenameEntity('core', 'Io')),
      );
      expect(s.entities['core']!.name, isNot('Io'));
      expect(s.skipped.single, contains('bloccato'));
    });
  });
}
