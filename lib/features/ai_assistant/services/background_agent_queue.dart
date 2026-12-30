import 'outgoing_scrub.dart' show scrubSecretValues;
import '../models/person_order.dart';
import '../models/task_origin.dart';
import '../models/work_kit.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/agent_mandate.dart';
import '../models/agent_ref.dart';
import '../models/execution_policy.dart' show kImagesReadActions;
import '../models/agent_tool_call.dart';
import '../models/autopilot_meter.dart';
import '../models/background_task.dart';
import '../models/run_verdict.dart';
import '../models/task_event.dart';
import 'agentic_runner.dart';
import 'ask_tool.dart' show askedLine;
import 'background_task_store.dart';
import 'browser_interaction.dart' show kBrowserWriteActions;
import 'suspended_run_store.dart';

export 'suspended_run_store.dart' show ResumeLost;

/// Executes one background task. Injected so the queue is decoupled from how a
/// runner is built (Ollama client, project-scoped executor) and is fully
/// unit-testable with a fake. [onStep] fires per agent step; [shouldContinue]
/// is polled so the worker can cancel the run cooperatively; [signal] lets a
/// cancel abort the in-flight model call instead of waiting the step out;
/// [onTeamProgress] reports a team run's subtask checklist so the panel
/// updates live and the state persists.
typedef BackgroundRunFn =
    Future<AgentRunResult> Function(
      BackgroundTask task, {
      required void Function(AgentStep step) onStep,
      required bool Function() shouldContinue,
      required CancellationSignal signal,
      required void Function(List<TeamSubtaskState> subtasks) onTeamProgress,
    });

/// Who a background task's model calls belong to in the inference meter
/// (`InferenceScope.owner`): one per task, compared by identity, so the
/// office can find the open call of *this* task and the chat's chip never
/// takes it for its own. Get it with [BackgroundAgentQueue.inferenceOwnerOf].
final class TaskInferenceOwner {
  TaskInferenceOwner._(this.taskId);

  final String taskId;

  @override
  String toString() => 'TaskInferenceOwner($taskId)';
}

/// Immutable state of the background-agent queue.
class BackgroundQueueState {
  /// All tasks, oldest first (queued, running, and finished alike).
  final List<BackgroundTask> tasks;

  /// Id of the task the single worker is currently running, if any.
  final String? activeId;

  /// The running task is waiting for the chat to let go of the model.
  final bool waitingForChat;

  /// Grows each time what the queue knows about resuming changes outside
  /// [tasks] (`canResume`, `resumeLostOf`): a run back from disk after a
  /// restart, a run that could not be saved. A `select` that derives those
  /// from a task's status alone includes it, or it never reads them again.
  final int resumeRevision;

  const BackgroundQueueState({
    this.tasks = const [],
    this.activeId,
    this.waitingForChat = false,
    this.resumeRevision = 0,
  });

  /// Queued + running — the number shown on the "active agents" badge.
  int get activeCount => tasks.where((t) => t.isActive).length;

  BackgroundQueueState copyWith({
    List<BackgroundTask>? tasks,
    String? activeId,
    bool clearActive = false,
    bool? waitingForChat,
    int? resumeRevision,
  }) {
    return BackgroundQueueState(
      tasks: tasks ?? this.tasks,
      activeId: clearActive ? null : (activeId ?? this.activeId),
      waitingForChat: clearActive
          ? false
          : (waitingForChat ?? this.waitingForChat),
      resumeRevision: resumeRevision ?? this.resumeRevision,
    );
  }
}

/// A queue of agentic tasks drained by a single worker — the local model runs
/// one inference at a time, so background agents run sequentially rather than
/// contending for the one GPU. Launching a task off the chat thread is what
/// lets the user keep working while long runs proceed.
class BackgroundAgentQueue extends StateNotifier<BackgroundQueueState> {
  final BackgroundRunFn _run;
  final BackgroundTaskStore _store;

  /// Called after a task completes successfully, to record its steps into the
  /// knowledge graph (mirrors the inline chat run's `onAgentRun`). Receives
  /// the FINAL task record (with startedAt/finishedAt) plus the steps and the
  /// full run result, so the recorder can build complete run metadata.
  final void Function(
    BackgroundTask task,
    List<AgentStep> steps,
    AgentRunResult result,
  )?
  onCompleted;

  /// Called once when a task reaches a terminal state (completed, failed, or
  /// cancelled) with its final record — the notification hook — and every
  /// step this run of the task made, as they came through `onStep`.
  ///
  /// The steps are what lets a task that failed or was cancelled after
  /// writing keep its writes in the memory (F4 spec, commit 12): before,
  /// only a completed task carried them, through [onCompleted], and a
  /// failed one was recorded with none. They are this run's only: a task
  /// put back with [resume] starts a new list, the round before was
  /// recorded already.
  final void Function(BackgroundTask task, List<AgentStep> steps)? onFinished;

  /// What the app itself saw of a run that ended well: a line for the top
  /// of its summary, and why it did not do what was ordered. With a
  /// [failure] the task is failed, whatever the model says.
  final ({String? line, String? failure}) Function(BackgroundTask task)?
  aftermath;

  /// Called with the id of every task that leaves the list — dismissed, or
  /// trimmed past [maxFinished] — so what belongs to it (its undo record)
  /// can go too.
  final void Function(String taskId)? onRemoved;

  /// Signal of the task the worker is currently running; cancel() fires it so
  /// the in-flight model call aborts instead of finishing the step.
  CancellationSignal? _activeSignal;

  /// Safety guard run at enqueue time; returns a block reason to refuse the
  /// task (it never enters the queue) or null to allow it.
  final String? Function(String prompt)? guard;

  /// Injectable clock so tests get deterministic ids/timestamps.
  final DateTime Function() _now;

  /// Cap on retained finished tasks, so a long-lived install doesn't grow the
  /// list without bound. Active tasks are always kept.
  final int maxFinished;

  /// The runner's iteration ceiling, mirrored here so a finished run can be
  /// told apart from one that simply ran out of room.
  final int maxIterations;

  /// Ids of running tasks the user asked to cancel; polled by the worker.
  final Set<String> _cancelling = {};

  /// Where a task that stopped to ask («Serve te») can go on from. In
  /// memory, like the chat's; an office agent's run stopped at a question
  /// is also on disk ([_suspendedStore]) and comes back with [restore].
  /// Any other, after a restart, has only «Ricomincia» left, and nothing
  /// ever goes back in the queue by itself.
  /// Solo run che hanno davvero un punto da cui ripartire: una squadra che
  /// chiede non ne ha, e prima la sua voce vuota offriva «Riprendi», che
  /// ripianificava e rifaceva tutta la squadra da capo.
  final Map<String, SuspendedRun> _suspended = {};

  /// Where an office agent's run stopped at a question waits across a
  /// restart (O2). Null: in memory only, as before.
  final SuspendedRunStore? _suspendedStore;

  /// Why a task's run stopped at a question is not on disk, or did not
  /// come back from it ([resumeLostOf]).
  final Map<String, ResumeLost> _lost = {};

  /// Every operation on [_suspendedStore], one after the other: a delete
  /// never overtakes the save it follows, so no file of an older question
  /// is ever left behind. Never awaited on the worker's path.
  Future<void> _disk = Future.value();

  /// The resume handed to the next run of a task put back with [resume].
  final Map<String, SuspendedRun> _resuming = {};

  /// The person's answer to a task put back with [resume], for the note of
  /// its next run. Taken once, like [_resuming].
  final Map<String, String> _answers = {};

  /// The run [takeResume] handed to the round now running, until it ends:
  /// a round that gave it back untouched (no segment ran) goes back to the
  /// question it stopped at.
  final Map<String, SuspendedRun> _handed = {};

  /// The meter owner of each task ([inferenceOwnerOf]).
  final Map<String, TaskInferenceOwner> _owners = {};
  bool _working = false;

  BackgroundAgentQueue({
    required BackgroundRunFn run,
    required BackgroundTaskStore store,
    this.onCompleted,
    this.onFinished,
    this.aftermath,
    this.onRemoved,
    this.guard,
    DateTime Function()? now,
    this.maxFinished = 50,
    this.maxIterations = 12,
    SuspendedRunStore? suspendedStore,
  }) : _run = run,
       _store = store,
       _suspendedStore = suspendedStore,
       _now = now ?? DateTime.now,
       super(const BackgroundQueueState());

  /// Writes [next] unless this queue has been disposed.
  ///
  /// The worker and [restore] are asynchronous, so they can outlive the
  /// provider that owns them — the app closing mid-run, or the queue being
  /// rebuilt while a load is in flight. A StateNotifier throws on read *and*
  /// write after dispose, so that used to surface as "Tried to use
  /// BackgroundAgentQueue after `dispose` was called" instead of the work
  /// simply stopping, which is all a dead queue can do.
  void _update(BackgroundQueueState Function(BackgroundQueueState) change) {
    // The read of `state` has to happen inside the guard too: a StateNotifier
    // throws on the getter after dispose, not only on the setter.
    if (!mounted) return;
    state = change(state);
  }

  /// Tells the listeners that something they derive from this queue but
  /// that is not in [state] changed ([canResume], [resumeLostOf]): a new
  /// state with [BackgroundQueueState.resumeRevision] one up, so both a
  /// plain listener and a `select` that includes the revision hear it.
  void _notifyDerived() =>
      _update((s) => s.copyWith(resumeRevision: s.resumeRevision + 1));

  /// True while [restore] is reading the store: a save in that window would
  /// write only what is in memory over the history still being read.
  bool _restoring = false;

  /// A save asked for while [restore] was in flight, done once it lands.
  bool _persistAfterRestore = false;

  /// The task file is there and [restore] could not read it (or it did not
  /// decode and the store could not move it aside): until the app closes
  /// nothing is saved, or this session's list would take the place of a
  /// history nobody read (a rename goes over a file with no read permission
  /// too).
  bool _unread = false;

  /// Loads persisted tasks, marking any that were mid-flight as interrupted —
  /// a killed process can't be resumed, and we never silently re-run work.
  ///
  /// The provider starts this without awaiting it, and the MCP spool can
  /// [enqueue] in the meantime. So the loaded history is merged *before*
  /// what is already in memory (a task enqueued during the load keeps its
  /// place and its status), never written over it, and saves are held back
  /// until the load has landed: before, the first enqueue's save could
  /// replace the file with that one task, and the history was gone.
  ///
  /// An office agent's task stopped at a question gets its run back from
  /// [_suspendedStore], so the answer goes on from the question; when the
  /// run is not there, [resumeLostOf] says why. Then the runs no task waits
  /// for any more are swept (a newer build's are left alone) — not when the
  /// task file did not read, nor while one set aside unread is still there
  /// ([BackgroundTaskSetAside]): remove that `.bad-*` file to sweep again.
  ///
  /// A task file whose content did not decode is out of the way (the store
  /// moved it aside), and saves go on. One that could not be read at all is
  /// still in its place: nothing is saved for the rest of the session
  /// ([_unread]).
  Future<void> restore() async {
    _restoring = true;
    try {
      final List<BackgroundTask> loaded;
      try {
        loaded = await _store.load();
      } on FormatException {
        // Il contenuto non si decodifica e lo store l'ha messo da parte:
        // «niente su disco» non vuol dire «niente in attesa», quindi nessuno
        // sweep delle run sospese. Salvare non copre più niente.
        return;
      } catch (_) {
        // Il file è ancora lì, non letto: nessuno sweep, e nessun save.
        _unread = true;
        return;
      }
      if (!mounted) return;
      _update((s) {
        final live = {for (final t in s.tasks) t.id};
        return s.copyWith(
          tasks: [
            ...sanitizeOnLoad([
              for (final t in loaded)
                if (!live.contains(t.id)) t,
            ]),
            ...s.tasks,
          ],
        );
      });
      final store = _suspendedStore;
      if (store == null) return;
      var changed = false;
      for (final t in state.tasks) {
        if (!_waitsOnQuestion(t) || _suspended.containsKey(t.id)) continue;
        final got = await _onDisk(() => store.load(t.id));
        if (!mounted) return;
        // Ancora ferma alla stessa domanda: nel frattempo nessuno l'ha
        // lasciata stare.
        final now = _find(t.id);
        if (now == null || !_waitsOnQuestion(now)) continue;
        if (got?.run case final run?) {
          _suspended[t.id] = run;
          _lost.remove(t.id);
        } else {
          _lost[t.id] = got?.lost ?? ResumeLost.notSaved;
        }
        changed = true;
      }
      if (!mounted) return;
      // Le run tornate dal disco cambiano canResume/resumeLostOf, che non
      // stanno nello stato: senza un nuovo stato i pannelli restavano a
      // «Ricomincia» finché qualcos'altro non li ridisegnava.
      if (changed) _notifyDerived();
      // Un file dei compiti messo da parte illeggibile: i compiti che vi
      // aspettavano una risposta non si conoscono, finché resta lì.
      final Object tasks = _store;
      if (tasks is BackgroundTaskSetAside && await tasks.hasSetAside()) {
        return;
      }
      if (!mounted) return;
      // Solo le run che qualcuno aspetta ancora: il file contiene ciò che
      // l'agente ha letto, e non resta dove non serve. Nessun await da qui
      // alla coda dello sweep: una run che si ferma a chiedere dopo salva
      // dopo lo sweep, una che si è fermata prima è già nell'elenco.
      final keep = {
        for (final t in state.tasks)
          if (_waitsOnQuestion(t)) t.id,
        ..._suspended.keys,
        ..._resuming.keys,
      };
      await _onDisk(() => store.sweep(keep));
    } finally {
      _restoring = false;
      // Also after a load that found the file undecodable: it was moved
      // aside, and a task enqueued meanwhile would otherwise be on disk
      // nowhere until its next change. Never over a file left unread.
      if (_persistAfterRestore && !_unread) {
        _persistAfterRestore = false;
        _capAndPersist();
      }
    }
  }

  /// An office agent's task stopped at its questions: the only kind whose
  /// run is ever on disk.
  static bool _waitsOnQuestion(BackgroundTask t) =>
      t.status == TaskStatus.needsInput &&
      t.agent != null &&
      t.pendingAskJson != null;

  /// Runs [op] on [_suspendedStore] after every one before it; its result,
  /// or null when it failed.
  Future<T?> _onDisk<T>(Future<T> Function() op) {
    final done = _disk.then((_) => op());
    _disk = done.then((_) {}, onError: (_) {});
    return done.then<T?>((v) => v, onError: (_) => null);
  }

  /// Saves the run [taskId] stopped at, to ask, without waiting: the GPU
  /// and the next task never wait for the disk. Too big, or a disk that
  /// fails: [resumeLostOf] says so.
  void _saveSuspended(String taskId, SuspendedRun run) {
    final store = _suspendedStore;
    if (store == null) return;
    _lost.remove(taskId);
    final done = _disk.then((_) => store.save(taskId, run));
    _disk = done.then((_) {}, onError: (_) {});
    // Solo se aspetta ancora quella domanda: un «Lascia stare» arrivato nel
    // frattempo ha già chiuso tutto.
    void lost(ResumeLost why) {
      if (!identical(_suspended[taskId], run)) return;
      _lost[taskId] = why;
      // Arriva dopo la transizione a «Serve te»: senza notifica, «troppo
      // grande» o il disco che fallisce non si vedevano.
      _notifyDerived();
    }

    done.then(
      (saved) => saved ? null : lost(ResumeLost.tooBig),
      onError: (_) => lost(ResumeLost.notSaved),
    );
  }

  /// Drops the run of [taskId] from disk, after whatever is pending there.
  void _dropSuspended(String taskId) {
    _lost.remove(taskId);
    final store = _suspendedStore;
    if (store == null) return;
    _onDisk(() => store.delete(taskId));
  }

  /// Why the questions of task [id] cannot be answered from where it
  /// stopped, or null when they can (or it has none). [ResumeLost.tooBig]
  /// can come while it still can, in this session: it will not after a
  /// restart.
  ResumeLost? resumeLostOf(String id) {
    final lost = _lost[id];
    if (lost != null) return lost;
    final t = _find(id);
    if (t == null || !_waitsOnQuestion(t) || _suspended.containsKey(id)) {
      return null;
    }
    return ResumeLost.notSaved;
  }

  /// Queued/running tasks from a previous session become interrupted on load.
  ///
  /// Except an office agent's task whose question was answered and whose
  /// resumed round never started (queued, its questions still on it): it
  /// goes back to waiting on them, so [restore] finds its run on disk and
  /// the person answers again. Nothing ran, and the GPU queue makes a long
  /// wait before the start the normal case: before, it became interrupted
  /// and the sweep deleted its run, leaving only «Riprova».
  static List<BackgroundTask> sanitizeOnLoad(List<BackgroundTask> tasks) => [
    for (final t in tasks)
      if (t.status == TaskStatus.queued &&
          t.agent != null &&
          t.pendingAskJson != null)
        t.copyWith(
          status: TaskStatus.needsInput,
          finishedAt: _lastAskedAt(t) ?? t.startedAt ?? t.createdAt,
        )
      else if (t.isActive)
        t.copyWith(
          status: TaskStatus.interrupted,
          outcome: classifyRun(
            completed: false,
            iterations: t.iterations,
            maxIterations: 0,
            interrupted: true,
          ),
        )
      else
        t,
  ];

  /// When task [t] last stopped at a question, from its events.
  static DateTime? _lastAskedAt(BackgroundTask t) {
    for (final e in t.events.reversed) {
      if (e.kind == TaskEventKind.asked) return e.at;
    }
    return null;
  }

  /// Adds a task to the queue and kicks the worker. Returns the new task id.
  /// A guarded (blocked) request is recorded as a failed task, not queued.
  ///
  /// [agent]: the task is that agent's (the office's «Affida»), and its run
  /// reads it again when it starts. With no [projectPath] it works in the
  /// agent's project; a different one makes the run fail closed.
  ///
  /// [origin]: who started the task; a program's work stays local in a
  /// cloud project.
  ///
  /// [words]: what the person wrote, when [prompt] is theirs and not a
  /// model's or a program's; [chatSession]: the conversation that hears how
  /// it ended. [kit]: what the person chose this job may use.
  String enqueue(
    String prompt, {
    String? projectPath,
    bool planMode = false,
    List<String> requiredQa = const [],
    AgentRef? agent,
    TaskOrigin origin = TaskOrigin.person,
    String? words,
    String? chatSession,
    WorkKit? kit,
  }) => _add(
    prompt,
    projectPath: projectPath,
    planMode: planMode,
    requiredQa: requiredQa,
    agent: agent,
    origin: origin,
    order: words == null || origin != TaskOrigin.person
        ? null
        : PersonOrder(words, _now()),
    chatSession: chatSession,
    kit: kit,
  );

  /// [enqueue], and [agentMandate]: how far that agent may go at most,
  /// pinned by an earlier run of the same work («Riprova» carries it). It
  /// only ever narrows: the run fails closed when the agent reads wider.
  String _add(
    String prompt, {
    String? projectPath,
    bool planMode = false,
    List<String> requiredQa = const [],
    AgentRef? agent,
    AgentMandate? agentMandate,
    String? retriedFrom,
    TaskOrigin origin = TaskOrigin.person,
    PersonOrder? order,
    String? chatSession,
    WorkKit? kit,
  }) {
    // Stored scrubbed: the planner, the run and «Riprova» read this text.
    final block = guard?.call(prompt);
    prompt = scrubSecretValues(
      prompt,
      projectPath: projectPath ?? agent?.projectPath,
    );
    final now = _now();
    final id = 'bgtask:${now.microsecondsSinceEpoch}';
    final task = BackgroundTask(
      id: id,
      prompt: prompt,
      projectPath: projectPath ?? agent?.projectPath,
      planMode: planMode,
      requiredQa: requiredQa,
      agent: agent,
      agentMandate: agent == null ? null : agentMandate,
      status: block == null ? TaskStatus.queued : TaskStatus.failed,
      createdAt: now,
      finishedAt: block == null ? null : now,
      error: block,
      origin: origin,
      order: order == null
          ? null
          : PersonOrder(
              scrubSecretValues(
                order.words,
                projectPath: projectPath ?? agent?.projectPath,
              ),
              order.at,
            ),
      chatSession: chatSession,
      kit: kit,
    );
    _update((s) => s.copyWith(tasks: [...s.tasks, task]));
    // Chi l'ha messo in coda: «Riprova» o l'ufficio («Hai affidato») sono
    // la persona; un compito qualunque entra in coda e basta.
    _note(
      id,
      retriedFrom != null
          ? TaskEvent(TaskEventKind.retried, now, text: retriedFrom)
          : TaskEvent(
              agent != null ? TaskEventKind.given : TaskEventKind.queued,
              now,
            ),
    );
    if (block != null) {
      _note(
        id,
        TaskEvent(TaskEventKind.ended, now, status: TaskStatus.failed.name),
      );
    }
    _persist();
    if (block == null) _drain();
    return id;
  }

  /// Cancels a task. A queued task is dropped immediately; a running one is
  /// flagged so the worker stops it after the current step.
  void cancel(String id) {
    final task = _find(id);
    if (task == null) return;
    if (task.status == TaskStatus.queued) {
      final now = _now();
      // Messo in coda da «Rispondi e riprendi» e mai partito: la run e la
      // risposta tenute per lui non servono più, nemmeno il file.
      _releaseResume(id);
      _replace(task.copyWith(status: TaskStatus.cancelled, finishedAt: now));
      _note(id, TaskEvent(TaskEventKind.cancelled, now));
      _note(
        id,
        TaskEvent(TaskEventKind.ended, now, status: TaskStatus.cancelled.name),
      );
      _persist();
    } else if (task.status == TaskStatus.running) {
      // Al clic, anche se lo stato cambia solo quando il passo finisce; un
      // secondo clic nello stesso giro non è un'altra azione.
      if (_cancelling.add(id)) {
        _note(id, TaskEvent(TaskEventKind.cancelled, _now()));
      }
      _activeSignal?.cancel();
    }
  }

  /// The running task started or stopped waiting for the chat to let go of
  /// the model: the panel says so instead of showing a spinner that seems
  /// stuck.
  void setWaitingForChat(bool waiting) =>
      _update((s) => s.copyWith(waitingForChat: waiting));

  /// Whether a task that stopped to ask can go on from where it was.
  bool canResume(String id) =>
      _find(id)?.status == TaskStatus.needsInput && _suspended.containsKey(id);

  /// «Riprendi»: puts a task that stopped to ask back in the queue, to go
  /// on from where it was with a fresh round of the autopilot. Your click
  /// is the consent for that round.
  ///
  /// [answer] («Rispondi e riprendi»): what the person replied to the
  /// question, handed to the first resumed segment as its note
  /// ([takeResumeNote]). Blank: no note of ours, as before.
  ///
  /// [askId]: the id of the question the answer is for. A task waiting on
  /// an office agent's questions ([BackgroundTask.pendingAsk]) goes on only
  /// with that question's id: an answer to an older one (the card read
  /// before the task asked again) never starts the run. Those questions
  /// stay on the task until the resumed round ends, so a resume that fails
  /// before any work (the agent's file changed) keeps them in sight.
  ///
  /// False, and nothing changes, when the task cannot resume or [askId] is
  /// not its question's.
  bool resume(String id, {String? answer, String? askId}) {
    final task = _find(id);
    if (task == null || !canResume(id)) return false;
    final question = task.pendingAsk;
    if (question != null && question.id != askId) return false;
    _resuming[id] = _suspended.remove(id)!;
    final text = answer?.trim() ?? '';
    if (text.isEmpty) {
      _answers.remove(id);
    } else {
      _answers[id] = text;
    }
    // Senza la riga di margine del giro prima: «segmento 8 di 8 · 88 di 90
    // min» restava sotto il giro nuovo finché questo non decideva. Lo
    // stesso per il misuratore: è del giro, e questo non ha misurato niente.
    _replace(
      task.copyWith(
        status: TaskStatus.queued,
        clearFinished: true,
        clearAutopilotLine: true,
        clearMeter: true,
      ),
    );
    _note(
      id,
      text.isEmpty
          ? TaskEvent(TaskEventKind.resumed, _now())
          : TaskEvent(TaskEventKind.answered, _now(), text: text),
    );
    _persist();
    _drain();
    return true;
  }

  /// Whether [resumeParts] has something to do: an ended team run with
  /// parts that failed, stopped or never started.
  bool canResumeParts(String id) => (_find(id)?.partsLeft ?? 0) > 0;

  /// «Riprendi le parti mancanti»: puts an ended team run back in the
  /// queue to do only the parts not done yet, with the engine of now. The
  /// parts done stay done, and the undo record goes on from there. False,
  /// and nothing changes, when there is nothing left to do.
  bool resumeParts(String id) {
    final task = _find(id);
    if (task == null || task.partsLeft == 0) return false;
    _replace(
      task.copyWith(
        status: TaskStatus.queued,
        clearFinished: true,
        clearAutopilotLine: true,
        clearMeter: true,
        clearError: true,
        teamSubtasks: List.unmodifiable([
          for (final s in task.teamSubtasks!)
            s.status == TeamSubtaskStatus.done ? s : s.again(),
        ]),
      ),
    );
    _note(id, TaskEvent(TaskEventKind.resumed, _now()));
    _persist();
    _drain();
    return true;
  }

  /// The words a task let go with [letGo] closes its summary with.
  static const letGoNote = 'Lasciato stare dalla persona.';

  /// «Lascia stare»: closes a task that stopped to ask the person and will
  /// not be answered. It ends cancelled, now, with [letGoNote] at the end of
  /// its summary (the question stays above it, as history); the run kept to
  /// resume it is dropped. Nothing runs: no model call, no GPU. Any other
  /// task is left as it is (you cancel those).
  void letGo(String id) {
    final task = _find(id);
    if (task == null || task.status != TaskStatus.needsInput) return;
    _suspended.remove(id);
    _resuming.remove(id);
    _answers.remove(id);
    _handed.remove(id);
    _dropSuspended(id);
    final before = task.summary?.trim() ?? '';
    _replace(
      task.copyWith(
        status: TaskStatus.cancelled,
        finishedAt: _now(),
        summary: before.isEmpty ? letGoNote : '$before\n\n$letGoNote',
        // Nessuno risponderà più: le domande non aspettano niente.
        clearPendingAsk: true,
      ),
    );
    _note(id, TaskEvent(TaskEventKind.letGo, _now()));
    _persist();
  }

  /// Where the run of [id] starts from: the point it stopped at when it was
  /// put back with [resume], null for a fresh start. Taken once: its file
  /// goes with it.
  SuspendedRun? takeResume(String id) {
    final run = _resuming.remove(id);
    if (run != null) {
      _dropSuspended(id);
      _handed[id] = run;
    }
    return run;
  }

  /// The note the next run of [id] starts with: the person's answer given
  /// to [resume], as [answerNote]; null when there was none. Taken once.
  String? takeResumeNote(String id) {
    final answer = _answers.remove(id);
    return answer == null ? null : answerNote(answer);
  }

  /// The run and the answer kept for task [id] by [resume] that its round
  /// never took ([takeResume]): a queued task cancelled before it started,
  /// or a run that failed before taking them. They go, and the run's file
  /// with them, unless the task is waiting on a question again.
  void _releaseResume(String id) {
    if (_resuming.remove(id) == null) return;
    _answers.remove(id);
    if (!_suspended.containsKey(id)) _dropSuspended(id);
  }

  /// A resumed round of an office agent's question that never reached the
  /// model: no segment ran (the engine down for the whole wait, or the run
  /// failed before taking its resume). Nothing happened, so task [id] goes
  /// back to where it was: waiting on the same question, its [run] in
  /// memory and on disk again. Before, it ended failed with its question
  /// cleared and the run gone, and the answer with it; or it went on later
  /// told «ha ripreso senza rispondere». [why]: what stopped it, for the
  /// event. The draft of the answer is the card's, and is still there.
  void _backToQuestion(String id, SuspendedRun run, String? why) {
    final t = _find(id);
    if (t == null) return;
    _resuming.remove(id);
    _answers.remove(id);
    _suspended[id] = run;
    _saveSuspended(id, run);
    final now = _now();
    _replace(
      t.copyWith(
        status: TaskStatus.needsInput,
        finishedAt: now,
        // La riga e il misuratore erano dell'attesa del motore, non di un
        // lavoro: la domanda torna com'era.
        clearAutopilotLine: true,
        clearMeter: true,
      ),
    );
    _note(id, TaskEvent(TaskEventKind.paused, now, text: why, steps: 0));
  }

  /// Whether the round of [task] that just ended gave back [handed], the
  /// run of an office agent's question, without a single segment: no step,
  /// no model turn, no new question, nothing done, and the very run it was
  /// handed as where to go on from (the driver's result when its opening
  /// wait for the engine ran out).
  bool _untouched(
    BackgroundTask task,
    SuspendedRun? handed,
    AgentRunResult result,
  ) =>
      handed != null &&
      task.agent != null &&
      task.pendingAskJson != null &&
      result.steps.isEmpty &&
      result.iterations == 0 &&
      result.pendingAsk == null &&
      !result.completed &&
      identical(result.resume, handed);

  /// How the person's answer reaches the model on the resumed run.
  static String answerNote(String answer) => 'Risposta della persona: $answer';

  /// The owner of the model calls of task [id] in the inference meter: the
  /// same object for as long as the task is in the list.
  TaskInferenceOwner inferenceOwnerOf(String id) =>
      _owners.putIfAbsent(id, () => TaskInferenceOwner._(id));

  /// The autopilot's margin line for a running task, for the panel, and
  /// its [meter] when it brings one. Nothing is written to disk: the meter
  /// is saved with the transition that ends the round.
  void noteAutopilot(String id, String line, {AutopilotMeter? meter}) {
    final t = _find(id);
    if (t != null && t.isActive) {
      _replace(t.copyWith(autopilotLine: line, meter: meter));
    }
  }

  /// One step of the running task [id]: its live count, and the current
  /// segment's on the meter when there is one. Nothing is written to disk.
  void noteStep(String id) {
    final t = _find(id);
    if (t == null) return;
    _replace(
      t.copyWith(stepCount: t.stepCount + 1, meter: t.meter?.withStep()),
    );
  }

  /// The only way an event reaches a task: [e] at the end of its events
  /// (capped, see [appendTaskEvent]). Writing them down is the caller's
  /// transition's job, never a write of its own.
  void _note(String id, TaskEvent e) {
    final t = _find(id);
    if (t == null) return;
    _replace(t.copyWith(events: appendTaskEvent(t.events, e)));
  }

  /// Re-runs a finished (failed/cancelled/interrupted/completed) task as a
  /// fresh queued task; the original record is left in place as history.
  /// The agent goes with it: «Riprova» never widens what the task may do.
  ///
  /// A task still waiting on its questions is let go first ([letGo]): the
  /// same request never runs twice for the same agent, the fresh one and
  /// the old one answered later, and the old question leaves the Scheda.
  void retry(String id) {
    final task = _find(id);
    if (task == null || task.isActive) return;
    if (task.status == TaskStatus.needsInput) letGo(id);
    _add(
      task.prompt,
      projectPath: task.projectPath,
      planMode: task.planMode,
      requiredQa: task.requiredQa,
      agent: task.agent,
      agentMandate: task.agentMandate,
      retriedFrom: task.id,
      // The same work: who started it does not change with «Riprova», nor
      // when they asked — a message already sent for it is not sent again.
      origin: task.origin,
      order: task.order,
      chatSession: task.chatSession,
      kit: task.kit,
    );
  }

  /// Pins how far the subagent of task [id] may go, the first time its
  /// run reads it (`TeamOrchestrator.onAgentPinned`). A mandate already
  /// pinned stays: a later run never moves it.
  void pinAgentMandate(String id, AgentMandate mandate) {
    final task = _find(id);
    if (task == null || task.agent == null || task.agentMandate != null) {
      return;
    }
    _replace(task.copyWith(agentMandate: mandate));
    _persist();
  }

  /// Removes a finished task from the list. A running/queued task is left
  /// alone — you cancel those, you don't dismiss them.
  void dismiss(String id) {
    final task = _find(id);
    if (task == null || task.isActive) return;
    _update(
      (s) => s.copyWith(tasks: s.tasks.where((t) => t.id != id).toList()),
    );
    _forget(id);
    onRemoved?.call(id);
    _persist();
  }

  /// What the queue keeps on the side for a task that left the list.
  void _forget(String id) {
    _suspended.remove(id);
    _resuming.remove(id);
    _answers.remove(id);
    _handed.remove(id);
    _owners.remove(id);
    _dropSuspended(id);
  }

  Future<void> _drain() async {
    if (_working) return;
    _working = true;
    try {
      while (mounted) {
        final next = _firstQueued();
        if (next == null) break;
        await _runOne(next);
      }
    } finally {
      _working = false;
    }
  }

  Future<void> _runOne(BackgroundTask task) async {
    // Cancelled between enqueue and dequeue → never start it.
    if (_cancelling.remove(task.id)) {
      final now = _now();
      _releaseResume(task.id);
      _replace(task.copyWith(status: TaskStatus.cancelled, finishedAt: now));
      _note(
        task.id,
        TaskEvent(TaskEventKind.ended, now, status: TaskStatus.cancelled.name),
      );
      _persist();
      onFinished?.call(_find(task.id)!, const []);
      return;
    }

    final startedAt = _now();
    _replace(task.copyWith(status: TaskStatus.running, startedAt: startedAt));
    _note(task.id, TaskEvent(TaskEventKind.started, startedAt));
    _update((s) => s.copyWith(activeId: task.id));
    final signal = CancellationSignal();
    _activeSignal = signal;
    // Every step of this run, kept for onFinished: a run that throws takes
    // its result with it, not what it already did.
    final steps = <AgentStep>[];

    try {
      final result = await _run(
        _find(task.id)!,
        onStep: (step) {
          steps.add(step);
          noteStep(task.id);
        },
        shouldContinue: () => !_cancelling.contains(task.id),
        signal: signal,
        onTeamProgress: (subtasks) {
          final t = _find(task.id);
          if (t == null) return;
          _replace(t.copyWith(teamSubtasks: subtasks));
          // Persist each checklist change — like status, it must survive a
          // restart, not just repaint the panel.
          _persist();
        },
      );

      final wasCancelled = _cancelling.remove(task.id) || signal.isCancelled;
      if (!mounted) return;
      // Il motore non ha risposto: una run che ha perso il suo motore non è
      // «completata». Prima un errore del trasporto lanciava e finiva qui
      // sotto come guasto; ora la run finisce pulita e lo dice il motivo.
      final cutByEngine =
          !wasCancelled && result.endReason == SegmentEndReason.transport;
      // Un ragionamento che ha esaurito i token lo dice com'è, con cosa
      // fare: il motore ha risposto.
      final engineError = cutByEngine ? result.transportStopText : null;
      // Le domande di un agente dell'ufficio fermo a `ask` (O2): solo un
      // compito con `agent` le tiene. Gli altri non sospendono mai (il loro
      // `ask` risponde «decidi tu»), e niente di loro finisce nel file.
      final question = !wasCancelled && !cutByEngine && task.agent != null
          ? result.pendingAsk
          : null;
      // Si è fermato a chiedere: «Serve te», non «completata». Prima un
      // compito fermo al limite di passi si leggeva finito. Una domanda è
      // sempre «Serve te», anche senza l'autopilota a dirlo.
      final asking =
          !wasCancelled &&
          !cutByEngine &&
          (result.askText != null || question != null);
      final handed = _handed.remove(task.id);
      // Nessun segmento è partito su una domanda dell'ufficio: torna alla
      // domanda, invece di finire «non riuscita» senza la sua run.
      if (!wasCancelled && _untouched(_find(task.id)!, handed, result)) {
        _backToQuestion(
          task.id,
          handed!,
          _firstLine(engineError ?? result.askText),
        );
        return;
      }
      final from = result.resume;
      if (asking && from != null) _suspended[task.id] = from;
      // Solo la run ferma a una domanda dell'ufficio va su disco: la
      // risposta arriva spesso dopo un riavvio, e senza il file potrebbe
      // solo ricominciare.
      if (question != null && from != null) _saveSuspended(task.id, from);
      final finishedAt = _now();
      final seen = wasCancelled || cutByEngine || asking
          ? null
          : aftermath?.call(_find(task.id)!);
      final failure = engineError ?? seen?.failure;
      final status = wasCancelled
          ? TaskStatus.cancelled
          : cutByEngine || failure != null
          ? TaskStatus.failed
          : asking
          ? TaskStatus.needsInput
          : TaskStatus.completed;
      final current = _find(task.id)!;
      _replace(
        current.copyWith(
          status: status,
          error: failure,
          completed: result.completed && failure == null,
          iterations: result.iterations,
          summary: asking
              ? (result.askText ?? askedLine(question!))
              : seen?.line != null && seen?.failure == null
              ? '${seen!.line}\n\n${result.summary}'
              : result.summary,
          // Le domande di questo giro, o nessuna: un giro che finisce senza
          // chiedere ha usato la risposta di prima.
          pendingAskJson: question?.toJson(),
          clearPendingAsk: question == null,
          stepCount: result.steps.length,
          finishedAt: finishedAt,
          // Il misuratore finale del driver; senza, quello visto per ultimo.
          meter: result.meter ?? current.meter,
          outcome: classifyRun(
            error: failure,
            // Senza l'autopilota nessuno decide il codice: una domanda lo
            // è comunque.
            stopCode: asking
                ? (result.stopCode ??
                      (question != null ? StopCode.question : null))
                : null,
            completed: result.completed,
            // Finita in prosa, senza `done`: «completed» da solo diceva
            // «ha fatto quello che le era chiesto».
            answered: result.endReason == SegmentEndReason.answered,
            // Il tetto dopo una verifica verde: probabilmente mancava solo
            // `done`.
            lastVerifyGreen: result.verifiedGreen,
            iterations: result.iterations,
            maxIterations: maxIterations,
            // Evidence, not the agent's own claim: a run that called no tool
            // changed nothing, whatever it says about itself.
            //
            // Contano solo gli strumenti che *cambiano* qualcosa. Prima il
            // predicato era «un qualunque risultato ok», e il `done` finale
            // è ok per costruzione: bastava che il modello dicesse «fatto»
            // perché una run a vuoto risultasse «passata — ha fatto quello
            // che le era stato chiesto». Leggere un file non è fare.
            // Una scrittura che ha trovato il file già così non ha cambiato
            // niente: l'esecutore non l'ha fatta.
            changedSomething: result.steps.any(
              (s) => s.results.any(
                (r) => r.ok && !r.unchanged && isChangingCall(r.call),
              ),
            ),
            cancelled: wasCancelled,
            policyRefusals: result.policyRefusals.length,
            delivery: result.delivery,
          ),
        ),
      );
      _note(
        task.id,
        question != null
            ? TaskEvent(
                TaskEventKind.asked,
                finishedAt,
                text: question.title,
                steps: result.steps.length,
              )
            : status == TaskStatus.needsInput
            ? TaskEvent(
                TaskEventKind.paused,
                finishedAt,
                text: _firstLine(result.askText),
                steps: result.steps.length,
              )
            : TaskEvent(
                TaskEventKind.ended,
                finishedAt,
                steps: result.steps.length,
                status: status.name,
              ),
      );
      if (!wasCancelled && !cutByEngine) {
        // Pass the record as just replaced — the stale `task` closure variable
        // predates the run and carries no timing.
        onCompleted?.call(_find(task.id)!, result.steps, result);
      }
    } catch (e) {
      // An abort can surface as an exception from the transport — a cancel in
      // progress is still a cancel, never a failure.
      final wasCancelling = _cancelling.remove(task.id) || signal.isCancelled;
      if (!mounted) return;
      // Fallita prima di prendere la run tenuta da «Rispondi e riprendi»
      // (motore giù con l'autopilota spento): niente è partito, e il
      // compito torna alla sua domanda.
      final kept = _resuming[task.id];
      final current = _find(task.id)!;
      if (!wasCancelling &&
          kept != null &&
          current.agent != null &&
          current.pendingAskJson != null) {
        _backToQuestion(task.id, kept, _firstLine(e.toString()));
        return;
      }
      _handed.remove(task.id);
      final finishedAt = _now();
      final status = wasCancelling ? TaskStatus.cancelled : TaskStatus.failed;
      _replace(
        _find(task.id)!.copyWith(
          status: status,
          error: wasCancelling ? null : e.toString(),
          finishedAt: finishedAt,
          outcome: classifyRun(
            completed: false,
            iterations: 0,
            maxIterations: maxIterations,
            cancelled: wasCancelling,
            error: wasCancelling ? null : e.toString(),
          ),
        ),
      );
      _note(
        task.id,
        TaskEvent(
          TaskEventKind.ended,
          finishedAt,
          steps: steps.length,
          status: status.name,
        ),
      );
    } finally {
      _activeSignal = null;
      _handed.remove(task.id);
      // Una run che non ha preso ciò che [resume] le aveva tenuto (fallita
      // prima, col motore giù e l'autopilota spento): non resta niente in
      // memoria né su disco.
      _releaseResume(task.id);
      if (mounted) {
        _update((s) => s.copyWith(clearActive: true));
        _capAndPersist();
        final finalTask = _find(task.id);
        if (finalTask != null) {
          onFinished?.call(finalTask, List.unmodifiable(steps));
        }
      }
    }
  }

  /// The first non-blank line of [text], for an event: the question's
  /// heading, not the whole «Mi serve» below it.
  static String? _firstLine(String? text) {
    if (text == null) return null;
    for (final line in text.split('\n')) {
      final t = line.trim();
      if (t.isNotEmpty) return t;
    }
    return null;
  }

  BackgroundTask? _firstQueued() {
    if (!mounted) return null;
    for (final t in state.tasks) {
      if (t.status == TaskStatus.queued) return t;
    }
    return null;
  }

  BackgroundTask? _find(String id) {
    if (!mounted) return null;
    for (final t in state.tasks) {
      if (t.id == id) return t;
    }
    return null;
  }

  void _replace(BackgroundTask updated) {
    _update(
      (s) => s.copyWith(
        tasks: [
          for (final t in s.tasks)
            if (t.id == updated.id) updated else t,
        ],
      ),
    );
  }

  /// Trims the oldest finished tasks beyond [maxFinished] (active tasks kept),
  /// then persists.
  void _capAndPersist() {
    if (!mounted) return;
    // Un compito fermo a una domanda (needsInput) non è finito: il tetto non
    // lo tocca, e non gli cancella la run che la risposta deve riprendere.
    final finished = state.tasks
        .where((t) => !t.isActive && t.status != TaskStatus.needsInput)
        .toList();
    if (finished.length > maxFinished) {
      final drop = finished
          .take(finished.length - maxFinished)
          .map((t) => t.id)
          .toSet();
      _update(
        (s) => s.copyWith(
          tasks: s.tasks.where((t) => !drop.contains(t.id)).toList(),
        ),
      );
      drop.forEach(_forget);
      drop.forEach(onRemoved ?? (_) {});
    }
    _persist();
  }

  void _persist() {
    if (!mounted) return;
    if (_unread) return;
    if (_restoring) {
      _persistAfterRestore = true;
      return;
    }
    // Best-effort; the store swallows its own errors.
    _store.save(state.tasks);
  }
}

/// Se [call] lascia una traccia nel mondo: [isChangingTool], più le azioni
/// che scrivono di uno strumento che per il resto legge. Un `click` o un
/// `type` del browser possono inviare un modulo o un messaggio su un sito:
/// una run fatta solo di quelli non è «non ha fatto niente».
bool isChangingCall(AgentToolCall call) => call.tool == ToolType.images
    // Cercare e controllare immagini guarda soltanto.
    ? !kImagesReadActions.contains(call.action?.trim().toLowerCase())
    : isChangingTool(call.tool) ||
          (call.tool == ToolType.browser &&
              kBrowserWriteActions.contains(call.action?.trim().toLowerCase()));

/// Quali strumenti lasciano una traccia nel mondo.
///
/// `done` e `read_file` no: sono, rispettivamente, il modo di dire «ho
/// finito» e di guardare. Contarli come prova di un cambiamento rendeva
/// irraggiungibile il verdetto «non ha fatto niente». Pubblico perché la
/// chat lo usa per le sue run: coda e chat non devono dare verdetti diversi.
bool isChangingTool(ToolType tool) => switch (tool) {
  ToolType.writeFile ||
  ToolType.editFile ||
  ToolType.generate ||
  ToolType.images ||
  ToolType.run ||
  ToolType.verify ||
  ToolType.remember ||
  // Una proposta salvata è una traccia che la persona troverà ad aspettarla.
  ToolType.proposeUpdate ||
  // Creare un'automazione lascia una traccia che sopravvive alla run.
  ToolType.schedule ||
  // Aprire o creare un progetto pure; il solo «list» in background è
  // comunque rifiutato (collaboratori null), quindi non arriva qui con ok.
  ToolType.projects ||
  // Installare un pacchetto è la traccia più concreta di tutte.
  ToolType.package ||
  // Aprire un'app pure, come aprire un progetto: senza, una run che apre
  // davvero la finestra chiesta chiudeva con «non ha cambiato nulla».
  ToolType.apps ||
  // Un file scritto sul telefono resta lì dopo la run.
  ToolType.phone ||
  // Un repo creato o un push restano su GitHub dopo la run.
  ToolType.github ||
  // Un thread aperto o un messaggio in coda restano dopo la run.
  ToolType.threads ||
  // Una proposta per la stanza resta ad aspettare la persona.
  ToolType.room ||
  // Un messaggio inviato o una bozza restano dopo la run.
  ToolType.whatsapp ||
  // Un reel o una storia restano sul profilo dopo la run.
  ToolType.instagram ||
  // Mouse, tastiera e comandi sul sistema lasciano tracce ovunque.
  ToolType.computer ||
  ToolType.mcp ||
  ToolType.mcpScript => true,
  ToolType.readFile ||
  ToolType.grep ||
  ToolType.listDir ||
  // Controllare link, velocità o leggere una pagina non lascia traccia.
  ToolType.seo ||
  // Una lettura della mappa del codice: non lascia traccia.
  ToolType.codeMap ||
  // Trovare uno strumento non è usarlo.
  ToolType.mcpSearch ||
  ToolType.fetch ||
  // Per strumento il browser legge, come fetch: `click` e `type` cambiano
  // la pagina, e li conta [isChangingCall].
  ToolType.browser ||
  ToolType.search ||
  ToolType.status ||
  // Una domanda: la traccia è la risposta, non un cambiamento.
  ToolType.ask ||
  // Leggere una skill: istruzioni, nessun cambiamento.
  ToolType.skill ||
  ToolType.done ||
  ToolType.unknown => false,
};
