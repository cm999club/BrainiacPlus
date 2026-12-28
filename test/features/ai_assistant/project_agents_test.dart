import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_agents_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// docs/superpowers/specs/2026-10-20-project-subagents-design.md
const _gameplay = '''---
name: "Gameplay"
role: "Regole della partita e fisica dell'acqua"
folders: ["lib/game", "test/game/"]
tools: ["read_file", "grep", "write_file", "edit_file", "verify"]
model: "qwen3.8-27b"
---
Sei il responsabile del gameplay di rete7.
Scrivi test per ogni regola.
''';

void main() {
  group('ProjectAgent.parse', () {
    test('reads every field of the header and the prompt below it', () {
      final a = ProjectAgent.parse('gameplay', _gameplay);
      expect(a.id, 'gameplay');
      expect(a.name, 'Gameplay');
      expect(a.role, "Regole della partita e fisica dell'acqua");
      expect(a.folders, ['lib/game', 'test/game']);
      expect(a.tools, {
        ToolType.readFile,
        ToolType.grep,
        ToolType.writeFile,
        ToolType.editFile,
        ToolType.verify,
      });
      expect(a.model, 'qwen3.8-27b');
      expect(
        a.prompt,
        'Sei il responsabile del gameplay di rete7.\n'
        'Scrivi test per ogni regola.',
      );
      expect(a.problems, isEmpty);
      expect(a.readable, isTrue);
    });

    test('defaults: the id as name, the whole project, the run\'s tools '
        'and model', () {
      final a = ProjectAgent.parse('ui', '---\nrole: HUD\n---\nFai la HUD.');
      expect(a.name, 'ui');
      expect(a.folders, isEmpty);
      expect(a.tools, isNull);
      expect(a.model, isNull);
      expect(a.prompt, 'Fai la HUD.');
    });

    test('a file without a header is all prompt', () {
      final a = ProjectAgent.parse('docs', 'Scrivi la documentazione.\n');
      expect(a.readable, isTrue);
      expect(a.name, 'docs');
      expect(a.prompt, 'Scrivi la documentazione.');
    });

    test('plain YAML values are read too, lists in block or flow form', () {
      final a = ProjectAgent.parse(
        'net',
        '---\nname: Rete\nfolders:\n  - lib/net\ntools: read_file, run\n'
            'model: 7\n---\n',
      );
      expect(a.name, 'Rete');
      expect(a.folders, ['lib/net']);
      expect(a.tools, {ToolType.readFile, ToolType.run});
      // A number is still a model id (the YAML types it, we read it back).
      expect(a.model, '7');
    });

    test('folders outside the project are dropped and said', () {
      final a = ProjectAgent.parse(
        'x',
        '---\nfolders: ["/etc", "../altro", "lib/../../su", "lib/ok", "."]\n'
            '---\n',
      );
      expect(a.folders, ['lib/ok', '.']);
      expect(a.problems, hasLength(3));
      expect(a.problems.join('\n'), contains('/etc'));
      expect(a.problems.join('\n'), contains('../altro'));
    });

    test('unknown tools are dropped and said; done is implicit', () {
      final a = ProjectAgent.parse(
        'x',
        '---\ntools: ["read_fil", "done", "mcp", "READ_FILE"]\n---\n',
      );
      expect(a.tools, {ToolType.mcp, ToolType.readFile});
      expect(a.problems.single, contains('read_fil'));
    });

    test('an empty tool list stays empty: only done is left', () {
      final a = ProjectAgent.parse('x', '---\ntools: []\n---\n');
      expect(a.tools, isEmpty);
    });

    test('a model id that is not one is ignored and said', () {
      for (final bad in ['http://evil.example/v1', 'a b', '-x', '']) {
        final a = ProjectAgent.parse('x', '---\nmodel: "$bad"\n---\n');
        expect(a.model, isNull, reason: bad);
        if (bad.isNotEmpty) expect(a.problems, isNotEmpty, reason: bad);
      }
      for (final good in ['qwen3:8b', 'deepseek-v4-flash', 'org/model@q4']) {
        expect(
          ProjectAgent.parse('x', '---\nmodel: "$good"\n---\n').model,
          good,
        );
      }
    });

    test('name and role are one line, capped', () {
      final a = ProjectAgent.parse(
        'x',
        '---\nname: "${'N' * 100}"\nrole: "una\\nriga\\tsola"\n---\n',
      );
      expect(a.name.length, ProjectAgent.maxNameChars);
      expect(a.role, 'una riga sola');
    });

    test('an unknown key is said, not guessed', () {
      final a = ProjectAgent.parse('x', '---\nfolder: lib\n---\n');
      expect(a.folders, isEmpty);
      expect(a.problems.single, contains('folder'));
    });

    test('a header that cannot be read keeps the text and is not readable', () {
      const text = '---\nname: [unterminated\n---\nprompt';
      final a = ProjectAgent.parse('broken', text);
      expect(a.readable, isFalse);
      expect(a.problems.single, contains('intestazione'));
      expect(a.prompt, text);
      // An unclosed header is unreadable too, not prompt text.
      expect(
        ProjectAgent.parse('open', '---\nname: x\nprompt').readable,
        isFalse,
      );
    });
  });

  group('toMarkdown', () {
    test('round-trips every field', () {
      final a = ProjectAgent.parse('gameplay', _gameplay);
      final b = ProjectAgent.parse('gameplay', a.toMarkdown());
      expect(b.name, a.name);
      expect(b.role, a.role);
      expect(b.folders, a.folders);
      expect(b.tools, a.tools);
      expect(b.model, a.model);
      expect(b.prompt, a.prompt);
      expect(b.problems, isEmpty);
    });

    test('quotes and backslashes survive; absent fields stay absent', () {
      const a = ProjectAgent(
        id: 'q',
        name: 'Il "capo": #1 \\ ok',
        role: '',
        prompt: 'p',
      );
      final md = a.toMarkdown();
      expect(md, isNot(contains('folders:')));
      expect(md, isNot(contains('tools:')));
      expect(md, isNot(contains('model:')));
      expect(ProjectAgent.parse('q', md).name, a.name);
    });

    test('an empty tool list is written, so it stays «only done»', () {
      const a = ProjectAgent(id: 'q', name: 'Q', tools: {}, prompt: '');
      expect(ProjectAgent.parse('q', a.toMarkdown()).tools, isEmpty);
    });
  });

  group('the subagent at work', () {
    test('its persona names it, its prompt, its folders and its tools', () {
      final a = ProjectAgent.parse('gameplay', _gameplay);
      final persona = a.persona;
      expect(persona, contains('«Gameplay»'));
      expect(persona, contains("Regole della partita e fisica dell'acqua"));
      expect(persona, contains('Sei il responsabile del gameplay'));
      expect(persona, contains('lib/game/, test/game/'));
      // In the order the model sees the tools, whatever the file's order.
      expect(
        persona,
        contains('read_file, grep, edit_file, write_file, verify, done'),
      );
      expect(persona, contains('done'));
    });

    test('a long prompt is capped in the persona', () {
      final a = ProjectAgent(id: 'x', name: 'X', prompt: 'p' * 10000);
      expect(a.persona.length, lessThan(ProjectAgent.maxPromptChars + 400));
    });

    test('without folders or tools the persona promises nothing it '
        'would not keep', () {
      const a = ProjectAgent(id: 'x', name: 'X', prompt: 'fai');
      expect(a.persona, isNot(contains('write only')));
      expect(a.persona, isNot(contains('Your tools')));
    });

    test('write paths are absolute under the project; the record id is '
        'namespaced', () {
      final a = ProjectAgent.parse('gameplay', _gameplay);
      expect(a.writePathsIn('/p/rete7'), [
        '/p/rete7/lib/game',
        '/p/rete7/test/game',
      ]);
      expect(a.recordId, 'project:gameplay');
      expect(
        const ProjectAgent(id: 'x', name: 'X').writePathsIn('/p'),
        isNull,
        reason: 'no folders: the run\'s',
      );
    });

    test('a header can name every tool but done', () {
      expect(ProjectAgent.namedTools.toSet(), {
        for (final t in ToolType.values)
          // mcp_script and mcp_search are not tools of their own: an agent
          // with `mcp` has both. `threads` is the coordinator's, the
          // project chat's: a subagent never opens threads. `room`
          // (workspace3d), `whatsapp`, `instagram`, `seo` and `computer` are
          // offered to the chat only.
          if (t != ToolType.done &&
              t != ToolType.threads &&
              t != ToolType.room &&
              t != ToolType.whatsapp &&
              t != ToolType.instagram &&
              t != ToolType.seo &&
              t != ToolType.computer &&
              t != ToolType.unknown &&
              t != ToolType.mcpScript &&
              t != ToolType.mcpSearch)
            t,
      });
    });

    test('a header naming mcp_script gets mcp, which carries the script', () {
      final agent = ProjectAgent.parse(
        'a',
        '---\nname: A\ntools: read_file, mcp_script\n---\nDo it.',
      );
      expect(agent.tools, {ToolType.readFile, ToolType.mcp});
    });

    test('slugify is the skills\' one', () {
      expect(ProjectAgent.slugify('  Game Play!  '), 'game-play');
      expect(ProjectAgent.slugify('!!!'), '');
    });
  });

  group('ProjectAgentsService', () {
    late Directory project;
    const service = ProjectAgentsService();
    setUp(() => project = Directory.systemTemp.createTempSync('bp-agents'));
    tearDown(() => project.deleteSync(recursive: true));

    File file(String id) => File('${project.path}/.brainiac/agents/$id.md');

    test('no folder: no agents, no team', () {
      expect(service.list(project.path), isEmpty);
      expect(service.teamFor(project.path), isEmpty);
    });

    test('save writes .brainiac/agents/<slug>.md, list reads it back', () {
      final outcome = service.save(
        project.path,
        ProjectAgent.parse('x', _gameplay).copyWith(name: 'Game Play'),
      );
      expect(outcome, AgentSaveOutcome.saved);
      expect(file('game-play').existsSync(), isTrue);
      final listed = service.list(project.path).single;
      expect(listed.id, 'game-play');
      expect(listed.name, 'Game Play');
      expect(listed.folders, ['lib/game', 'test/game']);
    });

    test('a name with no letters is refused, nothing written', () {
      expect(
        service.save(project.path, const ProjectAgent(id: '', name: '!!')),
        AgentSaveOutcome.nameRefused,
      );
      expect(
        Directory('${project.path}/.brainiac/agents').existsSync(),
        isFalse,
      );
    });

    test('list is sorted, skips non-md files, and keeps unreadable ones '
        'out of the team only', () {
      final dir = Directory('${project.path}/.brainiac/agents')
        ..createSync(recursive: true);
      File('${dir.path}/zeta.md').writeAsStringSync('Ultimo.');
      File('${dir.path}/alfa.md').writeAsStringSync(_gameplay);
      File('${dir.path}/rotto.md').writeAsStringSync('---\nname: [x\n---\n');
      File('${dir.path}/note.txt').writeAsStringSync('non io');
      expect(service.list(project.path).map((a) => a.id), [
        'alfa',
        'rotto',
        'zeta',
      ]);
      expect(service.teamFor(project.path).map((a) => a.id), ['alfa', 'zeta']);
    });

    test('files list leaves out are named by ignoredFiles', () {
      final dir = Directory('${project.path}/.brainiac/agents')
        ..createSync(recursive: true);
      File('${dir.path}/Gameplay.md').writeAsStringSync('x');
      File('${dir.path}/game play.md').writeAsStringSync('x');
      File('${dir.path}/ok.md').writeAsStringSync('x');
      File('${dir.path}/note.txt').writeAsStringSync('x');
      expect(service.list(project.path).map((a) => a.id), ['ok']);
      expect(service.ignoredFiles(project.path), [
        'Gameplay.md',
        'game play.md',
      ]);
    });

    test('the team is capped', () {
      final dir = Directory('${project.path}/.brainiac/agents')
        ..createSync(recursive: true);
      for (var i = 0; i < ProjectAgentsService.maxTeam + 3; i++) {
        File('${dir.path}/a$i.md').writeAsStringSync('p$i');
      }
      expect(
        service.teamFor(project.path),
        hasLength(ProjectAgentsService.maxTeam),
      );
    });

    test('delete removes the file; read finds it by id', () {
      service.save(project.path, const ProjectAgent(id: 'ui', name: 'UI'));
      expect(service.read(project.path, 'ui')?.name, 'UI');
      service.delete(project.path, 'ui');
      expect(file('ui').existsSync(), isFalse);
      expect(service.read(project.path, 'ui'), isNull);
    });

    test('a symbolic link is neither listed nor written through', () {
      final outside = Directory.systemTemp.createTempSync('bp-agents-out');
      addTearDown(() => outside.deleteSync(recursive: true));
      final target = File('${outside.path}/target.md')
        ..writeAsStringSync('fuori');
      final dir = Directory('${project.path}/.brainiac/agents')
        ..createSync(recursive: true);
      Link('${dir.path}/ui.md').createSync(target.path);
      expect(service.list(project.path), isEmpty);
      expect(
        service.save(project.path, const ProjectAgent(id: 'ui', name: 'UI')),
        AgentSaveOutcome.writeFailed,
      );
      expect(target.readAsStringSync(), 'fuori');
      service.delete(project.path, 'ui');
      expect(target.existsSync(), isTrue);
    });

    test('read goes through no symbolic link: not the file, not the '
        'folder', () {
      final outside = Directory.systemTemp.createTempSync('bp-agents-out');
      addTearDown(() => outside.deleteSync(recursive: true));
      File('${outside.path}/ui.md').writeAsStringSync('---\nname: "UI"\n---\n');
      final dir = Directory('${project.path}/.brainiac/agents')
        ..createSync(recursive: true);
      Link('${dir.path}/ui.md').createSync('${outside.path}/ui.md');
      expect(service.read(project.path, 'ui'), isNull);

      dir.deleteSync(recursive: true);
      Link(dir.path).createSync(outside.path);
      expect(service.read(project.path, 'ui'), isNull);
    });
  });
}
