import 'dart:io';
import 'dart:math' as math;

import 'package:brainiac_plus/features/ai_assistant/services/room_tool.dart';
import 'package:brainiac_plus/features/workspace3d/agent/room_proposal.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/providers/room_agent_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fake_workspace_store.dart';

WorkspaceState withDado() => WorkspaceState.empty.withUserOp(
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
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  ({ProviderContainer c, FakeWorkspaceStore store, RoomDesk desk}) room([
    WorkspaceState? state,
  ]) {
    final store = FakeWorkspaceStore(WorkspaceLoad(state ?? withDado()));
    final c = ProviderContainer(
      overrides: [workspaceStoreProvider.overrideWithValue(store)],
    );
    addTearDown(c.dispose);
    final desk = c.read(
      Provider<RoomDesk>(
        (ref) => ProviderRoomDesk(
          ref,
          now: () => DateTime.utc(2026, 12, 9, 15),
          random: math.Random(1),
        ),
      ),
    );
    return (c: c, store: store, desk: desk);
  }

  const lamp =
      '[{"op":"add","id":"lampada","name":"Lampada","shape":"sphere",'
      '"pos":[0,0.25,3]}]';

  test('describe: la stanza, con gli oggetti della persona segnati', () async {
    final r = room();
    final text = await r.desk.describe();
    expect(text, contains('- dado «Dado» *: box'));
    expect(text, contains('* = the user\'s own'));
    expect(text, contains('Proposals waiting for the user: 0 of 5'));
  });

  test('propose mette da parte, senza toccare la stanza', () async {
    final r = room();
    final out = await r.desk.propose(
      opsJson: lamp,
      rationale: '  Una luce\ndavanti al Core  ',
      model: 'llamacpp · qwen',
    );
    expect(out.ok, isTrue, reason: out.text);
    expect(out.text, contains('Nothing changed'));
    final p = r.store.proposals.single;
    expect(isProposalId(p.id), isTrue);
    expect(p.rationale, 'Una luce davanti al Core');
    expect(p.model, 'llamacpp · qwen');
    expect(p.ops.single, isA<AddEntity>());
    // La stanza è quella di prima: niente salvato, niente da disegnare in più.
    expect(r.store.saved, isEmpty);
    expect(
      r.c.read(workspaceSceneProvider).scene.entities.keys,
      isNot(contains('lampada')),
    );
    expect(r.c.read(roomProposalsProvider).single.id, p.id);
  });

  test('una proposta che la stanza rifiuterebbe non si salva, e dice '
      'perché', () async {
    final r = room();
    Future<String> refused(String ops) async {
      final out = await r.desk.propose(opsJson: ops, rationale: '', model: '');
      expect(out.ok, isFalse, reason: ops);
      return out.text;
    }

    // Dentro il dado della persona.
    expect(
      await refused('[{"op":"add","id":"doppio","pos":[2.5,0.25,2.5]}]'),
      contains('the room would refuse it'),
    );
    // Un oggetto della persona non si tocca.
    expect(
      await refused('[{"op":"remove","id":"dado"}]'),
      contains('belongs to the user'),
    );
    expect(await refused('[{"op":"remove","id":"core"}]'), contains('user'));
    expect(await refused('non json'), contains('not valid JSON'));
    expect(r.store.proposals, isEmpty);
  });

  test('al massimo cinque proposte in attesa', () async {
    final r = room();
    for (var i = 0; i < kMaxPendingProposals; i++) {
      r.store.proposals.add(
        RoomProposal(
          id: 'pvecchia$i',
          rationale: '',
          model: '',
          createdAt: DateTime.utc(2026, 12, 9),
          ops: const [RemoveEntity('x')],
        ),
      );
    }
    final out = await r.desk.propose(opsJson: lamp, rationale: '', model: '');
    expect(out.ok, isFalse);
    expect(out.text, contains('already waiting'));
    expect(r.store.proposals, hasLength(kMaxPendingProposals));
  });

  test('in sola lettura non si propone', () async {
    final store = FakeWorkspaceStore(
      WorkspaceLoad(withDado(), readOnlyReason: ReadOnlyReason.newerSchema),
    );
    final c = ProviderContainer(
      overrides: [workspaceStoreProvider.overrideWithValue(store)],
    );
    addTearDown(c.dispose);
    final desk = c.read(Provider<RoomDesk>((ref) => ProviderRoomDesk(ref)));
    final out = await desk.propose(opsJson: lamp, rationale: '', model: '');
    expect(out.ok, isFalse);
    expect(out.text, contains('read-only'));
  });

  test('accettata diventa uno strato dell\'agente; spento sparisce, tolto '
      'non c\'è più; e l\'agente dopo la può spostare', () async {
    final r = room();
    await r.desk.propose(opsJson: lamp, rationale: 'Una luce', model: 'm');
    final p = r.store.proposals.single;
    final scene = r.c.read(workspaceSceneProvider.notifier);
    expect(await scene.acceptProposal(p), isEmpty);
    var view = r.c.read(workspaceSceneProvider);
    expect(view.scene.entities.keys, contains('lampada'));
    expect(view.agentLayers.single.id, p.id);
    expect(view.agentLayers.single.reason, 'Una luce');
    expect((view.agentLayers.single.origin as AgentOrigin).model, 'm');
    expect(r.store.saved.last.agentLayers.single.ops, hasLength(1));
    // Due volte no.
    expect(await scene.acceptProposal(p), isNotEmpty);
    // Annulla della persona non tocca il contributo dell'agente.
    expect(view.canUndo, isTrue);

    // Ora la lampada è dell'agente: una proposta nuova la può spostare.
    expect(scene.agentEditable, {'lampada'});
    final moved = await r.desk.propose(
      opsJson: '[{"op":"move","id":"lampada","pos":[1,0.25,3]}]',
      rationale: '',
      model: '',
    );
    expect(moved.ok, isTrue, reason: moved.text);

    expect(await scene.setLayerEnabled(p.id, false), isEmpty);
    view = r.c.read(workspaceSceneProvider);
    expect(view.scene.entities.keys, isNot(contains('lampada')));
    expect(view.agentLayers.single.enabled, isFalse);

    expect(await scene.setLayerEnabled(p.id, true), isEmpty);
    expect(await scene.dropLayer(p.id), isEmpty);
    view = r.c.read(workspaceSceneProvider);
    expect(view.agentLayers, isEmpty);
    expect(view.scene.entities.keys, isNot(contains('lampada')));
  });

  test('una proposta superata non entra: la persona ha messo qualcosa lì '
      'nel frattempo', () async {
    final r = room();
    await r.desk.propose(opsJson: lamp, rationale: '', model: '');
    final scene = r.c.read(workspaceSceneProvider.notifier);
    expect(
      await scene.applyUser(
        AddEntity(
          SceneEntity(
            id: 'vaso',
            components: const [
              Placement(pos: Vec3(0, 0.25, 3)),
              Shape(),
            ],
          ),
        ),
      ),
      isEmpty,
    );
    final issues = await scene.acceptProposal(r.store.proposals.single);
    expect(issues, isNotEmpty);
    expect(r.c.read(workspaceSceneProvider).agentLayers, isEmpty);
  });

  group('sul disco', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('room_proposals_'));
    tearDown(() => home.deleteSync(recursive: true));

    RoomProposal proposal(String id, int hour) => RoomProposal(
      id: id,
      rationale: 'r',
      model: 'm',
      createdAt: DateTime.utc(2026, 12, 9, hour),
      ops: const [RemoveEntity('x')],
    );

    test('le proposte si scrivono, si rileggono dalla più vecchia e si '
        'buttano; quello che non è una proposta si salta', () async {
      final store = WorkspaceStore(home: home.path);
      await store.saveProposal(proposal('pbbbbbbb', 12));
      await store.saveProposal(proposal('paaaaaaa', 14));
      final dir = Directory('${home.path}/.brainiac/workspace3d/proposals');
      File('${dir.path}/rotta.json').writeAsStringSync('{');
      File('${dir.path}/pcccccccc.json').writeAsStringSync('{"id": 1}');
      // Un file col nome di un'altra proposta dentro: non vale.
      File(
        '${dir.path}/pdddddddd.json',
      ).writeAsStringSync(File('${dir.path}/paaaaaaa.json').readAsStringSync());
      expect((await store.loadProposals()).map((p) => p.id), [
        'pbbbbbbb',
        'paaaaaaa',
      ]);
      await store.deleteProposal('pbbbbbbb');
      await store.deleteProposal('../../user');
      expect((await store.loadProposals()).map((p) => p.id), ['paaaaaaa']);
      // La stanza non è stata toccata.
      expect(
        File('${home.path}/.brainiac/workspace3d/user.json').existsSync(),
        isFalse,
      );
    });

    test('ogni stanza ha le sue proposte', () async {
      final store = WorkspaceStore(home: home.path);
      await store.forRoom('studio').saveProposal(proposal('paaaaaaa', 12));
      expect(await store.loadProposals(), isEmpty);
      expect(await store.forRoom('studio').loadProposals(), hasLength(1));
    });

    test('attraverso un collegamento non si legge e non si scrive', () async {
      final store = WorkspaceStore(home: home.path);
      final root = Directory('${home.path}/.brainiac/workspace3d')
        ..createSync(recursive: true);
      final elsewhere = Directory('${home.path}/altrove')..createSync();
      Link('${root.path}/proposals').createSync(elsewhere.path);
      expect(
        () => store.saveProposal(proposal('paaaaaaa', 12)),
        throwsA(isA<FileSystemException>()),
      );
      expect(await store.loadProposals(), isEmpty);
      expect(elsewhere.listSync(), isEmpty);
    });
  });
}
