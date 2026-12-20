import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/ollama_service.dart'
    show NativeToolCall;
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/execution_policy.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field_store.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_executor.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agent_tool_schemas.dart';
import 'package:brainiac_plus/features/ai_assistant/services/agentic_runner.dart';
import 'package:brainiac_plus/features/ai_assistant/services/background_agent_queue.dart';
import 'package:brainiac_plus/features/ai_assistant/services/code_map_features.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_identity_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_plan_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/tool_call_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('first-class tool: enum, name, schema; done stays last', () {
    expect(
      AgentToolCall.typeFromName('propose_update'),
      ToolType.proposeUpdate,
    );
    expect(AgentToolSchemas.names, contains('propose_update'));
    expect(AgentToolSchemas.names.last, 'done');
  });

  test('the schema asks for field, reason and the complete content', () {
    final tool = AgentToolSchemas.all.firstWhere(
      (t) => (t['function'] as Map)['name'] == 'propose_update',
    );
    final params = (tool['function'] as Map)['parameters'] as Map;
    expect(
      (params['properties'] as Map).keys,
      containsAll(['field', 'name', 'reason', 'sources', 'content']),
    );
    expect(params['required'], ['field', 'reason', 'content']);
  });

  test('the schema tells the model the identity is a whole JSON object', () {
    final tool = AgentToolSchemas.all.firstWhere(
      (t) => (t['function'] as Map)['name'] == 'propose_update',
    );
    final function = tool['function'] as Map;
    final props = (function['parameters'] as Map)['properties'] as Map;
    final field = props['field']['description'] as String;
    expect(field, contains('identity'));
    for (final f in ContextField.values) {
      expect(field, contains(f.wire), reason: 'every field is listed');
    }
    expect(function['description'], contains('identity'));
    expect(
      props['content']['description'],
      contains('identity.json'),
      reason: 'the content of an identity is the complete identity.json',
    );
  });

  test('the schema does not offer the logo: the user picks it in the '
      'Identità panel', () {
    final tool = AgentToolSchemas.all.firstWhere(
      (t) => (t['function'] as Map)['name'] == 'propose_update',
    );
    final function = tool['function'] as Map;
    final props = (function['parameters'] as Map)['properties'] as Map;
    expect(function['description'], isNot(contains('logo')));
    expect(function['description'], contains('identity (name, tagline, '));
    for (final p in props.values) {
      expect((p as Map)['description'], isNot(contains('logo')));
    }
  });

  test('bookkeeping, a changing tool, and it stays out of the QA gate', () {
    expect(capabilityOf(ToolType.proposeUpdate), CapabilityClass.bookkeeping);
    expect(isChangingTool(ToolType.proposeUpdate), isTrue);
  });

  group('the sandbox has no project to review a proposal', () {
    test('the schemas leave it out, code_map switch on or off', () {
      for (final tool in [false, true]) {
        final features = CodeMapFeatures(brief: tool, tool: tool);
        final sandbox = AgentToolSchemas.forRun(features, sandbox: true);
        final names = [
          for (final t in sandbox) (t['function'] as Map)['name'] as String,
        ];
        expect(names, isNot(contains('propose_update')));
        expect(names, contains('remember'));
        expect(names.last, 'done');
        final project = AgentToolSchemas.forRun(features, sandbox: false);
        expect([
          for (final t in project) (t['function'] as Map)['name'],
        ], contains('propose_update'));
      }
    });

    Future<String> systemPrompt({String? projectContext}) async {
      String? system;
      final runner = AgenticRunner(
        chat: (turns, {signal}) async {
          system = turns.first.content;
          return const AgentChatReply('ok');
        },
        executor: AgentToolExecutor(
          workspaceRoot: Directory.systemTemp.path,
          runCommand: (_) async => ProcessRunResult.ok(''),
        ),
        projectContext: projectContext,
      );
      await runner.run('task');
      return system!;
    }

    test('a project run is told how to propose, and not to write', () async {
      final prompt = await systemPrompt(projectContext: 'Project: rete7\n');
      expect(prompt, contains('{"tool": "propose_update"'));
      expect(prompt, contains('propose it with `propose_update`'));
      expect(prompt, contains('Never write those files directly.'));
    });

    test('and told the identity is one of the things it proposes', () async {
      final prompt = await systemPrompt(projectContext: 'Project: rete7\n');
      expect(prompt, contains('description, plan, identity or a skill'));
    });

    test('a sandbox run is not told about it at all', () async {
      expect(await systemPrompt(), isNot(contains('propose_update')));
      expect(AgenticRunner.systemPrompt, isNot(contains('propose_update')));
    });
  });

  group('parser', () {
    test('native args map to fields, a sources list is joined', () {
      final calls = ToolCallParser().parseNative([
        const NativeToolCall(
          id: '1',
          name: 'propose_update',
          arguments:
              '{"field": "skill", "name": "deploy", "reason": "serve", '
              '"sources": ["https://a.dev", "https://b.dev"], '
              '"content": "Deploy\\n1. x"}',
        ),
      ]);
      final c = calls.single;
      expect(c.tool, ToolType.proposeUpdate);
      expect(c.contextField, 'skill');
      expect(c.taskName, 'deploy');
      expect(c.reason, 'serve');
      expect(c.sources, 'https://a.dev\nhttps://b.dev');
      expect(c.content, 'Deploy\n1. x');
    });

    test('native args with a string of sources keep it as it is', () {
      final c = ToolCallParser().parseNative([
        const NativeToolCall(
          id: '1',
          name: 'propose_update',
          arguments:
              '{"field": "rules", "reason": "r", '
              '"sources": "https://a.dev https://b.dev", "content": "- a"}',
        ),
      ]).single;
      expect(c.sources, 'https://a.dev https://b.dev');
    });

    test('the block parser extracts the same fields', () {
      final calls = ToolCallParser().parse(
        'Propongo.\n```tool\n'
        '{"tool": "propose_update", "field": "rules", "reason": "why", '
        '"sources": "https://a.dev", "content": "- a\\n- b"}\n```',
      );
      final c = calls.single;
      expect(c.tool, ToolType.proposeUpdate);
      expect(c.contextField, 'rules');
      expect(c.reason, 'why');
      expect(c.sources, 'https://a.dev');
      expect(c.content, '- a\n- b');
    });

    group('content that is a JSON value, not a string', () {
      // A model that ignores the schema's `string` and sends the identity as
      // the object it is. Dart's Map.toString is not JSON.
      const identityObject =
          '{"schema":1,"name":"Palestra Pro","colors":{"primary":"#6366F1"}}';

      test('a block with an object keeps it as JSON text', () {
        final c = ToolCallParser()
            .parse(
              'Propongo.\n```tool\n'
              '{"tool": "propose_update", "field": "identity", "reason": "r", '
              '"content": $identityObject}\n```',
            )
            .single;
        expect(c.tool, ToolType.proposeUpdate);
        expect(c.content, identityObject);
        expect(jsonDecode(c.content!), isA<Map>());
      });

      test('native arguments with an object do too', () {
        final c = ToolCallParser().parseNative([
          const NativeToolCall(
            id: '1',
            name: 'propose_update',
            arguments:
                '{"field": "identity", "reason": "r", '
                '"content": $identityObject}',
          ),
        ]).single;
        expect(c.content, identityObject);
      });

      test('a list is JSON text too, a string stays itself', () {
        final list = ToolCallParser()
            .parse(
              '```tool\n{"tool": "write_file", "path": "a.json", '
              '"content": [1, "due", {"tre": 3}]}\n```',
            )
            .single;
        expect(list.content, '[1,"due",{"tre":3}]');
        final text = ToolCallParser()
            .parse(
              '```tool\n{"tool": "write_file", "path": "a.txt", '
              '"content": "ciao\\nmondo"}\n```',
            )
            .single;
        expect(text.content, 'ciao\nmondo');
        final number = ToolCallParser()
            .parse(
              '```tool\n{"tool": "write_file", "path": "a.txt", '
              '"content": 42}\n```',
            )
            .single;
        expect(number.content, '42');
      });
    });

    test('lenient recovery keeps the fields when the content has raw '
        'newlines', () {
      final calls = ToolCallParser().parse(
        '```tool\n'
        '{"tool": "propose_update", "field": "skill", "name": "deploy", '
        '"reason": "serve", "sources": "https://a.dev", '
        '"content": "Deploy\n1. build\n2. ship"}\n```',
      );
      final c = calls.single;
      expect(c.tool, ToolType.proposeUpdate);
      expect(c.contextField, 'skill');
      expect(c.taskName, 'deploy');
      expect(c.reason, 'serve');
      expect(c.sources, 'https://a.dev');
      expect(c.content, 'Deploy\n1. build\n2. ship');
    });

    test('lenient recovery also reads a list of sources', () {
      final c = ToolCallParser()
          .parse(
            '```tool\n'
            '{"tool": "propose_update", "field": "rules", "reason": "r", '
            '"sources": ["https://a.dev", "https://b.dev"], '
            '"content": "- a\n- b"}\n```',
          )
          .single;
      expect(c.sources, 'https://a.dev\nhttps://b.dev');
      expect(c.content, '- a\n- b');
    });

    test('renderBlock round-trips the call', () {
      const call = AgentToolCall(
        tool: ToolType.proposeUpdate,
        contextField: 'skill',
        taskName: 'deploy',
        reason: 'serve',
        sources: 'https://a.dev',
        content: 'Deploy\n1. x',
      );
      final back = ToolCallParser().parse(ToolCallParser.renderBlock(call));
      final c = back.single;
      expect(c.tool, ToolType.proposeUpdate);
      expect(c.contextField, 'skill');
      expect(c.taskName, 'deploy');
      expect(c.reason, 'serve');
      expect(c.sources, 'https://a.dev');
      expect(c.content, 'Deploy\n1. x');
    });
  });

  group('executor', () {
    late Directory workspace;
    setUp(() {
      workspace = Directory.systemTemp.createTempSync('propose_update_ws');
      Directory('${workspace.path}/.brainiac').createSync();
      File('${workspace.path}/.brainiac/rules.md').writeAsStringSync('- a');
    });
    tearDown(() => workspace.deleteSync(recursive: true));

    AgentToolExecutor executor({bool readOnly = false}) => AgentToolExecutor(
      workspaceRoot: workspace.path,
      runCommand: (_) async => ProcessRunResult.ok(''),
      lockedFiles: const {},
      readOnly: readOnly,
    );

    AgentToolCall call({
      String? field = 'rules',
      String? name,
      String? content = '- a\n- b',
      String? sources,
      String reason = 'r',
    }) => AgentToolCall(
      tool: ToolType.proposeUpdate,
      contextField: field,
      taskName: name,
      content: content,
      sources: sources,
      reason: reason,
    );

    List<ContextProposal> proposals() =>
        const ProjectProposalsService().list(workspace.path);

    String rules() =>
        File('${workspace.path}/.brainiac/rules.md').readAsStringSync();

    test('saves an agent proposal with the URLs it read', () async {
      final result = await executor().execute(
        call(sources: 'https://s.dev junk'),
      );
      expect(result.ok, isTrue);
      expect(result.output, contains('Regole'));

      final p = proposals().single;
      expect(p.origin, ProposalOrigin.agent);
      expect(p.baseContent, '- a');
      expect(p.content, '- a\n- b');
      expect(p.rationale, 'r');

      final sources = const ProjectSourcesService().list(workspace.path);
      expect(sources.single.url, 'https://s.dev');
      expect(sources.single.provider, 'agent');
      expect(sources.single.title, 's.dev');
      expect(sources.single.usedBy, [p.id]);
      expect(p.sourceIds, [sources.single.id]);
    });

    test('URLs split on whitespace and lines, repeats and non-http dropped, '
        'a comma inside a URL kept', () async {
      await executor().execute(
        call(
          sources:
              'https://a.dev/x,y https://b.dev\nhttps://a.dev/x,y\n'
              'ftp://c.dev\nnot a url\thttps://d.dev/q?a=1,2',
        ),
      );
      final urls = [
        for (final s in const ProjectSourcesService().list(workspace.path))
          s.url,
      ];
      expect(urls, [
        'https://a.dev/x,y',
        'https://b.dev',
        'https://d.dev/q?a=1,2',
      ]);
    });

    test(
      'a list written with commas and spaces still gives clean URLs',
      () async {
        await executor().execute(
          call(sources: 'https://a.dev, https://b.dev; https://c.dev'),
        );
        final urls = [
          for (final s in const ProjectSourcesService().list(workspace.path))
            s.url,
        ];
        expect(urls, ['https://a.dev', 'https://b.dev', 'https://c.dev']);
      },
    );

    group('pending proposals of the agent are capped', () {
      /// [n] proposals already waiting for [field]/[skill].
      void waiting(
        int n, {
        ContextField field = ContextField.rules,
        String? skill,
        ProposalOrigin origin = ProposalOrigin.agent,
        String prefix = 'prop-seed',
      }) {
        for (var i = 0; i < n; i++) {
          expect(
            const ProjectProposalsService().save(
              workspace.path,
              ContextProposal(
                id: '$prefix-${field.wire}-$i',
                field: field,
                skill: skill,
                origin: origin,
                createdAt: DateTime.utc(2026, 10, 18, 12, i),
                baseContent: '- a',
                content: '- a\n- x$i',
                rationale: '',
                sourceIds: const [],
              ),
            ),
            isTrue,
          );
        }
      }

      const refusal =
          "Ci sono già 5 proposte dell'agente in attesa per Regole: aspetta "
          "che l'utente le riveda";

      test('a sixth for the same field is refused, saving nothing', () async {
        waiting(5);

        final result = await executor().execute(
          call(content: '- a\n- sesta', sources: 'https://s.dev'),
        );

        expect(result.ok, isFalse);
        expect(result.output, refusal);
        expect(proposals(), hasLength(5));
        expect(
          File('${workspace.path}/.brainiac/sources.json').existsSync(),
          isFalse,
          reason: 'its sources are not registered either',
        );
      });

      test('the fifth is still saved', () async {
        waiting(4);
        final result = await executor().execute(call(content: '- a\n- quinta'));
        expect(result.ok, isTrue);
        expect(proposals(), hasLength(5));
      });

      test('the research\'s proposals do not count', () async {
        waiting(5, origin: ProposalOrigin.research);
        expect((await executor().execute(call())).ok, isTrue);
      });

      test('another field\'s do not count', () async {
        waiting(5, field: ContextField.description);
        expect((await executor().execute(call())).ok, isTrue);
      });

      test('a skill is counted by its own name', () async {
        waiting(5, field: ContextField.skill, skill: 'deploy');

        final other = await executor().execute(
          call(field: 'skill', name: 'release', content: 'Release\n1. tag'),
        );
        expect(other.ok, isTrue);

        final same = await executor().execute(
          call(field: 'skill', name: 'Deploy', content: 'Deploy\n1. build'),
        );
        expect(same.ok, isFalse);
        expect(
          same.output,
          "Ci sono già 5 proposte dell'agente in attesa per Skill deploy: "
          "aspetta che l'utente le riveda",
        );
      });

      test('reviewing one makes room again', () async {
        waiting(5);
        expect((await executor().execute(call())).ok, isFalse);

        const ProjectProposalsService().delete(
          workspace.path,
          'prop-seed-rules-0',
        );

        expect((await executor().execute(call())).ok, isTrue);
      });
    });

    test('the field is never written by the call', () async {
      await executor().execute(call(sources: 'https://s.dev'));
      expect(rules(), '- a');
    });

    test('without sources the proposal is still saved, with none', () async {
      final result = await executor().execute(call());
      expect(result.ok, isTrue);
      expect(proposals().single.sourceIds, isEmpty);
      expect(
        File('${workspace.path}/.brainiac/sources.json').existsSync(),
        isFalse,
      );
    });

    test('content equal to the current one is refused', () async {
      final result = await executor().execute(call(content: '- a\n'));
      expect(result.ok, isFalse);
      expect(result.output, contains('same'));
      expect(proposals(), isEmpty);
    });

    test('the memory is proposed like the rules, never written', () async {
      File('${workspace.path}/.brainiac/memory.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('- x\n- x\n');
      final result = await executor().execute(
        call(field: 'memory', content: '- x\n'),
      );
      expect(result.ok, isTrue, reason: result.output);
      expect(proposals().single.field, ContextField.memory);
      expect(proposals().single.baseContent, '- x\n- x\n');
      expect(
        File('${workspace.path}/.brainiac/memory.md').readAsStringSync(),
        '- x\n- x\n',
      );
    });

    test('an unknown field is refused and the values are listed', () async {
      final result = await executor().execute(call(field: 'notes'));
      expect(result.ok, isFalse);
      expect(result.output, contains('rules'));
      expect(result.output, contains('skill'));
      expect(proposals(), isEmpty);
    });

    test('a missing field is refused', () async {
      expect((await executor().execute(call(field: null))).ok, isFalse);
    });

    test('a skill without a name is refused', () async {
      final result = await executor().execute(call(field: 'skill'));
      expect(result.ok, isFalse);
      expect(result.output, contains('name'));
      expect(proposals(), isEmpty);
    });

    test('a skill name that slugs to nothing is refused', () async {
      final result = await executor().execute(
        call(field: 'skill', name: '***'),
      );
      expect(result.ok, isFalse);
      expect(proposals(), isEmpty);
    });

    test('empty content is refused', () async {
      expect((await executor().execute(call(content: '  \n'))).ok, isFalse);
      expect((await executor().execute(call(content: null))).ok, isFalse);
      expect(proposals(), isEmpty);
    });

    test('a skill proposal is keyed by the skill slug', () async {
      final result = await executor().execute(
        call(
          field: 'skill',
          name: 'Deploy Prod',
          content: 'Deploy\n1. build',
          sources: 'https://s.dev',
        ),
      );
      expect(result.ok, isTrue);
      expect(result.output, contains('Skill'));
      final p = proposals().single;
      expect(p.skill, 'deploy-prod');
      expect(
        Directory('${workspace.path}/.brainiac/skills').existsSync(),
        isFalse,
      );
    });

    test('a plan with no step is not usable', () async {
      final result = await executor().execute(
        call(field: 'plan', content: 'just words, no checklist'),
      );
      expect(result.ok, isFalse);
      expect(result.output, contains('Piano'));
      expect(proposals(), isEmpty);
    });

    test('a description is cut to the length the editor allows', () async {
      final result = await executor().execute(
        call(field: 'description', content: 'x' * 5000),
      );
      expect(result.ok, isTrue);
      expect(proposals().single.content.length, lessThan(5000));
    });

    group('the identity', () {
      const service = ProjectIdentityService();
      const notIdentity = 'identity must be the complete identity.json object';

      ProjectIdentity sample({String name = 'Palestra Pro'}) =>
          ProjectIdentity.defaults(
            name: name,
            primary: BrandColor('#6366F1'),
          ).copyWith(tagline: 'Iscritti, abbonamenti');

      String compact(ProjectIdentity id) => jsonEncode(id.toJson());

      File identityFile() => File('${workspace.path}/.brainiac/identity.json');

      List<ContextProposal> forIdentity() => [
        for (final p in proposals())
          if (p.field == ContextField.identity) p,
      ];

      test('a complete identity becomes a proposal for the Identità panel; '
          'the file is not written', () async {
        service.save(workspace.path, sample());
        final before = identityFile().readAsStringSync();

        final result = await executor().execute(
          call(
            field: 'identity',
            content: compact(sample(name: 'Palestra Plus')),
            reason: 'Nome più corto',
          ),
        );

        expect(result.ok, isTrue, reason: result.output);
        expect(result.output, contains('Identità'));
        final p = forIdentity().single;
        expect(p.field, ContextField.identity);
        expect(p.origin, ProposalOrigin.agent);
        expect(p.rationale, 'Nome più corto');
        expect(
          p.baseContent,
          const ContextFieldStore().read(workspace.path, ContextField.identity),
        );
        expect(p.content, contains('"name": "Palestra Plus"'));
        expect(p.content.split('\n').length, greaterThan(20));
        expect(identityFile().readAsStringSync(), before);
      });

      test('a project with no identity yet can be proposed one', () async {
        final result = await executor().execute(
          call(field: 'identity', content: compact(sample())),
        );
        expect(result.ok, isTrue, reason: result.output);
        expect(forIdentity().single.baseContent, '');
        expect(identityFile().existsSync(), isFalse);
      });

      test('what is not the complete identity is refused, with nothing '
          'saved', () async {
        service.save(workspace.path, sample());
        final withBadColour = jsonEncode({
          ...sample().toJson(),
          'colors': {
            ...(sample().toJson()['colors'] as Map),
            'primary': 'blue',
          },
        });
        for (final bad in [
          'not json at all',
          '{ "name": "cut off',
          '[1, 2]',
          '"just a string"',
          '{}',
          '{"name": "Solo il nome"}',
          '{"schema": 2, "name": "x"}',
          '{"schema": 1, "name": ""}',
          withBadColour,
        ]) {
          final result = await executor().execute(
            call(field: 'identity', content: bad),
          );
          expect(result.ok, isFalse, reason: bad);
          expect(result.output, notIdentity, reason: bad);
        }
        expect(proposals(), isEmpty);
      });

      test('the same identity, however it is laid out, is "nothing to '
          'propose"', () async {
        service.save(workspace.path, sample());
        final saved = service.load(workspace.path)!;
        final result = await executor().execute(
          call(field: 'identity', content: compact(saved)),
        );
        expect(result.ok, isFalse);
        expect(result.output, contains('same'));
        expect(proposals(), isEmpty);
      });

      test('a different stamp alone is not a change either', () async {
        service.save(workspace.path, sample());
        final saved = service.load(workspace.path)!;
        final result = await executor().execute(
          call(
            field: 'identity',
            content: jsonEncode({
              ...saved.toJson(),
              'updatedAt': '2031-01-01T00:00:00Z',
            }),
          ),
        );
        expect(result.ok, isFalse);
        expect(result.output, contains('same'));
      });

      test('the Kit\'s bookkeeping (logo digests, ledger) is not the agent\'s '
          'to change: alone it is not a change, beside a real one it is '
          'dropped', () async {
        service.save(
          workspace.path,
          sample().copyWith(
            logo: const IdentityLogo(
              png: 'identity/logo.png',
              width: 512,
              height: 512,
              pngDigest: 'c01d77e4',
            ),
            applied: const {'flutter.theme': '9f3a1c20'},
          ),
        );
        final saved = service.load(workspace.path)!;
        Map<String, dynamic> forged([String name = 'Palestra Pro']) => {
          ...saved.copyWith(name: name).toJson(),
          'logo': null,
          'applied': {'vite.tokens': 'forged'},
        };

        final alone = await executor().execute(
          call(field: 'identity', content: jsonEncode(forged())),
        );
        expect(alone.ok, isFalse);
        expect(alone.output, contains('same'));

        final beside = await executor().execute(
          call(field: 'identity', content: jsonEncode(forged('Palestra Plus'))),
        );
        expect(beside.ok, isTrue, reason: beside.output);
        final kept = ProjectIdentity.tryFromJson(
          jsonDecode(forIdentity().single.content),
        )!;
        expect(kept.name, 'Palestra Plus');
        expect(kept.logo, saved.logo);
        expect(kept.applied, saved.applied);
      });

      group('the logo is never proposed', () {
        const logo = IdentityLogo(
          png: 'identity/logo.png',
          width: 512,
          height: 512,
          pngDigest: 'c01d77e4',
        );
        const newLogo = IdentityLogo(
          png: 'identity/logo.png',
          width: 1024,
          height: 1024,
          pngDigest: 'a11ce000',
        );

        void expectTold(String output) {
          expect(output, contains('The logo is not proposed'));
          expect(output, contains('Identità panel'));
        }

        test(
          'a "logo" field is refused, saying where the logo is set',
          () async {
            for (final field in ['logo', ' Logo ']) {
              final result = await executor().execute(
                call(field: field, content: 'identity/logo.png'),
              );
              expect(result.ok, isFalse, reason: field);
              expectTold(result.output);
              expect(result.output, isNot(contains('needs "field"')));
            }
            expect(proposals(), isEmpty);
          },
        );

        test('an identity that only changes the logo is refused, and told '
            'why there is nothing to propose', () async {
          service.save(workspace.path, sample().copyWith(logo: logo));
          final saved = service.load(workspace.path)!;
          for (final other in [newLogo, null]) {
            final result = await executor().execute(
              call(
                field: 'identity',
                content: compact(saved.copyWith(logo: other)),
              ),
            );
            expect(result.ok, isFalse, reason: '$other');
            expect(result.output, contains('same'));
            expectTold(result.output);
          }
          expect(proposals(), isEmpty);
        });

        test('with no identity yet, one is proposed without its logo, and the '
            'agent is told', () async {
          final result = await executor().execute(
            call(
              field: 'identity',
              content: compact(sample().copyWith(logo: newLogo)),
            ),
          );
          expect(result.ok, isTrue, reason: result.output);
          expectTold(result.output);
          final kept = ProjectIdentity.tryFromJson(
            jsonDecode(forIdentity().single.content),
          )!;
          expect(kept.logo, isNull);
        });

        test('beside a real change the rest is proposed, the logo kept as '
            'it is, and the agent is told', () async {
          service.save(workspace.path, sample().copyWith(logo: logo));
          final saved = service.load(workspace.path)!;
          final result = await executor().execute(
            call(
              field: 'identity',
              content: compact(
                saved.copyWith(name: 'Palestra Plus', logo: newLogo),
              ),
            ),
          );
          expect(result.ok, isTrue, reason: result.output);
          expect(result.output, contains('Identità'));
          expectTold(result.output);
          final kept = ProjectIdentity.tryFromJson(
            jsonDecode(forIdentity().single.content),
          )!;
          expect(kept.name, 'Palestra Plus');
          expect(kept.logo, logo);
        });

        test('an identity that leaves the logo as it is says nothing of '
            'it', () async {
          service.save(workspace.path, sample().copyWith(logo: logo));
          final saved = service.load(workspace.path)!;
          final result = await executor().execute(
            call(
              field: 'identity',
              content: compact(saved.copyWith(name: 'Palestra Plus')),
            ),
          );
          expect(result.ok, isTrue, reason: result.output);
          expect(result.output, isNot(contains('logo')));
        });
      });

      test('works in Plan mode and through the project policy', () async {
        service.save(workspace.path, sample());
        final content = compact(sample(name: 'Altro'));
        expect(
          (await executor(
            readOnly: true,
          ).execute(call(field: 'identity', content: content))).ok,
          isTrue,
        );
        final guarded = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (_) async => ProcessRunResult.ok(''),
          lockedFiles: const {},
          policy: ExecutionPolicy.forProject(workspace.path, attended: false),
        );
        expect(
          (await guarded.execute(
            call(
              field: 'identity',
              content: compact(sample(name: 'Terzo')),
            ),
          )).ok,
          isTrue,
        );
        expect(forIdentity(), hasLength(2));
      });

      test('write_file and edit_file on the identity and its logo are '
          'refused and point at the tool', () async {
        service.save(workspace.path, sample());
        Directory('${workspace.path}/.brainiac/identity').createSync();
        File(
          '${workspace.path}/.brainiac/identity/logo.png',
        ).writeAsBytesSync([1, 2, 3]);
        final before = identityFile().readAsStringSync();
        final guarded = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (_) async => ProcessRunResult.ok(''),
          lockedFiles: const {},
          policy: ExecutionPolicy.forProject(workspace.path, attended: true),
        );
        for (final path in [
          '.brainiac/identity.json',
          '.brainiac/identity/logo.png',
          ' .brainiac/identity/logo.svg\n',
        ]) {
          final write = await guarded.execute(
            AgentToolCall(
              tool: ToolType.writeFile,
              path: path,
              content: 'rewritten',
            ),
          );
          expect(write.ok, isFalse, reason: path);
          expect(write.output, contains('propose_update'), reason: path);
          final edit = await guarded.execute(
            AgentToolCall(
              tool: ToolType.editFile,
              path: path,
              oldText: 'a',
              newText: 'b',
            ),
          );
          expect(edit.ok, isFalse, reason: 'edit $path');
        }
        expect(identityFile().readAsStringSync(), before);
        expect(
          File(
            '${workspace.path}/.brainiac/identity/logo.png',
          ).readAsBytesSync(),
          [1, 2, 3],
        );
        expect(
          File('${workspace.path}/.brainiac/identity/logo.svg').existsSync(),
          isFalse,
        );
      });

      test('an identity the model sent as a JSON object, not an escaped '
          'string, still becomes a proposal', () async {
        service.save(workspace.path, sample());
        final object = jsonEncode(sample(name: 'Palestra Plus').toJson());
        final call = ToolCallParser()
            .parse(
              '```tool\n{"tool": "propose_update", "field": "identity", '
              '"reason": "nome", "content": $object}\n```',
            )
            .single;

        final result = await executor().execute(call);

        expect(result.ok, isTrue, reason: result.output);
        expect(
          forIdentity().single.content,
          contains('"name": "Palestra Plus"'),
        );
      });

      test('the proposal on disk is JSON the panel can read back', () async {
        service.save(workspace.path, sample());
        await executor().execute(
          call(
            field: 'identity',
            content: compact(sample(name: 'Altro')),
          ),
        );
        final file = Directory(
          '${workspace.path}/.brainiac/proposals',
        ).listSync().whereType<File>().single;
        final json = jsonDecode(file.readAsStringSync()) as Map;
        expect(json['field'], 'identity');
        expect(
          const ProjectProposalsService()
              .forField(workspace.path, ContextField.identity)
              .single
              .content,
          contains('"name": "Altro"'),
        );
      });
    });

    test('a proposal that cannot be saved releases its sources', () async {
      // A file where the proposals folder should be: the save fails.
      File('${workspace.path}/.brainiac/proposals').writeAsStringSync('x');
      final result = await executor().execute(call(sources: 'https://s.dev'));
      expect(result.ok, isFalse);
      expect(const ProjectSourcesService().list(workspace.path), isEmpty);
    });

    test(
      'in the sandbox it is refused: there is no project to propose to',
      () async {
        final sandbox = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (_) async => ProcessRunResult.ok(''),
          lockedFiles: const {},
          sandbox: true,
        );
        final result = await sandbox.execute(call(sources: 'https://s.dev'));
        expect(result.ok, isFalse);
        expect(
          result.output,
          'propose_update needs an open project: there is no project to '
          'propose to.',
        );
        expect(proposals(), isEmpty);
        expect(
          File('${workspace.path}/.brainiac/sources.json').existsSync(),
          isFalse,
        );
      },
    );

    test('works in Plan mode, like remember (bookkeeping)', () async {
      final result = await executor(readOnly: true).execute(call());
      expect(result.ok, isTrue);
      expect(proposals(), hasLength(1));
      expect(rules(), '- a');
    });

    test('through the project policy it is allowed', () async {
      final guarded = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) async => ProcessRunResult.ok(''),
        lockedFiles: const {},
        policy: ExecutionPolicy.forProject(workspace.path, attended: false),
      );
      expect((await guarded.execute(call())).ok, isTrue);
    });

    test('write_file on the rules is refused and points at the tool', () async {
      final guarded = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) async => ProcessRunResult.ok(''),
        lockedFiles: const {},
        policy: ExecutionPolicy.forProject(workspace.path, attended: true),
      );
      final result = await guarded.execute(
        const AgentToolCall(
          tool: ToolType.writeFile,
          path: '.brainiac/rules.md',
          content: 'rewritten',
        ),
      );
      expect(result.ok, isFalse);
      expect(result.output, contains('propose_update'));
      expect(rules(), '- a');
    });

    test('edit_file on a skill is refused too', () async {
      final skills = Directory('${workspace.path}/.brainiac/skills')
        ..createSync();
      File('${skills.path}/deploy.md').writeAsStringSync('Deploy\n1. x');
      final guarded = AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) async => ProcessRunResult.ok(''),
        lockedFiles: const {},
        policy: ExecutionPolicy.forProject(workspace.path, attended: true),
      );
      final result = await guarded.execute(
        const AgentToolCall(
          tool: ToolType.editFile,
          path: '.brainiac/skills/deploy.md',
          oldText: '1. x',
          newText: '1. y',
        ),
      );
      expect(result.ok, isFalse);
      expect(result.output, contains('propose_update'));
      expect(
        File('${skills.path}/deploy.md').readAsStringSync(),
        'Deploy\n1. x',
      );
    });

    group('a padded path is the same path', () {
      AgentToolExecutor guarded({bool sandbox = false}) => AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) async => ProcessRunResult.ok(''),
        lockedFiles: const {},
        policy: ExecutionPolicy.forProject(workspace.path, attended: true),
        sandbox: sandbox,
      );

      test(
        'write_file on the rules with spaces or a newline is refused',
        () async {
          for (final path in [
            ' .brainiac/rules.md',
            '.brainiac/rules.md ',
            '.brainiac/rules.md\n',
            '\t.brainiac/rules.md',
          ]) {
            final result = await guarded().execute(
              AgentToolCall(
                tool: ToolType.writeFile,
                path: path,
                content: 'rewritten',
              ),
            );
            expect(result.ok, isFalse, reason: path);
            expect(result.output, contains('propose_update'), reason: path);
            expect(rules(), '- a', reason: path);
          }
        },
      );

      test('a padded skill path cannot create a skill either', () async {
        final result = await guarded().execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: '\t.brainiac/skills/x.md\n',
            content: 'Skill',
          ),
        );
        expect(result.ok, isFalse);
        expect(
          File('${workspace.path}/.brainiac/skills/x.md').existsSync(),
          isFalse,
        );
      });

      test('a padded secrets path cannot be written', () async {
        final result = await guarded().execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: ' secrets/chiave.pem\n',
            content: 'SECRET=1',
          ),
        );
        expect(result.ok, isFalse);
        expect(
          File('${workspace.path}/secrets/chiave.pem').existsSync(),
          isFalse,
        );
      });

      test('a padded ordinary path is still written, trimmed', () async {
        final result = await guarded().execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: ' notes.txt\n',
            content: 'hi',
          ),
        );
        expect(result.ok, isTrue, reason: result.output);
        expect(File('${workspace.path}/notes.txt').readAsStringSync(), 'hi');
      });

      test(
        'in the sandbox the refusal does not point at propose_update',
        () async {
          final result = await guarded(sandbox: true).execute(
            const AgentToolCall(
              tool: ToolType.writeFile,
              path: '.brainiac/rules.md',
              content: 'rewritten',
            ),
          );
          expect(result.ok, isFalse);
          expect(result.output, isNot(contains('propose_update')));
          expect(result.output, contains('sandbox'));
          expect(rules(), '- a');
        },
      );

      test('outside the sandbox it still does', () async {
        final result = await guarded().execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: '.brainiac/rules.md',
            content: 'rewritten',
          ),
        );
        expect(result.output, contains('propose_update'));
      });
    });

    group('a control character in the path', () {
      // The OS cuts a path at the first NUL: 'rules.md\0x' is another file to
      // the lexical ban and rules.md to the disk.
      const invalid = 'Percorso non valido: contiene caratteri di controllo';

      AgentToolExecutor guarded({bool withPolicy = true}) => AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) async => ProcessRunResult.ok(''),
        lockedFiles: const {},
        policy: withPolicy
            ? ExecutionPolicy.forProject(workspace.path, attended: true)
            : null,
      );

      test(
        'write_file and edit_file on the rules cannot get through',
        () async {
          for (final path in [
            ' .brainiac/rules.md\u0000x\n',
            '.brainiac/rules.md\u0000',
            '.brainiac/rules.md\u0001',
            '.brainiac/rules.md\u001b',
            '.brainiac/rules.md\u007f',
          ]) {
            final write = await guarded().execute(
              AgentToolCall(
                tool: ToolType.writeFile,
                path: path,
                content: 'rewritten',
              ),
            );
            expect(write.ok, isFalse, reason: path);
            expect(write.output, contains(invalid), reason: path);
            final edit = await guarded().execute(
              AgentToolCall(
                tool: ToolType.editFile,
                path: path,
                oldText: '- a',
                newText: '- z',
              ),
            );
            expect(edit.ok, isFalse, reason: path);
            expect(rules(), '- a', reason: path);
          }
        },
      );

      test('the secrets are safe from it too', () async {
        File('${workspace.path}/.env').writeAsStringSync('KEY=1');
        for (final path in ['.env\u0000x', '.env\u0000', ' .env\u0000y\n']) {
          final result = await guarded().execute(
            AgentToolCall(
              tool: ToolType.writeFile,
              path: path,
              content: 'KEY=stolen',
            ),
          );
          expect(result.ok, isFalse, reason: path);
        }
        expect(File('${workspace.path}/.env').readAsStringSync(), 'KEY=1');
      });

      test(
        'the executor refuses it on its own, with no policy at all',
        () async {
          File('${workspace.path}/note.txt').writeAsStringSync('keep');
          for (final path in ['note.txt\u0000x', 'note.txt\u0000']) {
            final result = await guarded(withPolicy: false).execute(
              AgentToolCall(
                tool: ToolType.writeFile,
                path: path,
                content: 'overwritten',
              ),
            );
            expect(result.ok, isFalse, reason: path);
            expect(result.output, contains(invalid), reason: path);
          }
          expect(File('${workspace.path}/note.txt').readAsStringSync(), 'keep');
          expect(
            File('${workspace.path}/.brainiac/rules.md').readAsStringSync(),
            '- a',
          );
        },
      );

      test('Plan mode refuses it as well', () async {
        final planner = AgentToolExecutor(
          workspaceRoot: workspace.path,
          runCommand: (_) async => ProcessRunResult.ok(''),
          lockedFiles: const {},
          readOnly: true,
        );
        final result = await planner.execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: 'a.txt\u0000x',
            content: 'x',
          ),
        );
        expect(result.ok, isFalse);
        expect(result.output, contains(invalid));
      });

      test('a normal path is still written', () async {
        final result = await guarded().execute(
          const AgentToolCall(
            tool: ToolType.writeFile,
            path: 'lib/ok.txt',
            content: 'fine',
          ),
        );
        expect(result.ok, isTrue, reason: result.output);
      });
    });

    group('ticking a plan step', () {
      AgentToolExecutor guarded() => AgentToolExecutor(
        workspaceRoot: workspace.path,
        runCommand: (_) async => ProcessRunResult.ok(''),
        lockedFiles: const {},
        policy: ExecutionPolicy.forProject(workspace.path, attended: false),
      );

      void seedPlan() => const ProjectPlanService().save(
        workspace.path,
        PlanChecklist(
          goal: 'Shop',
          steps: [PlanStep('Login'), PlanStep('Cart'), PlanStep('Pay')],
        ),
      );

      PlanChecklist? plan() => const ProjectPlanService().load(workspace.path);

      test('edit_file that only ticks a step goes through', () async {
        seedPlan();
        final result = await guarded().execute(
          const AgentToolCall(
            tool: ToolType.editFile,
            path: '.brainiac/plan.md',
            oldText: '- [ ] Login',
            newText: '- [x] Login',
          ),
        );
        expect(result.ok, isTrue, reason: result.output);
        expect(plan()!.steps.map((s) => s.done), [true, false, false]);
      });

      test(
        'an edit that also rewrites a step is refused, file intact',
        () async {
          seedPlan();
          final before = File(
            '${workspace.path}/.brainiac/plan.md',
          ).readAsStringSync();
          final result = await guarded().execute(
            const AgentToolCall(
              tool: ToolType.editFile,
              path: '.brainiac/plan.md',
              oldText: '- [ ] Login',
              newText: '- [x] Login with Google',
            ),
          );
          expect(result.ok, isFalse);
          expect(result.output, contains('propose_update'));
          expect(
            File('${workspace.path}/.brainiac/plan.md').readAsStringSync(),
            before,
          );
        },
      );
    });

    test('the proposal file is valid JSON the panels can read back', () async {
      await executor().execute(call(sources: 'https://s.dev'));
      final id = proposals().single.id;
      final raw = File(
        '${workspace.path}/.brainiac/proposals/$id.json',
      ).readAsStringSync();
      expect((jsonDecode(raw) as Map)['origin'], 'agent');
    });
  });
}
