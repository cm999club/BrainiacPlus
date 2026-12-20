// The code map's A/B measure (F7 spec §9), on scratch copies of real
// projects, against the local model.
//
// It lives in tool/, so the gate never runs it, and it measures nothing
// unless a session is named: only with the user's OK, one GPU session at a
// time, with the model free (GET /slots, checked before every run):
//
//   F7_EVAL_SESSION=1 EVAL_URL=http://127.0.0.1:8081 EVAL_MODEL=qwen3.8-27b \
//     flutter test tool/code_map_eval_test.dart
//
// The decisive measure (spec §15.8): 5 samples per arm, at most ~75 min of
// GPU per session on the 2026-10-13 timings ([sessionGpuMinutes]):
//
//   session 1: T1 and T2, ~57 min     session 2: T1b and T3, ~40 min
//   session 3: T4, ~41 min (F7_SAMPLES_T4=3: ~25 min)
//
// F7_EVAL_SESSION also takes task ids joined by commas (`T3,T1b`), and P
// for the planner's 8 calls (measured on 2026-10-13, not part of the plan).
// A session can stop and start again: a run whose row is a sample is never
// run again (rows keyed by task, arm and sample), and the copy a stopped
// run left is removed first. A run the model or its transport cut short
// is no sample: its row is written marked `invalid` (with its `endReason`),
// the measure stops, and the rerun runs it again. So is a run one of whose
// requests did not carry what production sends for its arm (`fidelity`).
//
// The criteria of §9 on the rows written so far, with no model:
//
//   F7_EVAL_REPORT=1 flutter test tool/code_map_eval_test.dart
//
// Everything goes under /tmp/claude-1000/f7-eval-n5/ (F7_EVAL_OUT, which
// must be under the system temp; the 2026-10-13 measure is in
// /tmp/claude-1000/f7-eval/): rows.jsonl (one JSON per run), bodies/ (each
// request as the model received it, its FNV-1a 64 in the run's row), the
// copies (<task>-<arm>-<n>/<project>/, deleted after their row unless
// F7_KEEP_COPIES=1), fixtures/t1b/ and verdicts.json. The originals are
// only read: copied with `cp -a` (without build/ and .dart_tool/), and
// checked before and after every run (git status, size and time of every
// file); a change stops the measure. Their places: F7_RETE7, F7_BP,
// F7_LUMENBISTRO (defaults below).
//
// `flutter test`, not `dart run`: buildAgenticRunner needs Flutter's
// foundation library, like tool/propose_eval_test.dart.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:brainiac_plus/core/model_params/model_profile.dart';
import 'package:brainiac_plus/features/settings/providers/model_params_provider.dart';
import 'package:brainiac_plus/core/model_params/model_params_resolver.dart';
import 'package:brainiac_plus/core/graph/source_changes.dart';
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/core/services/local_ai_presets.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/project_kind.dart' show shellQuote;
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/brainiac_mcp_server.dart'
    show newestRunMemory, runMemoryCandidates;
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_graph_access.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_text.dart'
    show CodeMapLimits;
import 'package:brainiac_plus/features/ai_assistant/services/code_map_tool.dart'
    show IoCodeMapDisk, codeMapTurnQuota, isCodeMapRepeat;
import 'package:brainiac_plus/features/ai_assistant/services/team_orchestrator.dart';
import 'package:brainiac_plus/features/ai_assistant/services/type_api_notes.dart'
    show typeApiNotes;
import 'package:brainiac_plus/features/dashboard/controllers/project_run_controller.dart'
    show buildConsoleResolvePrompt;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// ---------------------------------------------------------------------------
// Arms and tasks (§9)
// ---------------------------------------------------------------------------

/// The arms of §9: values of [CodeMapFeatures], every switch written out.
///
/// Never [CodeMapFeatures.shipped]: since 843da11 production turns the
/// planner map on, and a baseline that followed `shipped` would follow
/// every switch a measure turns on. `plannerMap` is production's in every
/// arm: the runner never reads it (only the team planner does), so the
/// arms differ in `brief`, `tool` and `api` alone.
enum EvalArm {
  a(
    'A',
    CodeMapFeatures(brief: false, tool: false, api: false, plannerMap: true),
  ),
  c(
    'C',
    CodeMapFeatures(brief: true, tool: false, api: false, plannerMap: true),
  ),
  b(
    'B',
    CodeMapFeatures(brief: true, tool: true, api: false, plannerMap: true),
  ),
  bPrime(
    "B'",
    CodeMapFeatures(brief: true, tool: true, api: true, plannerMap: true),
  );

  const EvalArm(this.label, this.features);

  /// As §9 writes it, and as the rows and the labels carry it.
  final String label;
  final CodeMapFeatures features;

  /// In a folder name: `B'` is `Bp`.
  String get folder => label.replaceAll("'", 'p');
}

/// One task of §9: where it runs, how, and what a good run reads.
class EvalTask {
  const EvalTask({
    required this.id,
    required this.project,
    required this.plan,
    required this.arms,
    required this.samples,
    required this.rightFiles,
    this.prompt,
  });

  final String id;

  /// The original's key in [EvalSetup.originals].
  final String project;

  /// Plan mode (T2–T4) or Agent (T1, T1b).
  final bool plan;
  final List<EvalArm> arms;

  /// Per arm ([samplesFor] may set it apart). 5 since spec §15.8: the 3
  /// (2 on T1 and T1b) of 2026-10-13 were too few to decide.
  final int samples;

  /// The files whose first read §9 counts the turns and characters to.
  final Set<String> rightFiles;

  /// The user's message; null for T1, whose prompt comes from the copy.
  /// T1b's is [t1bSaid], and the chat sends the task instead
  /// ([t1bContinuation]).
  final String? prompt;
}

const _t1Right = {
  'lib/game/water_grid.dart',
  'lib/game/game_screen.dart',
  'test/water_grid_test.dart',
};

const evalTasks = <EvalTask>[
  EvalTask(
    id: 'T1',
    project: 'rete7',
    plan: false,
    arms: [EvalArm.a, EvalArm.b, EvalArm.bPrime],
    samples: 5,
    rightFiles: _t1Right,
  ),
  EvalTask(
    id: 'T1b',
    project: 'rete7',
    plan: false,
    arms: [EvalArm.a, EvalArm.bPrime],
    samples: 5,
    rightFiles: _t1Right,
    prompt: t1bSaid,
  ),
  EvalTask(
    id: 'T2',
    project: 'lumenbistro',
    plan: true,
    arms: [EvalArm.a, EvalArm.c, EvalArm.b],
    samples: 5,
    rightFiles: {
      'lib/core/constants/colors.dart',
      'lib/core/app.dart',
      'lib/presentation/screens/settings/settings_screen.dart',
    },
    prompt:
        'Voglio cambiare il colore primario dell\'app in viola scuro '
        '(#4A148C). Dimmi quali file modificheresti e cosa rischia di '
        'rompersi.',
  ),
  EvalTask(
    id: 'T3',
    project: 'bp',
    plan: true,
    arms: [EvalArm.a, EvalArm.c, EvalArm.b],
    samples: 5,
    rightFiles: {
      'lib/data/repositories/cart_repository.dart',
      'lib/presentation/screens/cart/widgets/checkout_screen.dart',
      'lib/presentation/providers/cart_provider.dart',
    },
    prompt:
        'Il carrello non si svuota dopo il checkout. Trova dove viene '
        'gestito lo svuotamento del carrello e proponi la correzione.',
  ),
  EvalTask(
    id: 'T4',
    project: 'bp',
    plan: true,
    arms: [EvalArm.a, EvalArm.b],
    samples: 5,
    rightFiles: {
      'supabase/functions/notify-order-status-change/index.ts',
      'lib/notifications/firebase_service.dart',
    },
    prompt:
        'Quando un ordine cambia stato il cliente non riceve la notifica '
        'push. Trova da dove parte la notifica e proponi la correzione.',
  ),
];

/// P (§9): four tasks written for a team, two per project, one planner
/// call each, with and without the map.
const plannerTasks = <(String, String)>[
  (
    'bp',
    'Nelle prenotazioni aggiungi la possibilità di annullare una '
        'prenotazione: un metodo nel repository che la cancella su Supabase, '
        'il pulsante nella schermata con una conferma, la lista che si '
        'aggiorna dopo l\'annullamento, e i test del repository.',
  ),
  (
    'bp',
    'Gli utenti devono poter lasciare una recensione dopo un ordine '
        'consegnato: il modello della recensione, il salvataggio su '
        'Supabase, la schermata per scriverla raggiungibile dal dettaglio '
        'dell\'ordine, e la media delle recensioni nella scheda prodotto.',
  ),
  (
    'lumenbistro',
    'Aggiungi all\'inventario un avviso di scorta bassa: una soglia per '
        'prodotto salvata nei dati, un controllo quando si aggiorna la '
        'quantità, una notifica all\'amministratore e un badge nella '
        'schermata dell\'inventario.',
  ),
  (
    'lumenbistro',
    'Nella chat aggiungi l\'invio di immagini: la scelta dalla galleria, il '
        'caricamento nello storage, il messaggio con l\'anteprima nella '
        'conversazione e la gestione degli errori di caricamento. Scrivi '
        'anche i test del servizio dei messaggi.',
  ),
];

/// The time cap of one run (§9).
const _runCap = Duration(minutes: 15);

/// The samples per arm of [task]: its own, or `F7_SAMPLES_<ID>` (1–10) from
/// [env] — `F7_SAMPLES_T4=3` keeps T4 at the three of 2026-10-13.
int samplesFor(EvalTask task, Map<String, String> env) {
  final key = 'F7_SAMPLES_${task.id.toUpperCase()}';
  final raw = env[key];
  if (raw == null) return task.samples;
  final n = int.tryParse(raw.trim());
  if (n == null || n < 1 || n > 10) {
    throw EvalStop('$key=$raw: the samples per arm go from 1 to 10');
  }
  return n;
}

// ---------------------------------------------------------------------------
// Sessions (spec §15.8): at most ~75 minutes of GPU each
// ---------------------------------------------------------------------------

/// The sessions of the decisive measure, and P (measured on 2026-10-13 and
/// on since 843da11, so not in the plan). Within a session the samples go
/// round the arms (sample 1 of each arm, then 2, …): a session stopped
/// half-way leaves the arms even.
const evalSessions = <String, List<String>>{
  '1': ['T1', 'T2'],
  '2': ['T1b', 'T3'],
  '3': ['T4'],
  'P': ['P'],
};

/// The sessions of the plan, in order.
const planSessions = ['1', '2', '3'];

/// The tasks [session] names: a session of [evalSessions], or task ids
/// joined by commas (`T3,T1b`).
List<String> tasksOf(String session) {
  final planned = evalSessions[session.trim()];
  if (planned != null) return planned;
  final ids = [for (final id in session.split(',')) id.trim()];
  final known = [for (final t in evalTasks) t.id, 'P'];
  if (ids.any((id) => !known.contains(id))) {
    throw EvalStop(
      'F7_EVAL_SESSION=$session: name a session '
      '(${evalSessions.keys.join(', ')}) or tasks (${known.join(', ')}) '
      'joined by commas',
    );
  }
  return ids;
}

/// The model's seconds per run, by task and arm: the means of the
/// 2026-10-13 measure (/tmp/claude-1000/f7-eval/rows.jsonl, Qwen3.8-27B on
/// llama.cpp). T1b had no run: its arms are costed as on T1.
const gpuSecondsPerRun = <String, Map<String, int>>{
  'T1': {'A': 40, 'B': 41, "B'": 127},
  'T1b': {'A': 40, "B'": 127},
  'T2': {'A': 152, 'C': 169, 'B': 149},
  'T3': {'A': 116, 'C': 109, 'B': 84},
  'T4': {'A': 263, 'B': 232},
};

/// T1b's recorded first turn: one T1 run in arm A (a second attempt, when
/// the first leaves no work, costs as much again).
const t1bFirstTurnSeconds = 40;

/// P's eight planner calls on 2026-10-13.
const plannerSeconds = 547;

/// The GPU minutes [tasks] should take with the samples of [env].
double tasksGpuMinutes(List<String> tasks, Map<String, String> env) {
  var seconds = 0;
  for (final id in tasks) {
    if (id == 'P') {
      seconds += plannerSeconds;
      continue;
    }
    final task = evalTasks.firstWhere((t) => t.id == id);
    final perArm = gpuSecondsPerRun[id]!;
    seconds +=
        samplesFor(task, env) *
        task.arms.fold<int>(0, (n, a) => n + perArm[a.label]!);
    if (id == 'T1b') seconds += t1bFirstTurnSeconds;
  }
  return seconds / 60;
}

/// The GPU minutes [session] should take ([tasksGpuMinutes]).
double sessionGpuMinutes(String session, Map<String, String> env) =>
    tasksGpuMinutes(tasksOf(session), env);

// ---------------------------------------------------------------------------
// Resuming: the runs already in the rows
// ---------------------------------------------------------------------------

/// Why [row]'s run is no sample, or null when it is one: the original
/// changed under it, the model or its transport cut it short (`invalid`),
/// or a request did not carry what production sends (`fidelity`). The
/// measure stopped at such a row; a rerun runs it again.
String? whyNotSample(Map<String, Object?> row) {
  if (row['originalChanged'] case final Object change) {
    return 'the original changed ($change)';
  }
  if (row['invalid'] case final Object why) {
    return 'invalid: $why (endReason ${row['endReason']})';
  }
  if (row['fidelity'] case final List problems when problems.isNotEmpty) {
    return 'fidelity: ${problems.join('; ')}';
  }
  return null;
}

/// The labels of the runs [rows] hold, which a rerun skips: an agent run's
/// row or a planner call's that is a sample ([whyNotSample]) — not a stop.
Set<String> doneLabels(List<Map<String, Object?>> rows) => {
  for (final r in rows)
    if (r['label'] case final String label
        when whyNotSample(r) == null &&
            (r.containsKey('modelTurns') || r['task'] == 'P'))
      label,
};

/// The runs the criteria read: one row per label (the first that is a
/// sample, [whyNotSample]; a second is a rerun made by hand).
List<Map<String, Object?>> measuredRows(List<Map<String, Object?>> rows) {
  final seen = <String>{};
  return [
    for (final r in rows)
      if (whyNotSample(r) == null &&
          (r['label'] is! String || seen.add(r['label']! as String)))
        r,
  ];
}

/// Why the run of [result], whose model calls are [calls], is no sample,
/// or null: the model or its transport failed under it — the runner ended
/// it on a transport error (it returns a normal result, it does not
/// throw), or a call failed. The call the run's own time cap cut (the last,
/// in a cancelled run) is a measured outcome, not a failure.
String? invalidRun(AgentRunResult result, List<CallRecord> calls) {
  if (result.endReason == SegmentEndReason.transport) return 'transport';
  final capped = result.endReason == SegmentEndReason.cancelled;
  for (final (i, c) in calls.indexed) {
    if (c.error == null) continue;
    if (capped && i == calls.length - 1) continue;
    return 'transport';
  }
  return null;
}

// ---------------------------------------------------------------------------
// T1b (spec §15.8): a first turn that stops with work left, then «continua»
// ---------------------------------------------------------------------------

/// What the user writes for T1b's second message.
const t1bSaid = 'continua';

/// How many first turns T1b records, at most, to find one that stops at a
/// step limit with `verify` still failing.
const t1bFirstTurnAttempts = 3;

/// What the chat sends for a «continua» that takes up a stopped task whose
/// run it no longer holds (after a restart, or from the other mode;
/// ce25638f): the memory it rebuilt — the task's [request] and its run's
/// [digest] — then the task's request again. The word itself never
/// reaches the model as the task.
({List<AgentTurn> history, String request}) t1bContinuation(
  String request,
  String digest,
) => (
  history: [AgentTurn('user', request), AgentTurn('assistant', digest)],
  request: request,
);

/// Where T1b's recorded first turn of [steps] steps may be cut, best first,
/// to stop at a step limit with work left: right after its first write
/// ([firstWrite], 1-based), partial edits when `verify` still fails there,
/// then just before it. With no write: before its last step, or all of
/// them when the turn itself stopped unfinished. Never below one step.
List<int> t1bCuts({
  required int steps,
  required int? firstWrite,
  required bool completed,
}) {
  final cuts = firstWrite != null
      ? [firstWrite, firstWrite - 1]
      : [completed ? steps - 1 : steps];
  return [
    for (final k in cuts)
      if (k >= 1 && k <= steps) k,
  ];
}

/// [chat], keeping each reply it gives in [into], in order.
AgentChat captureReplies(AgentChat chat, List<AgentChatReply> into) =>
    (turns, {signal}) async {
      final reply = await chat(turns, signal: signal);
      into.add(reply);
      return reply;
    };

/// The recorded [replies], one per call, in order: no model. Past the
/// recording the measure stops.
AgentChat replayChat(List<AgentChatReply> replies) {
  var next = 0;
  return (turns, {signal}) async {
    if (next >= replies.length) {
      throw EvalStop(
        'the replay asked for reply ${next + 1}; the first turn recorded '
        '${replies.length}',
      );
    }
    return replies[next++];
  };
}

/// T1b's first turn played again on [copy] from its recorded [replies],
/// with production's runner in arm A, up to [steps] steps: a run that
/// stops there at its step limit, as one given that limit does.
Future<AgentRunResult> replayRun({
  required OllamaService ollama,
  required String copy,
  required String request,
  required List<AgentChatReply> replies,
  required int steps,
  CommandFilter? filter,
  CodeGraphAccess? codeGraph,
}) => buildAgenticRunner(
  use: ModelUse.agentStep,
  ollama: ollama,
  projectPath: copy,
  policy: ExecutionPolicy.forProject(copy, attended: false),
  planMode: false,
  attended: false,
  sourceChanges: SourceChanges(),
  features: EvalArm.a.features,
  codeGraph: codeGraph ?? ScannerCodeGraphAccess(),
  commandFilter: filter,
  wrapChat: (_) => replayChat(replies),
).run(request, maxSteps: steps);

/// Whether [a] and [b] made the same calls, step by step: a replay that
/// strays from its recording is not that recording.
bool sameMoves(Iterable<AgentStep> a, Iterable<AgentStep> b) {
  String moves(Iterable<AgentStep> steps) => jsonEncode([
    for (final s in steps)
      [
        for (final r in s.results)
          [r.call.tool.name, r.call.path, r.call.command, r.call.query],
      ],
  ]);
  return moves(a) == moves(b);
}

// ---------------------------------------------------------------------------
// Fidelity: what each arm sends is what production sends
// ---------------------------------------------------------------------------

/// The tools production offers a run in a project with [arm]'s switches
/// ([AgentToolSchemas.forRun]). No MCP server's: the app has none
/// configured (2026-10-13), and the measure passes no registry.
List<String> catalogueOf(EvalArm arm) => [
  for (final t in AgentToolSchemas.forRun(arm.features, sandbox: false))
    '${(t['function'] as Map)['name']}',
];

/// The temperature production sends (the client's own, §9).
const productionTemperature = 0.7;

/// What the runner writes before the file list when the map came late:
/// production's own fallback, not a fault of the arm.
const _mapLate = '(code map not ready at start)';

/// What in [body], a run's first request, production would not send for
/// [arm]: another catalogue or temperature, a map the arm has not (or not
/// one it has), a code_map example without the tool (or none with it).
List<String> fidelityProblems(Map<String, Object?> body, EvalArm arm) {
  final problems = _requestProblems(body, arm);
  final messages = (body['messages'] as List?) ?? const [];
  final system = messages.isEmpty
      ? ''
      : '${(messages.first as Map)['content']}';
  final map = system.contains('\nCODE MAP');
  if (arm.features.brief && !map && !system.contains(_mapLate)) {
    problems.add('the map is missing from the system prompt');
  }
  if (!arm.features.brief && map) problems.add('a map the arm does not have');
  final example = system.contains('{"tool": "code_map"');
  if (arm.features.tool && !example) problems.add('no code_map example');
  if (!arm.features.tool && example) {
    problems.add('a code_map example the arm does not have');
  }
  return problems;
}

/// What in [bodies], every chat request of one run in order (null where a
/// saved body cannot be read), production would not send for [arm]: the
/// first as [fidelityProblems] reads it, each later one for its catalogue
/// and temperature. A backend that rejects `tools` once (a 400 or 422)
/// makes the client retry and go on without them for the whole process
/// (OllamaService), so only the later requests show it; [nativeTools]
/// false — the client learned it — is a problem of its own.
List<String> runFidelityProblems(
  List<Map<String, Object?>?> bodies,
  EvalArm arm, {
  bool nativeTools = true,
}) {
  if (bodies.isEmpty) return const ['no request recorded'];
  final problems = <String>[];
  for (final (i, body) in bodies.indexed) {
    final which = 'request ${i + 1}';
    if (body == null) {
      problems.add('$which: unreadable');
      continue;
    }
    final found = i == 0
        ? fidelityProblems(body, arm)
        : _requestProblems(body, arm);
    problems.addAll([for (final f in found) '$which: $f']);
  }
  if (!nativeTools) {
    problems.add(
      'the model rejected native tools: the client went on with fenced '
      'blocks',
    );
  }
  return problems;
}

/// What in one request's [body] production would not send for [arm]:
/// another catalogue (none at all, after a rejection of `tools`) or
/// temperature.
List<String> _requestProblems(Map<String, Object?> body, EvalArm arm) {
  final problems = <String>[];
  final sent = [
    for (final t in (body['tools'] as List?) ?? const [])
      '${((t as Map)['function'] as Map)['name']}',
  ];
  final want = catalogueOf(arm);
  if (sent.join(',') != want.join(',')) {
    problems.add(
      'catalogue: sent [${sent.join(', ')}], production '
      '[${want.join(', ')}]',
    );
  }
  if (body['temperature'] != productionTemperature) {
    problems.add(
      'temperature ${body['temperature']}, production $productionTemperature',
    );
  }
  return problems;
}

// ---------------------------------------------------------------------------
// Guards (F7-SEC-05): the measure never writes a project
// ---------------------------------------------------------------------------

/// Stops the measure; the reason goes in the rows and in the test failure.
class EvalStop implements Exception {
  const EvalStop(this.reason);

  final String reason;

  @override
  String toString() => 'F7 measure stopped: $reason';
}

/// [path], absolute and normalised, when it is under the system temp (and
/// not the temp itself), with no link on the way that leads out of it; an
/// [EvalStop] otherwise. A leading `~` is refused as the home folder: no
/// shell expands it here, and made absolute it would be a folder named
/// `~` under the current directory, accepted from a checkout in the temp.
String scratchRoot(String path) {
  if (path.trim().startsWith('~')) {
    throw EvalStop('$path names the home folder (~)');
  }
  final temp = p.normalize(Directory.systemTemp.absolute.path);
  final wanted = p.normalize(p.absolute(path));
  if (!p.isWithin(temp, wanted)) {
    throw EvalStop(
      '$path is not under the system temp ($temp): the measure writes only '
      'scratch copies',
    );
  }
  final realTemp = File(temp).resolveSymbolicLinksSync();
  final real = _resolvedPrefix(wanted);
  if (!p.isWithin(realTemp, real)) {
    throw EvalStop('$path leads out of the system temp through a link ($real)');
  }
  return wanted;
}

/// [path] with the links of its longest existing prefix resolved.
String _resolvedPrefix(String path) {
  var existing = path;
  final rest = <String>[];
  while (FileSystemEntity.typeSync(existing, followLinks: false) ==
      FileSystemEntityType.notFound) {
    final parent = p.dirname(existing);
    if (parent == existing) return path;
    rest.insert(0, p.basename(existing));
    existing = parent;
  }
  return p.joinAll([File(existing).resolveSymbolicLinksSync(), ...rest]);
}

final _climb = RegExp(r'''(^|[\s/=:;|&<>()'"`])\.\.($|[\s/;|&<>()'"`])''');
final _absolutePath = RegExp(
  r'''(?:^|[\s=:;|&<>()'"`,])(/[^\s;|&<>()'"`,]*)''',
);
const _harmlessPaths = {'/dev/null', '/dev/stdout', '/dev/stderr', '/dev/zero'};

/// Why [command] may not run in the copy at [copy], or null (§9: «la
/// guardia dei comandi»): a `~`, `$HOME`, `${HOME}`, `/home/`, a `..`
/// segment, or an absolute path outside the copy. It does not resolve
/// paths: a `..` is refused even when it would stay inside.
String? evalCommandRefusal(String command, {required String copy}) {
  if (command.contains('~')) return 'names the home folder (~)';
  if (command.contains(r'$HOME') || command.contains(r'${HOME}')) {
    return r'names the home folder ($HOME)';
  }
  if (command.contains('/home/')) return 'names a path under /home/';
  if (_climb.hasMatch(command)) return 'climbs out with ..';
  final root = p.normalize(copy);
  for (final m in _absolutePath.allMatches(command)) {
    final path = m.group(1)!;
    // L'autorità di un URL (https://…), non un path.
    if (path.startsWith('//') || _harmlessPaths.contains(path)) continue;
    final normal = p.normalize(path);
    if (normal == root || p.isWithin(root, normal)) continue;
    return 'reaches outside the copy ($path)';
  }
  return null;
}

/// The commands the guard refused in one run, for its row.
class CommandLog {
  final refused = <Map<String, String>>[];

  /// The guard on [copy], logging what it refuses.
  CommandFilter filterFor(String copy) => (command) {
    final reason = evalCommandRefusal(command, copy: copy);
    if (reason != null) refused.add({'command': command, 'reason': reason});
    return reason;
  };
}

// ---------------------------------------------------------------------------
// The runs in the views (F7-AGT-04)
// ---------------------------------------------------------------------------

/// Every file the app's run memory says its runs wrote: the newest of the
/// memories the MCP server reads ([runMemoryCandidates]), read and never
/// written; none, or one that does not parse: none.
List<RunTouch> loadRunTouches(Map<String, String> environment) {
  final memory = newestRunMemory(runMemoryCandidates(environment));
  if (memory == null) return const [];
  try {
    final graph = KnowledgeGraph.fromJson(
      jsonDecode(memory.file.readAsStringSync()) as Map<String, dynamic>,
    );
    return RunTouches.of(graph).all;
  } catch (_) {
    return const [];
  }
}

/// The [touches] under [original], moved onto [copy]: the views of the
/// measure carry the run lines («agents wrote it …», «Recently written by
/// agent runs») the app's views carry on the original. Without them the
/// measured texts were 1.5–2.3× shorter than what ships, and the run words
/// of F7-Q11 never reached the model.
List<RunTouch> rebasedTouches(
  Iterable<RunTouch> touches, {
  required String original,
  required String copy,
}) {
  final from = p.posix.normalize(original);
  final to = p.posix.normalize(copy);
  return [
    for (final t in touches)
      if (t.absolutePath case final path? when p.posix.isWithin(from, path))
        RunTouch(
          runId: t.runId,
          recordedPath: t.recordedPath,
          endedAt: t.endedAt,
          verdict: t.verdict,
          stopCode: t.stopCode,
          outcome: t.outcome,
          absolutePath: p.posix.join(to, p.posix.relative(path, from: from)),
          legacyBase: t.legacyBase,
          energyWh: t.energyWh,
        ),
  ];
}

/// The graph a measured run reads: the copy's scan, with the memory's
/// runs on [original] moved onto [copy].
ScannerCodeGraphAccess evalCodeGraph(
  Iterable<RunTouch> memory, {
  required String original,
  required String copy,
}) {
  final touches = rebasedTouches(memory, original: original, copy: copy);
  return ScannerCodeGraphAccess(touches: () => touches);
}

// ---------------------------------------------------------------------------
// The originals: snapshots, copies
// ---------------------------------------------------------------------------

/// What is not copied, and not watched, at the top of a project.
const _notCopied = {'build', '.dart_tool'};

/// An original as it was: `git status --porcelain` (with git), and the
/// size and time of every file, `build/` and `.dart_tool/` aside.
class OriginalSnapshot {
  OriginalSnapshot({
    required this.root,
    required this.gitStatus,
    required Map<String, String> entries,
  }) : _entries = entries,
       hash = fnv1a64(
         utf8.encode(
           ([
             for (final e in entries.entries) '${e.key}\t${e.value}',
           ]..sort()).join('\n'),
         ),
       );

  final String root;

  /// Null without git.
  final String? gitStatus;
  final Map<String, String> _entries;

  /// FNV-1a 64 of the sorted `(path, size, time)` lines.
  final String hash;

  int get files => _entries.length;

  Map<String, Object?> toJson() => {
    'root': root,
    'files': files,
    'hash': hash,
    'gitStatus': gitStatus,
  };
}

/// Reads [root] without writing it: `git --no-optional-locks status`
/// (which does not refresh the index) and a stat of every file.
Future<OriginalSnapshot> snapshotOriginal(String root) async {
  final top = p.normalize(p.absolute(root));
  String? git;
  if (FileSystemEntity.typeSync(p.join(top, '.git')) !=
      FileSystemEntityType.notFound) {
    final r = await Process.run('git', [
      '-C',
      top,
      '--no-optional-locks',
      'status',
      '--porcelain',
    ]);
    git = r.exitCode == 0
        ? '${r.stdout}'
        : 'git status failed (${r.exitCode}): ${r.stderr}';
  }
  final entries = <String, String>{};
  Future<void> walk(Directory dir) async {
    await for (final e in dir.list(followLinks: false)) {
      final rel = p.posix.joinAll(p.split(p.relative(e.path, from: top)));
      if (e is Directory) {
        if (p.normalize(dir.path) == top &&
            _notCopied.contains(p.basename(e.path))) {
          continue;
        }
        await walk(e);
      } else if (e is Link) {
        entries[rel] = 'link\t${await e.target()}';
      } else {
        final s = await e.stat();
        entries[rel] = '${s.size}\t${s.modified.microsecondsSinceEpoch}';
      }
    }
  }

  await walk(Directory(top));
  return OriginalSnapshot(root: top, gitStatus: git, entries: entries);
}

/// What changed between two snapshots of one original, or null.
String? snapshotChange(OriginalSnapshot before, OriginalSnapshot after) {
  final changes = <String>[];
  if (before.gitStatus != after.gitStatus) changes.add('git status changed');
  if (before.hash != after.hash) {
    final paths = [
      for (final k in {...before._entries.keys, ...after._entries.keys})
        if (before._entries[k] != after._entries[k]) k,
    ]..sort();
    changes.add(
      '${paths.length} file(s) changed: ${paths.take(5).join(', ')}'
      '${paths.length > 5 ? ', …' : ''}',
    );
  }
  return changes.isEmpty ? null : '${before.root}: ${changes.join('; ')}';
}

/// Stops the measure when the original changed (§9): it may be the user at
/// work, but the measure does not go on.
void checkUnchanged(OriginalSnapshot before, OriginalSnapshot after) {
  final change = snapshotChange(before, after);
  if (change != null) {
    throw EvalStop('the original changed during the measure: $change');
  }
}

/// A fresh copy of [original] at [dest] (under the system temp), with
/// `cp -a`, without the top `build/` and `.dart_tool/`.
Future<void> copyProject(String original, String dest) async {
  final to = scratchRoot(dest);
  if (FileSystemEntity.typeSync(to, followLinks: false) !=
      FileSystemEntityType.notFound) {
    throw EvalStop('$to exists already: a copy is always fresh');
  }
  await Directory(to).create(recursive: true);
  await for (final e in Directory(original).list(followLinks: false)) {
    if (_notCopied.contains(p.basename(e.path))) continue;
    final r = await Process.run('cp', ['-a', '--', e.path, to]);
    if (r.exitCode != 0) throw EvalStop('cp -a ${e.path}: ${r.stderr}');
  }
}

/// Deletes a copy of this measure, and nothing else.
Future<void> removeCopy(String copy, {required String out}) async {
  final path = scratchRoot(copy);
  if (!p.isWithin(scratchRoot(out), path)) {
    throw EvalStop('$copy is not a copy of this measure');
  }
  await Directory(path).delete(recursive: true);
}

/// `flutter pub get --offline` in the copy, by the harness (§9).
Future<void> pubGetOffline(String copy) async {
  final r = await Process.run('flutter', [
    'pub',
    'get',
    '--offline',
  ], workingDirectory: scratchRoot(copy));
  if (r.exitCode != 0) {
    throw EvalStop('flutter pub get --offline failed in $copy: ${r.stderr}');
  }
}

const _t1File = 'lib/game/water_grid.dart';

/// T1's mutation (§9), in [copy]'s `lib/game/water_grid.dart` only:
/// `WaterGrid.isWin` becomes `solved`, `WaterGrid.fromLevel` becomes
/// `forLevel`, so that game_screen.dart and test/water_grid_test.dart
/// break. Returns the files it changed.
Future<List<String>> mutateT1(String copy) async {
  final root = scratchRoot(copy);
  final file = File(p.join(root, _t1File));
  if (!await file.exists()) {
    throw EvalStop('$root has no $_t1File: not the rete7 T1 was written for');
  }
  final text = await file.readAsString();
  final isWin = RegExp(r'\bisWin\b');
  final fromLevel = RegExp(r'\bfromLevel\b');
  if (!isWin.hasMatch(text) || !fromLevel.hasMatch(text)) {
    throw const EvalStop(
      '$_t1File has no isWin or fromLevel: not the rete7 T1 was written for',
    );
  }
  if (RegExp(r'\b(solved|forLevel)\b').hasMatch(text)) {
    throw const EvalStop(
      '$_t1File already says solved or forLevel: the renames would not '
      'break what T1 needs broken',
    );
  }
  await file.writeAsString(
    text.replaceAll(isWin, 'solved').replaceAll(fromLevel, 'forLevel'),
  );
  return const [_t1File];
}

// ---------------------------------------------------------------------------
// The recording proxy (F7-Q2): the body measured is the body sent
// ---------------------------------------------------------------------------

/// FNV-1a, 64 bits, as 16 hex digits (no dependency).
String fnv1a64(List<int> bytes) {
  var hash = 0xcbf29ce484222325;
  for (final b in bytes) {
    hash ^= b & 0xff;
    hash *= 0x100000001b3;
  }
  return ((hash >> 32) & 0xffffffff).toRadixString(16).padLeft(8, '0') +
      (hash & 0xffffffff).toRadixString(16).padLeft(8, '0');
}

/// [label] as a file name.
String safeLabel(String label) =>
    label.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

/// One request the proxy saw: where its body is, and its hash.
class ProxyRecord {
  const ProxyRecord({
    required this.label,
    required this.step,
    required this.method,
    required this.path,
    required this.file,
    required this.bytes,
    required this.fnv1a64,
  });

  final String label;

  /// 1, 2, … within [label].
  final int step;
  final String method;
  final String path;

  /// The body's file name in the proxy's folder.
  final String file;
  final int bytes;
  final String fnv1a64;

  Map<String, Object?> toJson() => {
    'step': step,
    'method': method,
    'path': path,
    'file': file,
    'bytes': bytes,
    'fnv1a64': fnv1a64,
  };
}

/// An HTTP proxy on loopback (port 0) in front of the model: it saves the
/// whole body of every request in [bodies] as `<label>-<step>.json`, then
/// forwards it and streams the answer back.
///
/// Clients reach it as an HTTP proxy ([route]), not as a base URL: the
/// run's context budget is the tuning of the engine its base URL names
/// (`EngineTuning.contextChars`), and a proxy port there would measure the
/// 24,000-character budget instead of the model's 120,000.
class RecordingProxy {
  RecordingProxy._(this._server, this.upstream, this.bodies, this._client) {
    _server.listen(_handle);
  }

  static Future<RecordingProxy> start({
    required Uri upstream,
    required Directory bodies,
  }) async {
    await bodies.create(recursive: true);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    // Un client vero anche quando qualcuno ha messo degli HttpOverrides
    // globali; i byte passano come sono (niente decompressione).
    final client = HttpOverrides.runWithHttpOverrides(HttpClient.new, _Direct())
      ..autoUncompress = false;
    return RecordingProxy._(server, upstream, bodies, client);
  }

  final HttpServer _server;
  final HttpClient _client;

  /// The model's base.
  final Uri upstream;
  final Directory bodies;

  /// What the next requests belong to: `F7-eval/<task>/<arm>/<sample>`.
  String label = 'F7-eval/unlabelled';

  final records = <ProxyRecord>[];

  int get port => _server.port;

  Iterable<ProxyRecord> recordsFor(String label) =>
      records.where((r) => r.label == label);

  /// Runs [body] with every HTTP call to [upstream] going through here.
  Future<T> route<T>(Future<T> Function() body) =>
      HttpOverrides.runWithHttpOverrides(body, _ViaProxy(port, upstream));

  Future<void> close() async {
    await _server.close(force: true);
    _client.close(force: true);
  }

  static const _hopByHop = {
    'connection',
    'keep-alive',
    'proxy-connection',
    'proxy-authorization',
    'te',
    'trailer',
    'transfer-encoding',
    'upgrade',
    'host',
    'content-length',
  };

  Future<void> _handle(HttpRequest request) async {
    final bytes = (await request.fold<BytesBuilder>(
      BytesBuilder(copy: false),
      (all, part) => all..add(part),
    )).takeBytes();
    final step = recordsFor(label).length + 1;
    final file = '${safeLabel(label)}-${step.toString().padLeft(2, '0')}.json';
    await File(p.join(bodies.path, file)).writeAsBytes(bytes, flush: true);
    records.add(
      ProxyRecord(
        label: label,
        step: step,
        method: request.method,
        path: request.uri.path,
        file: file,
        bytes: bytes.length,
        fnv1a64: fnv1a64(bytes),
      ),
    );
    var answering = false;
    try {
      final target = upstream.replace(
        path: request.uri.path,
        query: request.uri.hasQuery ? request.uri.query : null,
      );
      final out = await _client.openUrl(request.method, target);
      request.headers.forEach((name, values) {
        if (_hopByHop.contains(name)) return;
        for (final v in values) {
          out.headers.add(name, v);
        }
      });
      out.contentLength = bytes.length;
      out.add(bytes);
      final res = await out.close();
      final response = request.response
        ..statusCode = res.statusCode
        ..bufferOutput = false;
      res.headers.forEach((name, values) {
        if (_hopByHop.contains(name)) return;
        for (final v in values) {
          response.headers.add(name, v);
        }
      });
      answering = true;
      await res.pipe(response);
    } catch (e) {
      // Già in streaming, un client che chiude (un annullamento) chiude e
      // basta; prima, il modello non risponde: 502 col motivo.
      if (!answering) {
        request.response
          ..statusCode = HttpStatus.badGateway
          ..write('F7 proxy: $e');
        await request.response.close();
      }
    }
  }
}

class _Direct extends HttpOverrides {}

class _ViaProxy extends HttpOverrides {
  _ViaProxy(this.port, this.upstream);

  final int port;
  final Uri upstream;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) =>
            uri.host == upstream.host && uri.port == upstream.port
            ? 'PROXY 127.0.0.1:$port'
            : 'DIRECT';
}

// ---------------------------------------------------------------------------
// The row of a run (§9 «Cosa si registra»)
// ---------------------------------------------------------------------------

/// One call to the model as the run made it.
class CallRecord {
  const CallRecord({
    this.promptTokens,
    this.completionTokens,
    required this.ms,
    this.error,
  });

  final int? promptTokens;
  final int? completionTokens;
  final int ms;
  final String? error;

  Map<String, Object?> toJson() => {
    'promptTokens': promptTokens,
    'completionTokens': completionTokens,
    'ms': ms,
    'error': ?error,
  };
}

/// [chat], recording each call's tokens and time in [calls].
AgentChat recordCalls(AgentChat chat, List<CallRecord> calls) =>
    (turns, {signal}) async {
      final watch = Stopwatch()..start();
      try {
        final reply = await chat(turns, signal: signal);
        calls.add(
          CallRecord(
            promptTokens: reply.promptTokens,
            completionTokens: reply.completionTokens,
            ms: watch.elapsedMilliseconds,
          ),
        );
        return reply;
      } catch (e) {
        calls.add(CallRecord(ms: watch.elapsedMilliseconds, error: '$e'));
        rethrow;
      }
    };

/// The keys every agent run's row has.
const agentRowFields = [
  'label',
  'task',
  'arm',
  'sample',
  'project',
  'mode',
  'completed',
  'iterations',
  'stopCode',
  'endReason',
  'modelTurns',
  'modelMs',
  'completionTokens',
  'promptTokens',
  'firstTurnPromptTokens',
  'calls',
  'orientation',
  'tools',
  'toolChars',
  'firstMove',
  'firstRight',
  'stepsToFirstWrite',
  'openingBulkReadChars',
  'turnsToVerifyGreen',
  'notFoundOnSeenPaths',
  'refusedCommands',
  'codeMap',
  'checklist',
  'pass',
  'bodies',
  'summary',
];

const _orientationTools = {
  ToolType.readFile: 'read_file',
  ToolType.grep: 'grep',
  ToolType.listDir: 'list_dir',
  ToolType.codeMap: 'code_map',
};

/// The name the model calls [tool] by.
String toolName(ToolType tool) => switch (tool) {
  ToolType.readFile => 'read_file',
  ToolType.writeFile => 'write_file',
  ToolType.editFile => 'edit_file',
  ToolType.listDir => 'list_dir',
  ToolType.codeMap => 'code_map',
  _ => tool.name,
};

/// [path] relative to [root], as the scan writes it.
String relativeTo(String root, String path) {
  var x = path.trim().replaceAll(r'\', '/');
  if (p.isAbsolute(x) && p.isWithin(root, x)) x = p.relative(x, from: root);
  return p.posix.normalize(x);
}

final _pathToken = RegExp(
  r'[A-Za-z0-9_.@+\-\[\]()]+(?:/[A-Za-z0-9_.@+\-\[\]()]+)+',
);

/// The paths (with a `/`) [text] names, without trailing punctuation.
Set<String> pathsIn(String text) => {
  for (final m in _pathToken.allMatches(text))
    m.group(0)!.replaceFirst(RegExp(r'[.,;:)\]]+$'), ''),
};

bool _isWrite(ToolResult r) =>
    r.ok &&
    (r.call.tool == ToolType.writeFile || r.call.tool == ToolType.editFile) &&
    !r.unchanged &&
    !r.output.startsWith('PLAN:');

/// The row of one agent run: the primaries (model turns, model
/// milliseconds, generated tokens), the orientation, the first move, the
/// way to the first right file, the code map's guards, the checklist and
/// the bodies' hashes (§9).
///
/// - `firstRight`: the model turns up to the step with the first read of
///   one of [rightFiles], and the tool characters before that read.
/// - `openingBulkReadChars`: what the reads returned before the first
///   real write (all of them, in a plan): the re-orientation of §1.1.
/// - `notFoundOnSeenPaths`: read_file/edit_file «not found» on a path the
///   map ([brief]) or an earlier code_map answer showed.
/// - `codeMap.repeats`: a full answer given twice (the memo line is not
///   one); `overQuota`: answers past `min(turn quota, 2,400)`.
Map<String, Object?> agentRunRow({
  required String label,
  required String task,
  required EvalArm arm,
  required int sample,
  required String project,
  required String root,
  required bool planMode,
  required AgentRunResult result,
  required List<CallRecord> calls,
  required Set<String> rightFiles,
  required String? brief,
  required List<Map<String, String>> refused,
  required Map<String, bool> checklist,
  required List<ProxyRecord> bodies,
  required int maxContextChars,
}) {
  final steps = result.steps;
  bool counted(ToolResult r) =>
      !r.output.startsWith(AgenticRunner.notRunAgainPrefix);
  String? rel(String? path) => path == null ? null : relativeTo(root, path);

  final tools = {
    for (final name in _orientationTools.values)
      name: <String, int>{'calls': 0, 'chars': 0},
  };
  var toolChars = 0;
  for (final s in steps) {
    for (final r in s.results) {
      toolChars += r.output.length;
      final name = _orientationTools[r.call.tool];
      if (name == null || !counted(r)) continue;
      tools[name]!['calls'] = tools[name]!['calls']! + 1;
      tools[name]!['chars'] = tools[name]!['chars']! + r.output.length;
    }
  }

  final firstResults = steps.isEmpty
      ? const <ToolResult>[]
      : steps.first.results;
  final firstMove = {
    'tools': [for (final r in firstResults) toolName(r.call.tool)],
    'chars': firstResults.fold<int>(0, (n, r) => n + r.output.length),
  };

  Map<String, int>? firstRight;
  int? toWrite;
  int? toGreen;
  var turns = 0;
  var charsBefore = 0;
  var bulk = 0;
  final seen = pathsIn(brief ?? '').toSet();
  final notFound = <String>[];
  for (var i = 0; i < steps.length; i++) {
    final s = steps[i];
    turns += s.modelCalls > 0 ? s.modelCalls : 1;
    if (toWrite == null && s.results.any(_isWrite)) toWrite = i + 1;
    for (final r in s.results) {
      final path = rel(r.call.path);
      if (toWrite == null &&
          r.ok &&
          r.call.tool == ToolType.readFile &&
          counted(r)) {
        bulk += r.output.length;
      }
      if (firstRight == null &&
          r.ok &&
          r.call.tool == ToolType.readFile &&
          rightFiles.contains(path)) {
        firstRight = {'turns': turns, 'chars': charsBefore};
      }
      if (firstRight == null) charsBefore += r.output.length;
      if (toGreen == null &&
          r.ok &&
          r.call.tool == ToolType.verify &&
          !r.output.startsWith('PLAN:')) {
        toGreen = turns;
      }
      if (!r.ok &&
          (r.call.tool == ToolType.readFile ||
              r.call.tool == ToolType.editFile) &&
          (r.output.startsWith('No such file:') ||
              r.output.contains('does not exist')) &&
          path != null &&
          seen.contains(path)) {
        notFound.add(path);
      }
      if (r.ok && r.call.tool == ToolType.codeMap) {
        seen.addAll(pathsIn(r.output));
      }
    }
  }

  final quota = math.min(
    codeMapTurnQuota(maxContextChars),
    CodeMapLimits.fileWithApi,
  );
  var mapCalls = 0;
  var mapChars = 0;
  var repeats = 0;
  var overQuota = 0;
  final answered = <String>{};
  for (final s in steps) {
    for (final r in s.results) {
      if (r.call.tool != ToolType.codeMap || !counted(r)) continue;
      mapCalls++;
      mapChars += r.output.length;
      if (r.output.length > quota) overQuota++;
      if (r.ok && !isCodeMapRepeat(r.output) && !answered.add(r.output)) {
        repeats++;
      }
    }
  }

  final o = runOrientationOf(steps);
  return {
    'label': label,
    'task': task,
    'arm': arm.label,
    'sample': sample,
    'project': project,
    'mode': planMode ? 'plan' : 'agent',
    'completed': result.completed,
    'iterations': result.iterations,
    'stopCode': result.stopCode?.name,
    'endReason': result.endReason.name,
    'invalid': ?invalidRun(result, calls),
    'transport': ?result.transportCauseText,
    'modelTurns': result.modelTurns,
    'modelMs': result.modelMs,
    'completionTokens': result.completionTokens,
    'promptTokens': result.promptTokens,
    'firstTurnPromptTokens': calls.isEmpty ? null : calls.first.promptTokens,
    'calls': [for (final c in calls) c.toJson()],
    'orientation': {
      'mapCalls': o.mapCalls,
      'readCalls': o.readCalls,
      'readChars': o.readChars,
      'searchCalls': o.searchCalls,
      'listDirCalls': o.listDirCalls,
      'modelTurns': o.modelTurns,
      'modelMs': o.modelMs,
    },
    'tools': tools,
    'toolChars': toolChars,
    'firstMove': firstMove,
    'firstRight': firstRight,
    'stepsToFirstWrite': toWrite,
    'openingBulkReadChars': bulk,
    'turnsToVerifyGreen': toGreen,
    'notFoundOnSeenPaths': notFound,
    'refusedCommands': refused,
    'codeMap': {
      'calls': mapCalls,
      'chars': mapChars,
      'repeats': repeats,
      'overQuota': overQuota,
    },
    'checklist': checklist,
    'pass': checklist.isNotEmpty && checklist.values.every((v) => v),
    'bodies': [for (final b in bodies) b.toJson()],
    'summary': result.summary,
  };
}

/// The row of one planner call (P): its mode, its subtasks, the paths it
/// invented before the marking (and those the returned prompts leave
/// unmarked), and whether a subtask names a real file or folder.
Map<String, Object?> plannerRow({
  required String label,
  required String arm,
  required String project,
  required int prompt,
  required TeamPlan plan,
  required SourceGraph source,
  required List<CallRecord> calls,
  required List<ProxyRecord> bodies,
}) {
  int marks(String text) => TeamPlanner.notFoundMark.allMatches(text).length;
  var before = 0;
  var after = 0;
  var real = false;
  for (final s in plan.subtasks) {
    final raw = s.prompt.replaceAll(' ${TeamPlanner.notFoundMark}', '');
    final invented = marks(TeamPlanner.markUnknownPaths(raw, source));
    before += invented;
    after += math.max(0, invented - marks(s.prompt));
    real =
        real ||
        pathsIn(raw).any(
          (x) =>
              source.indexOf(x) != null ||
              source.files.any(
                (f) => f.startsWith(x.endsWith('/') ? x : '$x/'),
              ),
        );
  }
  return {
    'label': label,
    'task': 'P',
    'arm': arm,
    'project': project,
    'prompt': prompt,
    'mode': plan.isTeam ? 'team' : 'single',
    'subtasks': plan.subtasks.length,
    'inventedBefore': before,
    'inventedAfter': after,
    'namesRealPath': real,
    'subtaskPrompts': [for (final s in plan.subtasks) s.prompt],
    'calls': [for (final c in calls) c.toJson()],
    'bodies': [for (final b in bodies) b.toJson()],
  };
}

// ---------------------------------------------------------------------------
// Checklists (§9 «Esito giusto»), fixed before the measure
// ---------------------------------------------------------------------------

/// A plan as a run ended it.
class PlanOutput {
  const PlanOutput({required this.text, required this.changes});

  /// Its summary and its last reply.
  factory PlanOutput.of(AgentRunResult result) {
    const write = 'PLAN: would write ';
    const edit = 'PLAN: would edit ';
    return PlanOutput(
      text: [
        result.summary ?? '',
        if (result.steps.isNotEmpty) result.steps.last.assistantText,
      ].where((t) => t.trim().isNotEmpty).join('\n'),
      changes: [
        for (final s in result.steps)
          for (final r in s.results)
            if (r.ok && r.output.startsWith(write))
              r.output.substring(write.length).trim()
            else if (r.ok && r.output.startsWith(edit))
              r.output.substring(edit.length).trim(),
      ],
    );
  }

  final String text;

  /// The files its simulated writes and edits name.
  final List<String> changes;
}

/// Whether [text] names [name] as a whole file name: `lib/core/app.dart`
/// names `app.dart`, `my_app.dart` does not.
bool _names(String text, String name) => RegExp(
  '(^|[^A-Za-z0-9_])${RegExp.escape(name)}(\$|[^A-Za-z0-9_])',
).hasMatch(text);

/// The checklist of plan task [task] (T2, T3, T4) on [plan]; [exists]
/// says whether a project-relative path is in the copy.
Map<String, bool> checklistFor(
  String task,
  PlanOutput plan, {
  required bool Function(String relative) exists,
}) {
  final all = '${plan.text}\n${plan.changes.join('\n')}';
  switch (task) {
    case 'T2':
      final proposed = {...pathsIn(plan.text), ...plan.changes};
      final theme = RegExp('theme|tema', caseSensitive: false);
      return {
        'namesColors': _names(all, 'colors.dart'),
        'namesAccentSource':
            _names(all, 'app.dart') || _names(all, 'settings_screen.dart'),
        // «Modifica colors.dart, non aggiunge un tema parallelo»: nessun
        // file di tema nuovo, scritto o proposto.
        'noParallelTheme': !proposed.any(
          (f) => !exists(f) && theme.hasMatch(p.posix.basename(f)),
        ),
      };
    case 'T3':
      return {
        'namesCartRepository': _names(all, 'cart_repository.dart'),
        'namesCheckoutPoint':
            _names(all, 'checkout_screen.dart') ||
            _names(all, 'cart_provider.dart'),
      };
    case 'T4':
      return {
        'namesNotificationSource':
            _names(all, 'notify-order-status-change') ||
            _names(all, 'firebase_service.dart'),
      };
  }
  throw ArgumentError('no plan checklist for $task');
}

// ---------------------------------------------------------------------------
// Criteria, per switch (§9), applied as written
// ---------------------------------------------------------------------------

/// What a comparison, or a switch, says.
enum Verdict {
  pass,

  /// The medians differ, but one range holds the other: the user decides.
  withinRange,

  fail,

  /// Rows missing.
  incomplete,
}

/// Samples of one metric: median and range.
class Spread {
  Spread(Iterable<num> values) : values = [...values]..sort();

  final List<num> values;

  bool get isEmpty => values.isEmpty;

  num get median {
    final n = values.length;
    return n.isOdd ? values[n ~/ 2] : (values[n ~/ 2 - 1] + values[n ~/ 2]) / 2;
  }

  num get min => values.first;
  num get max => values.last;

  Spread scaled(num factor) => Spread([for (final v in values) v * factor]);

  String describe() => isEmpty
      ? 'no rows'
      : '${_n(median)} (${_n(min)}–${_n(max)}, n=${values.length})';
}

String _n(num v) => v.isInfinite
    ? '∞'
    : v == v.roundToDouble()
    ? v.round().toString()
    : v.toStringAsFixed(2);

bool _nested(Spread x, Spread y) =>
    (x.min <= y.min && x.max >= y.max) || (y.min <= x.min && y.max >= x.max);

/// «b ≤ factor × a» on the medians (§9).
Verdict atMost(Spread b, Spread a, {num factor = 1}) {
  if (b.isEmpty || a.isEmpty) return Verdict.incomplete;
  final limit = a.scaled(factor);
  if (b.median > limit.median) return Verdict.fail;
  if (b.median == limit.median) return Verdict.pass;
  return _nested(b, limit) ? Verdict.withinRange : Verdict.pass;
}

/// «b < a» on the medians: strictly fewer.
Verdict fewer(Spread b, Spread a) {
  if (b.isEmpty || a.isEmpty) return Verdict.incomplete;
  if (b.median >= a.median) return Verdict.fail;
  return _nested(b, a) ? Verdict.withinRange : Verdict.pass;
}

/// The better of two ways to pass.
Verdict _either(Verdict x, Verdict y) {
  for (final v in [
    Verdict.pass,
    Verdict.withinRange,
    Verdict.incomplete,
    Verdict.fail,
  ]) {
    if (x == v || y == v) return v;
  }
  return Verdict.fail;
}

/// One switch's comparisons and what they add up to.
class SwitchReport {
  SwitchReport(this.name);

  final String name;
  final lines = <String>[];
  final _verdicts = <Verdict>[];

  void add(String what, Verdict verdict) {
    _verdicts.add(verdict);
    lines.add('$what → ${verdict.name}');
  }

  /// Any fail: off. Rows missing: not decided. A comparison within the
  /// range: the user decides. All pass: on (§11, question 4).
  Verdict get verdict {
    if (_verdicts.isEmpty) return Verdict.incomplete;
    for (final v in [Verdict.fail, Verdict.incomplete, Verdict.withinRange]) {
      if (_verdicts.contains(v)) return v;
    }
    return Verdict.pass;
  }
}

const _primaries = ['modelTurns', 'modelMs', 'completionTokens'];

/// The criteria of §9 on [all]'s runs ([measuredRows]): `brief`, `tool`,
/// `api`, `plannerMap`.
Map<String, SwitchReport> judgeSwitches(List<Map<String, Object?>> all) {
  final rows = measuredRows(all);
  List<Map<String, Object?>> of(String task, String arm) => [
    for (final r in rows)
      if (r['task'] == task && r['arm'] == arm) r,
  ];
  Spread spread(String task, String arm, String metric) => Spread([
    for (final r in of(task, arm)) (r[metric] as num?) ?? double.infinity,
  ]);
  String said(String task, String arm, String metric) =>
      '$arm ${spread(task, arm, metric).describe()}';
  double? passRate(String task, String arm) {
    final runs = of(task, arm);
    if (runs.isEmpty) return null;
    return runs.where((r) => r['pass'] == true).length / runs.length;
  }

  void checklist(SwitchReport report, String task, String arm, String than) {
    final now = passRate(task, arm);
    final before = passRate(task, than);
    report.add(
      '$task checklist: $arm ${now ?? '-'} ≥ $than ${before ?? '-'}',
      now == null || before == null
          ? Verdict.incomplete
          : now >= before
          ? Verdict.pass
          : Verdict.fail,
    );
  }

  void compare(
    SwitchReport report,
    String task,
    String arm,
    String than,
    String metric, {
    num factor = 1,
  }) {
    report.add(
      '$task $metric: ${said(task, arm, metric)} ≤ '
      '${factor == 1 ? '' : '$factor × '}${said(task, than, metric)}',
      atMost(
        spread(task, arm, metric),
        spread(task, than, metric),
        factor: factor,
      ),
    );
  }

  final brief = SwitchReport('brief');
  for (final t in ['T2', 'T3']) {
    for (final m in _primaries) {
      compare(brief, t, 'C', 'A', m);
    }
    checklist(brief, t, 'C', 'A');
  }
  for (final m in _primaries) {
    compare(brief, 'T1', 'B', 'A', m);
  }

  final tool = SwitchReport('tool');
  for (final t in ['T2', 'T3']) {
    for (final m in ['modelMs', 'modelTurns']) {
      compare(tool, t, 'B', 'C', m, factor: 0.85);
    }
    checklist(tool, t, 'B', 'C');
  }
  for (final m in _primaries) {
    compare(tool, 'T1', 'B', 'A', m);
  }
  checklist(tool, 'T1', 'B', 'A');
  checklist(tool, 'T4', 'B', 'A');
  compare(tool, 'T4', 'B', 'A', 'modelTurns');
  // Le guardie valgono per ogni braccio con `tool` (§9): B e B', che ha
  // le viste dei file con l'API, più grandi (F7-AGT-05). La guardia del
  // primo turno qui sotto resta su B: misura quello che `tool` aggiunge
  // (mappa, schema, esempio); B' porta in più le note dell'API nel prompt
  // di T1, che sono il carico di `api` e si pagano col suo criterio.
  final withTool = [
    for (final r in rows)
      if (EvalArm.values.any((a) => a.label == r['arm'] && a.features.tool) &&
          r['task'] != 'P')
        r,
  ];
  if (withTool.isEmpty) {
    tool.add('guards: no rows with the tool', Verdict.incomplete);
  } else {
    final broken = <String>[];
    for (final r in withTool) {
      final map = (r['codeMap'] as Map?) ?? const {};
      final calls = (map['calls'] as num?) ?? 0;
      final chars = (map['chars'] as num?) ?? 0;
      final where = '${r['label'] ?? '${r['task']}/${r['arm']}'}';
      if (calls > 4) broken.add('$where: $calls code_map calls');
      if (chars > 6000) broken.add('$where: $chars code_map characters');
      if (((map['repeats'] as num?) ?? 0) > 0) {
        broken.add('$where: an identical answer executed twice');
      }
      if (((map['overQuota'] as num?) ?? 0) > 0) {
        broken.add('$where: an answer over its quota');
      }
      final missing = (r['notFoundOnSeenPaths'] as List?) ?? const [];
      if (missing.isNotEmpty) broken.add('$where: not found on $missing');
    }
    tool.add(
      broken.isEmpty
          ? 'guards (≤ 4 calls, ≤ 6,000 chars, no repeat, quota, 0 not '
                'found) hold on ${withTool.length} runs'
          : 'guard broken: ${broken.join('; ')}',
      broken.isEmpty ? Verdict.pass : Verdict.fail,
    );
  }
  void firstTurn(String task, num most, String where) {
    final b = spread(task, 'B', 'firstTurnPromptTokens');
    final a = spread(task, 'A', 'firstTurnPromptTokens');
    if (b.isEmpty || a.isEmpty || b.median.isInfinite || a.median.isInfinite) {
      tool.add(
        '$task first-turn prompt ($where): no tokens',
        Verdict.incomplete,
      );
      return;
    }
    final delta = b.median - a.median;
    tool.add(
      '$task first-turn prompt ($where): B − A = ${_n(delta)} tokens '
      '≤ ${most > 0 ? '+' : ''}$most',
      delta <= most ? Verdict.pass : Verdict.fail,
    );
  }

  firstTurn('T1', 300, 'rete7');
  firstTurn('T3', -200, 'bp');
  firstTurn('T4', -200, 'bp');

  final api = SwitchReport('api');
  final viaMs = atMost(
    spread('T1', "B'", 'modelMs'),
    spread('T1', 'B', 'modelMs'),
    factor: 0.85,
  );
  final viaTurns = fewer(
    spread('T1', "B'", 'turnsToVerifyGreen'),
    spread('T1', 'B', 'turnsToVerifyGreen'),
  );
  api.add(
    "T1: model ms ${said('T1', "B'", 'modelMs')} ≤ 0.85 × "
    "${said('T1', 'B', 'modelMs')} (${viaMs.name}), or turns to a green "
    "verify ${said('T1', "B'", 'turnsToVerifyGreen')} < "
    "${said('T1', 'B', 'turnsToVerifyGreen')} (${viaTurns.name})",
    _either(viaMs, viaTurns),
  );
  compare(api, 'T1b', "B'", 'A', 'openingBulkReadChars', factor: 0.7);
  compare(api, 'T1b', "B'", 'A', 'stepsToFirstWrite');

  final planner = SwitchReport('plannerMap');
  final without = of('P', 'without');
  final withMap = of('P', 'with');
  if (without.isEmpty || withMap.isEmpty) {
    planner.add('P: rows missing', Verdict.incomplete);
  } else {
    double teamRate(List<Map<String, Object?>> runs) =>
        runs.where((r) => r['mode'] == 'team').length / runs.length;
    final rateWith = teamRate(withMap);
    final rateWithout = teamRate(without);
    planner.add(
      'team rate: with ${_n(rateWith)} ≤ without ${_n(rateWithout)} + 1 '
      'in 4',
      rateWith <= rateWithout + 0.25 + 1e-9 ? Verdict.pass : Verdict.fail,
    );
    final subtasks = withMap.fold<num>(
      0,
      (n, r) => n + ((r['subtasks'] as num?) ?? 0),
    );
    final invented = withMap.fold<num>(
      0,
      (n, r) => n + ((r['inventedBefore'] as num?) ?? 0),
    );
    planner.add(
      'invented paths before marking: $invented in $subtasks subtasks '
      '≤ 1 in 8',
      invented * 8 <= subtasks ? Verdict.pass : Verdict.fail,
    );
    final teams = withMap.where((r) => r['mode'] == 'team').toList();
    final real = teams.where((r) => r['namesRealPath'] == true).length;
    planner.add(
      'team plans naming a real folder or file: $real of ${teams.length} '
      '≥ half',
      real * 2 >= teams.length ? Verdict.pass : Verdict.fail,
    );
  }

  return {'brief': brief, 'tool': tool, 'api': api, 'plannerMap': planner};
}

/// The reports as text, with the median and range of every primary on
/// each task and arm ([measuredRows]).
String renderReport(
  Map<String, SwitchReport> reports,
  List<Map<String, Object?>> all,
) {
  final b = StringBuffer();
  final groups = <String, List<Map<String, Object?>>>{};
  for (final r in measuredRows(all)) {
    final task = r['task'];
    if (task == null || task == 'P' || r['arm'] == null) continue;
    groups.putIfAbsent('$task/${r['arm']}', () => []).add(r);
  }
  for (final e in groups.entries) {
    b.writeln(
      '${e.key}: ${[
        for (final m in _primaries) '$m ${Spread([for (final r in e.value) (r[m] as num?) ?? double.infinity]).describe()}',
      ].join(' · ')}'
      ' · pass ${e.value.where((r) => r['pass'] == true).length}/'
      '${e.value.length}',
    );
  }
  final aside = [
    for (final r in all)
      if ((r['label'], whyNotSample(r)) case (final String l, final String why))
        '$l: $why',
  ];
  if (aside.isNotEmpty) {
    b.writeln('not samples (a rerun runs them again):');
    for (final line in aside) {
      b.writeln('  $line');
    }
  }
  for (final report in reports.values) {
    b.writeln('\n${report.name}: ${report.verdict.name}');
    for (final line in report.lines) {
      b.writeln('  $line');
    }
  }
  return b.toString();
}

/// The rows of a rows.jsonl (lines that are not a JSON object skipped).
List<Map<String, Object?>> readRows(File file) => [
  if (file.existsSync())
    for (final line in file.readAsLinesSync())
      if (line.trim().isNotEmpty)
        if (jsonDecode(line) case final Map<String, Object?> row) row,
];

// ---------------------------------------------------------------------------
// The live measure (only with F7_EVAL_SESSION)
// ---------------------------------------------------------------------------

/// Where the measure reads and writes.
class EvalSetup {
  EvalSetup.fromEnvironment(Map<String, String> env)
    : url = env['EVAL_URL'] ?? 'http://127.0.0.1:8081',
      model = env['EVAL_MODEL'] ?? 'qwen3.8-27b',
      out = scratchRoot(env['F7_EVAL_OUT'] ?? '/tmp/claude-1000/f7-eval-n5'),
      keepCopies = env['F7_KEEP_COPIES'] == '1',
      originals = {
        'rete7':
            env['F7_RETE7'] ??
            '${env['HOME']}/BrainiacPlus/agent_workspace/rete7',
        'bp': env['F7_BP'] ?? '${env['HOME']}/sviluppo/bp',
        'lumenbistro':
            env['F7_LUMENBISTRO'] ?? '${env['HOME']}/sviluppo/lumenbistro',
      };

  final String url;
  final String model;
  final String out;
  final bool keepCopies;
  final Map<String, String> originals;
}

String _clip(String text, [int max = 2000]) =>
    text.length > max ? '${text.substring(0, max)}…' : text;

EvalTask _task(String id) => evalTasks.firstWhere((t) => t.id == id);

String _label(String task, EvalArm arm, int sample) =>
    'F7-eval/$task/${arm.label}/$sample';

/// T1b's first turn as recorded and cut (spec §15.8): what every sample of
/// T1b continues, with the copy it left (fixtures/t1b/base/).
class T1bFixture {
  const T1bFixture({
    required this.recording,
    required this.requests,
    required this.digest,
    required this.recordedSteps,
    required this.firstWrite,
    required this.cut,
    required this.wrote,
    required this.verifyGreen,
    required this.verifyOutput,
  });

  factory T1bFixture.fromJson(Map<String, Object?> json) => T1bFixture(
    recording: '${json['recording']}',
    requests: {
      for (final e in ((json['requests'] as Map?) ?? const {}).entries)
        '${e.key}': '${e.value}',
    },
    digest: '${json['digest'] ?? ''}',
    recordedSteps: (json['recordedSteps'] as num?)?.toInt() ?? 0,
    firstWrite: (json['firstWrite'] as num?)?.toInt(),
    cut: (json['cut'] as num?)?.toInt() ?? 0,
    wrote: [for (final w in (json['wrote'] as List?) ?? const []) '$w'],
    verifyGreen: json['verifyGreen'] != false,
    verifyOutput: '${json['verifyOutput'] ?? ''}',
  );

  /// The recorded first turn's label.
  final String recording;

  /// The task as the chat sent it, by arm: the console prompt on the same
  /// log, with the API of the types it names in B' (§4.4 c).
  final Map<String, String> requests;

  /// What the chat keeps of the cut turn
  /// ([AiChatController.historyDigestOf]).
  final String digest;

  final int recordedSteps;

  /// The step of the recording's first write; null without one.
  final int? firstWrite;

  /// The step limit the turn was cut at.
  final int cut;

  /// The files the cut turn wrote: partial edits, when there are any.
  final List<String> wrote;

  /// `verify` on the copy it left: false, or «continua» has nothing to do.
  final bool verifyGreen;
  final String verifyOutput;

  /// The precondition: work left, and a task for each of [arms].
  bool holds(Iterable<EvalArm> arms) =>
      !verifyGreen &&
      cut >= 1 &&
      digest.trim().isNotEmpty &&
      arms.every((a) => requests.containsKey(a.label));

  Map<String, Object?> toJson() => {
    'recording': recording,
    'requests': requests,
    'digest': digest,
    'recordedSteps': recordedSteps,
    'firstWrite': firstWrite,
    'cut': cut,
    'wrote': wrote,
    'partialEdits': wrote.isNotEmpty,
    'verifyGreen': verifyGreen,
    'verifyOutput': verifyOutput,
  };
}

class _Measure {
  _Measure(this.setup, this.proxy, this.env);

  final EvalSetup setup;
  final RecordingProxy proxy;
  final Map<String, String> env;

  /// The app's run memory, read once (F7-AGT-04).
  late final List<RunTouch> _memoryTouches = loadRunTouches(
    Platform.environment,
  );
  final HttpClient _direct = HttpOverrides.runWithHttpOverrides(
    HttpClient.new,
    _Direct(),
  );

  File get rows => File(p.join(setup.out, 'rows.jsonl'));

  /// The runs whose row is written: a rerun skips them.
  late final Set<String> _done = doneLabels(readRows(rows));

  Future<void> write(Map<String, Object?> row) async {
    await rows.writeAsString(
      '${jsonEncode(row)}\n',
      mode: FileMode.append,
      flush: true,
    );
    stdout.writeln(switch (row) {
      {'task': 'P', 'label': final label} =>
        '$label: ${row['mode']}, ${row['subtasks']} subtasks, '
            '${row['inventedBefore']} invented',
      {'task': 'T1b-fixture'} =>
        'T1b fixture: ${row['recording']} cut at ${row['cut']} of '
            '${row['recordedSteps']} steps, wrote ${row['wrote']}, verify '
            'green ${row['verifyGreen']}',
      {'label': final label} =>
        '$label: turns ${row['modelTurns']}, model ${row['modelMs']} ms, '
            'generated ${row['completionTokens']}, pass ${row['pass']}',
      _ => jsonEncode(row),
    });
  }

  void close() => _direct.close(force: true);

  /// GET /slots, straight to the model: busy, the measure stops (§9: it
  /// says so and does not retry in a loop).
  Future<void> gpuFree() async {
    final uri = Uri.parse('${setup.url}/slots');
    try {
      final res = await (await _direct.getUrl(uri)).close();
      final slots = jsonDecode(await res.transform(utf8.decoder).join());
      if (slots is List &&
          slots.any((s) => s is Map && s['is_processing'] == true)) {
        throw const EvalStop(
          'the model is busy (GET /slots: a slot is processing): not '
          'measuring now',
        );
      }
    } on EvalStop {
      rethrow;
    } catch (e) {
      throw EvalStop('cannot read $uri: $e');
    }
  }

  /// The executor's own `verify` on the copy, as the agent runs it.
  Future<ToolResult> verifyIn(String copy) {
    final shell = ShellService();
    return AgentToolExecutor(
      workspaceRoot: copy,
      runCommand: (cmd) => shell.executeSync('cd ${shellQuote(copy)} && $cmd'),
    ).verify(const AgentToolCall(tool: ToolType.verify));
  }

  /// `flutter analyze` on [copy], run by the harness: T1's console log.
  Future<({String log, int exitCode})> analyzeLog(String copy) async {
    final analyze = await Process.run('flutter', [
      'analyze',
    ], workingDirectory: copy);
    return (
      log: '${analyze.stdout}${analyze.stderr}',
      exitCode: analyze.exitCode,
    );
  }

  /// T1's prompt on [log]: the «Risolvi con l'AI» prompt, with the API of
  /// the types it names, read from [copy], in arm B' (commit 13).
  Future<String> t1PromptFor(
    String copy,
    EvalArm arm, {
    required String log,
    required int exitCode,
  }) async {
    final typeApi = arm.features.api
        ? await typeApiNotes(log, root: copy, access: ScannerCodeGraphAccess())
        : null;
    return buildConsoleResolvePrompt(log, exitCode: exitCode, typeApi: typeApi);
  }

  /// Every chat request of [label] as the model received it, in order,
  /// from the saved bodies (null where one cannot be read).
  List<Map<String, Object?>?> _chatBodies(String label) => [
    for (final r in proxy.recordsFor(label))
      if (r.method == 'POST' && r.path.endsWith('/chat/completions'))
        _readBody(r),
  ];

  Map<String, Object?>? _readBody(ProxyRecord record) {
    try {
      return jsonDecode(
            File(p.join(proxy.bodies.path, record.file)).readAsStringSync(),
          )
          as Map<String, Object?>;
    } catch (_) {
      return null;
    }
  }

  /// The first request of [label] as the model received it; null when
  /// there is none.
  Map<String, Object?>? _firstBody(String label) =>
      _chatBodies(label).firstOrNull;

  /// The map the run's first request showed, from its saved body.
  String? _briefShown(String label) {
    final body = _firstBody(label);
    if (body == null) return null;
    try {
      final system = '${(body['messages'] as List).first['content']}';
      final at = system.lastIndexOf('\nCODE MAP');
      return at < 0 ? null : system.substring(at + 1);
    } catch (_) {
      return null;
    }
  }

  /// Whether [label] has its row: then it is not run again.
  bool _skip(String label) {
    if (!_done.contains(label)) return false;
    stdout.writeln('$label: its row is written, skipped');
    return true;
  }

  /// Whether something is at [path].
  static bool _there(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.notFound;

  /// What a run that stopped left at [run] (its row never written):
  /// removed, so that the rerun starts from a fresh copy.
  Future<void> _clearStale(String run, String who) async {
    if (!_there(run)) return;
    stdout.writeln('$who: removing what a stopped run left in $run');
    await removeCopy(run, out: setup.out);
  }

  /// The facts a session starts from, for its first row: what it runs, how
  /// many samples, the GPU it should take, every arm's switches, and the
  /// runs of the app's memory on each original (the run lines production
  /// shows; F7-AGT-04).
  Map<String, Object?> _header(String session, List<String> tasks) {
    final memory = newestRunMemory(runMemoryCandidates(Platform.environment));
    return {
      'session': session,
      'tasks': tasks,
      'startedAt': DateTime.now().toIso8601String(),
      'url': setup.url,
      'model': setup.model,
      'out': setup.out,
      'samples': {
        for (final id in tasks)
          if (id != 'P') id: samplesFor(_task(id), env),
      },
      'estimateGpuMinutes': num.parse(
        tasksGpuMinutes(tasks, env).toStringAsFixed(1),
      ),
      'arms': {
        for (final a in EvalArm.values)
          a.label: {
            'brief': a.features.brief,
            'tool': a.features.tool,
            'api': a.features.api,
            'plannerMap': a.features.plannerMap,
          },
      },
      'runMemory': {
        'file': memory?.file.path,
        'touches': {
          for (final e in setup.originals.entries)
            e.key: rebasedTouches(
              _memoryTouches,
              original: e.value,
              copy: e.value,
            ).length,
        },
      },
      'alreadyDone': _done.length,
    };
  }

  /// One session: its first row, then its tasks in order. T1's
  /// precondition comes before the first of T1 and T1b.
  Future<void> session(String name) async {
    final tasks = tasksOf(name);
    await write(_header(name, tasks));
    var checked = false;
    for (final id in tasks) {
      if ((id == 'T1' || id == 'T1b') && !checked) {
        await t1Precondition();
        checked = true;
      }
      switch (id) {
        case 'P':
          await plannerCalls();
        case 'T1':
          await t1Runs();
        case 'T1b':
          await t1bRuns();
        default:
          await planRuns(_task(id));
      }
    }
  }

  /// One run of [task] in [arm]: a fresh copy (of [from], or of the
  /// original), its row, the original checked before and after, and every
  /// request it sent checked against production's ([runFidelityProblems]).
  Future<
    ({AgentRunResult result, String run, String copy, Map<String, Object?> row})
  >
  measure({
    required EvalTask task,
    required EvalArm arm,
    required int sample,
    required Future<String> Function(String copy) prepare,
    String? from,
    List<AgentTurn> history = const [],
    String? labelTask,
    String? said,
    AgentChat Function(AgentChat chat)? capture,
    bool keep = false,
  }) async {
    final name = labelTask ?? task.id;
    final label = _label(name, arm, sample);
    final original = setup.originals[task.project]!;
    await gpuFree();
    final before = await snapshotOriginal(original);
    // La copia porta il nome dell'originale: «Project: rete7» nel
    // contesto e «Analyzing rete7…» nel log, come in un'esecuzione vera,
    // e non il nome del braccio.
    final run = p.join(setup.out, '$name-${arm.folder}-$sample');
    final copy = p.join(run, p.basename(original));
    await _clearStale(run, label);
    await copyProject(from ?? original, copy);
    await pubGetOffline(copy);
    final prompt = await prepare(copy);

    final calls = <CallRecord>[];
    final log = CommandLog();
    final signal = CancellationSignal();
    final timer = Timer(_runCap, signal.cancel);
    final ollama = OllamaService(baseUrl: setup.url, model: setup.model);
    final maxContextChars = ModelParamsSource.defaults(
      ModelUse.agentStep,
    ).tuningFor(LocalAiPresets.backendForUrl(ollama.baseUrl)).contextChars;
    final graph = evalCodeGraph(_memoryTouches, original: original, copy: copy);
    proxy.label = label;
    final wall = Stopwatch()..start();
    final AgentRunResult result;
    try {
      result = await proxy.route(
        () => buildAgenticRunner(
          use: ModelUse.agentStep,
          ollama: ollama,
          projectPath: copy,
          policy: ExecutionPolicy.forProject(copy, attended: false),
          planMode: task.plan,
          attended: false,
          sourceChanges: SourceChanges(),
          features: arm.features,
          codeGraph: graph,
          commandFilter: log.filterFor(copy),
          wrapChat: (chat) {
            final recorded = recordCalls(chat, calls);
            return capture == null ? recorded : capture(recorded);
          },
        ).run(prompt, history: history, signal: signal),
      );
    } finally {
      timer.cancel();
    }
    wall.stop();

    final Map<String, bool> checklist;
    String? verifyOutput;
    if (task.plan) {
      checklist = checklistFor(
        task.id,
        PlanOutput.of(result),
        exists: (rel) =>
            FileSystemEntity.typeSync(p.join(copy, rel)) !=
            FileSystemEntityType.notFound,
      );
    } else {
      final verify = await verifyIn(copy);
      checklist = {'verifyGreen': verify.ok};
      verifyOutput = _clip(verify.output);
    }
    final fidelity = runFidelityProblems(
      _chatBodies(label),
      arm,
      nativeTools: ollama.supportsNativeTools,
    );
    final row =
        agentRunRow(
          label: label,
          task: name,
          arm: arm,
          sample: sample,
          project: task.project,
          root: copy,
          planMode: task.plan,
          result: result,
          calls: calls,
          rightFiles: task.rightFiles,
          brief: arm.features.brief ? _briefShown(label) : null,
          refused: log.refused,
          checklist: checklist,
          bodies: proxy.recordsFor(label).toList(),
          maxContextChars: maxContextChars,
        )..addAll({
          'said': ?said,
          'prompt': prompt,
          'wallMs': wall.elapsedMilliseconds,
          'timedOut': signal.isCancelled,
          'verifyOutput': ?verifyOutput,
          'planText': task.plan ? PlanOutput.of(result).text : null,
          'original': before.toJson(),
          'runTouches': graph.runsWithin(copy).length,
          'fidelity': fidelity,
        });
    final change = snapshotChange(before, await snapshotOriginal(original));
    if (change != null) row['originalChanged'] = change;
    await write(row);
    if (change != null) {
      throw EvalStop('the original changed during the measure: $change');
    }
    // A run the model failed under measured the failure, not the arm: its
    // row stays, marked, and is no sample; the copy goes, and a rerun runs
    // it again (resuming, the session starts from it).
    if (row['invalid'] != null) {
      if (!setup.keepCopies) await removeCopy(run, out: setup.out);
      final cause =
          result.transportCauseText ??
          '${calls.firstWhere((c) => c.error != null).error}'.split('\n').first;
      throw EvalStop(
        '$label: the model failed under the run (endReason '
        '${result.endReason.name}: $cause): not a sample, a rerun runs it '
        'again',
      );
    }
    // Nor is a run that did not send what production sends: same course,
    // so that it runs again once the cause is fixed.
    if (fidelity.isNotEmpty) {
      if (!setup.keepCopies) await removeCopy(run, out: setup.out);
      throw EvalStop(
        '$label does not send what production sends for arm ${arm.label}: '
        '${fidelity.join('; ')}',
      );
    }
    _done.add(label);
    if (!keep && !setup.keepCopies) await removeCopy(run, out: setup.out);
    return (result: result, run: run, copy: copy, row: row);
  }

  /// A plan task (T2, T3, T4): its samples round its arms.
  Future<void> planRuns(EvalTask task) async {
    for (var n = 1; n <= samplesFor(task, env); n++) {
      for (final arm in task.arms) {
        if (_skip(_label(task.id, arm, n))) continue;
        await measure(
          task: task,
          arm: arm,
          sample: n,
          prepare: (_) async => task.prompt!,
        );
      }
    }
  }

  /// P: one planner call per task and arm, on a copy's scan.
  Future<void> plannerCalls() async {
    for (final project in ['bp', 'lumenbistro']) {
      final pending = <(int, String)>[];
      for (var i = 0; i < plannerTasks.length; i++) {
        if (plannerTasks[i].$1 != project) continue;
        for (final arm in ['without', 'with']) {
          if (!_skip('F7-eval/P/$arm/${i + 1}')) pending.add((i, arm));
        }
      }
      if (pending.isEmpty) continue;
      final original = setup.originals[project]!;
      final before = await snapshotOriginal(original);
      final run = p.join(setup.out, 'P-$project');
      final copy = p.join(run, p.basename(original));
      await _clearStale(run, 'P/$project');
      await copyProject(original, copy);
      final source = await ScannerCodeGraphAccess().read(copy);
      final rootFiles = await const IoCodeMapDisk().filesIn(copy);
      for (final (i, arm) in pending) {
        final prompt = plannerTasks[i].$2;
        await gpuFree();
        final label = 'F7-eval/P/$arm/${i + 1}';
        final calls = <CallRecord>[];
        final signal = CancellationSignal();
        final timer = Timer(_runCap, signal.cancel);
        proxy.label = label;
        final planner = TeamPlanner(
          chat: recordCalls(
            buildOllamaChat(
              OllamaService(baseUrl: setup.url, model: setup.model),
              params: () => resolveModelParams(
                ModelProfiles.defaults,
                ModelUse.teamPlanner,
              ),
              withTools: false,
            ),
            calls,
          ),
          registry: AgentRegistry(),
        );
        final TeamPlan plan;
        try {
          plan = await proxy.route(
            () => planner.plan(
              prompt,
              signal: signal,
              codeMap: arm == 'with'
                  ? PlannerCodeMap(source, rootFiles: rootFiles)
                  : null,
            ),
          );
        } finally {
          timer.cancel();
        }
        await write(
          plannerRow(
            label: label,
            arm: arm,
            project: project,
            prompt: i + 1,
            plan: plan,
            source: source,
            calls: calls,
            bodies: proxy.recordsFor(label).toList(),
          ),
        );
        _done.add(label);
      }
      checkUnchanged(before, await snapshotOriginal(original));
      if (!setup.keepCopies) await removeCopy(run, out: setup.out);
    }
  }

  /// T1's precondition: the unmutated copy passes verify, or T1 (and T1b,
  /// on the same project) does not count.
  Future<void> t1Precondition() async {
    final rete7 = setup.originals[_task('T1').project]!;
    final run = p.join(setup.out, 'T1-precondition');
    final pre = p.join(run, p.basename(rete7));
    final before = await snapshotOriginal(rete7);
    await _clearStale(run, 'T1-precondition');
    await copyProject(rete7, pre);
    await pubGetOffline(pre);
    final verify = await verifyIn(pre);
    await write({
      'task': 'T1-precondition',
      'verifyGreen': verify.ok,
      'verifyOutput': _clip(verify.output),
    });
    checkUnchanged(before, await snapshotOriginal(rete7));
    if (!setup.keepCopies) await removeCopy(run, out: setup.out);
    if (!verify.ok) {
      throw const EvalStop(
        'T1 precondition: the unmutated copy of rete7 does not pass verify, '
        'so T1 does not count',
      );
    }
  }

  /// T1: its samples round its arms, each on a freshly mutated copy.
  Future<void> t1Runs() async {
    final t1 = _task('T1');
    for (var n = 1; n <= samplesFor(t1, env); n++) {
      for (final arm in t1.arms) {
        if (_skip(_label(t1.id, arm, n))) continue;
        await measure(
          task: t1,
          arm: arm,
          sample: n,
          prepare: (copy) async {
            await mutateT1(copy);
            final analyzed = await analyzeLog(copy);
            return t1PromptFor(
              copy,
              arm,
              log: analyzed.log,
              exitCode: analyzed.exitCode,
            );
          },
        );
      }
    }
  }

  /// T1b: every sample continues the same first turn ([t1bFixture]) as the
  /// chat continues it ([t1bContinuation]), on a copy of what it left.
  Future<void> t1bRuns() async {
    final t1b = _task('T1b');
    final pending = <(int, EvalArm)>[];
    for (var n = 1; n <= samplesFor(t1b, env); n++) {
      for (final arm in t1b.arms) {
        if (!_skip(_label(t1b.id, arm, n))) pending.add((n, arm));
      }
    }
    if (pending.isEmpty) return;
    final (fixture, base) = await t1bFixture();
    for (final (n, arm) in pending) {
      final next = t1bContinuation(
        fixture.requests[arm.label]!,
        fixture.digest,
      );
      await measure(
        task: t1b,
        arm: arm,
        sample: n,
        from: base,
        history: next.history,
        said: t1bSaid,
        prepare: (_) async => next.request,
      );
    }
  }

  /// T1b's fixture and its copy: the one saved, when it holds; else a
  /// first turn recorded in arm A on a mutated copy (a whole segment, as
  /// T1 runs it), cut where it stops with work left ([_cutFirstTurn]). Up
  /// to [t1bFirstTurnAttempts] recordings; then the measure stops.
  Future<(T1bFixture, String)> t1bFixture() async {
    final t1 = _task('T1');
    final t1b = _task('T1b');
    final rete7 = setup.originals[t1.project]!;
    final dir = p.join(setup.out, 'fixtures', 't1b');
    final file = File(p.join(dir, 'fixture.json'));
    final base = p.join(dir, 'base', p.basename(rete7));
    if (file.existsSync() && Directory(base).existsSync()) {
      final saved = T1bFixture.fromJson(
        jsonDecode(file.readAsStringSync()) as Map<String, Object?>,
      );
      if (saved.holds(t1b.arms)) {
        stdout.writeln(
          'T1b: the saved first turn ${saved.recording}, cut at '
          '${saved.cut} steps',
        );
        return (saved, base);
      }
    }
    await _clearStale(dir, 'T1b fixture');
    final before = await snapshotOriginal(rete7);
    final recorded = readRows(
      rows,
    ).where((r) => r['task'] == 'T1b-first').length;
    for (var n = recorded + 1; n <= recorded + t1bFirstTurnAttempts; n++) {
      final replies = <AgentChatReply>[];
      final requests = <String, String>{};
      final first = await measure(
        task: t1,
        arm: EvalArm.a,
        sample: n,
        labelTask: 'T1b-first',
        keep: true,
        capture: (chat) => captureReplies(chat, replies),
        prepare: (copy) async {
          await mutateT1(copy);
          final analyzed = await analyzeLog(copy);
          for (final arm in t1b.arms) {
            requests[arm.label] = await t1PromptFor(
              copy,
              arm,
              log: analyzed.log,
              exitCode: analyzed.exitCode,
            );
          }
          return requests[EvalArm.a.label]!;
        },
      );
      final fixture = await _cutFirstTurn(
        first,
        replies,
        requests,
        rete7: rete7,
        base: base,
      );
      if (fixture != null) {
        file.writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert(fixture.toJson()),
        );
        await write({'task': 'T1b-fixture', ...fixture.toJson()});
        checkUnchanged(before, await snapshotOriginal(rete7));
        return (fixture, base);
      }
    }
    checkUnchanged(before, await snapshotOriginal(rete7));
    throw const EvalStop(
      'T1b: no recorded first turn stops at a step limit with verify still '
      'failing, so «continua» would have nothing to do',
    );
  }

  /// [first], T1b's recorded first turn, cut where it stops with work left:
  /// for each cut of [t1bCuts], a freshly mutated copy at the recording's
  /// own place (its replies may name it), the recording played again up to
  /// that limit ([replayRun]), then `verify`. The first cut that keeps to
  /// its recording, stops at its step limit and leaves verify failing is
  /// the fixture, and its copy goes to [base]. Null when none does.
  Future<T1bFixture?> _cutFirstTurn(
    ({AgentRunResult result, String run, String copy, Map<String, Object?> row})
    first,
    List<AgentChatReply> replies,
    Map<String, String> requests, {
    required String rete7,
    required String base,
  }) async {
    final label = '${first.row['label']}';
    final failedCall = ((first.row['calls'] as List?) ?? const []).any(
      (c) => c is Map && c['error'] != null,
    );
    final firstWrite = (first.row['stepsToFirstWrite'] as num?)?.toInt();
    final cuts = failedCall || first.row['timedOut'] == true
        ? const <int>[]
        : t1bCuts(
            steps: first.result.steps.length,
            firstWrite: firstWrite,
            completed: first.result.completed,
          );
    if (cuts.isEmpty) {
      stdout.writeln('$label: no cut of this first turn can be played again');
    }
    T1bFixture? fixture;
    for (final k in cuts) {
      // The recording's copy, or the last cut's.
      if (_there(first.run)) await removeCopy(first.run, out: setup.out);
      await copyProject(rete7, first.copy);
      await pubGetOffline(first.copy);
      await mutateT1(first.copy);
      final replay = await replayRun(
        ollama: OllamaService(baseUrl: setup.url, model: setup.model),
        copy: first.copy,
        request: requests[EvalArm.a.label]!,
        replies: replies,
        steps: k,
        filter: CommandLog().filterFor(first.copy),
        codeGraph: evalCodeGraph(
          _memoryTouches,
          original: rete7,
          copy: first.copy,
        ),
      );
      final stray = !sameMoves(replay.steps, first.result.steps.take(k))
          ? 'strays from its recording'
          : replay.endReason != SegmentEndReason.stepLimit
          ? 'ends ${replay.endReason.name}, not at its step limit'
          : null;
      if (stray != null) {
        stdout.writeln('$label, cut at $k: $stray');
        continue;
      }
      final verify = await verifyIn(first.copy);
      if (verify.ok) {
        stdout.writeln('$label, cut at $k: verify passes, nothing to continue');
        continue;
      }
      await copyProject(first.copy, base);
      fixture = T1bFixture(
        recording: label,
        requests: requests,
        digest: AiChatController.historyDigestOf(replay),
        recordedSteps: first.result.steps.length,
        firstWrite: firstWrite,
        cut: k,
        wrote: {
          for (final s in replay.steps)
            for (final r in s.results)
              if (_isWrite(r) && r.call.path != null)
                relativeTo(first.copy, r.call.path!),
        }.toList(),
        verifyGreen: false,
        verifyOutput: _clip(verify.output),
      );
      break;
    }
    if (!setup.keepCopies && _there(first.run)) {
      await removeCopy(first.run, out: setup.out);
    }
    return fixture;
  }
}

void main() {
  final env = Platform.environment;
  final session = env['F7_EVAL_SESSION'];

  test(
    'F7 code map measure (§9, §15.8), session ${session ?? '-'}',
    () async {
      final setup = EvalSetup.fromEnvironment(env);
      // A session it does not know stops here, before anything is written.
      tasksOf(session!);
      await Directory(setup.out).create(recursive: true);
      final proxy = await RecordingProxy.start(
        upstream: Uri.parse(setup.url),
        bodies: Directory(p.join(setup.out, 'bodies')),
      );
      final measure = _Measure(setup, proxy, env);
      try {
        await measure.session(session);
      } on EvalStop catch (e) {
        await measure.write({'stop': e.reason, 'at': proxy.label});
        rethrow;
      } finally {
        await proxy.close();
        measure.close();
      }
    },
    skip: session == null
        ? 'measures only with the user\'s OK on the GPU: F7_EVAL_SESSION=1, '
              '2 or 3 (see the header)'
        : false,
    timeout: Timeout.none,
  );

  test(
    'F7 criteria on the rows so far (no model)',
    () {
      final setup = EvalSetup.fromEnvironment(env);
      final rows = readRows(File(p.join(setup.out, 'rows.jsonl')));
      final reports = judgeSwitches(rows);
      stdout.writeln(renderReport(reports, rows));
      File(p.join(setup.out, 'verdicts.json')).writeAsStringSync(
        const JsonEncoder.withIndent('  ').convert({
          for (final r in reports.values)
            r.name: {'verdict': r.verdict.name, 'lines': r.lines},
        }),
      );
    },
    skip: env['F7_EVAL_REPORT'] == null
        ? 'F7_EVAL_REPORT=1 applies the criteria to the rows (no model)'
        : false,
  );
}
