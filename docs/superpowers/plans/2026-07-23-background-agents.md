# Background Agents v1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make background agent tasks visible/controllable app-wide, truly cancellable (aborting in-flight inference), and notified on completion (in-app + system).

**Architecture:** Extend the existing `BackgroundAgentQueue` pipeline rather than building new infrastructure. A new `CancellationSignal` threads from the queue/chat-controller through `AgenticRunner` down to a Dio `CancelToken` in `OllamaService`. A new `NotificationService` (activity log + global snackbar + `flutter_local_notifications`) hangs off a new `onFinished` queue callback. The existing `BackgroundAgentsBadge`/`BackgroundAgentsPanel` widgets get mounted in the persistent `DashboardScreen` shell.

**Tech Stack:** Flutter 3.10+/Dart 3.x, Riverpod 2.x StateNotifier, Dio 5.x (`CancelToken`), `flutter_local_notifications` ^18.0.1.

## Global Constraints

- Spec: `docs/superpowers/specs/2026-07-23-background-agents-design.md`.
- Locked-file edits authorized by user for THIS feature only: `pubspec.yaml` (add `flutter_local_notifications`), `lib/main.dart` (messenger key + notifier init only).
- Cancelled runs end `TaskStatus.cancelled`, never `failed`. Cancellation must NOT be retried on the fallback backend.
- Design system: use `AppColors` / existing glass style; icons via existing usage patterns.
- Every task: `flutter analyze` clean before commit. Run tests with `flutter test <file> ` from repo root.
- Commit messages end with `Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>`.

---

### Task 1: OllamaService — CancelToken support

**Files:**
- Modify: `lib/core/services/ollama_service.dart`
- Test: `test/core/services/ollama_service_cancel_test.dart` (new)

**Interfaces:**
- Produces: `OllamaService.chat(List<ChatMessage> messages, {double temperature, int? maxTokens, CancelToken? cancelToken})`; `class OllamaCancelledException extends OllamaException`.

- [x] **Step 1: Write the failing test**

`test/core/services/ollama_service_cancel_test.dart` — pattern: bind a local `HttpServer` like `ollama_service_failover_test.dart` does (check that file first and reuse its helper style):

```dart
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('OllamaService cancellation', () {
    late HttpServer server;
    late OllamaService service;
    final requests = <HttpRequest>[];

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      // Hang every request: never answer, so only cancel can end the call.
      server.listen((req) => requests.add(req));
      service = OllamaService(baseUrl: 'http://127.0.0.1:${server.port}');
    });

    tearDown(() async {
      for (final r in requests) {
        try {
          await r.response.close();
        } catch (_) {}
      }
      await server.close(force: true);
    });

    test('cancelToken aborts an in-flight chat with OllamaCancelledException',
        () async {
      final token = CancelToken();
      final future = service.chat([ChatMessage.user('hi')], cancelToken: token);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      token.cancel('user cancelled');
      await expectLater(future, throwsA(isA<OllamaCancelledException>()));
    });

    test('cancellation is not retried on the fallback backend', () async {
      final fallbackHits = <HttpRequest>[];
      final fallback = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      fallback.listen((req) => fallbackHits.add(req));
      addTearDown(() => fallback.close(force: true));

      final svc = OllamaService(
        baseUrl: 'http://127.0.0.1:${server.port}',
        fallbackBaseUrl: 'http://127.0.0.1:${fallback.port}',
      );
      final token = CancelToken();
      final future = svc.chat([ChatMessage.user('hi')], cancelToken: token);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      token.cancel();
      await expectLater(future, throwsA(isA<OllamaCancelledException>()));
      expect(fallbackHits, isEmpty);
    });
  });
}
```

- [x] **Step 2: Run test to verify it fails**

Run: `flutter test test/core/services/ollama_service_cancel_test.dart`
Expected: COMPILE ERROR — `cancelToken` named parameter and `OllamaCancelledException` don't exist.

- [x] **Step 3: Implement**

In `lib/core/services/ollama_service.dart`:

(a) Add the exception at the bottom, next to `OllamaException`:

```dart
/// The request was aborted by its [CancelToken] — a user cancel, not a
/// failure. Callers must not retry or surface it as an error.
class OllamaCancelledException extends OllamaException {
  OllamaCancelledException() : super('Request cancelled');
}
```

(`OllamaException` currently has a final field + constructor; `extends` works as-is.)

(b) `chat()` (line ~116): add the parameter and short-circuit cancellation BEFORE the failover/mapping logic:

```dart
  Future<String> chat(
    List<ChatMessage> messages, {
    double temperature = 0.7,
    int? maxTokens,
    CancelToken? cancelToken,
  }) async {
    final attempts = _attempts;
    for (var i = 0; i < attempts.length; i++) {
      final (url, mdl) = attempts[i];
      final isLastAttempt = i == attempts.length - 1;
      try {
        final response = await _dio.post(
          '$url/v1/chat/completions',
          cancelToken: cancelToken,
          data: {
            'model': mdl,
            'messages': messages.map((m) => m.toJson()).toList(),
            'stream': false,
            'temperature': temperature,
            'max_tokens': ?maxTokens,
          },
        );

        final content = _extractContent(response.data);
        if (content == null) {
          throw OllamaException(
            'Invalid response format from chat completions API',
          );
        }
        _lastBackendUrl = url;
        return content;
      } on DioException catch (e) {
        // A user cancel is not a failure: never retried on the fallback,
        // never wrapped in a troubleshooting message.
        if (e.type == DioExceptionType.cancel) throw OllamaCancelledException();
        if (!isLastAttempt && _isConnectionError(e)) continue;
        throw _mapDioError(e, 'chat');
      } catch (e) {
        if (e is OllamaException) rethrow;
        throw OllamaException('Failed to chat: $e');
      }
    }
    throw OllamaException('No LLM backend configured');
  }
```

- [x] **Step 4: Run tests**

Run: `flutter test test/core/services/ollama_service_cancel_test.dart` → PASS.
Run: `flutter test test/core/services/` → PASS (no regression in failover tests).

- [x] **Step 5: Commit**

```bash
git add lib/core/services/ollama_service.dart test/core/services/ollama_service_cancel_test.dart
git commit -m "feat(ollama): CancelToken support on chat() — cancel aborts in-flight, never fails over"
```

---

### Task 2: CancellationSignal + AgenticRunner cancellation

**Files:**
- Modify: `lib/features/ai_assistant/services/agentic_runner.dart`
- Modify: `test/features/ai_assistant/agentic_runner_test.dart` (fakes get the new named param)

**Interfaces:**
- Consumes: nothing new (self-contained; Ollama wiring happens in Task 3/4).
- Produces:
  - `class CancellationSignal { bool get isCancelled; void cancel(); void attachAbort(void Function()); void detachAbort(); }`
  - `class AgentRunCancelled implements Exception`
  - `typedef AgentChat = Future<String> Function(List<AgentTurn> conversation, {CancellationSignal? signal});`
  - `AgenticRunner.run(..., {CancellationSignal? signal})` — a cancelled run returns normally with `completed: false` (steps so far preserved).

- [x] **Step 1: Update existing fakes to the new typedef**

In `test/features/ai_assistant/agentic_runner_test.dart`, every fake chat closure `(conversation) async {...}` becomes `(conversation, {signal}) async {...}`. (Compile-driven: do this after Step 3 if you prefer red-first on the new test.)

- [x] **Step 2: Write the failing test** (append to `agentic_runner_test.dart`)

```dart
group('cancellation', () {
  test('signal cancelled before start → zero iterations, not completed',
      () async {
    final signal = CancellationSignal()..cancel();
    var calls = 0;
    final runner = AgenticRunner(
      chat: (conv, {signal}) async {
        calls++;
        return 'reply';
      },
      executor: buildFakeExecutor(), // reuse this file's existing helper
    );
    final result = await runner.run('task', signal: signal);
    expect(result.completed, isFalse);
    expect(result.iterations, 0);
    expect(calls, 0);
  });

  test('AgentRunCancelled from chat ends the run cooperatively', () async {
    final signal = CancellationSignal();
    final runner = AgenticRunner(
      chat: (conv, {signal}) async {
        // Simulate the transport aborting mid-inference.
        throw const AgentRunCancelled();
      },
      executor: buildFakeExecutor(),
    );
    final result = await runner.run('task', signal: signal);
    expect(result.completed, isFalse);
    expect(result.steps, isEmpty);
  });

  test('attachAbort fires immediately when already cancelled', () {
    final signal = CancellationSignal()..cancel();
    var aborted = false;
    signal.attachAbort(() => aborted = true);
    expect(aborted, isTrue);
  });
});
```

(If the existing file has no `buildFakeExecutor` helper, reuse whatever executor fake it already defines — read the file first and follow its conventions.)

- [x] **Step 3: Run to verify failure**

Run: `flutter test test/features/ai_assistant/agentic_runner_test.dart`
Expected: COMPILE ERROR (`CancellationSignal` undefined).

- [x] **Step 4: Implement in `agentic_runner.dart`**

(a) Below the `AgentTurn` class, add:

```dart
/// Cooperative cancel signal shared between a run's owner (queue / chat
/// controller) and its transport: [cancel] both stops the loop at the next
/// checkpoint and aborts the in-flight model call via [attachAbort].
class CancellationSignal {
  bool _cancelled = false;
  void Function()? _abort;

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _abort?.call();
  }

  /// Registers how to abort the current in-flight call. If the signal is
  /// already cancelled the abort runs immediately (cancel raced the attach).
  void attachAbort(void Function() abort) {
    _abort = abort;
    if (_cancelled) abort();
  }

  void detachAbort() => _abort = null;
}

/// Thrown by an [AgentChat] transport whose in-flight call was aborted by the
/// run's [CancellationSignal]. Ends the run cooperatively — never surfaces as
/// a failure. Kept transport-agnostic so the runner stays decoupled from the
/// concrete LLM client.
class AgentRunCancelled implements Exception {
  const AgentRunCancelled();
}
```

(b) Change the typedef:

```dart
typedef AgentChat =
    Future<String> Function(List<AgentTurn> conversation, {CancellationSignal? signal});
```

(c) `run()`: add `CancellationSignal? signal` named param. Change the loop head and the model call:

```dart
    while (iterations < maxIterations) {
      // Cooperative cancellation: bail before spending another model call.
      if (signal?.isCancelled ?? false) break;
      if (shouldContinue != null && !shouldContinue()) break;
      iterations++;
      final String reply;
      try {
        reply = await _chatSafe(conversation, signal);
      } on AgentRunCancelled {
        // In-flight inference aborted — stop where we are, keep prior steps.
        break;
      }
      conversation.add(AgentTurn('assistant', reply));
```

(d) `_chatSafe` passes the signal and never retries a cancel:

```dart
  Future<String> _chatSafe(
    List<AgentTurn> conversation,
    CancellationSignal? signal,
  ) async {
    try {
      return await chat(_trim(conversation, maxContextChars), signal: signal);
    } on AgentRunCancelled {
      rethrow;
    } catch (_) {
      return await chat(_trim(conversation, 6000), signal: signal);
    }
  }
```

- [x] **Step 5: Fix remaining compile errors**

`buildAgenticRunner` in `ai_chat_controller.dart` uses the old closure shape — update it now (full wiring lands in Task 4, minimal fix here):

```dart
    chat: (turns, {signal}) async {
      final token = CancelToken();
      signal?.attachAbort(() => token.cancel());
      try {
        return await ollama.chat([
          for (final t in turns)
            if (t.role == 'system')
              ChatMessage.system(t.content)
            else if (t.role == 'assistant')
              ChatMessage.assistant(t.content)
            else
              ChatMessage.user(t.content),
        ], cancelToken: token);
      } on OllamaCancelledException {
        throw const AgentRunCancelled();
      } finally {
        signal?.detachAbort();
      }
    },
```

Add `import 'package:dio/dio.dart' show CancelToken;` to `ai_chat_controller.dart` and ensure `AgentRunCancelled` is exported from `agentic_runner.dart` (same file, already imported).

- [x] **Step 6: Run tests**

Run: `flutter test test/features/ai_assistant/agentic_runner_test.dart` → PASS.
Run: `flutter analyze` → clean.

- [x] **Step 7: Commit**

```bash
git add lib/features/ai_assistant/services/agentic_runner.dart lib/features/ai_assistant/controllers/ai_chat_controller.dart test/features/ai_assistant/agentic_runner_test.dart
git commit -m "feat(agent): CancellationSignal — cancel aborts in-flight inference, run ends cooperatively"
```

---

### Task 3: Queue — in-flight cancel + onFinished callback

**Files:**
- Modify: `lib/features/ai_assistant/services/background_agent_queue.dart`
- Modify: `lib/features/ai_assistant/controllers/background_agents_provider.dart`
- Modify: `test/features/ai_assistant/background_agent_queue_test.dart`

**Interfaces:**
- Consumes: `CancellationSignal`, `buildAgenticRunner` (Task 2).
- Produces:
  - `typedef BackgroundRunFn = Future<AgentRunResult> Function(BackgroundTask task, {required void Function(AgentStep step) onStep, required bool Function() shouldContinue, required CancellationSignal signal});`
  - `BackgroundAgentQueue({..., void Function(BackgroundTask task)? onFinished})` — fired once per task with its FINAL record (completed/failed/cancelled), used by Task 5 for notifications.

- [x] **Step 1: Update existing queue-test fakes** to accept `required CancellationSignal signal` (compile-driven, together with Step 4).

- [x] **Step 2: Write the failing tests** (append to `background_agent_queue_test.dart`, follow its existing fake/run-fn conventions):

```dart
test('cancel of a running task fires the CancellationSignal', () async {
  CancellationSignal? seen;
  final started = Completer<void>();
  final unblock = Completer<void>();
  final queue = BackgroundAgentQueue(
    store: FakeStore(), // reuse the file's existing fake store
    run: (task, {required onStep, required shouldContinue, required signal}) async {
      seen = signal;
      started.complete();
      await unblock.future;
      return const AgentRunResult(steps: [], completed: false, iterations: 1);
    },
  );
  final id = queue.enqueue('long task');
  await started.future;
  queue.cancel(id);
  expect(seen!.isCancelled, isTrue); // in-flight abort requested immediately
  unblock.complete();
  await Future<void>.delayed(Duration.zero);
  expect(queue.state.tasks.single.status, TaskStatus.cancelled);
});

test('a run that throws while being cancelled ends cancelled, not failed',
    () async {
  final started = Completer<void>();
  final queue = BackgroundAgentQueue(
    store: FakeStore(),
    run: (task, {required onStep, required shouldContinue, required signal}) async {
      started.complete();
      // Abort surfaces as an exception from the transport layer.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      throw Exception('socket closed by cancel');
    },
  );
  final id = queue.enqueue('t');
  await started.future;
  queue.cancel(id);
  await Future<void>.delayed(const Duration(milliseconds: 100));
  expect(queue.state.tasks.single.status, TaskStatus.cancelled);
});

test('onFinished fires with the final task record', () async {
  final finished = <BackgroundTask>[];
  final queue = BackgroundAgentQueue(
    store: FakeStore(),
    onFinished: finished.add,
    run: (task, {required onStep, required shouldContinue, required signal}) async =>
        const AgentRunResult(steps: [], completed: true, iterations: 1, summary: 'ok'),
  );
  queue.enqueue('t');
  await Future<void>.delayed(Duration.zero);
  expect(finished.single.status, TaskStatus.completed);
  expect(finished.single.summary, 'ok');
});
```

- [x] **Step 3: Run to verify failure** — `flutter test test/features/ai_assistant/background_agent_queue_test.dart` → COMPILE ERROR.

- [x] **Step 4: Implement in `background_agent_queue.dart`**

(a) Import stays `agentic_runner.dart` (CancellationSignal lives there). New typedef:

```dart
typedef BackgroundRunFn =
    Future<AgentRunResult> Function(
      BackgroundTask task, {
      required void Function(AgentStep step) onStep,
      required bool Function() shouldContinue,
      required CancellationSignal signal,
    });
```

(b) New fields on the queue class:

```dart
  /// Called once when a task reaches a terminal state (completed, failed, or
  /// cancelled) with its final record — the notification hook.
  final void Function(BackgroundTask task)? onFinished;

  /// Signal of the task the worker is currently running; cancel() fires it so
  /// the in-flight model call aborts instead of finishing the step.
  CancellationSignal? _activeSignal;
```

Constructor gains `this.onFinished,` after `this.onCompleted,`.

(c) `cancel()` running branch:

```dart
    } else if (task.status == TaskStatus.running) {
      _cancelling.add(id);
      _activeSignal?.cancel();
    }
```

(d) `_runOne`: create/clear the signal, treat cancel-during-error correctly, fire `onFinished`:

```dart
  Future<void> _runOne(BackgroundTask task) async {
    if (_cancelling.remove(task.id)) {
      _replace(task.copyWith(status: TaskStatus.cancelled, finishedAt: _now()));
      _persist();
      onFinished?.call(_find(task.id)!);
      return;
    }

    _replace(task.copyWith(status: TaskStatus.running, startedAt: _now()));
    state = state.copyWith(activeId: task.id);
    final signal = CancellationSignal();
    _activeSignal = signal;

    try {
      final result = await _run(
        _find(task.id)!,
        onStep: (_) {
          final t = _find(task.id);
          if (t != null) _replace(t.copyWith(stepCount: t.stepCount + 1));
        },
        shouldContinue: () => !_cancelling.contains(task.id),
        signal: signal,
      );

      final wasCancelled = _cancelling.remove(task.id) || signal.isCancelled;
      _replace(
        _find(task.id)!.copyWith(
          status: wasCancelled ? TaskStatus.cancelled : TaskStatus.completed,
          completed: result.completed,
          iterations: result.iterations,
          summary: result.summary,
          stepCount: result.steps.length,
          finishedAt: _now(),
        ),
      );
      if (!wasCancelled) {
        onCompleted?.call(task.id, task.prompt, result.steps);
      }
    } catch (e) {
      // An abort can surface as an exception from the transport — a cancel in
      // progress is still a cancel, never a failure.
      final wasCancelling = _cancelling.remove(task.id) || signal.isCancelled;
      _replace(
        _find(task.id)!.copyWith(
          status: wasCancelling ? TaskStatus.cancelled : TaskStatus.failed,
          error: wasCancelling ? null : e.toString(),
          finishedAt: _now(),
        ),
      );
    } finally {
      _activeSignal = null;
      state = state.copyWith(clearActive: true);
      _capAndPersist();
      final finalTask = _find(task.id);
      if (finalTask != null) onFinished?.call(finalTask);
    }
  }
```

(e) In `background_agents_provider.dart`, update the `run:` closure to the new signature and thread the signal into the runner:

```dart
        run: (task, {required onStep, required shouldContinue, required signal}) async {
          if (!await ollama.isAnyBackendAvailable()) {
            throw Exception(
              'Local LLM server not available — start Ollama/DS4 and retry.',
            );
          }
          final runner = buildAgenticRunner(
            ollama: ollama,
            projectPath: task.projectPath,
            planMode: task.planMode,
          );
          return runner.run(
            task.prompt,
            onStep: onStep,
            shouldContinue: shouldContinue,
            signal: signal,
          );
        },
```

Add `import '../services/agentic_runner.dart' show CancellationSignal;` if not already resolved via existing imports.

- [x] **Step 5: Run tests** — queue test file PASS, then `flutter test test/features/ai_assistant/` → PASS, `flutter analyze` → clean.

- [x] **Step 6: Commit**

```bash
git add lib/features/ai_assistant/services/background_agent_queue.dart lib/features/ai_assistant/controllers/background_agents_provider.dart test/features/ai_assistant/background_agent_queue_test.dart
git commit -m "feat(agents): queue cancel aborts in-flight inference; onFinished hook for notifications"
```

---

### Task 4: Inline runs — Stop button

**Files:**
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart`
- Modify: `lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart`
- Test: `test/features/ai_assistant/ai_chat_controller_stop_test.dart` (new; if a controller test file already exists, append there instead)

**Interfaces:**
- Consumes: `CancellationSignal`, `AgenticRunner.run(signal:)` (Task 2).
- Produces: `AiChatController.stopAgentTask()`; controller field `_activeSignal` (private). UI: Stop button visible while an inline agent run is active (`isLoading && activity != null`).

- [x] **Step 1: Write the failing test**

```dart
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:flutter_test/flutter_test.dart';

// Reuse the fake orchestrator/parser/executor helpers from the existing
// controller tests (read test/features/ai_assistant/ for the current
// convention and construct AiChatController the same way, with a fake
// AgenticRunner whose chat blocks until cancelled).
void main() {
  test('stopAgentTask cancels the in-flight inline run', () async {
    final started = Completer<void>();
    final runner = AgenticRunner(
      chat: (conv, {signal}) async {
        started.complete();
        // Block until the signal aborts us, like a real long inference.
        while (!(signal?.isCancelled ?? false)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        throw const AgentRunCancelled();
      },
      executor: buildFakeExecutor(),
    );
    final controller = buildTestController(agentRunner: runner);

    final send = controller.sendAgentTask('do something long');
    await started.future;
    controller.stopAgentTask();
    await send;

    expect(controller.state.isLoading, isFalse);
    expect(
      controller.state.messages.last.content,
      contains('stopped'),
    );
  });
}
```

- [x] **Step 2: Run to verify failure** → COMPILE ERROR (`stopAgentTask` undefined).

- [x] **Step 3: Implement in `ai_chat_controller.dart`**

(a) Field near `_agentHistory`:

```dart
  /// Signal of the inline agent run currently in flight, if any — lets the
  /// Stop button abort the in-flight model call, not just wait it out.
  CancellationSignal? _activeSignal;

  /// Aborts the inline agent run in flight, if any.
  void stopAgentTask() => _activeSignal?.cancel();
```

(b) In `sendAgentTask`, create the signal before `runner.run` and pass it; detect a stop in the result handling:

```dart
    try {
      final taskId = 'task:${DateTime.now().millisecondsSinceEpoch}';
      final signal = CancellationSignal();
      _activeSignal = signal;
      final result = await runner.run(
        content,
        history: List.unmodifiable(_agentHistory),
        signal: signal,
        onStep: (step) {
          state = state.copyWith(
            messages: [...state.messages, _stepMessage(step)],
            activity: _applyStep(state.activity, step),
          );
        },
      );
```

In the status selection, FIRST branch (before `!result.completed`):

```dart
      final String status;
      if (signal.isCancelled) {
        status =
            '⏹ **Task stopped** after ${result.iterations} '
            'step${result.iterations == 1 ? '' : 's'} — partial work may have '
            'been applied.';
      } else if (!result.completed) {
```

And clear the signal in BOTH the success path and the catch (add `_activeSignal = null;` as the first line after the `try` body completes and inside `catch` — or wrap with `finally { _activeSignal = null; }` by restructuring: keep the existing try/catch and add `finally { _activeSignal = null; }`).

- [x] **Step 4: Stop button in `ai_chat_panel.dart`**

Replace the `isLoading` block (line ~181):

```dart
            if (chatState.isLoading)
              chatState.activity != null
                  ? Column(
                      children: [
                        NeuralDashboard(
                          activity: chatState.activity!,
                          onOpenGrafana: _openGrafana,
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: TextButton.icon(
                            onPressed: chatController.stopAgentTask,
                            icon: const Icon(
                              Icons.stop_circle_outlined,
                              size: 16,
                              color: AppColors.systemRed,
                            ),
                            label: const Text(
                              'Stop task',
                              style: TextStyle(
                                color: AppColors.systemRed,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ],
                    )
                  : _buildTypingIndicator(),
```

(Import `AppColors` if the file doesn't already — check its imports.)

- [x] **Step 5: Run tests** — new test PASS; `flutter test test/features/ai_assistant/` PASS; `flutter analyze` clean.

- [x] **Step 6: Commit**

```bash
git add lib/features/ai_assistant/controllers/ai_chat_controller.dart lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart test/features/ai_assistant/ai_chat_controller_stop_test.dart
git commit -m "feat(chat): Stop button — inline agent runs are cancellable mid-inference"
```

---

### Task 5: NotificationService (+ pubspec, main.dart)

**Files:**
- Modify: `pubspec.yaml` 🔒 (authorized)
- Create: `lib/core/services/notification_service.dart`
- Modify: `lib/main.dart` 🔒 (authorized: messenger key + init only)
- Modify: `lib/features/ai_assistant/controllers/background_agents_provider.dart`
- Modify: `android/app/src/main/AndroidManifest.xml` (POST_NOTIFICATIONS permission)
- Test: `test/core/services/notification_service_test.dart` (new)

**Interfaces:**
- Consumes: `BackgroundTask`/`TaskStatus`, `ActivityEntry`, queue `onFinished` (Task 3).
- Produces:
  - `abstract class SystemNotifier { Future<void> init(); Future<void> show({required String title, required String body}); }`
  - `class LocalSystemNotifier implements SystemNotifier` (flutter_local_notifications; Linux + Android only, no-op elsewhere)
  - `class NotificationService { NotificationService({required SystemNotifier system, void Function(ActivityEntry)? onActivity, void Function(String message, {bool isError})? onSnack}); Future<void> notifyTaskFinished(BackgroundTask task); }`
  - `final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();` (top-level in notification_service.dart)
  - `final notificationServiceProvider = Provider<NotificationService>(...)` (in notification_service.dart)

- [x] **Step 1: Add the dependency**

In `pubspec.yaml` under `# Scheduling` block (or a new `# Notifications` comment):

```yaml
  # Notifications (Linux desktop + Android)
  flutter_local_notifications: ^18.0.1
```

Run: `flutter pub get` → resolves. (If ^18 conflicts, try the latest major that resolves — check `flutter pub outdated` — and note it in the commit message.)

- [x] **Step 2: Write the failing test**

```dart
import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/activity/models/activity_entry.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeSystemNotifier implements SystemNotifier {
  final shown = <(String, String)>[];
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async {
    shown.add((title, body));
  }
}

BackgroundTask task(TaskStatus status) => BackgroundTask(
      id: 't1',
      prompt: 'build the widget',
      status: status,
      createdAt: DateTime(2026, 7, 23),
      finishedAt: DateTime(2026, 7, 23, 0, 5),
    );

void main() {
  late FakeSystemNotifier system;
  late List<ActivityEntry> activity;
  late List<String> snacks;
  late NotificationService service;

  setUp(() {
    system = FakeSystemNotifier();
    activity = [];
    snacks = [];
    service = NotificationService(
      system: system,
      onActivity: activity.add,
      onSnack: (msg, {isError = false}) => snacks.add(msg),
    );
  });

  test('completed → system + activity + snackbar', () async {
    await service.notifyTaskFinished(task(TaskStatus.completed));
    expect(system.shown, hasLength(1));
    expect(system.shown.single.$1, contains('completed'));
    expect(activity, hasLength(1));
    expect(activity.single.type, ActivityType.ai);
    expect(snacks, hasLength(1));
  });

  test('failed → notified as failure', () async {
    await service.notifyTaskFinished(task(TaskStatus.failed));
    expect(system.shown.single.$1.toLowerCase(), contains('failed'));
  });

  test('cancelled → silent (user did it on purpose)', () async {
    await service.notifyTaskFinished(task(TaskStatus.cancelled));
    expect(system.shown, isEmpty);
    expect(activity, isEmpty);
    expect(snacks, isEmpty);
  });

  test('system notifier errors are swallowed', () async {
    final service = NotificationService(
      system: _ThrowingNotifier(),
      onActivity: activity.add,
    );
    await service.notifyTaskFinished(task(TaskStatus.completed));
    expect(activity, hasLength(1)); // in-app still delivered
  });
}

class _ThrowingNotifier implements SystemNotifier {
  @override
  Future<void> init() async {}
  @override
  Future<void> show({required String title, required String body}) async {
    throw Exception('dbus down');
  }
}
```

- [x] **Step 3: Run to verify failure** → COMPILE ERROR.

- [x] **Step 4: Implement `lib/core/services/notification_service.dart`**

```dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/activity/controllers/activity_log_controller.dart';
import '../../features/activity/models/activity_entry.dart';
import '../../features/ai_assistant/models/background_task.dart';

/// Global messenger so completion snackbars reach the user on whatever screen
/// they are currently on. Registered on the [MaterialApp] in main.dart.
final scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// OS-level notification transport, kept minimal so tests can fake it.
abstract class SystemNotifier {
  Future<void> init();
  Future<void> show({required String title, required String body});
}

/// flutter_local_notifications-backed notifier. Only Linux and Android are
/// initialized (the app's platforms); everywhere else it is a silent no-op.
class LocalSystemNotifier implements SystemNotifier {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  static bool get _supported => Platform.isLinux || Platform.isAndroid;

  @override
  Future<void> init() async {
    if (!_supported || _ready) return;
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      linux: LinuxInitializationSettings(defaultActionName: 'Open'),
    );
    await _plugin.initialize(settings);
    _ready = true;
  }

  @override
  Future<void> show({required String title, required String body}) async {
    if (!_supported) return;
    if (!_ready) await init();
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'background_agents',
        'Background agents',
        channelDescription: 'Background AI agent task results',
        importance: Importance.defaultImportance,
      ),
      linux: LinuxNotificationDetails(),
    );
    await _plugin.show(
      DateTime.now().millisecondsSinceEpoch & 0x7fffffff,
      title,
      body,
      details,
    );
  }
}

/// Fans a finished background task out to every notification surface:
/// activity feed + snackbar (in-app) and the OS notification center. All
/// best-effort — a notification failure never touches task state.
class NotificationService {
  final SystemNotifier system;
  final void Function(ActivityEntry entry)? onActivity;
  final void Function(String message, {bool isError})? onSnack;

  NotificationService({required this.system, this.onActivity, this.onSnack});

  Future<void> notifyTaskFinished(BackgroundTask task) async {
    // Cancelled/interrupted are user-driven or already surfaced — no noise.
    final failed = task.status == TaskStatus.failed;
    if (task.status != TaskStatus.completed && !failed) return;

    final title = failed ? 'Agent task failed' : 'Agent task completed';
    final detail = task.summary ?? task.error ?? task.prompt;
    final body = detail.length > 140 ? '${detail.substring(0, 140)}…' : detail;

    try {
      onActivity?.call(
        ActivityEntry(
          type: ActivityType.ai,
          title: title,
          description: body,
          timestamp: task.finishedAt ?? DateTime.now(),
        ),
      );
      onSnack?.call('$title — $body', isError: failed);
      await system.show(title: title, body: body);
    } catch (_) {
      // Best-effort by contract: never let a notification error propagate.
    }
  }
}

/// Default snackbar sink using the global messenger key.
void showGlobalSnack(String message, {bool isError = false}) {
  scaffoldMessengerKey.currentState?.showSnackBar(
    SnackBar(
      content: Text(message, maxLines: 2, overflow: TextOverflow.ellipsis),
      backgroundColor: isError ? Colors.red.shade700 : null,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 5),
    ),
  );
}

final systemNotifierProvider = Provider<SystemNotifier>((ref) {
  return LocalSystemNotifier();
});

final notificationServiceProvider = Provider<NotificationService>((ref) {
  return NotificationService(
    system: ref.watch(systemNotifierProvider),
    onActivity: (entry) => ref.read(activityLogProvider.notifier).log(entry),
    onSnack: showGlobalSnack,
  );
});
```

- [x] **Step 5: Wire into the queue provider**

In `background_agents_provider.dart` add import `../../../core/services/notification_service.dart` and, in the `BackgroundAgentQueue(` constructor call, after `onCompleted: ...`:

```dart
        // Surface every finished task: activity feed + snackbar + OS
        // notification (completed/failed only; cancelled stays silent).
        onFinished: (task) =>
            ref.read(notificationServiceProvider).notifyTaskFinished(task),
```

- [x] **Step 6: main.dart wiring (authorized minimal edit)**

In `BrainiacPlusApp.build`'s main `MaterialApp` (the second one, line ~82), add:

```dart
      scaffoldMessengerKey: scaffoldMessengerKey,
```

with import `import 'core/services/notification_service.dart';`. Initialize the notifier in `main()` after `WidgetsFlutterBinding.ensureInitialized();` inside `runWithErrorReporting`:

```dart
    // Best-effort: system notifications are optional infrastructure.
    try {
      await LocalSystemNotifier().init();
    } catch (_) {}
```

(NOTE: the provider creates its own `LocalSystemNotifier` which lazy-inits on first `show()` — the init here just warms up/validates the platform channel at startup. Keep both; both are idempotent.)

- [x] **Step 7: Android manifest**

In `android/app/src/main/AndroidManifest.xml`, inside `<manifest>` above `<application>` (skip if already present):

```xml
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
```

- [x] **Step 8: Run tests** — notification test PASS; `flutter test` (full) PASS; `flutter analyze` clean; `flutter build linux --debug` compiles (plugin registration).

- [x] **Step 9: Commit**

```bash
git add pubspec.yaml pubspec.lock lib/core/services/notification_service.dart lib/main.dart lib/features/ai_assistant/controllers/background_agents_provider.dart android/app/src/main/AndroidManifest.xml test/core/services/notification_service_test.dart
git commit -m "feat(notifications): task-finished notifications — activity feed, global snackbar, OS (Linux/Android)"
```

---

### Task 6: Shell surfacing — global badge + panel overlay

**Files:**
- Modify: `lib/features/ai_assistant/widgets/agents/background_agents_panel.dart` (badge gets `onTap`)
- Modify: `lib/features/dashboard/dashboard_screen.dart`
- Test: `test/features/dashboard/dashboard_agents_badge_test.dart` (new)

**Interfaces:**
- Consumes: `BackgroundAgentsBadge`, `BackgroundAgentsPanel`, `backgroundAgentQueueProvider`.
- Produces: `BackgroundAgentsBadge({VoidCallback? onTap})`; badge mounted in `DashboardScreen`'s persistent `Stack`; tap opens a bottom-sheet with the panel. Watching the provider from the shell also delivers the spec's eager `restore()`.

- [x] **Step 1: Write the failing widget test**

```dart
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/background_agents_panel.dart';
import 'package:brainiac_plus/features/dashboard/dashboard_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// Follow the conventions in test/features/ai_assistant/background_agents_panel_test.dart
// for building a queue with a fake store/run.

void main() {
  testWidgets('shell shows the agents badge when a task is active and tap '
      'opens the panel', (tester) async {
    final queue = buildQueueWithActiveTask(); // helper per existing test file
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          backgroundAgentQueueProvider.overrideWith((ref) => queue),
        ],
        child: const MaterialApp(home: DashboardScreen()),
      ),
    );
    await tester.pump();

    expect(find.byType(BackgroundAgentsBadge), findsOneWidget);
    await tester.tap(find.byType(BackgroundAgentsBadge));
    await tester.pumpAndSettle();
    expect(find.byType(BackgroundAgentsPanel), findsOneWidget);
  });
}
```

(If `DashboardScreen` pulls in heavy platform channels in tests, mount only the shell's badge host; check how existing dashboard widget tests — if any — handle it, and scope the test to what pumps cleanly. The must-have assertions: badge visible with active task, tap → panel.)

- [x] **Step 2: Run to verify failure** — badge exists but is not in `DashboardScreen` → `findsNothing`.

- [x] **Step 3: Badge `onTap`** — in `background_agents_panel.dart`:

```dart
class BackgroundAgentsBadge extends ConsumerWidget {
  final VoidCallback? onTap;
  const BackgroundAgentsBadge({super.key, this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = ref.watch(
      backgroundAgentQueueProvider.select((s) => s.activeCount),
    );
    if (count == 0) return const SizedBox.shrink();
    return GestureDetector(
      onTap: onTap,
      child: Container(
        // ... existing container unchanged ...
      ),
    );
  }
}
```

- [x] **Step 4: Mount in `dashboard_screen.dart`**

Imports:

```dart
import '../ai_assistant/widgets/agents/background_agents_panel.dart';
```

In the `Stack` children, after the AI Chat FAB `Positioned`:

```dart
            // Background agents badge — visible on every tab; watching the
            // provider here also eager-inits the queue (restore()) at startup.
            Positioned(
              right: 20,
              bottom: 168,
              child: BackgroundAgentsBadge(onTap: _showAgentsPanel),
            ),
```

And the method next to `_showAIChatBottomSheet`:

```dart
  void _showAgentsPanel() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        height: MediaQuery.of(context).size.height * 0.6,
        margin: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xF0101418)
              : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        clipBehavior: Clip.antiAlias,
        child: const Material(
          type: MaterialType.transparency,
          child: BackgroundAgentsPanel(),
        ),
      ),
    );
  }
```

- [x] **Step 5: Run tests** — new test PASS; `flutter test test/features/` PASS; `flutter analyze` clean.

- [x] **Step 6: Commit**

```bash
git add lib/features/dashboard/dashboard_screen.dart lib/features/ai_assistant/widgets/agents/background_agents_panel.dart test/features/dashboard/dashboard_agents_badge_test.dart
git commit -m "feat(shell): global background-agents badge + panel overlay; eager queue init"
```

---

### Task 7: Full verification + integration

**Files:** none new.

- [ ] **Step 1:** `flutter analyze` → `No issues found!`
- [ ] **Step 2:** `flutter test` (full suite) → all pass.
- [ ] **Step 3:** Launch check — `flutter build linux --debug` succeeds; if a display is available, run the app and verify: badge appears when a background task is enqueued from the composer, tap opens the panel from any tab, cancel actually stops a running task promptly, snackbar + Linux notification fire on completion.
- [ ] **Step 4:** Update `CLAUDE.md` only if a listed known-flag was resolved (none expected). Final commit if anything changed.
