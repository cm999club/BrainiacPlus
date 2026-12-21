import 'dart:io';

import 'package:brainiac_plus/core/local_services/io/service_kit_machine.dart';
import 'package:brainiac_plus/core/local_services/service_kit.dart';
import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

class _Runner implements ProcessRunner {
  final calls = <(String, List<String>)>[];
  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add((executable, args));
    if (executable == '/bin/chmod' && !Platform.isWindows) {
      return Process.runSync(executable, args).exitCode == 0
          ? const ProcessRunResult.ok('')
          : const ProcessRunResult.failed('chmod');
    }
    return const ProcessRunResult.ok('Started');
  }
}

void main() {
  late Directory home;
  late _Runner runner;
  setUp(() {
    home = Directory.systemTemp.createTempSync('kit');
    runner = _Runner();
  });
  tearDown(() => home.deleteSync(recursive: true));

  ServiceKitMachine machine(HostOs os, {bool docker = true}) =>
      ServiceKitMachine(
        home: home.path,
        os: os,
        runner: runner,
        exists: (f) => docker && f.contains('docker'),
        env: const {'ProgramFiles': r'C:\Program Files'},
      );

  test('prepare writes the files, the secret private, then up -d', () async {
    final m = machine(HostOs.linux);
    expect(m.state(KitService.searxng), KitState.missing);
    final r = await m.prepareAndStart(KitService.searxng);
    expect(r.ok, isTrue, reason: r.message);
    expect(m.state(KitService.searxng), KitState.ours);
    final dir = '${home.path}/ai/compose';
    expect(File('$dir/search.yml').existsSync(), isTrue);
    expect(File('$dir/searxng/settings.yml').existsSync(), isTrue);
    final secret = File('$dir/searxng/secret.env');
    expect(secret.readAsStringSync(), contains('SEARXNG_SECRET='));
    if (!Platform.isWindows) {
      expect(secret.statSync().mode & 0x3f, 0, reason: 'nobody else reads it');
    }
    expect(runner.calls.any((c) => c.$1 == '/bin/chmod'), isTrue);
    final up = runner.calls.last;
    expect(up.$1, contains('docker'));
    expect(up.$2, kitUpArgs('$dir/search.yml'));
  });

  test('a second prepare keeps every file, the secret too', () async {
    final m = machine(HostOs.linux);
    await m.prepare(KitService.n8n);
    final secret = File('${home.path}/ai/compose/n8n/secret.env');
    final first = secret.readAsStringSync();
    await m.prepare(KitService.n8n);
    expect(secret.readAsStringSync(), first);
  });

  test('a compose file of the person is never touched nor started', () async {
    final f = File('${home.path}/ai/compose/search.yml')
      ..createSync(recursive: true)
      ..writeAsStringSync('services: {}\n');
    final m = machine(HostOs.linux);
    expect(m.state(KitService.searxng), KitState.theirs);
    final r = await m.prepareAndStart(KitService.searxng);
    expect(r.ok, isFalse);
    expect(f.readAsStringSync(), 'services: {}\n');
    expect(runner.calls, isEmpty);
  });

  test('a folder that is a link on the way is refused', () async {
    final elsewhere = Directory('${home.path}/elsewhere')..createSync();
    Directory('${home.path}/ai').createSync();
    Link('${home.path}/ai/compose').createSync(elsewhere.path);
    final r = await machine(HostOs.linux).prepare(KitService.n8n);
    expect(r.ok, isFalse);
    expect(r.message, contains('link'));
    expect(elsewhere.listSync(), isEmpty);
  }, skip: Platform.isWindows ? 'links need privileges on Windows' : null);

  test('on Windows there is no chmod', () async {
    final r = await machine(HostOs.windows).prepare(KitService.n8n);
    expect(r.ok, isTrue, reason: r.message);
    expect(runner.calls.where((c) => c.$1 == '/bin/chmod'), isEmpty);
  });

  test('without Docker nothing starts', () async {
    final m = machine(HostOs.macos, docker: false);
    await m.prepare(KitService.n8n);
    final r = await m.start(KitService.n8n);
    expect(r.ok, isFalse);
    expect(r.message, contains('Docker'));
  });
}
