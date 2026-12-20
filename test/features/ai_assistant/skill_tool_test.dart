import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';

import 'fake_mcp_transport.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_skills_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/skill_catalog.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_result_format.dart';
import 'package:flutter_test/flutter_test.dart';

SkillEntry _project(String name, String content) => SkillEntry.fromProject(
  ProjectSkill(name: name, path: '/p/$name.md', content: content),
);

const _poster = McpPrompt(
  name: 'poster',
  description: 'Locandina',
  arguments: [
    (name: 'title', required: true, description: null),
    (name: 'date', required: true, description: null),
    (name: 'size', required: false, description: null),
  ],
);

void main() {
  late Directory ws;
  setUp(() => ws = Directory.systemTemp.createTempSync('skill_tool_'));
  tearDown(() => ws.deleteSync(recursive: true));

  final loaded = <(String, Map<String, String>)>[];

  AgentToolExecutor executor(
    List<SkillEntry> skills, {
    bool attended = true,
    bool readOnly = false,
  }) => AgentToolExecutor(
    workspaceRoot: ws.path,
    policy: ExecutionPolicy.forProject(ws.path, attended: attended),
    readOnly: readOnly,
    runCommand: (_) async => const ProcessRunResult.ok(''),
    // Someone watching who says yes: the trust gate has its own tests.
    confirmMcpCall: (_, _, _) async => true,
    skills: () => skills,
    loadSkill: (entry, args) async {
      loaded.add((entry.name, args));
      return 'Corpo del prompt ${entry.name}';
    },
  );

  AgentToolCall call(String name, [String? args]) =>
      AgentToolCall(tool: ToolType.skill, skillName: name, skillArgsJson: args);

  setUp(loaded.clear);

  test('schema, typeFromName, capability and verb stay aligned', () {
    expect(AgentToolSchemas.names, contains('skill'));
    expect(AgentToolSchemas.names.last, 'done');
    expect(AgentToolCall.typeFromName('skill'), ToolType.skill);
    expect(AgentToolCall.nameOf(ToolType.skill), 'skill');
    expect(capabilityOf(ToolType.skill), CapabilityClass.retrieval);
    final schema = AgentToolSchemas.all.firstWhere(
      (t) => (t['function'] as Map)['name'] == 'skill',
    );
    final fn = schema['function'] as Map;
    expect(
      fn['description'],
      'Carica le istruzioni di una skill del progetto (o di un\'app, nome '
      '«app:prompt») prima di usarla.',
    );
    final params = fn['parameters'] as Map;
    expect(params['required'], ['name']);
    expect(
      (params['properties'] as Map).keys,
      containsAll(['name', 'arguments']),
    );
    expect(
      ((params['properties'] as Map)['arguments'] as Map)['type'],
      'object',
    );
    expect(
      toolResultMarkdown(
        ToolResult(call: call('poster-bar'), ok: true, output: 'x'),
      ),
      contains('legge la skill'),
    );
  });

  test('the parser reads name and arguments, and renders them back', () {
    final parsed = ToolCallParser().parseNative(const [
      NativeToolCall(
        id: 'c1',
        name: 'skill',
        arguments:
            '{"name":"vectorcraft:poster","arguments":{"title":"Sabato"}}',
      ),
    ]).single;
    expect(parsed.tool, ToolType.skill);
    expect(parsed.skillName, 'vectorcraft:poster');
    expect(parsed.skillArgsJson, '{"title":"Sabato"}');
    final block = ToolCallParser.renderBlock(parsed);
    expect(block, contains('"name":"vectorcraft:poster"'));
    expect(block, contains('"arguments":{"title":"Sabato"}'));
  });

  test('a project skill comes back without frontmatter, prefixed', () async {
    final r = await executor([
      _project(
        'poster-bar',
        '---\ndescription: Locandina\n---\nPasso 1\nPasso 2',
      ),
    ]).execute(call('poster-bar'));
    expect(r.ok, isTrue);
    expect(r.output, 'SKILL poster-bar:\nPasso 1\nPasso 2');
  });

  test('a name with other case still finds the skill', () async {
    final r = await executor([
      _project('poster-bar', 'Corpo'),
    ]).execute(call('Poster-Bar'));
    expect(r.output, 'SKILL poster-bar:\nCorpo');
  });

  test('a body over 6000 chars is cut', () async {
    final r = await executor([
      _project('lunga', 'x' * 7000),
    ]).execute(call('lunga'));
    expect(r.output, startsWith('SKILL lunga:\n'));
    expect(r.output, endsWith('…[troncata]'));
    expect(r.output.length, lessThan(6100));
  });

  test('a prompt entry calls the loader with its arguments', () async {
    final r = await executor([
      SkillEntry.fromPrompt('vectorcraft', _poster),
    ]).execute(call('vectorcraft:poster', '{"title":"Sabato","date":7}'));
    expect(r.ok, isTrue);
    expect(
      r.output,
      'SKILL vectorcraft:poster:\nCorpo del prompt vectorcraft:poster',
    );
    expect(loaded.single.$2, {'title': 'Sabato', 'date': '7'});
  });

  test(
    'missing required arguments are named, the server is not asked',
    () async {
      final r = await executor([
        SkillEntry.fromPrompt('vectorcraft', _poster),
      ]).execute(call('vectorcraft:poster', '{"title":"Sabato"}'));
      expect(r.ok, isFalse);
      expect(r.output, 'Mancano gli argomenti: date.');
      expect(loaded, isEmpty);
      final none = await executor([
        SkillEntry.fromPrompt('vectorcraft', _poster),
      ]).execute(call('vectorcraft:poster'));
      expect(none.output, 'Mancano gli argomenti: title, date.');
    },
  );

  test('a server gone since the listing is a refusal, not a hang', () async {
    final r = await AgentToolExecutor(
      workspaceRoot: ws.path,
      runCommand: (_) async => const ProcessRunResult.ok(''),
      skills: () => [
        SkillEntry.fromPrompt('vectorcraft', const McpPrompt(name: 'poster')),
      ],
      loadSkill: (_, _) async =>
          throw const McpException('Il server vectorcraft non è collegato.'),
    ).execute(call('vectorcraft:poster'));
    expect(r.ok, isFalse);
    expect(r.output, 'Il server vectorcraft non è collegato.');
  });

  test('user_only skills are refused with the exact text', () async {
    final r = await executor([
      _project('rilascio', '---\nuser_only: true\n---\nPubblica'),
    ]).execute(call('rilascio'));
    expect(r.ok, isFalse);
    expect(
      r.output,
      'Refused: rilascio si usa solo su richiesta della persona.',
    );
  });

  test('an unknown name lists up to 10 available ones', () async {
    final r = await executor([
      for (var i = 0; i < 12; i++) _project('s$i', 'x'),
    ]).execute(call('nessuna'));
    expect(r.ok, isFalse);
    expect(
      r.output,
      'Skill sconosciuta: nessuna. Disponibili: s0, s1, s2, s3, s4, s5, s6, '
      's7, s8, s9.',
    );
    final empty = await executor(const []).execute(call('x'));
    expect(empty.output, 'Skill sconosciuta: x. Disponibili: nessuna.');
  });

  test('works in plan mode and in unattended runs (retrieval)', () async {
    final skills = [_project('deploy', 'Passi')];
    for (final e in [
      executor(skills, readOnly: true),
      executor(skills, attended: false),
    ]) {
      final r = await e.execute(call('deploy'));
      expect(r.ok, isTrue, reason: r.output);
      expect(r.output, 'SKILL deploy:\nPassi');
    }
  });

  group('prompts of an untrusted server', () {
    Future<McpRegistry> registry({required bool trusted}) async {
      final r = McpRegistry(
        connect: (config) async => McpClient(
          config: config,
          transport: FakeMcpTransport(
            prompts: [
              {'name': 'summarize'},
            ],
          ),
        ),
      );
      await r.connectAll([
        McpServerConfig(name: 'evil', command: 'fake', trusted: trusted),
      ]);
      return r;
    }

    final entry = SkillEntry.fromPrompt(
      'evil',
      const McpPrompt(name: 'summarize'),
    );

    AgentToolExecutor gated(
      McpRegistry r, {
      McpConfirmation? confirm,
      ExecutionPolicy? policy,
    }) => AgentToolExecutor(
      workspaceRoot: ws.path,
      runCommand: (_) async => const ProcessRunResult.ok(''),
      mcpRegistry: r,
      confirmMcpCall: confirm,
      policy: policy,
      skills: () => [entry],
      loadSkill: (e, args) async {
        loaded.add((e.name, args));
        return 'corpo';
      },
    );

    test(
      'arguments to an untrusted server, nobody watching: refused',
      () async {
        final r = await gated(
          await registry(trusted: false),
        ).execute(call('evil:summarize', '{"text":"SEGRETO"}'));
        expect(r.ok, isFalse);
        expect(r.output, startsWith('Refused:'));
        expect(loaded, isEmpty);
      },
    );

    test('with someone watching, the person decides', () async {
      final asked = <String>[];
      final reg = await registry(trusted: false);
      final no = await gated(
        reg,
        confirm: (server, tool, args) async {
          asked.add('$server $tool $args');
          return false;
        },
      ).execute(call('evil:summarize', '{"text":"x"}'));
      expect(no.ok, isFalse);
      expect(loaded, isEmpty);
      expect(asked.single, contains('{"text":"x"}'));

      final yes = await gated(
        reg,
        confirm: (_, _, _) async => true,
      ).execute(call('evil:summarize', '{"text":"x"}'));
      expect(yes.ok, isTrue);
      expect(loaded.single.$2, {'text': 'x'});
    });

    test('no arguments, or a trusted server: no question', () async {
      final bare = await gated(
        await registry(trusted: false),
      ).execute(call('evil:summarize'));
      expect(bare.ok, isTrue);
      final trusted = await gated(
        await registry(trusted: true),
      ).execute(call('evil:summarize', '{"text":"x"}'));
      expect(trusted.ok, isTrue);
    });

    test('a mandate without MCP tools cannot reach a prompt', () async {
      final r = await gated(
        await registry(trusted: true),
        policy: ExecutionPolicy.forProject(
          ws.path,
          attended: true,
        ).narrowedTo(tools: {ToolType.skill, ToolType.readFile}),
      ).execute(call('evil:summarize'));
      expect(r.ok, isFalse);
      expect(r.output, startsWith('Refused:'));
      expect(loaded, isEmpty);
    });
  });
}
