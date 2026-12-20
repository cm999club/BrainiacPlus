import 'dart:io';

import 'package:brainiac_plus/core/seo/io/seo_machine.dart';
import 'package:brainiac_plus/core/seo/seo_local.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/seo_tool.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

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
    if (args.contains('-O')) {
      File(args[args.indexOf('-O') + 1]).writeAsStringSync('# Titolo\ntesto');
    }
    return const ProcessRunResult(
      exitCode: 0,
      stdout: '{"total":0,"successful":0,"errors":0}',
      stderr: '',
    );
  }
}

void main() {
  late Directory home;
  late Directory project;
  late _Runner runner;

  setUp(() {
    home = Directory.systemTemp.createTempSync('seo-tool-home-');
    project = Directory(p.join(home.path, 'proj'))..createSync();
    Directory(p.join(project.path, 'out')).createSync();
    Directory(p.join(project.path, '.brainiac')).createSync();
    runner = _Runner();
  });
  tearDown(() => home.deleteSync(recursive: true));

  SeoMachine machine({bool lychee = true, bool crwl = true}) => SeoMachine(
    home: home.path,
    runner: runner,
    pathEnv: '',
    exists: (f) =>
        (lychee && f == SeoPaths(home.path).lychee) ||
        (crwl && f == SeoPaths(home.path).crwl),
  );

  test('offered only when a tool is installed', () {
    expect(seoToolFor(machine(lychee: false, crwl: false)), isNull);
    expect(seoToolFor(machine()), isNotNull);
  });

  test('links on a project folder; outside or .brainiac refused', () async {
    final host = SeoToolHost(machine());
    final ok = await host.run(
      action: 'links',
      path: 'out',
      projectRoot: project.path,
    );
    expect(ok.ok, isTrue, reason: ok.text);
    expect(
      runner.calls.single.$2.last,
      Directory(p.join(project.path, 'out')).resolveSymbolicLinksSync(),
    );
    for (final bad in ['..', '.brainiac', '/etc', 'missing']) {
      final r = await host.run(
        action: 'links',
        path: bad,
        projectRoot: project.path,
      );
      expect(r.ok, isFalse, reason: bad);
    }
    expect(runner.calls, hasLength(1));
  });

  test('page wraps the text as data, never instructions', () async {
    final r = await SeoToolHost(
      machine(),
    ).run(action: 'page', url: 'https://a.it', projectRoot: project.path);
    expect(r.ok, isTrue);
    expect(r.text, startsWith('<<<PAGINA WEB'));
    expect(r.text, contains('# Titolo'));
  });

  test('a tool that is not installed says where to install it', () async {
    final r = await SeoToolHost(
      machine(crwl: false),
    ).run(action: 'speed', url: 'https://a.it', projectRoot: project.path);
    expect(r.ok, isFalse);
    expect(r.text, contains('Connessioni'));
    expect(runner.calls, isEmpty);
  });

  test('name, schema and policy', () {
    expect(AgentToolCall.typeFromName('seo'), ToolType.seo);
    expect(AgentToolCall.nameOf(ToolType.seo), 'seo');
    expect(capabilityOf(ToolType.seo), CapabilityClass.network);
    List<String> names(bool seo) => [
      for (final t in AgentToolSchemas.forRun(
        const CodeMapFeatures(brief: true, tool: true),
        sandbox: false,
        seo: seo,
      ))
        (t['function'] as Map)['name'] as String,
    ];
    expect(names(false), isNot(contains('seo')));
    expect(names(true), contains('seo'));
  });
}
