import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/dashboard/board/board_controller.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/roster.dart';
import 'package:brainiac_plus/features/workspace3d/providers/office_roster_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fake_workspace_store.dart';

const rete7 = '/ws/rete7';
const other = '/ws/verdeurbano';

AgentRef sub(String id, [String path = rete7]) =>
    AgentRef(kind: AgentRefKind.project, projectPath: path, agentId: id);

SceneEntity station(String id, AgentRef ref, double x) => SceneEntity(
  id: id,
  components: [
    Placement(pos: Vec3(x, 0.9, 2.5)),
    Workstation(agent: ref, body: BodySpec.forAgent(ref)),
  ],
);

void main() {
  test(
    'legge solo i progetti che hanno una postazione, e dice chi siede',
    () async {
      var state = WorkspaceState.empty;
      for (final e in [
        station('postazione', sub('gameplay'), -2.5),
        station('postazione-2', sub('sparito'), 2.5),
      ]) {
        state = state.withUserOp(AddEntity(e));
      }
      final read = <String>[];
      final container = ProviderContainer(
        overrides: [
          workspaceStoreProvider.overrideWithValue(
            FakeWorkspaceStore(WorkspaceLoad(state)),
          ),
          boardTileTypeIdsProvider.overrideWithValue(const {}),
          projectAgentsProvider.overrideWith((ref, path) async {
            read.add(path);
            return ProjectAgentListing(
              projectExists: true,
              agents: const [ProjectAgent(id: 'gameplay', name: 'Gameplay')],
            );
          }),
        ],
      );
      addTearDown(container.dispose);
      await container.read(workspaceSceneProvider.notifier).ready;

      // Prima della lettura: illeggibili, mai orfane.
      expect(
        container.read(officeRosterProvider).map((s) => s.state),
        everyElement(SeatState.unreadable),
      );
      await container.read(projectAgentsProvider(rete7).future);
      final seats = container.read(officeRosterProvider);
      expect(
        [for (final s in seats) s.state],
        [SeatState.seated, SeatState.orphan],
      );
      expect(seats.first.agent?.name, 'Gameplay');
      expect(read, [rete7]);
      expect(read, isNot(contains(other)));
    },
  );

  test('la tredicesima postazione si rifiuta alla posa, col perché', () async {
    final container = ProviderContainer(
      overrides: [
        workspaceStoreProvider.overrideWithValue(FakeWorkspaceStore()),
        boardTileTypeIdsProvider.overrideWithValue(const {}),
      ],
    );
    addTearDown(container.dispose);
    final scene = container.read(workspaceSceneProvider.notifier);
    await scene.ready;
    Future<List<Object>> place(int i) => scene.addEntity(
      SceneEntity(
        id: 'postazione',
        components: [
          Workstation(agent: sub('a$i'), body: BodySpec.forAgent(sub('a$i'))),
        ],
      ),
    );
    for (var i = 0; i < 12; i++) {
      expect(await place(i), isEmpty, reason: 'postazione $i');
    }
    final issues = await place(12);
    // Il perché che la persona legge è il primo: il tetto, non «si
    // compenetra» (spostarla non servirebbe).
    expect(issues.single.toString(), 'troppe postazioni: 13, al massimo 12.');
    expect(
      container
          .read(workspaceSceneProvider)
          .drawable
          .where((e) => e.get<Workstation>() != null),
      hasLength(12),
    );
  });
}
