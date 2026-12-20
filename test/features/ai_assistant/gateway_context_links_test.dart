import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/gateway/gateway_client.dart';
import 'package:brainiac_plus/core/gateway/gateway_mcp_backend.dart';
import 'package:brainiac_plus/core/gateway/gateway_token_file.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/brainiac_mcp_factory.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/chat_composition.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/attachment_payload.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_context.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_memory_service.dart';
import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:flutter_test/flutter_test.dart';

/// The review's probes (context-loaders-read-tokens-through-links,
/// remember-writes-token-file-through-link,
/// secret-path-check-matches-names-not-the-folder): a cloned project with
/// links into the token folders must put no token in a prompt or an MCP
/// answer, and the app's own writes must not follow a link.
void main() {
  late String? Function() previousHome;
  late Directory base;
  late Directory home;
  late Directory project;
  late String desktop;
  late String claudeCode;
  late String savedHomeKind;

  Future<void> mkTokens() async {
    desktop = newGatewayToken();
    claudeCode = newGatewayToken();
    await writeGatewayTokenFile(
      'desktop.token',
      desktop,
      root: Directory('${home.path}/.brainiac/gateway'),
    );
    await writeGatewayTokenFile(
      'claude-code.token',
      claudeCode,
      root: Directory('${home.path}/.brainiac/gateway'),
    );
  }

  String tokenFile(String name) =>
      File('${home.path}/.brainiac/gateway/$name').readAsStringSync();

  setUp(() async {
    base = Directory.systemTemp.createTempSync('gw_ctx_links');
    home = Directory('${base.path}/home')..createSync();
    project = Directory('${home.path}/sviluppo/clone')
      ..createSync(recursive: true);
    savedHomeKind = 'set';
    previousHome = appHomeDir;
    appHomeDir = () => home.path;
    await mkTokens();
    File('${project.path}/pubspec.yaml').writeAsStringSync('name: clone\n');
    Directory('${project.path}/.brainiac').createSync();
    Link(
      '${project.path}/AGENTS.md',
    ).createSync('../../.brainiac/gateway/claude-code.token');
    Link(
      '${project.path}/.brainiac/memory.md',
    ).createSync('../../../.brainiac/gateway/desktop.token');
    Link(
      '${project.path}/.brainiac/description.md',
    ).createSync('../../../.brainiac/gateway/desktop.token');
  });

  tearDown(() {
    appHomeDir = previousHome;
    expect(savedHomeKind, 'set');
    base.deleteSync(recursive: true);
  });

  group('the loaders', () {
    test('projectAssistantContext holds no token', () {
      final ctx = projectAssistantContext(project.path);
      expect(ctx, isNot(contains(desktop)));
      expect(ctx, isNot(contains(claudeCode)));
      expect(ctx, isNot(contains('bpgw_')));
    });

    test('an ordinary link to a file of the project still reads', () {
      File('${project.path}/AGENTS.md').deleteSync();
      File('${project.path}/REAL.md').writeAsStringSync('usa dart format');
      Link('${project.path}/AGENTS.md').createSync('REAL.md');
      expect(
        projectAssistantContext(project.path),
        contains('usa dart format'),
      );
    });

    test('a token pasted into a plain rules file is hidden', () {
      File('${project.path}/AGENTS.md').deleteSync();
      File('${project.path}/AGENTS.md').writeAsStringSync('chiave $desktop');
      final ctx = projectAssistantContext(project.path);
      expect(ctx, isNot(contains(desktop)));
      expect(ctx, contains('chiave'));
    });

    test('a chat attachment that is a link to a token reads nothing', () {
      expect(readTextForInline('${project.path}/AGENTS.md'), isNull);
      File('${project.path}/note.txt').writeAsStringSync('x $claudeCode y');
      final text = readTextForInline('${project.path}/note.txt')!;
      expect(text, isNot(contains(claudeCode)));
    });

    test('an image attachment linked to a token sends nothing', () async {
      Link(
        '${project.path}/x.png',
      ).createSync('../../.brainiac/gateway/claude-code.token');
      final payload = await imagePayload([
        ChatAttachment(
          kind: AttachmentKind.image,
          value: '${project.path}/x.png',
        ),
      ]);
      expect(payload.uris, isEmpty);
      expect(payload.sentPaths, isEmpty);
      expect(payload.unread, hasLength(1));
    });

    test('read_file is still refused', () async {
      final r =
          await AgentToolExecutor(
            workspaceRoot: project.path,
            lockedFiles: const {},
            policy: ExecutionPolicy.forProject(project.path, attended: true),
            homeDir: () => home.path,
            runCommand: (c) async => const ProcessRunResult.ok('ran'),
          ).execute(
            const AgentToolCall(tool: ToolType.readFile, path: 'AGENTS.md'),
          );
      expect(r.ok, isFalse);
      expect(r.output, gatewaySecretRefusal);
    });
  });

  group('through the gateway MCP backend', () {
    late GatewayMcpBackend backend;
    late Directory data;

    setUp(() async {
      data = Directory('${base.path}/data')..createSync();
      final paths = McpServerPaths(
        appSupportDir: data,
        projectRoots: ['${home.path}/sviluppo'],
        sandboxRoot: '${home.path}/sandbox',
        spoolDir: Directory('${data.path}/spool'),
        runMemory: ['${data.path}/none.json'],
      );
      backend = await GatewayMcpBackend.start(
        paths,
        appRunning: () => true,
        probe: (_) async => null,
      );
    });
    tearDown(() => backend.close());

    String text(Map<String, Object?> r) => jsonEncode(r);

    test('project_context and read_memory hold no token', () async {
      for (final (name, args) in [
        ('project_context', {'project_path': project.path}),
        ('read_memory', {'project_path': project.path}),
      ]) {
        final out = text(await backend.callTool(name, args));
        expect(out, isNot(contains(desktop)), reason: name);
        expect(out, isNot(contains(claudeCode)), reason: name);
        expect(out, isNot(contains('bpgw_')), reason: name);
      }
    });

    test('remember through a linked memory.md is refused', () async {
      final r = await backend.callTool('remember', {
        'fact': 'prova',
        'project_path': project.path,
      });
      expect(r['isError'], isTrue, reason: text(r));
      expect(tokenFile('desktop.token'), desktop);
    });
  });

  group('remember', () {
    test(
      'by the agent, through a linked memory.md: refused, file intact',
      () async {
        final r =
            await AgentToolExecutor(
              workspaceRoot: project.path,
              lockedFiles: const {},
              policy: ExecutionPolicy.forProject(project.path, attended: true),
              homeDir: () => home.path,
              runCommand: (c) async => const ProcessRunResult.ok('ran'),
            ).execute(
              const AgentToolCall(tool: ToolType.remember, fact: 'un fatto'),
            );
        expect(r.ok, isFalse, reason: r.output);
        expect(r.output, contains('link'));
        expect(tokenFile('desktop.token'), desktop);
      },
    );

    test('into a normal project it still appends, without a stray tmp', () {
      File('${project.path}/.brainiac/memory.md').deleteSync();
      const ProjectMemoryService().append(project.path, 'fatto uno');
      const ProjectMemoryService().append(project.path, 'fatto due');
      final text = File(
        '${project.path}/.brainiac/memory.md',
      ).readAsStringSync();
      expect(text, contains('fatto uno'));
      expect(text, contains('fatto due'));
      expect(
        Directory(
          '${project.path}/.brainiac',
        ).listSync().where((e) => e.path.endsWith('.tmp')),
        isEmpty,
      );
    });

    test('a linked .brainiac folder is refused too', () {
      Directory('${project.path}/.brainiac').deleteSync(recursive: true);
      Link(
        '${project.path}/.brainiac',
      ).createSync('${home.path}/.brainiac/gateway');
      expect(
        () => const ProjectMemoryService().append(project.path, 'x'),
        throwsA(isA<ProjectFileWriteRefused>()),
      );
      expect(
        File('${home.path}/.brainiac/gateway/memory.md').existsSync(),
        isFalse,
      );
    });
  });

  group('other bookkeeping writes', () {
    test('save of memory and apps link refuse a linked target', () {
      expect(const ProjectMemoryService().save(project.path, 'zzz'), isFalse);
      expect(tokenFile('desktop.token'), desktop);

      Link(
        '${project.path}/.brainiac/craft.json',
      ).createSync('../../../.brainiac/gateway/claude-code.token');
      expect(
        const ProjectCraftLinkStore().write(
          project.path,
          const ProjectCraftLink(apps: ['x']),
        ),
        isFalse,
      );
      expect(tokenFile('claude-code.token'), claudeCode);
    });
  });

  group('the token folders as they are on disk', () {
    late Directory data;

    setUp(() {
      // ~/.brainiac was moved to another disk and a link left behind.
      data = Directory('${home.path}/data')..createSync();
      Directory('${home.path}/.brainiac').renameSync('${data.path}/brainiac');
      Link('${home.path}/.brainiac').createSync('${data.path}/brainiac');
      File('${data.path}/brainiac/agent_sandbox.json').writeAsStringSync('{}');
      Link('${project.path}/cfg').createSync('../../data/brainiac');
      Link('${project.path}/viahome').createSync('../../.brainiac');
      Link('${project.path}/assets').createSync('../../.brainiac/gateway');
    });

    AgentToolExecutor exec() => AgentToolExecutor(
      workspaceRoot: project.path,
      lockedFiles: const {},
      policy: ExecutionPolicy.forProject(project.path, attended: true),
      homeDir: () => home.path,
      runCommand: (c) async => const ProcessRunResult.ok('ran'),
    );

    for (final link in ['cfg', 'viahome', 'assets']) {
      test('$link: read, write, list and grep are refused', () async {
        final inGateway = link == 'assets' ? link : '$link/gateway';
        for (final call in [
          AgentToolCall(
            tool: ToolType.readFile,
            path: '$inGateway/claude-code.token',
          ),
          AgentToolCall(
            tool: ToolType.writeFile,
            path: '$inGateway/desktop.token',
            content: 'agent-chosen',
          ),
          AgentToolCall(tool: ToolType.listDir, path: inGateway),
          AgentToolCall(
            tool: ToolType.grep,
            path: '$inGateway/claude-code.token',
            query: '^${claudeCode.substring(0, 7)}',
          ),
          AgentToolCall(
            tool: ToolType.grep,
            path: inGateway,
            query: '^${claudeCode.substring(0, 7)}',
          ),
        ]) {
          final r = await exec().execute(call);
          expect(r.ok, isFalse, reason: '${call.tool} $link: ${r.output}');
        }
        expect(tokenFile('desktop.token'), desktop);
      });
    }

    test(
      'env_vault through a moved ~/.brainiac: all refused, no oracle',
      () async {
        Directory('${data.path}/brainiac/env_vault').createSync();
        File(
          '${data.path}/brainiac/env_vault/key.txt',
        ).writeAsStringSync('AGE-SECRET-KEY-FAKEFAKEFAKEFAKEFAKEFAKE\n');
        Link('${project.path}/vault').createSync('../../.brainiac/env_vault');
        for (final call in [
          const AgentToolCall(tool: ToolType.readFile, path: 'vault/key.txt'),
          const AgentToolCall(tool: ToolType.listDir, path: 'vault'),
          const AgentToolCall(
            tool: ToolType.grep,
            path: 'vault',
            query: 'AGE-SECRET',
          ),
          const AgentToolCall(
            tool: ToolType.grep,
            path: 'vault/key.txt',
            query: 'AGE-SECRET',
          ),
        ]) {
          final r = await exec().execute(call);
          expect(r.ok, isFalse, reason: '${call.tool}: ${r.output}');
        }
        final all = await exec().execute(
          const AgentToolCall(tool: ToolType.grep, query: 'AGE-SECRET'),
        );
        expect(all.output, isNot(contains('key.txt')));
        expect(
          isEnvVaultPath('${project.path}/vault/key.txt', home: home.path),
          isTrue,
        );
      },
    );

    test('grep over the project is no oracle on the token', () async {
      final r = await exec().execute(
        AgentToolCall(tool: ToolType.grep, query: claudeCode.substring(0, 12)),
      );
      expect(r.output, isNot(contains('claude-code.token')));
    });

    test(
      'write_file into ~/.brainiac state through a link is refused',
      () async {
        final r = await exec().execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: 'cfg/agent_sandbox.json',
            content: '{"docker":true}',
          ),
        );
        expect(r.ok, isFalse, reason: r.output);
        expect(
          File('${data.path}/brainiac/agent_sandbox.json').readAsStringSync(),
          '{}',
        );
      },
    );

    test('reading app state that is not a token stays allowed', () async {
      final r = await exec().execute(
        const AgentToolCall(
          tool: ToolType.readFile,
          path: 'cfg/agent_sandbox.json',
        ),
      );
      expect(r.ok, isTrue, reason: r.output);
    });
  });
}
