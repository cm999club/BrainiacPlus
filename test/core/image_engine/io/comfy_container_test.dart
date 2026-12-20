import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:brainiac_plus/core/image_engine/io/comfy_container.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';

class _Call {
  _Call(this.executable, this.args, this.timeout);
  final String executable;
  final List<String> args;
  final Duration? timeout;
}

class _FakeRunner implements ProcessRunner {
  final calls = <_Call>[];
  final Map<String, ProcessRunResult> byVerb = {};

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add(_Call(executable, args, timeout));
    return byVerb[args.first] ?? const ProcessRunResult.ok('');
  }
}

const _home = '/home/tester';

/// A `docker` that has ended: it exited with 0 at once and prints [out]
/// after that, as a pipe still holding its bytes does.
class _EndedProcess implements Process {
  _EndedProcess(this.out);

  final List<int> out;

  @override
  Future<int> get exitCode => Future.value(0);

  @override
  Stream<List<int>> get stdout =>
      Stream.fromFuture(Future<List<int>>.delayed(Duration.zero, () => out));

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  int get pid => 4242;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => false;

  @override
  IOSink get stdin => throw UnimplementedError();
}

/// The door as the app builds it, its `docker` started by [byVerb]: what
/// each verb prints, as bytes.
ComfyContainerControl _onThisMachine(Map<String, List<int>> byVerb) =>
    ComfyContainerControl.onThisMachine(
      home: _home,
      exists: (p) => p == '/usr/bin/docker',
      start: (executable, args, {environment}) async =>
          _EndedProcess(byVerb[args.first] ?? const []),
    );

String _fixture() => File(
  'test/fixtures/image_engine/docker_inspect_comfyui.json',
).readAsStringSync();

Map<String, dynamic> _fixtureMap() =>
    jsonDecode(_fixture()) as Map<String, dynamic>;

ComfyContainerControl _control(
  _FakeRunner runner, {
  bool Function(String)? exists,
}) => ComfyContainerControl(
  runner: runner,
  home: _home,
  exists: exists ?? (p) => p == '/usr/bin/docker',
);

void main() {
  group('parseInspect', () {
    test('reads the fixture', () {
      final info = ComfyContainerControl.parseInspect(_fixture())!;
      expect(info.running, isTrue);
      expect(info.status, 'running');
      expect(info.service, 'comfyui');
      expect(info.configFiles, contains('/home/tester/ai/compose/comfy.yml'));
      expect(info.publishedPorts, [8188]);
      expect(
        info.command,
        containsAll(['bash', '/opt/scripts/comfyui_entrypoint.sh']),
      );
      expect(info.image, startsWith('rocm/pytorch'));
      expect(info.startedAt, isNotNull);
    });

    test('not json is null', () {
      expect(ComfyContainerControl.parseInspect('not json'), isNull);
    });

    test('a stopped container has an exit code', () {
      final m = _fixtureMap();
      m['State'] = {
        ...(m['State'] as Map<String, dynamic>),
        'Running': false,
        'Status': 'exited',
        'ExitCode': 137,
      };
      final info = ComfyContainerControl.parseInspect(jsonEncode(m))!;
      expect(info.running, isFalse);
      expect(info.exitCode, 137);
    });

    // Review control-2: with `restart: unless-stopped` (spec §5), moby
    // keeps Running true while it restarts a container that exited, with
    // its exit code.
    test('a container Docker restarts: running, restarting, its exit code '
        'and its restarts', () {
      final m = _fixtureMap();
      m['State'] = {
        ...(m['State'] as Map<String, dynamic>),
        'Status': 'restarting',
        'Running': true,
        'Restarting': true,
        'Pid': 0,
        'ExitCode': 1,
      };
      m['RestartCount'] = 3;
      final info = ComfyContainerControl.parseInspect(jsonEncode(m))!;
      expect(info.running, isTrue);
      expect(info.restarting, isTrue);
      expect(info.exitCode, 1);
      expect(info.restartCount, 3);

      final running = ComfyContainerControl.parseInspect(_fixture())!;
      expect(running.restarting, isFalse);
      expect(running.exitCode, isNull);
    });

    // Review control-3: a stopped container has no NetworkSettings.Ports;
    // its bindings stay in HostConfig.PortBindings.
    test('a stopped container publishes the ports it binds', () {
      final m = _fixtureMap();
      m['State'] = {
        ...(m['State'] as Map<String, dynamic>),
        'Running': false,
        'Status': 'exited',
        'ExitCode': 0,
      };
      (m['NetworkSettings'] as Map<String, dynamic>)['Ports'] =
          <String, dynamic>{};
      m['HostConfig'] = {
        'PortBindings': {
          '8188/tcp': [
            {'HostIp': '127.0.0.1', 'HostPort': '8189'},
          ],
          '9000/tcp': [
            {'HostIp': '192.168.1.5', 'HostPort': '9000'},
          ],
          '7000/tcp': [
            {'HostIp': '', 'HostPort': ''},
          ],
        },
      };
      final info = ComfyContainerControl.parseInspect(jsonEncode(m))!;
      expect(info.running, isFalse);
      expect(info.publishedPorts, [8189]);

      // Running, what it publishes now wins over what it binds.
      final live = _fixtureMap()
        ..['HostConfig'] = {
          'PortBindings': {
            '8188/tcp': [
              {'HostIp': '127.0.0.1', 'HostPort': '8190'},
            ],
          },
        };
      expect(
        ComfyContainerControl.parseInspect(jsonEncode(live))!.publishedPorts,
        [8188],
      );
    });

    test('keeps only host ports open to the machine', () {
      final m = _fixtureMap();
      (m['NetworkSettings'] as Map<String, dynamic>)['Ports'] = {
        '8188/tcp': [
          {'HostIp': '', 'HostPort': '8188'},
          {'HostIp': '::', 'HostPort': '9000'},
          {'HostIp': '192.168.1.5', 'HostPort': '7000'},
        ],
        '22/tcp': null,
      };
      final info = ComfyContainerControl.parseInspect(jsonEncode(m))!;
      expect(info.publishedPorts, [8188, 9000]);
    });
  });

  group('isOurs', () {
    test('true for the fixture', () {
      final info = ComfyContainerControl.parseInspect(_fixture())!;
      expect(ComfyContainerControl.isOurs(info, _home), isTrue);
    });

    test('false for another service label', () {
      final m = _fixtureMap();
      ((m['Config'] as Map)['Labels'] as Map)['com.docker.compose.service'] =
          'web';
      final info = ComfyContainerControl.parseInspect(jsonEncode(m))!;
      expect(ComfyContainerControl.isOurs(info, _home), isFalse);
    });

    test('false for another compose file', () {
      final m = _fixtureMap();
      ((m['Config'] as Map)['Labels']
              as Map)['com.docker.compose.project.config_files'] =
          '/home/tester/other/comfy.yml';
      final info = ComfyContainerControl.parseInspect(jsonEncode(m))!;
      expect(ComfyContainerControl.isOurs(info, _home), isFalse);
    });
  });

  group('dockerPath', () {
    test('prefers /usr/bin/docker', () {
      final c = _control(_FakeRunner(), exists: (_) => true);
      expect(c.dockerPath, '/usr/bin/docker');
    });

    test('falls back to /usr/local/bin/docker', () {
      final c = _control(
        _FakeRunner(),
        exists: (p) => p == '/usr/local/bin/docker',
      );
      expect(c.dockerPath, '/usr/local/bin/docker');
    });

    test('null without docker gives noDocker', () async {
      final runner = _FakeRunner();
      final c = _control(runner, exists: (_) => false);
      expect(c.dockerPath, isNull);
      final l = await c.inspect();
      expect(l.verdict, ContainerVerdict.noDocker);
      expect(l.reason, 'Docker non è installato');
      expect(runner.calls, isEmpty);
    });
  });

  group('argv', () {
    test('inspect, start, stop, logs, repair', () async {
      final runner = _FakeRunner()
        ..byVerb['inspect'] = ProcessRunResult.ok(_fixture());
      final c = _control(runner);
      await c.inspect();
      await c.start();
      await c.stop();
      await c.logs();
      await c.repairGguf();
      final argv = runner.calls.map((x) => x.args).toList();
      expect(
        runner.calls.every((x) => x.executable == '/usr/bin/docker'),
        isTrue,
      );
      expect(
        argv,
        containsAllInOrder([
          // Only a container: with none of that name, Docker would print
          // an image, a network or a volume called comfyui (review
          // control-5).
          [
            'inspect',
            '--type',
            'container',
            '--format',
            '{{json .}}',
            'comfyui',
          ],
          ['start', 'comfyui'],
          ['stop', '--time', '30', 'comfyui'],
          ['logs', '--tail', '2000', '--timestamps', 'comfyui'],
          [
            'exec',
            '--user',
            '1000:1000',
            'comfyui',
            '/opt/venv/bin/pip',
            'install',
            '-r',
            '/comfyui/custom_nodes/ComfyUI-GGUF/requirements.txt',
          ],
        ]),
      );
    });

    test('timeouts', () async {
      final runner = _FakeRunner()
        ..byVerb['inspect'] = ProcessRunResult.ok(_fixture());
      final c = _control(runner);
      await c.start();
      await c.stop();
      await c.logs();
      await c.repairGguf();
      Duration? of(String verb) =>
          runner.calls.firstWhere((x) => x.args.first == verb).timeout;
      expect(runner.calls.first.timeout, const Duration(seconds: 20));
      expect(of('start'), const Duration(seconds: 20));
      expect(of('stop'), const Duration(seconds: 60));
      expect(of('logs'), const Duration(seconds: 20));
      expect(of('exec'), const Duration(minutes: 10));
    });
  });

  group('inspect refusals', () {
    test('no such object is missing', () async {
      final runner = _FakeRunner()
        ..byVerb['inspect'] = const ProcessRunResult.failed(
          'Error: No such object: comfyui',
        );
      final l = await _control(runner).inspect();
      expect(l.verdict, ContainerVerdict.missing);
    });

    test('no such container, as Docker says it of a container only, is '
        'missing', () async {
      final runner = _FakeRunner()
        ..byVerb['inspect'] = const ProcessRunResult.failed(
          'Error response from daemon: No such container: comfyui',
        );
      final l = await _control(runner).inspect();
      expect(l.verdict, ContainerVerdict.missing);
    });

    test('permission denied', () async {
      final runner = _FakeRunner()
        ..byVerb['inspect'] = const ProcessRunResult.failed(
          'permission denied while trying to connect to the docker API',
        );
      final l = await _control(runner).inspect();
      expect(l.verdict, ContainerVerdict.dockerUnavailable);
      expect(l.reason, 'Docker non risponde: permesso negato');
    });

    test('other failures give the first stderr line', () async {
      final runner = _FakeRunner()
        ..byVerb['inspect'] = const ProcessRunResult.failed(
          'boom\nsecond line',
        );
      final l = await _control(runner).inspect();
      expect(l.verdict, ContainerVerdict.dockerUnavailable);
      expect(l.reason, 'boom');
    });

    test('ours and not ours', () async {
      final runner = _FakeRunner()
        ..byVerb['inspect'] = ProcessRunResult.ok(_fixture());
      final l = await _control(runner).inspect();
      expect(l.verdict, ContainerVerdict.ours);
      expect(l.info!.running, isTrue);

      final m = _fixtureMap();
      ((m['Config'] as Map)['Labels'] as Map)['com.docker.compose.service'] =
          'web';
      runner.byVerb['inspect'] = ProcessRunResult.ok(jsonEncode(m));
      final n = await _control(runner).inspect();
      expect(n.verdict, ContainerVerdict.notOurs);
    });
  });

  group('logs', () {
    test('lines without stamps: stdout, then stderr, without ANSI', () async {
      final runner = _FakeRunner()
        ..byVerb['logs'] = const ProcessRunResult(
          exitCode: 0,
          stdout: '\x1B[32mok\x1B[0m out\n',
          stderr: 'err\n',
        );
      expect(await _control(runner).logs(), 'ok out\nerr\n');
    });

    // Without a TTY Docker keeps the two streams apart: `docker logs` prints
    // the container's stdout, then its stderr. The page meant for a failed
    // start reads them in time order, by each line's stamp read as a time:
    // Docker trims the nanoseconds' trailing zeros, so «…05.1Z» is before
    // «…05.12Z» and «…06Z» before «…06.5Z», which comparing the text would
    // not say (final review F7).
    test('in time order: the two streams merged by their stamps', () async {
      const out = [
        '2026-11-24T10:32:05.1Z [ComfyUI-Manager] git pull: up to date',
        '2026-11-24T10:32:06Z Requirement already satisfied: torch',
        '2026-11-24T10:32:06.500000002Z Import times for custom nodes:',
        '2026-11-24T10:32:07.25Z \x1B[32mStarting server\x1B[0m',
      ];
      const err = [
        '2026-11-24T10:32:05.12Z ERROR: Could not install gguf',
        '2026-11-24T10:32:06.5Z Traceback (most recent call last):',
        // No stamp: it stays after the line before it in its stream.
        '  File "/comfyui/nodes.py", line 2131, in load_custom_node',
        "2026-11-24T10:32:06.500000001Z ModuleNotFoundError: No module named "
            "'gguf'",
        // The same time as stdout's line: stdout's comes first.
        '2026-11-24T10:32:07.25Z [ERROR] after the start',
      ];
      final runner = _FakeRunner()
        ..byVerb['logs'] = ProcessRunResult(
          exitCode: 0,
          stdout: '${out.join('\n')}\n',
          stderr: '${err.join('\n')}\n',
        );
      final log = await _control(runner).logs();
      expect(log.split('\n'), [
        out[0],
        err[0],
        out[1],
        err[1],
        err[2],
        err[3],
        out[2],
        '2026-11-24T10:32:07.25Z Starting server',
        err[4],
        '',
      ]);
    });

    test('a stream whose last line has no newline is still its own line', () {
      expect(
        ComfyContainerControl.inTimeOrder(
          '2026-11-24T10:32:05Z a',
          '2026-11-24T10:32:04Z b\n',
        ),
        '2026-11-24T10:32:04Z b\n2026-11-24T10:32:05Z a\n',
      );
      expect(ComfyContainerControl.inTimeOrder('', ''), '');
    });

    test('keeps the last 512 KB cut at a line start', () async {
      final line = '${'x' * 99}\n';
      final text = 'HEAD-LINE\n${line * 8000}';
      final runner = _FakeRunner()..byVerb['logs'] = ProcessRunResult.ok(text);
      final out = await _control(runner).logs();
      expect(out.length, lessThanOrEqualTo(512 * 1024));
      expect(out.length, greaterThan(500 * 1024));
      expect(out.startsWith('xxxx'), isTrue);
      expect(out.contains('HEAD-LINE'), isFalse);
      expect(out.split('\n').first.length, 99);
    });

    test('failure speaks Italian', () async {
      final runner = _FakeRunner()
        ..byVerb['logs'] = const ProcessRunResult.failed('no daemon');
      expect(await _control(runner).logs(), 'Docker non risponde: no daemon');
    });
  });

  // Review control-6: one byte that is not UTF-8 (a file name in Latin-1,
  // with a log driver that keeps raw bytes) turned the whole log into
  // «Docker non risponde: FormatException …».
  group('as the app builds it', () {
    test('a byte of the log that is not UTF-8 is one character, not the '
        'whole log lost', () async {
      final log = [
        ...utf8.encode(
          "2026-11-24T10:32:05Z Value not in list: ckpt_name: 'caf",
        ),
        0xE8,
        ...utf8.encode(".safetensors'\n2026-11-24T10:32:06Z ok\n"),
      ];
      expect(
        await _onThisMachine({'logs': log}).logs(),
        "2026-11-24T10:32:05Z Value not in list: ckpt_name: "
        "'caf\uFFFD.safetensors'\n"
        '2026-11-24T10:32:06Z ok\n',
      );
    });

    test(
      'inspect reads its JSON strictly: not UTF-8 is no container',
      () async {
        final good = await _onThisMachine({
          'inspect': utf8.encode(_fixture()),
        }).inspect();
        expect(good.verdict, ContainerVerdict.ours);

        // The byte in the image's name.
        final text = _fixture();
        final at = utf8.encode(text.substring(0, text.indexOf('rocm/'))).length;
        final bytes = utf8.encode(text);
        final bad = await _onThisMachine({
          'inspect': [...bytes.sublist(0, at), 0xE8, ...bytes.sublist(at)],
        }).inspect();
        expect(bad.verdict, ContainerVerdict.dockerUnavailable);
        expect(bad.reason, startsWith('Docker non risponde: FormatException'));
      },
    );
  });

  group('guarded verbs', () {
    test('refuse when the container is not ours', () async {
      final m = _fixtureMap();
      ((m['Config'] as Map)['Labels'] as Map)['com.docker.compose.service'] =
          'web';
      final runner = _FakeRunner()
        ..byVerb['inspect'] = ProcessRunResult.ok(jsonEncode(m));
      final c = _control(runner);
      for (final r in [await c.start(), await c.stop(), await c.repairGguf()]) {
        expect(r.ok, isFalse);
        expect(
          r.message,
          'Il container comfyui non viene da ~/ai/compose/comfy.yml: '
          'la app non lo comanda.',
        );
      }
      expect(runner.calls.every((x) => x.args.first == 'inspect'), isTrue);
    });

    test('refuse with the lookup reason when docker is missing', () async {
      final runner = _FakeRunner();
      final c = _control(runner, exists: (_) => false);
      final r = await c.start();
      expect(r.ok, isFalse);
      expect(r.message, 'Docker non è installato');
      expect(runner.calls, isEmpty);
    });
  });

  test('stripAnsi', () {
    expect(ComfyContainerControl.stripAnsi('\x1B[1;31mR\x1B[0m'), 'R');
  });
}
