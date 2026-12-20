// «Il mio catalogo» dal lato dello stato (piano 2026-11-12, task 7): si
// legge una volta, al primo bisogno; aggiungere, rinominare e togliere
// dicono il perché quando non si può.
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/data/personal_catalog.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/providers/personal_catalog_provider.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fake_workspace_store.dart';

void main() {
  final cube = SceneEntity(
    id: 'cubo',
    name: 'Cubo',
    components: const [
      Placement(pos: Vec3(2, 0.25, -1)),
      Shape(),
      Label3d('Libri'),
    ],
  );

  const ref = AgentRef(
    kind: AgentRefKind.project,
    projectPath: '/ws/rete7',
    agentId: 'ricerca',
  );

  late FakeWorkspaceStore store;
  late ProviderContainer c;

  setUp(() {
    store = FakeWorkspaceStore();
    c = ProviderContainer(
      overrides: [workspaceStoreProvider.overrideWithValue(store)],
    );
  });
  tearDown(() => c.dispose());

  PersonalCatalog notifier() => c.read(personalCatalogProvider.notifier);
  PersonalCatalogView view() => c.read(personalCatalogProvider);

  test('non si legge all\'avvio, si legge una volta sola', () async {
    expect(view().loaded, isFalse);
    expect(store.loadCatalogCalls, 0);
    await Future.wait([notifier().load(), notifier().load()]);
    await notifier().load();
    expect(store.loadCatalogCalls, 1);
    expect(view().loaded, isTrue);
    expect(view().loading, isFalse);
  });

  test('aggiunge col nome pulito e un id libero', () async {
    expect(await notifier().add(cube, '  Libreria\t'), isNull);
    expect(await notifier().add(cube, 'Libreria'), isNull);
    expect(view().items.map((i) => i.id), ['libreria', 'libreria-2']);
    expect(view().items.map((i) => i.name), ['Libreria', 'Libreria']);
    expect(view().items.first.entity.get<Label3d>(), const Label3d('Libri'));
    expect(
      view().items.first.entity.get<Placement>()!.pos,
      const Vec3(0, 0.25, 2.5),
    );
    expect(store.savedCatalogs.last, view().items);
  });

  test('un nome che non dice niente prende «creazione»', () async {
    expect(await notifier().add(cube, '!!!'), isNull);
    expect(view().items.single.id, 'creazione');
    expect(await notifier().add(cube, '   '), isNotNull);
  });

  test('una postazione non entra', () async {
    final station = SceneEntity(
      id: 'postazione',
      name: 'Ricerca',
      components: [Workstation(agent: ref, body: BodySpec.forAgent(ref))],
    );
    expect(await notifier().add(station, 'Ricerca'), contains('postazione'));
    expect(view().items, isEmpty);
    expect(store.savedCatalogs, isEmpty);
  });

  test('la ${kCatalogMax + 1}ª voce si rifiuta', () async {
    for (var i = 0; i < kCatalogMax; i++) {
      expect(await notifier().add(cube, 'C $i'), isNull);
    }
    expect(
      notifier().cannotAdd(),
      '«Il mio catalogo» è pieno (64): togline uno.',
    );
    expect(
      await notifier().add(cube, 'Una di troppo'),
      '«Il mio catalogo» è pieno (64): togline uno.',
    );
    expect(view().items, hasLength(kCatalogMax));
    expect(store.savedCatalogs.last, hasLength(kCatalogMax));
  });

  test('rinomina, toglie e rimette al suo posto', () async {
    await notifier().add(cube, 'A');
    await notifier().add(cube, 'B');
    await notifier().add(cube, 'C');
    expect(await notifier().rename('b', '  Bi '), isNull);
    expect(view().items[1].name, 'Bi');
    expect(view().items[1].entity.name, 'Bi');
    expect(view().items[1].id, 'b');

    final removed = view().items[1];
    expect(await notifier().remove('b'), isNull);
    expect(view().items.map((i) => i.id), ['a', 'c']);
    expect(await notifier().putBack(removed, 1), isNull);
    expect(view().items.map((i) => i.id), ['a', 'b', 'c']);
    expect(store.savedCatalogs.last.map((i) => i.id), ['a', 'b', 'c']);

    expect(await notifier().rename('manca', 'X'), isNotNull);
    expect(await notifier().remove('manca'), isNotNull);
    expect(await notifier().rename('a', '   '), isNotNull);
  });

  test('in sola lettura niente cambia, e il perché lo dice', () async {
    store.nextCatalog = const CatalogLoad(
      [],
      notices: ['«Il mio catalogo» è stato salvato da una versione più nuova.'],
      readOnly: true,
    );
    expect(await notifier().add(cube, 'A'), contains('sola lettura'));
    expect(view().readOnly, isTrue);
    expect(view().notices.single, contains('versione più nuova'));
    expect(store.savedCatalogs, isEmpty);
  });

  test('un salvataggio che non riesce non cambia niente', () async {
    await notifier().add(cube, 'A');
    store.nextCatalog = const CatalogLoad([], readOnly: true);
    final why = await notifier().add(cube, 'B');
    expect(why, startsWith('Non riesco a salvare «Il mio catalogo»'));
    expect(view().items.map((i) => i.id), ['a']);
  });
}
