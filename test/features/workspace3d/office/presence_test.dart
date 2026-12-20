import 'dart:math' as math;

import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:flutter_test/flutter_test.dart';

const _path = '/home/me/sviluppo/rete7';
const _tester = AgentRef(
  kind: AgentRefKind.project,
  projectPath: _path,
  agentId: 'tester',
);
const _writer = AgentRef(
  kind: AgentRefKind.project,
  projectPath: _path,
  agentId: 'writer',
);
const _generalist = AgentRef(kind: AgentRefKind.generalist, projectPath: _path);

OfficeTask _task(
  String id,
  OfficeTaskStatus status, {
  AgentRef? agent,
  String? projectPath = _path,
  bool waitingForChat = false,
  int stepCount = 0,
  String? autopilotLine,
  String? askText,
  String? error,
  List<({String agentId, String status})> subtasks = const [],
}) => OfficeTask(
  id: id,
  agent: agent,
  projectPath: projectPath,
  status: status,
  waitingForChat: waitingForChat,
  stepCount: stepCount,
  autopilotLine: autopilotLine,
  askText: askText,
  error: error,
  subtasks: subtasks,
);

int _working(Map<AgentRef, AgentPresence> m) =>
    m.values.where((p) => p.kind == PresenceKind.working).length;

void main() {
  group('derivePresence: un caso per stato', () {
    test('nessun compito: nessuno è occupato (libera)', () {
      expect(derivePresence(tasks: const []), isEmpty);
    });

    test('in coda con la posizione 1-based nella fila intera', () {
      final m = derivePresence(
        tasks: [
          _task('a', OfficeTaskStatus.done, agent: _writer),
          _task('b', OfficeTaskStatus.queued),
          _task('c', OfficeTaskStatus.queued, agent: _tester),
          _task('d', OfficeTaskStatus.queued, agent: _writer),
        ],
      );
      expect(m[_tester]!.kind, PresenceKind.queued);
      expect(m[_tester]!.queuePosition, 2);
      expect(m[_tester]!.taskId, 'c');
      expect(m[_writer]!.kind, PresenceKind.queued);
      expect(m[_writer]!.queuePosition, 3);
    });

    test('al lavoro: passo, fase e riga dell\'autopilota', () {
      final m = derivePresence(
        tasks: [
          _task(
            'a',
            OfficeTaskStatus.running,
            agent: _tester,
            stepCount: 7,
            autopilotLine: 'Autopilota · segmento 2 di 8',
          ),
        ],
        activeId: 'a',
        phase: 'scrive',
      );
      final p = m[_tester]!;
      expect(p.kind, PresenceKind.working);
      expect(p.step, 7);
      expect(p.phase, 'scrive');
      expect(p.line, 'Autopilota · segmento 2 di 8');
      expect(p.taskId, 'a');
    });

    test('aspetta la chat', () {
      final m = derivePresence(
        tasks: [
          _task(
            'a',
            OfficeTaskStatus.running,
            agent: _tester,
            waitingForChat: true,
          ),
        ],
        activeId: 'a',
        phase: 'pensa',
      );
      expect(m[_tester]!.kind, PresenceKind.waitingForChat);
      expect(m[_tester]!.phase, isNull);
    });

    test('serve te, con la domanda', () {
      final m = derivePresence(
        tasks: [
          _task(
            'a',
            OfficeTaskStatus.needsInput,
            agent: _tester,
            askText: '⏸ Mi fermo. Mi serve: la chiave di prova',
          ),
        ],
      );
      expect(m[_tester]!.kind, PresenceKind.needsYou);
      expect(m[_tester]!.line, contains('Mi serve'));
    });

    test('finito e fermo; annullato non lascia traccia', () {
      final m = derivePresence(
        tasks: [
          _task('a', OfficeTaskStatus.done, agent: _tester),
          _task('b', OfficeTaskStatus.failed, agent: _writer, error: 'boom'),
          _task('c', OfficeTaskStatus.cancelled, agent: _generalist),
        ],
      );
      expect(m[_tester]!.kind, PresenceKind.done);
      expect(m[_writer]!.kind, PresenceKind.failed);
      expect(m[_writer]!.line, 'boom');
      expect(m.containsKey(_generalist), isFalse);
    });

    test('in esecuzione ma non attivo: in coda senza numero', () {
      final m = derivePresence(
        tasks: [_task('a', OfficeTaskStatus.running, agent: _tester)],
      );
      expect(m[_tester]!.kind, PresenceKind.queued);
      expect(m[_tester]!.queuePosition, isNull);
    });
  });

  group('derivePresence: precedenze', () {
    test('il vivo vince sul passato, il lavoro su tutto', () {
      final m = derivePresence(
        tasks: [
          _task('a', OfficeTaskStatus.done, agent: _tester),
          _task('b', OfficeTaskStatus.needsInput, agent: _tester),
          _task('c', OfficeTaskStatus.running, agent: _tester),
          _task('d', OfficeTaskStatus.queued, agent: _tester),
        ],
        activeId: 'c',
      );
      expect(m[_tester]!.kind, PresenceKind.working);
      expect(m[_tester]!.taskId, 'c');
    });

    test('serve te vince su in coda; in coda vince su finito', () {
      final m = derivePresence(
        tasks: [
          _task('a', OfficeTaskStatus.done, agent: _writer),
          _task('b', OfficeTaskStatus.queued, agent: _writer),
          _task('c', OfficeTaskStatus.queued, agent: _tester),
          _task('d', OfficeTaskStatus.needsInput, agent: _tester),
        ],
      );
      expect(m[_tester]!.kind, PresenceKind.needsYou);
      expect(m[_writer]!.kind, PresenceKind.queued);
      expect(m[_writer]!.queuePosition, 1);
    });

    test('fra due compiti in coda vale il primo della fila', () {
      final m = derivePresence(
        tasks: [
          _task('a', OfficeTaskStatus.queued, agent: _tester),
          _task('b', OfficeTaskStatus.queued, agent: _tester),
        ],
      );
      expect(m[_tester]!.queuePosition, 1);
      expect(m[_tester]!.taskId, 'a');
    });

    test('fra due esiti vale il più recente', () {
      final m = derivePresence(
        tasks: [
          _task('a', OfficeTaskStatus.failed, agent: _tester),
          _task('b', OfficeTaskStatus.done, agent: _tester),
        ],
      );
      expect(m[_tester]!.kind, PresenceKind.done);
      expect(m[_tester]!.taskId, 'b');
    });
  });

  group('derivePresence: squadre', () {
    test('project:<id> accende l\'agente giusto, project il generalista', () {
      final m = derivePresence(
        tasks: [
          _task(
            't',
            OfficeTaskStatus.running,
            stepCount: 3,
            subtasks: const [
              (agentId: 'project:writer', status: 'done'),
              (agentId: 'project:tester', status: 'running'),
              (agentId: 'project', status: 'pending'),
              (agentId: 'dashboard', status: 'pending'),
            ],
          ),
        ],
        activeId: 't',
        phase: 'legge',
      );
      expect(m[_tester]!.kind, PresenceKind.working);
      expect(m[_tester]!.phase, 'legge');
      expect(m[_writer]!.kind, PresenceKind.done);
      expect(m[_generalist]!.kind, PresenceKind.queued);
      expect(m[_generalist]!.queuePosition, isNull);
      expect(m, hasLength(3));
    });

    test('una squadra che aspetta la chat non lavora', () {
      final m = derivePresence(
        tasks: [
          _task(
            't',
            OfficeTaskStatus.running,
            waitingForChat: true,
            subtasks: const [(agentId: 'project:tester', status: 'running')],
          ),
        ],
        activeId: 't',
      );
      expect(m[_tester]!.kind, PresenceKind.waitingForChat);
    });

    test('esiti della squadra: fermata, serve te', () {
      final m = derivePresence(
        tasks: [
          _task(
            't',
            OfficeTaskStatus.needsInput,
            askText: 'Mi serve: un ok',
            subtasks: const [
              (agentId: 'project:writer', status: 'stopped'),
              (agentId: 'project:tester', status: 'running'),
              (agentId: 'project', status: 'pending'),
            ],
          ),
        ],
      );
      expect(m[_writer]!.kind, PresenceKind.failed);
      expect(m[_tester]!.kind, PresenceKind.needsYou);
      expect(m[_tester]!.line, 'Mi serve: un ok');
      expect(m.containsKey(_generalist), isFalse);
    });

    test('senza progetto le sottoattività non si traducono', () {
      final m = derivePresence(
        tasks: [
          _task(
            't',
            OfficeTaskStatus.running,
            projectPath: null,
            subtasks: const [(agentId: 'project:tester', status: 'running')],
          ),
        ],
        activeId: 't',
      );
      expect(m, isEmpty);
    });
  });

  test('invariante: mai due presenze «al lavoro»', () {
    final rnd = math.Random(42);
    final refs = [_tester, _writer, _generalist, null];
    const subStatuses = ['pending', 'running', 'done', 'failed', 'stopped'];
    const subIds = ['project:tester', 'project:writer', 'project', 'x'];
    for (var round = 0; round < 500; round++) {
      final tasks = [
        for (var i = 0; i < 1 + rnd.nextInt(6); i++)
          _task(
            't$i',
            OfficeTaskStatus.values[rnd.nextInt(
              OfficeTaskStatus.values.length,
            )],
            agent: refs[rnd.nextInt(refs.length)],
            waitingForChat: rnd.nextInt(4) == 0,
            subtasks: [
              for (var j = 0; j < rnd.nextInt(4); j++)
                (
                  agentId: subIds[rnd.nextInt(subIds.length)],
                  status: subStatuses[rnd.nextInt(subStatuses.length)],
                ),
            ],
          ),
      ];
      final activeId = rnd.nextBool() ? 't${rnd.nextInt(tasks.length)}' : null;
      final m = derivePresence(tasks: tasks, activeId: activeId);
      expect(_working(m), lessThanOrEqualTo(1), reason: 'giro $round');
      final positions = [
        for (final p in m.values)
          if (p.queuePosition != null) p.queuePosition!,
      ];
      expect(positions.every((k) => k >= 1), isTrue);
    }
  });

  group('«Serve te» non sparisce sotto «Al lavoro»', () {
    test('il difetto: A al lavoro su T1, T2 di A aspetta te', () {
      final m = derivePresence(
        tasks: [
          _task('T1', OfficeTaskStatus.running, agent: _tester, stepCount: 3),
          _task(
            'T2',
            OfficeTaskStatus.needsInput,
            agent: _tester,
            askText: '⏸ Mi fermo. Mi serve: quale motore?',
          ),
        ],
        activeId: 'T1',
      );
      final p = m[_tester]!;
      expect(p.kind, PresenceKind.working);
      expect(p.taskId, 'T1');
      expect(p.alsoNeedsYou, 1);
      expect(p.waitingTaskId, 'T2');
      expect(presenceWords(p), 'Al lavoro · passo 3 · e 1 compito aspetta te');
      expect(presenceShort(p), 'Serve te · al lavoro');
      expect(
        officeUrgency(p),
        officeUrgency(const AgentPresence(PresenceKind.needsYou)),
      );
    });

    test('due compiti che aspettano: il plurale, e il più vecchio', () {
      final m = derivePresence(
        tasks: [
          _task('T0', OfficeTaskStatus.needsInput, agent: _tester),
          _task('T1', OfficeTaskStatus.running, agent: _tester, stepCount: 2),
          _task('T2', OfficeTaskStatus.needsInput, agent: _tester),
        ],
        activeId: 'T1',
        phase: 'legge',
      );
      final p = m[_tester]!;
      expect(p.kind, PresenceKind.working);
      expect(p.alsoNeedsYou, 2);
      expect(p.waitingTaskId, 'T0');
      expect(
        presenceWords(p),
        'Al lavoro · passo 2 · legge · e 2 compiti aspettano te',
      );
    });

    test('in «Serve te» gli altri compiti che aspettano si contano', () {
      final m = derivePresence(
        tasks: [
          _task(
            'T1',
            OfficeTaskStatus.needsInput,
            agent: _tester,
            askText: 'Dimmi tu',
          ),
          _task('T2', OfficeTaskStatus.needsInput, agent: _tester),
        ],
      );
      final p = m[_tester]!;
      expect(p.kind, PresenceKind.needsYou);
      expect(p.taskId, 'T1');
      expect(p.alsoNeedsYou, 1);
      expect(p.waitingTaskId, 'T2');
      expect(
        presenceWords(p),
        'Serve te · Dimmi tu · e 1 altro compito aspetta te',
      );
      expect(presenceShort(p), 'Serve te');
    });

    test('un figlio di squadra che aspetta te e lavora altrove', () {
      final m = derivePresence(
        tasks: [
          _task(
            'S',
            OfficeTaskStatus.needsInput,
            subtasks: const [(agentId: 'project:writer', status: 'running')],
          ),
          _task('T', OfficeTaskStatus.running, agent: _writer, stepCount: 1),
        ],
        activeId: 'T',
      );
      final p = m[_writer]!;
      expect(p.kind, PresenceKind.working);
      expect(p.alsoNeedsYou, 1);
      expect(p.waitingTaskId, 'S');
    });

    test('nessun compito che aspetta: zero e nessun id', () {
      final m = derivePresence(
        tasks: [_task('T1', OfficeTaskStatus.running, agent: _tester)],
        activeId: 'T1',
      );
      expect(m[_tester]!.alsoNeedsYou, 0);
      expect(m[_tester]!.waitingTaskId, isNull);
    });

    test('alsoNeedsYou e waitingTaskId contano nell\'uguaglianza', () {
      const a = AgentPresence(PresenceKind.working, taskId: 'T1');
      const b = AgentPresence(
        PresenceKind.working,
        taskId: 'T1',
        alsoNeedsYou: 1,
        waitingTaskId: 'T2',
      );
      expect(a == b, isFalse);
      expect(
        b,
        const AgentPresence(
          PresenceKind.working,
          taskId: 'T1',
          alsoNeedsYou: 1,
          waitingTaskId: 'T2',
        ),
      );
      expect(b.hashCode, isNot(a.hashCode));
    });
  });

  test('proprietà: chi ha un compito che aspetta te non lo nasconde mai', () {
    final rnd = math.Random(20261112);
    final refs = [_tester, _writer, _generalist, null];
    const ids = {
      'project:tester': _tester,
      'project:writer': _writer,
      'project': _generalist,
    };
    const subStatuses = ['pending', 'running', 'done', 'failed', 'stopped'];
    for (var round = 0; round < 1000; round++) {
      final tasks = [
        for (var i = 0; i < 1 + rnd.nextInt(6); i++)
          _task(
            't$i',
            OfficeTaskStatus.values[rnd.nextInt(
              OfficeTaskStatus.values.length,
            )],
            agent: refs[rnd.nextInt(refs.length)],
            waitingForChat: rnd.nextInt(4) == 0,
            stepCount: rnd.nextInt(9),
            subtasks: [
              for (var j = 0; j < rnd.nextInt(4); j++)
                (
                  agentId: ids.keys.elementAt(rnd.nextInt(ids.length)),
                  status: subStatuses[rnd.nextInt(subStatuses.length)],
                ),
            ],
          ),
      ];
      final activeId = rnd.nextBool() ? 't${rnd.nextInt(tasks.length)}' : null;
      final m = derivePresence(tasks: tasks, activeId: activeId);
      // Chi aspetta la persona, da un compito diretto o da figlio in corso
      // di una squadra ferma a chiedere.
      final waiting = <AgentRef>{
        for (final t in tasks)
          if (t.status == OfficeTaskStatus.needsInput) ...[
            ?t.agent,
            for (final s in t.subtasks)
              if (s.status == 'running') ids[s.agentId]!,
          ],
      };
      for (final a in waiting) {
        final p = m[a];
        expect(p, isNotNull, reason: 'giro $round, $a');
        expect(
          p!.kind == PresenceKind.needsYou || p.alsoNeedsYou > 0,
          isTrue,
          reason: 'giro $round: $a è ${p.kind} senza «Serve te»',
        );
        expect(officeUrgency(p), 0, reason: 'giro $round, $a');
      }
      for (final MapEntry(key: a, value: p) in m.entries) {
        if (!waiting.contains(a)) {
          expect(p.alsoNeedsYou, 0, reason: 'giro $round, $a');
          expect(p.waitingTaskId, isNull, reason: 'giro $round, $a');
        }
      }
      expect(_working(m), lessThanOrEqualTo(1), reason: 'giro $round');
    }
  });

  group('presenceWords: una tabella sola', () {
    test('ogni stato ha le sue parole', () {
      final words = {
        for (final k in PresenceKind.values) k: presenceWords(AgentPresence(k)),
      };
      expect(words[PresenceKind.free], 'Pronto per un compito');
      expect(words[PresenceKind.queued], 'In coda');
      expect(words[PresenceKind.working], 'Al lavoro');
      expect(words[PresenceKind.waitingForChat], 'Aspetta: la chat ha la GPU');
      expect(words[PresenceKind.needsYou], 'Serve te');
      expect(words[PresenceKind.done], 'Finito');
      expect(words[PresenceKind.failed], 'Fermo');
      expect(words[PresenceKind.unreadable], 'Il file non si legge');
      expect(words[PresenceKind.orphan], 'Non trovato');
      expect(words.values.toSet(), hasLength(PresenceKind.values.length));
    });

    test('i dettagli si aggiungono con «·»', () {
      expect(
        presenceWords(
          const AgentPresence(PresenceKind.queued, queuePosition: 2),
        ),
        'In coda · n° 2',
      );
      expect(
        presenceWords(
          const AgentPresence(PresenceKind.working, step: 4, phase: 'scrive'),
        ),
        'Al lavoro · passo 4 · scrive',
      );
      expect(
        presenceWords(
          const AgentPresence(
            PresenceKind.needsYou,
            line: '⏸ Mi fermo. Ho finito i passi. Mi serve: un ok',
          ),
        ),
        'Serve te · Mi serve: un ok',
      );
      expect(
        presenceWords(
          const AgentPresence(PresenceKind.needsYou, line: 'Dimmi tu'),
        ),
        'Serve te · Dimmi tu',
      );
      expect(
        presenceWords(const AgentPresence(PresenceKind.failed, line: 'boom')),
        'Fermo: boom',
      );
    });

    test('«Fermo» dice l\'errore del motore in parole, non grezzo', () {
      expect(
        presenceWords(
          const AgentPresence(
            PresenceKind.failed,
            line:
                'ClientException with SocketException: Connection refused '
                '(OS Error: Connection refused, errno = 111), address = '
                '127.0.0.1, port = 52314, '
                'uri=http://127.0.0.1:8081/v1/chat/completions',
          ),
        ),
        'Fermo: Il motore non risponde (Qwen su :8081 è spento?): '
        'accendilo e premi Riprova',
      );
    });
  });

  group('presenceShort: lo stato che non si taglia mai', () {
    test('ogni stato ha la sua forma corta', () {
      final short = {
        for (final k in PresenceKind.values)
          k: presenceShort(
            AgentPresence(k, line: 'una riga lunga che non entra mai'),
          ),
      };
      expect(short, {
        PresenceKind.free: 'Pronto',
        PresenceKind.queued: 'In coda',
        PresenceKind.working: 'Al lavoro',
        PresenceKind.waitingForChat: 'Aspetta',
        PresenceKind.needsYou: 'Serve te',
        PresenceKind.done: 'Finito',
        PresenceKind.failed: 'Fermo',
        PresenceKind.unreadable: 'Non si legge',
        PresenceKind.orphan: 'Non trovato',
      });
    });

    test('il passo e il numero nella fila restano, la fase no', () {
      expect(
        presenceShort(
          const AgentPresence(PresenceKind.working, step: 12, phase: 'scrive'),
        ),
        'Al lavoro · passo 12',
      );
      expect(
        presenceShort(
          const AgentPresence(PresenceKind.queued, queuePosition: 3),
        ),
        'In coda · n° 3',
      );
    });
  });

  // O2: un agente fermo alle sue domande lo dice sulla striscia, intero.
  group('«Serve te» con le domande dell\'agente', () {
    test('la forma corta conta le domande; le parole intere restano', () {
      final two = derivePresence(
        tasks: const [
          OfficeTask(
            id: 't',
            agent: _tester,
            status: OfficeTaskStatus.needsInput,
            askText: '⏸ Mi fermo a chiederti: Quale database? (+1 domande)',
            questions: 2,
          ),
        ],
      )[_tester]!;
      expect(two.questions, 2);
      expect(presenceShort(two), 'Serve te · 2 domande');
      // Senza il «⏸» della chat: accanto al glifo della mano sarebbe
      // un'emoji, e Orca la leggerebbe per nome.
      expect(
        presenceWords(two),
        'Serve te · Mi fermo a chiederti: Quale database? (+1 domande)',
      );
      expect(
        presenceWords(
          const AgentPresence(
            PresenceKind.needsYou,
            line: '\u23F8\uFE0F  Mi fermo a chiederti: DB?',
          ),
        ),
        'Serve te · Mi fermo a chiederti: DB?',
      );
      expect(
        presenceShort(const AgentPresence(PresenceKind.needsYou, questions: 1)),
        'Serve te · 1 domanda',
      );
      // Senza domande strutturate (la riga dell'autopilota): come prima.
      expect(
        presenceShort(const AgentPresence(PresenceKind.needsYou)),
        'Serve te',
      );
      expect(
        const AgentPresence(PresenceKind.needsYou, questions: 1),
        isNot(const AgentPresence(PresenceKind.needsYou, questions: 2)),
      );
    });
  });

  group('officeUrgency', () {
    test('chi serve prima: serve te, fermo, la fila per numero, libera', () {
      const free = AgentPresence.free;
      const needs = AgentPresence(PresenceKind.needsYou);
      const q2 = AgentPresence(PresenceKind.queued, queuePosition: 2);
      const q1 = AgentPresence(PresenceKind.queued, queuePosition: 1);
      const failed = AgentPresence(PresenceKind.failed);
      final sorted = [free, needs, q2, q1, failed]
        ..sort((a, b) => officeUrgency(a).compareTo(officeUrgency(b)));
      expect(sorted, [needs, failed, q1, q2, free]);
    });

    test('l\'ordine intero degli stati', () {
      final order = [
        PresenceKind.needsYou,
        PresenceKind.failed,
        PresenceKind.working,
        PresenceKind.waitingForChat,
        PresenceKind.queued,
        PresenceKind.orphan,
        PresenceKind.done,
        PresenceKind.free,
      ];
      for (var i = 1; i < order.length; i++) {
        expect(
          officeUrgency(AgentPresence(order[i - 1])),
          lessThan(officeUrgency(AgentPresence(order[i]))),
          reason: '${order[i - 1]} prima di ${order[i]}',
        );
      }
      expect(
        officeUrgency(const AgentPresence(PresenceKind.unreadable)),
        officeUrgency(const AgentPresence(PresenceKind.orphan)),
      );
      // Una fila lunga resta sotto i non trovati.
      expect(
        officeUrgency(
          const AgentPresence(PresenceKind.queued, queuePosition: 5000),
        ),
        lessThan(officeUrgency(const AgentPresence(PresenceKind.orphan))),
      );
    });
  });
}
