import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/graph/source_changes_provider.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/theme/run_tone_style.dart';
import '../../../core/widgets/model_logo.dart';
import '../../../routes/app_routes.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/controllers/background_answers_provider.dart';
import '../../ai_assistant/controllers/project_agents_provider.dart';
import '../../ai_assistant/knowledge/agent_run_info.dart';
import '../../ai_assistant/models/agent_ref.dart';
import '../../ai_assistant/models/agent_tool_call.dart';
import '../../ai_assistant/models/autopilot_meter.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../ai_assistant/models/interaction.dart';
import '../../ai_assistant/models/interaction_draft.dart';
import '../../ai_assistant/models/project_agent.dart';
import '../../ai_assistant/models/run_tone.dart';
import '../../ai_assistant/screens/agent_runs_screen.dart'
    show showRunDetailSheet;
import '../../ai_assistant/services/background_agent_queue.dart'
    show BackgroundQueueState, ResumeLost;
import '../../ai_assistant/services/file_checkpoint.dart';
import '../../ai_assistant/services/project_agents_service.dart'
    show ProjectAgentsService;
import '../../ai_assistant/services/spoken_choice.dart' show matchSpokenChoice;
import '../../ai_assistant/widgets/chat/interaction_questions_form.dart';
import '../../ai_assistant/widgets/project/project_agents_panel.dart';
import '../../dashboard/controllers/run_overlay_providers.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../voice/voice_choice_target.dart';
import '../../voice/voice_router.dart' show voiceTextSinkProvider;
import '../guide/room_guide.dart';
import '../office/curriculum.dart';
import '../office/office_live.dart';
import '../office/presence.dart';
import '../office/roster.dart';
import '../office/station_offers.dart';
import '../office/task_timeline.dart';
import '../providers/office_presence_provider.dart';
import '../providers/office_roster_provider.dart';
import 'office_overlay.dart';
import 'button_tip.dart';
import 'room_dialog.dart';

/// What the person was writing in a Scheda: «Cosa deve fare?» and «La
/// tua risposta». The room keeps one per workstation, in memory only.
typedef CardDraft = ({String prompt, String answer});

/// No draft.
const CardDraft kEmptyDraft = (prompt: '', answer: '');

/// Why an office agent's questions can no longer be answered from where it
/// stopped (`BackgroundAgentQueue.resumeLostOf`), in words: only
/// «Ricomincia» is left.
String lostWords(ResumeLost lost, {AppLocalizations? l10n}) =>
    (l10n ?? italianL10n).acLost(lost.name);

/// The Scheda of an agent of the office (spec «Affidare, seguire,
/// rispondere»): who it is and what it may do, read fresh and read-only;
/// how it stands; «Cosa deve fare?» to hand it a task through the one
/// serial queue; the task to follow, cancel, retry, undo or answer; its
/// last runs.
///
/// The card never writes the agent: «Modifica nei Sottoagenti» opens the
/// real panel, the only writer of those files.
class AgentCard extends ConsumerStatefulWidget {
  /// The workstation whose agent this is.
  final String entityId;

  /// What the office calls it (the name, or «nome · progetto» when two
  /// drawn workstations share the name); null for the plain name.
  final String? label;

  /// Where the fields start: what the person wrote last time.
  final CardDraft draft;

  /// Every change of the fields, so the room keeps it when the card goes.
  final ValueChanged<CardDraft>? onDraft;

  final VoidCallback onClose;

  /// «Sposta»: the room's own editing, on this workstation.
  final VoidCallback onMove;

  /// What happened, with its tone, for the room's status line and for
  /// Orca.
  final RoomSay onSay;

  const AgentCard({
    super.key,
    required this.entityId,
    this.label,
    this.draft = kEmptyDraft,
    this.onDraft,
    required this.onClose,
    required this.onMove,
    required this.onSay,
  });

  @override
  ConsumerState<AgentCard> createState() => _AgentCardState();
}

class _AgentCardState extends ConsumerState<AgentCard> {
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  late final _prompt = TextEditingController(text: widget.draft.prompt);
  late final _answer = TextEditingController(text: widget.draft.answer);

  /// The rest of the card scrolls above «Cosa deve fare?».
  final _scroll = ScrollController();

  /// The pinned area at the bottom («Serve te», «Cosa deve fare?»).
  final _pinnedScroll = ScrollController();

  /// The raw error of a stopped task, shown under «Dettagli».
  bool _details = false;

  /// «Indaga e proponi» (Piano) unless the person picks «Esegui».
  bool _plan = true;

  /// The card itself, focused when it opens: Orca reads «Scheda di …» and
  /// Tab goes on inside it, not from the chip that opened it.
  final _focus = FocusNode(debugLabel: 'workspace3d.card');
  final _promptFocus = FocusNode(debugLabel: 'workspace3d.card.prompt');
  final _answerFocus = FocusNode(debugLabel: 'workspace3d.card.answer');

  /// What is said with Ctrl+M while the card is open (the AskPanel's
  /// pattern): one identity for the card's whole life, so a card that
  /// goes away clears the sink only if it is still its own — never the
  /// one the next card has just set.
  late final void Function(String) _sink = _heard;
  StateController<void Function(String)?>? _sinkCtrl;

  /// The room's page is the one on top: no dialog over it (the card's own
  /// «Rimettere i file com'erano?», the «Sottoagenti» panel…) and no page
  /// pushed over it («Tutti i lavori»). Covered, the card lets go of the
  /// dictation: the words go where the screen on top sends them, never
  /// into a field nobody sees.
  bool _onTop = true;

  /// The office question the voice may choose for now (O2): set while the
  /// card is on top and shows one single question it can answer, cleared
  /// when it goes. One identity per question, like [_sink].
  VoiceChoiceTarget? _choice;
  StateController<VoiceChoiceTarget?>? _choiceCtrl;

  /// «Mostra tutto» of the timeline: open for this task id only, so a
  /// card that follows another task starts with its last rows again.
  String? _timelineAllOf;

  /// The question on screen in the form, for the dictation into «Altro…».
  int _askStep = 0;
  String? _askStepOf;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final onTop = ModalRoute.isCurrentOf(context) ?? true;
    if (onTop == _onTop) return;
    _onTop = onTop;
    // Not while the tree builds: Riverpod refuses a change of state then.
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncSink());
  }

  /// Takes the dictation while the card is on top, lets it go (only if it
  /// is still its own) while something covers it.
  void _syncSink() {
    if (!mounted) return;
    final ctrl = ref.read(voiceTextSinkProvider.notifier);
    _sinkCtrl = ctrl;
    if (_onTop) {
      if (ctrl.state != _sink) ctrl.state = _sink;
    } else if (ctrl.state == _sink) {
      ctrl.state = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _prompt.addListener(_changed);
    _answer.addListener(_changed);
    // Letti freschi: aprire la Scheda rilegge i sottoagenti del progetto
    // (dopo il primo fotogramma: mai mentre l'albero si costruisce).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      final seat = _seat();
      if (seat != null && seat.ref.isValid) {
        ref.invalidate(projectAgentsProvider(seat.ref.projectPath));
      }
      _syncSink();
      _markSeen();
    });
  }

  /// A stopped agent's Scheda on screen: its «Fermo» has been seen, so it
  /// may now age like any outcome (`officeTasks`).
  void _markSeen() {
    if (!mounted) return;
    final seat = _seat();
    if (seat == null) return;
    final p = seatPresence(seat, ref.read(officePresenceProvider));
    final id = p.taskId;
    if (p.kind == PresenceKind.failed && id != null) {
      ref.read(officeSeenProvider.notifier).see(id);
    }
  }

  /// A field changed: redraw, and tell the room (only while this card
  /// lives: a controller that goes with the card notifies nobody).
  void _changed() {
    setState(() {});
    widget.onDraft?.call((prompt: _prompt.text, answer: _answer.text));
  }

  String _nameOf(OfficeSeat seat) => widget.label ?? seatName(seat);

  @override
  void dispose() {
    // Not during dispose: the tree is being finalized and Riverpod refuses
    // a change of state then.
    final c = _sinkCtrl;
    final mine = _sink;
    final cc = _choiceCtrl;
    final choice = _choice;
    if (c != null || (cc != null && choice != null)) {
      Future.microtask(() {
        try {
          if (c != null && c.state == mine) c.state = null;
          if (cc != null && choice != null && cc.state == choice) {
            cc.state = null;
          }
        } catch (_) {
          // The scope went away with the room.
        }
      });
    }
    _prompt.removeListener(_changed);
    _answer.removeListener(_changed);
    _prompt.dispose();
    _answer.dispose();
    _scroll.dispose();
    _pinnedScroll.dispose();
    _focus.dispose();
    _promptFocus.dispose();
    _answerFocus.dispose();
    super.dispose();
  }

  OfficeSeat? _seat() {
    for (final s in ref.read(officeRosterProvider)) {
      if (s.entityId == widget.entityId) return s;
    }
    return null;
  }

  /// The task the card follows: the one the presence speaks of, else the
  /// agent's last.
  BackgroundTask? _taskOf(
    OfficeSeat seat,
    AgentPresence presence,
    BackgroundQueueState queueState,
  ) {
    final mine = [
      for (final t in queueState.tasks)
        if (t.agent == seat.ref) t,
    ];
    return mine.where((t) => t.id == presence.taskId).firstOrNull ??
        mine.lastOrNull;
  }

  /// The agent's task that waits for the person: the one «Serve te» speaks
  /// of, or the oldest one waiting under another state (an agent at work
  /// never hides it, `AgentPresence.alsoNeedsYou`). It may be a team's.
  BackgroundTask? _askedOf(
    AgentPresence presence,
    BackgroundQueueState queueState,
  ) {
    final id = presence.kind == PresenceKind.needsYou
        ? presence.taskId
        : presence.waitingTaskId;
    if (id == null) return null;
    final t = queueState.tasks.where((t) => t.id == id).firstOrNull;
    return t?.status == TaskStatus.needsInput ? t : null;
  }

  /// Dictation: the field is chosen when the words arrive — the answer if
  /// it is on screen («Serve te» and it can resume), else «Cosa deve
  /// fare?» if the agent takes tasks. The words are added, never sent:
  /// handing off and resuming stay a gesture of the person.
  void _heard(String text) {
    if (!mounted || !_onTop) return;
    final words = text.trim();
    if (words.isEmpty) return;
    final seat = _seat();
    final asked = seat == null
        ? null
        : _askedOf(
            seatPresence(seat, ref.read(officePresenceProvider)),
            ref.read(backgroundAgentQueueProvider),
          );
    final answering =
        asked != null &&
        ref.read(backgroundAgentQueueProvider.notifier).canResume(asked.id);
    if (answering && asked.pendingAsk != null) {
      _heardForQuestion(asked.pendingAsk!, words);
      return;
    }
    final (TextEditingController, FocusNode, String)? target = answering
        ? (_answer, _answerFocus, _t.acWroteAnswer)
        : seat?.state == SeatState.seated
        ? (_prompt, _promptFocus, _t.acWrotePrompt)
        : null;
    if (target == null) {
      widget.onSay(_t.acNoTasksHere, tone: RoomTone.problem);
      return;
    }
    final (field, focus, said) = target;
    final before = field.text;
    final after = before.isEmpty
        ? words
        : before.endsWith(' ') || before.endsWith('\n')
        ? '$before$words'
        : '$before $words';
    field.value = TextEditingValue(
      text: after,
      selection: TextSelection.collapsed(offset: after.length),
    );
    focus.requestFocus();
    widget.onSay(said);
  }

  /// Ctrl+M while the card shows an office agent's questions, for the
  /// question on screen: an option's name chooses it (as the voice router
  /// does for a single question, [voiceChoiceTargetProvider]: that one never
  /// gets here); any other words go into its «Altro…». Never sent.
  ///
  /// Before, with two or more questions the name of an option was answered
  /// «di' il nome di un'opzione» forever where there was no «Altro…», and
  /// written into «Altro…» as text where there was.
  void _heardForQuestion(InteractionRequest request, String words) {
    final q = request.questions.isEmpty
        ? null
        : request.questions[_askStepOf == request.id
              ? _askStep.clamp(0, request.questions.length - 1)
              : 0];
    final draft = ref.read(backgroundAnswerDraftProvider(request.id).notifier);
    final index = q == null
        ? null
        : matchSpokenChoice(words, [for (final o in q.options) o.label]);
    if (q != null && index != null) {
      final label = q.options[index].label;
      final now = draft.state;
      // A voce si sceglie, mai si toglie: una scelta multipla già fatta
      // resta.
      final already = (now.choices[q.question] ?? const []).contains(label);
      final next = already && q.multiSelect ? now : now.pick(q, label);
      draft.state = InteractionDraft(
        choices: next.choices,
        texts: next.texts,
        byVoice: true,
      );
      widget.onSay(_t.acVoicePicked(label));
      return;
    }
    if (q == null || !q.allowText) {
      widget.onSay(_t.acChooseOnly, tone: RoomTone.problem);
      return;
    }
    final before = draft.state.texts[q.question] ?? '';
    final after = before.isEmpty
        ? words
        : before.endsWith(' ')
        ? '$before$words'
        : '$before $words';
    draft.state = draft.state.text(q, after);
    widget.onSay(_t.acWroteOther);
  }

  /// Sets or clears the question the voice may choose ([_choice]): [request]
  /// when the card shows one single question it can answer, else null.
  void _syncChoice(InteractionRequest? request) {
    if (!mounted) return;
    final ctrl = ref.read(voiceChoiceTargetProvider.notifier);
    _choiceCtrl = ctrl;
    final mine = _choice;
    if (request?.id == mine?.request.id && ctrl.state == mine) return;
    if (request == null) {
      if (mine != null && ctrl.state == mine) ctrl.state = null;
      _choice = null;
      return;
    }
    final next = VoiceChoiceTarget(
      request: request,
      fill: (answer) {
        if (!mounted) return;
        final draft = ref.read(
          backgroundAnswerDraftProvider(request.id).notifier,
        );
        final now = draft.state;
        draft.state = InteractionDraft(
          choices: {...now.choices, ...answer.choices},
          texts: now.texts,
          byVoice: true,
        );
      },
    );
    _choice = next;
    ctrl.state = next;
  }

  void _give(OfficeSeat seat) {
    final text = _prompt.text.trim();
    if (text.isEmpty) return;
    final queue = ref.read(backgroundAgentQueueProvider.notifier);
    final id = queue.enqueue(
      text,
      planMode: _plan,
      agent: seat.ref,
      words: text,
    );
    final task = ref
        .read(backgroundAgentQueueProvider)
        .tasks
        .where((t) => t.id == id)
        .firstOrNull;
    final name = _nameOf(seat);
    if (task?.status == TaskStatus.failed) {
      widget.onSay(
        _t.acNotGiven(name, task?.error ?? _t.acRefused),
        tone: RoomTone.problem,
      );
      return;
    }
    _prompt.clear();
    widget.onSay(
      _plan ? _t.acGivenPlan(name) : _t.acGivenRun(name),
      tone: RoomTone.done,
    );
  }

  /// «Ferma» (or «Togli dalla coda» for a task that has not started): a
  /// running task asks first, saying the task and what happens to the
  /// files it already wrote.
  Future<void> _cancel(BackgroundTask task, String name) async {
    final queue = ref.read(backgroundAgentQueueProvider.notifier);
    final say = widget.onSay;
    if (task.status != TaskStatus.running) {
      queue.cancel(task.id);
      say(_t.acDequeued, tone: RoomTone.done);
      return;
    }
    final ok = await roomConfirm(
      context,
      title: stopQuestion(roomName(name), l10n: context.l10n),
      body: stopBody(
        roomName(task.prompt, max: 120),
        writes: !task.planMode,
        l10n: context.l10n,
      ),
      keepKey: const ValueKey('workspace3d.card.cancel.keep'),
      go: RoomAction(
        key: const ValueKey('workspace3d.card.cancel.confirm'),
        label: _t.acStop,
        icon: AppIcons.stop,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (!ok) return;
    queue.cancel(task.id);
    say(stoppedWords(name, l10n: _t), tone: RoomTone.done);
  }

  /// How many changed files «Rimetti i file» lists before «e altri N».
  static const _restoreRows = 10;

  /// «Rimetti i file»: asks with the list of files, then puts them back. A
  /// restore that breaks half-way says how many it did and which file it
  /// could not write, and the files already back still reach the code map.
  Future<void> _undo(
    String taskId,
    String? root,
    FileCheckpoint checkpoint,
  ) async {
    // Taken before the dialog: what the person confirms runs even if the
    // card went away meanwhile (its `ref` cannot be read once disposed).
    final container = ProviderScope.containerOf(context, listen: false);
    final say = widget.onSay;
    final paths = checkpoint.paths;
    final total = checkpoint.length;
    String shown(String path) => projectRelative(path, root);
    final ok = await roomConfirm(
      context,
      title: context.l10n.rgRestoreQuestion,
      body: restoreBody(total, l10n: context.l10n),
      detail: _RestoreList(
        paths: [for (final p in paths.take(_restoreRows)) shown(p)],
        more: paths.length - _restoreRows,
      ),
      keepKey: const ValueKey('workspace3d.card.undo.keep'),
      go: RoomAction(
        key: const ValueKey('workspace3d.card.undo.confirm'),
        label: _t.acRestoreFiles,
        icon: AppIcons.undo,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (!ok) return;
    final changes = container.read(sourceChangesProvider);
    final done = <String>[];
    try {
      await checkpoint.restore(
        onRestored: (path) {
          done.add(path);
          changes.wroteFile(path);
        },
      );
    } on FileSystemException catch (e) {
      container.invalidate(backgroundUndoProvider(taskId));
      final file = e.path == null ? '?' : shown(e.path!);
      say(
        restorePartialWords(
          done.length,
          total,
          file,
          fileErrorWords(e.osError?.errorCode, l10n: _t),
          l10n: _t,
        ),
        tone: RoomTone.problem,
      );
      return;
    }
    container.invalidate(backgroundUndoProvider(taskId));
    say(restoredWords(done.length, l10n: _t), tone: RoomTone.done);
  }

  /// «Lascia stare»: the task that waits for the person closes without
  /// another round (`BackgroundAgentQueue.letGo`); no work on the GPU. It
  /// cannot be undone (the suspended run is forgotten, the typed answer
  /// goes), so it asks first, like stopping a running task.
  Future<void> _letGo(BackgroundTask task, OfficeSeat seat, String name) async {
    final asked = task.pendingAsk;
    final drafted = asked != null
        ? ref.read(backgroundAnswerDraftProvider(asked.id)).toAnswer()
        : null;
    final typed =
        _answer.text.trim().isNotEmpty ||
        (drafted != null &&
            (drafted.choices.isNotEmpty || drafted.texts.isNotEmpty));
    final ok = await roomConfirm(
      context,
      title: context.l10n.rgLetGoQuestion,
      body: letGoBody(
        roomName(task.prompt, max: 60),
        lost: typed ? (asked != null ? 'scelto' : 'scritto') : null,
        l10n: context.l10n,
      ),
      keepKey: const ValueKey('workspace3d.card.letgo.keep'),
      go: RoomAction(
        key: const ValueKey('workspace3d.card.letgo.confirm'),
        label: _t.acLetGo,
        icon: AppIcons.close,
        tone: RoomActionTone.danger,
        onPressed: () {},
      ),
    );
    if (!ok || !mounted) return;
    ref.read(backgroundAgentQueueProvider.notifier).letGo(task.id);
    _answer.clear();
    final now = seatPresence(seat, ref.read(officePresenceProvider));
    final busy =
        now.alsoNeedsYou > 0 ||
        switch (now.kind) {
          PresenceKind.queued ||
          PresenceKind.working ||
          PresenceKind.waitingForChat ||
          PresenceKind.needsYou => true,
          _ => false,
        };
    widget.onSay(
      busy ? _t.acLetGoBusy(name) : _t.acLetGoReady(name),
      tone: RoomTone.done,
    );
  }

  /// «Lascia stare», for a task in «Serve te» only.
  Widget _letGoButton(BackgroundTask task, OfficeSeat seat, String name) =>
      buttonTip(
        _t.acLetGoTip,
        OutlinedButton.icon(
          key: const ValueKey('workspace3d.card.letgo'),
          onPressed: () => unawaited(_letGo(task, seat, name)),
          icon: const Icon(AppIcons.close, size: 16),
          label: Text(_t.acLetGo),
        ),
      );

  /// Ctrl+Invio in a field: the same as its button, a deliberate gesture of
  /// the person at the keyboard (spec, decision 8). The voice never sends.
  Widget _ctrlEnter(VoidCallback onSend, Widget field) => CallbackShortcuts(
    bindings: {
      primaryActivator(LogicalKeyboardKey.enter): onSend,
      primaryActivator(LogicalKeyboardKey.numpadEnter): onSend,
    },
    child: field,
  );

  void _resume(BackgroundTask task, String name) {
    final answer = _answer.text.trim();
    final queue = ref.read(backgroundAgentQueueProvider.notifier);
    if (answer.isEmpty || !queue.canResume(task.id)) return;
    // La risposta è per la domanda che la Scheda mostra: se intanto il
    // compito ne ha fatta un'altra, non parte.
    if (!queue.resume(task.id, answer: answer, askId: task.pendingAsk?.id)) {
      return;
    }
    _answer.clear();
    widget.onSay(_t.acAnswered(name), tone: RoomTone.done);
  }

  /// «Rispondi e riprendi» (or Ctrl+Invio) on an office agent's questions,
  /// and «Decidi tu» ([skip]): the answer goes to the model as
  /// `toModelText`, for the question the card shows ([request]); if the task
  /// asked again meanwhile it does not start, and the card says so.
  void _answerAsk(
    BackgroundTask task,
    InteractionRequest request,
    String name, {
    bool skip = false,
  }) {
    final queue = ref.read(backgroundAgentQueueProvider.notifier);
    final draft = ref.read(backgroundAnswerDraftProvider(request.id));
    if (!queue.canResume(task.id)) return;
    if (!skip && !draft.complete(request)) return;
    final answer = skip
        ? const InteractionAnswer(skipped: true).toModelText(request)
        : draft.toAnswer().toModelText(request);
    if (!queue.resume(task.id, answer: answer, askId: request.id)) {
      widget.onSay(_t.acQuestionChanged, tone: RoomTone.problem);
      return;
    }
    widget.onSay(
      skip ? _t.acDecides(name) : _t.acAnswered(name),
      tone: RoomTone.done,
    );
  }

  /// «Modifica nei Sottoagenti»: il pannello vero, l'unico che scrive i
  /// file degli agenti, nel guscio della stanza. Con modifiche non salvate
  /// Esc, il clic fuori e ✕ chiedono (la domanda è quella del guscio);
  /// senza, chiudono.
  Future<void> _editAgents(String projectPath) async {
    final dirty = ValueNotifier(false);
    await showRoomDialog<void>(
      context,
      builder: (context) => RoomDialog(
        title: _t.acSubagentsOf(roomName(projectLabel(projectPath))),
        size: RoomDialogSize.wide,
        maxHeight: 620,
        tight: true,
        dirty: dirty,
        discardMessage: _t.acSubagentsDiscard,
        closeKey: const ValueKey('workspace3d.card.agents.close'),
        body: const [],
        panel: ProjectAgentsPanel(
          projectPath: projectPath,
          dirty: dirty,
          inRoom: true,
        ),
      ),
    );
    dirty.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seat = ref
        .watch(officeRosterProvider)
        .where((s) => s.entityId == widget.entityId)
        .firstOrNull;
    if (seat == null) return const SizedBox.shrink();
    // Un agente che si ferma mentre la Scheda è aperta: il suo «Fermo» la
    // persona lo vede qui, quindi è visto (dopo il fotogramma: mai mentre
    // l'albero si costruisce).
    ref.listen(officePresenceProvider, (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _markSeen());
    });
    final name = _nameOf(seat);
    final presence = seatPresence(seat, ref.watch(officePresenceProvider));
    final queueState = ref.watch(backgroundAgentQueueProvider);
    final task = _taskOf(seat, presence, queueState);
    final asked = _askedOf(presence, queueState);
    final answering =
        asked != null &&
        ref.read(backgroundAgentQueueProvider.notifier).canResume(asked.id);
    final listing = ref.watch(officeListingsProvider)[seat.ref.projectPath];
    final seated = seat.state == SeatState.seated;
    // La voce sceglie solo una domanda singola che la Scheda, in cima, può
    // mandare; dopo il fotogramma: mai mentre l'albero si costruisce.
    final spoken = asked?.pendingAsk;
    final choosable = answering && _onTop && spoken?.questions.length == 1
        ? spoken
        : null;
    if (choosable?.id != _choice?.request.id) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _syncChoice(choosable),
      );
    }

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: _t.acCardOf(name),
      child: Focus(
        focusNode: _focus,
        child: Material(
          key: const ValueKey('workspace3d.card'),
          // Opaca: la stanza dietro non si legge attraverso le parole.
          color: HudTheme.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
            side: BorderSide(
              color: HudTheme.violetSoft.withValues(alpha: 0.25),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, box) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Il nome e ✕ restano fermi in cima: scorrendo non si perde
                // di chi è la Scheda né come chiuderla.
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: _header(seat, name),
                ),
                // Tutto scorre fra il nome e il blocco «Cosa deve fare?»,
                // che resta in fondo e in vista a ogni altezza.
                Expanded(
                  child: Scrollbar(
                    controller: _scroll,
                    child: SingleChildScrollView(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _presenceLine(presence),
                          // Il compito che aspetta te sta sopra quello al
                          // lavoro: «Serve te» non sparisce mai.
                          if (asked != null && asked.id != task?.id)
                            ..._waitingFor(
                              asked,
                              seat,
                              name,
                              answerPinned: answering,
                            ),
                          if (task != null)
                            ..._follow(
                              task,
                              seat,
                              name,
                              presence,
                              answerPinned: answering,
                            ),
                          _section(_t.acWho),
                          ..._mandate(seat, listing?.agents),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              if (seat.ref.isValid)
                                OutlinedButton.icon(
                                  key: const ValueKey(
                                    'workspace3d.card.editAgents',
                                  ),
                                  onPressed: () =>
                                      _editAgents(seat.ref.projectPath),
                                  icon: const Icon(AppIcons.agents, size: 16),
                                  label: Text(_t.acEditInSubagents),
                                ),
                              OutlinedButton.icon(
                                key: const ValueKey('workspace3d.card.move'),
                                onPressed: widget.onMove,
                                icon: const Icon(AppIcons.officeMove, size: 16),
                                label: Text(_t.acMove),
                              ),
                            ],
                          ),
                          ..._runs(seat.ref, invite: seated && task == null),
                          // Con una domanda in attesa in fondo c'è la
                          // risposta: un compito nuovo si scrive qui sopra.
                          if (seated && answering)
                            ..._handOff(seat, name, dictation: false),
                        ],
                      ),
                    ),
                  ),
                ),
                // In fondo e sempre in vista la cosa da fare adesso: la
                // risposta quando l'agente aspetta la persona («Serve te»),
                // altrimenti «Cosa deve fare?».
                if (seated || answering)
                  // Mai più alto di tre quinti della Scheda: su una Scheda
                  // bassa scorre anche lui, con la barra di scorrimento in
                  // vista, e sopra resta posto per il compito e «Lascia
                  // stare». Le domande dell'agente tengono «Rispondi e
                  // riprendi» e «Decidi tu» fuori dallo scorrimento, sempre
                  // in vista: prima, con due opzioni a 1000×700, finivano
                  // sotto il bordo senza niente a dirlo.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: box.maxHeight.isFinite
                          ? box.maxHeight * 0.6
                          : double.infinity,
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(
                            color: HudTheme.violetSoft.withValues(alpha: 0.25),
                          ),
                        ),
                      ),
                      child: _pinned(
                        bounded: box.maxHeight.isFinite,
                        body: answering
                            ? _answerBlock(
                                asked,
                                name,
                                // Un altro compito è al lavoro sopra: la
                                // risposta dice per quale compito è.
                                named: asked.id != task?.id,
                              )
                            : _handOff(seat, name, dictation: true),
                        actions: answering && asked.pendingAsk != null
                            ? _askActions(asked, asked.pendingAsk!, name)
                            : null,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The pinned area at the bottom of the Scheda: [body] scrolls, with its
  /// scrollbar always in view, and [actions] (when there are) stay below
  /// it, never scrolled away. [bounded]: the card has a height, so the body
  /// may shrink to leave the actions their room.
  Widget _pinned({
    required bool bounded,
    required List<Widget> body,
    Widget? actions,
  }) {
    final scroll = Scrollbar(
      controller: _pinnedScroll,
      thumbVisibility: true,
      child: SingleChildScrollView(
        key: const ValueKey('workspace3d.card.pinned'),
        controller: _pinnedScroll,
        padding: EdgeInsets.fromLTRB(16, 4, 16, actions == null ? 16 : 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: body,
        ),
      ),
    );
    if (actions == null) return scroll;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (bounded) Flexible(child: scroll) else scroll,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: actions,
        ),
      ],
    );
  }

  Widget _header(OfficeSeat seat, String name) => Row(
    children: [
      Icon(
        seat.state == SeatState.seated
            ? AppIcons.officeSeated
            : AppIcons.officeSeat,
        size: 20,
        color: Colors.white.withValues(alpha: 0.8),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: Text(
                name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            // Il progetto, se il nome non lo dice già («Generalista ·
            // rete7» quando ce ne sono due).
            if (name == seatName(seat))
              Text(
                projectLabel(seat.ref.projectPath),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 12,
                ),
              ),
          ],
        ),
      ),
      IconButton(
        key: const ValueKey('workspace3d.card.close'),
        tooltip: _t.acClose,
        icon: const Icon(AppIcons.close, size: 18),
        color: Colors.white70,
        onPressed: widget.onClose,
      ),
    ],
  );

  Widget _presenceLine(AgentPresence p) => Row(
    key: const ValueKey('workspace3d.card.presence'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(presenceGlyph(p), size: 16, color: presenceGlyphColor(p)),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          presenceWords(p),
          style: const TextStyle(color: Colors.white, fontSize: 13),
        ),
      ),
    ],
  );

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 14, 0, 4),
    child: Semantics(
      header: true,
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.6),
          fontSize: 11,
          letterSpacing: 1.2,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );

  /// One «label: value» line; [mark] (a model's logo) leads it when given.
  Widget _line(String label, String value, {Key? key, Widget? mark}) {
    final text = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$label: ',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.6)),
          ),
          TextSpan(text: value),
        ],
      ),
      style: const TextStyle(color: Colors.white, fontSize: 13),
    );
    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 3),
      child: mark == null
          ? text
          : Row(
              children: [
                mark,
                Flexible(child: text),
              ],
            ),
    );
  }

  Widget _note(String text, {Key? key, Color? color}) => Padding(
    key: key,
    padding: const EdgeInsets.only(top: 4, bottom: 2),
    child: Text(
      text,
      style: TextStyle(
        color: color ?? Colors.white.withValues(alpha: 0.65),
        fontSize: 12,
      ),
    ),
  );

  /// Who it is and what it may do, as last read: read-only.
  List<Widget> _mandate(OfficeSeat seat, List<ProjectAgent>? team) {
    if (seat.state != SeatState.seated) {
      return [
        for (final p in seat.problems)
          _note(p, key: const ValueKey('workspace3d.card.problem')),
      ];
    }
    final agent = seat.agent;
    if (seat.ref.kind == AgentRefKind.generalist || agent == null) {
      return [_note(_t.acGeneralist)];
    }
    final tools = agent.tools;
    final readable = [
      for (final a in team ?? const <ProjectAgent>[])
        if (a.readable) a.id,
    ];
    final beyondTeam =
        readable.indexOf(agent.id) >= ProjectAgentsService.maxTeam;
    return [
      _line(
        _t.acRole,
        agent.role.isEmpty ? '—' : agent.role,
        key: const ValueKey('workspace3d.card.role'),
      ),
      _line(
        _t.acFolders,
        agent.folders.isEmpty || agent.folders.contains('.')
            ? _t.acWholeProject
            : agent.folders.join(', '),
      ),
      _line(
        _t.acTools,
        tools == null
            ? _t.acQueueTools
            // I nomi del file e del pannello «Sottoagenti» (read_file),
            // mai quelli del codice (readFile).
            : ([
                for (final t in tools) AgentToolCall.nameOf(t),
              ]..sort()).join(', '),
      ),
      _line(
        _t.acModel,
        agent.model ?? _t.acQueueModel,
        mark: ModelMark(model: agent.model, size: 14, gap: 6),
      ),
      for (final p in seat.problems) _note(_t.acNotice(p)),
      if (beyondTeam) _note(_t.acBeyondTeam),
    ];
  }

  /// Where Ctrl+M writes, said once under the field it fills. The long
  /// sentence is the field's own hint for Orca ([_dictationSpoken]).
  Widget _dictationHint() => _note(
    _t.acDictationHint.withKeys,
    key: const ValueKey('workspace3d.card.dictation'),
  );

  String get _dictationSpoken => _t.acDictationSpoken.withKeys;

  /// «Cosa deve fare?»: the field, two explicit choices, «Affida», the
  /// honest line. Fixed at the bottom of the card, so «Affida» is always in
  /// view. [dictation]: this is the field Ctrl+M fills now (no answer
  /// waiting).
  List<Widget> _handOff(
    OfficeSeat seat,
    String name, {
    required bool dictation,
  }) {
    final empty = _prompt.text.trim().isEmpty;
    return [
      _section(_t.acWhatToDo),
      Semantics(
        hint: dictation ? _dictationSpoken : null,
        child: _ctrlEnter(
          () {
            // Solo se «Affida» è acceso.
            if (_prompt.text.trim().isNotEmpty) _give(seat);
          },
          TextField(
            key: const ValueKey('workspace3d.card.prompt'),
            controller: _prompt,
            focusNode: _promptFocus,
            minLines: 2,
            maxLines: 4,
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: InputDecoration(
              hintText: _t.acWhatHint,
              hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
              isDense: true,
              border: const OutlineInputBorder(),
            ),
          ),
        ),
      ),
      const SizedBox(height: 6),
      Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ChoiceChip(
                  key: const ValueKey('workspace3d.card.mode.plan'),
                  visualDensity: VisualDensity.compact,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  label: Text(_t.acPlanMode),
                  selected: _plan,
                  onSelected: (_) => setState(() => _plan = true),
                ),
                ChoiceChip(
                  key: const ValueKey('workspace3d.card.mode.run'),
                  visualDensity: VisualDensity.compact,
                  labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                  label: Text(_t.acRunMode),
                  selected: !_plan,
                  onSelected: (_) => setState(() => _plan = false),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          buttonTip(
            empty ? _t.acWriteTask : _t.acQueueFor(name),
            FilledButton.icon(
              key: const ValueKey('workspace3d.card.give'),
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              onPressed: empty ? null : () => _give(seat),
              icon: const Icon(AppIcons.send, size: 16),
              label: Text(_t.acGive),
            ),
          ),
        ],
      ),
      _note(_t.acWorksAlone),
      if (dictation) _dictationHint(),
    ];
  }

  /// The agent's task to follow: steps, phase, the autopilot's line, and
  /// what can be done with it now.
  ///
  /// [answerPinned]: la domanda, il campo della risposta e «Rispondi e
  /// riprendi» sono in fondo alla Scheda ([_answerBlock]), non qui.
  List<Widget> _follow(
    BackgroundTask task,
    OfficeSeat seat,
    String name,
    AgentPresence presence, {
    required bool answerPinned,
  }) {
    final queue = ref.read(backgroundAgentQueueProvider.notifier);
    final checkpoint = task.isActive
        ? null
        : ref.watch(backgroundUndoProvider(task.id)).valueOrNull;
    final words = switch (task.status) {
      TaskStatus.cancelled => _t.acCancelled,
      // Solo questo compito: quello che aspetta te ha il suo blocco sopra.
      _ when presence.taskId == task.id => presenceWords(presence.alone),
      _ => presenceWords(
        derivePresence(tasks: [officeTaskOf(task)])[task.agent] ??
            AgentPresence.free,
      ),
    };
    final asking = task.status == TaskStatus.needsInput;
    final canResume = asking && queue.canResume(task.id);
    // La domanda si legge una volta, intera, sopra la risposta: qui lo
    // stato dice solo che serve la persona.
    final state = asking ? _t.acNeedsYou : words;
    return [
      _section(_t.acTheTask),
      Text(
        task.prompt,
        key: const ValueKey('workspace3d.card.task'),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 13),
      ),
      const SizedBox(height: 4),
      _line(
        _t.acState,
        state,
        key: const ValueKey('workspace3d.card.task.state'),
      ),
      _line(_t.acMode, task.planMode ? _t.acModePlan : _t.acModeRun),
      _line(_t.acSteps, '${task.stepCount}'),
      if (task.autopilotLine case final line?) _note(line),
      if (task.status == TaskStatus.failed && task.pendingAsk != null)
        ..._failedAnswer(task, task.pendingAsk!),
      if (task.status == TaskStatus.failed && task.error != null)
        ..._errorDetails(task.error!),
      if (asking && !answerPinned) ..._stuckQuestion(task, canResume),
      Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          if (task.isActive)
            OutlinedButton.icon(
              key: const ValueKey('workspace3d.card.cancel'),
              onPressed: () => _cancel(task, name),
              icon: const Icon(AppIcons.stop, size: 16),
              label: Text(
                task.status == TaskStatus.running
                    ? _t.acStop
                    : _t.acRemoveFromQueue,
              ),
            )
          else
            OutlinedButton.icon(
              key: const ValueKey('workspace3d.card.retry'),
              onPressed: () {
                queue.retry(task.id);
                widget.onSay(_t.acRequeued(name), tone: RoomTone.done);
              },
              icon: const Icon(AppIcons.refresh, size: 16),
              label: Text(asking ? _t.acRestart : _t.acRetry),
            ),
          if (asking) _letGoButton(task, seat, name),
          if (checkpoint != null)
            OutlinedButton.icon(
              key: const ValueKey('workspace3d.card.undo'),
              onPressed: () => _undo(task.id, task.projectPath, checkpoint),
              icon: const Icon(AppIcons.undo, size: 16),
              label: Text(_t.acRestoreFiles),
            ),
        ],
      ),
      ..._timeline(task),
      if (task.meter case final meter?) ..._meter(meter, live: task.isActive),
    ];
  }

  /// How many rows of the timeline are in view before «Mostra tutto».
  static const _timelineRows = 6;

  /// «Linea del tempo»: the totals, the last rows (all of them with
  /// «Mostra tutto»), only from recorded times (`taskTimeline`). It is
  /// redrawn on the clock's beat only while an interval is open.
  List<Widget> _timeline(BackgroundTask task) {
    if (timelineOpen(task)) ref.watch(runClockProvider);
    final line = taskTimeline(task, now: DateTime.now(), l10n: _t);
    if (!line.recorded) {
      return [
        _section(_t.acTimeline),
        _note(
          _t.acNoTimeline,
          key: const ValueKey('workspace3d.card.timeline.none'),
        ),
      ];
    }
    final all = _timelineAllOf == task.id;
    final entries = line.entries;
    final shown = all || entries.length <= _timelineRows
        ? entries
        : entries.sublist(entries.length - _timelineRows);
    final hidden = entries.length - shown.length;
    return [
      _section(_t.acTimeline),
      Text(
        _t.acTotals(
          durationWords(line.queued),
          durationWords(line.working),
          durationWords(line.waitedYou),
        ),
        key: const ValueKey('workspace3d.card.timeline.totals'),
        style: const TextStyle(color: Colors.white, fontSize: 13),
      ),
      if (line.clockJumped)
        _note(
          _t.acClockChanged,
          key: const ValueKey('workspace3d.card.timeline.clock'),
          color: HudTheme.amber,
        ),
      if (line.trimmed) _note(_t.acOldRowsGone),
      const SizedBox(height: 4),
      Column(
        key: const ValueKey('workspace3d.card.timeline'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, time) in timelineClockWords([
            for (final e in shown) e.at,
          ], l10n: _t).indexed)
            _timelineRow(shown[i], time),
        ],
      ),
      if (hidden > 0 || (all && entries.length > _timelineRows))
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('workspace3d.card.timeline.all'),
            onPressed: () =>
                setState(() => _timelineAllOf = all ? null : task.id),
            child: Text(all ? _t.acShowLatest : _t.acShowAll(hidden)),
          ),
        ),
    ];
  }

  /// One row of the timeline: its sign, the local time, the words. One
  /// sentence for Orca.
  Widget _timelineRow(TimelineEntry e, String time) {
    final words = e.words;
    final end = RegExp(r'[.?!…]$').hasMatch(words) ? '' : '.';
    // The tints of the presence (`presenceColor`): the queue and the end
    // stay quiet, the end's outcome is in its words.
    final quiet = Colors.white.withValues(alpha: 0.6);
    final (glyph, color) = switch (e.mark) {
      TimelineMark.person => (AppIcons.timelinePerson, HudTheme.accent),
      TimelineMark.queue => (AppIcons.timelineQueue, quiet),
      TimelineMark.work => (AppIcons.timelineWork, HudTheme.violetSoft),
      TimelineMark.waitsYou => (AppIcons.timelineWaitsYou, HudTheme.amber),
      TimelineMark.end => (AppIcons.timelineEnd, quiet),
    };
    return Semantics(
      label: '$time, $words$end',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(glyph, size: 14, color: color),
            ),
            const SizedBox(width: 6),
            Text(
              time,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 12,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                words,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// «Tetti dell'autopilota · questo giro»: each ceiling in words, with a
  /// bar where the number exists; a full bar also says «al tetto».
  List<Widget> _meter(AutopilotMeter m, {required bool live}) => [
    _section(_t.acAutopilotCaps),
    Column(
      key: const ValueKey('workspace3d.card.meter'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in meterRows(m, live: live, l10n: _t)) _meterRow(r),
      ],
    ),
    _note(_t.acCapsReset),
  ];

  Widget _meterRow(({String label, String value, double? fraction}) r) {
    final fraction = r.fraction;
    final full = fraction != null && fraction >= 1;
    final words = fraction == null
        ? '${r.label}: ${r.value}'
        : '${r.label} ${r.value}${full ? ' · ${_t.ttAtCeiling}' : ''}';
    return Semantics(
      label: words,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              words,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
            if (fraction != null) ...[
              const SizedBox(height: 3),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: fraction,
                  minHeight: 4,
                  backgroundColor: HudTheme.background,
                  color: fraction >= 0.8 ? HudTheme.amber : HudTheme.violetSoft,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// «Aspetta te»: another task of the agent stopped to ask while it works
  /// on this one — its request, the question (when the answer is not pinned
  /// at the bottom), «Lascia stare», and «Ricomincia» when it cannot go on
  /// from where it was.
  List<Widget> _waitingFor(
    BackgroundTask task,
    OfficeSeat seat,
    String name, {
    required bool answerPinned,
  }) {
    final queue = ref.read(backgroundAgentQueueProvider.notifier);
    final canResume = queue.canResume(task.id);
    return [
      _section(_t.acWaitsForYou),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(AppIcons.hand, size: 14, color: HudTheme.amber),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              task.prompt,
              key: const ValueKey('workspace3d.card.waiting'),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
        ],
      ),
      if (!answerPinned) ..._stuckQuestion(task, canResume),
      const SizedBox(height: 4),
      Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          if (!canResume)
            OutlinedButton.icon(
              key: const ValueKey('workspace3d.card.waiting.retry'),
              onPressed: () {
                queue.retry(task.id);
                widget.onSay(_t.acRequeued(name), tone: RoomTone.done);
              },
              icon: const Icon(AppIcons.refresh, size: 16),
              label: Text(_t.acRestart),
            ),
          _letGoButton(task, seat, name),
        ],
      ),
    ];
  }

  /// The question of a task that cannot go on from where it stopped (after
  /// a restart): its questions read-only and why, or the plain question
  /// and the line of before.
  List<Widget> _stuckQuestion(BackgroundTask task, bool canResume) {
    final request = task.pendingAsk;
    if (request == null) {
      return [_question(task), if (!canResume) _note(_t.acAfterRestart)];
    }
    final lost = ref
        .read(backgroundAgentQueueProvider.notifier)
        .resumeLostOf(task.id);
    // Prima il perché, poi le domande da rileggere.
    return [
      if (!canResume)
        _note(
          lostWords(lost ?? ResumeLost.notSaved, l10n: _t),
          key: const ValueKey('workspace3d.card.lost'),
          color: HudTheme.amber,
        ),
      _questionsForm(request, enabled: false),
    ];
  }

  /// A resume with the person's answer that failed before any work (the
  /// agent's file changed): the questions and what was chosen stay, read
  /// only, with why the answer did not go and the way to the panel.
  List<Widget> _failedAnswer(BackgroundTask task, InteractionRequest request) {
    final error = task.error?.trim() ?? '';
    final first = error
        .split('\n')
        .firstWhere(
          (l) => l.trim().isNotEmpty,
          orElse: () => _t.acUnknownReason,
        );
    final seat = _seat();
    return [
      _questionsForm(request, enabled: false),
      _note(
        _t.acAnswerNotSent(first.trim()),
        key: const ValueKey('workspace3d.card.failed.answer'),
        color: HudTheme.amber,
      ),
      if (seat != null && seat.ref.isValid)
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('workspace3d.card.failed.editAgents'),
            onPressed: () => _editAgents(seat.ref.projectPath),
            icon: const Icon(AppIcons.agents, size: 16),
            label: Text(_t.acEditInSubagents),
          ),
        ),
    ];
  }

  /// The office agent's questions, as choices ([InteractionQuestionsForm]),
  /// on the draft of [request]: the card is the only one that writes it.
  Widget _questionsForm(InteractionRequest request, {required bool enabled}) {
    final draft = ref.watch(backgroundAnswerDraftProvider(request.id));
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: InteractionQuestionsForm(
        key: const ValueKey('workspace3d.card.questions'),
        request: request,
        draft: draft,
        enabled: enabled,
        onChanged: (d) =>
            ref.read(backgroundAnswerDraftProvider(request.id).notifier).state =
                d,
        onStep: (step) {
          _askStep = step;
          _askStepOf = request.id;
        },
      ),
    );
  }

  Widget _question(BackgroundTask task) => _note(
    task.summary ?? _t.acStoppedToAsk,
    key: const ValueKey('workspace3d.card.question'),
    color: HudTheme.amber,
  );

  /// «Serve te»: la domanda (una volta, intera), il campo della risposta e
  /// «Rispondi e riprendi». In fondo alla Scheda al posto di «Cosa deve
  /// fare?»: è la cosa urgente, e resta in vista a ogni altezza. [named]:
  /// un altro compito è al lavoro più sopra, e il blocco dice per quale
  /// compito è la risposta.
  List<Widget> _answerBlock(
    BackgroundTask task,
    String name, {
    bool named = false,
  }) => [
    _section(named ? _t.acNeedsYouTask : _t.acNeedsYou),
    if (task.pendingAsk case final request?)
      ..._askBlock(task, request, name, named: named)
    else
      ..._freeAnswer(task, name, named: named),
  ];

  /// An office agent's questions (O2): the choices, «Rispondi e riprendi»
  /// (only with every question answered), «Decidi tu». Ctrl+Invio in the
  /// form is «Rispondi e riprendi»; Invio and Esc alone never resume.
  List<Widget> _askBlock(
    BackgroundTask task,
    InteractionRequest request,
    String name, {
    required bool named,
  }) {
    final draft = ref.watch(backgroundAnswerDraftProvider(request.id));
    final queue = ref.read(backgroundAgentQueueProvider.notifier);
    final ready = draft.complete(request) && queue.canResume(task.id);
    final picked = [
      for (final q in request.questions) ...?draft.choices[q.question],
    ];
    final single = request.questions.length == 1;
    return [
      if (named)
        Text(
          '«${task.prompt}»',
          key: const ValueKey('workspace3d.card.answer.task'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      Semantics(
        hint: single ? _choiceSpoken : _choicesSpoken,
        child: _ctrlEnter(() {
          // Solo se «Rispondi e riprendi» è acceso.
          if (ready) _answerAsk(task, request, name);
        }, _questionsForm(request, enabled: true)),
      ),
      if (draft.byVoice && picked.isNotEmpty)
        _note(
          _t.acVoicePicked(picked.join(', ')),
          key: const ValueKey('workspace3d.card.voice'),
        ),
      if (queue.resumeLostOf(task.id) == ResumeLost.tooBig)
        _note(_t.acTooBigWarn, color: HudTheme.amber),
      _note(
        single ? _t.acVoiceChoose.withKeys : _t.acVoiceChooseMany.withKeys,
        key: const ValueKey('workspace3d.card.dictation'),
      ),
      _note(_t.acResumeIsRound),
    ];
  }

  /// The hint of a form of two or more questions: the voice chooses in
  /// the one on screen, and dictates only where it has «Altro…».
  String get _choicesSpoken => _t.acChoicesSpoken.withKeys;

  /// «Rispondi e riprendi» and «Decidi tu» for an office agent's questions:
  /// below the scrolling questions, always in view ([_pinned]).
  Widget _askActions(
    BackgroundTask task,
    InteractionRequest request,
    String name,
  ) {
    final draft = ref.watch(backgroundAnswerDraftProvider(request.id));
    final queue = ref.read(backgroundAgentQueueProvider.notifier);
    final ready = draft.complete(request) && queue.canResume(task.id);
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        buttonTip(
          ready ? _t.acSendAnswers(name) : _t.acAnswerAll,
          FilledButton.icon(
            key: const ValueKey('workspace3d.card.resume'),
            onPressed: ready ? () => _answerAsk(task, request, name) : null,
            icon: const Icon(AppIcons.play, size: 16),
            label: Text(_t.acAnswerResume),
          ),
        ),
        buttonTip(
          _t.acDecideTip(name),
          OutlinedButton.icon(
            key: const ValueKey('workspace3d.card.decide'),
            onPressed: () => _answerAsk(task, request, name, skip: true),
            icon: const Icon(AppIcons.handOver, size: 16),
            label: Text(_t.acDecideYou),
          ),
        ),
      ],
    );
  }

  String get _choiceSpoken => _t.acChoiceSpoken.withKeys;

  /// The answer in words, for a task that stopped without structured
  /// questions (the autopilot's «Serve te»).
  List<Widget> _freeAnswer(
    BackgroundTask task,
    String name, {
    required bool named,
  }) => [
    if (named)
      Text(
        '«${task.prompt}»',
        key: const ValueKey('workspace3d.card.answer.task'),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    _question(task),
    const SizedBox(height: 4),
    Semantics(
      hint: _dictationSpoken,
      child: _ctrlEnter(
        () => _resume(task, name),
        TextField(
          key: const ValueKey('workspace3d.card.answer'),
          controller: _answer,
          focusNode: _answerFocus,
          minLines: 1,
          maxLines: 4,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: InputDecoration(
            hintText: _t.acYourAnswer,
            hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.55)),
            isDense: true,
            border: const OutlineInputBorder(),
          ),
        ),
      ),
    ),
    const SizedBox(height: 6),
    Align(
      alignment: Alignment.centerLeft,
      child: FilledButton.icon(
        key: const ValueKey('workspace3d.card.resume'),
        onPressed: _answer.text.trim().isEmpty
            ? null
            : () => _resume(task, name),
        icon: const Icon(AppIcons.play, size: 16),
        label: Text(_t.acAnswerResume),
      ),
    ),
    _dictationHint(),
    _note(_t.acResumeIsRound),
  ];

  /// «Fermo» says the error in words (`failureWords`); the raw text, for
  /// whoever wants to read it or copy it, stays behind «Dettagli».
  List<Widget> _errorDetails(String error) => [
    Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        key: const ValueKey('workspace3d.card.details'),
        onPressed: () => setState(() => _details = !_details),
        icon: Icon(
          _details ? AppIcons.chevronUp : AppIcons.chevronDown,
          size: 16,
        ),
        label: Text(_details ? _t.acHideDetails : _t.acDetails),
      ),
    ),
    if (_details)
      Container(
        key: const ValueKey('workspace3d.card.details.text'),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: HudTheme.background,
          borderRadius: BorderRadius.circular(6),
        ),
        child: SelectableText(
          error,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: 12,
            fontFamily: 'monospace',
          ),
        ),
      ),
  ];

  /// The agent's curriculum (its runs in memory, counted honestly), its
  /// last five runs, each opening the run's detail, and the way to all.
  /// [invite]: it takes tasks and has none, so an empty curriculum
  /// invites one.
  List<Widget> _runs(AgentRef agent, {required bool invite}) {
    final runs = ref.watch(officeAgentRunsProvider(agent));
    final curriculum = ref.watch(officeAgentCurriculumProvider(agent));
    final now = ref.watch(runClockProvider).valueOrNull ?? DateTime.now();
    final read = curriculumLines(curriculum, now: now);
    final lines = curriculum.runs == 0 && invite
        ? [_t.acNoTasksYet, ...read.skip(1)]
        : read;
    return [
      _section(_t.acResume),
      Column(
        key: const ValueKey('workspace3d.card.curriculum'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                line,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
        ],
      ),
      if (runs.isNotEmpty) ...[
        // «Lavori», non «run»: la parola della stanza per la persona.
        _section(_t.acRecentWork),
        for (final r in runs) _runRow(r, now),
      ],
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          key: const ValueKey('workspace3d.card.allRuns'),
          onPressed: () => Navigator.of(context).pushNamed(AppRoutes.agentRuns),
          child: Text(_t.acAllWork),
        ),
      ),
    ];
  }

  /// The run's detail, the same sheet as Agent Runs dressed for the room:
  /// the panels' ground and a ✕ that closes it.
  void _openRun(String nodeId) => showRunDetailSheet(
    context,
    ref,
    nodeId,
    background: HudTheme.panel,
    showClose: true,
  );

  /// One run: its request, how it went in the verdict's words with the
  /// tone's glyph beside them (never the colour alone), and when. A real
  /// button: it opens the run's detail, the same sheet as Agent Runs.
  Widget _runRow(AgentRunInfo r, DateTime now) {
    final tone = runToneOfInfo(r);
    final style = RunToneStyle.of(tone.tone);
    final when = formatRunAgo(r.endedAt ?? r.startedAt, now: now);
    final text = '${r.prompt} — ${tone.text} · $when';
    return Semantics(
      key: ValueKey('workspace3d.card.run.${r.nodeId}'),
      button: true,
      label: text,
      excludeSemantics: true,
      onTap: () => _openRun(r.nodeId),
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => _openRun(r.nodeId),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(style.icon, size: 14, color: style.color),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// [path] as the person reads it: relative to the project [root] when it
/// is inside it, whole otherwise.
String projectRelative(String path, String? root) {
  if (root == null || root.isEmpty) return path;
  final base = root.endsWith('/') ? root : '$root/';
  return path.startsWith(base) ? path.substring(base.length) : path;
}

/// The files «Rimetti i file» puts back, one per row, then «e altri N»
/// ([more]) for those that do not fit. Inside the confirmation's body,
/// which scrolls.
class _RestoreList extends StatelessWidget {
  final List<String> paths;
  final int more;

  const _RestoreList({required this.paths, required this.more});

  @override
  Widget build(BuildContext context) {
    final ink = Colors.white.withValues(alpha: 0.85);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, path) in paths.indexed)
            Padding(
              key: ValueKey('workspace3d.card.undo.path.$i'),
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                children: [
                  Icon(AppIcons.file, size: 13, color: HudTheme.violetSoft),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: ink, fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
          if (more > 0)
            Padding(
              padding: const EdgeInsets.only(left: 19, top: 1),
              child: Text(
                moreFilesWords(more, l10n: context.l10n),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 12.5,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
