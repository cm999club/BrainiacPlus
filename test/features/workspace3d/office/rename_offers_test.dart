import 'package:brainiac_plus/features/ai_assistant/controllers/agent_renames_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/rename_offers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:flutter_test/flutter_test.dart';

const rete7 = '/ws/rete7';

AgentRef sub(String id, [String path = rete7]) =>
    AgentRef(kind: AgentRefKind.project, projectPath: path, agentId: id);

SceneEntity station(String id, AgentRef ref) => SceneEntity(
  id: id,
  name: id,
  components: [
    const Placement(pos: Vec3(0, 0.9, 2.5)),
    Workstation(agent: ref, body: BodySpec.forAgent(ref)),
  ],
);

/// The team as the panel left it: the new ids are there, the old ones
/// gone.
ProjectAgentListing teamOf(List<String> ids) => ProjectAgentListing(
  projectExists: true,
  agents: [for (final id in ids) ProjectAgent(id: id, name: id)],
);

final team = {
  rete7: teamOf(['analisi', 'verifica', 'fonti']),
};

void main() {
  const rename = AgentRename(rete7, 'ricerca', 'analisi', 'Analisi');

  test('a workstation on «ricerca» gets one offer', () {
    final offers = renameOffers(
      [
        station('postazione', sub('ricerca')),
        SceneEntity(id: 'lampada', components: const [Placement()]),
      ],
      [rename],
      listings: team,
    );
    expect(offers, [const RenameOffer(entityId: 'postazione', rename: rename)]);
    expect(offers.single.blockedBy, isNull);
    expect(offers.single.to, sub('analisi'));
  });

  test('another workstation already on «analisi»: blocked by it', () {
    final offers = renameOffers(
      [
        station('postazione', sub('ricerca')),
        station('postazione-2', sub('analisi')),
      ],
      [rename],
      listings: team,
    );
    expect(offers, [
      const RenameOffer(
        entityId: 'postazione',
        rename: rename,
        blockedBy: 'postazione-2',
      ),
    ]);
  });

  test('a workstation of another project gets no offer', () {
    expect(
      renameOffers(
        [station('postazione', sub('ricerca', '/ws/altro'))],
        [rename],
        listings: team,
      ),
      isEmpty,
    );
  });

  test('the generalist is never renamed', () {
    expect(
      renameOffers(
        [
          station(
            'postazione',
            const AgentRef(kind: AgentRefKind.generalist, projectPath: rete7),
          ),
        ],
        [rename],
        listings: team,
      ),
      isEmpty,
    );
  });

  test('no renames, no offers; the order follows the entity ids', () {
    expect(
      renameOffers([station('p', sub('ricerca'))], const [], listings: team),
      isEmpty,
    );
    const other = AgentRename(rete7, 'test', 'verifica', 'Verifica');
    final offers = renameOffers(
      [station('b', sub('test')), station('a', sub('ricerca'))],
      [other, rename],
      listings: team,
    );
    expect([for (final o in offers) o.entityId], ['a', 'b']);
  });

  test('two renames from the same id: the latest wins, one offer', () {
    const later = AgentRename(rete7, 'ricerca', 'fonti', 'Fonti');
    final offers = renameOffers(
      [station('postazione', sub('ricerca'))],
      [rename, later],
      listings: team,
    );
    expect(offers, [const RenameOffer(entityId: 'postazione', rename: later)]);
  });

  test('the new subagent gone (deleted after the rename): no offer', () {
    expect(
      renameOffers(
        [station('postazione', sub('ricerca'))],
        [rename],
        listings: {
          rete7: teamOf(['verifica']),
        },
      ),
      isEmpty,
    );
  });

  test('the old id back (a new «Ricerca», a restored file): no offer, the '
      'workstation is seated again', () {
    expect(
      renameOffers(
        [station('postazione', sub('ricerca'))],
        [rename],
        listings: {
          rete7: teamOf(['analisi', 'ricerca']),
        },
      ),
      isEmpty,
    );
  });

  test('the project not read yet: no offer until it is', () {
    expect(
      renameOffers(
        [station('postazione', sub('ricerca'))],
        [rename],
        listings: const {},
      ),
      isEmpty,
    );
  });

  test('a task of the old id still in the queue: the offer waits for it', () {
    final offers = renameOffers(
      [station('postazione', sub('ricerca'))],
      [rename],
      listings: team,
      busy: {sub('ricerca')},
    );
    expect(offers, [
      const RenameOffer(entityId: 'postazione', rename: rename, busy: true),
    ]);
    expect(offers.single.canFollow, isFalse);
    expect(
      renameOffers(
        [station('postazione', sub('ricerca'))],
        [rename],
        listings: team,
      ).single.canFollow,
      isTrue,
    );
  });
}
