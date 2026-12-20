import 'dart:io';

import 'package:brainiac_plus/core/model_params/model_profile.dart'
    show ModelUse;
import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:brainiac_plus/core/model_params/model_params.dart';
import 'package:brainiac_plus/core/services/ollama_service.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/run_touches.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_graph_access.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/context_audience.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_context.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_description_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_memory_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_rules_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_skills_service.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory project;
  setUp(() => project = Directory.systemTemp.createTempSync('proj_ctx'));
  tearDown(() => project.deleteSync(recursive: true));

  test('all three blocks, in order rules -> memory -> skills', () {
    const ProjectRulesService().save(project.path, 'usa Riverpod');
    const ProjectMemoryService().save(project.path, 'il DB è sqlite');
    const ProjectSkillsService().save(project.path, 'deploy', 'flyctl deploy');

    final ctx = projectAssistantContext(project.path);
    final rulesAt = ctx.indexOf('PROJECT RULES');
    final memoryAt = ctx.indexOf('PROJECT MEMORY');
    final skillsAt = ctx.indexOf('PROJECT SKILLS');
    expect(rulesAt, greaterThanOrEqualTo(0));
    expect(memoryAt, greaterThan(rulesAt));
    expect(skillsAt, greaterThan(memoryAt));
    expect(ctx, contains('usa Riverpod'));
    expect(ctx, contains('il DB è sqlite'));
    expect(ctx, contains('- deploy: flyctl deploy'));
  });

  test('the description is the first block, the rules follow', () {
    const ProjectDescriptionService().save(
      project.path,
      'Gestionale per palestre',
    );
    const ProjectRulesService().save(project.path, 'usa Riverpod');

    final ctx = projectAssistantContext(project.path);
    expect(ctx, startsWith('PROJECT DESCRIPTION: Gestionale per palestre'));
    expect(
      ctx.indexOf('PROJECT RULES'),
      greaterThan(ctx.indexOf('PROJECT DESCRIPTION')),
    );
  });

  group('the project identity', () {
    const identityService = ProjectIdentityService();

    ProjectIdentity identity({Map<String, String> applied = const {}}) =>
        ProjectIdentity.defaults(
          name: 'Palestra Pro',
          primary: BrandColor('#6366F1'),
        ).copyWith(tagline: 'Iscritti, abbonamenti', applied: applied);

    test('comes right after the description and before the rules', () {
      const ProjectDescriptionService().save(
        project.path,
        'Gestionale per palestre',
      );
      identityService.save(project.path, identity());
      const ProjectRulesService().save(project.path, 'usa Riverpod');
      const ProjectMemoryService().save(project.path, 'il DB è sqlite');

      final ctx = projectAssistantContext(project.path);
      final order = [
        'PROJECT DESCRIPTION',
        'PROJECT IDENTITY',
        'PROJECT RULES',
        'PROJECT MEMORY',
      ].map(ctx.indexOf).toList();
      expect(order, everyElement(greaterThanOrEqualTo(0)));
      expect(order, orderedEquals([...order]..sort()));
      expect(ctx, contains('name "Palestra Pro" — "Iscritti, abbonamenti".'));
      expect(
        ctx,
        contains('\n\nPROJECT IDENTITY (user-owned; propose changes with '),
        reason: 'a block of its own, set apart like the others',
      );
      expect(ctx, contains('\n\nPROJECT RULES'));
    });

    test('is the first block when there is no description', () {
      identityService.save(project.path, identity());
      const ProjectRulesService().save(project.path, 'usa Riverpod');
      expect(
        projectAssistantContext(project.path),
        startsWith('PROJECT IDENTITY (user-owned; '),
      );
    });

    test('is exactly the service\'s block, which is capped', () {
      identityService.save(project.path, identity());
      final block = identityService.identityBlock(project.path);
      expect(block, isNotEmpty);
      expect(block.length, lessThanOrEqualTo(600));
      expect(projectAssistantContext(project.path), block);
    });

    test('is the pure store\'s block: the one the MCP server composes too', () {
      identityService.save(project.path, identity());
      expect(
        const ProjectIdentityStore().identityBlock(project.path),
        identityService.identityBlock(project.path),
      );
      expect(
        projectAssistantContext(project.path),
        const ProjectIdentityStore().identityBlock(project.path),
      );
    });

    test('is composed for its reader: the app\'s chat and agent are told to '
        'use propose_update; an MCP client, which has no such tool, to ask '
        'the user; nothing else differs', () {
      const ProjectDescriptionService().save(
        project.path,
        'Gestionale per palestre',
      );
      identityService.save(project.path, identity());
      const ProjectRulesService().save(project.path, 'usa Riverpod');
      const appHeader =
          'PROJECT IDENTITY (user-owned; propose changes with propose_update '
          'field=identity, never write .brainiac/identity*): ';
      const mcpHeader =
          'PROJECT IDENTITY (user-owned; ask the user to edit it in '
          'BrainiacPlus › Identità, never write .brainiac/identity*): ';

      final app = projectAssistantContext(project.path);
      final mcp = projectAssistantContext(
        project.path,
        audience: ContextAudience.mcpClient,
      );

      expect(app, contains(appHeader));
      expect(
        projectAssistantContext(project.path, audience: ContextAudience.app),
        app,
        reason: 'the app is the default reader',
      );
      expect(mcp, contains(mcpHeader));
      expect(mcp, isNot(contains('propose_update')));
      expect(mcp, app.replaceFirst(appHeader, mcpHeader));
      expect(
        mcp,
        contains(
          const ProjectIdentityStore().identityBlock(
            project.path,
            audience: ContextAudience.mcpClient,
          ),
        ),
      );
    });

    test('is absent without identity.json: nothing else changes', () {
      const ProjectDescriptionService().save(project.path, 'Una palestra');
      const ProjectRulesService().save(project.path, 'usa Riverpod');
      final ctx = projectAssistantContext(project.path);
      expect(ctx, isNot(contains('PROJECT IDENTITY')));
      expect(
        ctx,
        'PROJECT DESCRIPTION: Una palestra\n\n'
        '${const ProjectRulesService().projectRulesBlock(project.path)}',
      );
    });

    test('a corrupt identity.json is absent, with no crash and nothing '
        'else lost', () {
      File('${project.path}/.brainiac/identity.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{ not json');
      const ProjectRulesService().save(project.path, 'usa Riverpod');
      final ctx = projectAssistantContext(project.path);
      expect(ctx, isNot(contains('PROJECT IDENTITY')));
      expect(ctx, contains('usa Riverpod'));

      File(
        '${project.path}/.brainiac/identity.json',
      ).writeAsStringSync('{"schema": 2, "name": "x"}');
      expect(
        projectAssistantContext(project.path),
        isNot(contains('PROJECT IDENTITY')),
      );
    });

    test('names the tokens file only once the ledger holds its generator '
        '(and the file is there)', () {
      File('${project.path}/lib/brand/brand_tokens.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('// tokens');
      identityService.save(project.path, identity());
      expect(projectAssistantContext(project.path), isNot(contains('Tokens:')));

      identityService.save(
        project.path,
        identity(applied: const {'flutter.icons': 'c01d77e4'}),
      );
      expect(
        projectAssistantContext(project.path),
        isNot(contains('Tokens:')),
        reason: 'icons are not a tokens file',
      );

      identityService.save(
        project.path,
        identity(applied: const {'flutter.theme': '9f3a1c20'}),
      );
      expect(
        projectAssistantContext(project.path),
        contains(
          'Tokens: lib/brand/brand_tokens.dart — use BrandTokens.*, '
          'never hard-code colours.',
        ),
      );
    });

    test('a project run puts it in the system prompt, between the '
        'description and the rules', () async {
      const ProjectDescriptionService().save(project.path, 'Un gioco 2D');
      identityService.save(project.path, identity());
      const ProjectRulesService().save(project.path, 'usa Riverpod');

      final llm = _SystemRecorder();
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: llm,
        projectPath: project.path,
        planMode: false,
        attended: true,
      );
      await runner.run('ciao');

      final system = llm.systems.single;
      final order = [
        'PROJECT DESCRIPTION',
        'PROJECT IDENTITY',
        'PROJECT RULES',
      ].map(system.indexOf).toList();
      expect(order, everyElement(greaterThanOrEqualTo(0)));
      expect(order, orderedEquals([...order]..sort()));
    });

    test('an identity saved after the runner was built reaches its next '
        'run', () async {
      final llm = _SystemRecorder();
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: llm,
        projectPath: project.path,
        planMode: false,
        attended: true,
      );
      await runner.run('ciao');
      expect(llm.systems.single, isNot(contains('PROJECT IDENTITY')));

      // The user accepts a proposal for the identity under a live runner.
      identityService.save(project.path, identity());
      await runner.run('di nuovo');
      expect(llm.systems.last, contains('name "Palestra Pro"'));
    });
  });

  test('a manifest description reaches the context without being saved', () {
    File(
      '${project.path}/pubspec.yaml',
    ).writeAsStringSync('name: gym\ndescription: Gestionale per palestre\n');

    expect(
      projectAssistantContext(project.path),
      startsWith('PROJECT DESCRIPTION: Gestionale per palestre'),
    );
  });

  test(
    'only what exists — no empty headers, empty string for a bare project',
    () {
      expect(projectAssistantContext(project.path), '');

      const ProjectMemoryService().save(project.path, 'solo memoria');
      final ctx = projectAssistantContext(project.path);
      expect(ctx, contains('PROJECT MEMORY'));
      expect(ctx, isNot(contains('PROJECT RULES')));
      expect(ctx, isNot(contains('PROJECT SKILLS')));
    },
  );

  // F7 spec §4.1, commit 7: the agent's context in a project is split in
  // the authored part and the list of files, and the map takes the list's
  // place only with its switch.
  group('the agent\'s project context', () {
    void seed() {
      File('${project.path}/lib/main.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync("import 'game.dart';\nvoid main() {}\n");
      File('${project.path}/lib/game.dart').writeAsStringSync('class G {}\n');
      const ProjectRulesService().save(project.path, 'usa Riverpod');
      const ProjectMemoryService().save(project.path, 'il DB è sqlite');
    }

    test('with the switches as shipped it is today\'s, byte for byte, and '
        'nothing reads the project\'s scan', () async {
      seed();
      final llm = _SystemRecorder();
      final access = _NeverRead();
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: llm,
        projectPath: project.path,
        planMode: false,
        attended: true,
        codeGraph: access,
      );
      await runner.run('ciao');

      final system = llm.systems.single;
      expect(
        system,
        endsWith(
          'PROJECT CONTEXT:\n${_todaysContext(runner.executor.workspaceRoot)}',
        ),
      );
      expect(system, contains('\n- lib/main.dart\n'));
      expect(system, isNot(contains('CODE MAP')));
      expect(access.reads, 0);
    });

    test('rules accepted after the runner was built reach its next run, and '
        'the file list and header stay as they were', () async {
      seed();
      final llm = _SystemRecorder();
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: llm,
        projectPath: project.path,
        planMode: false,
        attended: true,
      );
      await runner.run('ciao');
      expect(llm.systems.single, contains('usa Riverpod'));

      // The user accepts a proposal: the rules change under a live runner.
      const ProjectRulesService().save(project.path, 'usa Bloc, mai setState');
      await runner.run('di nuovo');

      final second = llm.systems.last;
      expect(second, contains('usa Bloc, mai setState'));
      expect(second, isNot(contains('usa Riverpod')));
      expect(
        second,
        endsWith(
          'PROJECT CONTEXT:\n${_todaysContext(runner.executor.workspaceRoot)}',
        ),
        reason: 'what a fresh runner would say now',
      );
    });

    test('a sandbox runner has no project context to refresh', () async {
      final llm = _SystemRecorder();
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: llm,
        projectPath: null,
        planMode: false,
        attended: true,
      );
      await runner.run('ciao');
      await runner.run('ancora');
      expect(llm.systems, hasLength(2));
      expect(llm.systems.last, isNot(contains('PROJECT CONTEXT')));
    });

    test('a runner built without the scan has today\'s context too, even '
        'with the map\'s switch on', () async {
      seed();
      final llm = _SystemRecorder();
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: llm,
        projectPath: project.path,
        planMode: false,
        attended: true,
        features: const CodeMapFeatures(brief: true, tool: true),
      );
      await runner.run('ciao');
      expect(
        llm.systems.single,
        endsWith(
          'PROJECT CONTEXT:\n${_todaysContext(runner.executor.workspaceRoot)}',
        ),
      );
      expect(runner.executor.codeMap, isNull);
    });

    test('with the map: description → rules → memory → skills → plan → '
        'stack → the project → CODE MAP, and no list of files', () async {
      seed();
      const ProjectDescriptionService().save(project.path, 'Un gioco 2D');
      const ProjectSkillsService().save(project.path, 'deploy', 'flyctl');
      const ProjectPlanService().save(
        project.path,
        const PlanChecklist(goal: 'il gioco', steps: [PlanStep('livelli')]),
      );
      // A static site's marker: the stack block has something to say.
      File('${project.path}/index.html').writeAsStringSync('<html></html>');
      expect(projectStackBlock(project.path), isNotEmpty);

      final llm = _SystemRecorder();
      final runner = buildAgenticRunner(
        use: ModelUse.agentStep,
        ollama: llm,
        projectPath: project.path,
        planMode: false,
        attended: true,
        features: const CodeMapFeatures(brief: true),
        codeGraph: ScannerCodeGraphAccess(
          scan: const SourceGraphScanner(inIsolate: false).scan,
        ),
      );
      await runner.run('ciao');

      final system = llm.systems.single;
      final order = [
        'PROJECT DESCRIPTION',
        'PROJECT RULES',
        'PROJECT MEMORY',
        'PROJECT SKILLS',
        'PIANO DEL PROGETTO',
        'PROJECT STACK',
        'Project: ',
        'Toolchain: ',
        'CODE MAP',
      ].map(system.indexOf).toList();
      expect(order, everyElement(greaterThanOrEqualTo(0)));
      expect(order, orderedEquals([...order]..sort()));
      expect(system, contains('lib/main.dart → lib/game.dart'));
      expect(system, isNot(contains('\n- lib/main.dart\n')));
      expect(system, isNot(contains('(code map not ready at start)')));
    });
  });
}

/// The model: records the system prompt, answers in prose (the run ends).
class _SystemRecorder extends OllamaService {
  final systems = <String>[];

  @override
  Future<bool> isAnyBackendAvailable() async => true;

  @override
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    systems.add(messages.first.content);
    return 'Ciao.';
  }
}

/// A scan nobody should ask for.
class _NeverRead implements CodeGraphAccess {
  var reads = 0;

  @override
  Future<SourceGraph> read(String root, {DateTime? changedAfter}) {
    reads++;
    throw StateError('the map was asked with its switch off');
  }

  @override
  Iterable<RunTouch> runsWithin(String root) => const [];

  @override
  void Function() hold(String root) => () {};
}

// ---------------------------------------------------------------------------
// The context before F7 (ai_chat_controller.dart at 9b51dd0), kept here as
// the reference the shipped switches must give back byte for byte.

String _todaysContext(String path) {
  final authored = projectAssistantContext(path);
  final brief = _todaysBrief(path);
  return authored.isEmpty ? brief : '$authored\n\n$brief';
}

String _todaysBrief(String path) {
  final name = path.split('/').where((s) => s.isNotEmpty).last;
  final kind = detectProjectKind(path);
  final buf = StringBuffer(
    'Project: $name\nLocation: $path\nToolchain: ${kind.label}\n',
  );
  const sourceExts = {
    '.dart',
    '.py',
    '.js',
    '.ts',
    '.mjs',
    '.java',
    '.kt',
    '.c',
    '.h',
    '.cc',
    '.cpp',
    '.hpp',
    '.asm',
    '.s',
    '.go',
    '.rs',
  };
  final roots = [
    Directory('$path/lib'),
    Directory('$path/src'),
    Directory(path),
  ];
  final listed = <String>{};
  for (final root in roots) {
    if (!root.existsSync() || listed.length >= 60) continue;
    try {
      final recurse = root.path != path;
      for (final f
          in root
              .listSync(recursive: recurse, followLinks: false)
              .whereType<File>()) {
        if (!sourceExts.any(f.path.endsWith)) continue;
        final rel = f.path.substring(path.length + 1);
        if (listed.add(rel)) {
          if (listed.length > 60) break;
          buf.writeln('- $rel');
        }
      }
    } catch (_) {}
  }
  return buf.toString();
}
