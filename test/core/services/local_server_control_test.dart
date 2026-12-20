import 'package:brainiac_plus/core/services/local_server_control.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/services/qwen_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Runner implements ProcessRunner {
  final ProcessRunResult result;
  final bool throws;
  final calls = <(String, List<String>)>[];

  /// What each call added to the environment, null for nothing.
  final envs = <Map<String, String>?>[];
  _Runner(this.result, {this.throws = false});

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add((executable, args));
    envs.add(environment);
    if (throws) throw Exception('timeout');
    return result;
  }
}

LocalServerControl _control(_Runner runner, {bool exists = true}) =>
    LocalServerControl(
      runner: runner,
      home: '/home/u',
      isLinux: true,
      pathExists: (_) => exists,
    );

void main() {
  test('start runs the fixed script with a fixed verb, no shell', () async {
    final runner = _Runner(
      const ProcessRunResult.ok(
        'Avvio …\nqwen: PRONTO su http://127.0.0.1:8081/v1',
      ),
    );
    final r = await _control(runner).start(LocalServer.qwen);
    expect(runner.calls.single.$1, '/home/u/ai/scripts/qwenctl');
    expect(runner.calls.single.$2, ['start']);
    expect(r.ok, isTrue);
    expect(r.message, 'qwen: PRONTO su http://127.0.0.1:8081/v1');
  });

  test("the script's refusal reaches the user as it said it", () async {
    final runner = _Runner(
      const ProcessRunResult.failed(
        'qwen: ds4 occupa la GPU. Prima: ~/ai/scripts/ds4ctl stop',
      ),
    );
    final r = await _control(runner).start(LocalServer.qwen);
    expect(r.ok, isFalse);
    expect(r.message, contains('ds4ctl stop'));
  });

  test('stop drives rizzoctl', () async {
    final runner = _Runner(const ProcessRunResult.ok('rizzo: fermato'));
    final r = await _control(runner).stop(LocalServer.rizzo);
    expect(runner.calls.single.$1, '/home/u/ai/scripts/rizzoctl');
    expect(runner.calls.single.$2, ['stop']);
    expect(r.message, 'rizzo: fermato');
  });

  test(
    'missing script: nothing runs, the message says where to look',
    () async {
      final runner = _Runner(const ProcessRunResult.ok(''));
      final control = _control(runner, exists: false);
      expect(control.isAvailable(LocalServer.rizzo), isFalse);
      final r = await control.start(LocalServer.rizzo);
      expect(r.ok, isFalse);
      expect(r.message, contains('rizzoctl'));
      expect(runner.calls, isEmpty);
    },
  );

  test('a timeout is reported, never thrown at the UI', () async {
    final runner = _Runner(const ProcessRunResult.ok(''), throws: true);
    final r = await _control(runner).start(LocalServer.qwen);
    expect(r.ok, isFalse);
    expect(r.message, contains('qwenctl status'));
  });

  test('Rizzo gets the chosen device; Qwen never gets one', () async {
    final runner = _Runner(const ProcessRunResult.ok('ok'));
    final control = _control(runner);
    await control.start(LocalServer.rizzo, device: DecisionEngineDevice.cpu);
    await control.start(LocalServer.qwen, device: DecisionEngineDevice.cpu);
    expect(runner.calls[0].$2, ['start', 'cpu']);
    expect(runner.calls[1].$2, ['start']);
  });

  test('device names parse leniently: unknown is auto', () {
    expect(DecisionEngineDevice.parse('gpu'), DecisionEngineDevice.gpu);
    expect(DecisionEngineDevice.parse('tpu'), DecisionEngineDevice.auto);
    expect(DecisionEngineDevice.parse(null), DecisionEngineDevice.auto);
  });

  test('Qwen starts with QWEN_MODEL from the enum, never free text', () async {
    final runner = _Runner(const ProcessRunResult.ok('qwen: PRONTO'));
    await _control(
      runner,
    ).start(LocalServer.qwen, qwenModel: QwenModel.abliterated);
    expect(runner.calls.single.$1, '/home/u/ai/scripts/qwenctl');
    expect(runner.calls.single.$2, ['start']);
    expect(runner.envs.single, {'QWEN_MODEL': 'abliterated'});
  });

  test('without a choice Qwen still says normale', () async {
    // An app started from a terminal with QWEN_MODEL exported must not let
    // that variable decide: the app always passes its own.
    final runner = _Runner(const ProcessRunResult.ok('qwen: PRONTO'));
    await _control(runner).start(LocalServer.qwen);
    expect(runner.envs.single, {'QWEN_MODEL': 'normale'});
  });

  test('Rizzo and stop carry no environment', () async {
    final runner = _Runner(const ProcessRunResult.ok('ok'));
    final control = _control(runner);
    await control.start(
      LocalServer.rizzo,
      device: DecisionEngineDevice.gpu,
      qwenModel: QwenModel.abliterated,
    );
    await control.stop(LocalServer.qwen);
    await control.tailLog(LocalServer.qwen);
    expect(runner.envs, [null, null, null]);
  });

  test('tailLog asks the script for its log', () async {
    final runner = _Runner(const ProcessRunResult.ok('slot print_timing ...'));
    final out = await _control(runner).tailLog(LocalServer.qwen);
    expect(runner.calls.single.$2, ['log']);
    expect(out, contains('print_timing'));
  });
}
