import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/browser/browser_job.dart';
import 'package:brainiac_plus/core/browser/browser_backend.dart';
import 'package:brainiac_plus/core/browser/browser_choice.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/interaction.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_verdict.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/ask_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/browser_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/done_reviewer.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/browser_script_nonce.dart';

/// An executor whose `verify` answers from a script — green, red, «no
/// gate», could not run — while every other tool is real.
class _ScriptedVerify extends AgentToolExecutor {
  final List<(bool, String)> outputs;
  final verifies = <AgentToolCall>[];

  /// Called inside each verify, as if it were still running.
  final void Function()? during;

  _ScriptedVerify({
    required super.workspaceRoot,
    required this.outputs,
    this.during,
  }) : super(runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'));

  @override
  Future<ToolResult> execute(AgentToolCall call) async {
    if (call.tool != ToolType.verify) return super.execute(call);
    final (ok, out) = outputs[verifies.length.clamp(0, outputs.length - 1)];
    verifies.add(call);
    during?.call();
    return ToolResult(call: call, ok: ok, output: out);
  }
}

const _red = (
  false,
  'ANALYZE: FAILED\nerror • The method \'fromLevel\' isn\'t defined for the '
      'type \'WaterGrid\' • lib/game/game_screen.dart:56:25 • '
      'undefined_method',
);
const _green = (true, 'ANALYZE: passed\nTEST: passed');

void main() {
  // Spec 2026-11-23 lettura in isolate, §8: la stessa suite anche col
  // lavoro in linea (`BROWSER_JOBS=inline flutter test <questo file>`).
  setUpAll(() {
    if (Platform.environment['BROWSER_JOBS'] == 'inline') {
      BrowserSession.defaultJobs = const InlineBrowserJobs();
    }
  });

  late Directory workspace;
  late AgentToolExecutor executor;

  setUp(() {
    workspace = Directory.systemTemp.createTempSync('agentic');
    executor = AgentToolExecutor(
      workspaceRoot: workspace.path,
      runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
    );
  });

  tearDown(() => workspace.deleteSync(recursive: true));

  /// Returns scripted assistant replies in order, ignoring the prompt.
  AgentChat scripted(List<String> replies) {
    var i = 0;
    return (_, {signal}) async =>
        AgentChatReply(i < replies.length ? replies[i++] : 'stuck');
  }

  /// Executor whose fake toolchain reports a clean analyze, so `verify`
  /// passes and the QA gate opens. [analyzeOutputs] scripts successive
  /// analyze results (e.g. fail first, pass on retry; the last repeats).
  AgentToolExecutor verifyingExecutor({List<String>? analyzeOutputs}) {
    var analyzeCalls = 0;
    return AgentToolExecutor(
      workspaceRoot: workspace.path,
      runCommand: (cmd) async {
        if (cmd.contains('flutter analyze')) {
          final outputs = analyzeOutputs ?? const ['No issues found!'];
          final out = outputs[analyzeCalls.clamp(0, outputs.length - 1)];
          analyzeCalls++;
          // Un analyze che elenca problemi esce non-zero, come il vero.
          return out.contains('No issues found')
              ? ProcessRunResult.ok(out)
              : ProcessRunResult.failed(out);
        }
        return ProcessRunResult.ok('ran: $cmd');
      },
    );
  }

  test('nudges when the model shows a code block but no write_file', () async {
    // Step 1: shows the fix in a ```yaml block (no tool) → runner nudges.
    // Step 2: complies with a real write_file → it's applied.
    final runner = AgenticRunner(
      chat: scripted([
        'Here is the corrected file:\n```dart\nclass Fixed {}\n```',
        '```tool\n{"tool":"write_file","path":"lib/fixed.dart","content":"class Fixed {}"}\n```',
        '```tool\n{"tool":"done","summary":"fixed"}\n```',
      ]),
      executor: executor,
    );

    final result = await runner.run('fix the widget');

    expect(
      File('${workspace.path}/lib/fixed.dart').existsSync(),
      isTrue,
      reason: 'the nudge should have produced a real write',
    );
    expect(result.completed, isTrue);
  });

  test('a plan-only code block is NOT nudged (plan mode proposes)', () async {
    var calls = 0;
    final runner = AgenticRunner(
      chat: (_, {signal}) async {
        calls++;
        return const AgentChatReply(
          'Proposed change:\n```yaml\nsdk: ^3.12.0\n```',
        );
      },
      executor: executor,
      planMode: true,
    );
    final result = await runner.run('plan the fix');
    // No nudge in plan mode → ends after the single reply.
    expect(calls, 1);
    expect(result.completed, isTrue);
  });

  group('a reply that tries a tool call nobody can read', () {
    // rete7 M6 (2026-10-22): a ```tool block in a shape no reader knew
    // parsed to nothing, so the reply counted as prose and the run ended
    // «answered» after 8 read-only steps. Closed by the XML tail, as there,
    // so not even the «you SHOWED the change» nudge sees a code fence.
    const unreadable =
        'Leggo il file.\n```tool\n'
        '{"tool": read_file, "path": "lib/a.dart"}\n'
        '</function>\n</tool_call>';
    const done = '```tool\n{"tool":"done","summary":"ok"}\n```';

    test('a reply with an unreadable tool block is nudged and the run goes '
        'on', () async {
      expect(ToolCallParser().parse(unreadable), isEmpty, reason: 'premise');
      final replies = [unreadable, done];
      final seen = <List<AgentTurn>>[];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return AgentChatReply(replies[i++]);
        },
        executor: executor,
      );

      final result = await runner.run('read lib/a.dart');

      expect(result.summary, 'ok');
      expect(result.endReason, SegmentEndReason.done);
      expect(result.steps, hasLength(2));
      expect(result.steps.first.results, isEmpty);
      expect(seen.last.last.role, 'user');
      expect(seen.last.last.content, contains('could not be read'));
    });

    test('two unreadable replies in a row fall back to the answer', () async {
      var calls = 0;
      final runner = AgenticRunner(
        chat: (_, {signal}) async {
          calls++;
          return const AgentChatReply(unreadable);
        },
        executor: executor,
      );

      final result = await runner.run('read lib/a.dart');

      // Two nudges, then the third reply ends the run as before: the
      // verdict already says it was an answer, not a done.
      expect(calls, 3);
      expect(result.endReason, SegmentEndReason.answered);
      expect(result.steps, hasLength(3));
    });

    test('a tool step in between resets the count', () async {
      File('${workspace.path}/lib/a.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('class A {}\n');
      final runner = AgenticRunner(
        chat: scripted([
          unreadable,
          unreadable,
          '```tool\n{"tool":"read_file","path":"lib/a.dart"}\n```',
          unreadable,
          done,
        ]),
        executor: executor,
      );

      final result = await runner.run('read lib/a.dart');

      expect(result.summary, 'ok');
      expect(result.endReason, SegmentEndReason.done);
      expect(result.steps, hasLength(5));
    });

    test(
      'prose that only mentions a tool by name is still the answer',
      () async {
        var calls = 0;
        final runner = AgenticRunner(
          chat: (_, {signal}) async {
            calls++;
            return const AgentChatReply(
              'Per vederlo uso lo strumento read_file su lib/a.dart.',
            );
          },
          executor: executor,
        );

        final result = await runner.run('read lib/a.dart');

        expect(calls, 1);
        expect(result.endReason, SegmentEndReason.answered);
      },
    );

    test('looksLikeToolAttempt: a ```tool block, the XML tags, a tool JSON '
        'in any fence', () {
      expect(
        AgenticRunner.looksLikeToolAttempt(
          '```tool\n{"tool":"read_file>\n<parameter=path>\nlib/a.dart\n'
          '</parameter>\n</function>\n</tool_call>',
        ),
        isTrue,
        reason: 'the M6 hybrid',
      );
      expect(
        AgenticRunner.looksLikeToolAttempt('<tool_call><function=x>'),
        isTrue,
      );
      expect(
        AgenticRunner.looksLikeToolAttempt(
          'Scrivo.\n```json\n{"tool": "write_file", "path": }\n```',
        ),
        isTrue,
        reason: 'broken JSON with a "tool" key inside a fence',
      );
    });

    test('looksLikeToolAttempt: not prose, a code block, or a tool named in '
        'prose', () {
      expect(
        AgenticRunner.looksLikeToolAttempt(
          'Ho letto il file: la griglia si aggiorna a ogni turno e i test '
          'passano.',
        ),
        isFalse,
      );
      expect(
        AgenticRunner.looksLikeToolAttempt(
          'Ecco la classe:\n```dart\nclass A {\n  final int x = 1;\n}\n```',
        ),
        isFalse,
      );
      expect(
        AgenticRunner.looksLikeToolAttempt(
          'Per vederlo uso lo strumento read_file su lib/a.dart.',
        ),
        isFalse,
      );
    });
  });

  test(
    'retries once when the model call fails (context overflow → 400)',
    () async {
      var calls = 0;
      final runner = AgenticRunner(
        chat: (_, {signal}) async {
          calls++;
          if (calls == 1) throw Exception('DioException 400 bad response');
          return const AgentChatReply(
            '```tool\n{"tool":"done","summary":"ok"}\n```',
          );
        },
        executor: executor,
      );
      final result = await runner.run('do something');
      expect(calls, 2); // failed once, retried and succeeded
      expect(result.completed, isTrue);
    },
  );

  test(
    'a chat timeout is NEVER blind-retried: one call, the segment ends',
    () async {
      var calls = 0;
      final runner = AgenticRunner(
        chat: (_, {signal}) async {
          calls++;
          throw const AgentChatTimeout();
        },
        executor: executor,
      );

      final result = await runner.run('do something slow');
      expect(
        calls,
        1,
        reason:
            'retrying an already-timed-out 20-minute call doubles the '
            'damage — the timeout must end the segment after ZERO retries',
      );
      expect(result.endReason, SegmentEndReason.transport);
      expect(result.transportKind, TransportKind.timeout);
      expect('${const AgentChatTimeout()}', isNot(contains('Instance of')));
    },
  );

  test('a generic error still gets the one aggressive-trim retry', () async {
    var calls = 0;
    final runner = AgenticRunner(
      chat: (_, {signal}) async {
        calls++;
        throw Exception('DioException 400 bad response');
      },
      executor: executor,
    );

    await expectLater(runner.run('do something'), throwsA(isA<Exception>()));
    expect(calls, 2, reason: 'the context-overflow retry must be preserved');
  });

  test('drives write → run → done and executes each step', () async {
    File('${workspace.path}/rainbow/pubspec.yaml')
      ..createSync(recursive: true)
      ..writeAsStringSync('name: rainbow');
    final runner = AgenticRunner(
      chat: scripted([
        'Creating the app.\n```tool\n{"tool":"write_file","path":"rainbow/main.dart","content":"void main(){}"}\n```',
        'Running it.\n```tool\n{"tool":"run","command":"dart run rainbow/main.dart"}\n```',
        'Verifying.\n```tool\n{"tool":"verify","path":"rainbow"}\n```',
        'Finished.\n```tool\n{"tool":"done","summary":"Rainbow app ready"}\n```',
      ]),
      executor: verifyingExecutor(),
    );

    final steps = <AgentStep>[];
    final result = await runner.run(
      'crea una app rainbow di test',
      onStep: steps.add,
    );

    expect(File('${workspace.path}/rainbow/main.dart').existsSync(), isTrue);
    expect(steps, hasLength(4));
    expect(steps[0].results.single.call.path, 'rainbow/main.dart');
    expect(steps[1].results.single.output, contains('ran: dart run'));
    expect(steps[2].results.single.output, contains('ANALYZE: passed'));
    expect(result.completed, isTrue);
    expect(result.summary, 'Rainbow app ready');
  });

  group('QA gate', () {
    const write =
        '```tool\n{"tool":"write_file","path":"lib/a.dart","content":"class A {}"}\n```';
    String done(String summary) =>
        '```tool\n{"tool":"done","summary":"$summary"}\n```';

    test('«done» with unchecked code: the runner verifies by itself, and '
        'green closes the task', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final verify = _ScriptedVerify(
        workspaceRoot: workspace.path,
        outputs: [_green],
      );
      final runner = AgenticRunner(
        chat: scripted([write, done('did it')]),
        executor: verify,
      );

      final result = await runner.run('add class A');

      expect(result.completed, isTrue);
      expect(result.endReason, SegmentEndReason.done);
      expect(result.summary, 'did it', reason: 'no ⚠, nothing escaped');
      expect(verify.verifies, hasLength(1));
      expect(result.steps.last.results.map((r) => r.call.tool), [
        ToolType.verify,
        ToolType.done,
      ], reason: 'the check it ran is part of the step, in plain sight');
    });

    test('red: «done» is refused with the real errors, and the model sees '
        'them in its next call', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final seen = <List<AgentTurn>>[];
      final replies = [write, done('first try'), write, done('fixed')];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return AgentChatReply(replies[i++]);
        },
        executor: _ScriptedVerify(
          workspaceRoot: workspace.path,
          outputs: [_red, _green],
        ),
      );

      final result = await runner.run('add class A');

      expect(result.completed, isTrue);
      expect(result.summary, 'fixed');
      expect(seen[2].last.content, contains('WaterGrid'));
      final refusals = result.steps
          .expand((s) => s.results)
          .where((r) => r.call.tool == ToolType.done && !r.ok);
      expect(refusals, hasLength(1));
    });

    test(
      'three reds pause the task: unverified, resumable, not done',
      () async {
        File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
        final runner = AgenticRunner(
          chat: scripted([
            write,
            done('stubborn'),
            done('stubborn'),
            done('stubborn'),
            done('stubborn'),
          ]),
          executor: _ScriptedVerify(
            workspaceRoot: workspace.path,
            outputs: [_red],
          ),
        );

        final result = await runner.run('add class A');

        expect(result.completed, isFalse);
        expect(result.endReason, SegmentEndReason.unverified);
        expect(result.resume, isNotNull);
        expect(result.summary ?? '', isNot(contains('WITHOUT')));
        expect(result.resume!.endReason, SegmentEndReason.unverified);
      },
    );

    test('resuming an unverified pause tells the model what still '
        'fails', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final seen = <List<AgentTurn>>[];
      final replies = [write, done('a'), done('b'), done('c'), done('d')];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return AgentChatReply(replies[i++]);
        },
        executor: _ScriptedVerify(
          workspaceRoot: workspace.path,
          outputs: [_red, _red, _red, _green],
        ),
      );
      final first = await runner.run('add class A');
      final second = await runner.run('', resume: first.resume);

      expect(seen.last.last.content, contains('verify still fails'));
      expect(seen.last.last.content, contains('WaterGrid'));
      expect(second.completed, isTrue);
    });

    test('«no automated gate» closes, and the summary says it is '
        'unverified', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final runner = AgenticRunner(
        chat: scripted([write, done('assembled')]),
        executor: _ScriptedVerify(
          workspaceRoot: workspace.path,
          outputs: [
            (
              true,
              'VERIFY (Assembly): no automated toolchain gate exists — treat '
                  'the work as UNVERIFIED and say so in the summary.',
            ),
          ],
        ),
      );

      final result = await runner.run('build');

      expect(result.completed, isTrue);
      expect(result.summary, contains('assembled'));
      expect(
        result.summary,
        contains('non verificato: nessun controllo automatico per Assembly'),
      );
    });

    test('doc-only writes do not arm the gate', () async {
      final runner = AgenticRunner(
        chat: scripted([
          '```tool\n{"tool":"write_file","path":"README.md","content":"# hi"}\n```',
          '```tool\n{"tool":"done","summary":"docs written"}\n```',
        ]),
        executor: executor,
      );

      final result = await runner.run('write the readme');

      expect(result.completed, isTrue);
      expect(result.summary, 'docs written');
    });

    test('a prose reply with unchecked code is verified too: green is the '
        'answer', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final verify = _ScriptedVerify(
        workspaceRoot: workspace.path,
        outputs: [_green],
      );
      final runner = AgenticRunner(
        chat: scripted([write, 'The app is finished, enjoy!']),
        executor: verify,
      );

      final result = await runner.run('add class A');

      expect(result.completed, isTrue);
      expect(result.endReason, SegmentEndReason.answered);
      expect(verify.verifies, hasLength(1));
    });

    test('a prose reply ends the segment answered, and the verdict is not '
        'done', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final runner = AgenticRunner(
        chat: scripted([write, 'The app is finished, enjoy!']),
        executor: _ScriptedVerify(
          workspaceRoot: workspace.path,
          outputs: [_green],
        ),
      );

      final result = await runner.run('add class A');

      expect(result.completed, isTrue);
      expect(result.endReason, SegmentEndReason.answered);
      // Il verdetto letto come lo leggono la coda, la chat e il driver:
      // «completed» da solo diceva «done».
      final outcome = classifyRun(
        completed: result.completed,
        iterations: result.iterations,
        maxIterations: runner.maxIterations,
        answered: result.endReason == SegmentEndReason.answered,
      );
      expect(outcome.stopCode, StopCode.answered);
      expect(outcome.stopCode, isNot(StopCode.done));
      expect(outcome.verdict, RunVerdict.passedWithConditions);
    });

    test(
      'a prose reply over red code is nudged back with the errors',
      () async {
        File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
        final seen = <List<AgentTurn>>[];
        final replies = [write, 'The app is finished, enjoy!', done('fixed')];
        var i = 0;
        final runner = AgenticRunner(
          chat: (conv, {signal}) async {
            seen.add(List.of(conv));
            return AgentChatReply(replies[i++]);
          },
          executor: _ScriptedVerify(
            workspaceRoot: workspace.path,
            outputs: [_red, _green],
          ),
        );

        final result = await runner.run('add class A');

        expect(seen[2].last.content, contains('WaterGrid'));
        expect(result.completed, isTrue);
        expect(result.summary, 'fixed');
      },
    );

    test('verify + done batched in one message passes the gate', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final runner = AgenticRunner(
        chat: scripted([
          '```tool\n{"tool":"write_file","path":"lib/a.dart","content":"class A {}"}\n```',
          '```tool\n{"tool":"verify"}\n```\n```tool\n{"tool":"done","summary":"batched"}\n```',
        ]),
        executor: verifyingExecutor(),
      );

      final result = await runner.run('add class A');

      expect(result.completed, isTrue);
      expect(result.summary, 'batched');
      final refused = result.steps
          .expand((s) => s.results)
          .any((r) => r.output.contains('not done yet'));
      expect(refused, isFalse, reason: 'batched verify should open the gate');
    });

    test('tool calls after done in the same message do not execute', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final runner = AgenticRunner(
        chat: scripted([
          // done first (gate open — nothing written yet), then a sneaky write.
          '```tool\n{"tool":"done","summary":"early"}\n```\n```tool\n{"tool":"write_file","path":"lib/sneaky.dart","content":"class S {}"}\n```',
        ]),
        executor: verifyingExecutor(),
      );

      final result = await runner.run('do it');

      expect(result.completed, isTrue);
      expect(
        File('${workspace.path}/lib/sneaky.dart').existsSync(),
        isFalse,
        reason: 'a write after done must not run',
      );
    });

    test('verifying a sibling app does not clear the gate for another', () async {
      for (final app in ['app1', 'app2']) {
        File('${workspace.path}/$app/pubspec.yaml')
          ..createSync(recursive: true)
          ..writeAsStringSync('name: $app');
      }
      final verify = _ScriptedVerify(
        workspaceRoot: workspace.path,
        outputs: [_green],
      );
      final runner = AgenticRunner(
        chat: scripted([
          '```tool\n{"tool":"write_file","path":"app2/lib/main.dart","content":"class A {}"}\n```',
          '```tool\n{"tool":"verify","path":"app1"}\n```', // wrong app
          '```tool\n{"tool":"done","summary":"checked"}\n```',
        ]),
        executor: verify,
      );

      final result = await runner.run('build app2');

      expect(result.completed, isTrue);
      expect(verify.verifies.map((c) => c.path), [
        'app1',
        'app2',
      ], reason: 'the runner checked the app that changed, not the sibling');
    });

    test('a mutating run command arms the gate', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final verify = _ScriptedVerify(
        workspaceRoot: workspace.path,
        outputs: [_green],
      );
      final runner = AgenticRunner(
        chat: scripted([
          '```tool\n{"tool":"run","command":"flutter create sub"}\n```',
          '```tool\n{"tool":"done","summary":"created"}\n```',
        ]),
        executor: verify,
      );

      final result = await runner.run('scaffold a subapp');

      expect(result.completed, isTrue);
      expect(result.summary, 'created');
      expect(verify.verifies, hasLength(1), reason: 'the run armed the gate');
    });

    test('plan mode is exempt: nothing real was written', () async {
      final runner = AgenticRunner(
        chat: scripted([
          '```tool\n{"tool":"write_file","path":"lib/a.dart","content":"class A {}"}\n```\n```tool\n{"tool":"done","summary":"planned"}\n```',
        ]),
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
          readOnly: true,
        ),
        planMode: true,
      );

      final result = await runner.run('plan it');

      expect(result.completed, isTrue);
      expect(result.summary, 'planned');
      expect(
        result.steps.expand((s) => s.results).map((r) => r.call.tool),
        isNot(contains(ToolType.verify)),
        reason: 'plan mode never verifies by itself',
      );
    });
  });

  test('stops at maxIterations when the model never finishes', () async {
    final runner = AgenticRunner(
      chat: scripted(
        List.filled(20, '```tool\n{"tool":"run","command":"echo loop"}\n```'),
      ),
      executor: executor,
      maxIterations: 3,
    );

    final result = await runner.run('loop forever');

    expect(result.completed, isFalse);
    expect(result.iterations, 3);
  });

  test('a reply with no tool calls ends the run as a plain answer', () async {
    final runner = AgenticRunner(
      chat: scripted(['Here is my explanation, no actions needed.']),
      executor: executor,
    );

    final result = await runner.run('spiegami come funziona');

    expect(result.completed, isTrue);
    expect(result.steps.single.assistantText, contains('explanation'));
    expect(result.steps.single.results, isEmpty);
  });

  test('prior history is placed between the system prompt and the new '
      'request, giving the agent memory across turns', () async {
    List<AgentTurn>? seen;
    final runner = AgenticRunner(
      chat: (conversation, {signal}) async {
        seen = List.of(conversation);
        return const AgentChatReply('ok');
      },
      executor: executor,
    );

    await runner.run(
      'now show me that file',
      history: const [
        AgentTurn('user', 'create rainbow/main.dart'),
        AgentTurn('assistant', 'Wrote: rainbow/main.dart'),
      ],
    );

    expect(seen, isNotNull);
    expect(seen!.first.role, 'system');
    expect(seen![1].content, 'create rainbow/main.dart');
    expect(seen![2].content, 'Wrote: rainbow/main.dart');
    expect(seen!.last.role, 'user');
    expect(seen!.last.content, 'now show me that file');
  });

  test('read_file returns the file contents to the agent', () async {
    File('${workspace.path}/notes.txt').writeAsStringSync('hello there');
    final runner = AgenticRunner(
      chat: scripted([
        '```tool\n{"tool":"read_file","path":"notes.txt"}\n```',
        '```tool\n{"tool":"done","summary":"read it"}\n```',
      ]),
      executor: executor,
    );

    final result = await runner.run('what is in notes.txt?');

    expect(result.steps.first.results.single.ok, isTrue);
    expect(result.steps.first.results.single.output, contains('hello there'));
  });

  test('failed tool results are fed back and do not abort the run', () async {
    final runner = AgenticRunner(
      chat: scripted([
        '```tool\n{"tool":"write_file","path":"../escape.txt","content":"x"}\n```',
        '```tool\n{"tool":"done","summary":"recovered"}\n```',
      ]),
      executor: executor,
    );

    final result = await runner.run('try something unsafe');

    expect(result.completed, isTrue);
    expect(result.steps.first.results.single.ok, isFalse);
  });

  group('cooperative cancellation (shouldContinue)', () {
    test(
      'stops before the next step when shouldContinue turns false',
      () async {
        var calls = 0;
        var live = true;
        final runner = AgenticRunner(
          chat: scripted(
            List.filled(20, '```tool\n{"tool":"run","command":"echo hi"}\n```'),
          ),
          executor: executor,
        );

        final result = await runner.run(
          'loop until cancelled',
          onStep: (_) {
            calls++;
            if (calls == 2) live = false; // cancel after the 2nd step
          },
          shouldContinue: () => live,
        );

        // 3rd iteration checks shouldContinue → false → breaks before chatting.
        expect(result.iterations, 2);
        expect(result.completed, isFalse);
      },
    );

    test('never even starts if shouldContinue is false up front', () async {
      var calls = 0;
      final runner = AgenticRunner(
        chat: (_, {signal}) async {
          calls++;
          return const AgentChatReply('ok');
        },
        executor: executor,
      );

      final result = await runner.run('do it', shouldContinue: () => false);

      expect(calls, 0, reason: 'a pre-cancelled task must not call the model');
      expect(result.completed, isFalse);
      expect(result.iterations, 0);
    });

    test(
      'null shouldContinue preserves the default run-to-done behavior',
      () async {
        final runner = AgenticRunner(
          chat: scripted(['```tool\n{"tool":"done","summary":"ok"}\n```']),
          executor: executor,
        );

        final result = await runner.run('finish normally');

        expect(result.completed, isTrue);
        expect(result.summary, 'ok');
      },
    );
  });

  group('token usage totals', () {
    test('accumulates per-call usage into the run result', () async {
      final replies = [
        const AgentChatReply(
          '```tool\n{"tool":"run","command":"echo hi"}\n```',
          promptTokens: 10,
          completionTokens: 5,
        ),
        const AgentChatReply(
          '```tool\n{"tool":"done","summary":"ok"}\n```',
          promptTokens: 20,
          completionTokens: 7,
        ),
      ];
      var i = 0;
      final runner = AgenticRunner(
        chat: (_, {signal}) async => replies[i++],
        executor: executor,
      );

      final result = await runner.run('two steps');

      expect(result.completed, isTrue);
      expect(result.promptTokens, 30);
      expect(result.completionTokens, 12);
    });

    test('totals stay null when the backend never reports usage', () async {
      final runner = AgenticRunner(
        chat: scripted(['```tool\n{"tool":"done","summary":"ok"}\n```']),
        executor: executor,
      );

      final result = await runner.run('one step');

      expect(result.promptTokens, isNull);
      expect(result.completionTokens, isNull);
    });
  });

  group('cancellation', () {
    test(
      'signal cancelled before start → zero iterations, not completed',
      () async {
        final signal = CancellationSignal()..cancel();
        var calls = 0;
        final runner = AgenticRunner(
          chat: (conv, {signal}) async {
            calls++;
            return const AgentChatReply('reply');
          },
          executor: executor,
        );
        final result = await runner.run('task', signal: signal);
        expect(result.completed, isFalse);
        expect(result.iterations, 0);
        expect(calls, 0);
      },
    );

    test('AgentRunCancelled from chat ends the run cooperatively', () async {
      final signal = CancellationSignal();
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          // Simulate the transport aborting mid-inference.
          throw const AgentRunCancelled();
        },
        executor: executor,
      );
      final result = await runner.run('task', signal: signal);
      expect(result.completed, isFalse);
      expect(result.steps, isEmpty);
    });

    test('Ferma between the tool calls of one reply: the rest of the reply '
        'does not run', () async {
      final signal = CancellationSignal();
      final ran = <String>[];
      final runner = AgenticRunner(
        chat: scripted([
          [
            for (final n in [1, 2, 3])
              '```tool\n{"tool":"run","command":"echo $n"}\n```',
          ].join('\n'),
        ]),
        executor: AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async {
            ran.add(cmd);
            // Ferma arriva mentre gira il primo comando.
            signal.cancel();
            return ProcessRunResult.ok('ran: $cmd');
          },
        ),
      );

      final told = <AgentStep>[];
      final result = await runner.run(
        'tre comandi',
        signal: signal,
        onStep: told.add,
      );

      expect(ran, hasLength(1));
      expect(ran.single, contains('echo 1'));
      expect(result.endReason, SegmentEndReason.cancelled);
      expect(result.resume, isNull);
      // What was already under way is told all the same: a post that went out
      // while the person pressed «Ferma» must not stay unsaid.
      expect(told.single.results.single.output, contains('ran: echo 1'));
      expect(result.steps.single.results.single.ok, isTrue);
    });

    test('Ferma during the verify the runner runs at done: the task is not '
        'closed, and the next app is not verified', () async {
      for (final app in ['uno', 'due']) {
        File('${workspace.path}/$app/pubspec.yaml')
          ..createSync(recursive: true)
          ..writeAsStringSync('name: $app');
      }
      final signal = CancellationSignal();
      final verify = _ScriptedVerify(
        workspaceRoot: workspace.path,
        outputs: [_green],
        during: signal.cancel,
      );
      final runner = AgenticRunner(
        chat: scripted([
          '```tool\n{"tool":"write_file","path":"uno/lib/a.dart","content":"class A {}"}\n```\n'
              '```tool\n{"tool":"write_file","path":"due/lib/b.dart","content":"class B {}"}\n```',
          '```tool\n{"tool":"done","summary":"fatto"}\n```',
        ]),
        executor: verify,
      );

      final result = await runner.run('due app', signal: signal);

      expect(verify.verifies, hasLength(1));
      expect(result.completed, isFalse);
      expect(result.endReason, SegmentEndReason.cancelled);
    });

    test('attachAbort fires immediately when already cancelled', () {
      final signal = CancellationSignal()..cancel();
      var aborted = false;
      signal.attachAbort(() => aborted = true);
      expect(aborted, isTrue);
    });
  });

  group('persona prompt', () {
    test(
      'personaPrompt is appended to the system turn as a PERSONA block',
      () async {
        List<AgentTurn>? seen;
        final runner = AgenticRunner(
          chat: (conv, {signal}) async {
            seen = conv;
            return const AgentChatReply('ok, nothing to do');
          },
          executor: executor,
          personaPrompt: 'Sei il designer. Cura solo la UI.',
        );
        await runner.run('task');
        final system = seen!.first;
        expect(system.role, 'system');
        expect(system.content, contains('PERSONA:'));
        expect(system.content, contains('Sei il designer. Cura solo la UI.'));
      },
    );

    test(
      'without personaPrompt the system turn has no PERSONA block',
      () async {
        List<AgentTurn>? seen;
        final runner = AgenticRunner(
          chat: (conv, {signal}) async {
            seen = conv;
            return const AgentChatReply('ok');
          },
          executor: executor,
        );
        await runner.run('task');
        expect(seen!.first.content, isNot(contains('PERSONA:')));
      },
    );
  });

  group('identical read-only calls in one reply run once', () {
    test('three identical verify calls run the toolchain once', () async {
      File('${workspace.path}/app/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: app');
      final commands = <String>[];
      final counting = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async {
          commands.add(cmd);
          return ProcessRunResult.ok(
            cmd.contains('flutter analyze') ? 'No issues found!' : 'ok',
          );
        },
      );
      const verify = '```tool\n{"tool":"verify","path":"app"}\n```';
      final runner = AgenticRunner(
        chat: scripted([
          'Checking.\n$verify\n$verify\n$verify',
          '```tool\n{"tool":"done","summary":"ok"}\n```',
        ]),
        executor: counting,
      );

      final result = await runner.run('check the app');

      final analyzes = commands.where((c) => c.contains('flutter analyze'));
      expect(analyzes, hasLength(1));
      // The model still gets one result per call it made, in order.
      final step = result.steps.first;
      expect(step.results, hasLength(3));
      expect(
        step.results.skip(1).every((r) => r.output.contains('same as')),
        isTrue,
      );
    });

    test(
      'repeated run commands are NOT deduplicated: they may mutate',
      () async {
        final commands = <String>[];
        final counting = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async {
            commands.add(cmd);
            return ProcessRunResult.ok('ok');
          },
        );
        const run =
            '```tool\n{"tool":"run","command":"echo x >> log.txt"}\n```';
        final runner = AgenticRunner(
          chat: scripted([
            '$run\n$run',
            '```tool\n{"tool":"done","summary":"ok"}\n```',
          ]),
          executor: counting,
        );

        await runner.run('append twice');
        expect(commands.where((c) => c.contains('echo x')), hasLength(2));
      },
    );

    test('a write in between makes the next identical read run again', () async {
      File('${workspace.path}/a.txt').writeAsStringSync('old');
      const read = '```tool\n{"tool":"read_file","path":"a.txt"}\n```';
      const write =
          '```tool\n{"tool":"write_file","path":"a.txt","content":"new"}\n```';
      final runner = AgenticRunner(
        chat: scripted([
          '$read\n$write\n$read',
          '```tool\n{"tool":"done","summary":"ok"}\n```',
        ]),
        executor: executor,
      );

      final result = await runner.run('update a');
      final results = result.steps.first.results;
      expect(results.first.output, contains('old'));
      expect(results.last.output, contains('new'));
    });

    test('two ranges of the same file are two reads, not one', () async {
      // Il prompt chiede di raggruppare le letture: le righe 1–2 e 4–5 dello
      // stesso file in una risposta erano «identiche» per la chiave, e la
      // seconda tornava «Not run again» senza le righe chieste.
      File('${workspace.path}/f.txt').writeAsStringSync('1\n2\n3\n4\n5\n');
      final runner = AgenticRunner(
        chat: scripted([
          '```tool\n{"tool":"read_file","path":"f.txt","start_line":1,'
              '"end_line":2}\n```\n'
              '```tool\n{"tool":"read_file","path":"f.txt","start_line":4,'
              '"end_line":5}\n```',
          '```tool\n{"tool":"done","summary":"ok"}\n```',
        ]),
        executor: executor,
      );

      final result = await runner.run('guarda f');
      final results = result.steps.first.results;
      expect(results.last.output, isNot(contains('Not run again')));
      expect(results.last.output, 'Contents of f.txt (lines 4–5 of 5):\n4\n5');
    });
  });

  group('deny and continue', () {
    const blocked = '```tool\n{"tool":"run","command":"rm -rf /"}\n```';
    const read = '```tool\n{"tool":"list_dir","path":"."}\n```';
    const done = '```tool\n{"tool":"done","summary":"ok"}\n```';

    test('three refused calls in a row stop the run for the person', () async {
      final runner = AgenticRunner(
        chat: scripted([blocked, blocked, blocked, done]),
        executor: executor,
      );
      final result = await runner.run('pulisci');
      expect(result.endReason, SegmentEndReason.refused);
      expect(result.steps, hasLength(3));
      expect(result.completed, isFalse);
      expect(result.resume, isNotNull);
    });

    test(
      'a call that goes through in between starts the count again',
      () async {
        final runner = AgenticRunner(
          chat: scripted([blocked, blocked, read, blocked, blocked, done]),
          executor: executor,
        );
        final result = await runner.run('pulisci');
        expect(result.completed, isTrue);
      },
    );

    test('a resumed run is told not to try them again', () async {
      final first = await AgenticRunner(
        chat: scripted([blocked, blocked, blocked]),
        executor: executor,
      ).run('pulisci');
      final seen = <List<AgentTurn>>[];
      await AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add([...conv]);
          return const AgentChatReply(done);
        },
        executor: executor,
      ).run('pulisci', resume: first.resume);
      expect(
        seen.first.last.content,
        contains(AgenticRunner.refusedResumeNote),
      );
    });
  });

  group('the reviewer before done', () {
    test('gaps send the run back once; the second done closes', () async {
      final reviews = <DoneReview>[];
      final runner = AgenticRunner(
        chat: scripted([
          '```tool\n{"tool":"write_file","path":"notes.txt","content":"uno"}\n```',
          '```tool\n{"tool":"done","summary":"scritto"}\n```',
          '```tool\n{"tool":"done","summary":"ancora"}\n```',
        ]),
        executor: executor,
        doneReviewer: _FakeReviewer(reviews, '- notes.txt: manca «due»'),
      );

      final result = await runner.run('scrivi uno e due in notes.txt');

      expect(reviews, hasLength(1), reason: 'once per segment');
      expect(reviews.single.request, contains('scrivi uno e due'));
      expect(reviews.single.files['notes.txt'], 'uno');
      final refused = result.steps[1].results.single;
      expect(refused.ok, isFalse);
      expect(refused.output, contains('manca «due»'));
      expect(result.completed, isTrue);
      expect(result.steps, hasLength(3));
    });

    test('the request carries its goals, and the review names the open '
        'ones', () async {
      final reviews = <DoneReview>[];
      final seen = <List<AgentTurn>>[];
      final replies = [
        '```tool\n{"tool":"write_file","path":"notes.txt","content":"uno"}\n```',
        '```tool\n{"tool":"done","summary":"fatto"}\n```',
        '```tool\n{"tool":"done","summary":"fatto"}\n```',
      ];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add([...conv]);
          return AgentChatReply(replies[i++]);
        },
        executor: executor,
        doneReviewer: _FakeReviewer(
          reviews,
          '- #2: notes.txt: manca «due»',
          goals: ['scrivere uno', 'scrivere due'],
        ),
      );

      final result = await runner.run(
        'scrivi uno in notes.txt\npoi scrivi due\nsenza toccare altro',
      );

      final request = seen.first.last.content;
      expect(request, startsWith('scrivi uno in notes.txt'));
      expect(request, contains(DoneReviewer.goalsHeading));
      expect(request, contains('2. scrivere due'));
      expect(reviews.single.request, contains('1. scrivere uno'));
      expect(
        result.steps[1].results.single.output,
        contains('Goals that do not pass yet: #2.'),
      );
    });

    test('a plan-mode run asks for no goals', () async {
      final seen = <List<AgentTurn>>[];
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add([...conv]);
          return const AgentChatReply(
            '```tool\n{"tool":"done","summary":"piano"}\n```',
          );
        },
        executor: executor,
        planMode: true,
        doneReviewer: _FakeReviewer([], null, goals: ['a', 'b']),
      );
      await runner.run('pianifica\nil lavoro\nin tre righe');
      expect(seen.first.last.content, 'pianifica\nil lavoro\nin tre righe');
    });

    test('a run that changed nothing is not reviewed', () async {
      final reviews = <DoneReview>[];
      final runner = AgenticRunner(
        chat: scripted(['```tool\n{"tool":"done","summary":"niente"}\n```']),
        executor: executor,
        doneReviewer: _FakeReviewer(reviews, '- tutto'),
      );

      final result = await runner.run('dimmi qualcosa');

      expect(reviews, isEmpty);
      expect(result.completed, isTrue);
    });

    test('PASS closes at the first done', () async {
      final reviews = <DoneReview>[];
      final runner = AgenticRunner(
        chat: scripted([
          '```tool\n{"tool":"write_file","path":"a.txt","content":"x"}\n```',
          '```tool\n{"tool":"done","summary":"ok"}\n```',
        ]),
        executor: executor,
        doneReviewer: _FakeReviewer(reviews, null),
      );

      final result = await runner.run('scrivi a.txt');

      expect(reviews, hasLength(1));
      expect(result.completed, isTrue);
      expect(result.steps, hasLength(2));
    });
  });

  group('context trimming on long runs', () {
    test('the user request survives: the model never loses the goal', () async {
      // Big files make every read result large, so the budget overflows
      // after a few steps.
      for (var n = 0; n < 6; n++) {
        File('${workspace.path}/f$n.txt').writeAsStringSync('x' * 5000);
      }
      final seen = <List<AgentTurn>>[];
      var step = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          final n = step++;
          return AgentChatReply(
            n < 6
                ? '```tool\n{"tool":"read_file","path":"f$n.txt"}\n```'
                : '```tool\n{"tool":"done","summary":"ok"}\n```',
          );
        },
        executor: executor,
        maxContextChars: 12000,
      );

      await runner.run('OBIETTIVO: conta le x nei file');

      final last = seen.last;
      expect(
        last.any((t) => t.content.contains('OBIETTIVO: conta le x')),
        isTrue,
        reason: 'the request was trimmed away',
      );
      // What was dropped is named, not silently gone.
      expect(
        last.any((t) => t.content.contains('earlier steps omitted')),
        isTrue,
      );
      expect(last.first.role, 'system');
    });

    test(
      'the dropped steps leave what they did: the files read are named',
      () async {
        for (var n = 0; n < 6; n++) {
          File('${workspace.path}/f$n.txt').writeAsStringSync('x' * 5000);
        }
        final seen = <List<AgentTurn>>[];
        var step = 0;
        final runner = AgenticRunner(
          chat: (conv, {signal}) async {
            seen.add(List.of(conv));
            final n = step++;
            return AgentChatReply(
              n < 6
                  ? '```tool\n{"tool":"read_file","path":"f$n.txt"}\n```'
                  : '```tool\n{"tool":"done","summary":"ok"}\n```',
            );
          },
          executor: executor,
          maxContextChars: 12000,
        );

        await runner.run('OBIETTIVO: conta le x nei file');

        final task = seen.last.firstWhere(
          (t) => t.content.contains('OBIETTIVO'),
        );
        expect(task.content, contains('What they did:'));
        expect(task.content, contains('files read: f0.txt'));
        // Only what was dropped: the latest read is still in the context.
        expect(task.content, isNot(contains('f5.txt')));
      },
    );

    test('older chat history goes before any step of this run', () {
      final conv = [
        const AgentTurn('system', 'S'),
        AgentTurn('user', 'old question ${'h' * 300}'),
        AgentTurn('assistant', 'old answer ${'h' * 300}'),
        const AgentTurn('user', 'TASK'),
        AgentTurn('assistant', 'step1 ${'s' * 300}'),
        AgentTurn('user', 'result1 ${'s' * 300}'),
      ];
      final out = AgenticRunner.trimConversation(conv, 700, request: 3);
      final text = out.map((t) => t.content).join('|');
      expect(text, contains('TASK'));
      expect(text, contains('step1'));
      expect(text, contains('result1'));
      expect(text, isNot(contains('old question')));
      expect(text, isNot(contains('omitted')));
    });

    /// Dopo il prompt di sistema: utente, assistente, utente… I template
    /// che pretendono l'alternanza rifiutano tutto il resto.
    void expectAlternation(List<AgentTurn> out) {
      expect(out.first.role, 'system');
      for (var k = 1; k < out.length; k++) {
        expect(
          out[k].role,
          k.isOdd ? 'user' : 'assistant',
          reason: 'turn $k of ${out.map((t) => t.role).join(', ')}',
        );
      }
    }

    test('steps dropped up to a tool-results turn: still user, assistant, '
        'user — the latest results and their note stay', () {
      final conv = [
        const AgentTurn('system', 'S'),
        const AgentTurn('user', 'TASK'),
        AgentTurn('assistant', 'step1 ${'a' * 3000}'),
        AgentTurn('user', 'result1 ${'r' * 3000}'),
        AgentTurn('assistant', 'step2 ${'a' * 3000}'),
        const AgentTurn('user', 'result2\n\nNOTE: fix the errors'),
      ];
      final out = AgenticRunner.trimConversation(conv, 2000, request: 1);
      expectAlternation(out);
      final text = out.map((t) => t.content).join('|');
      expect(text, contains('TASK'));
      expect(text, contains('NOTE: fix the errors'));
      expect(text, contains('earlier steps omitted'));
    });

    test('a long run resumed with an autopilot note: every call it sends '
        'alternates', () async {
      for (var n = 0; n < 8; n++) {
        File('${workspace.path}/f$n.txt').writeAsStringSync('$n' * 3500);
      }
      final seen = <List<AgentTurn>>[];
      var step = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          final n = step++ % 8;
          return AgentChatReply(
            '${'pensiero ' * (n * 60)}\n'
            '```tool\n{"tool":"read_file","path":"f$n.txt"}\n```',
          );
        },
        executor: executor,
        maxIterations: 4,
        maxContextChars: 12000,
      );

      final first = await runner.run('OBIETTIVO: leggi tutto');
      await runner.run(
        '',
        resume: first.resume,
        note: 'NOTE: you only read; change something or call done.',
      );

      expect(seen, hasLength(8));
      expect(
        seen[4].map((t) => t.content).join('|'),
        contains('NOTE: you only read'),
        reason: 'the first call of the resumed segment carries the note',
      );
      for (final call in seen) {
        expectAlternation(call);
      }
    });

    test('a resume note at the end of a full results turn is not the part '
        'the turn cap cuts', () async {
      // A results turn is built to fill the cap, and the note goes in its
      // tail: the cap keeps the head, so the note, which says what to do
      // next, was exactly what fell off.
      final seen = <List<AgentTurn>>[];
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return const AgentChatReply(
            '```tool\n{"tool":"done","summary":"ok"}\n```',
          );
        },
        executor: executor,
        maxContextChars: 12000,
      );
      final cap = AgenticRunner.turnCap(12000);
      SuspendedRun transcript() => SuspendedRun(
        conversation: [
          const AgentTurn('system', 'S'),
          const AgentTurn('user', 'TASK'),
          const AgentTurn('assistant', '```tool\n{"tool":"list_dir"}\n```'),
          AgentTurn('user', 'Tool results:\n${'r' * (cap - 14)}'),
        ],
        request: 1,
      );

      for (final note in <String?>[
        AgenticRunner.abortedNote,
        'NOTA DEL PILOTA',
        null,
      ]) {
        seen.clear();
        await runner.run('', resume: transcript(), note: note);

        final sent = seen.single.last.content;
        final said = note ?? 'You were stopped at the step limit';
        expect(sent, contains(said), reason: 'the model is told: $note');
        expect(sent.split(said), hasLength(2), reason: 'once');
        expect(sent.length, lessThanOrEqualTo(cap));
        expect(sent, startsWith('Tool results:'));
        expect(
          sent,
          contains('…[turn cut to fit the context window]'),
          reason: 'what was cut to make room is said, as the cap says it',
        );
        expectAlternation(seen.single);
      }
    });

    test(
      'a resume note on a turn that has room leaves the turn whole',
      () async {
        final seen = <List<AgentTurn>>[];
        final runner = AgenticRunner(
          chat: (conv, {signal}) async {
            seen.add(List.of(conv));
            return const AgentChatReply(
              '```tool\n{"tool":"done","summary":"ok"}\n```',
            );
          },
          executor: executor,
          maxContextChars: 12000,
        );
        await runner.run(
          '',
          resume: const SuspendedRun(
            conversation: [
              AgentTurn('system', 'S'),
              AgentTurn('user', 'TASK'),
              AgentTurn('assistant', 'a'),
              AgentTurn('user', 'Tool results:\nrisultato'),
            ],
            request: 1,
          ),
          note: 'NOTA',
        );
        expect(seen.single.last.content, 'Tool results:\nrisultato\n\nNOTA');
      },
    );

    test('older history cut down to an answer without its question: the '
        'answer goes too', () {
      final conv = [
        const AgentTurn('system', 'S'),
        AgentTurn('user', 'old question ${'h' * 600}'),
        const AgentTurn('assistant', 'old answer'),
        const AgentTurn('user', 'TASK'),
        const AgentTurn('assistant', 'step1'),
        const AgentTurn('user', 'result1'),
      ];
      final out = AgenticRunner.trimConversation(conv, 300, request: 3);
      expectAlternation(out);
      expect(out.map((t) => t.content).join('|'), contains('TASK'));
    });

    test('everything fits: the conversation is returned as is', () {
      final conv = [
        const AgentTurn('system', 'S'),
        const AgentTurn('user', 'TASK'),
        const AgentTurn('assistant', 'a'),
      ];
      expect(
        AgenticRunner.trimConversation(conv, 1000, request: 1),
        orderedEquals(conv),
      );
    });
  });

  group('replies cut off at the length cap', () {
    test('a truncated reply with no tool call is nudged, not taken as the '
        'answer', () async {
      final replies = [
        const AgentChatReply(
          'Let me think... and think... and',
          truncated: true,
        ),
        const AgentChatReply('```tool\n{"tool":"done","summary":"ok"}\n```'),
      ];
      final seen = <List<AgentTurn>>[];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return replies[i++];
        },
        executor: executor,
      );

      final result = await runner.run('do it');

      expect(result.summary, 'ok');
      expect(seen.last.last.content, contains('length limit'));
    });

    test(
      "a cut reply's last fenced call is dropped and the model is nudged",
      () async {
        // rete7 (2026-10-21): the reply hit the cap INSIDE an edit_file
        // block. The block still parsed (the fence pattern accepts an
        // unterminated block), the cut call ran with new_text null, and
        // nothing nudged the model: the truncation path only fired when no
        // call parsed at all. Now the last fenced call of a cut reply is the
        // cut one and is dropped; with nothing left, the nudge asks for a
        // shorter reply.
        final file = File('${workspace.path}/lib/a.dart')
          ..createSync(recursive: true)
          ..writeAsStringSync('class A {}\n');
        final replies = [
          const AgentChatReply(
            'Aggiungo il campo.\n```tool\n'
            '{"tool":"edit_file","path":"lib/a.dart","old_text":"class A {}",'
            '"new_text":"class A {\n  final int x',
            truncated: true,
          ),
          const AgentChatReply('```tool\n{"tool":"done","summary":"ok"}\n```'),
        ];
        final seen = <List<AgentTurn>>[];
        var i = 0;
        final runner = AgenticRunner(
          chat: (conv, {signal}) async {
            seen.add(List.of(conv));
            return replies[i++];
          },
          executor: executor,
        );

        final result = await runner.run('add x');

        expect(result.summary, 'ok');
        expect(file.readAsStringSync(), 'class A {}\n', reason: 'not run');
        expect(result.steps.first.results, isEmpty);
        expect(seen.last.last.content, contains('length limit'));
      },
    );

    test('a complete call before the cut one still runs, and the model is '
        'told the last was cut', () async {
      final replies = [
        const AgentChatReply(
          '```tool\n{"tool":"write_file","path":"lib/b.dart",'
          '"content":"class B {}"}\n```\n'
          '```tool\n{"tool":"write_file","path":"lib/c.dart",'
          '"content":"class C {\n  final int',
          truncated: true,
        ),
        const AgentChatReply('```tool\n{"tool":"done","summary":"ok"}\n```'),
      ];
      final seen = <List<AgentTurn>>[];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return replies[i++];
        },
        executor: executor,
      );

      final result = await runner.run('write b and c');

      expect(result.summary, startsWith('ok'));
      expect(File('${workspace.path}/lib/b.dart').existsSync(), isTrue);
      expect(File('${workspace.path}/lib/c.dart').existsSync(), isFalse);
      expect(result.steps.first.results, hasLength(1));
      expect(seen.last.last.content, contains('Wrote lib/b.dart'));
      expect(seen.last.last.content, contains('length limit'));
    });

    test('a cut reply whose last block closed runs that call, with no cut '
        'note', () async {
      // Il limite è arrivato DOPO la ``` di chiusura: la chiamata è intera.
      // Prima l'ultima chiamata di una risposta tagliata si scartava sempre,
      // anche chiusa, e un'azione valida andava persa.
      final replies = [
        const AgentChatReply(
          'Scrivo il file.\n```tool\n{"tool":"write_file","path":"lib/d.dart",'
          '"content":"class D {}"}\n```\nPoi verifico che',
          truncated: true,
        ),
        const AgentChatReply('```tool\n{"tool":"done","summary":"ok"}\n```'),
      ];
      final seen = <List<AgentTurn>>[];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return replies[i++];
        },
        executor: executor,
      );

      final result = await runner.run('write d');

      expect(result.summary, startsWith('ok'));
      expect(File('${workspace.path}/lib/d.dart').existsSync(), isTrue);
      expect(result.steps.first.results, hasLength(1));
      expect(seen.last.last.content, contains('Wrote lib/d.dart'));
      expect(seen.last.last.content, isNot(contains('length limit')));
    });

    test('a cut reply: the closed block runs, the open one after it does '
        'not', () async {
      final replies = [
        const AgentChatReply(
          '```tool\n{"tool":"write_file","path":"lib/e.dart",'
          '"content":"class E {}"}\n```\n'
          '```tool\n{"tool":"write_file","path":"lib/f.dart",'
          '"content":"class F {}"}\n```\n'
          '```tool\n{"tool":"write_file","path":"lib/g.dart",'
          '"content":"class G {\n  final',
          truncated: true,
        ),
        const AgentChatReply('```tool\n{"tool":"done","summary":"ok"}\n```'),
      ];
      final seen = <List<AgentTurn>>[];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return replies[i++];
        },
        executor: executor,
      );

      final result = await runner.run('write e f g');

      expect(result.summary, startsWith('ok'));
      expect(File('${workspace.path}/lib/e.dart').existsSync(), isTrue);
      expect(File('${workspace.path}/lib/f.dart').existsSync(), isTrue);
      expect(File('${workspace.path}/lib/g.dart').existsSync(), isFalse);
      expect(result.steps.first.results, hasLength(2));
      expect(seen.last.last.content, contains('length limit'));
    });

    test('a cut reply whose ``` sits inside the JSON content does not run '
        'the truncated call', () async {
      // Review: il corpo fino alla prima ``` finisce con `}`, ma la ```
      // è nella stringa: il recupero permissivo darebbe `const x = {a: "b`.
      final replies = [
        const AgentChatReply(
          '```tool\n{"tool":"write_file","path":"x.md","content":"const x = '
          '{a: "b"}\n```js\nfoo',
          truncated: true,
        ),
        const AgentChatReply('```tool\n{"tool":"done","summary":"ok"}\n```'),
      ];
      final seen = <List<AgentTurn>>[];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return replies[i++];
        },
        executor: executor,
      );

      final result = await runner.run('write x');

      expect(result.summary, startsWith('ok'));
      expect(File('${workspace.path}/x.md').existsSync(), isFalse);
      expect(result.steps.first.results, isEmpty);
      expect(seen.last.last.content, contains('length limit'));
    });

    test('a native tool call in a cut reply is whole, and runs', () async {
      // The server closed it: a native call is structurally sound whatever
      // the text around it looked like.
      final replies = [
        const AgentChatReply(
          'and the explanation goes on and on and',
          toolCalls: [
            AgentToolCall(
              tool: ToolType.writeFile,
              path: 'lib/n.dart',
              content: 'class N {}',
            ),
          ],
          truncated: true,
        ),
        const AgentChatReply('```tool\n{"tool":"done","summary":"ok"}\n```'),
      ];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async => replies[i++],
        executor: executor,
      );

      final result = await runner.run('write n');

      expect(result.summary, startsWith('ok'));
      expect(File('${workspace.path}/lib/n.dart').existsSync(), isTrue);
    });

    test(
      'cut off again and again: a pause to resume, not the answer',
      () async {
        final runner = AgenticRunner(
          chat: (conv, {signal}) async =>
              const AgentChatReply('think think think', truncated: true),
          executor: executor,
        );

        final result = await runner.run('do it');

        expect(result.completed, isFalse);
        expect(result.endReason, SegmentEndReason.truncated);
        expect(result.steps, hasLength(3));
        final seen = <List<AgentTurn>>[];
        final again = AgenticRunner(
          chat: (conv, {signal}) async {
            seen.add(List.of(conv));
            return const AgentChatReply(
              '```tool\n{"tool":"done","summary":"ok"}\n```',
            );
          },
          executor: executor,
        );
        await again.run('', resume: result.resume);
        expect(
          seen.single.last.content,
          contains('emit exactly one tool call'),
        );
      },
    );
  });

  group('tool results sized to the context budget', () {
    /// A source-like file of exactly [length] chars, every line distinct, so
    /// "the model saw it" means the whole text, not one repeated line.
    String fixture(String name, int length) {
      final buf = StringBuffer();
      var n = 1;
      while (buf.length < length) {
        buf.write('  final v$n = $name.compute($n); // $name riga $n\n');
        n++;
      }
      return buf.toString().substring(0, length);
    }

    /// Runs one reply carrying [replyCalls], then done; returns the
    /// conversation of the SECOND model call — what the model got back.
    Future<List<AgentTurn>> afterOneStep(
      String replyCalls, {
      required int budget,
      AgentToolExecutor? exec,
    }) async {
      final seen = <List<AgentTurn>>[];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return AgentChatReply(
            i++ == 0
                ? replyCalls
                : '```tool\n{"tool":"done","summary":"ok"}\n```',
          );
        },
        executor: exec ?? executor,
        maxContextChars: budget,
      );
      await runner.run('ripara il gioco');
      return seen[1];
    }

    String read(String path) =>
        '```tool\n{"tool":"read_file","path":"$path"}\n```';

    // Le tre letture del primo passo di «Chat 1» (rete7): prima il modello
    // ne vedeva 5.981 caratteri della prima e zero delle altre due.
    final files = {
      'lib/game/game_screen.dart': 6521,
      'lib/game/water_grid.dart': 7002,
      'lib/game/levels.dart': 4594,
    };

    void writeFixtures() {
      for (final e in files.entries) {
        File('${workspace.path}/${e.key}')
          ..createSync(recursive: true)
          ..writeAsStringSync(fixture(e.key.split('/').last, e.value));
      }
    }

    test('on a 120K budget the model sees all three files in full', () async {
      writeFixtures();
      final conv = await afterOneStep(
        files.keys.map(read).join('\n'),
        budget: 120000,
      );
      final results = conv.last.content;
      for (final e in files.entries) {
        expect(
          results,
          contains(fixture(e.key.split('/').last, e.value)),
          reason: '${e.key} must reach the model whole',
        );
      }
      expect(results, isNot(contains('context limit')));
    });

    test(
      'on a 24K budget each file gets its share and its own marker',
      () async {
        writeFixtures();
        final conv = await afterOneStep(
          files.keys.map(read).join('\n'),
          budget: 24000,
        );
        final results = conv.last.content;
        expect(results.length, lessThanOrEqualTo(6000));
        for (final e in files.entries) {
          final text = fixture(e.key.split('/').last, e.value);
          expect(
            results,
            contains(text.substring(0, 1500)),
            reason: 'the first file must not take the whole turn',
          );
          expect(
            RegExp(
              r'context limit: showed lines 1–\d+ of \d+ of '
              '${RegExp.escape(e.key)}',
            ).hasMatch(results),
            isTrue,
            reason: '${e.key} needs its own marker naming what is missing',
          );
        }
      },
    );

    test('a small result next to a huge one is never cut', () async {
      File('${workspace.path}/small.txt').writeAsStringSync('s' * 300);
      File(
        '${workspace.path}/big.txt',
      ).writeAsStringSync(fixture('big', 20000));
      final conv = await afterOneStep(
        '${read('small.txt')}\n${read('big.txt')}',
        budget: 24000,
      );
      final results = conv.last.content;
      expect(results, contains('s' * 300));
      expect(results, isNot(contains('of small.txt; the rest')));
      expect(results, contains('of big.txt; the rest was NOT shown'));
    });

    test('a long command output is cut keeping its tail', () async {
      final noisy = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.failed(
          'HEAD-OF-OUTPUT\n${'compiling...\n' * 2000}'
          "lib/a.dart:3:5: Error: Undefined name 'x'.",
        ),
      );
      final conv = await afterOneStep(
        '```tool\n{"tool":"run","command":"dart compile exe a.dart"}\n```',
        budget: 24000,
        exec: noisy,
      );
      final results = conv.last.content;
      expect(results, contains("Undefined name 'x'"));
      expect(results, isNot(contains('HEAD-OF-OUTPUT')));
      expect(results, contains('context limit'));
    });

    test('the context marker is not read_file\'s own «…[truncated]»', () async {
      // Sotto il tetto del read_file (8.000): l'unico taglio è del contesto.
      File('${workspace.path}/big.txt').writeAsStringSync(fixture('big', 7500));
      final conv = await afterOneStep(read('big.txt'), budget: 24000);
      final results = conv.last.content;
      expect(results, contains('context limit'));
      expect(results, isNot(contains('…[truncated]')));
    });

    test('trimConversation still caps turns at 6,000 on a small budget', () {
      final conv = [
        const AgentTurn('system', 'S'),
        const AgentTurn('user', 'TASK'),
        AgentTurn('assistant', 'a' * 10000),
      ];
      final out = AgenticRunner.trimConversation(conv, 6000, request: 1);
      final turn = out.last.content;
      expect(turn, startsWith('a' * 6000));
      expect(turn, isNot(contains('a' * 6001)));
      expect(turn, contains('…[turn cut to fit the context window]'));
      expect(turn, isNot(contains('…[truncated]')));
    });

    test('a 120K budget lets one turn hold 30K', () {
      final conv = [
        const AgentTurn('system', 'S'),
        const AgentTurn('user', 'TASK'),
        AgentTurn('user', 'r' * 25000),
      ];
      final out = AgenticRunner.trimConversation(conv, 120000, request: 1);
      expect(out.last.content, 'r' * 25000);
    });

    test('soloResultRoom: the room of a result alone in its turn', () {
      // The turn's frame (5,923 at 24K) minus the notes that may share it
      // (final review I7): the cut-call note and a verify note.
      expect(
        AgenticRunner.soloResultRoom(24000),
        5923 - AgenticRunner.turnNotesReserve,
      );
      expect(
        AgenticRunner.soloResultRoom(120000),
        29923 - AgenticRunner.turnNotesReserve,
      );
      expect(
        AgenticRunner.turnNotesReserve,
        greaterThan(
          AgenticRunner.verifiedGreenNote.length +
              AgenticRunner.verifyAgainNote.length ~/ 2,
        ),
      );
    });

    test(
      'a lone browser read keeps its last line next to the cut-call note',
      () async {
        final page = [
          '- Page URL: https://x.test/',
          '- Page Title: Tanti link',
          for (var i = 0; i < 400; i++) ...[
            '- link "Link numero $i" [ref=e$i] [cursor=pointer]:',
            '- paragraph: Paragrafo $i',
          ],
        ].join('\n');
        final exec = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
          browser: BrowserSession(
            choose: () async => const BrainiacChrome(profileId: 'p'),
            forgetChoice: () {},
            connect: (_) async => _PageBackend(page),
          ),
          browserReadChars: AgenticRunner.soloResultRoom(24000),
        );
        final seen = <List<AgentTurn>>[];
        var i = 0;
        final runner = AgenticRunner(
          chat: (conv, {signal}) async {
            seen.add(List.of(conv));
            return i++ == 0
                ? const AgentChatReply(
                    '```tool\n{"tool":"browser","action":"read"}\n```\n'
                    '```tool\n{"tool":"run","command":"ls',
                    truncated: true,
                  )
                : const AgentChatReply(
                    '```tool\n{"tool":"done","summary":"ok"}\n```',
                  );
          },
          executor: exec,
          maxContextChars: 24000,
        );
        await runner.run('leggi la pagina');
        final results = seen[1].last.content;
        expect(results, contains('last tool call was cut off'));
        expect(results, contains('[… pagina tagliata'));
        expect(results, isNot(contains('more lines')));
      },
    );

    test(
      'a clipped browser tab list says to read the page, not to repeat it',
      () async {
        // open now answers with title and URL only; a long tab list is the
        // non-read result that can still be clipped.
        // Le schede di Playwright arrivano in JSON (sesta revisione).
        final page =
            '### Result\n[${[for (var i = 0; i < 600; i++) '[false,"https://x.test/$i","Scheda numero $i con un titolo lungo"]'].join(',')}]';
        final exec = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
          browser: BrowserSession(
            choose: () async => const BrainiacChrome(profileId: 'p'),
            forgetChoice: () {},
            connect: (_) async => _PageBackend(page),
          ),
        );
        const tabs = '```tool\n{"tool":"browser","action":"tabs"}\n```';
        final conv = await afterOneStep(
          '$tabs\n$tabs',
          budget: 24000,
          exec: exec,
        );
        final results = conv.last.content;
        expect(results, contains('read the page to see the rest]'));
        expect(results, isNot(contains('repeat this browser read alone')));
      },
    );

    test('two browser reads in one step are cut at a line end', () async {
      final page = [
        '- Page URL: https://x.test/',
        '- Page Title: Tanti link',
        for (var i = 0; i < 400; i++) ...[
          '- link "Link numero $i" [ref=e$i] [cursor=pointer]:',
          '- paragraph: Paragrafo $i',
        ],
      ].join('\n');
      final exec = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
        browser: BrowserSession(
          choose: () async => const BrainiacChrome(profileId: 'p'),
          forgetChoice: () {},
          connect: (_) async => _PageBackend(page),
        ),
        browserReadChars: AgenticRunner.soloResultRoom(24000),
      );
      const read = '```tool\n{"tool":"browser","action":"read"}\n```';
      final conv = await afterOneStep(
        '$read\n$read',
        budget: 24000,
        exec: exec,
      );
      final results = conv.last.content;
      expect(results, contains('more lines: repeat this browser read alone]'));
      expect(results, isNot(contains('context limit: ')));
    });
  });

  group('a run stopped at the step limit can be resumed', () {
    test('a limit stop carries the transcript to resume from', () async {
      File('${workspace.path}/a.txt').writeAsStringSync('AAA');
      final runner = AgenticRunner(
        chat: scripted(
          List.filled(5, '```tool\n{"tool":"read_file","path":"a.txt"}\n```'),
        ),
        executor: executor,
        maxIterations: 2,
      );

      final result = await runner.run('leggi a.txt');

      expect(result.completed, isFalse);
      final resume = result.resume;
      expect(resume, isNotNull);
      expect(resume!.resumes, 0);
      expect(resume.conversation.first.role, 'system');
      expect(resume.conversation[resume.request].content, 'leggi a.txt');
    });

    test('run(resume:) continues the same conversation, one system prompt, '
        'with a continue note', () async {
      File('${workspace.path}/a.txt').writeAsStringSync('AAA-CONTENT');
      final seen = <List<AgentTurn>>[];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return AgentChatReply(
            i++ < 2
                ? '```tool\n{"tool":"read_file","path":"a.txt"}\n```'
                : '```tool\n{"tool":"done","summary":"finito"}\n```',
          );
        },
        executor: executor,
        maxIterations: 2,
      );
      final first = await runner.run('leggi a.txt');

      final second = await runner.run('', resume: first.resume);

      final call = seen[2];
      expect(call.where((t) => t.role == 'system'), hasLength(1));
      expect(call.first.role, 'system');
      expect(
        call.map((t) => t.content).join('\n'),
        contains('AAA-CONTENT'),
        reason: 'the earlier tool turns come back',
      );
      expect(call.last.role, 'user');
      expect(call.last.content, contains('stopped at the step limit'));
      expect(call.last.content, contains('2 more steps'));
      expect(call.where((t) => t.content == 'leggi a.txt'), hasLength(1));
      expect(second.completed, isTrue);
      expect(second.summary, 'finito');
      expect(second.iterations, 1, reason: 'steps count from 0 again');
      expect(second.resume, isNull);
      // Nessun turno utente doppio: i template che pretendono l'alternanza
      // dei ruoli rifiuterebbero la richiesta.
      for (var k = 1; k < call.length; k++) {
        expect(
          call[k].role == 'user' && call[k - 1].role == 'user',
          isFalse,
          reason: 'two user turns in a row at $k',
        );
      }
    });

    test('a resumed run with unverified code verifies at its first done, '
        'whatever earlier segments were refused', () async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final runner = AgenticRunner(
        chat: scripted([
          '```tool\n{"tool":"write_file","path":"lib/a.dart","content":"class A {}"}\n```',
        ]),
        executor: verifyingExecutor(),
        maxIterations: 1,
      );
      final first = await runner.run('aggiungi A');
      expect(first.resume!.dirty, isNotEmpty);
      // Un segmento precedente aveva già esaurito i rifiuti: il tetto vale
      // per segmento, non per compito.
      final spent = SuspendedRun(
        conversation: first.resume!.conversation,
        request: first.resume!.request,
        dirty: first.resume!.dirty,
        gateRefusals: 3,
      );

      // Rossa la prima volta: con i rifiuti di prima portati nella ripresa
      // il primo rosso chiudeva il segmento come «non verificato», senza
      // lasciare al modello il passo per correggere. Con una verifica
      // verde questo test passava anche col tetto portato.
      final verify = _ScriptedVerify(
        workspaceRoot: workspace.path,
        outputs: [_red, _green],
      );
      final resumed = AgenticRunner(
        chat: scripted([
          '```tool\n{"tool":"done","summary":"fatto"}\n```',
          '```tool\n{"tool":"write_file","path":"lib/a.dart","content":"class A { A(); }"}\n```',
          '```tool\n{"tool":"done","summary":"fatto"}\n```',
        ]),
        executor: verify,
        maxIterations: 5,
      );
      final second = await resumed.run('', resume: spent);

      expect(second.endReason, SegmentEndReason.done);
      expect(second.completed, isTrue);
      expect(second.summary, 'fatto');
      expect(verify.verifies, hasLength(2));
    });

    test('a second stop counts the resumes', () async {
      final runner = AgenticRunner(
        chat: scripted(
          List.filled(9, '```tool\n{"tool":"run","command":"echo x"}\n```'),
        ),
        executor: executor,
        maxIterations: 1,
      );
      final first = await runner.run('loop');
      final second = await runner.run('', resume: first.resume);
      expect(second.resume!.resumes, 1);
      expect(
        second.resume!.conversation.length,
        greaterThan(first.resume!.conversation.length),
      );
    });

    test('a cancelled run cannot be resumed', () async {
      final signal = CancellationSignal();
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          signal?.cancel();
          return const AgentChatReply(
            '```tool\n{"tool":"run","command":"echo x"}\n```',
          );
        },
        executor: executor,
        maxIterations: 1,
      );
      final result = await runner.run('task', signal: signal);
      expect(result.completed, isFalse);
      expect(result.resume, isNull);
    });
  });

  group('results the model can act on', () {
    Future<(List<AgentTurn>, AgentRunResult)> afterOneStep(
      String calls, {
      int budget = 24000,
    }) async {
      final seen = <List<AgentTurn>>[];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return AgentChatReply(
            i++ == 0 ? calls : '```tool\n{"tool":"done","summary":"ok"}\n```',
          );
        },
        executor: executor,
        maxContextChars: budget,
      );
      final result = await runner.run('guarda');
      return (seen[1], result);
    }

    test('a run result names the command that produced it', () async {
      final (conv, _) = await afterOneStep(
        '```tool\n{"tool":"run","command":"sed -n \'1,5p\' f.txt"}\n```',
      );
      expect(conv.last.content, contains("\$ sed -n '1,5p' f.txt"));
    });

    test('a read cut for context says where to continue', () async {
      File('${workspace.path}/f.txt').writeAsStringSync(
        List.generate(300, (i) => 'riga ${i + 1} ${'=' * 20}').join('\n'),
      );
      File('${workspace.path}/g.txt').writeAsStringSync('g' * 7000);
      final (conv, _) = await afterOneStep(
        '```tool\n{"tool":"read_file","path":"f.txt"}\n```\n'
        '```tool\n{"tool":"read_file","path":"g.txt"}\n```',
      );
      final m = RegExp(
        r'showed lines 1–(\d+) of 300 of f\.txt; the rest was NOT shown — '
        r'read_file with start_line=(\d+)\]',
      ).firstMatch(conv.last.content);
      expect(m, isNotNull);
      expect(int.parse(m!.group(2)!), int.parse(m.group(1)!) + 1);
    });

    test('a ranged read cut for context counts from its first line', () async {
      File('${workspace.path}/f.txt').writeAsStringSync(
        List.generate(900, (i) => 'riga ${i + 1} ${'=' * 20}').join('\n'),
      );
      final (conv, _) = await afterOneStep(
        '```tool\n{"tool":"read_file","path":"f.txt","start_line":400}\n```',
      );
      expect(
        RegExp(
          r'showed lines 400–\d+ of 900 of f\.txt',
        ).hasMatch(conv.last.content),
        isTrue,
      );
    });

    test('a read the executor capped counts as seen in part', () async {
      File('${workspace.path}/big.txt').writeAsStringSync(
        List.generate(400, (i) => 'riga ${i + 1} ${'=' * 20}').join('\n'),
      );
      final (_, result) = await afterOneStep(
        '```tool\n{"tool":"read_file","path":"big.txt"}\n```',
        budget: 120000,
      );
      expect(result.steps.first.partiallySeen, {0});
    });

    test('a single over-long line counts as seen in part', () async {
      File('${workspace.path}/min.json').writeAsStringSync('x' * 20000);
      final (_, result) = await afterOneStep(
        '```tool\n{"tool":"read_file","path":"min.json"}\n```',
        budget: 120000,
      );
      expect(result.steps.first.partiallySeen, {0});
    });
  });

  test('a long red verify keeps its first errors on a small context', () async {
    File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
    final lines = [
      for (var i = 1; i <= 60; i++)
        "  error • Undefined name 'n$i'. Try correcting the name to one that "
            'is defined • lib/a.dart:$i:1 • undefined_identifier',
    ];
    final red = AgentToolExecutor(
      workspaceRoot: workspace.path,
      runCommand: (cmd) async => cmd.contains('flutter analyze')
          ? ProcessRunResult.failed('${lines.join('\n')}\n\n60 issues found.')
          : const ProcessRunResult.ok('ok'),
    );
    final seen = <List<AgentTurn>>[];
    var i = 0;
    final runner = AgenticRunner(
      chat: (conv, {signal}) async {
        seen.add(List.of(conv));
        return AgentChatReply(
          i++ == 0 ? '```tool\n{"tool":"verify"}\n```' : 'Ci penso io.',
        );
      },
      executor: red,
      maxContextChars: 24000,
    );

    await runner.run('verifica');

    final results = seen[1].last.content;
    expect(results, contains("Undefined name 'n1'."));
    expect(results, contains('context limit'));
  });

  group('a transport error ends the segment, never the task', () {
    String read(String f) => '```tool\n{"tool":"read_file","path":"$f"}\n```';

    test('the steps done so far are kept, and the transcript stops right '
        'before the call that failed', () async {
      File('${workspace.path}/a.txt').writeAsStringSync('A');
      File('${workspace.path}/b.txt').writeAsStringSync('B');
      var calls = 0;
      final runner = AgenticRunner(
        chat: (_, {signal}) async {
          calls++;
          if (calls == 1) return AgentChatReply(read('a.txt'));
          if (calls == 2) return AgentChatReply(read('b.txt'));
          throw const AgentTransportError(
            TransportKind.notReady,
            httpStatus: 404,
          );
        },
        executor: executor,
      );

      final result = await runner.run('leggi due file');

      expect(result.endReason, SegmentEndReason.transport);
      expect(result.transportKind, TransportKind.notReady);
      expect(result.httpStatus, 404);
      expect(result.completed, isFalse);
      expect(result.steps, hasLength(2));
      expect(result.iterations, 2, reason: 'only completed steps count');
      final resume = result.resume!;
      expect(resume.endReason, SegmentEndReason.transport);
      expect(resume.conversation.last.role, 'user');
      expect(resume.conversation.last.content, startsWith('Tool results:'));
      expect(resume.conversation.last.content, contains('B'));
    });

    test('resuming it re-issues exactly the call that failed', () async {
      File('${workspace.path}/a.txt').writeAsStringSync('A');
      final sent = <List<AgentTurn>>[];
      var calls = 0;
      final runner = AgenticRunner(
        chat: (conversation, {signal}) async {
          calls++;
          sent.add(List.of(conversation));
          if (calls == 1) return AgentChatReply(read('a.txt'));
          if (calls == 2) {
            throw const AgentTransportError(TransportKind.backendDown);
          }
          return const AgentChatReply(
            '```tool\n{"tool":"done","summary":"ok"}\n```',
          );
        },
        executor: executor,
      );

      final first = await runner.run('leggi');
      final second = await runner.run('ignored', resume: first.resume);

      expect(second.completed, isTrue);
      final failed = sent[1];
      final reissued = sent[2];
      expect(reissued.length, failed.length, reason: 'no turn was added');
      for (var i = 0; i < failed.length; i++) {
        expect(reissued[i].role, failed[i].role);
        expect(reissued[i].content, failed[i].content);
      }
      expect(
        second.resume,
        isNull,
        reason: 'a finished run leaves nothing to resume',
      );
    });

    test('a recovery from the engine does not use up a «Continua»', () async {
      var calls = 0;
      final runner = AgenticRunner(
        chat: (_, {signal}) async {
          calls++;
          throw const AgentTransportError(TransportKind.backendDown);
        },
        executor: executor,
      );
      final first = await runner.run('x');
      final second = await runner.run('x', resume: first.resume);
      expect(second.resume!.resumes, first.resume!.resumes);
      expect(calls, 2);
    });

    test('only a rejection gets the aggressive-trim retry', () async {
      for (final (kind, expected) in [
        (TransportKind.rejected, 2),
        (TransportKind.notReady, 1),
        (TransportKind.backendDown, 1),
        (TransportKind.malformed, 1),
        (TransportKind.reasoningExhausted, 1),
        (TransportKind.other, 1),
      ]) {
        var calls = 0;
        final runner = AgenticRunner(
          chat: (_, {signal}) async {
            calls++;
            throw AgentTransportError(kind, httpStatus: 400);
          },
          executor: executor,
        );
        final result = await runner.run('x');
        expect(calls, expected, reason: '$kind');
        expect(result.endReason, SegmentEndReason.transport);
      }
    });

    group('a step whose reasoning ate the budget', () {
      const exhausted = AgentTransportError(TransportKind.reasoningExhausted);
      const done = AgentChatReply(
        '```tool\n{"tool":"done","summary":"ok"}\n```',
      );

      test('is retried once without reasoning, and the run keeps reasoning '
          'off', () async {
        File('${workspace.path}/a.txt').writeAsStringSync('A');
        final withReasoning = <List<AgentTurn>>[];
        final without = <List<AgentTurn>>[];
        final runner = AgenticRunner(
          chat: (conversation, {signal}) async {
            withReasoning.add(List.of(conversation));
            throw exhausted;
          },
          chatNoReasoning: (conversation, {signal}) async {
            without.add(List.of(conversation));
            return without.length == 1 ? AgentChatReply(read('a.txt')) : done;
          },
          executor: executor,
        );
        final steps = <AgentStep>[];

        final result = await runner.run('leggi', onStep: steps.add);

        expect(result.completed, isTrue);
        expect(
          withReasoning,
          hasLength(1),
          reason: 'asked with reasoning once',
        );
        expect(without, hasLength(2), reason: 'the retry, then the next step');
        // The SAME step: the retry sees the conversation the failed call saw.
        expect(without.first.length, withReasoning.single.length);
        for (var i = 0; i < withReasoning.single.length; i++) {
          expect(without.first[i].role, withReasoning.single[i].role);
          expect(without.first[i].content, withReasoning.single[i].content);
        }
        // Said in the run, in Italian, on the step that came out of it, and
        // not again after.
        expect(
          steps.first.note,
          'Il ragionamento ha esaurito i token: ripeto senza ragionare, e '
          'così per il resto di questo compito.',
        );
        expect(
          steps.first.modelCalls,
          2,
          reason: 'the failed call and the retry',
        );
        expect(steps.last.note, isNull);

        // «Per il resto di questo compito»: the next run starts from the
        // profile again.
        File('${workspace.path}/a.txt').writeAsStringSync('A');
        await runner.run('leggi di nuovo');
        expect(withReasoning, hasLength(2));
      });

      test('a resumed segment of the same run keeps reasoning off', () async {
        File('${workspace.path}/a.txt').writeAsStringSync('A');
        var withReasoning = 0;
        var without = 0;
        final runner = AgenticRunner(
          chat: (_, {signal}) async {
            withReasoning++;
            throw exhausted;
          },
          chatNoReasoning: (_, {signal}) async =>
              ++without < 3 ? AgentChatReply(read('a.txt')) : done,
          executor: executor,
          maxIterations: 1,
        );

        final first = await runner.run('leggi');
        expect(first.endReason, SegmentEndReason.stepLimit);
        expect(first.resume!.reasoningOff, isTrue);
        final second = await runner.run('leggi', resume: first.resume);

        expect(
          withReasoning,
          1,
          reason: 'the resume does not ask it to reason',
        );
        expect(without, 2);
        expect(second.resume!.reasoningOff, isTrue);
      });

      test('the second empty answer surfaces as malformed', () async {
        var withReasoning = 0;
        var without = 0;
        final runner = AgenticRunner(
          chat: (_, {signal}) async {
            withReasoning++;
            throw exhausted;
          },
          chatNoReasoning: (_, {signal}) async {
            without++;
            throw const AgentTransportError(TransportKind.malformed);
          },
          executor: executor,
        );

        final result = await runner.run('x');

        expect(result.endReason, SegmentEndReason.transport);
        expect(result.transportKind, TransportKind.malformed);
        expect(withReasoning, 1);
        expect(without, 1, reason: 'once: no loop of retries');
        expect(result.modelTurns, 2);
      });

      test('reasoning that eats the budget again with reasoning off surfaces '
          'as itself, and a resume does not retry it a second time', () async {
        var withReasoning = 0;
        var without = 0;
        final runner = AgenticRunner(
          chat: (_, {signal}) async {
            withReasoning++;
            throw exhausted;
          },
          chatNoReasoning: (_, {signal}) async {
            without++;
            throw exhausted;
          },
          executor: executor,
        );

        final first = await runner.run('x');
        expect(first.transportKind, TransportKind.reasoningExhausted);
        expect(first.httpStatus, isNull);
        expect((withReasoning, without), (1, 1));

        final second = await runner.run('x', resume: first.resume);
        expect(second.transportKind, TransportKind.reasoningExhausted);
        expect((withReasoning, without), (1, 2));
      });

      test('with no chat that can reason less, it surfaces as itself and '
          'nothing is said about switching', () async {
        var calls = 0;
        final runner = AgenticRunner(
          chat: (_, {signal}) async {
            calls++;
            throw exhausted;
          },
          executor: executor,
        );

        final result = await runner.run('x');

        expect(calls, 1);
        expect(result.transportKind, TransportKind.reasoningExhausted);
        expect(
          result.transportCauseText,
          'il ragionamento ha esaurito i token',
        );
        expect(result.resume!.reasoningOff, isFalse);
      });

      test('a chat that is asked and says it has nothing to switch off is not '
          'retried: the same call would only eat the budget again', () async {
        var without = 0;
        final runner = AgenticRunner(
          chat: (_, {signal}) async => throw exhausted,
          chatNoReasoning: (_, {signal}) async {
            without++;
            return done;
          },
          canReasonLess: () => false,
          executor: executor,
        );

        final result = await runner.run('x');

        expect(without, 0);
        expect(result.transportKind, TransportKind.reasoningExhausted);
        expect(result.resume!.reasoningOff, isFalse);
      });

      test('whether there is anything to switch off is asked when the step '
          'is exhausted, not when the runner is built', () async {
        var without = 0;
        var reasons = true;
        final runner = AgenticRunner(
          chat: (_, {signal}) async => throw exhausted,
          chatNoReasoning: (_, {signal}) async {
            without++;
            return done;
          },
          canReasonLess: () => reasons,
          executor: executor,
        );

        final first = await runner.run('x');
        expect(first.completed, isTrue);
        expect(without, 1);

        reasons = false;
        final second = await runner.run('y');
        expect(second.transportKind, TransportKind.reasoningExhausted);
        expect(without, 1, reason: 'not retried once it cannot reason less');

        reasons = true;
        final third = await runner.run('z');
        expect(third.completed, isTrue);
        expect(without, 2);
      });

      test('no other transport error is a reason to stop reasoning', () async {
        for (final kind in TransportKind.values) {
          if (kind == TransportKind.reasoningExhausted) continue;
          var without = 0;
          final runner = AgenticRunner(
            chat: (_, {signal}) async => throw AgentTransportError(kind),
            chatNoReasoning: (_, {signal}) async {
              without++;
              return done;
            },
            executor: executor,
          );

          final result = await runner.run('x');

          expect(without, 0, reason: '$kind');
          expect(result.transportKind, kind);
          expect(result.resume!.reasoningOff, isFalse, reason: '$kind');
        }
      });

      test('a retry after the reasoning ate the budget still gets the '
          'aggressive-trim retry when the engine rejects it', () async {
        var without = 0;
        final runner = AgenticRunner(
          chat: (_, {signal}) async => throw exhausted,
          chatNoReasoning: (_, {signal}) async {
            without++;
            if (without == 1) {
              throw const AgentTransportError(
                TransportKind.rejected,
                httpStatus: 400,
              );
            }
            return done;
          },
          executor: executor,
        );

        final result = await runner.run('x');

        expect(without, 2);
        expect(result.completed, isTrue);
      });
    });

    test('a tool that crashes is a failed step, not a dead run', () async {
      final locked = Directory('${workspace.path}/locked')..createSync();
      Process.runSync('chmod', ['000', locked.path]);
      addTearDown(() => Process.runSync('chmod', ['755', locked.path]));
      final runner = AgenticRunner(
        chat: scripted([
          '```tool\n{"tool":"list_dir","path":"locked"}\n```',
          '```tool\n{"tool":"done","summary":"seen"}\n```',
        ]),
        executor: executor,
      );

      final result = await runner.run('guarda dentro');

      final crashed = result.steps.first.results.single;
      expect(crashed.ok, isFalse);
      expect(crashed.output, contains('tool crashed'));
      expect(result.completed, isTrue, reason: 'the run went on');
    });
  });

  group('what the autopilot drives a segment with', () {
    test('a note replaces the default resume note', () async {
      File('${workspace.path}/a.txt').writeAsStringSync('A');
      final seen = <List<AgentTurn>>[];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(List.of(conv));
          return AgentChatReply(
            i++ == 0
                ? '```tool\n{"tool":"read_file","path":"a.txt"}\n```'
                : '```tool\n{"tool":"done","summary":"ok"}\n```',
          );
        },
        executor: executor,
        maxIterations: 1,
      );
      final first = await runner.run('leggi');
      await runner.run('', resume: first.resume, note: 'NOTA DEL PILOTA');
      expect(seen.last.last.content, endsWith('NOTA DEL PILOTA'));
      expect(seen.last.last.content, isNot(contains('step limit')));
    });

    test('maxSteps leashes a segment below the runner\'s own limit', () async {
      final runner = AgenticRunner(
        chat: scripted(
          List.filled(20, '```tool\n{"tool":"run","command":"echo x"}\n```'),
        ),
        executor: executor,
      );
      final result = await runner.run('gira', maxSteps: 3);
      expect(result.iterations, 3);
      expect(result.endReason, SegmentEndReason.stepLimit);
    });

    test('an expired signal aborts the call in flight without cancelling: '
        'a ceiling pause that can be resumed', () async {
      final signal = CancellationSignal();
      var calls = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          calls++;
          if (calls == 1) {
            return const AgentChatReply(
              '```tool\n{"tool":"run","command":"echo x"}\n```',
            );
          }
          // The deadline fires while the model is thinking.
          final done = Completer<AgentChatReply>();
          signal!.attachAbort(
            () => done.completeError(const AgentRunCancelled()),
          );
          signal.expire();
          return done.future;
        },
        executor: executor,
      );

      final result = await runner.run('lavora', signal: signal);

      expect(signal.isCancelled, isFalse);
      expect(signal.isExpired, isTrue);
      expect(result.endReason, SegmentEndReason.ceiling);
      expect(result.iterations, 1);
      expect(result.resume, isNotNull);
      expect(result.resume!.conversation.last.role, 'user');
    });

    test('an expired signal stops before the next call', () async {
      final signal = CancellationSignal()..expire();
      var calls = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          calls++;
          return const AgentChatReply('x');
        },
        executor: executor,
      );
      final result = await runner.run('lavora', signal: signal);
      expect(calls, 0);
      expect(result.endReason, SegmentEndReason.ceiling);
    });

    test('cancel tells whoever is waiting on the signal', () {
      final signal = CancellationSignal();
      var told = 0;
      signal.onCancel(() => told++);
      signal.expire();
      expect(told, 0, reason: 'a ceiling is not a cancel');
      signal.cancel();
      signal.cancel();
      expect(told, 1);
    });
  });

  // M5 su rete7 (2026-10-21): il lavoro era finito e la run non chiamò mai
  // `done`. Dopo una verifica verde il modello sente, accanto ai risultati,
  // che può chiudere.
  group('after a green verify', () {
    const write =
        '```tool\n{"tool":"write_file","path":"lib/a.dart","content":"class A {}"}\n```';
    const verify = '```tool\n{"tool":"verify"}\n```';
    const idle = '```tool\n{"tool":"run","command":"echo x"}\n```';
    const done = '```tool\n{"tool":"done","summary":"ok"}\n```';
    final close = AgenticRunner.verifiedGreenNote;

    /// Runs [replies] and returns, per model call, the last turn it saw
    /// (index 0 is the task, index k the results of step k).
    Future<(AgentRunResult, List<String>)> drive(
      List<String> replies, {
      List<(bool, String)> outputs = const [_green],
      int? maxIterations,
    }) async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final seen = <String>[];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(conv.last.content);
          return AgentChatReply(i < replies.length ? replies[i++] : done);
        },
        executor: _ScriptedVerify(
          workspaceRoot: workspace.path,
          outputs: outputs,
        ),
        maxIterations: maxIterations ?? 12,
      );
      return (await runner.run('add class A'), seen);
    }

    int times(String text) => close.allMatches(text).length;

    test(
      'the results turn of a green verify asks to close with done, once',
      () async {
        final (_, seen) = await drive([write, verify, idle, done]);

        expect(times(seen[1]), 0, reason: 'after the write, nothing verified');
        expect(times(seen[2]), 1, reason: 'the turn that carries the green');
        expect(seen[2], contains('Tool results:'));
        expect(seen[2], contains('ANALYZE: passed'));
        expect(times(seen[3]), 0, reason: 'one line, not at every step');
      },
    );

    test('and again after four more steps without a verify', () async {
      final (_, seen) = await drive([
        write,
        verify,
        idle,
        idle,
        idle,
        idle,
        idle,
        done,
      ]);

      final withLine = [
        for (var k = 0; k < seen.length; k++)
          if (times(seen[k]) > 0) k,
      ];
      expect(withLine, [2, 6]);
      expect(times(seen[6]), 1);
    });

    test(
      'an edit after the verify withdraws it until the next verify',
      () async {
        final (_, seen) = await drive([
          write,
          verify,
          write,
          idle,
          idle,
          idle,
          idle,
          idle,
          done,
        ]);

        expect(seen.map(times).fold<int>(0, (a, b) => a + b), 1);
      },
    );

    test('a red verify gets no such line', () async {
      final (_, seen) = await drive(
        [write, verify, idle, idle],
        outputs: [_red],
        maxIterations: 4,
      );

      expect(seen.map(times).fold<int>(0, (a, b) => a + b), 0);
    });

    test('the last step of a segment is left to the autopilot note', () async {
      // Il segmento finisce sulla verifica: la nota di ripresa ha già la riga,
      // e due volte nello stesso turno sarebbe rumore.
      final (result, _) = await drive([write, verify], maxIterations: 2);

      expect(result.endReason, SegmentEndReason.stepLimit);
      expect(times(result.resume!.conversation.last.content), 0);
    });

    int total(List<String> seen) =>
        seen.map(times).fold<int>(0, (a, b) => a + b);

    // Rivista di "g": lo stato viene dall'ultima verifica e da tutto ciò che
    // è cambiato dopo, non da «una verde, da qualche parte».
    test(
      'a red verify when the repeat is due withdraws it, not repeats it',
      () async {
        // Il passo 6 è closeShownAt + 4: il momento della ripetizione.
        final (_, seen) = await drive(
          [write, verify, idle, idle, idle, verify, idle, idle, idle, idle],
          outputs: [_green, _red],
        );

        expect(times(seen[2]), 1);
        expect(times(seen[6]), 0, reason: 'the verify of step 6 failed');
        expect(total(seen), 1, reason: 'nothing after it says «passed» again');
      },
    );

    test(
      'a red verify in the same reply as a green one has the last word',
      () async {
        const verifyA = '```tool\n{"tool":"verify","path":"a"}\n```';
        const verifyB = '```tool\n{"tool":"verify","path":"b"}\n```';
        final (_, seen) = await drive(
          ['$verifyA\n$verifyB', idle, idle, idle, idle, idle],
          outputs: [_green, _red],
        );

        expect(seen[1], contains('ANALYZE: FAILED'));
        expect(total(seen), 0);
      },
    );

    for (final file in ['tool.py', 'README.md', 'config.json']) {
      test('a write to $file after the verify withdraws it', () async {
        // Il gate QA guarda solo .dart/.yaml/.yml; la verde, no.
        final other =
            '```tool\n{"tool":"write_file","path":"$file","content":"x"}\n```';
        final (_, seen) = await drive([
          write,
          verify,
          other,
          idle,
          idle,
          idle,
          idle,
          idle,
          done,
        ]);

        expect(times(seen[2]), 1);
        expect(total(seen), 1, reason: 'no repeat over an edit it never saw');
      });
    }

    test('what is written in the same reply counts by order', () async {
      final py =
          '```tool\n{"tool":"write_file","path":"tool.py","content":"x"}\n```';
      final (_, after) = await drive([write, '$verify\n$py', idle, done]);
      expect(total(after), 0, reason: 'verified, then edited');

      final (_, before) = await drive([write, '$py\n$verify', idle, done]);
      expect(total(before), 1, reason: 'edited, then verified');
    });

    test('a failed write after the verify changes nothing', () async {
      final bad =
          '```tool\n{"tool":"edit_file","path":"missing.py",'
          '"old_text":"a","new_text":"b"}\n```';
      final (_, seen) = await drive([write, verify, bad, idle, idle, idle]);

      expect(seen[3], contains('[ERROR]'));
      expect(total(seen), 2, reason: 'the repeat comes at step 6');
    });

    test('a repeated no-gate verify is not a passed one', () async {
      const noGate = (
        true,
        'VERIFY (Assembly): no automated toolchain gate exists — treat the '
            'work as UNVERIFIED and say so in the summary.',
      );
      final (_, seen) = await drive(
        ['$verify\n$verify', idle, idle, idle, idle, idle],
        outputs: [noGate],
      );

      expect(seen[1], contains(AgenticRunner.notRunAgainPrefix));
      expect(total(seen), 0);
    });

    test('a repeated green verify asks to close once', () async {
      final (_, seen) = await drive(['$verify\n$verify', idle, idle]);

      expect(seen[1], contains(AgenticRunner.notRunAgainPrefix));
      expect(times(seen[1]), 1);
      expect(total(seen), 1);
    });

    test('the line is not cut off a results turn that fills the cap', () async {
      // Il turno dei risultati arriva al tetto del turno; la riga in coda
      // finiva sotto il taglio insieme alla fine dell'ultimo risultato.
      final big = StringBuffer();
      for (var n = 1; big.length < 20000; n++) {
        big.write('  final v$n = big.compute($n); // riga $n\n');
      }
      File('${workspace.path}/big.txt').writeAsStringSync(big.toString());
      const read = '```tool\n{"tool":"read_file","path":"big.txt"}\n```';

      final (_, seen) = await drive([write, '$verify\n$read', idle, done]);

      expect(seen[2], contains('big.txt'));
      expect(times(seen[2]), 1);
      expect(seen[2], isNot(contains('turn cut to fit the context window')));
      expect(seen[2].length, lessThanOrEqualTo(AgenticRunner.turnCap(24000)));
    });

    test(
      'the cut-call note and the line both fit a full results turn',
      () async {
        // Anche la nota di una chiamata tagliata sta nel tetto: era fuori
        // come la riga, e la sua presenza spingeva la riga sotto il taglio.
        final big = StringBuffer();
        for (var n = 1; big.length < 20000; n++) {
          big.write('  final v$n = big.compute($n); // riga $n\n');
        }
        File('${workspace.path}/big.txt').writeAsStringSync(big.toString());
        File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
        const read = '```tool\n{"tool":"read_file","path":"big.txt"}\n```';
        final replies = [
          const AgentChatReply(write),
          const AgentChatReply(
            '$verify\n$read\n```tool\n{"tool":"write_file","path":"lib/b.dart",'
            '"content":"class B {',
            truncated: true,
          ),
          const AgentChatReply(done),
        ];
        final seen = <String>[];
        var i = 0;
        final runner = AgenticRunner(
          chat: (conv, {signal}) async {
            seen.add(conv.last.content);
            return replies[i++];
          },
          executor: _ScriptedVerify(
            workspaceRoot: workspace.path,
            outputs: const [_green],
          ),
        );

        await runner.run('add class A');

        expect(seen[2], contains('last tool call was cut off'));
        expect(times(seen[2]), 1);
        expect(seen[2], isNot(contains('turn cut to fit the context window')));
        expect(seen[2].length, lessThanOrEqualTo(AgenticRunner.turnCap(24000)));
      },
    );
  });

  // M5 su rete7 (2026-10-21): la verify era rossa, la correzione è arrivata
  // due passi dopo, e la run è tornata ad altro lavoro senza rifarla. Dopo
  // una rossa e una modifica, ogni turno chiede la verify finché non gira.
  group('after a red verify answered with an edit', () {
    const write =
        '```tool\n{"tool":"write_file","path":"lib/a.dart","content":"class A {}"}\n```';
    const fix =
        '```tool\n{"tool":"write_file","path":"lib/a.dart","content":"class A { int x = 1; }"}\n```';
    const fixOther =
        '```tool\n{"tool":"write_file","path":"lib/b.dart","content":"class B {}"}\n```';
    const verify = '```tool\n{"tool":"verify"}\n```';
    const idle = '```tool\n{"tool":"run","command":"echo x"}\n```';
    const done = '```tool\n{"tool":"done","summary":"ok"}\n```';
    final again = AgenticRunner.verifyAgainNote;

    Future<(AgentRunResult, List<String>)> drive(
      List<String> replies, {
      List<(bool, String)> outputs = const [_red, _green],
      int maxIterations = 12,
      SuspendedRun? resume,
    }) async {
      File('${workspace.path}/pubspec.yaml').writeAsStringSync('name: app');
      final seen = <String>[];
      var i = 0;
      final runner = AgenticRunner(
        chat: (conv, {signal}) async {
          seen.add(conv.last.content);
          return AgentChatReply(i < replies.length ? replies[i++] : done);
        },
        executor: _ScriptedVerify(
          workspaceRoot: workspace.path,
          outputs: outputs,
        ),
        maxIterations: maxIterations,
      );
      return (await runner.run('add class A', resume: resume), seen);
    }

    int times(String text) => again.allMatches(text).length;

    /// The steps (1-based: the results turn of step k) that carry the line.
    List<int> withLine(List<String> seen) => [
      for (var k = 0; k < seen.length; k++)
        if (times(seen[k]) > 0) k,
    ];

    test('after a red verify and an edit, the next turn asks for verify until '
        'it runs', () async {
      // 1 write, 2 verify (red), 3 the fix, 4 other work, 5 more other work,
      // 6 verify (green), 7 done.
      final (_, seen) = await drive([
        write,
        verify,
        fix,
        idle,
        idle,
        verify,
        done,
      ]);

      expect(withLine(seen), [3, 4, 5], reason: 'from the fix to the verify');
      expect(seen[3], contains('Tool results:'));
      expect(seen[3], contains('Run verify again before any other work'));
      expect(
        seen[6],
        contains(AgenticRunner.verifiedGreenNote),
        reason: 'the green one takes over',
      );
      expect(times(seen[6]), 0);
    });

    test('a red verify with nothing after it gets no such line', () async {
      final (_, seen) = await drive([
        write,
        verify,
        idle,
        idle,
      ], maxIterations: 4);

      expect(withLine(seen), isEmpty);
    });

    test('an edit before the red verify does not count', () async {
      final (_, seen) = await drive([write, fix, verify, idle, idle, idle]);

      expect(withLine(seen), isEmpty);
    });

    test('an edit with no red verify behind it gets none', () async {
      final (_, seen) = await drive(
        [write, fix, idle],
        outputs: const [_green],
      );

      expect(withLine(seen), isEmpty);
    });

    test(
      'a verify that runs, red again, ends it until the next edit',
      () async {
        final (_, seen) = await drive(
          [write, verify, fix, verify, idle, fixOther, idle],
          outputs: const [_red],
          maxIterations: 7,
        );

        // 3 the fix, 4 verify (red again), 5 idle, 6 an edit, 7 idle.
        expect(withLine(seen), [3, 6]);
      },
    );

    test('the red of the QA gate counts: the fix after a refused done is '
        'followed by the line', () async {
      // 1 write, 2 done (the gate verifies, red, done refused), 3 the fix.
      final (_, seen) = await drive([write, done, fix, idle, verify, done]);

      expect(seen[2], contains('QA gate'));
      expect(times(seen[2]), 0, reason: 'nothing edited since the red yet');
      expect(withLine(seen), [3, 4]);
    });

    // Una ripresa (i 12 passi di un segmento, o un «Continua» a mano) non
    // riparte da pulito: la rossa con cui il segmento prima è finito, e la
    // correzione fatta all'ultimo passo, passano nella trascrizione ripresa.
    test('a red verify that ended the segment is remembered by the resumed '
        'one: its fix is followed by the line', () async {
      final (first, _) = await drive([write, verify], maxIterations: 2);
      expect(first.endReason, SegmentEndReason.stepLimit);

      // 1 the fix, 2 other work, 3 verify (green).
      final (_, seen) = await drive(
        [fix, idle, verify, done],
        outputs: const [_green],
        resume: first.resume,
      );

      expect(withLine(seen), [1, 2], reason: 'from the fix to the verify');
      expect(seen[1], contains('Run verify again before any other work'));
    });

    test('a fix made on the last step of a segment is still unverified in '
        'the resumed one', () async {
      final (first, _) = await drive([write, verify, fix], maxIterations: 3);
      expect(times(first.resume!.conversation.last.content), 0);

      final (_, seen) = await drive(
        [idle, idle, verify, done],
        outputs: const [_green],
        resume: first.resume,
      );

      expect(withLine(seen), [1, 2]);
    });

    test('a segment that ended on a green verify hands nothing to the next '
        'one', () async {
      final (first, _) = await drive([
        write,
        verify,
        fix,
        verify,
      ], maxIterations: 4);
      final (_, seen) = await drive(
        [fixOther, idle, done],
        outputs: const [_green],
        resume: first.resume,
      );

      expect(withLine(seen), isEmpty);
    });

    test('a verify the perimeter refused is not a red one: the edit after it '
        'gets no line', () async {
      final (_, seen) = await drive(
        [write, verify, fix, idle],
        outputs: const [
          (
            false,
            'Rifiutato dal perimetro della run: Questo agente non ha lo '
                'strumento «verify». Usa solo: read_file, edit_file, done.',
          ),
        ],
        maxIterations: 4,
      );

      expect(withLine(seen), isEmpty);
    });

    test('a refused verify behind a prose answer is not a red one either: '
        'the fix that follows gets no line', () async {
      final (_, seen) = await drive(
        [write, 'All done, nothing more to do.', fix, idle],
        outputs: const [
          (
            false,
            'Rifiutato dal perimetro della run: Questo agente non ha lo '
                'strumento «verify». Usa solo: read_file, edit_file, done.',
          ),
        ],
        maxIterations: 4,
      );

      expect(withLine(seen), isEmpty);
    });

    test('the red of the QA gate behind a prose answer counts: the fix after '
        'it is followed by the line', () async {
      final (_, seen) = await drive([
        write,
        'All done, nothing more to do.',
        fix,
        idle,
        verify,
        done,
      ]);

      expect(withLine(seen), [3, 4]);
    });

    test('the last step of a segment is left to the autopilot note', () async {
      final (result, _) = await drive([write, verify, fix], maxIterations: 3);

      expect(result.endReason, SegmentEndReason.stepLimit);
      expect(times(result.resume!.conversation.last.content), 0);
    });
  });

  // O2 (plan 2026-11-13, task 3): an office task stops at `ask`, the GPU is
  // free, and the run resumes from the question with the person's answer.
  group('ask suspends the segment', () {
    AgentToolExecutor suspending() => AgentToolExecutor(
      workspaceRoot: workspace.path,
      runCommand: (cmd) async => ProcessRunResult.ok('ran: $cmd'),
      suspendOnAsk: true,
    );
    String block(String json) => '```tool\n$json\n```';
    final askDb = block(
      '{"tool":"ask","question":"DB?","options":["Postgres","SQLite"]}',
    );
    final done = block('{"tool":"done","summary":"Fatto."}');

    /// Scripted replies, and every conversation the model was sent.
    ({AgentChat chat, List<List<AgentTurn>> sent}) recording(
      List<String> replies,
    ) {
      final sent = <List<AgentTurn>>[];
      var i = 0;
      return (
        chat: (turns, {signal}) async {
          sent.add(List.of(turns));
          return AgentChatReply(i < replies.length ? replies[i++] : 'stuck');
        },
        sent: sent,
      );
    }

    test('the calls after ask do not run, and the resumed transcript is '
        'valid', () async {
      File('${workspace.path}/README.md').writeAsStringSync('ciao');
      final script = recording([
        [
          block('{"tool":"read_file","path":"README.md"}'),
          askDb,
          block('{"tool":"write_file","path":"notes.md","content":"x"}'),
        ].join('\n'),
        done,
      ]);
      final runner = AgenticRunner(chat: script.chat, executor: suspending());

      final first = await runner.run('Prepara il database');

      expect(first.endReason, SegmentEndReason.asked);
      expect(first.completed, isFalse);
      expect(
        [
          for (final s in first.steps)
            for (final r in s.results) r.call.tool,
        ],
        [ToolType.readFile, ToolType.ask],
      );
      expect(File('${workspace.path}/notes.md').existsSync(), isFalse);
      final request = first.pendingAsk!;
      expect(request.title, 'DB?');
      expect(first.askText, askedLine(request));
      final resume = first.resume!;
      expect(resume.endReason, SegmentEndReason.asked);
      final fed = resume.conversation.last;
      expect(fed.role, 'user');
      expect(fed.content, contains('[OK]'));
      expect(fed.content, contains('ciao'), reason: 'the read ran');
      expect(fed.content, contains(kAskSuspendedOutput));
      expect(fed.content, contains('[ERROR] $kAskNotRunOutput'));
      // One model call: the segment ended at the question.
      expect(script.sent, hasLength(1));

      final system = resume.conversation.first.content;
      final second = await runner.run(
        'ignored',
        resume: resume,
        note: 'Risposta della persona: "DB?" → "Postgres"',
      );

      expect(second.completed, isTrue);
      final convo = script.sent.last;
      for (var k = 1; k < convo.length; k++) {
        expect(
          convo[k].role,
          isNot(convo[k - 1].role),
          reason: 'turns $k-1 and $k',
        );
      }
      expect(convo.first.role, 'system');
      expect(convo.first.content, system);
      final asked = convo[convo.length - 2];
      expect(asked.role, 'assistant');
      expect(asked.content, contains('DB?'));
      expect(convo.last.role, 'user');
      expect(convo.last.content, contains(kAskSuspendedOutput));
      expect(convo.last.content, contains('Postgres'));
    });

    test('resumed without an answer: the model decides and says so', () async {
      final script = recording([askDb, done]);
      final runner = AgenticRunner(chat: script.chat, executor: suspending());
      final first = await runner.run('task');
      await runner.run('task', resume: first.resume);
      expect(script.sent.last.last.content, endsWith(kAskNoAnswerNote));
      expect(script.sent.last.last.content, contains(kAskSuspendedOutput));
    });

    test('ask then done: the run is not closed, it waits', () async {
      final runner = AgenticRunner(
        chat: recording(['$askDb\n$done']).chat,
        executor: suspending(),
      );
      final result = await runner.run('task');
      expect(result.completed, isFalse);
      expect(result.endReason, SegmentEndReason.asked);
      expect(result.pendingAsk, isNotNull);
      expect(
        result.resume!.conversation.last.content,
        contains(kAskNotRunOutput),
      );
    });

    test('done then ask: done closes as today', () async {
      final runner = AgenticRunner(
        chat: recording(['$done\n$askDb']).chat,
        executor: suspending(),
      );
      final result = await runner.run('task');
      expect(result.completed, isTrue);
      expect(result.endReason, SegmentEndReason.done);
      expect(result.pendingAsk, isNull);
      expect(result.resume, isNull);
    });

    test('two asks in one reply: the first is the question', () async {
      final runner = AgenticRunner(
        chat: recording([
          '$askDb\n'
              '${block('{"tool":"ask","question":"Auth?","options":["Sì","No"]}')}',
        ]).chat,
        executor: suspending(),
      );
      final result = await runner.run('task');
      expect(result.pendingAsk!.questions.single.question, 'DB?');
      expect(
        result.resume!.conversation.last.content,
        contains('[ERROR] $kAskNotRunOutput'),
      );
    });

    test('stopped during the segment: cancelled wins', () async {
      final signal = CancellationSignal();
      final runner = AgenticRunner(
        chat: recording([askDb]).chat,
        executor: suspending(),
      );
      final result = await runner.run(
        'task',
        signal: signal,
        onStep: (_) => signal.cancel(),
      );
      expect(result.endReason, SegmentEndReason.cancelled);
      expect(result.resume, isNull);
      expect(result.pendingAsk, isNull);
    });

    test('without suspendOnAsk (background today) ask answers «decidi tu» '
        'and the run goes on', () async {
      final runner = AgenticRunner(
        chat: recording([askDb, done]).chat,
        executor: executor,
      );
      final result = await runner.run('task');
      expect(result.steps.first.results.single.output, kAskUnattendedOutput);
      expect(result.completed, isTrue);
      expect(result.pendingAsk, isNull);
      expect(result.endReason, SegmentEndReason.done);
    });

    test('a new run that suspends is told how to ask; one that does not, '
        'nothing', () async {
      Future<String> systemOf(AgentToolExecutor e) async {
        final script = recording(['ok']);
        await AgenticRunner(chat: script.chat, executor: e).run('task');
        return script.sent.first.first.content;
      }

      final suspended = await systemOf(suspending());
      expect(suspended, contains(AgenticRunner.askRuleSuspended));
      expect(suspended, isNot(contains(AgenticRunner.askRule)));
      final plain = await systemOf(executor);
      expect(plain, isNot(contains(AgenticRunner.askRuleSuspended)));
      expect(plain, isNot(contains(AgenticRunner.askRule)));
    });

    test('askedLine names the first question and how many more', () {
      InteractionQuestion q(String text) => InteractionQuestion(
        header: 'D',
        question: text,
        options: const [
          InteractionOption(label: 'a'),
          InteractionOption(label: 'b'),
        ],
      );
      InteractionRequest r(List<String> texts) => InteractionRequest(
        id: 'ask-1-0',
        kind: InteractionKind.question,
        title: texts.first,
        questions: [for (final t in texts) q(t)],
      );
      expect(askedLine(r(['DB?'])), '⏸ Mi fermo a chiederti: DB?');
      expect(
        askedLine(r(['DB?', 'Auth?'])),
        '⏸ Mi fermo a chiederti: DB? (+1 domanda)',
      );
      expect(
        askedLine(r(['DB?', 'Auth?', 'Cache?'])),
        '⏸ Mi fermo a chiederti: DB? (+2 domande)',
      );
    });
  });
}

/// Un browser finto che a ogni chiamata risponde con la stessa pagina.
class _PageBackend implements BrowserBackend {
  final String page;
  _PageBackend(this.page);

  @override
  String get backend => kBrowserBackendPlaywright;

  @override
  bool get canShowPointer => false;

  @override
  Future<({String text, bool isError})> call(
    String tool,
    Map<String, dynamic> arguments,
  ) async => (text: withScriptNonce(page, arguments), isError: false);

  @override
  Future<({String text, bool isError, Map<String, dynamic>? data})>
  callWithData(String tool, Map<String, dynamic> arguments) async =>
      (text: withScriptNonce(page, arguments), isError: false, data: null);

  @override
  Future<void> dispose() async {}
}

class _FakeReviewer extends DoneReviewer {
  final List<DoneReview> seen;
  final String? gaps;
  final List<String>? goals;
  _FakeReviewer(this.seen, this.gaps, {this.goals})
    : super((conv, {signal}) async => const AgentChatReply('PASS'));

  @override
  Future<List<String>?> goalsFor(
    String request, {
    CancellationSignal? signal,
  }) async => goals;

  @override
  Future<String?> review(DoneReview input) async {
    seen.add(input);
    return gaps;
  }
}
