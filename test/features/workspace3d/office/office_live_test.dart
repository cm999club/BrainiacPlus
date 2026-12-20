import 'package:brainiac_plus/core/services/inference_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/workspace3d/office/office_live.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:brainiac_plus/features/workspace3d/office/roster.dart';
import 'package:flutter_test/flutter_test.dart';

const path = '/ws/rete7';
const gameplay = AgentRef(
  kind: AgentRefKind.project,
  projectPath: path,
  agentId: 'gameplay',
);
const generalist = AgentRef(kind: AgentRefKind.generalist, projectPath: path);
final t0 = DateTime(2026, 11, 12, 10);

BackgroundTask task(
  String id,
  TaskStatus status, {
  AgentRef? agent = gameplay,
  DateTime? finishedAt,
  String? summary,
  String? error,
  List<TeamSubtaskState>? team,
}) => BackgroundTask(
  id: id,
  prompt: 'p',
  projectPath: path,
  planMode: true,
  status: status,
  createdAt: t0,
  finishedAt: finishedAt,
  stepCount: 3,
  autopilotLine: 'segmento 1 di 8',
  summary: summary,
  error: error,
  teamSubtasks: team,
  agent: agent,
);

void main() {
  group('officeTaskOf', () {
    test('ogni stato della coda ha il suo stato dell\'ufficio', () {
      expect(
        {for (final s in TaskStatus.values) s: officeStatusOf(s)},
        {
          TaskStatus.queued: OfficeTaskStatus.queued,
          TaskStatus.running: OfficeTaskStatus.running,
          TaskStatus.completed: OfficeTaskStatus.done,
          TaskStatus.failed: OfficeTaskStatus.failed,
          TaskStatus.cancelled: OfficeTaskStatus.cancelled,
          TaskStatus.interrupted: OfficeTaskStatus.failed,
          TaskStatus.needsInput: OfficeTaskStatus.needsInput,
        },
      );
    });

    test('porta agente, passi, riga, domanda, errore e squadra', () {
      final asking = officeTaskOf(
        task('a', TaskStatus.needsInput, summary: '⏸ Mi fermo. Mi serve: X'),
      );
      expect(asking.agent, gameplay);
      expect(asking.stepCount, 3);
      expect(asking.autopilotLine, 'segmento 1 di 8');
      expect(asking.askText, '⏸ Mi fermo. Mi serve: X');
      expect(asking.error, isNull);

      final done = officeTaskOf(task('b', TaskStatus.completed, summary: 'ok'));
      expect(done.askText, isNull, reason: 'un riassunto non è una domanda');

      expect(
        officeTaskOf(task('c', TaskStatus.failed, error: 'giù')).error,
        'giù',
      );
      expect(
        officeTaskOf(task('d', TaskStatus.interrupted)).error,
        contains('interrotto'),
      );

      final team = officeTaskOf(
        task(
          'e',
          TaskStatus.running,
          agent: null,
          team: const [
            TeamSubtaskState(
              title: 't',
              agentId: 'project:gameplay',
              status: TeamSubtaskStatus.running,
            ),
          ],
        ),
        waitingForChat: true,
      );
      expect(team.subtasks.single, (
        agentId: 'project:gameplay',
        status: 'running',
      ));
      expect(team.waitingForChat, isTrue);
    });
  });

  group('officeTasks', () {
    test('un esito vecchio sparisce; chi aspetta te o lavora resta', () {
      final now = t0.add(const Duration(minutes: 30));
      final tasks = officeTasks([
        task('vecchio', TaskStatus.completed, finishedAt: t0),
        task(
          'fresco',
          TaskStatus.failed,
          finishedAt: now.subtract(const Duration(minutes: 2)),
        ),
        task('senza data', TaskStatus.cancelled),
        task('domanda', TaskStatus.needsInput, finishedAt: t0),
        task('fila', TaskStatus.queued),
        task('lavora', TaskStatus.running),
      ], now: now);
      expect(tasks.map((t) => t.id), ['fresco', 'domanda', 'fila', 'lavora']);
    });

    test('«Fermo» resta finché non è visto; chi aspetta te non scade', () {
      final now = t0.add(const Duration(days: 3));
      List<String> ids({Set<String> seen = const {}}) => [
        for (final t in officeTasks(
          [
            task(
              'fallito',
              TaskStatus.failed,
              finishedAt: now.subtract(const Duration(hours: 2)),
            ),
            task('chiuso', TaskStatus.interrupted, finishedAt: t0),
            task('finito', TaskStatus.completed, finishedAt: t0),
            task('lasciato', TaskStatus.cancelled, finishedAt: t0),
            task('domanda', TaskStatus.needsInput),
          ],
          now: now,
          seen: seen,
        ))
          t.id,
      ];
      expect(ids(), ['fallito', 'chiuso', 'domanda']);
      expect(ids(seen: {'fallito'}), ['chiuso', 'domanda']);
      expect(ids(seen: {'fallito', 'chiuso'}), ['domanda']);
    });

    test('un fermo visto da poco resta i suoi 10 minuti', () {
      final now = t0.add(const Duration(minutes: 5));
      final tasks = officeTasks(
        [task('fallito', TaskStatus.failed, finishedAt: t0)],
        now: now,
        seen: {'fallito'},
      );
      expect(tasks.map((t) => t.id), ['fallito']);
    });

    test('visti: in fondo, una volta, al più 200 (i più vecchi escono)', () {
      expect(seenWith(const [], 'a'), ['a']);
      expect(seenWith(const ['a', 'b'], 'a'), ['b', 'a']);
      expect(seenWith(const ['a', 'b', 'c'], 'd', max: 3), ['b', 'c', 'd']);
      final many = [for (var i = 0; i < kOfficeSeenMax; i++) 't$i'];
      final next = seenWith(many, 'nuovo');
      expect(next, hasLength(kOfficeSeenMax));
      expect(next.first, 't1');
      expect(next.last, 'nuovo');
    });

    test('aspetta la chat solo il compito attivo', () {
      final tasks = officeTasks(
        [task('a', TaskStatus.running), task('b', TaskStatus.running)],
        activeId: 'b',
        waitingForChat: true,
        now: t0,
      );
      expect(tasks.map((t) => t.waitingForChat), [false, true]);
    });

    test('con derivePresence: un compito affidato accende il suo agente', () {
      final presence = derivePresence(
        tasks: officeTasks(
          [task('a', TaskStatus.running)],
          activeId: 'a',
          now: t0,
        ),
        activeId: 'a',
        phase: officePhaseWord(InferencePhase.reading, const []),
      );
      expect(presenceWords(presence[gameplay]!), 'Al lavoro · passo 3 · legge');
    });
  });

  test('le fasi del modello a parole', () {
    expect(officePhaseWord(InferencePhase.reading, const []), 'legge');
    expect(officePhaseWord(InferencePhase.thinking, const []), 'pensa');
    expect(officePhaseWord(InferencePhase.writing, const []), 'scrive');
    expect(
      officePhaseWord(InferencePhase.calling, const []),
      'usa uno strumento',
    );
    expect(
      officePhaseWord(InferencePhase.calling, const ['read_file', 'run']),
      'usa run',
    );
  });

  group('seatPresence', () {
    OfficeSeat seat(SeatState state, [AgentRef ref = gameplay]) => OfficeSeat(
      entityId: 'postazione',
      ref: ref,
      state: state,
      problems: const ['perché'],
    );

    test('illeggibile e orfana lo dicono, col perché', () {
      final working = {gameplay: const AgentPresence(PresenceKind.working)};
      expect(
        presenceWords(seatPresence(seat(SeatState.unreadable), working)),
        'Il file non si legge',
      );
      expect(
        seatPresence(seat(SeatState.orphan), working).kind,
        PresenceKind.orphan,
      );
      expect(seatPresence(seat(SeatState.orphan), working).line, 'perché');
    });

    test('seduta: la sua presenza, o libera', () {
      const queued = AgentPresence(PresenceKind.queued, queuePosition: 2);
      expect(seatPresence(seat(SeatState.seated), {gameplay: queued}), queued);
      expect(
        seatPresence(seat(SeatState.seated, generalist), {gameplay: queued}),
        AgentPresence.free,
      );
    });
  });

  group('presenceAnnouncements', () {
    String? name(AgentRef r) => r == gameplay ? 'Gameplay' : null;
    AgentPresence p(PresenceKind k, [String id = 't1']) =>
        AgentPresence(k, taskId: id);

    test('partito, serve te, finito, fermo', () {
      expect(
        presenceAnnouncements(
          {gameplay: p(PresenceKind.queued)},
          {gameplay: p(PresenceKind.working)},
          name,
        ),
        ['«Gameplay» è al lavoro.'],
      );
      expect(
        presenceAnnouncements(
          {gameplay: p(PresenceKind.working)},
          {gameplay: p(PresenceKind.needsYou)},
          name,
        ),
        ['«Gameplay» si è fermato: serve te.'],
      );
      expect(
        presenceAnnouncements(
          {gameplay: p(PresenceKind.queued)},
          {gameplay: p(PresenceKind.done)},
          name,
        ),
        ['«Gameplay» ha finito.'],
      );
      expect(
        presenceAnnouncements(
          {gameplay: p(PresenceKind.waitingForChat)},
          {gameplay: p(PresenceKind.failed)},
          name,
        ),
        ['«Gameplay» è fermo.'],
      );
    });

    test('un compito che aspetta te sotto «Al lavoro»: detto una volta', () {
      const plain = AgentPresence(PresenceKind.working, taskId: 't1');
      const also = AgentPresence(
        PresenceKind.working,
        taskId: 't1',
        alsoNeedsYou: 1,
        waitingTaskId: 't2',
      );
      expect(presenceAnnouncements({gameplay: plain}, {gameplay: also}, name), [
        '«Gameplay» ha un compito che aspetta te.',
      ]);
      // La stessa derivazione di nuovo: già detto.
      expect(
        presenceAnnouncements({gameplay: also}, {gameplay: also}, name),
        isEmpty,
      );
      // Da uno a due: già detto che c'è.
      expect(
        presenceAnnouncements(
          {gameplay: also},
          {
            gameplay: const AgentPresence(
              PresenceKind.working,
              taskId: 't1',
              alsoNeedsYou: 2,
              waitingTaskId: 't2',
            ),
          },
          name,
        ),
        isEmpty,
      );
      // Aprire la stanza: solo quello che si diceva già.
      expect(presenceAnnouncements({}, {gameplay: also}, name), [
        '«Gameplay» è al lavoro.',
      ]);
    });

    test('niente per ciò che non è un passaggio', () {
      // Aprire la stanza su esiti vecchi.
      expect(
        presenceAnnouncements({}, {gameplay: p(PresenceKind.done)}, name),
        isEmpty,
      );
      expect(
        presenceAnnouncements({}, {gameplay: p(PresenceKind.needsYou)}, name),
        isEmpty,
      );
      // Un esito di un altro compito.
      expect(
        presenceAnnouncements(
          {gameplay: p(PresenceKind.working, 't1')},
          {gameplay: p(PresenceKind.done, 't2')},
          name,
        ),
        isEmpty,
      );
      // Ancora al lavoro: già detto.
      expect(
        presenceAnnouncements(
          {gameplay: p(PresenceKind.working)},
          {gameplay: p(PresenceKind.working)},
          name,
        ),
        isEmpty,
      );
      // Un agente senza postazione non ha voce.
      expect(
        presenceAnnouncements({}, {generalist: p(PresenceKind.working)}, name),
        isEmpty,
      );
    });
  });

  test('un compito fermo alle domande dell\'agente le conta; gli altri no', () {
    const request = InteractionRequest(
      id: 'ask-1',
      kind: InteractionKind.question,
      title: 'Quale database?',
      questions: [
        InteractionQuestion(header: 'A', question: 'A?', options: []),
        InteractionQuestion(header: 'B', question: 'B?', options: []),
      ],
    );
    final asking = BackgroundTask(
      id: 'q',
      prompt: 'p',
      projectPath: path,
      planMode: true,
      status: TaskStatus.needsInput,
      createdAt: t0,
      agent: gameplay,
      pendingAskJson: request.toJson(),
    );
    expect(officeTaskOf(asking).questions, 2);
    expect(officeTaskOf(task('s', TaskStatus.needsInput)).questions, 0);
    // Una ripresa fallita tiene le domande, ma non aspetta più nessuno.
    expect(
      officeTaskOf(
        BackgroundTask(
          id: 'f',
          prompt: 'p',
          projectPath: path,
          planMode: true,
          status: TaskStatus.failed,
          createdAt: t0,
          agent: gameplay,
          pendingAskJson: request.toJson(),
        ),
      ).questions,
      0,
    );
  });
}
