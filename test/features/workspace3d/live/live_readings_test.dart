import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/live/live_readings.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/office/body_spec.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:flutter_test/flutter_test.dart';

const ricerca = AgentRef(
  kind: AgentRefKind.project,
  projectPath: '/ws/rete7',
  agentId: 'ricerca',
);

DataBinding defaults(BindingSource s, BindingTarget t) => DataBinding(
  source: s,
  target: t,
  min: kBindingDefaults[s]!.min,
  max: kBindingDefaults[s]!.max,
);

SceneEntity bound(String id, DataBinding b) => SceneEntity(
  id: id,
  components: [
    const Placement(pos: Vec3(2.5, 0.25, 2.5)),
    const Shape(),
    b,
  ],
);

void main() {
  group('bindingLook', () {
    test('cpu 42 su 0–100: livello 4, «CPU 40 %»', () {
      final look = bindingLook(
        const DataBinding(
          source: BindingSource.cpu,
          target: BindingTarget.emissive,
        ),
        const LiveReadings(cpu: 42),
      );
      expect(look.level, 4);
      expect(look.words, 'CPU 40 %');
      expect(look.target, BindingTarget.emissive);
    });

    test('gpu che non si legge: nessun livello, e lo dice', () {
      final look = bindingLook(
        defaults(BindingSource.gpu, BindingTarget.scaleY),
        const LiveReadings(),
      );
      expect(look.level, isNull);
      expect(look.words, 'GPU: non si legge');
    });

    test('3 in coda su 0–5 (kBindingDefaults): livello 6', () {
      final look = bindingLook(
        defaults(BindingSource.agentsQueued, BindingTarget.emissive),
        const LiveReadings(agentsQueued: 3),
      );
      expect(look.level, 6);
      expect(look.words, 'In coda: 3');
    });

    test('fuori dagli estremi si ferma a 0 e a 10', () {
      const b = DataBinding(
        source: BindingSource.cpu,
        target: BindingTarget.scaleY,
        min: 20,
        max: 60,
      );
      expect(bindingLook(b, const LiveReadings(cpu: 5)).level, 0);
      expect(bindingLook(b, const LiveReadings(cpu: 95)).level, 10);
      // Le parole dicono la lettura vera, non quella fermata.
      expect(bindingLook(b, const LiveReadings(cpu: 95)).words, 'CPU 95 %');
    });

    test('un collegamento rovinato (min ≥ max) non si legge', () {
      const b = DataBinding(
        source: BindingSource.cpu,
        target: BindingTarget.scaleY,
        min: 50,
        max: 50,
      );
      expect(bindingLook(b, const LiveReadings(cpu: 50)).level, isNull);
    });

    test('il modello che genera: 10; fermo: 0', () {
      final b = defaults(BindingSource.generating, BindingTarget.visible);
      expect(bindingLook(b, const LiveReadings(generating: true)).level, 10);
      expect(bindingLook(b, const LiveReadings()).level, 0);
    });
  });

  group('bindingWords', () {
    test('le percentuali si arrotondano a 5', () {
      expect(
        bindingWords(BindingSource.cpu, const LiveReadings(cpu: 42)),
        'CPU 40 %',
      );
      expect(
        bindingWords(BindingSource.cpu, const LiveReadings(cpu: 43)),
        'CPU 45 %',
      );
      expect(
        bindingWords(BindingSource.memory, const LiveReadings(memory: 64)),
        'Memoria 65 %',
      );
      expect(
        bindingWords(BindingSource.disk, const LiveReadings(disk: 80.4)),
        'Disco 80 %',
      );
      expect(
        bindingWords(BindingSource.gpu, const LiveReadings(gpu: 14)),
        'GPU 15 %',
      );
    });

    test('sotto il 5 % lo dice, non arrotonda in su: «Si vede solo se c\'è» '
        'lo nasconde lì (livello 0), e le parole non dicono «5 %»', () {
      for (final v in [0.1, 2.5, 3.0, 4.99]) {
        expect(
          bindingWords(BindingSource.cpu, LiveReadings(cpu: v)),
          'CPU sotto il 5 %',
          reason: '$v',
        );
        expect(
          bindingLook(
            const DataBinding(
              source: BindingSource.cpu,
              target: BindingTarget.visible,
            ),
            LiveReadings(cpu: v),
          ).level,
          0,
        );
      }
      expect(
        bindingWords(BindingSource.cpu, const LiveReadings(cpu: 0)),
        'CPU 0 %',
      );
      expect(
        bindingWords(BindingSource.cpu, const LiveReadings(cpu: 5)),
        'CPU 5 %',
      );
    });

    test('ciò che non si legge lo dice, mai 0', () {
      for (final (s, name) in [
        (BindingSource.cpu, 'CPU'),
        (BindingSource.memory, 'Memoria'),
        (BindingSource.disk, 'Disco'),
        (BindingSource.gpu, 'GPU'),
      ]) {
        expect(bindingWords(s, const LiveReadings()), '$name: non si legge');
      }
      expect(
        bindingWords(BindingSource.cpu, const LiveReadings(cpu: double.nan)),
        'CPU: non si legge',
      );
    });

    test('agenti, coda e modello', () {
      expect(
        bindingWords(
          BindingSource.agentsRunning,
          const LiveReadings(agentsRunning: 1),
        ),
        'Agenti al lavoro: 1',
      );
      expect(
        bindingWords(
          BindingSource.agentsRunning,
          const LiveReadings(agentsRunning: 1, waitingForChat: true),
        ),
        'Agenti al lavoro: 1 (aspetta la chat)',
      );
      expect(
        bindingWords(
          BindingSource.agentsQueued,
          const LiveReadings(agentsQueued: 2),
        ),
        'In coda: 2',
      );
      expect(
        bindingWords(
          BindingSource.generating,
          const LiveReadings(generating: true),
        ),
        'Il modello genera (anche per la chat)',
      );
      expect(
        bindingWords(BindingSource.generating, const LiveReadings()),
        'Il modello è fermo',
      );
    });

    test('ogni sorgente ha i suoi estremi di partenza', () {
      expect(kBindingDefaults.keys, unorderedEquals(BindingSource.values));
      expect(kBindingDefaults[BindingSource.cpu], (min: 0.0, max: 100.0));
      expect(kBindingDefaults[BindingSource.agentsRunning], (
        min: 0.0,
        max: 1.0,
      ));
      expect(kBindingDefaults[BindingSource.agentsQueued], (
        min: 0.0,
        max: 5.0,
      ));
      expect(kBindingDefaults[BindingSource.generating], (min: 0.0, max: 1.0));
    });
  });

  group('bindingLooks', () {
    test('una postazione col collegamento non ha un aspetto vivo', () {
      final station = SceneEntity(
        id: 'postazione',
        components: [
          const Placement(pos: Vec3(-2.5, 0.9, 2.5)),
          Workstation(agent: ricerca, body: BodySpec.forAgent(ricerca)),
          const DataBinding(
            source: BindingSource.cpu,
            target: BindingTarget.emissive,
          ),
        ],
      );
      final lamp = bound(
        'lampada',
        const DataBinding(
          source: BindingSource.cpu,
          target: BindingTarget.labelText,
        ),
      );
      final plain = SceneEntity(id: 'tavolo', components: const [Shape()]);
      final looks = bindingLooks([
        station,
        lamp,
        plain,
      ], const LiveReadings(cpu: 42));
      expect(looks.byEntity.keys, ['lampada']);
      expect(looks.byEntity['lampada']!.words, 'CPU 40 %');
    });

    test('letture diverse negli stessi secchi: aspetti uguali (==)', () {
      final entities = [
        bound(
          'lampada',
          const DataBinding(
            source: BindingSource.cpu,
            target: BindingTarget.emissive,
          ),
        ),
        bound(
          'coda',
          defaults(BindingSource.agentsQueued, BindingTarget.scaleY),
        ),
      ];
      final a = bindingLooks(
        entities,
        const LiveReadings(cpu: 38, agentsQueued: 2, memory: 10),
      );
      final b = bindingLooks(
        entities,
        const LiveReadings(cpu: 41, agentsQueued: 2, memory: 90),
      );
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      final c = bindingLooks(
        entities,
        const LiveReadings(cpu: 47, agentsQueued: 2),
      );
      expect(c, isNot(a));
    });

    test('drawn: le parole restano solo alle scritte, così la stanza non si '
        'ricostruisce quando cambiano parole che non disegna', () {
      final entities = [
        bound(
          'lampada',
          const DataBinding(
            source: BindingSource.cpu,
            target: BindingTarget.emissive,
          ),
        ),
        bound(
          'cartello',
          const DataBinding(
            source: BindingSource.cpu,
            target: BindingTarget.labelText,
          ),
        ),
      ];
      // 6 % e 8 %: livello 1 tutte e due, parole «CPU 5 %» e «CPU 10 %».
      final a = bindingLooks(entities, const LiveReadings(cpu: 6));
      final b = bindingLooks(entities, const LiveReadings(cpu: 8));
      expect(a, isNot(b));
      expect(a.drawn.byEntity['lampada'], b.drawn.byEntity['lampada']);
      expect(a.drawn.byEntity['lampada']!.level, 1);
      expect(a.drawn.byEntity['lampada']!.words, isEmpty);
      // La scritta tiene le sue parole: Orca le legge.
      expect(a.drawn.byEntity['cartello']!.words, 'CPU 5 %');
      expect(b.drawn.byEntity['cartello']!.words, 'CPU 10 %');
      final onlyLamp = [entities.first];
      expect(
        bindingLooks(onlyLamp, const LiveReadings(cpu: 6)).drawn,
        bindingLooks(onlyLamp, const LiveReadings(cpu: 8)).drawn,
      );
      expect(BindingLooks.empty.drawn, BindingLooks.empty);
    });

    test('quali sorgenti servono: un bit per sorgente, postazioni escluse', () {
      final station = SceneEntity(
        id: 'postazione',
        components: [
          Workstation(agent: ricerca, body: BodySpec.forAgent(ricerca)),
          const DataBinding(
            source: BindingSource.gpu,
            target: BindingTarget.emissive,
          ),
        ],
      );
      final mask = boundSourcesMask([
        station,
        bound(
          'lampada',
          const DataBinding(
            source: BindingSource.cpu,
            target: BindingTarget.emissive,
          ),
        ),
        bound(
          'coda',
          defaults(BindingSource.agentsQueued, BindingTarget.scaleY),
        ),
      ]);
      expect(
        mask,
        (1 << BindingSource.cpu.index) |
            (1 << BindingSource.agentsQueued.index),
      );
      expect(boundSourcesMask(const []), 0);
    });
  });

  test('LiveReadings: == per valore; null non è zero', () {
    expect(const LiveReadings(cpu: 4), const LiveReadings(cpu: 4));
    expect(const LiveReadings(cpu: 0), isNot(const LiveReadings()));
    expect(
      const LiveReadings(agentsRunning: 1).hashCode,
      const LiveReadings(agentsRunning: 1).hashCode,
    );
  });
}
