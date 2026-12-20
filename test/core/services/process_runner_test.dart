import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/svg_to_png.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A process that exits when told ([exit]) or when killed, and says what it
/// was sent.
class _FakeProcess implements Process {
  final Completer<int> _exit = Completer<int>();
  final List<ProcessSignal> signals = [];
  final String out;

  _FakeProcess({this.out = ''});

  void exit(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Future<int> get exitCode => _exit.future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    exit(-9);
    return true;
  }

  @override
  Stream<List<int>> get stdout => Stream.value(utf8.encode(out));

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  int get pid => 4242;

  @override
  IOSink get stdin => throw UnimplementedError();
}

/// A process the app may no longer signal: pkexec once the password is
/// typed runs as root, and kill(2) from the user fails (EPERM). It exits
/// only when told ([exit]).
class _RootProcess extends _FakeProcess {
  _RootProcess({super.out});

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    return false;
  }
}

void main() {
  group('KillOnTimeoutProcessRunner', () {
    // Review: «ho annullato» while systemctl, run as root after a late
    // password, went on and did it.
    test('a process its kill cannot stop is waited for: its real end is '
        'the answer', () async {
      final process = _RootProcess(out: 'fatto');
      final runner = KillOnTimeoutProcessRunner(
        start: (_, _, {environment}) async => process,
        refusedKillGrace: const Duration(seconds: 5),
      );
      final pending = runner.run('/usr/bin/pkexec', const [
        '/usr/bin/systemctl',
        'stop',
        'ollama.service',
      ], timeout: const Duration(milliseconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(process.signals, [ProcessSignal.sigkill]);
      process.exit(0);
      final result = await pending;
      expect((result.exitCode, result.stdout), (0, 'fatto'));
    });

    test('one still running after the grace is said so, not as a timeout '
        'that stopped it', () async {
      final process = _RootProcess();
      final runner = KillOnTimeoutProcessRunner(
        start: (_, _, {environment}) async => process,
        refusedKillGrace: const Duration(milliseconds: 20),
      );
      await expectLater(
        runner.run(
          '/usr/bin/pkexec',
          const [],
          timeout: const Duration(milliseconds: 20),
        ),
        throwsA(isA<ProcessOutlivedKillException>()),
      );
      process.exit(0);
    });

    test('a process past its timeout is killed, not left running', () async {
      final process = _FakeProcess();
      final started = <(String, List<String>)>[];
      final runner = KillOnTimeoutProcessRunner(
        start: (exe, args, {environment}) async {
          started.add((exe, args));
          return process;
        },
      );
      await expectLater(
        runner.run('rsvg-convert', [
          '-o',
          '/tmp/x.png',
        ], timeout: const Duration(milliseconds: 20)),
        throwsA(isA<TimeoutException>()),
      );
      expect(started.single.$1, 'rsvg-convert');
      expect(started.single.$2, ['-o', '/tmp/x.png']);
      expect(process.signals, [ProcessSignal.sigkill]);
    });

    test('a process that exits in time gives its code and output, and is '
        'not killed', () async {
      final process = _FakeProcess(out: 'fatto');
      final runner = KillOnTimeoutProcessRunner(
        start: (_, _, {environment}) async => process,
      );
      final pending = runner.run(
        'x',
        const [],
        timeout: const Duration(seconds: 5),
      );
      process.exit(0);
      final result = await pending;
      expect(result.ok, isTrue);
      expect(result.stdout, 'fatto');
      expect(process.signals, isEmpty);
    });

    test(
      'a real process past its timeout ends: killed, exit code -9',
      () async {
        late Process started;
        final runner = KillOnTimeoutProcessRunner(
          start: (exe, args, {environment}) async =>
              started = await Process.start(exe, args, runInShell: false),
        );
        await expectLater(
          runner.run('sleep', [
            '30',
          ], timeout: const Duration(milliseconds: 200)),
          throwsA(isA<TimeoutException>()),
        );
        expect(
          await started.exitCode.timeout(const Duration(seconds: 5)),
          -ProcessSignal.sigkill.signalNumber,
        );
      },
      skip: Platform.isLinux ? false : 'needs /bin/sleep',
    );

    test('it passes the environment to its starter', () async {
      final process = _FakeProcess();
      Map<String, String>? seen;
      final runner = KillOnTimeoutProcessRunner(
        start: (_, _, {environment}) async {
          seen = environment;
          return process;
        },
      );
      final pending = runner.run(
        'x',
        const [],
        environment: const {'QWEN_MODEL': 'abliterated'},
      );
      process.exit(0);
      await pending;
      expect(seen, {'QWEN_MODEL': 'abliterated'});
    });

    test('a real process started by it sees the variable', () async {
      final r = await const KillOnTimeoutProcessRunner().run(
        '/usr/bin/env',
        const [],
        environment: const {'BRAINIAC_QWEN_TEST': 'abliterated'},
        timeout: const Duration(seconds: 10),
      );
      expect(r.stdout.split('\n'), contains('BRAINIAC_QWEN_TEST=abliterated'));
    }, skip: Platform.isLinux ? false : 'needs /usr/bin/env');
  });

  group('SystemProcessRunner', () {
    test(
      "hands the variable to the process, on top of the app's own",
      () async {
        final r = await const SystemProcessRunner().run(
          '/usr/bin/env',
          const [],
          environment: const {'BRAINIAC_QWEN_TEST': 'abliterated'},
        );
        expect(r.ok, isTrue);
        final lines = r.stdout.split('\n');
        expect(lines, contains('BRAINIAC_QWEN_TEST=abliterated'));
        // The app's environment is still there: PATH comes from it.
        expect(lines.any((l) => l.startsWith('PATH=')), isTrue);
      },
      skip: Platform.isLinux ? false : 'needs /usr/bin/env',
    );
  });

  test('«Converti in PNG» runs rsvg-convert through the runner that kills '
      'on timeout', () {
    final container = ProviderContainer(
      overrides: [toolchainProbeProvider.overrideWithValue(ToolchainProbe())],
    );
    addTearDown(container.dispose);
    expect(
      container.read(svgToPngProvider).runner,
      isA<KillOnTimeoutProcessRunner>(),
    );
  });
}
