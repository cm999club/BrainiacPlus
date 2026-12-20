import 'dart:io';

import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_view_settings_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_field.dart';
import 'package:brainiac_plus/features/ai_assistant/research/context_proposal.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_research_link.dart';
import 'package:brainiac_plus/features/ai_assistant/research/project_sources_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_agents_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_file_io.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_skills_service.dart';
import 'package:brainiac_plus/features/dashboard/models/workspace_layout.dart';
import 'package:flutter_test/flutter_test.dart';

/// The final review's probe: with `.brainiac/project.json` linked to the age
/// key, a save replaced the key with JSON. Every writer of `<project>/.brainiac`
/// must refuse a planted link, and leave its target as it was.
void main() {
  late String? Function() previousHome;
  late Directory base;
  late Directory project;
  late File key;
  const keyText = 'AGE-SECRET-KEY-FAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKE\n';

  void plant(String rel) {
    final link = Link('${project.path}/.brainiac/$rel');
    Directory(link.parent.path).createSync(recursive: true);
    link.createSync(key.path);
  }

  setUp(() {
    base = Directory.systemTemp.createTempSync('bk_writers');
    final home = Directory('${base.path}/home')..createSync();
    previousHome = appHomeDir;
    appHomeDir = () => home.path;
    Directory('${home.path}/.brainiac/env_vault').createSync(recursive: true);
    key = File('${home.path}/.brainiac/env_vault/key.txt')
      ..writeAsStringSync(keyText);
    project = Directory('${home.path}/sviluppo/p')..createSync(recursive: true);
  });

  tearDown(() {
    appHomeDir = previousHome;
    base.deleteSync(recursive: true);
  });

  void untouched() => expect(key.readAsStringSync(), keyText);

  test('workspace.json', () {
    plant('workspace.json');
    final store = WorkspaceLayoutStore(project.path);
    store.save(WorkspaceLayout.empty);
    store.flush();
    untouched();
  });

  test('graph.json', () async {
    plant('graph.json');
    final store = ProjectGraphViewSettingsStore(project.path);
    await expectLater(store.write({'a': 1}), throwsA(anything));
    untouched();
  });

  test('project.json', () {
    plant('project.json');
    const m = ProjectManifest(type: 'app', recipe: 'x', kind: ProjectKind.dart);
    expect(() => m.save(project.path), throwsA(isA<ProjectFileWriteRefused>()));
    untouched();
  });

  test('research.json', () {
    plant('research.json');
    final ok = const ProjectResearchLinkService().save(
      project.path,
      const ResearchLink(
        notebookId: '12345678-1234-1234-1234-123456789012',
        notebookTitle: 't',
      ),
    );
    expect(ok, isFalse);
    untouched();
  });

  test('agents/<id>.md', () {
    plant('agents/ana.md');
    final r = const ProjectAgentsService().save(
      project.path,
      const ProjectAgent(id: 'ana', name: 'ana'),
    );
    expect(r, AgentSaveOutcome.writeFailed);
    untouched();
  });

  test('proposals/<id>.json', () {
    plant('proposals/p1.json');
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
    untouched();
  });

  test('sources.json', () {
    plant('sources.json');
    const ProjectSourcesService().addAll(project.path, const [
      SourceDraft(url: 'https://a.example', title: 't', provider: 'manual'),
    ]);
    untouched();
  });

  test('a linked .brainiac folder is refused too', () {
    Link('${project.path}/.brainiac').createSync(key.parent.path);
    const m = ProjectManifest(type: 'app', recipe: 'x', kind: ProjectKind.dart);
    expect(() => m.save(project.path), throwsA(isA<ProjectFileWriteRefused>()));
    expect(File('${key.parent.path}/project.json').existsSync(), isFalse);
    untouched();
  });

  ContextProposal proposal(String id) => ContextProposal(
    id: id,
    field: ContextField.rules,
    origin: ProposalOrigin.agent,
    createdAt: DateTime(2026, 11, 24),
    baseContent: '',
    content: 'x',
    rationale: 'y',
    sourceIds: const [],
  );

  // Final review, M29: a nested write (agents/, skills/, proposals/) checked
  // only its own folder, which is a real one inside a linked `.brainiac`, and
  // landed where the link points. The probe linked `.brainiac` to a stand-in
  // of Claude Code's `~/.claude`, whose `agents/<slug>.md` a save replaced.
  group('a .brainiac linked out of the project', () {
    late Directory claude;
    late File claudeAgent;
    const claudeAgentText = 'name: agente-uno\nil subagente di Claude Code\n';

    setUp(() {
      claude = Directory('${base.path}/home/.claude')..createSync();
      claudeAgent = File('${claude.path}/agents/agente-uno.md')
        ..createSync(recursive: true)
        ..writeAsStringSync(claudeAgentText);
      Directory('${claude.path}/proposals').createSync();
      // No `skills/` there: a refused save must not make it either.
      Link('${project.path}/.brainiac').createSync('../../.claude');
    });

    /// Everything under the stand-in folder, files with their text.
    Map<String, String> standIn() => {
      for (final e in claude.listSync(recursive: true, followLinks: false))
        e.path: e is File ? e.readAsStringSync() : '<${e.runtimeType}>',
    };

    test('agents/<slug>.md, through ProjectAgentsService', () {
      final before = standIn();
      final r = const ProjectAgentsService().save(
        project.path,
        const ProjectAgent(id: 'agente-uno', name: 'agente uno'),
      );
      expect(r, AgentSaveOutcome.writeFailed);
      expect(standIn(), before);
      expect(claudeAgent.readAsStringSync(), claudeAgentText);
    });

    test('skills/<slug>.md, through ProjectSkillsService', () {
      final before = standIn();
      final r = const ProjectSkillsService().save(
        project.path,
        'mia skill',
        'corpo della skill',
      );
      expect(r, SkillSaveOutcome.writeFailed);
      expect(standIn(), before);
      expect(Directory('${claude.path}/skills').existsSync(), isFalse);
    });

    test('proposals/<id>.json, through ProjectProposalsService', () {
      final before = standIn();
      final ok = const ProjectProposalsService().save(
        project.path,
        proposal('prop-1'),
      );
      expect(ok, isFalse);
      expect(standIn(), before);
    });
  });

  test('a folder linked between the file and .brainiac is refused before '
      'anything is made', () {
    final outside = Directory('${base.path}/fuori')..createSync();
    Directory('${project.path}/.brainiac').createSync();
    Link('${project.path}/.brainiac/identity').createSync(outside.path);
    expect(
      () => writeBookkeepingBytes(
        '${project.path}/.brainiac/identity/logos/a.png',
        const [1, 2, 3],
      ),
      throwsA(isA<ProjectFileWriteRefused>()),
    );
    expect(outside.listSync(), isEmpty);
  });

  test('without a link the three writers still save', () {
    expect(
      const ProjectAgentsService().save(
        project.path,
        const ProjectAgent(id: 'ana', name: 'ana'),
      ),
      AgentSaveOutcome.saved,
    );
    expect(
      const ProjectSkillsService().save(project.path, 'mia skill', 'corpo'),
      SkillSaveOutcome.saved,
    );
    expect(
      const ProjectProposalsService().save(project.path, proposal('p1')),
      isTrue,
    );
    final b = '${project.path}/.brainiac';
    expect(File('$b/agents/ana.md').existsSync(), isTrue);
    expect(File('$b/skills/mia-skill.md').readAsStringSync(), 'corpo');
    expect(File('$b/proposals/p1.json').existsSync(), isTrue);
  });

  test('a project reached through a link above .brainiac still saves', () {
    final viaLink = '${base.path}/home/progetti';
    Link(viaLink).createSync('${base.path}/home/sviluppo');
    expect(
      const ProjectSkillsService().save('$viaLink/p', 'mia skill', 'corpo'),
      SkillSaveOutcome.saved,
    );
    expect(
      File('${project.path}/.brainiac/skills/mia-skill.md').readAsStringSync(),
      'corpo',
    );
  });
}
