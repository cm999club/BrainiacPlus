import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:brainiac_plus/features/workspace3d/scene/scene_ops.dart';
import 'package:brainiac_plus/features/workspace3d/scene/validator.dart';
import 'package:flutter_test/flutter_test.dart';

const tiles = {'core', 'cpu', 'gpu'};

SceneEntity obj(
  String id, {
  Vec3 pos = const Vec3(2.5, 0.25, 2.5),
  double scale = 1,
  double rotY = 0,
  Iterable<SceneComponent> extra = const [],
  bool shape = true,
}) => SceneEntity(
  id: id,
  components: [
    Placement(pos: pos, scale: scale, rotY: rotY),
    if (shape) const Shape(),
    ...extra,
  ],
);

List<String> issuesOf(
  List<SceneEntity> entities, {
  RendererCaps caps = kCanvasCaps,
  SceneBudgets budgets = const SceneBudgets(),
  Map<String, AssetShape> assets = const {},
}) {
  var s = WorkspaceState.empty;
  for (final e in entities) {
    s = s.withUserOp(AddEntity(e));
  }
  return validateScene(
    resolve(s),
    tileTypes: tiles,
    caps: caps,
    budgets: budgets,
    assets: assets,
  ).map((i) => i.toString()).toList();
}

Matcher hasIssue(String part) => contains(contains(part));

void main() {
  test('una stanza buona non ha problemi', () {
    expect(
      issuesOf([obj('a'), obj('b', pos: const Vec3(-2.5, 0.25, 2.5))]),
      isEmpty,
    );
    expect(issuesOf(const []), isEmpty);
  });

  test('numeri non finiti', () {
    expect(
      issuesOf([obj('a', pos: const Vec3(double.nan, 0, 0))]),
      hasIssue('numeri non validi'),
    );
    expect(
      issuesOf([obj('a', rotY: double.infinity)]),
      hasIssue('numeri non validi'),
    );
  });

  test('scala fra 0,05 e 4', () {
    expect(issuesOf([obj('a', scale: 0.01)]), hasIssue('scala'));
    expect(issuesOf([obj('a', scale: 5)]), hasIssue('scala'));
  });

  test('dentro la stanza', () {
    expect(
      issuesOf([obj('a', pos: const Vec3(4.5, 0.25, 0))]),
      hasIssue('esce dalla stanza'),
    );
    expect(
      issuesOf([obj('a', pos: const Vec3(2.5, 0.1, 2.5))]),
      hasIssue('esce dalla stanza'),
    );
    expect(
      issuesOf([obj('a', pos: const Vec3(2.5, 3.1, 2.5))]),
      hasIssue('esce dalla stanza'),
    );
    // Ruotato di 45°, un box di 0,5 m occupa ~0,71 m: a 3,7 tocca la parete.
    expect(
      issuesOf([obj('a', pos: const Vec3(3.7, 0.25, 0), rotY: 0.785)]),
      hasIssue('esce'),
    );
  });

  test('un piano appena sopra il pavimento sta nella stanza', () {
    expect(
      issuesOf([
        SceneEntity(
          id: 'tappeto',
          components: const [
            Placement(pos: Vec3(0, 0.005, 2.4)),
            Shape(shape: ShapeKind.plane, size: Vec3(2.4, 0, 1.4)),
          ],
        ),
      ]),
      isEmpty,
    );
  });

  test('lontano dal Core', () {
    expect(
      issuesOf([obj('a', pos: const Vec3(0.5, 1.4, 0))]),
      hasIssue('troppo vicino al Core'),
    );
  });

  test('niente compenetrazioni senza z-buffer; con lo z-buffer sì', () {
    final two = [obj('a'), obj('b', pos: const Vec3(2.7, 0.25, 2.5))];
    expect(issuesOf(two), hasIssue('si compenetra con «a»'));
    expect(
      issuesOf(two, caps: const RendererCaps(depthBuffer: true, meshes: false)),
      isEmpty,
    );
    // Toccarsi non è compenetrarsi.
    expect(
      issuesOf([obj('a'), obj('b', pos: const Vec3(3.0, 0.25, 2.5))]),
      isEmpty,
    );
  });

  test('limiti della stanza: oggetti e pannelli', () {
    final many = [
      for (var i = 0; i < 3; i++) obj('o$i', pos: Vec3(-3 + i * 0.6, 0.25, 3)),
    ];
    expect(
      issuesOf(many, budgets: const SceneBudgets(entities: 2)),
      hasIssue('troppi oggetti: 3, al massimo 2'),
    );
    final panels = [
      for (var i = 0; i < 2; i++)
        obj(
          'p$i',
          pos: Vec3(-3 + i * 0.6, 1.5, -3.5),
          shape: false,
          extra: const [WallPanel('cpu')],
        ),
    ];
    expect(
      issuesOf(panels, budgets: const SceneBudgets(panels: 1)),
      hasIssue('troppi pannelli'),
    );
  });

  test('scritte: al massimo 80 caratteri, niente a capo', () {
    expect(
      issuesOf([
        obj('a', extra: [Label3d('x' * 81)]),
      ]),
      hasIssue('80 caratteri'),
    );
    expect(
      issuesOf([
        obj('a', extra: const [Label3d('a\nb')]),
      ]),
      hasIssue('caratteri di controllo'),
    );
    expect(
      issuesOf([
        SceneEntity(
          id: 'a',
          name: 'x\ty',
          components: [
            const Placement(pos: Vec3(2.5, 0.25, 2.5)),
            const Shape(),
          ],
        ),
      ]),
      hasIssue('il nome'),
    );
  });

  test('pannelli: solo widget della plancia, mai il Core', () {
    final bad = obj(
      'p',
      pos: const Vec3(0, 1.5, -3.7),
      shape: false,
      extra: const [WallPanel('meteo')],
    );
    expect(
      issuesOf([bad]),
      hasIssue('«meteo» non è un widget della plancia. Disponibili: cpu, gpu'),
    );
    final core = obj(
      'p',
      pos: const Vec3(0, 1.5, -3.7),
      shape: false,
      extra: const [WallPanel('core')],
    );
    expect(issuesOf([core]), hasIssue('non è un widget'));
    final wide = obj(
      'p',
      pos: const Vec3(0, 1.5, -3.7),
      shape: false,
      extra: const [WallPanel('cpu', width: 9)],
    );
    expect(issuesOf([wide]), hasIssue('largo fra 0,3 e 4'));
  });

  test('modelli 3D: impronta sha256, nella libreria, disegno capace', () {
    final sha = 'a' * 64;
    final lib = {sha: const AssetShape(Vec3(1, 1, 1), 12)};
    final mesh = obj(
      'm',
      pos: const Vec3(2.5, 0.5, 2.5),
      shape: false,
      extra: [MeshRef(sha)],
    );
    expect(issuesOf([mesh]), hasIssue('non è nella libreria'));
    expect(issuesOf([mesh], assets: lib), isEmpty);
    expect(
      issuesOf(
        [mesh],
        assets: lib,
        caps: const RendererCaps(depthBuffer: false, meshes: false),
      ),
      hasIssue('non sa fare i modelli'),
    );
    expect(
      issuesOf([
        obj('m', extra: const [MeshRef('../x')]),
      ]),
      hasIssue('riferimento al suo modello'),
    );
  });

  test('un modello occupa le misure del suo file, per la sua scala', () {
    final sha = 'b' * 64;
    final lib = {sha: const AssetShape(Vec3(2, 1, 0.5), 12)};
    final e = obj(
      'm',
      pos: const Vec3(2.5, 0.5, 2.5),
      scale: 0.5,
      shape: false,
      extra: [MeshRef(sha)],
    );
    final box = aabbOf(e, assets: lib)!;
    expect(box.max.x - box.min.x, closeTo(1, 1e-9));
    expect(box.max.y - box.min.y, closeTo(0.5, 1e-9));
    // Senza libreria: il cubo segnaposto.
    expect(aabbOf(e)!.max.x - aabbOf(e)!.min.x, closeTo(0.25, 1e-9));
    // Grande come la stanza: esce.
    final huge = {sha: const AssetShape(Vec3(30, 1, 1), 12)};
    expect(issuesOf([e], assets: huge), hasIssue('esce dalla stanza'));
  });

  test('i triangoli dei modelli hanno un tetto per tutta la stanza', () {
    final sha = 'c' * 64;
    final lib = {sha: const AssetShape(Vec3(0.5, 0.5, 0.5), 15000)};
    SceneEntity m(String id, double x) =>
        obj(id, pos: Vec3(x, 0.25, 2.5), shape: false, extra: [MeshRef(sha)]);
    expect(issuesOf([m('a', -2), m('b', 0)], assets: lib), isEmpty);
    expect(
      issuesOf([m('a', -2), m('b', 0), m('c', 2)], assets: lib),
      hasIssue('troppi triangoli'),
    );
    // Una forma vince sul modello: niente triangoli del file.
    expect(
      issuesOf([
        m('a', -2),
        m('b', 0),
        obj('c', pos: const Vec3(2, 0.25, 2.5), extra: [MeshRef(sha)]),
      ], assets: lib),
      isEmpty,
    );
  });

  test('forme, luce e collegamenti', () {
    expect(
      issuesOf([
        SceneEntity(
          id: 'a',
          components: const [
            Placement(pos: Vec3(2.5, 0.25, 2.5)),
            Shape(size: Vec3(0, 1, 1)),
          ],
        ),
      ]),
      hasIssue('misure della forma'),
    );
    expect(
      issuesOf([
        obj('a', extra: const [Finish(emissive: 2)]),
      ]),
      hasIssue('luce propria'),
    );
    expect(
      issuesOf([
        obj(
          'a',
          extra: const [
            DataBinding(
              source: BindingSource.cpu,
              target: BindingTarget.scaleY,
              min: 5,
              max: 5,
            ),
          ],
        ),
      ]),
      hasIssue('min < max'),
    );
    // Un tipo sconosciuto si tiene, non si rimprovera.
    expect(
      issuesOf([
        obj(
          'a',
          extra: const [
            UnknownComponent('x', {'kind': 'x'}),
          ],
        ),
      ]),
      isEmpty,
    );
    // Un id non valido arrivato da un file.
    expect(issuesOf([obj('Brutto')]), hasIssue('id non valido'));
  });

  group('validateOps', () {
    test('l\'agente non tocca il Core né la stanza base', () {
      final i = validateOps(
        WorkspaceState.empty,
        const [RemoveEntity('core'), SetComponent('room.floor', Label3d('x'))],
        fromAgent: true,
        tileTypes: tiles,
      );
      expect(i.map((e) => e.toString()), everyElement(contains('è bloccato')));
      expect(i, hasLength(2));
    });

    test('troppe modifiche in una proposta', () {
      final ops = [
        for (var i = 0; i < 25; i++)
          AddEntity(
            obj(
              'o$i',
              pos: Vec3(-3.5 + (i % 12) * 0.6, 0.25 + (i ~/ 12) * 0.6, 3.5),
            ),
          ),
      ];
      expect(
        validateOps(
          WorkspaceState.empty,
          ops,
          fromAgent: true,
          tileTypes: tiles,
        ).map((e) => '$e'),
        contains(
          contains('troppe modifiche in una proposta: 25, al massimo 24'),
        ),
      );
      // La persona non ha questo limite.
      expect(
        validateOps(
          WorkspaceState.empty,
          ops,
          fromAgent: false,
          tileTypes: tiles,
        ),
        isEmpty,
      );
    });

    test('un id non valido, una modifica su un oggetto che non c\'è', () {
      expect(
        validateOps(
          WorkspaceState.empty,
          [AddEntity(obj('Lampada'))],
          fromAgent: true,
          tileTypes: tiles,
        ).single.message,
        contains('id non valido'),
      );
      expect(
        validateOps(
          WorkspaceState.empty,
          const [SetComponent('fantasma', Label3d('x'))],
          fromAgent: true,
          tileTypes: tiles,
        ).single.message,
        contains('«fantasma» non c\'è'),
      );
    });

    test('rimprovera solo quello che la proposta causa', () {
      // Nella stanza c'è già un problema (scritta troppo lunga su «vecchio»).
      final state = WorkspaceState.empty.withUserOp(
        AddEntity(obj('vecchio', extra: [Label3d('x' * 90)])),
      );
      final ok = validateOps(
        state,
        [AddEntity(obj('nuovo', pos: const Vec3(-2.5, 0.25, 2.5)))],
        fromAgent: true,
        tileTypes: tiles,
      );
      expect(ok, isEmpty);
      final clash = validateOps(
        state,
        [AddEntity(obj('nuovo', pos: const Vec3(2.6, 0.25, 2.5)))],
        fromAgent: true,
        tileTypes: tiles,
      );
      expect(clash.single.toString(), contains('nuovo'));
    });
  });

  test('Aabb', () {
    const a = Aabb(Vec3(0, 0, 0), Vec3(1, 1, 1));
    expect(a.distanceTo(const Vec3(0.5, 0.5, 0.5)), 0);
    expect(a.distanceTo(const Vec3(3, 0.5, 0.5)), 2);
    expect(a.center, const Vec3(0.5, 0.5, 0.5));
    expect(aabbOf(obj('a', pos: const Vec3(double.nan, 0, 0))), isNull);
    final placeholder = aabbOf(
      SceneEntity(id: 'p', components: const [Placement()]),
    )!;
    expect(
      placeholder.max.x - placeholder.min.x,
      closeTo(kPlaceholderSize, 1e-9),
    );
  });

  group('colpe giuste', () {
    test('togliere da una stanza già oltre il limite si può', () {
      var s = WorkspaceState.empty;
      for (var i = 0; i < 3; i++) {
        s = s.withUserOp(
          AddEntity(obj('o$i', pos: Vec3(-3 + i * 0.6, 0.25, 3))),
        );
      }
      const tight = SceneBudgets(entities: 2);
      expect(
        validateOps(
          s,
          const [RemoveEntity('o0')],
          fromAgent: false,
          tileTypes: tiles,
          budgets: tight,
        ),
        isEmpty,
      );
      expect(
        validateOps(
          s,
          [AddEntity(obj('o9', pos: const Vec3(3, 0.25, -3)))],
          fromAgent: true,
          tileTypes: tiles,
          budgets: tight,
        ).map((i) => i.budget),
        contains(SceneBudget.entities),
      );
    });

    test(
      'una compenetrazione che c\'era già non blocca un cambio di colore',
      () {
        final s = WorkspaceState.empty
            .withUserOp(AddEntity(obj('a')))
            .withUserOp(AddEntity(obj('b', pos: const Vec3(2.7, 0.25, 2.5))));
        expect(
          validateOps(
            s,
            const [SetComponent('b', Finish(token: HudToken.amber))],
            fromAgent: false,
            tileTypes: tiles,
          ),
          isEmpty,
        );
        // Una compenetrazione nuova invece sì.
        expect(
          validateOps(
            s,
            [AddEntity(obj('c', pos: const Vec3(2.6, 0.25, 2.6)))],
            fromAgent: false,
            tileTypes: tiles,
          ),
          isNotEmpty,
        );
      },
    );

    test('cinquantamila oggetti minuscoli non bloccano il controllo', () {
      var s = WorkspaceState.empty;
      final ops = <SceneOp>[];
      for (var i = 0; i < 5000; i++) {
        ops.add(
          AddEntity(
            SceneEntity(
              id: 'o$i',
              components: [
                Placement(
                  pos: Vec3(
                    -3.9 + (i % 70) * 0.11,
                    0.05 + (i ~/ 70) * 0.04,
                    3.9,
                  ),
                  scale: 0.05,
                ),
                const Shape(size: Vec3(0.01, 0.01, 0.01)),
              ],
            ),
          ),
        );
      }
      s = WorkspaceState(
        user: SceneLayer(id: 'user', origin: const UserOrigin(), ops: ops),
      );
      final watch = Stopwatch()..start();
      final issues = validateScene(resolve(s), tileTypes: tiles);
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(issues.map((i) => i.budget), contains(SceneBudget.entities));
    });
  });

  group('collegamenti vivi', () {
    const ricerca = AgentRef(
      kind: AgentRefKind.project,
      projectPath: '/ws/rete7',
      agentId: 'ricerca',
    );
    const cpuGlow = DataBinding(
      source: BindingSource.cpu,
      target: BindingTarget.emissive,
    );
    SceneEntity station({bool bound = false}) => SceneEntity(
      id: 'postazione',
      components: [
        const Placement(pos: Vec3(-2.5, 0.9, 2.5)),
        Workstation(agent: ricerca, body: BodySpec.forAgent(ricerca)),
        if (bound) cpuGlow,
      ],
    );
    const text =
        '«postazione»: una postazione mostra già lo stato del suo agente: '
        'niente collegamenti.';

    test('niente collegamenti su una postazione', () {
      expect(issuesOf([station()]), isEmpty);
      expect(issuesOf([station(bound: true)]), [text]);
      final s = WorkspaceState.empty.withUserOp(AddEntity(station()));
      expect(
        validateOps(
          s,
          const [SetComponent('postazione', cpuGlow)],
          fromAgent: false,
          tileTypes: tiles,
        ).map((i) => i.toString()),
        [text],
      );
    });

    List<SceneEntity> lamps(int n) => [
      for (var i = 0; i < n; i++)
        obj(
          'l$i',
          pos: Vec3(-3 + (i % 11) * 0.6, 0.25, i < 11 ? 3 : -3),
          extra: const [cpuGlow],
        ),
    ];

    test('al massimo 16 collegamenti (SceneBudget.bindings)', () {
      expect(const SceneBudgets().bindings, 16);
      expect(issuesOf(lamps(16)), isEmpty);
      expect(issuesOf(lamps(17)), ['troppi collegamenti: 17, al massimo 16.']);
      var s = WorkspaceState.empty;
      for (final e in lamps(17)) {
        s = s.withUserOp(AddEntity(e));
      }
      expect(validateScene(resolve(s), tileTypes: tiles).map((i) => i.budget), [
        SceneBudget.bindings,
      ]);
    });

    test('il limite si rimprovera a chi collega, non a chi scollega', () {
      var s = WorkspaceState.empty;
      for (final e in lamps(17)) {
        s = s.withUserOp(AddEntity(e));
      }
      expect(
        validateOps(
          s,
          const [RemoveComponent('l0', DataBinding.kindName)],
          fromAgent: false,
          tileTypes: tiles,
        ),
        isEmpty,
      );
      var full = WorkspaceState.empty;
      for (final e in lamps(16)) {
        full = full.withUserOp(AddEntity(e));
      }
      full = full.withUserOp(
        AddEntity(obj('extra', pos: const Vec3(-3, 0.25, -1.5))),
      );
      expect(
        validateOps(
          full,
          const [SetComponent('extra', cpuGlow)],
          fromAgent: false,
          tileTypes: tiles,
        ).map((i) => i.budget),
        [SceneBudget.bindings],
      );
    });
  });

  group('quanto della stanza è usato', () {
    test('usageOf conta oggetti (senza il Core), postazioni e triangoli', () {
      final mesh = 'a' * 64;
      var s = WorkspaceState.empty;
      for (final e in [
        obj('cubo'),
        SceneEntity(
          id: 'postazione',
          components: [
            const Placement(pos: Vec3(-2.5, 0.9, 2.5)),
            Workstation(
              agent: const AgentRef(
                kind: AgentRefKind.generalist,
                projectPath: '/ws/a',
              ),
              body: BodySpec.forAgent(
                const AgentRef(
                  kind: AgentRefKind.generalist,
                  projectPath: '/ws/a',
                ),
              ),
            ),
          ],
        ),
        SceneEntity(
          id: 'modello',
          components: [
            const Placement(pos: Vec3(0, 0, -3)),
            MeshRef(mesh),
          ],
        ),
      ]) {
        s = s.withUserOp(AddEntity(e));
      }
      final u = usageOf(resolve(s), {
        mesh: const AssetShape(Vec3(1, 1, 1), 1200),
      });
      expect(u, (objects: 3, stations: 1, triangles: 1200));
    });

    test('usageLine dice ogni limite col suo tetto', () {
      expect(
        usageLine((objects: 9, stations: 3, triangles: 12000)),
        'Postazioni 3 di 12 · oggetti 9 di 64 · triangoli 12 000 di 40 000',
      );
      expect(
        usageLine((objects: 0, stations: 0, triangles: 0)),
        'Postazioni 0 di 12 · oggetti 0 di 64 · triangoli 0 di 40 000',
      );
      expect(
        usageLine(
          (objects: 1, stations: 0, triangles: 999),
          const SceneBudgets(entities: 2, workstations: 1, meshTriangles: 1000),
        ),
        'Postazioni 0 di 1 · oggetti 1 di 2 · triangoli 999 di 1 000',
      );
    });

    test('groupedNumber separa le migliaia con uno spazio', () {
      expect(groupedNumber(0), '0');
      expect(groupedNumber(999), '999');
      expect(groupedNumber(9000), '9 000');
      expect(groupedNumber(1234567), '1 234 567');
      expect(groupedNumber(-8000), '-8 000');
    });
  });

  group('rename', () {
    const ricerca = AgentRef(
      kind: AgentRefKind.project,
      projectPath: '/ws/rete7',
      agentId: 'ricerca',
    );
    final station = SceneEntity(
      id: 'postazione',
      components: [
        const Placement(pos: Vec3(-2.5, 0.9, 2.5)),
        Workstation(agent: ricerca, body: BodySpec.forAgent(ricerca)),
      ],
    );
    final state = WorkspaceState.empty
        .withUserOp(AddEntity(obj('cubo')))
        .withUserOp(AddEntity(station));

    test('un nome che cleanName non lascia passare non è valido', () {
      for (final bad in ['', '   ', 'a\nb', 'tab\t', 'x' * 81, ' Faro']) {
        final i = validateOps(
          state,
          [RenameEntity('cubo', bad)],
          fromAgent: false,
          tileTypes: tiles,
        );
        expect(
          i.map((e) => '$e'),
          contains(contains('nome non valido')),
          reason: '«$bad»',
        );
      }
      expect(
        validateOps(
          state,
          const [RenameEntity('cubo', 'Faro')],
          fromAgent: false,
          tileTypes: tiles,
        ),
        isEmpty,
      );
    });

    test('un oggetto che non c\'è', () {
      expect(
        validateOps(
          state,
          const [RenameEntity('fantasma', 'Faro')],
          fromAgent: false,
          tileTypes: tiles,
        ).single.message,
        contains('«fantasma» non c\'è'),
      );
    });

    test('l\'agente non rinomina postazioni, il resto sì', () {
      final before = resolve(state);
      expect(
        touchesWorkstation(const RenameEntity('postazione', 'Io'), before),
        isTrue,
      );
      expect(
        touchesWorkstation(const RenameEntity('cubo', 'Faro'), before),
        isFalse,
      );
      expect(
        validateOps(
          state,
          const [RenameEntity('postazione', 'Io')],
          fromAgent: true,
          tileTypes: tiles,
        ).single.message,
        contains('postazione dell\'ufficio'),
      );
      // Lo strato dell'agente sta sotto la persona: rinomina quello che
      // c'è sotto di sé, cioè un oggetto di un altro strato dell'agente.
      final fromAgentLayer = WorkspaceState.empty.accept(
        SceneLayer(
          id: 'a1',
          origin: const AgentOrigin(runId: 'r1', model: 'llamacpp · qwen'),
          ops: [AddEntity(obj('cubo'))],
        ),
      );
      expect(
        validateOps(
          fromAgentLayer,
          const [RenameEntity('cubo', 'Faro')],
          fromAgent: true,
          tileTypes: tiles,
        ),
        isEmpty,
      );
    });
  });
}
