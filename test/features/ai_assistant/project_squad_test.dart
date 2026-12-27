import 'dart:io';

import 'package:brainiac_plus/core/project_recipes/catalogue.dart';
import 'package:brainiac_plus/core/project_recipes/project_outcome.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_tool_call.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_squad.dart';
import 'package:brainiac_plus/features/ai_assistant/models/team_roles.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_agents_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('squadFor', () {
    test('everything the gallery offers starts with a small team of members '
        'that exist, builders and a check', () {
      for (final o in projectOutcomes) {
        final squad = squadFor(recipe: o.recipe.id, outcome: o.id);
        expect(squad, isNotNull, reason: o.id);
        expect(squad!.length, inInclusiveRange(2, kMaxSquad), reason: o.id);
        expect(squad.toSet(), hasLength(squad.length), reason: o.id);
        for (final id in squad) {
          expect(readyAgentFor(id)?.id, id, reason: '${o.id}: $id');
        }
      }
    });

    test('every recipe has a squad, and no line names a recipe or an outcome '
        'that is gone', () {
      for (final r in recipeCatalogue) {
        // The old scaffolder's are read from the kind of folder they make.
        if (!r.hidden) expect(kSquadByRecipe, contains(r.id));
      }
      for (final id in kSquadByRecipe.keys) {
        expect(recipeById(id), isNotNull, reason: id);
      }
      for (final id in kSquadByOutcome.keys) {
        expect(outcomeById(id), isNotNull, reason: id);
      }
    });

    test('different things get different trades', () {
      expect(squadFor(recipe: 'fullstack.next', outcome: 'account-app'), [
        'typescript-plus',
        'interfaccia',
        'sicurezza',
        'tester',
      ]);
      expect(squadFor(recipe: 'creative.video', outcome: 'reel'), [
        'sceneggiatura',
        'grafica',
        'montaggio',
        'controllo-finale',
      ]);
      // The same recipe, two things to make.
      expect(
        squadFor(recipe: 'creative.docs', outcome: 'quote'),
        isNot(squadFor(recipe: 'creative.docs', outcome: 'article')),
      );
    });
  });

  group('the ready roles', () {
    test('ids match their files, and every prompt fits', () {
      final all = [...kTeamRoles, ...kBuilderRoles, ...kContentRoles];
      expect({for (final r in all) r.id}, hasLength(all.length));
      for (final r in all) {
        final a = r.toProjectAgent();
        expect(ProjectAgent.slugify(r.name), r.id);
        expect(a.role.length, lessThanOrEqualTo(ProjectAgent.maxRoleChars));
        expect(a.prompt.length, lessThanOrEqualTo(ProjectAgent.maxPromptChars));
        expect(ProjectAgent.namedTools.toSet().containsAll(a.tools!), isTrue);
      }
    });

    test('the final check cannot write files with the file tools', () {
      final tools = teamRoleFor('controllo-finale')!.tools;
      expect(tools, isNot(contains(ToolType.writeFile)));
      expect(tools, isNot(contains(ToolType.editFile)));
    });
  });

  group('squadForProject', () {
    test('the manifest says what it was made as', () {
      expect(
        squadForProject(recipe: 'creative.docs', outcome: 'deck'),
        kSquadByOutcome['deck'],
      );
    });

    test('without one the folder says: a web app, a Go service, Flutter', () {
      expect(
        squadForProject(
          kind: ProjectKind.node,
          names: {'package.json', 'tsconfig.json', 'next.config.ts'},
        ),
        ['typescript-plus', 'interfaccia', 'tester'],
      );
      expect(
        squadForProject(kind: ProjectKind.go, names: {'go.mod', 'Makefile'}),
        ['go-plus', 'revisore', 'tester'],
        reason: 'a Makefile is not C',
      );
      expect(
        squadForProject(kind: ProjectKind.flutter),
        kSquadByRecipe['mobile.flutter'],
      );
      expect(squadForProject(recipe: 'legacy.rust', kind: ProjectKind.rust), [
        'rust-plus',
        ...kSquadFallback,
      ]);
      expect(squadForProject(), kSquadFallback);
    });

    test('a project born empty is read from what it became', () {
      expect(
        squadForProject(
          recipe: 'other.blank',
          kind: ProjectKind.python,
          names: {'pyproject.toml'},
        ),
        ['python-plus', 'revisore', 'tester'],
      );
    });
  });

  group('ProjectAgentsService', () {
    late Directory dir;
    const service = ProjectAgentsService();
    setUp(() => dir = Directory.systemTemp.createTempSync('squad'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('adds who is missing and leaves alone who is there', () {
      File('${dir.path}/go.mod').writeAsStringSync('module x\n');
      service.save(
        dir.path,
        const ProjectAgent(id: 'tester', name: 'Tester', role: 'il mio'),
      );
      final missing = service.missingSquad(dir.path);
      expect(missing.map((a) => a.id), ['go-plus', 'revisore']);
      expect(service.addAll(dir.path, service.squadOf(dir.path)), isEmpty);
      expect(service.read(dir.path, 'tester')!.role, 'il mio');
      expect(service.teamFor(dir.path), hasLength(3));
      expect(service.missingSquad(dir.path), isEmpty);
    });

    test('a full team gets nobody else', () {
      File('${dir.path}/go.mod').writeAsStringSync('module x\n');
      for (var i = 0; i < ProjectAgentsService.maxTeam; i++) {
        service.save(dir.path, ProjectAgent(id: 'mio-$i', name: 'mio-$i'));
      }
      expect(service.missingSquad(dir.path), isEmpty);
    });
  });
}
