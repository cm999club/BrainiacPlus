import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/roster.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:flutter_test/flutter_test.dart';

const path = '/home/me/progetto';

AgentRef sub(String id, {String projectPath = path}) =>
    AgentRef(kind: AgentRefKind.project, projectPath: projectPath, agentId: id);

AgentRef generalist({String projectPath = path}) =>
    AgentRef(kind: AgentRefKind.generalist, projectPath: projectPath);

SceneEntity seat(String id, AgentRef ref) => SceneEntity(
  id: id,
  name: id,
  components: [
    const Placement(pos: Vec3(2.5, 0.9, 2.5)),
    Workstation(agent: ref, body: BodySpec.forAgent(ref)),
  ],
);

ResolvedScene sceneOf(List<SceneEntity> entities) {
  var s = WorkspaceState.empty;
  for (final e in entities) {
    s = s.withUserOp(AddEntity(e));
  }
  return resolve(s);
}

ProjectAgentListing listing(
  List<ProjectAgent> agents, {
  List<String> ignored = const [],
  bool exists = true,
}) => ProjectAgentListing(
  projectExists: exists,
  agents: agents,
  ignoredFiles: ignored,
);

const gameplay = ProjectAgent(id: 'gameplay', name: 'Gameplay');

void main() {
  test('una postazione il cui file si legge è seduta, con il suo agente', () {
    final seats = officeRoster(
      sceneOf([seat('postazione-1', sub('gameplay'))]),
      {
        path: listing([gameplay]),
      },
    );
    expect(seats, hasLength(1));
    final s = seats.single;
    expect(s.entityId, 'postazione-1');
    expect(s.ref, sub('gameplay'));
    expect(s.state, SeatState.seated);
    expect(s.agent, same(gameplay));
    expect(s.problems, isEmpty);
  });

  test('i problemi di un file letto restano visibili, ma resta seduta', () {
    const warned = ProjectAgent(
      id: 'gameplay',
      name: 'Gameplay',
      problems: ['campo sconosciuto, ignorato: colore'],
    );
    final s = officeRoster(sceneOf([seat('p', sub('gameplay'))]), {
      path: listing([warned]),
    }).single;
    expect(s.state, SeatState.seated);
    expect(s.problems, ['campo sconosciuto, ignorato: colore']);
  });

  test(
    'un file con l\'intestazione rotta è illeggibile, coi suoi problemi',
    () {
      final broken = ProjectAgent.parse('gameplay', '---\nname: [\n');
      expect(broken.readable, isFalse);
      final s = officeRoster(sceneOf([seat('p', sub('gameplay'))]), {
        path: listing([broken]),
      }).single;
      expect(s.state, SeatState.unreadable);
      expect(s.agent, same(broken));
      expect(s.problems, broken.problems);
      expect(s.problems, isNotEmpty);
    },
  );

  test('un file diventato collegamento è illeggibile, mai orfano', () {
    final s = officeRoster(sceneOf([seat('p', sub('gameplay'))]), {
      path: listing(const [], ignored: ['gameplay.md']),
    }).single;
    expect(s.state, SeatState.unreadable);
    expect(s.agent, isNull);
    expect(s.problems.single, contains('gameplay.md'));
  });

  test('un file rinominato o cancellato lascia la postazione orfana', () {
    const other = ProjectAgent(id: 'grafica', name: 'Grafica');
    final s = officeRoster(sceneOf([seat('p', sub('gameplay'))]), {
      path: listing([other], ignored: ['Gameplay.md']),
    }).single;
    expect(s.state, SeatState.orphan);
    expect(s.agent, isNull);
    expect(s.problems.single, contains('gameplay.md'));
  });

  test('il generalista è sempre seduto se il progetto esiste', () {
    final s = officeRoster(sceneOf([seat('p', generalist())]), {
      path: listing(const []),
    }).single;
    expect(s.state, SeatState.seated);
    expect(s.agent, isNull);
    expect(s.problems, isEmpty);
  });

  test('senza il progetto ogni postazione è orfana, generalista compreso', () {
    final seats = officeRoster(
      sceneOf([seat('a', generalist()), seat('b', sub('gameplay'))]),
      {path: listing(const [], exists: false)},
    );
    expect(seats.map((s) => s.state), [SeatState.orphan, SeatState.orphan]);
    for (final s in seats) {
      expect(s.problems.single, contains(path));
    }
  });

  test('un progetto non ancora letto non rende orfano nessuno', () {
    final s = officeRoster(
      sceneOf([seat('p', sub('gameplay'))]),
      const {},
    ).single;
    expect(s.state, SeatState.unreadable);
    expect(s.problems.single, contains('non ancora letti'));
  });

  test('solo le postazioni, in ordine di id, ognuna col suo progetto', () {
    const other = '/home/me/altro';
    final scene = sceneOf([
      seat('postazione-b', sub('gameplay')),
      SceneEntity(
        id: 'scrivania',
        components: const [Placement(pos: Vec3(-2.5, 0.25, -2.5))],
      ),
      seat('postazione-a', generalist(projectPath: other)),
      seat('postazione-c', sub('gameplay', projectPath: other)),
    ]);
    final seats = officeRoster(scene, {
      path: listing([gameplay]),
      other: listing(const []),
    });
    expect(seats.map((s) => s.entityId), [
      'postazione-a',
      'postazione-b',
      'postazione-c',
    ]);
    expect(seats.map((s) => s.state), [
      SeatState.seated,
      SeatState.seated,
      SeatState.orphan,
    ]);
  });

  test('un riferimento malformato è illeggibile, mai seduto', () {
    final bad = sub('gameplay', projectPath: 'relativo/progetto');
    final s = officeRoster(sceneOf([seat('p', bad)]), {
      'relativo/progetto': listing([gameplay]),
    }).single;
    expect(s.state, SeatState.unreadable);
    expect(s.agent, isNull);
    expect(s.problems, isNotEmpty);
  });
}
