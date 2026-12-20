import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/chat_scope.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/dashboard/history/history_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

BackgroundTask _task(String? path, TaskStatus status) => BackgroundTask(
  id: 't',
  prompt: 'p',
  projectPath: path,
  planMode: false,
  status: status,
  createdAt: DateTime(2026),
);

void main() {
  test('a running queue task on the project makes it busy', () {
    bool busy(List<BackgroundTask> tasks) => agentBusyOn(
      '/w/app',
      chatRunning: false,
      chatProject: null,
      tasks: tasks,
    );
    expect(busy([_task('/w/app', TaskStatus.running)]), isTrue);
    expect(busy([_task('/w/app/', TaskStatus.running)]), isTrue);
    expect(busy([_task('/w/app', TaskStatus.queued)]), isFalse);
    expect(busy([_task('/w/other', TaskStatus.running)]), isFalse);
    expect(busy([_task(null, TaskStatus.running)]), isFalse);
  });

  test('a chat task makes only its own project busy', () {
    expect(
      agentBusyOn(
        '/w/app',
        chatRunning: true,
        chatProject: '/w/app',
        tasks: const [],
      ),
      isTrue,
    );
    expect(
      agentBusyOn(
        '/w/app',
        chatRunning: true,
        chatProject: '/w/other',
        tasks: const [],
      ),
      isFalse,
    );
    expect(
      agentBusyOn(
        '/w/app',
        chatRunning: false,
        chatProject: '/w/app',
        tasks: const [],
      ),
      isFalse,
    );
  });

  test('the provider reads the chat', () {
    final c = ProviderContainer(
      overrides: [
        chatTasksInFlightProvider.overrideWith((ref) => 1),
        activeProjectProvider.overrideWith((ref) => '/w/app'),
        backgroundTasksForBusyProvider.overrideWithValue(const []),
      ],
    );
    addTearDown(c.dispose);
    expect(c.read(projectAgentBusyProvider('/w/app')), isTrue);
    expect(c.read(projectAgentBusyProvider('/w/x')), isFalse);
  });

  test('git that changes the repo gets minutes, reads 15 s', () {
    for (final cmd in [
      ['stash', 'push'],
      ['switch', '--detach', 'x'],
      ['reset', '-q', '--keep', 'x'],
      ['merge', '--ff-only'],
      ['commit', '-q', '-m', 'm'],
      ['add', '-A'],
      ['stash', 'apply', 'x'],
      ['branch', '-D', 'x'],
    ]) {
      expect(
        historyGitTimeout(['-C', '/p', ...cmd]),
        const Duration(minutes: 10),
        reason: '$cmd',
      );
    }
    // Global options before the verb (save and time travel pass
    // `--literal-pathspecs`) do not hide it.
    for (final cmd in [
      ['--literal-pathspecs', 'add', '-A', '--', 'a'],
      ['--literal-pathspecs', 'commit', '-q', '-m', 'm', '--', 'a'],
      ['-c', 'core.hooksPath=/h', '--literal-pathspecs', 'commit', '-q'],
    ]) {
      expect(
        historyGitTimeout(['-C', '/p', ...cmd]),
        const Duration(minutes: 10),
        reason: '$cmd',
      );
    }
    expect(
      historyGitTimeout(['-C', '/p', '--literal-pathspecs', 'log']),
      const Duration(seconds: 15),
    );
    expect(
      historyGitTimeout(['-C', '/p', 'log', '-n', '1']),
      const Duration(seconds: 15),
    );
    expect(
      historyGitTimeout(['-C', '/p', 'status', '--porcelain']),
      const Duration(seconds: 15),
    );
  });
}
