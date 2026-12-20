import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/plus_assistants.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/team_roles.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('six specialists with file-safe, unique ids that no language '
      'assistant takes', () {
    expect(kTeamRoles, hasLength(6));
    final ids = kTeamRoles.map((r) => r.id).toSet();
    expect(ids, hasLength(6));
    for (final r in kTeamRoles) {
      expect(ProjectAgent.slugify(r.name), r.id, reason: r.name);
      expect(plusAssistantFor(r.id), isNull);
      expect(teamRoleFor(r.id), same(r));
    }
  });

  test('each one fits what a subagent file may hold', () {
    for (final r in kTeamRoles) {
      final a = r.toProjectAgent();
      expect(a.name.length, lessThanOrEqualTo(ProjectAgent.maxNameChars));
      expect(a.role.length, lessThanOrEqualTo(ProjectAgent.maxRoleChars));
      expect(a.prompt.length, lessThanOrEqualTo(ProjectAgent.maxPromptChars));
      expect(ProjectAgent.namedTools.toSet().containsAll(a.tools!), isTrue);
    }
  });

  test('reviewers and auditors only read: they never edit nor run', () {
    const writes = {ToolType.editFile, ToolType.writeFile, ToolType.run};
    for (final id in ['revisore', 'sicurezza', 'architetto']) {
      final tools = teamRoleFor(id)!.tools;
      expect(tools.intersection(writes), isEmpty, reason: id);
    }
    expect(teamRoleFor('tester')!.tools, contains(ToolType.run));
  });

  test('the starter team is Revisore and Tester', () {
    expect(
      [
        for (final r in kTeamRoles)
          if (r.starter) r.id,
      ],
      ['revisore', 'tester'],
    );
  });
}
