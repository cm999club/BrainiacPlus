import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/data/share_file.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/guide/room_guide.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/office/workstation_parts.dart';
import 'package:brainiac_plus/features/workspace3d/providers/workspace_scene_provider.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../assets/glb_fixtures.dart';
import '../fake_workspace_store.dart';

SceneEntity box(String id, Vec3 pos) => SceneEntity(
  id: id,
  components: [
    Placement(pos: pos),
    const Shape(),
  ],
);

class _ThrowingStore extends FakeWorkspaceStore {
  @override
  Future<WorkspaceLoad> load() async => throw const FileSystemException(
    'Cannot open file',
    '/x',
    OSError('No space left on device', 28),
  );
}

class _FailingSave extends FakeWorkspaceStore {
  @override
  Future<void> save(WorkspaceState state) async =>
      throw const FileSystemException(
        'Cannot write',
        '/x',
        OSError('No space left on device', 28),
      );
}

class _SlowLoad extends FakeWorkspaceStore {
  final Future<WorkspaceLoad> gate;

  _SlowLoad(this.gate);

  @override
  Future<WorkspaceLoad> load() => gate;
}

class _FailingLog extends FakeWorkspaceStore {
  @override
  Future<void> log({
    required int seq,
    required String author,
    required String reason,
    required Map<String, Object?> event,
  }) async => throw const FileSystemException(
    'Cannot write',
    '/x',
    OSError('Permission denied', 13),
  );
}

void main() {
  const tiles = {'core', 'cpu'};

  test(
    'legge, risolve, disegna gli oggetti buoni e dice degli altri',
    () async {
      final state = WorkspaceState.empty
          .withUserOp(AddEntity(box('buono', const Vec3(2.5, 0.25, 2.5))))
          .withUserOp(AddEntity(box('fuori', const Vec3(9, 0.25, 0))))
          .withUserOp(const RemoveEntity('fantasma'));
      final store = FakeWorkspaceStore(
        WorkspaceLoad(
          state,
          notices: const ['Il file delle tue modifiche era rovinato'],
        ),
      );
      final c = WorkspaceSceneController(store, tiles);
      expect(c.state.loading, isTrue);
      await c.ready;

      expect(c.state.loading, isFalse);
      expect(c.state.drawable.map((e) => e.id), ['buono']);
      expect(c.state.notices, [
        'Il file delle tue modifiche era rovinato',
        contains('Non disegnato: «fuori»: esce dalla stanza'),
        contains('Modifica saltata: «fantasma» non c\'è'),
      ]);
    },
  );

  test('la causa della sola lettura arriva dallo store alla vista', () async {
    final c = WorkspaceSceneController(
      FakeWorkspaceStore(
        WorkspaceLoad(
          WorkspaceState.empty,
          readOnlyReason: ReadOnlyReason.newerSchema,
        ),
      ),
      tiles,
    );
    expect(c.state.readOnlyReason, isNull);
    await c.ready;
    expect(c.state.readOnlyReason, ReadOnlyReason.newerSchema);
    expect(c.state.readOnly, isTrue);
  });

  test(
    'una lettura che fallisce: stanza base, sola lettura, e lo dice',
    () async {
      final c = WorkspaceSceneController(_ThrowingStore(), tiles);
      await c.ready;
      expect(c.state.readOnly, isTrue);
      expect(c.state.readOnlyReason, ReadOnlyReason.unreadable);
      expect(c.state.drawable, isEmpty);
      expect(c.state.notices.single, contains('il disco è pieno'));
      final issues = await c.applyUser(
        AddEntity(box('a', const Vec3(2.5, 0.25, 2.5))),
      );
      expect(issues.single.message, readOnlyWords(ReadOnlyReason.unreadable));
    },
  );

  test('in sola lettura una modifica dice la causa, non solo «no»', () async {
    final c = WorkspaceSceneController(
      FakeWorkspaceStore(
        WorkspaceLoad(
          WorkspaceState.empty,
          readOnlyReason: ReadOnlyReason.newerSchema,
        ),
      ),
      tiles,
    );
    await c.ready;
    final issues = await c.applyUser(
      AddEntity(box('a', const Vec3(2.5, 0.25, 2.5))),
    );
    expect(issues.single.message, readOnlyWords(ReadOnlyReason.newerSchema));
  });

  test('una modifica mentre la stanza si carica: «un attimo», non «sola '
      'lettura»', () async {
    final gate = Completer<WorkspaceLoad>();
    final store = _SlowLoad(gate.future);
    final c = WorkspaceSceneController(store, tiles);
    expect(c.state.loading, isTrue);
    final issues = await c.applyUser(
      AddEntity(box('a', const Vec3(2.5, 0.25, 2.5))),
    );
    expect(
      issues.single.message,
      'La stanza si sta ancora caricando: un attimo.',
    );
    expect(store.saved, isEmpty);
    gate.complete(WorkspaceLoad(WorkspaceState.empty));
    await c.ready;
    expect(
      await c.applyUser(AddEntity(box('a', const Vec3(2.5, 0.25, 2.5)))),
      isEmpty,
    );
  });

  test('una modifica buona si salva e si scrive nella cronologia', () async {
    final store = FakeWorkspaceStore();
    final c = WorkspaceSceneController(store, tiles);
    await c.ready;
    final issues = await c.applyUser(
      AddEntity(box('lampada', const Vec3(2.5, 0.25, 2.5))),
      reason: 'prova',
    );
    expect(issues, isEmpty);
    expect(c.state.drawable.single.id, 'lampada');
    expect(store.saved.single.user.ops, hasLength(1));
    expect(store.logged.single['author'], 'user');
    expect(store.logged.single['reason'], 'prova');
  });

  test('una modifica sbagliata non si salva', () async {
    final store = FakeWorkspaceStore();
    final c = WorkspaceSceneController(store, tiles);
    await c.ready;
    final issues = await c.applyUser(const RemoveEntity('core'));
    expect(issues.single.message, contains('bloccato'));
    expect(store.saved, isEmpty);
    expect(store.logged, isEmpty);
  });

  test('troppi oggetti: si disegnano i primi 64 per id, non zero', () async {
    var state = WorkspaceState.empty;
    var n = 0;
    for (var x = 0; x < 13; x++) {
      for (var z = 0; z < 6; z++) {
        state = state.withUserOp(
          AddEntity(
            box(
              'o${n++}'.padLeft(3, '0'),
              Vec3(-3.6 + x * 0.6, 0.25, -3.6 + z * 0.6 + (z > 2 ? 3.6 : 0)),
            ),
          ),
        );
      }
    }
    final c = WorkspaceSceneController(
      FakeWorkspaceStore(WorkspaceLoad(state)),
      tiles,
    );
    await c.ready;
    expect(n, greaterThan(64));
    expect(c.state.drawable.length, 64);
    expect(c.state.notices, contains(contains('troppi oggetti')));
  });

  test('pannelli oltre il limite: se ne disegnano otto', () async {
    var state = WorkspaceState.empty;
    for (var i = 0; i < 10; i++) {
      state = state.withUserOp(
        AddEntity(
          SceneEntity(
            id: 'p$i',
            components: [
              // Due file da cinque sulla parete di fondo, senza toccarsi.
              Placement(pos: Vec3(-3 + (i % 5) * 1.5, i < 5 ? 2.4 : 1.2, -3.9)),
              const WallPanel('cpu', width: 1.2),
            ],
          ),
        ),
      );
    }
    final c = WorkspaceSceneController(
      FakeWorkspaceStore(WorkspaceLoad(state)),
      tiles,
    );
    await c.ready;
    expect(c.state.drawable, hasLength(8));
  });

  test('collegamenti oltre il limite: se ne disegnano sedici', () async {
    var state = WorkspaceState.empty;
    for (var i = 0; i < 18; i++) {
      state = state.withUserOp(
        AddEntity(
          SceneEntity(
            id: 'l${i.toString().padLeft(2, '0')}',
            components: [
              Placement(pos: Vec3(-3 + (i % 11) * 0.6, 0.25, i < 11 ? 3 : -3)),
              const Shape(),
              const DataBinding(
                source: BindingSource.cpu,
                target: BindingTarget.emissive,
              ),
            ],
          ),
        ),
      );
    }
    final c = WorkspaceSceneController(
      FakeWorkspaceStore(WorkspaceLoad(state)),
      tiles,
    );
    await c.ready;
    expect(c.state.drawable, hasLength(16));
    expect(c.state.drawable.last.id, 'l15');
    expect(c.state.notices, contains(contains('troppi collegamenti')));
  });

  test('di due oggetti che si compenetrano si tiene il primo, e uno '
      'scartato per altro non trascina via il vicino', () async {
    final state = WorkspaceState.empty
        .withUserOp(AddEntity(box('a', const Vec3(2.5, 0.25, 2.5))))
        .withUserOp(AddEntity(box('b', const Vec3(2.7, 0.25, 2.5))))
        .withUserOp(
          AddEntity(
            SceneEntity(
              id: 'c',
              components: [
                const Placement(pos: Vec3(-2.5, 0.25, 2.5)),
                const Shape(),
                Label3d('x' * 90),
              ],
            ),
          ),
        )
        .withUserOp(AddEntity(box('d', const Vec3(-2.3, 0.25, 2.5))));
    final c = WorkspaceSceneController(
      FakeWorkspaceStore(WorkspaceLoad(state)),
      tiles,
    );
    await c.ready;
    expect(c.state.drawable.map((e) => e.id), ['a', 'd']);
  });

  test('due modifiche insieme: la seconda vede la prima', () async {
    final store = FakeWorkspaceStore();
    final c = WorkspaceSceneController(store, tiles);
    await c.ready;
    final results = await Future.wait([
      c.applyUser(AddEntity(box('a', const Vec3(2.5, 0.25, 2.5)))),
      c.applyUser(AddEntity(box('b', const Vec3(2.6, 0.25, 2.5)))),
    ]);
    expect(results.first, isEmpty);
    expect(results.last.single.message, contains('si compenetra'));
    expect(store.saved, hasLength(1));
  });

  test(
    'un salvataggio che fallisce è un problema detto, e niente cambia',
    () async {
      final c = WorkspaceSceneController(_FailingSave(), tiles);
      await c.ready;
      final issues = await c.applyUser(
        AddEntity(box('a', const Vec3(2.5, 0.25, 2.5))),
      );
      expect(issues.single.message, contains('Non riesco a salvare'));
      expect(c.state.drawable, isEmpty);
    },
  );

  test(
    'una cronologia che non si scrive non annulla la modifica salvata',
    () async {
      final store = _FailingLog();
      final c = WorkspaceSceneController(store, tiles);
      await c.ready;
      final issues = await c.applyUser(
        AddEntity(box('a', const Vec3(2.5, 0.25, 2.5))),
      );
      expect(issues, isEmpty);
      expect(c.state.drawable.single.id, 'a');
      expect(
        c.state.notices,
        contains(contains('La cronologia delle modifiche non si scrive')),
      );
    },
  );

  test('lo stesso avviso tre volte è un avviso solo, «(3 volte)»', () async {
    final c = WorkspaceSceneController(_FailingLog(), tiles);
    await c.ready;
    for (final (id, x) in [('a', 2.5), ('b', -2.5), ('c', 0.5)]) {
      expect(
        await c.applyUser(AddEntity(box(id, Vec3(x, 0.25, 2.5)))),
        isEmpty,
      );
    }
    final log = [
      for (final n in c.state.notices)
        if (n.startsWith('La cronologia delle modifiche non si scrive')) n,
    ];
    expect(log, [
      'La cronologia delle modifiche non si scrive: non hai il permesso. La '
          'stanza si salva lo stesso. (3 volte)',
    ]);
  });

  test('un avviso visto una volta non ha il conto', () async {
    final c = WorkspaceSceneController(_FailingLog(), tiles);
    await c.ready;
    await c.applyUser(AddEntity(box('a', const Vec3(2.5, 0.25, 2.5))));
    expect(c.state.notices, [
      'La cronologia delle modifiche non si scrive: non hai il permesso. La '
          'stanza si salva lo stesso.',
    ]);
  });

  test('Annulla toglie l\'ultima modifica; senza modifiche lo dice', () async {
    final store = FakeWorkspaceStore();
    final c = WorkspaceSceneController(store, tiles);
    await c.ready;
    expect(c.state.canUndo, isFalse);
    expect((await c.undo()).single.message, contains('Niente da annullare'));
    await c.applyUser(AddEntity(box('a', const Vec3(2.5, 0.25, 2.5))));
    expect(c.state.canUndo, isTrue);
    expect(await c.undo(), isEmpty);
    expect(c.state.drawable, isEmpty);
    expect(c.state.canUndo, isFalse);
    expect(store.logged.last['event'], {'op': 'undo'});
  });

  test('Annulla non riporta un oggetto dove ora ce n\'è un altro', () async {
    // La persona sposta «b» da P a R; poi una proposta accettata
    // dell'agente mette una lampada in P. Annullare lo spostamento
    // rimetterebbe «b» dentro la lampada.
    const p = Vec3(2.5, 0.25, 2.5);
    final agent = SceneLayer(
      id: 'a1',
      origin: const AgentOrigin(runId: 'r', model: 'm'),
      ops: [AddEntity(box('lampada', p))],
    );
    final state = WorkspaceState(
      agentLayers: [agent],
      user: SceneLayer(
        id: 'user',
        origin: const UserOrigin(),
        ops: [
          AddEntity(box('b', const Vec3(-2.5, 0.25, 2.5))),
          const SetComponent('b', Placement(pos: p)),
          const SetComponent('b', Placement(pos: Vec3(-2.5, 0.25, -2.5))),
        ],
      ),
    );
    final store = FakeWorkspaceStore(WorkspaceLoad(state));
    final c = WorkspaceSceneController(store, tiles);
    await c.ready;
    expect(c.state.notices, isEmpty);
    final issues = await c.undo();
    expect(issues.single.message, contains('Annullare non si può'));
    expect(issues.single.message, contains('si compenetra'));
    expect(store.saved, isEmpty);
  });

  test('aggiungere dal Catalogo: id libero, primo posto libero', () async {
    final store = FakeWorkspaceStore();
    final c = WorkspaceSceneController(store, tiles);
    await c.ready;
    final cube = SceneEntity(
      id: 'cubo',
      name: 'Cubo',
      components: const [Shape()],
    );
    expect(await c.addEntity(cube), isEmpty);
    expect(await c.addEntity(cube), isEmpty);
    final ids = c.state.drawable.map((e) => e.id).toList();
    expect(ids, ['cubo', 'cubo-2']);
    final a = c.state.drawable[0].get<Placement>()!.pos;
    final b = c.state.drawable[1].get<Placement>()!.pos;
    expect(a, isNot(b));
    expect(a.y, closeTo(0.25, 1e-3));
  });

  test(
    'il secondo cubo si chiama «Cubo 2», la seconda postazione no',
    () async {
      final c = WorkspaceSceneController(FakeWorkspaceStore(), tiles);
      await c.ready;
      final cube = SceneEntity(
        id: 'cubo',
        name: 'Cubo',
        components: const [Shape()],
      );
      await c.addEntity(cube);
      await c.addEntity(cube);
      await c.addEntity(cube);
      final names = {
        for (final e in c.state.scene.entities.values)
          if (e.id != 'core') e.id: e.name,
      };
      expect(names, {'cubo': 'Cubo', 'cubo-2': 'Cubo 2', 'cubo-3': 'Cubo 3'});

      SceneEntity station(String project) => SceneEntity(
        id: 'postazione',
        name: 'Generalista',
        components: [
          Workstation(
            agent: AgentRef(
              kind: AgentRefKind.generalist,
              projectPath: '/p/$project',
            ),
            body: const BodySpec(),
          ),
        ],
      );
      expect(await c.addEntity(station('a')), isEmpty);
      expect(await c.addEntity(station('b')), isEmpty);
      // Il nome di una postazione è quello del suo agente: niente numero.
      expect(c.state.scene.entities['postazione-2']!.name, 'Generalista');
    },
  );

  test(
    'importare un .glb: libreria, modello letto, oggetto nella stanza',
    () async {
      final store = FakeWorkspaceStore();
      final c = WorkspaceSceneController(store, tiles);
      await c.ready;
      // Un cubo di 4 m: entra adattato a 1,5 m.
      final issues = await c.importModel(cubeGlb(side: 4), 'Grande_Cubo.glb');
      expect(issues, isEmpty);
      expect(c.state.library.single.name, 'Grande Cubo');
      final e = c.state.drawable.single;
      expect(e.id, 'grande-cubo');
      expect(e.name, 'Grande Cubo');
      final place = e.get<Placement>()!;
      expect(place.scale, closeTo(0.35, 1e-9));
      expect(place.pos.y, greaterThanOrEqualTo(0.7));
      expect(c.state.models, contains(e.get<MeshRef>()!.assetId));
      final box = aabbOf(e, assets: c.state.assetShapes)!;
      expect(box.min.y, greaterThanOrEqualTo(0));

      // Ricaricando, il modello si rilegge dalla libreria.
      final again = WorkspaceSceneController(
        store..next = WorkspaceLoad(store.saved.last),
        tiles,
      );
      await again.ready;
      expect(again.state.drawable.single.id, 'grande-cubo');
      expect(again.state.models, hasLength(1));
    },
  );

  test('aggiungere un oggetto con un modello della libreria che nessuno usa '
      '(una creazione del catalogo) lo legge prima di controllarlo', () async {
    final store = FakeWorkspaceStore();
    // Nella libreria, ma non letto da questo controller.
    final info = (await store.importAsset(cubeGlb(), 'Statua.glb')).info;
    final c = WorkspaceSceneController(store, tiles);
    await c.ready;
    expect(c.state.models, isEmpty);
    final issues = await c.addEntity(
      SceneEntity(
        id: 'statua',
        name: 'Statua',
        components: [
          const Placement(pos: Vec3(0, 0.5, 2.5)),
          MeshRef(info.id),
        ],
      ),
    );
    expect(issues, isEmpty);
    expect(c.state.models, contains(info.id));
    expect(c.state.scene.entities['statua']!.get<MeshRef>()!.assetId, info.id);
  });

  test(
    'un modello che non c\'è più: il perché, e niente nella stanza',
    () async {
      final store = FakeWorkspaceStore();
      final c = WorkspaceSceneController(store, tiles);
      await c.ready;
      final issues = await c.addEntity(
        SceneEntity(id: 'statua', components: [MeshRef('e' * 64)]),
      );
      expect(issues.single.message, 'Il modello non è nella libreria.');
      expect(store.saved, isEmpty);
    },
  );

  test('un .glb che non va: il perché, e niente nella stanza', () async {
    final store = FakeWorkspaceStore();
    final c = WorkspaceSceneController(store, tiles);
    await c.ready;
    final issues = await c.importModel(
      cubeGlb(
        extra: (j) => j['extensionsRequired'] = ['KHR_draco_mesh_compression'],
      ),
      'x.glb',
    );
    expect(issues.single.message, contains('senza compressione'));
    expect(c.state.drawable, isEmpty);
    expect(store.saved, isEmpty);
  });

  test('un modello sparito dalla libreria: avviso, non disegnato', () async {
    final sha = 'd' * 64;
    final store = FakeWorkspaceStore(
      WorkspaceLoad(
        WorkspaceState.empty.withUserOp(
          AddEntity(
            SceneEntity(
              id: 'm',
              components: [
                const Placement(pos: Vec3(2.5, 0.5, 2.5)),
                MeshRef(sha),
              ],
            ),
          ),
        ),
      ),
    );
    final c = WorkspaceSceneController(store, tiles);
    await c.ready;
    expect(c.state.drawable, isEmpty);
    expect(c.state.notices.join('\n'), contains('non è nella libreria'));
  });

  test(
    'tante modifiche: lo strato si compatta e resta sotto il tetto',
    () async {
      final store = FakeWorkspaceStore();
      final c = WorkspaceSceneController(store, tiles);
      await c.ready;
      await c.applyUser(AddEntity(box('a', const Vec3(2.5, 0.25, 2.5))));
      for (var i = 0; i < kCompactUserAbove + 5; i++) {
        await c.applyUser(
          SetComponent(
            'a',
            Placement(pos: Vec3(i.isEven ? 2.5 : 2.25, 0.25, 2.5)),
          ),
        );
      }
      expect(store.saved.last.user.ops.length, lessThan(kCompactUserAbove));
      expect(c.state.drawable.single.id, 'a');
      expect(c.state.canUndo, isTrue);
    },
  );

  test('slugFor e defaultPlacementFor', () {
    expect(slugFor('Lampada Città!', fallback: 'x'), 'lampada-citta');
    expect(slugFor('★★', fallback: 'modello'), 'modello');
    final p = defaultPlacementFor(
      SceneEntity(id: 'c', components: const [Shape()]),
      const {},
    );
    expect(p.pos, const Vec3(0, 0.25, 2.5));
    expect(p.scale, 1);
    // Una postazione si appoggia a terra col suo ingombro.
    final station = defaultPlacementFor(
      SceneEntity(
        id: 's',
        components: const [
          Workstation(
            agent: AgentRef(kind: AgentRefKind.generalist, projectPath: '/p'),
            body: BodySpec(),
          ),
        ],
      ),
      const {},
    );
    expect(station.pos, Vec3(0, kWorkstationSize.y / 2, 2.5));
  });

  test('postazioni oltre il tetto: se ne disegnano dodici, per id', () async {
    var state = WorkspaceState.empty;
    for (var i = 0; i < 14; i++) {
      state = state.withUserOp(
        AddEntity(
          SceneEntity(
            id: 'postazione-${i.toString().padLeft(2, '0')}',
            components: [
              Placement(
                pos: Vec3(-3.5 + (i % 7) * 0.8 + 0.4, 0.45, i < 7 ? -3.5 : 3.5),
                scale: 0.5,
              ),
              Workstation(
                agent: AgentRef(
                  kind: AgentRefKind.generalist,
                  projectPath: '/p/$i',
                ),
                body: const BodySpec(),
              ),
            ],
          ),
        ),
      );
    }
    final c = WorkspaceSceneController(
      FakeWorkspaceStore(WorkspaceLoad(state)),
      tiles,
    );
    await c.ready;
    expect(c.state.drawable, hasLength(12));
    expect(c.state.drawable.last.id, 'postazione-11');
    expect(c.state.notices, contains(contains('troppe postazioni: 14')));
  });

  test(
    'un modello che non si legge si prova una volta, l\'avviso una volta',
    () async {
      final sha = 'f' * 64;
      final store = FakeWorkspaceStore(
        WorkspaceLoad(
          WorkspaceState.empty.withUserOp(
            AddEntity(
              SceneEntity(
                id: 'm',
                components: [
                  const Placement(pos: Vec3(2.5, 0.5, 2.5)),
                  MeshRef(sha),
                ],
              ),
            ),
          ),
        ),
      );
      final c = WorkspaceSceneController(store, tiles);
      await c.ready;
      for (var i = 0; i < 3; i++) {
        await c.applyUser(AddEntity(box('b$i', Vec3(-2.5, 0.25, -2.5 + i))));
      }
      final model = c.state.notices.where(
        (n) => n.contains('Modello ffffffff'),
      );
      expect(model, hasLength(1));
      expect(store.readModelCalls, 1);
    },
  );

  test(
    'editEntity: tre passi rapidi sono tre passi, uno a vuoto nessuno',
    () async {
      final store = _SlowSave();
      final c = WorkspaceSceneController(store, tiles);
      await c.ready;
      await c.applyUser(AddEntity(box('a', const Vec3(1.5, 0.25, 2.5))));
      SceneOp step(SceneEntity e) {
        final p = e.get<Placement>()!;
        return SetComponent(
          e.id,
          Placement(pos: Vec3(p.pos.x + 0.25, p.pos.y, p.pos.z)),
        );
      }

      await Future.wait([
        c.editEntity('a', step),
        c.editEntity('a', step),
        c.editEntity('a', step),
      ]);
      expect(
        c.state.scene.entities['a']!.get<Placement>()!.pos.x,
        closeTo(2.25, 1e-9),
      );
      final before = store.saved.length;
      expect(
        await c.editEntity('a', (e) => SetComponent('a', e.get<Placement>()!)),
        isEmpty,
      );
      expect(store.saved.length, before);
      expect(
        (await c.editEntity('nope', step)).single.message,
        contains('non c\'è più'),
      );
    },
  );
  group('lotti', () {
    test('begin + 3 stage + commit: una modifica sola nello strato, tre '
        'oggetti nuovi, un Annulla li toglie tutti', () async {
      final store = FakeWorkspaceStore();
      final c = WorkspaceSceneController(store, tiles);
      await c.ready;
      final before = store.saved.length;

      final b = c.beginBatch('Tre cubi');
      for (var i = 0; i < 3; i++) {
        // Tutti chiedono lo stesso posto: il lotto li mette accanto.
        expect(c.stage(b, box('cubo', const Vec3(2.5, 0.25, 2.5))), isEmpty);
      }
      expect(b.ops, hasLength(3));
      expect([for (final o in b.ops) o.entityId], ['cubo', 'cubo-2', 'cubo-3']);
      // L'anteprima: le tre entità, già al loro posto, nessuna sovrapposta.
      final preview = c.previewOf(b);
      expect(preview.map((e) => e.id), ['cubo', 'cubo-2', 'cubo-3']);
      expect(preview.map((e) => e.name), ['', '', '']);
      final boxes = [for (final e in preview) aabbOf(e)!];
      expect(boxes[0].overlaps(boxes[1]), isFalse);
      expect(boxes[1].overlaps(boxes[2]), isFalse);
      // Niente si è scritto finché non si conferma.
      expect(store.saved, hasLength(before));
      expect(c.state.scene.entities.keys, ['core']);

      expect(await c.commitBatch(b, reason: 'prova'), isEmpty);
      expect(store.saved, hasLength(before + 1));
      expect(store.saved.last.user.ops, hasLength(1));
      final group = store.saved.last.user.ops.single as GroupOp;
      expect(group.label, 'Tre cubi');
      expect(group.ops, hasLength(3));
      expect(c.state.scene.entities.keys.toSet(), {
        'core',
        'cubo',
        'cubo-2',
        'cubo-3',
      });
      // Un'unica riga di cronologia per il lotto.
      expect(store.logged.last['event'], {
        'op': 'group',
        'label': 'Tre cubi',
        'count': 3,
      });

      expect(await c.undo(), isEmpty);
      expect(c.state.scene.entities.keys, ['core']);
    });

    test('una modifica in mezzo: «La stanza è cambiata…» e niente '
        'scritto', () async {
      final store = FakeWorkspaceStore();
      final c = WorkspaceSceneController(store, tiles);
      await c.ready;
      final b = c.beginBatch('Duplica 2 oggetti');
      expect(c.stage(b, box('a', const Vec3(2.5, 0.25, 2.5))), isEmpty);
      expect(
        await c.applyUser(AddEntity(box('z', const Vec3(-2.5, 0.25, 2.5)))),
        isEmpty,
      );
      final saved = store.saved.length;
      final issues = await c.commitBatch(b);
      expect(issues.map((i) => i.message), [
        'La stanza è cambiata mentre preparavo «Duplica 2 oggetti»: riprova.',
      ]);
      expect(store.saved, hasLength(saved));
      expect(c.state.scene.entities.containsKey('a'), isFalse);
    });

    test('un lotto vuoto non scrive niente', () async {
      final store = FakeWorkspaceStore();
      final c = WorkspaceSceneController(store, tiles);
      await c.ready;
      expect(await c.commitBatch(c.beginBatch('Niente')), isEmpty);
      expect(store.saved, isEmpty);
      expect(store.logged, isEmpty);
    });

    test('stageOp e il controllo sullo stato finale: togli tre, il quarto '
        'non c\'è e lo dice', () async {
      var state = WorkspaceState.empty;
      for (final (i, x) in [-2.5, 0.0, 2.5].indexed) {
        state = state.withUserOp(AddEntity(box('c$i', Vec3(x, 0.25, 2.5))));
      }
      final store = FakeWorkspaceStore(WorkspaceLoad(state));
      final c = WorkspaceSceneController(store, tiles);
      await c.ready;
      final b = c.beginBatch('Svuota la stanza');
      for (final id in ['c0', 'c1', 'c2']) {
        c.stageOp(b, RemoveEntity(id));
      }
      expect(await c.commitBatch(b), isEmpty);
      expect(c.state.scene.entities.keys, ['core']);
      final bad = c.beginBatch('Fantasma');
      c.stageOp(bad, const RemoveEntity('fantasma'));
      expect(await c.commitBatch(bad), isNotEmpty);
    });

    test('stage di una postazione: il nome resta quello dell\'agente, il '
        'posto chiesto si tiene', () async {
      final c = WorkspaceSceneController(FakeWorkspaceStore(), tiles);
      await c.ready;
      const ref = AgentRef(kind: AgentRefKind.generalist, projectPath: '/p');
      final b = c.beginBatch('Disponi');
      final station = SceneEntity(
        id: 'postazione',
        name: 'Generalista di p',
        components: [
          Placement(pos: Vec3(0, kWorkstationSize.y / 2, -2), rotY: 0),
          Workstation(agent: ref, body: BodySpec.forAgent(ref)),
        ],
      );
      expect(c.stage(b, station), isEmpty);
      final shown = c.previewOf(b).single;
      expect(shown.name, 'Generalista di p');
      expect(shown.get<Placement>()!.pos, Vec3(0, kWorkstationSize.y / 2, -2));
    });

    test('stage con delta: parte spostato, alla stessa distanza', () async {
      final c = WorkspaceSceneController(FakeWorkspaceStore(), tiles);
      await c.ready;
      final b = c.beginBatch('Spostati');
      expect(
        c.stage(
          b,
          box('a', const Vec3(1.13, 0.25, 2.5)),
          delta: const Vec3(0.5, 0, 0),
        ),
        isEmpty,
      );
      expect(
        c.previewOf(b).single.get<Placement>()!.pos,
        const Vec3(1.63, 0.25, 2.5),
      );
    });
  });

  group('file di condivisione', () {
    final glb = cubeGlb(side: 0.5);
    final glbId = sha256.convert(glb).toString();

    SceneEntity vase() => SceneEntity(
      id: 'vaso',
      name: 'Vaso',
      components: [
        const Placement(pos: Vec3(1, 0.25, 2.5)),
        MeshRef(glbId),
      ],
    );

    ShareRead shelf() => decodeShare(
      encodeShare(
        name: 'Scaffale',
        entities: [
          box('a', const Vec3(-1, 0.25, 2.5)),
          box('b', const Vec3(0, 0.25, 2.5)),
          vase(),
        ],
        models: {glbId: (name: 'Vaso', bytes: glb)},
      ),
    );

    test('prepareShare: anteprima di tre oggetti, niente scritto, nemmeno '
        'in libreria; importShare: un lotto, il modello in libreria, Annulla '
        'toglie gli oggetti e lascia il modello', () async {
      final store = FakeWorkspaceStore();
      final c = WorkspaceSceneController(store, tiles);
      await c.ready;

      final prep = c.prepareShare(shelf());
      expect(prep.issues, isEmpty);
      final p = prep.preview!;
      expect(p.name, 'Scaffale');
      expect(p.ghosts.map((e) => e.id), ['a', 'b', 'vaso']);
      expect(p.models.keys, [glbId]);
      expect(store.saved, isEmpty);
      expect(store.assets, isEmpty);
      expect(c.state.library, isEmpty);
      expect(c.state.scene.entities.keys, ['core']);

      expect(await c.importShare(p), isEmpty);
      expect(store.saved, hasLength(1));
      final group = store.saved.last.user.ops.single as GroupOp;
      expect(group.label, 'Metti «Scaffale»');
      expect(group.ops, hasLength(3));
      expect(group.ops.every((o) => o is AddEntity), isTrue);
      expect(store.assets.keys, [glbId]);
      expect(c.state.library.map((a) => a.id), [glbId]);
      expect(c.state.models.containsKey(glbId), isTrue);
      expect(c.state.drawable.map((e) => e.id).toSet(), {'a', 'b', 'vaso'});

      expect(await c.undo(), isEmpty);
      expect(c.state.scene.entities.keys, ['core']);
      expect(store.assets.keys, [glbId]);
    });

    test('prepareShare: nel posto già occupato il gruppo si sposta tutto '
        'insieme, alla stessa distanza', () async {
      var state = WorkspaceState.empty;
      state = state.withUserOp(AddEntity(box('x', const Vec3(-1, 0.25, 2.5))));
      final c = WorkspaceSceneController(
        FakeWorkspaceStore(WorkspaceLoad(state)),
        tiles,
      );
      await c.ready;
      final p = c.prepareShare(shelf()).preview!;
      final pos = [for (final g in p.ghosts) g.get<Placement>()!.pos];
      expect(pos[0], isNot(const Vec3(-1, 0.25, 2.5)));
      expect(pos[1].x - pos[0].x, closeTo(1, 1e-9));
      expect(pos[2].x - pos[0].x, closeTo(2, 1e-9));
      expect(p.ghosts.first.id, 'a');
    });

    test('prepareShare: un id già nella stanza si numera', () async {
      var state = WorkspaceState.empty;
      state = state.withUserOp(AddEntity(box('a', const Vec3(-2.5, 0.25, -2))));
      final c = WorkspaceSceneController(
        FakeWorkspaceStore(WorkspaceLoad(state)),
        tiles,
      );
      await c.ready;
      final p = c.prepareShare(shelf()).preview!;
      expect(p.ghosts.map((e) => e.id), ['a-2', 'b', 'vaso']);
    });

    test('prepareShare: un oggetto che nessuno spostamento sistema dice il '
        'suo perché, non «non c\'è posto»', () async {
      final c = WorkspaceSceneController(FakeWorkspaceStore(), tiles);
      await c.ready;
      final sunk = decodeShare(
        encodeShare(
          name: 'Affondato',
          entities: [box('giu', const Vec3(0, 0.1, 2.5))],
          models: const {},
        ),
      );
      final prep = c.prepareShare(sunk);
      expect(prep.preview, isNull);
      final direct = c.check(AddEntity(box('giu', const Vec3(0, 0.1, 2.5))));
      expect(direct, isNotEmpty);
      expect(prep.issues.map((i) => i.message), [
        for (final i in direct) i.message,
      ]);
    });

    test('prepareShare: posizioni enormi o infinite da un file scritto a '
        'mano sono un rifiuto che si legge, mai un errore', () async {
      final c = WorkspaceSceneController(FakeWorkspaceStore(), tiles);
      await c.ready;
      for (final raw in [
        '[1e308,0.25,2.5]',
        // jsonDecode legge 1e999 come infinito.
        '[1e999,0.25,2.5]',
      ]) {
        final json = utf8
            .decode(
              encodeShare(
                name: 'Lontano',
                entities: [
                  box('a', const Vec3(-1, 0.25, 2.5)),
                  box('b', const Vec3(0, 0.25, 2.5)),
                ],
                models: const {},
              ),
            )
            .replaceAll(RegExp(r'\[\s*-?[0-9.]+,\s*0\.25,\s*2\.5\s*\]'), raw);
        final read = decodeShare(Uint8List.fromList(utf8.encode(json)));
        expect(read.entities, hasLength(2), reason: raw);
        final prep = c.prepareShare(read);
        expect(prep.preview, isNull, reason: raw);
        expect(prep.issues, isNotEmpty, reason: raw);
      }
      expect(c.state.scene.entities.keys, ['core']);
    });

    test('prepareShare in sola lettura: il perché, niente anteprima', () async {
      final c = WorkspaceSceneController(
        FakeWorkspaceStore(
          WorkspaceLoad(
            WorkspaceState.empty,
            readOnlyReason: ReadOnlyReason.newerSchema,
          ),
        ),
        tiles,
      );
      await c.ready;
      final prep = c.prepareShare(shelf());
      expect(prep.preview, isNull);
      expect(prep.issues, isNotEmpty);
    });

    test('exportShare: l\'oggetto e il suo modello, letto dalla libreria; '
        'un modello che manca lo dice', () async {
      final store = FakeWorkspaceStore();
      final c = WorkspaceSceneController(store, tiles);
      await c.ready;
      expect(await c.importModel(glb, 'Vaso.glb'), isEmpty);

      final out = await c.exportShare('Vaso', [vase()]);
      expect(out.why, isNull);
      final read = decodeShare(out.bytes!);
      expect(read.entities, [vase()]);
      expect(read.models[glbId]!.bytes, glb);
      expect(read.models[glbId]!.name, 'Vaso');

      final missing = await c.exportShare('Altro', [
        SceneEntity(id: 'x', name: 'Altro', components: [MeshRef('a' * 64)]),
      ]);
      expect(missing.bytes, isNull);
      expect(
        missing.why,
        'Il modello di «Altro» non si legge (Il modello non è nella '
        'libreria.): non la esporto.',
      );
    });
  });
}

class _SlowSave extends FakeWorkspaceStore {
  @override
  Future<void> save(WorkspaceState state) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await super.save(state);
  }
}
