# Multi-Agent Orchestration v1 ("Team Runs") Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Background agent tasks are automatically decomposed by an LLM planner into 2–4 persona-assigned subtasks executed sequentially on the one GPU, with live checklist UI, per-subtask knowledge-graph records linked `partOf` to the parent, and graceful single-mode fallback everywhere.

**Architecture:** A new `TeamOrchestrator` wraps the queue's injected run function: prefilter → planner LLM call (defensive JSON) → per-subtask `AgenticRunner` with persona system-prompt block and carried context → synthesis call → aggregated `AgentRunResult`. The queue/task model only grows a `teamSubtasks` progress list and an `onTeamProgress` callback.

**Tech Stack:** Flutter/Dart, Riverpod 2.x, existing runner/queue/recorder/knowledge-graph. No new dependencies. No locked files.

## Global Constraints

- Spec: `docs/superpowers/specs/2026-07-23-team-orchestration-design.md` — read first (planner JSON contract, prefilter rule, context-carry format, failure/cancel semantics).
- Planner/orchestration failures NEVER propagate: any error ⇒ single-mode run (debugPrint).
- Single GPU: subtasks strictly sequential; the parent's `CancellationSignal` and `shouldContinue` thread through every subtask run.
- Every task: failing test → verify → implement → pass → `flutter analyze` clean → commit (`Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>` trailer). Adapt test-helper shapes to each existing test file's conventions (read before writing).

---

### Task 1: `TeamPlanner` — prefilter, plan call, defensive parsing

**Files:**
- Create: `lib/features/ai_assistant/services/team_orchestrator.dart` (planner part)
- Test: `test/features/ai_assistant/team_planner_test.dart` (new)

**Interfaces (produced):**

```dart
class TeamSubtask {
  final String title;
  final String prompt;
  final String agentId; // registry id; resolver maps unknown → 'ai_assistant'
  const TeamSubtask({required this.title, required this.prompt, required this.agentId});
}

class TeamPlan {
  final List<TeamSubtask> subtasks;
  const TeamPlan(this.subtasks);
  bool get isTeam => subtasks.isNotEmpty;
  static const single = TeamPlan([]);
}

/// Decides whether a background task is worth decomposing and asks the model
/// for a plan. Every failure path degrades to [TeamPlan.single].
class TeamPlanner {
  final AgentChat chat;            // reuse the runner's transport typedef
  final AgentRegistry registry;
  TeamPlanner({required this.chat, required this.registry});

  static bool worthPlanning(String prompt);
  Future<TeamPlan> plan(String prompt, {CancellationSignal? signal});
}
```

**Behavior:**
- `worthPlanning`: false when `prompt.trim().length < 120` AND it has no `\n` AND it contains at most one sentence separator (count of `.` `;` plus the connectives ` e poi `, ` then `, ` and `, ` dopo ` case-insensitive) — per spec. Otherwise true.
- `plan()`: builds a system turn containing the roster (for each registry profile: `- id: name — description`) and STRICT output instructions (reply ONLY JSON, `{"mode":"single"}` or `{"mode":"team","subtasks":[{"title","prompt","agentId"}]}`, 2–4 ordered self-contained subtasks); one user turn with the task. Calls `chat`. Parses the reply text: strip an optional ``` / ```json fence, `jsonDecode`; then:
  - not a Map / no `mode` / `mode != 'team'` → single;
  - `subtasks` not a List / < 2 valid entries → single;
  - each entry needs non-empty `title` & `prompt` (strings); missing/unknown `agentId` → `'ai_assistant'` (validate against `registry.profiles` ids);
  - more than 4 valid → keep the first 4;
  - `chat` throwing (including `AgentRunCancelled`) → single.

**Test behavior:** prefilter true/false cases (short single sentence vs long multi-step Italian prompt "crea l'app e poi testala e poi documentala"); fenced + raw JSON team plans parsed; malformed JSON, `mode single`, 1 subtask, 6 subtasks (→4), unknown agentId (→ ai_assistant), throwing transport → `TeamPlan.single`.

- [x] Step 1: failing tests → Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `feat(team): TeamPlanner — automatic task decomposition with safe fallback`

---

### Task 2: Persona prompt on the runner

**Files:**
- Modify: `lib/features/ai_assistant/services/agentic_runner.dart` (`AgenticRunner` gains `final String? personaPrompt;` — when non-null, appended to the system prompt as `\n\nPERSONA:\n<text>` in `run()`'s system construction, both sandbox and project modes)
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (`buildAgenticRunner` gains `String? personaPrompt`, passes through)
- Test: append to `test/features/ai_assistant/agentic_runner_test.dart`

**Test behavior:** a runner built with `personaPrompt: 'Sei il designer…'` → the first conversation turn received by the fake chat contains `PERSONA:` and the text; without personaPrompt → no `PERSONA:` marker.

- [x] Step 1: failing test → Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `feat(agent): persona prompt block — registry personas become real system prompts`

---

### Task 3: `TeamSubtaskState` on the task model + `onTeamProgress`

**Files:**
- Modify: `lib/features/ai_assistant/models/background_task.dart`
- Modify: `lib/features/ai_assistant/services/background_agent_queue.dart`
- Test: extend `test/features/ai_assistant/background_task_test.dart` + `background_agent_queue_test.dart` (fakes updated compile-driven for the new required callback)

**Interfaces (produced):**

```dart
enum TeamSubtaskStatus { pending, running, done, failed }

class TeamSubtaskState {
  final String title;
  final String agentId;
  final TeamSubtaskStatus status;
  const TeamSubtaskState({required this.title, required this.agentId, this.status = TeamSubtaskStatus.pending});
  TeamSubtaskState copyWith({TeamSubtaskStatus? status});
  Map<String, dynamic> toJson(); // {'title','agentId','status': status.name}
  factory TeamSubtaskState.fromJson(Map<String, dynamic> json); // unknown status → pending
}
```

`BackgroundTask` gains `final List<TeamSubtaskState>? teamSubtasks;` — constructor param, `copyWith` (with a `clearTeam`-free simple `teamSubtasks ?? this.teamSubtasks`), `toJson` (omit when null), `fromJson` (absent/malformed → null, per-entry tolerant).

`BackgroundRunFn` gains `required void Function(List<TeamSubtaskState> subtasks) onTeamProgress`; in `_runOne` the queue implements it like `onStep`: `_replace(_find(task.id)!.copyWith(teamSubtasks: subtasks)); _persist();`.

**Test behavior:** JSON round-trip with and without teamSubtasks; malformed entries skipped; queue: a run fn calling `onTeamProgress` mid-run → `state.tasks.single.teamSubtasks` updated and persisted via the fake store.

- [x] Step 1: failing tests → Step 2: implement (fix all BackgroundRunFn fakes) → PASS + analyze clean
- [x] Step 3: commit `feat(team): subtask progress on BackgroundTask — persisted, live via onTeamProgress`

---

### Task 4: `parentTaskId` in `RunMeta` → `partOf` edge

**Files:**
- Modify: `lib/features/ai_assistant/knowledge/graph_recorder.dart` (`RunMeta` gains `final String? parentTaskId;`; in `recordRun`, when set, `graph.addEdge(GraphEdge(from: taskId, to: meta.parentTaskId!, relation: EdgeRelation.partOf))` — check `GraphEdge`/`addEdge`'s real constructor shape in `knowledge_graph.dart` first)
- Test: extend `test/features/ai_assistant/graph_recorder_meta_test.dart`

**Test behavior:** record with `parentTaskId` → a `partOf` edge exists from subtask node to parent node; without → no `partOf` edges.

- [x] Step 1: failing test → Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `feat(knowledge): partOf edges — subtask runs link to their parent team run`

---

### Task 5: `TeamOrchestrator.execute` + provider wiring

**Files:**
- Modify: `lib/features/ai_assistant/services/team_orchestrator.dart` (add the executor)
- Modify: `lib/features/ai_assistant/controllers/background_agents_provider.dart`
- Test: `test/features/ai_assistant/team_orchestrator_test.dart` (new) + extend `background_agents_recording_test.dart`

**Interfaces (produced):**

```dart
/// Builds the per-subtask runner. Injected so tests script the whole flow with
/// fakes: (personaPrompt) → a runner whose chat is under test control.
typedef SubtaskRunnerFactory = AgenticRunner Function(String? personaPrompt);

class TeamOrchestrator {
  final TeamPlanner planner;
  final AgentRegistry registry;
  final SubtaskRunnerFactory buildRunner;
  /// Called after each subtask finishes, for observability (recordRun+partOf).
  final void Function(String subtaskId, String prompt, List<AgentStep> steps, RunMeta meta)? onSubtaskRecorded;

  Future<AgentRunResult> execute(
    BackgroundTask task, {
    required void Function(AgentStep) onStep,
    required bool Function() shouldContinue,
    required CancellationSignal signal,
    required void Function(List<TeamSubtaskState>) onTeamProgress,
  });
}
```

**`execute` behavior (the heart — follow exactly):**
1. `worthPlanning(task.prompt)` false → `buildRunner(null).run(prompt, …)` (single, as today) and return it.
2. `planner.plan(...)` → `!isTeam` → same single path.
3. Team: emit initial `onTeamProgress` (all pending). For index i in subtasks:
   - if `signal.isCancelled || !shouldContinue()` → break (rest stay pending);
   - mark i `running` (emit progress);
   - persona = registry profile for `agentId` → `'${p.systemPrompt}\nStay within: ${p.allowedPaths.join(', ')}'` (null profile → null persona);
   - subtask prompt = when i>0, `'CONTESTO DAI PASSI PRECEDENTI:\n' + prior lines ('- <title>: <summary-or-error, truncated 200>') + '\n\nTASK:\n' + sub.prompt`, else just sub.prompt;
   - `buildRunner(persona).run(subPrompt, onStep: onStep, shouldContinue: shouldContinue, signal: signal)` inside try/catch — success: mark `done` (a result with `completed=false` still counts `done` but its context line says "incompleto"); catch: mark `failed`, context line = error, continue to next subtask;
   - `onSubtaskRecorded?.call('${task.id}/sub-$i', sub.prompt, steps, RunMeta(outcome: failed ? 'failed' : 'completed', source: 'team', parentTaskId: task.id, startedAt/durationMs measured here, iterations/tokens from the sub result, planMode: task.planMode, project: task.projectPath, summary: …))`;
4. Synthesis (skip when cancelled): one `planner.chat`-style no-tools call summarizing the per-subtask outcome lines into a short final summary; on error fall back to joining the outcome lines.
5. Return aggregated `AgentRunResult(steps: all steps, completed: every subtask done && none failed && not cancelled, iterations: sum, promptTokens/completionTokens: null-aware sums, summary: synthesis)`.

**Provider wiring** (`background_agents_provider.dart`): construct the orchestrator inside the provider (planner chat = the same `ollama`-backed closure shape used by `buildAgenticRunner` — extract or replicate the message-mapping closure; `buildRunner: (persona) => buildAgenticRunner(ollama: ollama, projectPath: task.projectPath, planMode: task.planMode, personaPrompt: persona)`; `onSubtaskRecorded` → `recordRun`). The queue's `run:` closure keeps the availability check, then delegates to `orchestrator.execute(...)` passing the new `onTeamProgress` through.

**Test behavior (scripted fake transport — a queue of canned replies):**
1. Simple prompt (prefilter) → exactly 1 chat sequence, no planner call, single result.
2. Team plan with 2 subtasks → chat receives planner call, then subtask 1, then subtask 2 (assert order and that subtask 2's prompt contains subtask 1's summary line), then synthesis; result aggregates iterations; progress emissions pending→running→done per subtask.
3. Subtask 1 throws → marked failed, subtask 2 still runs and its context mentions the failure; result `completed=false`.
4. Cancel after subtask 1 → subtask 2 stays pending, no synthesis call.
5. `onSubtaskRecorded` got ids `<id>/sub-0`, `<id>/sub-1` with `parentTaskId` set and `source 'team'`.

- [x] Step 1: failing tests → Step 2: implement + wire provider (fix fakes compile-driven) → `flutter test test/features/ai_assistant/` PASS + analyze clean
- [x] Step 3: commit `feat(team): TeamOrchestrator — planner→personas→synthesis on the background queue`

---

### Task 6: Panel checklist UI

**Files:**
- Modify: `lib/features/ai_assistant/widgets/agents/background_agents_panel.dart`
- Test: extend `test/features/ai_assistant/background_agents_panel_test.dart`

**Behavior:** in `_BackgroundTaskTile`, when `task.teamSubtasks != null`, render under the subtitle one compact row per subtask: status glyph (pending `Icons.radio_button_unchecked` gray / running 10px spinner / done `Icons.check_circle` green / failed `Icons.cancel` red), title (ellipsis), small agent-id chip (reuse `_pill`-style, `AppColors.systemBlue`). Follow the tile's existing spacing/type scale.

**Test behavior:** a task with 3 subtasks (done/running/pending) renders 3 rows with the right glyphs; a task without teamSubtasks renders no checklist.

- [x] Step 1: failing test → Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `feat(team): subtask checklist in the Background Agents panel`

---

### Task 7: Full verification (orchestrator's task — skip)

- [ ] `flutter analyze` clean; full `flutter test`; `flutter build linux --debug`.
