# Background Agents — Design (v1)

**Status:** approved 2026-07-20 · **Domain:** `ai_assistant` (+ dashboard mount) · **Branch:** `feat/background-agents`

## Problem

Today `AiChatController.sendAgentTask()` runs `await runner.run(...)` inline: it blocks
the chat (`isLoading: true`), allows only one task at a time, and ties the run to the
chat UI's lifecycle — navigating away kills it. The user wants to launch long agentic
tasks that keep running in the background while they keep chatting or move around the app.

## Constraint that shapes the design

The local LLM runs on a single GPU — one inference at a time (`InferenceTelemetry.isBusy`).
Truly parallel agents would contend for the one model, so **v1 is a queue drained by a
single worker**, not parallel multi-agent orchestration (that stays a separate future item).

## Decisions (confirmed with user)

1. **Concurrency:** queue + 1 worker (sequential drain).
2. **UI surface:** dockable/resizable/poppable panel in the project workspace + a count badge.
3. **Trigger:** a `Background` toggle in the composer, alongside Chat/Plan/Agent.
4. **Restart policy:** on load, any `running`/`queued` task becomes `interrupted` — work is
   never auto-resumed after a restart (safety: no unrequested autonomous execution). User retries.

## Architecture

All in `lib/features/ai_assistant/`, reusing existing patterns (StateNotifier, the
resizable/floating panel widgets, the `chat_history_store` persistence style).

| Component | File | Role |
|---|---|---|
| `BackgroundTask` (model + `TaskStatus` enum) | `models/background_task.dart` | One run record. Immutable + `copyWith`. |
| `BackgroundAgentQueue` | `services/background_agent_queue.dart` | Core. `StateNotifier<BackgroundQueueState>`. Single worker drains the queue. |
| `BackgroundTaskStore` | `services/background_task_store.dart` | JSON persistence, caps finished tasks (~50). |
| `BackgroundAgentsPanel` | `widgets/agents/background_agents_panel.dart` | Dockable panel + badge; per-task chip, live step count, cancel/retry/dismiss. |

### `BackgroundTask`

Fields: `id` (`bgtask:<ms>`), `prompt`, `projectPath` (nullable — scopes the executor),
`planMode` (bool), `status` (`TaskStatus`), `createdAt`, `startedAt?`, `finishedAt?`,
`stepCount` (int, live), `summary?`, `completed` (bool), `iterations` (int), `error?`.

`enum TaskStatus { queued, running, completed, failed, cancelled, interrupted }`

Steps themselves are not persisted verbatim (they can be large and are already recorded into
the knowledge graph via `onAgentRun`); the task keeps `stepCount` + final `summary`. The live
panel can show step summaries from an in-memory `List<AgentStep>` held only while running.

### `BackgroundAgentQueue` (StateNotifier)

State: `BackgroundQueueState { List<BackgroundTask> tasks, String? activeId }`.

API:
- `Future<String> enqueue(String prompt, {String? projectPath, bool planMode})` → returns task id.
  Runs the safety pipeline guard first; a `blocked` verdict yields a `failed` task, never queues.
- `void cancel(String id)` — queued: remove; running: set a cancel flag (cooperative).
- `void retry(String id)` — re-enqueue a failed/interrupted task as a fresh `queued` task.
- `void dismiss(String id)` — remove a finished task from the list.

Worker (`_drain`): if idle and a `queued` task exists, mark it `running`/`activeId`, build an
`AgenticRunner` (same construction as `agentRunnerProvider`, executor scoped to `projectPath`),
call `run(prompt, onStep: …, shouldContinue: () => !cancelledFor(id))`. On return: set
`completed`/`summary`/`iterations`, status `completed`; call `onAgentRun` to record into the
graph; persist; then pick the next. Exceptions → `failed` with the message; worker continues.

### Runner change (additive, backward-compatible)

`AgenticRunner.run()` gains `bool Function()? shouldContinue`, checked at the top of each
`while` iteration; when it returns `false`, the loop breaks with `completed=false`. Default
`null` = today's behavior. This is the cancel mechanism (an in-flight LLM call can't be killed,
but the loop stops promptly after the current step returns).

### Composer trigger

`chat_input_bar.dart` gains a `Background` toggle next to the mode control. When Agent+Background
is on and the user sends, the controller calls `queue.enqueue(...)` instead of the blocking
`sendAgentTask`, and drops a one-line chat confirmation (`🛰️ Queued as background task <id> —
track it in the Agents panel`). The chat stays free.

### Mount

`project_detail_screen.dart` mounts `BackgroundAgentsPanel` as a dockable panel (reusing the
resizable/floating panel widgets that already host the console and git panels) and shows a badge
with the active+queued count.

## Data flow

```
Composer (Agent+Background) → queue.enqueue(prompt, projectPath, planMode)
  → task=queued → idle worker dequeues → running
  → build AgenticRunner (ollama chat + project-scoped executor)
  → run(onStep→update stepCount+notify, shouldContinue→cancel check)
  → panel re-renders live
  → done → completed+summary → onAgentRun records to knowledge graph → store persists
  → worker dequeues next
```

## Error handling

- Backend unavailable at dequeue → task `failed` (backend-help message); worker continues; Retry available.
- Exception in `run` → `failed` with error text; worker continues.
- Safety pipeline `blocked` → guarded at enqueue; bad requests never enter the queue.
- Cancel → `cancelled` (queued removed; running stops after current step).
- App restart mid-run → `running`/`queued` → `interrupted` on load.

## Testing

- **Queue** (fake runner injected via a runner factory): drains in order; never two runs at once;
  cancel-queued removes; cancel-running stops after the step (via `shouldContinue`); a `failed`
  task does not stall the queue; finished tasks capped.
- **Store**: persist/load round-trip; `running`→`interrupted` on load.
- **Runner**: `shouldContinue=false` stops the loop (added to existing runner tests).
- **Widget**: panel renders queued/running/done states, badge count, cancel button calls the queue.

## Boundaries

- Queue depends only on: a runner factory, the store, and (optionally) the safety orchestrator +
  backend-availability check — no UI deps → fully unit-testable headless.
- Panel depends only on the queue's state.
- Runner change is purely additive (one optional param).

## Files

- NEW `models/background_task.dart`, `services/background_agent_queue.dart`,
  `services/background_task_store.dart`, `widgets/agents/background_agents_panel.dart` + tests.
- EDIT `services/agentic_runner.dart` (+`shouldContinue`), `widgets/chat/chat_input_bar.dart`
  (+toggle), `controllers/ai_chat_controller.dart` (enqueue branch),
  `dashboard/screens/project_detail_screen.dart` (mount panel + badge).

## Out of scope (future)

- Parallel multi-agent orchestration.
- Resuming an interrupted run from its last step.
- Cross-project global agent dashboard.
