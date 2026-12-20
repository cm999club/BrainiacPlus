import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records invocations and returns canned results, so the service is tested
/// without ever spawning a real process.
class FakeProcessRunner implements ProcessRunner {
  final ProcessRunResult result;
  final Object? throwError;
  final List<({String exe, List<String> args, Duration? timeout})> calls = [];

  /// What each call added to the environment, null for nothing.
  final List<Map<String, String>?> environments = [];

  FakeProcessRunner({ProcessRunResult? result, this.throwError})
    : result =
          result ?? const ProcessRunResult(exitCode: 0, stdout: '', stderr: '');

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add((exe: executable, args: args, timeout: timeout));
    environments.add(environment);
    if (throwError != null) throw throwError!;
    return result;
  }
}

Ds4ControlService serviceWith(
  FakeProcessRunner runner, {
  bool isLinux = true,
  bool scriptExists = true,
  String home = '/home/tester',
  List<String>? onPort8000,
  String? gpuHolder,
}) {
  return Ds4ControlService(
    runner: runner,
    home: home,
    isLinux: isLinux,
    pathExists: (_) => scriptExists,
    // Never touch the real port in tests.
    probeModels: () async => onPort8000,
    gpuHolder: () async => gpuHolder,
  );
}

void main() {
  group('paths', () {
    test('script and log paths derive from HOME', () {
      final s = serviceWith(FakeProcessRunner(), home: '/home/genna');
      expect(s.scriptPath, '/home/genna/ai/scripts/ds4ctl');
      expect(s.logFilePath, '/home/genna/ai/logs/ds4-server.log');
    });
  });

  group('availability', () {
    test('available on Linux with script present', () {
      final s = serviceWith(FakeProcessRunner());
      expect(s.isAvailable, isTrue);
      expect(s.unavailableReason, isNull);
    });

    test('unavailable off Linux', () {
      final s = serviceWith(FakeProcessRunner(), isLinux: false);
      expect(s.isAvailable, isFalse);
      expect(s.unavailableReason, contains('Linux'));
    });

    test('unavailable when script missing', () {
      final s = serviceWith(FakeProcessRunner(), scriptExists: false);
      expect(s.isAvailable, isFalse);
      expect(s.unavailableReason, contains('non trovato'));
    });
  });

  group('command whitelisting & safety', () {
    test('start runs the fixed script with a single "start" arg', () async {
      final runner = FakeProcessRunner();
      final s = serviceWith(runner, home: '/home/tester');
      await s.start();
      expect(runner.calls, hasLength(1));
      expect(runner.calls.single.exe, '/home/tester/ai/scripts/ds4ctl');
      expect(runner.calls.single.args, ['start']);
    });

    test('stop passes exactly ["stop"]', () async {
      final runner = FakeProcessRunner();
      await serviceWith(runner).stop();
      expect(runner.calls.single.args, ['stop']);
    });

    // `ds4ctl stop` waits up to 60 s for DS4 to write its cache and let go
    // of the GPU, so a restart does not load the new model beside the old
    // one (review, 2026-11-20): the app waits longer than the script.
    test('stop waits longer than ds4ctl waits for DS4 to exit', () async {
      final runner = FakeProcessRunner();
      await serviceWith(runner).stop();
      expect(
        runner.calls.single.timeout,
        greaterThan(const Duration(seconds: 60)),
      );
    });

    test('log passes exactly ["log"]', () async {
      final runner = FakeProcessRunner(
        result: const ProcessRunResult(
          exitCode: 0,
          stdout: 'line1\nline2',
          stderr: '',
        ),
      );
      await serviceWith(runner).tailLog();
      expect(runner.calls.single.args, ['log']);
    });
  });

  group('start', () {
    test('ok on exit 0', () async {
      final s = serviceWith(FakeProcessRunner());
      final r = await s.start();
      expect(r.ok, isTrue);
      expect(r.message, contains('avviato'));
    });

    test('not ok on nonzero exit', () async {
      final runner = FakeProcessRunner(
        result: const ProcessRunResult(exitCode: 1, stdout: '', stderr: 'boom'),
      );
      final r = await serviceWith(runner).start();
      expect(r.ok, isFalse);
      expect(r.message, contains('codice 1'));
    });

    test(
      'timeout / process error surfaces log guidance, does not throw',
      () async {
        final runner = FakeProcessRunner(throwError: Exception('timeout'));
        final r = await serviceWith(runner).start();
        expect(r.ok, isFalse);
        expect(r.message, contains('log'));
      },
    );

    test('does not run when unavailable', () async {
      final runner = FakeProcessRunner();
      final r = await serviceWith(runner, scriptExists: false).start();
      expect(runner.calls, isEmpty);
      expect(r.ok, isFalse);
    });
  });

  group('stop', () {
    test('ok on exit 0', () async {
      final r = await serviceWith(FakeProcessRunner()).stop();
      expect(r.ok, isTrue);
      expect(r.message, contains('fermato'));
    });

    test('does not run when unavailable', () async {
      final runner = FakeProcessRunner();
      final r = await serviceWith(runner, isLinux: false).stop();
      expect(runner.calls, isEmpty);
      expect(r.ok, isFalse);
    });
  });

  group('tailLog', () {
    test('returns combined output', () async {
      final runner = FakeProcessRunner(
        result: const ProcessRunResult(
          exitCode: 0,
          stdout: 'server ready',
          stderr: '',
        ),
      );
      expect(await serviceWith(runner).tailLog(), 'server ready');
    });

    test('empty output falls back to log-file hint', () async {
      final runner = FakeProcessRunner(
        result: const ProcessRunResult(exitCode: 0, stdout: '', stderr: ''),
      );
      final out = await serviceWith(runner, home: '/home/x').tailLog();
      expect(out, contains('/home/x/ai/logs/ds4-server.log'));
    });

    test('returns guidance when unavailable', () async {
      final out = await serviceWith(
        FakeProcessRunner(),
        scriptExists: false,
      ).tailLog();
      expect(out, contains('non trovato'));
    });
  });

  group('port 8000 already taken', () {
    test('by another server: refused, ds4ctl never runs', () async {
      final runner = FakeProcessRunner();
      final r = await serviceWith(
        runner,
        onPort8000: ['qwen3.6-35b-a3b'],
      ).start();
      expect(r.ok, isFalse);
      expect(r.message, contains('occupata'));
      expect(r.message, contains('qwen3.6-35b-a3b'));
      expect(runner.calls, isEmpty);
    });

    test('by ds4 itself: start goes ahead', () async {
      final runner = FakeProcessRunner();
      final r = await serviceWith(
        runner,
        onPort8000: ['deepseek-v4-flash'],
      ).start();
      expect(r.ok, isTrue);
    });
  });

  group('GPU already held by another local model', () {
    test('start is refused before ds4ctl runs, with the way out', () async {
      final runner = FakeProcessRunner();
      final r = await serviceWith(
        runner,
        gpuHolder:
            'Qwen (llama.cpp) sta usando la GPU: ~/ai/scripts/qwenctl stop',
      ).start();
      expect(r.ok, isFalse);
      expect(r.message, contains('non ci starebbe'));
      expect(r.message, contains('qwenctl stop'));
      expect(runner.calls, isEmpty);
    });

    test('GPU free: start goes ahead', () async {
      final runner = FakeProcessRunner();
      final r = await serviceWith(runner).start();
      expect(r.ok, isTrue);
    });
  });

  group('the model to load', () {
    test('a chosen file reaches ds4ctl as DS4_MODEL, under gguf/', () async {
      final runner = FakeProcessRunner();
      await serviceWith(runner).start(model: 'GLM-5.3-Flash-Q2.gguf');
      expect(runner.calls.single.args, ['start']);
      expect(runner.environments.single, {
        'DS4_MODEL': 'gguf/GLM-5.3-Flash-Q2.gguf',
      });
    });

    test('no choice, or a blank one: no DS4_MODEL, ds4flash.gguf as '
        'before', () async {
      final runner = FakeProcessRunner();
      await serviceWith(runner).start();
      await serviceWith(runner).start(model: '   ');
      expect(runner.environments, [null, null]);
    });

    test('only a file name reaches the script, never a path', () async {
      final runner = FakeProcessRunner();
      await serviceWith(runner).start(model: '../../etc/passwd');
      expect(runner.environments.single, {'DS4_MODEL': 'gguf/passwd'});
    });
  });
}
