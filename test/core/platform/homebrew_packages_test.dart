import 'package:brainiac_plus/core/platform/homebrew_packages.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

const _brew = '/opt/homebrew/bin/brew';

/// The shape of `brew info --json=v2 --installed`, cut to what is read.
const _info = '''
{"formulae":[
  {"name":"whisper-cpp","full_name":"whisper-cpp","desc":"Speech to text",
   "versions":{"stable":"1.9.0"},
   "installed":[{"version":"1.8.2"}]},
  {"name":"odd"},
  42
 ],
 "casks":[
  {"token":"ollama-app","name":["Ollama"],"desc":"Local models",
   "version":"0.30.1","installed":"0.30.0,fbca09",
   "artifacts":[{"app":["Ollama.app"]},{"zap":[]}]},
  {"token":"font-inter","name":["Inter"],"desc":null,"version":"4.1",
   "installed":"4.1","artifacts":[{"font":["Inter.ttc"]}]}
 ]}''';

class _Runner implements ProcessRunner {
  _Runner([
    this.result = const ProcessRunResult(exitCode: 0, stdout: '', stderr: ''),
  ]);

  final ProcessRunResult result;
  final calls = <List<String>>[];
  final environments = <Map<String, String>?>[];

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add([executable, ...args]);
    environments.add(environment);
    return result;
  }
}

HomebrewPackages _service(_Runner runner, {bool brew = true}) =>
    HomebrewPackages(runner: runner, isFile: (p) => brew && p == _brew);

void main() {
  test('reads apps and tools; a font is a cask but not an app', () {
    final all = {for (final p in parseBrewInfo(_info)) p.name: p};
    expect(all.keys, ['ollama-app', 'font-inter', 'whisper-cpp', 'odd']);
    final app = all['ollama-app']!;
    expect(app.displayName, 'Ollama');
    expect(app.version, '0.30.0');
    expect(app.isApp, isTrue);
    expect(app.source, kBrewCaskSource);
    expect(all['font-inter']!.isApp, isFalse);
    final tool = all['whisper-cpp']!;
    expect(tool.version, '1.8.2');
    expect(tool.source, kBrewFormulaSource);
    expect(tool.isApp, isFalse);
    expect(all['odd']!.version, '');
  });

  test('without Homebrew: the reason, an empty list, nothing run', () async {
    final runner = _Runner();
    final service = _service(runner, brew: false);
    expect(service.unavailableReason, contains('https://brew.sh'));
    expect(await service.listInstalled(), isEmpty);
    final removed = await service.removePackage('jq', kBrewFormulaSource);
    expect(removed.ok, isFalse);
    expect(removed.message, contains('Homebrew'));
    expect(runner.calls, isEmpty);
  });

  test('a brew that fails is an error, never an empty list', () async {
    final service = _service(
      _Runner(
        const ProcessRunResult(
          exitCode: 1,
          stdout: '',
          stderr: 'Error: broken tap',
        ),
      ),
    );
    await expectLater(
      service.listInstalled(),
      throwsA(predicate((e) => '$e'.contains('broken tap'))),
    );
  });

  test('fixed argument lists, and brew never stops to ask', () async {
    final runner = _Runner();
    final service = _service(runner);
    expect(service.unavailableReason, isNull);
    await service.installPackage('ollama-app', kBrewCaskSource);
    await service.installPackage('jq', kBrewFormulaSource);
    await service.removePackage('ollama-app', kBrewCaskSource);
    final removed = await service.removePackage('jq', kBrewFormulaSource);
    await service.updatePackageLists();
    await service.upgradePackages();
    expect(runner.calls, [
      [_brew, 'install', '--cask', 'ollama-app'],
      [_brew, 'install', 'jq'],
      [_brew, 'uninstall', '--cask', 'ollama-app'],
      [_brew, 'uninstall', '--formula', 'jq'],
      [_brew, 'update'],
      [_brew, 'upgrade'],
    ]);
    expect(runner.environments.every((e) => e?['NONINTERACTIVE'] == '1'), true);
    expect(removed.message, 'jq rimosso.');
  });

  test('a name that is an option, or another source, runs nothing', () async {
    final runner = _Runner();
    final service = _service(runner);
    for (final (name, source) in [
      ('--force', kBrewFormulaSource),
      ('jq; rm', kBrewFormulaSource),
      ('jq', 'apt'),
    ]) {
      expect((await service.installPackage(name, source)).ok, isFalse);
      expect((await service.removePackage(name, source)).ok, isFalse);
    }
    expect(runner.calls, isEmpty);
  });

  test('a refused removal says what brew said', () async {
    final service = _service(
      _Runner(
        const ProcessRunResult(
          exitCode: 1,
          stdout: '',
          stderr: 'Error: Refusing to uninstall jq: required by foo',
        ),
      ),
    );
    final r = await service.removePackage('jq', kBrewFormulaSource);
    expect(r.ok, isFalse);
    expect(r.message, contains('required by foo'));
  });
}
