# Agent Run Observability v1 — Design

> **Date**: 2026-07-23
> **Status**: Approved by user ("ok procedi")
> **Branch**: `feat/run-observability`

## Problem

Agent runs leave almost no trace. The knowledge graph records only
`task → wrote file / ran command` for successful steps — no duration, outcome,
iterations, tokens, failures; failed and cancelled runs are invisible. Metrics
(GPU / tok-s) are live-only and disconnected from runs. The graph UI is a
static constellation with no search or drill-down. Grafana integration is a
working external link (`localhost:3001/d/llm-locale-r9700`, running in the
user's Docker stack) and stays untouched in v1.

## Decision

**The knowledge graph is the observability source of truth.** No new store:
enrich what `recordRun` writes, and build the UI on top of it.
(Rejected: a separate run-history store — duplicates truth; SQLite migration —
deferred, already noted as v2 in the background-agents spec.)

## Goals (v1)

1. Every finished agent run — inline and background, **including failed,
   stopped, and cancelled** — is recorded with rich metadata.
2. Token usage per run captured when the backend reports it.
3. Graph pruning so the file cannot grow unbounded.
4. A "Agent Runs" screen: run list + per-run drill-down.
5. Interactive graph screen: node search filter; tapping a task node opens
   that run's drill-down.

## Non-goals (v2+)

- Prometheus export / Grafana provisioning in-repo (the external link stays).
- SQLite persistence; time-series metric history.
- Multi-agent orchestration observability.

## Design

### 1. Token usage from the LLM

- `OllamaService` gains a small `Usage` value class
  (`{int? promptTokens, int? completionTokens}`) and a `Usage? lastUsage`
  field, updated inside `chat()` from the OpenAI-compatible response's
  `usage` map (`prompt_tokens` / `completion_tokens`); null when absent.
  Non-breaking: `chat()` still returns `String`.
- `AgentChat` (in `agentic_runner.dart`) changes return type from
  `Future<String>` to `Future<AgentChatReply>` where
  `AgentChatReply { String text; int? promptTokens; int? completionTokens; }`.
  `AgenticRunner` accumulates per-call usage into new nullable totals on
  `AgentRunResult` (`promptTokens`, `completionTokens` — null when never
  reported). The `buildAgenticRunner` closure builds the reply from the chat
  content + `ollama.lastUsage` right after its own call.
- Existing test fakes updated compile-driven (same approach as the
  CancellationSignal change).

### 2. Run metadata (`RunMeta`) and enriched recorder

New value class (in `knowledge/graph_recorder.dart` or a sibling model file):

```dart
class RunMeta {
  final String outcome;        // 'completed' | 'stopped' | 'failed' | 'cancelled' | 'interrupted'
  final DateTime startedAt;
  final int durationMs;
  final int iterations;
  final String source;         // 'inline' | 'background'
  final String? project;       // project path (or null = sandbox)
  final bool planMode;
  final int? promptTokens;
  final int? completionTokens;
  final String? summary;       // done-summary or error text
}
```

`GraphRecorder.record` / `KnowledgeGraphController.recordRun` gain an optional
`RunMeta? meta` parameter (backward compatible). When present, the task node's
`props` get: `outcome`, `startedAt` (ISO-8601), `durationMs`, `iterations`,
`steps` (step count), `failedSteps` (count of `ToolResult.ok == false` across
steps — computed by the recorder), `source`, `project`, `planMode`,
`promptTokens`, `completionTokens`, `summary`. Artifact recording (wrote/ran
edges) unchanged.

**Callers:**

- **Inline** — `AiChatController.sendAgentTask` captures `startedAt`, builds
  `RunMeta` from the `AgentRunResult` + `signal.isCancelled`
  (outcome: cancelled→`stopped`, else completed→`completed`, else `stopped`;
  a thrown error → `failed` with the error as summary; error-path recording
  happens in the catch block with empty steps). `onAgentRun` callback signature
  extends to `(taskId, request, steps, RunMeta meta)`; the provider wiring
  passes `ref.read(activeProjectProvider)` as `project`.
- **Background** — the queue's `onCompleted` extends to
  `(taskId, prompt, steps, AgentRunResult result)` so the provider can build a
  full `RunMeta` (timing from the task record; outcome `completed`).
  Non-completed terminal states (failed / cancelled / interrupted) are recorded
  from the existing `onFinished(BackgroundTask)` hook with **meta only, no
  artifact edges** (steps aren't retained there) — provider guards so a
  `completed` task is not double-recorded (onCompleted already did it).

### 3. Pruning

After each `recordRun`, `KnowledgeGraphController` prunes:
- keep the **200 newest task nodes** (by `startedAt` prop; nodes without it
  count as oldest, insertion order as tiebreak); drop older task nodes and all
  their edges;
- then drop **orphaned artifact nodes** (file/command nodes with no remaining
  edges).
Cap constant `maxTaskNodes = 200` on the controller, injectable for tests.

### 4. "Agent Runs" screen

- Derived provider `agentRunsProvider` (in `knowledge/`): maps the graph's
  task nodes (with `outcome` prop) to a sorted list (newest first) of
  `AgentRunInfo` view models; nodes without new props still appear with
  nulls (legacy runs render "—").
- New screen `AgentRunsScreen` (HUD style, like `knowledge_graph_screen.dart`):
  list rows — outcome icon+color (reuse the status colors from
  `background_agents_panel.dart`), prompt (2-line ellipsis), relative time,
  duration, steps, project name, source chip (inline/background).
- Tapping a row opens a **run detail bottom sheet**: outcome, timing,
  iterations, tokens (when present), files written and commands run (from the
  task node's `wrote`/`ran` neighbors), summary/error.
- Route `AppRoutes.agentRuns = '/agent-runs'` wired in `route_generator.dart` /
  `app_routes.dart` following the knowledge-graph route's pattern.
- Entry points: an icon button in the knowledge-graph screen header and one in
  the `BackgroundAgentsPanel` header.

### 5. Interactive graph screen

- `knowledge_graph_screen.dart` gains a search `TextField` (HUD style) that
  filters nodes by case-insensitive label substring; `GraphConstellation`
  gains a `Set<String>? visibleNodeIds` (null = all) — filtered-out nodes and
  their edges are not painted.
- `onNodeTap` (already supported by `GraphConstellation`) is wired: tapping a
  **task** node opens the same run-detail bottom sheet as the Runs screen
  (shared widget); other node types show a small info sheet (label, type,
  edges count).

## Error handling

- Recorder and pruning are best-effort: exceptions are caught and logged via
  `debugPrint`; a recording failure never affects the run result or the UI.
- Legacy task nodes (no new props) render with "—" placeholders everywhere.
- `usage` absent from the backend → token fields null → hidden in UI.

## Testing

- `OllamaService`: parses `usage` into `lastUsage`; absent → null.
- `AgenticRunner`: accumulates tokens across calls into `AgentRunResult`.
- Recorder: meta props on task node; `failedSteps` counted; meta-only record
  (no steps) creates task node without artifact edges.
- Controller: pruning (201st run drops the oldest; orphaned artifacts
  removed; shared artifacts with remaining edges kept).
- Inline + background wiring: outcome mapping (completed / stopped / failed /
  cancelled), no double-record for completed background tasks.
- `agentRunsProvider`: sorting, legacy-node tolerance.
- Widget tests: Runs screen renders rows and opens detail sheet; graph search
  filters; task-node tap opens detail.
- Gate: `flutter analyze` clean, full `flutter test` green.

## Files touched (expected)

| File | Change |
|---|---|
| `lib/core/services/ollama_service.dart` | `Usage`, `lastUsage` |
| `lib/features/ai_assistant/services/agentic_runner.dart` | `AgentChatReply`, token totals on `AgentRunResult` |
| `lib/features/ai_assistant/knowledge/graph_recorder.dart` | `RunMeta`, enriched props, failedSteps |
| `lib/features/ai_assistant/knowledge/knowledge_graph_controller.dart` | meta param, pruning |
| `lib/features/ai_assistant/knowledge/agent_runs_provider.dart` | new — `AgentRunInfo` + provider |
| `lib/features/ai_assistant/controllers/ai_chat_controller.dart` | RunMeta wiring (inline), onAgentRun signature |
| `lib/features/ai_assistant/services/background_agent_queue.dart` | `onCompleted` gains result |
| `lib/features/ai_assistant/controllers/background_agents_provider.dart` | RunMeta wiring (background + onFinished) |
| `lib/features/ai_assistant/knowledge/knowledge_graph_screen.dart` | search + node tap |
| `lib/features/ai_assistant/knowledge/knowledge_graph_view.dart` | `visibleNodeIds` |
| `lib/features/ai_assistant/screens/agent_runs_screen.dart` | new screen + detail sheet |
| `lib/routes/…` | new route |
| `lib/features/ai_assistant/widgets/agents/background_agents_panel.dart` | Runs entry point |
| `test/…` | new/extended tests |
