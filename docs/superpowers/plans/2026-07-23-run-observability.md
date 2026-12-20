# Agent Run Observability v1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Record every agent run (inline + background, all outcomes) into the knowledge graph with rich metadata, cap graph growth, and add a Runs screen + interactive graph UI.

**Architecture:** The knowledge graph (`lib/features/ai_assistant/knowledge/`) becomes the observability source of truth. `AgentChat` returns a reply object carrying token usage; `AgenticRunner` accumulates totals into `AgentRunResult`; a new `RunMeta` flows from both run paths into `GraphRecorder`, which enriches the task node's `props`. UI reads task nodes via a derived provider.

**Tech Stack:** Flutter/Dart, Riverpod 2.x, existing HUD design (`HudTheme`, glass style), no new dependencies.

## Global Constraints

- Spec: `docs/superpowers/specs/2026-07-23-run-observability-design.md` — read it first; it defines `RunMeta` fields, outcome strings (`completed|stopped|failed|cancelled|interrupted`), pruning rules (200 task nodes, orphan artifact cleanup), and UI scope.
- No locked files are touched in this feature. No new pub dependencies.
- Recording/pruning is best-effort: never let it throw into a run path (wrap, `debugPrint`).
- Legacy task nodes (without new props) must render with "—" placeholders — never crash on missing props.
- Every task: write failing test → verify fail → implement → verify pass → `flutter analyze` clean → commit. Commit messages end with `Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>`.
- The plan gives exact interfaces and key logic; ADAPT test-helper shapes to the conventions already in each existing test file (read it before writing).

---

### Task 1: OllamaService — `Usage` + `lastUsage`

**Files:**
- Modify: `lib/core/services/ollama_service.dart`
- Test: extend `test/core/services/` (new file `ollama_service_usage_test.dart`)

**Interfaces (produced):**

```dart
/// Token usage reported by the backend for the last chat call, when present.
class Usage {
  final int? promptTokens;
  final int? completionTokens;
  const Usage({this.promptTokens, this.completionTokens});
}
```

`OllamaService` gains `Usage? lastUsage` (null until a response carries a `usage` map). In `chat()`, right after `_extractContent` succeeds, parse `response.data['usage']` (Map with `prompt_tokens` / `completion_tokens`, both optional ints) into `lastUsage`; set `lastUsage = null` when the key is absent/malformed. `chat()` still returns `String`.

**Test behavior (write with a local `HttpServer` returning a canned chat-completions JSON, same pattern as `ollama_service_failover_test.dart`):**
1. Response with `"usage": {"prompt_tokens": 12, "completion_tokens": 34}` → after `chat()`, `service.lastUsage!.promptTokens == 12`, `completionTokens == 34`.
2. Response without `usage` → `lastUsage == null` (even if a previous call set it).

- [x] Step 1: failing test → run → COMPILE ERROR
- [x] Step 2: implement → tests PASS, `flutter test test/core/services/` all PASS
- [x] Step 3: commit `feat(ollama): expose per-call token usage (lastUsage)`

---

### Task 2: `AgentChatReply` + token totals in the runner

**Files:**
- Modify: `lib/features/ai_assistant/services/agentic_runner.dart`
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (closure in `buildAgenticRunner`)
- Modify (compile-driven): every test fake implementing `AgentChat` (`agentic_runner_test.dart`, `ai_chat_agent_task_test.dart`, `ai_chat_controller_stop_test.dart`, queue/panel test fakes if they build runners)

**Interfaces (produced):**

```dart
/// One model reply plus the token usage the backend reported for it.
class AgentChatReply {
  final String text;
  final int? promptTokens;
  final int? completionTokens;
  const AgentChatReply(this.text, {this.promptTokens, this.completionTokens});
}

typedef AgentChat =
    Future<AgentChatReply> Function(
      List<AgentTurn> conversation, {
      CancellationSignal? signal,
    });
```

`AgentRunResult` gains `final int? promptTokens;` and `final int? completionTokens;` (constructor named, default null). In `run()`, accumulate per-call values into local nullable sums (`null + never-reported` stays null; any reported value initializes the sum at 0 then adds), and pass them to the final `AgentRunResult`. `_chatSafe` now returns `AgentChatReply`; the loop uses `reply.text` where it used `reply`.

`buildAgenticRunner`'s chat closure: after `await ollama.chat(...)` returns `content`, build `AgentChatReply(content, promptTokens: ollama.lastUsage?.promptTokens, completionTokens: ollama.lastUsage?.completionTokens)`.

**Test behavior (append to `agentic_runner_test.dart`):**
1. A fake chat returning replies with usage (10/5 then 20/7) over a 2-iteration run → result `promptTokens == 30`, `completionTokens == 12`.
2. Fakes that never report usage → both totals null.
Update all existing fakes mechanically: `(conv, {signal}) async => 'x'` → `(conv, {signal}) async => const AgentChatReply('x')`.

- [x] Step 1: failing tests → COMPILE ERROR
- [x] Step 2: implement + fix all fakes → `flutter test test/features/ai_assistant/` all PASS, analyze clean
- [x] Step 3: commit `feat(agent): AgentChatReply — per-run token totals on AgentRunResult`

---

### Task 3: `RunMeta` + enriched recorder

**Files:**
- Modify: `lib/features/ai_assistant/knowledge/graph_recorder.dart`
- Modify: `lib/features/ai_assistant/knowledge/knowledge_graph_controller.dart`
- Test: extend the existing recorder/controller tests under `test/features/ai_assistant/` (find them with `ls test/features/ai_assistant | grep -i graph`; create `graph_recorder_meta_test.dart` if none fits)

**Interfaces (produced)** — in `graph_recorder.dart`:

```dart
/// Metadata of one finished agent run, attached to its task node's props.
class RunMeta {
  final String outcome; // completed | stopped | failed | cancelled | interrupted
  final DateTime startedAt;
  final int durationMs;
  final int iterations;
  final String source; // inline | background
  final String? project;
  final bool planMode;
  final int? promptTokens;
  final int? completionTokens;
  final String? summary;
  const RunMeta({
    required this.outcome,
    required this.startedAt,
    required this.durationMs,
    required this.iterations,
    required this.source,
    required this.planMode,
    this.project,
    this.promptTokens,
    this.completionTokens,
    this.summary,
  });
}
```

`GraphRecorder.record(...)` and `KnowledgeGraphController.recordRun(taskId, request, steps, {RunMeta? meta})` gain the optional meta. When meta != null the task node props include:
`outcome`, `startedAt` (ISO-8601 string), `durationMs`, `iterations`, `steps` (steps.length), `failedSteps` (count of results with `ok == false` across all steps — computed here), `source`, `planMode`, and when non-null `project`, `promptTokens`, `completionTokens`, `summary`. Artifact edges (wrote/ran, successful only) unchanged. A meta-only call with `steps: const []` creates the task node with props and no artifact edges.

`recordRun` wraps its body in try/catch (`debugPrint('[knowledge] record failed: $e')`).

**Test behavior:**
1. Record with meta → task node props contain outcome/durationMs/iterations/steps/failedSteps/source/startedAt (ISO string), tokens.
2. Steps containing a failed ToolResult → `failedSteps` counts it, and no artifact edge for the failed write.
3. Meta-only record (empty steps, outcome `failed`) → task node exists, zero outgoing edges.
4. `recordRun` without meta behaves exactly as before (props unchanged).

- [x] Step 1: failing tests → Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `feat(knowledge): RunMeta — task nodes carry outcome, timing, tokens, failures`

---

### Task 4: Pruning

**Files:**
- Modify: `lib/features/ai_assistant/knowledge/knowledge_graph_controller.dart` (and `knowledge_graph.dart` if a helper fits better there)
- Test: extend controller test / new `knowledge_graph_pruning_test.dart`

**Behavior (produced):** controller field `final int maxTaskNodes;` (default 200, constructor-injectable). After every `recordRun`, prune:
1. Task nodes sorted newest-first by `startedAt` prop (missing prop ⇒ oldest; ties by map insertion order). Keep the first `maxTaskNodes`; remove the rest AND every edge whose `from` or `to` is a removed node.
2. Remove artifact nodes (any non-task node) left with zero edges referencing them.

**Test behavior (use `maxTaskNodes: 2` for cheap tests):**
1. Record 3 runs → oldest task node gone, its edges gone.
2. A file node shared by a surviving run keeps existing; a file node only referenced by the pruned run is removed.

- [x] Step 1: failing tests → Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `feat(knowledge): cap graph at 200 runs, drop orphaned artifacts`

---

### Task 5: Wiring — inline + background record everything

**Files:**
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart`
- Modify: `lib/features/ai_assistant/services/background_agent_queue.dart`
- Modify: `lib/features/ai_assistant/controllers/background_agents_provider.dart`
- Test: extend `ai_chat_agent_task_test.dart` (or the stop test) + `background_agent_queue_test.dart` + a provider-level wiring test if conventions allow

**Interfaces (changed):**
- Controller: `onAgentRun` field type becomes `void Function(String taskId, String request, List<AgentStep> steps, RunMeta meta)?`. In `sendAgentTask`: capture `final startedAt = DateTime.now();` before the run; on the success path build `RunMeta` with outcome = `signal.isCancelled ? 'stopped' : (result.completed ? 'completed' : 'stopped')`, iterations/tokens from result, `source: 'inline'`, `summary: result.summary`. In the catch path call `onAgentRun` with `steps: const []`, outcome `'failed'`, `summary: e.toString()`. For `planMode`/`project` the controller gets two new injected fields (same pattern as its existing `rulesBlock`): `final bool Function()? isPlanMode;` and `final String? Function()? activeProject;` — wired in the provider as `() => ref.read(agentModeProvider) == AgentMode.plan` and `() => ref.read(activeProjectProvider)`. Controller fills `RunMeta.planMode`/`project` from them (false/null when absent).
- Queue: `onCompleted` type becomes `void Function(BackgroundTask task, List<AgentStep> steps, AgentRunResult result)?` — `_runOne` passes the FINAL task record (after `_replace`, via `_find(task.id)!`) so it carries `startedAt`/`finishedAt`, plus the steps and result.
- Provider (`background_agents_provider.dart`):
  - `onCompleted`: build `RunMeta` (outcome `'completed'`, `startedAt: task.startedAt ?? task.createdAt`, `durationMs` from startedAt→finishedAt, iterations/tokens from result, `source: 'background'`, `project: task.projectPath`, `planMode: task.planMode`, `summary: result.summary`) → `recordRun(task.id, task.prompt, steps, meta: meta)`.
  - `onFinished`: for `status != completed` build meta-only record: outcome = task.status name (`failed|cancelled|interrupted`), timing from `task.startedAt/finishedAt` (fallback `createdAt`), `iterations: task.iterations`, `source: 'background'`, `summary: task.error ?? task.summary`, empty steps. Keep the existing notification call; guard `completed` (no double record).

**Test behavior:**
1. Inline: after a successful `sendAgentTask`, the captured `onAgentRun` got meta with outcome `completed`, `source: 'inline'`, sane durationMs ≥ 0.
2. Inline stop: cancelled run records outcome `stopped`.
3. Inline failure: runner throwing → `onAgentRun` called with empty steps + outcome `failed`.
4. Queue: `onCompleted` receives the `AgentRunResult`; a cancelled task does NOT fire `onCompleted` but its `onFinished` task record has status cancelled (existing behavior — the graph write happens in the provider, so the queue test just asserts callbacks).

- [x] Step 1: failing tests → Step 2: implement (update existing fakes compile-driven) → all ai_assistant tests PASS + analyze clean
- [x] Step 3: commit `feat(observability): every run — inline/background, any outcome — lands in the knowledge graph`

---

### Task 6: `agentRunsProvider` + Agent Runs screen + route + entry points

**Files:**
- Create: `lib/features/ai_assistant/knowledge/agent_runs_provider.dart`
- Create: `lib/features/ai_assistant/screens/agent_runs_screen.dart` (screen + run-detail bottom sheet widget `showRunDetailSheet(BuildContext, WidgetRef, String taskNodeId)` — the sheet is reused by Task 7)
- Modify: `lib/routes/app_routes.dart` + `lib/routes/route_generator.dart` (route `/agent-runs`, follow the knowledge-graph route pattern exactly)
- Modify: `lib/features/ai_assistant/knowledge/knowledge_graph_screen.dart` (header icon → push route)
- Modify: `lib/features/ai_assistant/widgets/agents/background_agents_panel.dart` (header icon → push route)
- Test: `test/features/ai_assistant/agent_runs_test.dart` (provider + widget)

**Interfaces (produced)** — `agent_runs_provider.dart`:

```dart
/// View model of one recorded run, derived from a task node's props.
class AgentRunInfo {
  final String nodeId;
  final String prompt;        // node label
  final String? outcome;      // null for legacy nodes
  final DateTime? startedAt;
  final int? durationMs;
  final int? iterations;
  final int? steps;
  final int? failedSteps;
  final String? source;
  final String? project;
  final int? promptTokens;
  final int? completionTokens;
  final String? summary;
  // fromNode(GraphNode) factory parsing props defensively (wrong types → null)
}

final agentRunsProvider = Provider<List<AgentRunInfo>>((ref) {
  final graph = ref.watch(knowledgeGraphProvider);
  // task nodes → AgentRunInfo, sorted newest first (null startedAt last)
});
```

**Screen:** HUD scaffold like `knowledge_graph_screen.dart` (reuse its app-bar/back pattern). Body: `ListView` of rows — outcome icon+color (map: completed→green check, stopped→orange pause, failed→red error, cancelled→gray block, interrupted→orange pause, null→gray dash; reuse `AppColors.system*`), prompt (2 lines), subtitle `«durata • N step (M falliti) • progetto • source»` with "—" for nulls, trailing relative time. Tap → `showRunDetailSheet`: bottom sheet (same visual container pattern as `_showAgentsPanel` in `dashboard_screen.dart`) listing outcome, started/duration, iterations, tokens (row hidden when both null), files written and commands run (from `graph.neighbors(nodeId)` filtering `wrote`/`ran` edges), summary/error text.

**Test behavior:**
1. Provider: two task nodes (one legacy without props) → both mapped, order newest-first, legacy has null outcome.
2. Widget: pump screen with an overridden graph provider → rows render; tapping a row shows the sheet with files/commands of that run.

- [x] Step 1: failing tests → Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `feat(observability): Agent Runs screen — run history with per-run drill-down`

---

### Task 7: Interactive graph — search + node tap

**Files:**
- Modify: `lib/features/ai_assistant/knowledge/knowledge_graph_view.dart` (`GraphConstellation` gains `Set<String>? visibleNodeIds` — when non-null, skip painting nodes not in the set and edges with a hidden endpoint)
- Modify: `lib/features/ai_assistant/knowledge/knowledge_graph_screen.dart` (HUD-styled search `TextField`; compute visible ids by case-insensitive label substring; wire `onNodeTap`: task node → `showRunDetailSheet` from Task 6; other nodes → simple info sheet with label/type/edge count)
- Test: `test/features/ai_assistant/knowledge_graph_interaction_test.dart`

**Test behavior:**
1. Search "main" hides nodes whose label lacks it (assert via widget predicate on rendered node chips).
2. Tap a task node chip → run detail sheet appears.

- [x] Step 1: failing tests → Step 2: implement → PASS + analyze clean
- [x] Step 3: commit `feat(knowledge): graph search filter + tap-through to run details`

---

### Task 8: Full verification (run by the orchestrator, not the implementer)

- [ ] `flutter analyze` → No issues; `flutter test` full suite green; `flutter build linux --debug` OK.
