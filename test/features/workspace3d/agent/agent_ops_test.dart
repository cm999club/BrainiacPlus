import 'dart:math' as math;

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/agent/agent_ops.dart';
import 'package:brainiac_plus/features/workspace3d/agent/room_proposal.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/scene/base_room.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:brainiac_plus/features/workspace3d/scene/wall_panels.dart';
import 'package:flutter_test/flutter_test.dart';

const tiles = {'core', 'projects', 'recap'};

WorkspaceState withStation() => WorkspaceState.empty
    .withUserOp(
      AddEntity(
        SceneEntity(
          id: 'postazione-a',
          components: const [
            Placement(pos: Vec3(-2.5, 0, 2.5)),
            Workstation(
              agent: AgentRef(kind: AgentRefKind.generalist, projectPath: '/p'),
              body: BodySpec(),
            ),
          ],
        ),
      ),
    )
    .withUserOp(
      AddEntity(
        SceneEntity(
          id: 'dado',
          name: 'Dado',
          components: const [
            Placement(pos: Vec3(2.5, 0.25, 2.5)),
            Shape(),
          ],
        ),
      ),
    );

void main() {
  final scene = resolve(withStation());

  test('add: una forma col suo posto, misure, colore e scritta', () {
    final read = parseAgentOps(
      '[{"op":"add","id":"lampada","name":"Lampada","shape":"sphere",'
      '"pos":[1,0.3,3],"size":[0.6,0.6,0.6],"color":"amber","glow":0.5,'
      '"rotY":90,"label":"Luce"}]',
      scene,
    );
    expect(read.error, isNull);
    final e = (read.ops.single as AddEntity).entity;
    expect(e.id, 'lampada');
    expect(e.name, 'Lampada');
    expect(e.get<Shape>()!.shape, ShapeKind.sphere);
    expect(e.get<Shape>()!.size, const Vec3(0.6, 0.6, 0.6));
    expect(e.get<Placement>()!.pos, const Vec3(1, 0.3, 3));
    expect(e.get<Placement>()!.rotY, closeTo(math.pi / 2, 1e-9));
    expect(e.get<Finish>()!.token, HudToken.amber);
    expect(e.get<Finish>()!.emissive, 0.5);
    expect(e.get<Label3d>()!.text, 'Luce');
  });

  test('add senza posto: appoggiato al pavimento davanti al Core', () {
    final read = parseAgentOps(
      '[{"op":"add","id":"cassa","size":[1,0.8,1]}]',
      scene,
    );
    final e = (read.ops.single as AddEntity).entity;
    expect(e.get<Placement>()!.pos, const Vec3(0, 0.4, 2));
  });

  test('panel: appoggiato alla parete chiesta', () {
    final read = parseAgentOps(
      '[{"op":"panel","id":"pannello-a","tile":"projects","wall":"left",'
      '"along":1,"height":2.2,"width":2}]',
      scene,
    );
    expect(read.error, isNull);
    final e = (read.ops.single as AddEntity).entity;
    final place = e.get<Placement>()!;
    expect(e.get<WallPanel>()!.tileType, 'projects');
    expect(wallOfRot(place.rotY), Wall.left);
    expect(
      place.pos.x,
      closeTo(-kRoomHalf + kPanelDepth / 2 + kPanelGap, 1e-9),
    );
    expect(place.pos.z, 1);
    expect(place.pos.y, 2.2);
  });

  test('move, color, rename e remove partono dall\'oggetto com\'è, anche '
      'da uno messo dalla riga prima', () {
    final read = parseAgentOps(
      '[{"op":"add","id":"vaso"},'
      '{"op":"move","id":"vaso","pos":[1,0.25,3]},'
      '{"op":"color","id":"dado","color":"ok"},'
      '{"op":"rename","id":"dado","name":"Cubo verde"},'
      '{"op":"remove","id":"vaso"}]',
      scene,
    );
    expect(read.error, isNull);
    expect(read.ops, hasLength(5));
    expect(
      ((read.ops[1] as SetComponent).component as Placement).pos,
      const Vec3(1, 0.25, 3),
    );
    expect(
      ((read.ops[2] as SetComponent).component as Finish).token,
      HudToken.ok,
    );
    expect((read.ops[3] as RenameEntity).name, 'Cubo verde');
    expect(read.ops[4], isA<RemoveEntity>());
  });

  test('quello che non si legge dice perché, con la riga', () {
    String? why(String text) => parseAgentOps(text, scene).error;
    expect(why('niente'), contains('not valid JSON'));
    expect(why('{}'), contains('JSON array'));
    expect(why('[]'), contains('non-empty'));
    expect(why('[{"op":"add"}]'), 'op 1: missing "id".');
    expect(why('[{"op":"add","id":"dado"}]'), contains('already exists'));
    expect(why('[{"op":"add","id":"x","shape":"cone"}]'), contains('"shape"'));
    expect(why('[{"op":"add","id":"x","color":"rosa"}]'), contains('"color"'));
    expect(why('[{"op":"add","id":"x","pos":[1,2]}]'), contains('[x, y, z]'));
    expect(why('[{"op":"move","id":"boh"}]'), contains('not in the room'));
    expect(why('[{"op":"fly","id":"dado"}]'), contains('"op" must be'));
    expect(why('[{"op":"panel","id":"p"}]'), contains('"tile"'));
    expect(
      why('[${List.filled(2000, '{"op":"remove","id":"dado"}').join(',')}]'),
      contains('too long'),
    );
  });

  test('il validatore resta il confine: una postazione non si tocca, il '
      'Core nemmeno, due oggetti non si compenetrano', () {
    List<SceneIssue> check(String text) {
      final read = parseAgentOps(text, scene);
      expect(read.error, isNull, reason: text);
      return validateOps(
        withStation(),
        read.ops,
        fromAgent: true,
        tileTypes: tiles,
      );
    }

    expect(
      check('[{"op":"remove","id":"postazione-a"}]').single.message,
      contains('postazione'),
    );
    expect(
      check('[{"op":"move","id":"postazione-a","pos":[0,0,3]}]'),
      isNotEmpty,
    );
    expect(
      check('[{"op":"move","id":"core","pos":[1,1,1]}]').single.message,
      contains('bloccato'),
    );
    expect(
      check('[{"op":"add","id":"doppio","pos":[2.5,0.25,2.5]}]'),
      isNotEmpty,
    );
    expect(check('[{"op":"add","id":"Brutto Id"}]'), isNotEmpty);
    expect(check('[{"op":"panel","id":"p","tile":"inesistente"}]'), isNotEmpty);
    expect(check('[{"op":"add","id":"libero","pos":[0,0.25,3]}]'), isEmpty);
  });

  test('la descrizione dice la stanza, chi non si tocca e come si propone', () {
    final text = describeRoomForAgent(
      scene,
      roomName: 'Principale',
      tileTypes: tiles,
      pendingProposals: 1,
      maxProposals: kMaxPendingProposals,
    );
    expect(text, contains('Room «Principale»'));
    expect(text, contains('- dado «Dado»: box, pos [2.5, 0.25, 2.5]'));
    expect(text, contains('postazione-a: workstation'));
    expect(text, contains('never touch it'));
    expect(text, contains('Proposals waiting for the user: 1 of 5'));
    expect(text, contains('"tile":"projects|recap"'));
    expect(text, isNot(contains('- core')));
    // Breve: ogni carattere è contesto del modello.
    expect(text.length, lessThan(2400));
  });

  test('una riga per modifica, con le parole della persona', () {
    final read = parseAgentOps(
      '[{"op":"add","id":"vaso","name":"Vaso","shape":"cylinder",'
      '"pos":[1,0.25,3]},'
      '{"op":"panel","id":"pan","tile":"recap","wall":"right"},'
      '{"op":"move","id":"dado","pos":[3,0.25,3]},'
      '{"op":"remove","id":"dado"}]',
      scene,
    );
    expect(
      [for (final o in read.ops) agentOpLine(o, scene)],
      [
        'Nuovo oggetto «Vaso»: cilindro in [1, 0.25, 3]',
        'Nuovo pannello «pan»: recap, parete destra',
        'Sposta «Dado» in [3, 0.25, 3]',
        'Toglie «Dado»',
      ],
    );
  });

  test('una proposta si scrive e si rilegge uguale; un id storto no', () {
    final read = parseAgentOps('[{"op":"add","id":"vaso"}]', scene);
    final p = RoomProposal(
      id: 'pabc1234',
      rationale: 'Un vaso accanto al Core',
      model: 'llamacpp · qwen',
      createdAt: DateTime.utc(2026, 12, 9, 15),
      ops: read.ops,
    );
    final back = RoomProposal.fromJson(p.toJson());
    expect(back.toJson(), p.toJson());
    expect(isProposalId('../x'), isFalse);
    expect(isProposalId('user'), isFalse);
    expect(
      () => RoomProposal.fromJson({...p.toJson(), 'id': '../../etc'}),
      throwsFormatException,
    );
    expect(
      () => RoomProposal.fromJson({...p.toJson(), 'ops': const []}),
      throwsFormatException,
    );
  });
}
