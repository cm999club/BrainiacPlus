# Multi-Agent Orchestration v1 ("Team Runs") — Design

> **Date**: 2026-07-23
> **Status**: Approved by user ("ok procedi")
> **Branch**: `feat/team-orchestration`

## Problem

BrainiacPlus has 12 agent personas in `AgentRegistry` whose `systemPrompt`s are
never used, a heuristic-only verification pipeline, and a single `AgenticRunner`
that swallows every prompt whole. There is no decomposition: a big task ("build
X, then test it, then document it") runs as one monolithic loop with one
generic prompt. The goal: real orchestration — a planner decomposes a task into
subtasks, each executed by a specialized persona, results aggregated — while
respecting the single-GPU constraint (strictly sequential inference).

## Decisions (from brainstorming)

- **Shape**: planner → sequential workers → synthesis ("team run").
- **Trigger**: fully automatic — no new UI toggle. The planner decides whether
  a task deserves decomposition.
- **Scope of the automatism**: background agent tasks only. Inline runs stay
  single-agent (an extra LLM triage call before every interactive message
  would cost minutes on DS4). A free heuristic prefilter skips the planner
  call even in background for trivially simple prompts.
- **No queue restructuring**: the parent task remains ONE `BackgroundTask`;
  the team-ness lives inside the injected run function.

## Design

### 1. Planner (`lib/features/ai_assistant/services/team_orchestrator.dart`, new)

Value types:

```dart
class TeamSubtask {
  final String title;     // short human label, shown in the checklist
  final String prompt;    // full instruction for the worker
  final String agentId;   // registry profile id; unknown ids → 'ai_assistant'
}

class TeamPlan {
  final List<TeamSubtask> subtasks; // empty ⇒ mode "single"
  bool get isTeam => subtasks.isNotEmpty;
}
```

`TeamPlanner` (injectable `AgentChat`-style transport for tests):

- **Prefilter** `static bool worthPlanning(String prompt)` — false for prompts
  that are short (< 120 chars) AND single-sentence (no `\n`, at most one of
  `.`/`;`/` e poi `/` then `/` and `/` dopo`). False ⇒ no planner call.
- **Plan call**: one LLM call. System prompt: the task, the agent roster
  (id + name + description of the 12 registry profiles), the instruction to
  reply ONLY with JSON — `{"mode":"single"}` when one agent suffices, or
  `{"mode":"team","subtasks":[{"title","prompt","agentId"}]}` with **2–4**
  subtasks, ordered, self-contained prompts.
- **Parsing is defensive**: accepts a ` ```json ` fence or raw JSON; anything
  malformed, empty, single-mode, 0-or-1 subtasks, or >4 subtasks (truncate to
  4) degrades gracefully — malformed/single ⇒ `TeamPlan(subtasks: const [])`.
  A planner transport exception ⇒ single mode. Never throws to the caller.

### 2. Persona prompts

`buildAgenticRunner` gains optional `String? personaPrompt`; when set it is
appended to the runner's system prompt as a `PERSONA:` block. The persona text
comes from the registry profile: `systemPrompt` plus its `allowedPaths` as
guidance ("stay within these paths"). Hard enforcement of paths stays where it
is today (executor sandbox + guardrails at enqueue).

### 3. Team execution inside the background run function

In `background_agents_provider.dart`, the queue's `run:` closure becomes a
call into `TeamOrchestrator.execute(task, …)` which:

1. If `!worthPlanning(prompt)` → single run exactly as today.
2. Else planner call. `mode single` → single run as today.
3. `mode team` →
   - update the task's `teamSubtasks` (all `pending`, first `running`) via a
     new queue callback (see §4);
   - for each subtask, in order: build a runner with the assigned persona and
     a **carried context** block prepended to the subtask prompt
     (`CONTESTO DAI PASSI PRECEDENTI:` + per-subtask one-line results:
     title → summary-or-error, truncated); run it with the SAME
     `CancellationSignal` and `shouldContinue`; mark the subtask
     `done`/`failed`; a failed subtask does NOT abort the team — later
     subtasks see the failure in their context;
   - cancellation between/within subtasks stops the loop immediately
     (remaining subtasks stay `pending`);
   - **synthesis**: final short LLM call (no tools) summarizing what was done
     across subtasks → becomes the parent `AgentRunResult.summary`;
   - the returned `AgentRunResult` aggregates: all steps concatenated,
     `completed` = every subtask completed, iterations and token totals
     summed.
4. Per-subtask observability: after each subtask, `recordRun` with
   `RunMeta(source: 'team', …)` for the subtask id
   (`'$parentId/sub-$index'`) plus a `partOf` edge subtask-task-node →
   parent-task-node (relation exists in `EdgeRelation`, currently unused —
   the recorder gains the ability to add it when meta carries a
   `parentTaskId`). The parent task is recorded at the end by the existing
   provider wiring, unchanged.

### 4. Queue & model changes (minimal)

- `BackgroundTask` gains `final List<TeamSubtaskState>? teamSubtasks;`
  (`TeamSubtaskState { title, agentId, status: pending|running|done|failed }`)
  serialized in `toJson`/`fromJson` (tolerant: absent ⇒ null). Null means
  "single run" — UI unchanged for those.
- `BackgroundRunFn` gains a `required void Function(List<TeamSubtaskState>)
  onTeamProgress` callback; the queue applies it via `_replace` (like
  `onStep`) so the panel updates live and the state persists.

### 5. UI

`background_agents_panel.dart`: when `task.teamSubtasks != null`, the tile adds
a compact checklist under the subtitle: one row per subtask — status glyph
(pending ○ / running spinner / done ✓ / failed ✕), title, agent id chip. The
run-detail sheet (Agent Runs screen) needs no change: subtask runs appear as
their own entries via `recordRun`, and the graph shows `partOf` edges.

### 6. Error handling

- Planner failure of any kind ⇒ silent fallback to single mode (log via
  `debugPrint`).
- Subtask failure ⇒ recorded on the subtask, surfaced in the checklist and in
  the carried context. The parent's queue status stays `completed` (the team
  run itself finished), but `AgentRunResult.completed = false` and the
  synthesis summary state the partial success — the same semantics a single
  run has when it stops at `maxIterations`.
- Cancellation ⇒ existing semantics (`cancelled`, never `failed`), remaining
  subtasks `pending`.

## Non-goals (v2+)

- Per-agent model assignment (DS4 + Ollama concurrently); parallel subtasks;
  planner for inline runs; user editing of a proposed plan before execution.

## Testing

- Planner: prefilter cases; JSON in fence/raw; malformed/single/1-subtask/
  >4-subtasks; transport throw ⇒ single.
- Orchestrator: fake transport scripted as planner-reply + N subtask runs +
  synthesis — asserts sequential execution, context carry, aggregation,
  persona prompt reaching each runner, failed-subtask continuation.
- Cancellation mid-team: signal cancelled during subtask 2 of 3 ⇒ loop stops,
  third stays pending, parent cancelled.
- Queue/model: `teamSubtasks` round-trips JSON; `onTeamProgress` updates state.
- Recorder: `partOf` edge written when meta has `parentTaskId`.
- Widget: panel tile renders the checklist states.
- Gate: `flutter analyze` clean, full `flutter test`, linux debug build.

## Files touched (expected)

| File | Change |
|---|---|
| `lib/features/ai_assistant/services/team_orchestrator.dart` | new — planner + team executor |
| `lib/features/ai_assistant/models/background_task.dart` | `teamSubtasks` |
| `lib/features/ai_assistant/services/background_agent_queue.dart` | `onTeamProgress` in `BackgroundRunFn` |
| `lib/features/ai_assistant/controllers/background_agents_provider.dart` | run fn → orchestrator; subtask recordRun wiring |
| `lib/features/ai_assistant/controllers/ai_chat_controller.dart` | `personaPrompt` in `buildAgenticRunner` |
| `lib/features/ai_assistant/knowledge/graph_recorder.dart` | `parentTaskId` in `RunMeta` → `partOf` edge |
| `lib/features/ai_assistant/widgets/agents/background_agents_panel.dart` | subtask checklist |
| `test/…` | new/extended tests |
