# Background Agents v1 — Design

> **Date**: 2026-07-23
> **Status**: Approved (scope + `pubspec.yaml` touch explicitly authorized by the user)
> **Branch**: `feat/background-agents`

## Problem

Agent-mode tasks can already run in the background (`BackgroundAgentQueue`,
single sequential worker, JSON persistence, cancel/retry/dismiss), but the
feature is effectively invisible and fragile:

1. The badge and panel are mounted only inside
   `lib/features/dashboard/screens/project_detail_screen.dart` — navigate
   anywhere else and running tasks disappear from view.
2. The queue provider is lazy-initialized: `restore()` (which loads
   `background_tasks.json` and marks mid-flight tasks `interrupted`) only runs
   when something first watches the provider.
3. Cancellation is cooperative-only between iterations:
   `OllamaService.chat()` has no Dio `CancelToken`, so an in-flight model call
   cannot be aborted. Inline (non-background) agent runs pass no
   `shouldContinue` at all and cannot be cancelled.
4. Completion/failure is not surfaced when the user is elsewhere — no
   notifications of any kind.

## Goals (v1)

- Background agents visible and controllable from **anywhere** in the app.
- Queue restored eagerly at app startup.
- True cancellation: aborts in-flight inference; inline runs get a Stop button.
- Completion/failure notifications: in-app (activity feed + snackbar) and
  system-level (Linux desktop + Android).

## Non-goals (v2+)

- Parallel workers (single-GPU assumption stays; Ollama serializes anyway).
- SQLite persistence of tasks/step logs (JSON + knowledge graph stay).
- Auto-resume of `interrupted` tasks after restart.

## Design

### 1. Global surfacing in the shell

`DashboardScreen` (`lib/features/dashboard/dashboard_screen.dart`) is the
persistent shell: a `Stack` hosting the tab content, `FloatingBottomBar`, and
`AIChatFAB`. Add to that `Stack` a `Positioned` **`BackgroundAgentsBadge`**
(existing widget) so the active-count pill is visible across all five tabs.

- Badge hidden when there are no active tasks (current behavior preserved).
- Tapping the badge opens **`BackgroundAgentsPanel`** as a modal bottom sheet
  overlay (same presentation pattern as `AIChatOverlay`). The panel widget
  already exists; it is made host-agnostic (no dependency on
  `project_detail_screen` context) and keeps per-task cancel/retry/dismiss.
- `project_detail_screen` keeps its embedded panel (unchanged behavior),
  now sharing the same widget.

### 2. Eager queue init

The shell badge watches `backgroundAgentQueueProvider`, which instantiates the
queue (and runs `restore()`) as soon as the shell builds — i.e. at app startup
right after setup. No separate bootstrap hook needed; the always-mounted shell
is the app-level watcher.

### 3. True cancellation

- `OllamaService.chat()` gains an optional `CancelToken` parameter (Dio native)
  passed through to the HTTP call. Cancellation raises a distinguishable
  `DioException.cancel`, mapped to a new `OllamaCancelledException` (or
  equivalent sentinel) — **not** a generic failure, so failover logic does not
  retry a cancelled request on another backend.
- The `AgentChat` closure built in `buildAgenticRunner()` accepts/propagates
  the token. `AgenticRunner.run()` owns one `CancelToken` per model call and
  exposes cancellation via the existing `shouldContinue()` contract plus a new
  `onCancelRequested` hook: when the queue cancels a task, it both flips
  `shouldContinue` and cancels the current token, so the in-flight request
  aborts immediately.
- Cancelled runs end with status `cancelled` (existing `TaskStatus.cancelled`),
  never `failed`.
- **Inline runs**: `AiChatController.sendAgentTask` gets a cancellation flag
  (`stopAgentTask()` on the controller). The chat panel shows a Stop button
  while an inline agent run is active. Stopping posts a "task stopped" message
  into the chat instead of the final summary.

### 4. Notifications

New `NotificationService` in `lib/core/services/notification_service.dart`:

- **API**: `notifyTaskFinished(BackgroundTask task)` (covers completed /
  failed / cancelled — only completed and failed produce notifications),
  `init()` for plugin setup, injectable/fake-able behind a small abstract
  interface for tests.
- **In-app**: appends an `ActivityEntry` to the global `activityLogProvider`
  and shows a `SnackBar` via a global `scaffoldMessengerKey` registered on the
  `MaterialApp` (new key in `main.dart` — locked file, edit limited to the
  messenger key).
- **System**: `flutter_local_notifications` (Linux + Android initialization).
  `pubspec.yaml` dependency addition — **explicitly authorized**.
- Wiring: `BackgroundAgentQueue` gets an optional `onFinished` callback (it
  already has `onCompleted` for the knowledge graph); the provider wires it to
  `NotificationService`. Inline runs notify only in-app (the user is in the
  chat already; system notification would be noise).
- Best-effort: notification errors are caught and logged, never affect task
  state.

### 5. Testing

- `background_agent_queue_test.dart`: cancel aborts in-flight chat call
  (fake `AgentChat` that hangs until cancelled); cancelled task ends
  `cancelled`, not `failed`; `onFinished` fired with final status.
- `ollama_service` test: `CancelToken` cancels the request; cancellation is not
  retried by failover.
- `ai_chat_controller` test: `stopAgentTask()` halts an inline run.
- Shell test: badge present in `DashboardScreen` stack; opens panel on tap.
- `notification_service_test.dart`: fake plugin, verifies in-app entry +
  system call for completed/failed, silence for cancelled.
- Gate: `flutter analyze` clean, full `flutter test` green.

## Files touched (expected)

| File | Change |
|---|---|
| `lib/features/dashboard/dashboard_screen.dart` | mount badge + panel overlay |
| `lib/features/ai_assistant/widgets/agents/background_agents_panel.dart` | host-agnostic tweaks |
| `lib/core/services/ollama_service.dart` | `CancelToken` support |
| `lib/features/ai_assistant/services/agentic_runner.dart` | token ownership + cancel hook |
| `lib/features/ai_assistant/services/background_agent_queue.dart` | in-flight cancel, `onFinished` |
| `lib/features/ai_assistant/controllers/ai_chat_controller.dart` | inline stop, wiring |
| `lib/features/ai_assistant/controllers/background_agents_provider.dart` | notification wiring |
| `lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart` | Stop button |
| `lib/core/services/notification_service.dart` | new |
| `lib/main.dart` 🔒 | `scaffoldMessengerKey` + notification init (authorized) |
| `pubspec.yaml` 🔒 | add `flutter_local_notifications` (authorized) |
| `test/…` | new/extended tests |
