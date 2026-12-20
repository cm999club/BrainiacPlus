import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/chat_composition.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/attachment_payload.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_agents_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_description_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_memory_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_rules_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_skills_service.dart';
import 'package:brainiac_plus/features/craft_apps/project_craft_link.dart';
import 'package:flutter_test/flutter_test.dart';

/// Third review round, links-1/3/4/6 and regress-3: the secret folders are
/// matched on the physical path, the app's own readers stay out of
/// `~/.brainiac`, and a refused write leaves no folder behind.
void main() {
  late String? Function() previousHome;
  late Directory base;
  late Directory home;
  late Directory project;

  // A secret with no recognizable shape: only the reader refusal can hide it.
  const plain = 'sesame-open-tuesday';
  const bech = 'QPZRY9X8GF2TVDW0S3JN54KHCE6MUA7L';
  final ageKey = 'AGE-SECRET-KEY-1${(bech * 2).substring(0, 58)}';

  setUp(() {
    base = Directory.systemTemp.createTempSync('secret_phys');
    home = Directory('${base.path}/home')..createSync();
    project = Directory('${home.path}/sviluppo/clone')
      ..createSync(recursive: true);
    previousHome = appHomeDir;
    appHomeDir = () => home.path;
    File('${project.path}/pubspec.yaml').writeAsStringSync('name: clone\n');
    Directory('${home.path}/.brainiac/social').createSync(recursive: true);
    File('${home.path}/.brainiac/social/ig_token').writeAsStringSync(plain);
    Directory('${home.path}/.brainiac/env_vault').createSync(recursive: true);
    File(
      '${home.path}/.brainiac/env_vault/brainiac-env-key.txt',
    ).writeAsStringSync(
      '# created: 2026-11-24T00:00:00Z\n'
      '# public key: age1qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq\n'
      '$ageKey\n',
    );
    Directory('${home.path}/.brainiac/device_link').createSync();
    File('${home.path}/.brainiac/device_link/key.pem').writeAsStringSync(
      '-----BEGIN PRIVATE KEY-----\n$plain\n-----END PRIVATE KEY-----\n',
    );
  });

  tearDown(() {
    appHomeDir = previousHome;
    base.deleteSync(recursive: true);
  });

  AgentToolExecutor exec(String root) => AgentToolExecutor(
    workspaceRoot: root,
    lockedFiles: const {},
    policy: ExecutionPolicy.forProject(root, attended: true),
    homeDir: () => home.path,
    runCommand: (c) async => const ProcessRunResult.ok('ran'),
  );

  Future<String> grep(String root, String? path, String query) async {
    final r = await exec(
      root,
    ).execute(AgentToolCall(tool: ToolType.grep, path: path, query: query));
    return r.output;
  }

  void moveBrainiac() {
    final data = Directory('${home.path}/data')..createSync();
    Directory('${home.path}/.brainiac').renameSync('${data.path}/brainiac');
    Link('${home.path}/.brainiac').createSync('${data.path}/brainiac');
  }

  group(
    'links-1: grep never reaches the age key through a moved ~/.brainiac',
    () {
      Future<void> expectNoOracle(String root, String? path) async {
        // Two different prefixes of the key answer the same: no oracle.
        final right = await grep(
          root,
          path,
          '^AGE-SECRET-KEY-1${ageKey.substring(16, 20)}',
        );
        final wrong = await grep(root, path, '^AGE-SECRET-KEY-1ZZZZ');
        expect(right, startsWith('No matches'));
        expect(wrong, startsWith('No matches'));
        expect(await grep(root, path, 'public key'), isNot(contains('age1')));
        expect(await grep(root, path, 'public key'), startsWith('No matches'));
      }

      test('through a link to the moved folder', () async {
        moveBrainiac();
        Link('${project.path}/cfg').createSync('../../data/brainiac');
        await expectNoOracle(project.path, 'cfg');
      });

      test('through a link to the home folder', () async {
        moveBrainiac();
        Link('${project.path}/viahome').createSync('../../.brainiac');
        await expectNoOracle(project.path, 'viahome');
      });

      test('with the home itself open as the project', () async {
        moveBrainiac();
        await expectNoOracle(home.path, null);
      });

      test('the default layout gives the same answer', () async {
        Link('${project.path}/viahome').createSync('../../.brainiac');
        await expectNoOracle(project.path, 'viahome');
      });

      test('isEnvVaultPath on a physical path, resolveLinks false', () {
        moveBrainiac();
        expect(
          isEnvVaultPath(
            '${home.path}/data/brainiac/env_vault/brainiac-env-key.txt',
            resolveLinks: false,
            home: home.path,
          ),
          isTrue,
        );
      });
    },
  );

  group('the device-link key is a secret folder for the agent tools', () {
    test('grep through a link in the default layout finds nothing', () async {
      Link('${project.path}/viahome').createSync('../../.brainiac');
      expect(
        await grep(project.path, 'viahome', r'^sesame-open'),
        startsWith('No matches'),
      );
    });

    test('grep through a link to a moved ~/.brainiac finds nothing', () async {
      moveBrainiac();
      Link('${project.path}/cfg').createSync('../../data/brainiac');
      expect(
        await grep(project.path, 'cfg', r'^sesame-open'),
        startsWith('No matches'),
      );
      expect(
        await grep(home.path, null, r'^sesame-open'),
        startsWith('No matches'),
      );
    });

    test('read_file and list_dir of the folder are refused', () async {
      Link('${project.path}/dl').createSync('../../.brainiac/device_link');
      for (final c in const [
        AgentToolCall(tool: ToolType.readFile, path: 'dl/key.pem'),
        AgentToolCall(tool: ToolType.listDir, path: 'dl'),
        AgentToolCall(tool: ToolType.grep, path: 'dl', query: 'sesame'),
      ]) {
        final r = await exec(project.path).execute(c);
        expect(r.ok, isFalse, reason: c.tool.name);
        expect(r.output, deviceLinkRefusal, reason: c.tool.name);
      }
    });
  });

  group('a refused read never becomes a write', () {
    test('memory append with the home open as the project', () {
      final memory = File('${home.path}/.brainiac/memory.md')
        ..writeAsStringSync('- [2026-01-01] old fact\n');
      expect(
        () => const ProjectMemoryService().append(home.path, 'new fact'),
        throwsA(isA<ProjectFileWriteRefused>()),
      );
      expect(memory.readAsStringSync(), '- [2026-01-01] old fact\n');
    });

    test('craft write with the home open as the project', () {
      final craft = File('${home.path}/.brainiac/craft.json')
        ..writeAsStringSync('{"schema":1,"apps":["photocraft"]}\n');
      final ok = const ProjectCraftLinkStore().write(
        home.path,
        const ProjectCraftLink(apps: ['other']),
      );
      expect(ok, isFalse);
      expect(craft.readAsStringSync(), contains('photocraft'));
    });
  });

  group('links-3: the readers stay out of ~/.brainiac', () {
    test('AGENTS.md linked to the device-link key reads nothing', () {
      Link(
        '${project.path}/AGENTS.md',
      ).createSync('../../.brainiac/device_link/key.pem');
      expect(readProjectFileText('${project.path}/AGENTS.md'), isNull);
      expect(readTextForInline('${project.path}/AGENTS.md'), isNull);
      expect(
        const ProjectRulesService().resolve(project.path).content,
        isNot(contains(plain)),
      );
    });

    test('an image attachment linked to it sends nothing', () async {
      Link(
        '${project.path}/x.png',
      ).createSync('../../.brainiac/device_link/key.pem');
      final payload = await imagePayload([
        ChatAttachment(
          kind: AttachmentKind.image,
          value: '${project.path}/x.png',
        ),
      ]);
      expect(payload.uris, isEmpty);
      expect(payload.unread, hasLength(1));
    });

    test('a moved ~/.brainiac is refused by its physical path', () {
      moveBrainiac();
      expect(
        readProjectFileText('${home.path}/data/brainiac/device_link/key.pem'),
        isNull,
      );
      expect(
        readProjectFileText('${home.path}/.brainiac/social/ig_token'),
        isNull,
      );
    });

    test('an ordinary project file still reads', () {
      File('${project.path}/AGENTS.md').writeAsStringSync('usa dart format');
      expect(
        readProjectFileText('${project.path}/AGENTS.md'),
        'usa dart format',
      );
    });
  });

  group('links-4: each loader refuses a link into a token folder', () {
    setUp(() {
      Directory('${project.path}/.brainiac/skills').createSync(recursive: true);
    });

    // Each loader parses its file, so each secret is the shape that loader
    // would accept; none has the shape of a token.
    void link(String rel, [String content = plain]) {
      final name = 'secret_${rel.replaceAll(RegExp(r'[^a-z]'), '_')}';
      File('${home.path}/.brainiac/social/$name').writeAsStringSync(content);
      Link(
        '${project.path}/$rel',
      ).createSync('${home.path}/.brainiac/social/$name');
    }

    test('rules', () {
      link('AGENTS.md');
      link('.brainiac/rules.md');
      final r = const ProjectRulesService().resolve(project.path);
      expect(r.content, isNot(contains(plain)));
      expect(r.filePath, isNull);
    });

    test('description', () {
      link('.brainiac/description.md');
      expect(
        const ProjectDescriptionService().resolve(project.path).text,
        isNot(contains(plain)),
      );
    });

    test('memory', () {
      link('.brainiac/memory.md');
      expect(const ProjectMemoryService().read(project.path), isEmpty);
    });

    test('plan', () {
      link('.brainiac/plan.md', '- [ ] $plain\n');
      expect(const ProjectPlanService().load(project.path), isNull);
      // The same file, as an ordinary one, does load.
      File('${project.path}/.brainiac/plan.md').deleteSync();
      File('${project.path}/.brainiac/plan.md').writeAsStringSync('- [ ] x\n');
      expect(const ProjectPlanService().load(project.path), isNotNull);
    });

    test('skills', () {
      link('.brainiac/skills/leak.md');
      final skills = const ProjectSkillsService();
      expect(skills.list(project.path), isEmpty);
      expect(skills.readSkill(project.path, 'leak'), isNull);
    });

    test('craft', () {
      link('.brainiac/craft.json', '{"schema":1,"apps":["photocraft"]}');
      expect(
        const ProjectCraftLinkStore().read(project.path),
        ProjectCraftLink.empty,
      );
    });
  });

  group('links-6: a refused write leaves no folder in the token folder', () {
    List<String> gatewayListing() => Directory(
      '${home.path}/.brainiac/gateway',
    ).listSync().map((e) => e.path.split('/').last).toList()..sort();

    setUp(() {
      Directory('${home.path}/.brainiac/gateway').createSync(recursive: true);
      Link(
        '${project.path}/.brainiac',
      ).createSync('${home.path}/.brainiac/gateway');
    });

    test('a proposal', () {
      final ok = const ProjectProposalsService().save(
        project.path,
        ContextProposal(
          id: 'p1',
          field: ContextField.rules,
          origin: ProposalOrigin.agent,
          createdAt: DateTime(2026, 11, 24),
          baseContent: '',
          content: 'x',
          rationale: 'y',
          sourceIds: const [],
        ),
      );
      expect(ok, isFalse);
      expect(gatewayListing(), isEmpty);
    });

    test('a subagent', () {
      final r = const ProjectAgentsService().save(
        project.path,
        const ProjectAgent(id: 'ana', name: 'ana'),
      );
      expect(r, AgentSaveOutcome.writeFailed);
      expect(gatewayListing(), isEmpty);
    });

    test('a skill', () {
      final r = const ProjectSkillsService().save(project.path, 'leak', 'x');
      expect(r, isNot(SkillSaveOutcome.saved));
      expect(gatewayListing(), isEmpty);
    });
  });

  group('regress-3: grep prints paths read_file opens', () {
    late Directory plainProject;

    setUp(() {
      plainProject = Directory('${base.path}/work/proj')
        ..createSync(recursive: true);
      File('${plainProject.path}/lib/sub/util.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('int needle() => 1;\n');
    });

    for (final (label, path) in <(String, String?)>[
      ('null', null),
      ('empty', ''),
      ('dot', '.'),
      ('dot slash', './'),
      ('lib slash', 'lib/'),
      ('lib', 'lib'),
      ('absolute root slash', 'ABS/'),
      ('absolute root', 'ABS'),
    ]) {
      test(label, () async {
        final p = path?.replaceFirst('ABS', '${base.path}/work/proj');
        final out = await grep(plainProject.path, p, 'needle');
        final hit = out.split(':').first;
        expect(hit, 'lib/sub/util.dart', reason: out);
        final read = await exec(
          plainProject.path,
        ).execute(AgentToolCall(tool: ToolType.readFile, path: hit));
        expect(read.ok, isTrue, reason: read.output);
      });
    }

    test('a workspace root with a trailing slash still maps a link', () async {
      File('${base.path}/work/other/x.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('int needle() => 2;\n');
      Link('${plainProject.path}/alias').createSync('../other');
      final out = await grep('${plainProject.path}/', 'alias', 'needle');
      expect(out, startsWith('alias/x.dart:1: '));
      final read = await exec('${plainProject.path}/').execute(
        const AgentToolCall(tool: ToolType.readFile, path: 'alias/x.dart'),
      );
      expect(read.ok, isTrue, reason: read.output);
    });
  });
}
