import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/ai_chat_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/providers/skill_catalog_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/services/context_audience.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_context.dart';
import 'package:brainiac_plus/features/ai_assistant/services/project_skills_service.dart';
import 'package:brainiac_plus/features/ai_assistant/services/skill_catalog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

ProjectSkill _skill(String name, String content) =>
    ProjectSkill(name: name, path: '/p/$name.md', content: content);

const _poster = McpPrompt(
  name: 'poster',
  description: 'Locandina vettoriale',
  arguments: [(name: 'title', required: true, description: null)],
);

void main() {
  test('project skills first, then MCP prompts as <server>:<prompt>', () {
    final entries = buildSkillCatalog(
      project: [
        _skill('zeta', 'Z'),
        _skill('poster-bar', '---\ndescription: Locandina A3\n---\nPassi'),
      ],
      prompts: [
        (server: 'vectorcraft', prompt: _poster),
        (server: 'vectorcraft', prompt: const McpPrompt(name: 'icon-set')),
      ],
    );
    expect(entries.map((e) => e.name), [
      'poster-bar',
      'zeta',
      'vectorcraft:icon-set',
      'vectorcraft:poster',
    ]);
    final poster = entries.last;
    expect(poster.origin, SkillOrigin.mcpPrompt);
    expect(poster.server, 'vectorcraft');
    expect(identical(poster.prompt, _poster), isTrue);
    expect(poster.description, 'Locandina vettoriale');
    expect(entries.first.origin, SkillOrigin.project);
    expect(entries.first.description, 'Locandina A3');
    expect(entries.first.skill!.body, 'Passi');
  });

  test('an empty link drops Craft prompts and keeps other servers', () {
    final entries = buildSkillCatalog(
      project: const [],
      prompts: [
        (server: 'vectorcraft', prompt: _poster),
        (server: 'github', prompt: const McpPrompt(name: 'review')),
      ],
      linkedCraftApps: const {},
    );
    expect(entries.map((e) => e.name), ['github:review']);
  });

  test('a linked Craft app keeps its prompts; null keeps every server', () {
    final prompts = [(server: 'vectorcraft', prompt: _poster)];
    expect(
      buildSkillCatalog(
        project: const [],
        prompts: prompts,
        linkedCraftApps: const {'vectorcraft'},
      ).single.name,
      'vectorcraft:poster',
    );
    expect(
      buildSkillCatalog(project: const [], prompts: prompts),
      hasLength(1),
    );
  });

  test('index: header, when, user_only, prompt; capped at 1500', () {
    final block = skillCatalogIndexBlock(
      buildSkillCatalog(
        project: [
          _skill(
            'poster-bar',
            '---\ndescription: Locandina A3 per eventi\n'
                'when: serata o concerto\n---\nPassi',
          ),
          _skill(
            'rilascio',
            '---\ndescription: Pubblica\nuser_only: true\n---\nx',
          ),
        ],
        prompts: [(server: 'vectorcraft', prompt: _poster)],
      ),
    );
    expect(block, startsWith(ProjectSkillsService.skillsIndexHeader));
    expect(
      block,
      contains(
        '- poster-bar: Locandina A3 per eventi — quando: serata o concerto',
      ),
    );
    expect(block, contains('- rilascio: Pubblica (solo su richiesta)'));
    expect(block, contains('- vectorcraft:poster: Locandina vettoriale'));
    expect(skillCatalogIndexBlock(const []), '');

    final many = skillCatalogIndexBlock(
      buildSkillCatalog(
        project: [
          for (var i = 0; i < 40; i++)
            _skill('skill-$i', 'descrizione ${'x' * 100}'),
        ],
        prompts: const [],
      ),
    );
    expect(many.length, lessThanOrEqualTo(1500));
    expect(many, endsWith('…[more skills omitted]'));
  });

  test('projectAssistantContext lists the prompts of linked apps', () {
    final dir = Directory.systemTemp.createTempSync('skill_catalog_');
    addTearDown(() => dir.deleteSync(recursive: true));
    Directory('${dir.path}/.brainiac').createSync();
    File(
      '${dir.path}/.brainiac/craft.json',
    ).writeAsStringSync('{"schema": 1, "apps": ["vectorcraft"]}');
    final prompts = [
      (server: 'vectorcraft', prompt: _poster),
      (server: 'photocraft', prompt: const McpPrompt(name: 'retouch')),
    ];
    final ctx = projectAssistantContext(dir.path, mcpPrompts: prompts);
    expect(ctx, contains('- vectorcraft:poster: Locandina vettoriale'));
    expect(ctx, isNot(contains('photocraft:retouch')));
    expect(
      projectAssistantContext(dir.path),
      isNot(contains('PROJECT SKILLS')),
    );
  });

  test('skillCatalogProvider: empty without a project, skills with one', () {
    final dir = Directory.systemTemp.createTempSync('skill_catalog_p_');
    addTearDown(() => dir.deleteSync(recursive: true));
    const ProjectSkillsService().save(dir.path, 'deploy', 'Rilascia');
    final container = ProviderContainer(
      overrides: [
        mcpConnectionProvider.overrideWith((ref) async => McpRegistry()),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(skillCatalogProvider), isEmpty);
    container.read(activeProjectProvider.notifier).state = dir.path;
    expect(container.read(skillCatalogProvider).single.name, 'deploy');
  });

  test('readers without the skill tool are not told to use it', () {
    final dir = Directory.systemTemp.createTempSync('skill_catalog_h_');
    addTearDown(() => dir.deleteSync(recursive: true));
    const ProjectSkillsService().save(dir.path, 'deploy', 'Rilascia');
    final agent = projectAssistantContext(dir.path);
    expect(agent, contains(ProjectSkillsService.skillsIndexHeader));
    for (final ctx in [
      projectAssistantContext(dir.path, skillTool: false),
      projectAssistantContext(dir.path, audience: ContextAudience.mcpClient),
    ]) {
      expect(ctx, contains('PROJECT SKILLS'));
      expect(ctx, contains('- deploy: Rilascia'));
      expect(ctx, isNot(contains('skill tool')));
    }
    expect(
      projectAssistantContext(dir.path, audience: ContextAudience.mcpClient),
      isNot(contains('/name')),
    );
  });

  test('a prompt line names its required arguments', () {
    final block = skillCatalogIndexBlock(
      buildSkillCatalog(
        project: const [],
        prompts: [
          (server: 'vectorcraft', prompt: _poster),
          (server: 'vectorcraft', prompt: const McpPrompt(name: 'export-set')),
        ],
      ),
    );
    expect(
      block,
      contains('- vectorcraft:poster: Locandina vettoriale (argomenti: title)'),
    );
    expect(
      block,
      contains('- vectorcraft:export-set: Prompt di vectorcraft\n'.trimRight()),
    );
    expect(block, isNot(contains('export-set: Prompt di vectorcraft (')));
  });
}
