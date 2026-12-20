import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/plus_assistants.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:flutter_test/flutter_test.dart';

/// «Assistenti Plus» (spec 2026-12-17): ten language subagents that become
/// ordinary `.brainiac/agents/<id>.md` files.
void main() {
  test('ten languages, each once, with a slug of its own', () {
    expect(kPlusAssistants.map((a) => a.language), [
      'Python',
      'JavaScript',
      'TypeScript',
      'Java',
      'C#',
      'C++',
      'C',
      'Go',
      'Rust',
      'PHP',
    ]);
    final ids = kPlusAssistants.map((a) => a.id).toList();
    expect(ids, containsAll(['csharp-plus', 'cpp-plus', 'c-plus']));
    expect(ids.toSet(), hasLength(10));
    for (final id in ids) {
      expect(ProjectAgent.slugify(id), id);
      expect(id, endsWith('-plus'));
    }
  });

  test('every assistant survives the file round trip without a problem', () {
    for (final a in kPlusAssistants) {
      final agent = a.toProjectAgent();
      final back = ProjectAgent.parse(a.id, agent.toMarkdown());
      expect(back.readable, isTrue, reason: a.name);
      expect(back.problems, isEmpty, reason: a.name);
      expect(back.name, a.name);
      expect(back.role, a.role);
      expect(back.tools, PlusAssistant.tools);
      expect(back.folders, isEmpty, reason: 'the whole project');
      expect(back.model, isNull, reason: "the run's model");
      expect(back.prompt, a.prompt.trim());
    }
  });

  test('roles fit the header and prompts reach the persona uncut', () {
    for (final a in kPlusAssistants) {
      expect(a.role.length, lessThanOrEqualTo(ProjectAgent.maxRoleChars));
      expect(a.name.length, lessThanOrEqualTo(ProjectAgent.maxNameChars));
      expect(
        a.prompt.length,
        lessThanOrEqualTo(ProjectAgent.maxPromptChars),
        reason: a.name,
      );
      expect(a.toProjectAgent().persona, isNot(contains('[prompt cut]')));
      expect(a.prompt, contains(PlusAssistant.workLoop));
      // Rules, then architecture and frameworks, then the shared loop.
      expect(a.architecture.trim(), isNotEmpty, reason: a.name);
      expect(a.prompt.indexOf(a.expertise), 0);
      expect(
        a.prompt.indexOf(PlusAssistant.architectureRule),
        greaterThan(a.prompt.indexOf(a.expertise)),
      );
      expect(
        a.prompt.indexOf(PlusAssistant.workLoop),
        greaterThan(a.prompt.indexOf(a.architecture)),
      );
    }
  });

  test('tools are only ones a background run can use, never the ones '
      'that need someone at the screen', () {
    for (final t in [
      ToolType.schedule,
      ToolType.projects,
      ToolType.package,
      ToolType.apps,
      ToolType.ask,
      ToolType.mcp,
    ]) {
      expect(PlusAssistant.tools, isNot(contains(t)));
    }
    expect(PlusAssistant.tools, containsAll([ToolType.run, ToolType.verify]));
  });

  test('the top folder tells which assistants fit', () {
    List<String> ids(Set<String> names) => [
      for (final a in recommendedPlusAssistants(names)) a.id,
    ];
    expect(ids({'pyproject.toml', 'README.md'}), ['python-plus']);
    expect(ids({'package.json', 'tsconfig.json'}), [
      'javascript-plus',
      'typescript-plus',
    ]);
    expect(ids({'App.csproj'}), ['csharp-plus']);
    expect(ids({'go.mod'}), ['go-plus']);
    expect(ids({'Cargo.toml'}), ['rust-plus']);
    expect(ids({'composer.json'}), ['php-plus']);
    expect(ids({'pom.xml'}), ['java-plus']);
    expect(ids({'CMakeLists.txt'}), ['cpp-plus', 'c-plus']);
    expect(ids({'notes.md'}), isEmpty);
  });

  test('every assistant has its logo, an SVG with its source in a comment', () {
    for (final a in kPlusAssistants) {
      final file = File(a.logo);
      expect(file.existsSync(), isTrue, reason: a.logo);
      final text = file.readAsStringSync();
      expect(text, startsWith('<!-- devicon'), reason: a.logo);
      expect(text, contains('<svg'));
      expect(text, isNot(contains('<script')));
    }
    expect(plusAssistantFor('go-plus')?.language, 'Go');
    expect(plusAssistantFor('gameplay'), isNull);
  });
}
