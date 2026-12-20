import 'dart:async';

import 'package:brainiac_plus/core/services/github/project_repo.dart'
    show GitRunner;
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/dashboard/controllers/project_detail_provider.dart';
import 'package:brainiac_plus/features/dashboard/providers/project_git_facts_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A git that spawns nothing: it records each call (its arguments joined by
/// spaces) and holds it until the test completes its [Completer].
class _HeldGit {
  final List<String> calls = [];
  final List<Completer<ProcessRunResult>> held = [];

  Future<ProcessRunResult> call(List<String> args) {
    calls.add(args.join(' '));
    final completer = Completer<ProcessRunResult>();
    held.add(completer);
    return completer.future;
  }
}

ProviderContainer _containerWith(GitRunner git) {
  final container = ProviderContainer(
    overrides: [projectGitRunnerProvider.overrideWithValue(git)],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('the gits read without locks, the path as one argument, the status '
      'only at the root of a repository', () async {
    final calls = <List<String>>[];
    final out = await readProjectGitFactsOutput(r"/ws/a'b $(x)", (args) async {
      calls.add(args);
      return ProcessRunResult.ok(
        args.contains('rev-parse') ? '\n' : '## main\n M a\n',
      );
    });
    expect(calls, [
      [
        '--no-optional-locks',
        '-C',
        r"/ws/a'b $(x)",
        'rev-parse',
        '--show-prefix',
      ],
      [
        '--no-optional-locks',
        '-C',
        r"/ws/a'b $(x)",
        'status',
        '--porcelain',
        '--branch',
      ],
    ]);
    expect(out, 'prefix=\n## main\n M a\n');

    calls.clear();
    final nested = await readProjectGitFactsOutput('/ws/n', (args) async {
      calls.add(args);
      return const ProcessRunResult.ok('sub/\n');
    });
    expect(nested, 'prefix=sub/\n');
    expect(calls, hasLength(1), reason: 'no status inside another repo');

    final failing = await readProjectGitFactsOutput(
      '/ws/f',
      (args) async => const ProcessRunResult.failed('fatal'),
    );
    expect(failing, '');
  });

  test('parses changes and ahead at the root of a repository', () {
    expect(
      parseGitFacts('prefix=\n## main...origin/main [ahead 2]\n M a\n?? b\n'),
      (changes: 2, ahead: 2),
    );
    expect(parseGitFacts('prefix=\n## main...origin/main'), (
      changes: 0,
      ahead: 0,
    ));
    expect(parseGitFacts('prefix=\n## main\n M a\n'), (
      changes: 1,
      ahead: null,
    ));
    expect(
      parseGitFacts('prefix=\n## main...origin/main [ahead 3, behind 1]'),
      (changes: 0, ahead: 3),
    );
    expect(parseGitFacts(''), (changes: null, ahead: null));
  });

  test('a folder inside another repository knows nothing: the header and '
      'the changes would be the enclosing repository\'s (spec §6.7)', () {
    // ~/BrainiacPlus/agent_workspace/meteolab_app on the user's machine:
    // no .git of its own, BrainiacPlus's three graphify-out changes.
    expect(
      parseGitFacts(
        'prefix=agent_workspace/meteolab_app/\n'
        '## main...origin/main [ahead 2]\n'
        ' M graphify-out/GRAPH_REPORT.md\n'
        ' M graphify-out/graph.json\n'
        ' M graphify-out/manifest.json',
      ),
      (changes: null, ahead: null),
    );
    // What the command really prints there: the prefix, and no status.
    expect(parseGitFacts('prefix=agent_workspace/meteolab_app/'), (
      changes: null,
      ahead: null,
    ));
    // A status that does not say where it was taken counts for nothing.
    expect(parseGitFacts('## main...origin/main [ahead 2]\n M a'), (
      changes: null,
      ahead: null,
    ));
  });

  test('one git at a time across cards', () async {
    final runner = _HeldGit();
    final container = _containerWith(runner.call);

    for (final path in ['/ws/a', '/ws/b', '/ws/c']) {
      container.read(projectGitFactsProvider(path));
    }
    await pumpEventQueue();
    expect(runner.calls, [
      '--no-optional-locks -C /ws/a rev-parse --show-prefix',
    ]);

    // /ws/a is not a repository: its card is done, /ws/b's turn comes.
    runner.held.first.complete(const ProcessRunResult.failed('fatal'));
    await pumpEventQueue();
    expect(runner.calls, [
      '--no-optional-locks -C /ws/a rev-parse --show-prefix',
      '--no-optional-locks -C /ws/b rev-parse --show-prefix',
    ]);
  });

  test('a failing git reads as unknown', () async {
    final container = _containerWith((_) async => throw StateError('no git'));

    expect(await container.read(projectGitFactsProvider('/ws/a').future), (
      changes: null,
      ahead: null,
    ));
  });

  test('a nested folder reads as unknown, a repository root reads its own '
      'facts', () async {
    final container = _containerWith((args) async {
      final command = args.join(' ');
      final status = command.contains(' status ');
      if (command.contains('/home/u/BrainiacPlus/agent_workspace/frames')) {
        return ProcessRunResult.ok(status ? '' : 'agent_workspace/frames/\n');
      }
      if (command.contains('/home/u/BrainiacPlus/agent_workspace/rete7')) {
        return ProcessRunResult.ok(
          status ? '## main...origin/main [ahead 1]\n M lib/main.dart' : '\n',
        );
      }
      return const ProcessRunResult.failed('fatal');
    });

    expect(
      await container.read(
        projectGitFactsProvider(
          '/home/u/BrainiacPlus/agent_workspace/frames',
        ).future,
      ),
      (changes: null, ahead: null),
    );
    expect(
      await container.read(
        projectGitFactsProvider(
          '/home/u/BrainiacPlus/agent_workspace/rete7',
        ).future,
      ),
      (changes: 1, ahead: 1),
    );
  });
}
