/// One list of every skill a conversation can use (spec 2026-11-05, D9):
/// the project's own playbooks (`.brainiac/skills/<slug>.md`) and the
/// prompts of connected MCP servers, named `<server>:<prompt>`
/// (`vectorcraft:poster`). The index in the system prompt, the `skill` tool
/// and the composer's `/` menu all read from here. Dart puro.
library;

import '../../craft_apps/craft_suite.dart';
import '../mcp/mcp_client.dart';
import 'project_skills_service.dart';

enum SkillOrigin { project, mcpPrompt }

class SkillEntry {
  /// `poster-bar` for a project skill, `vectorcraft:poster` for a prompt.
  final String name;
  final String description;
  final String? when;
  final SkillOrigin origin;

  /// Only the person may invoke it; the `skill` tool refuses it.
  final bool userOnly;

  /// The server's slug, for a prompt.
  final String? server;
  final McpPrompt? prompt;

  /// The file, for a project skill.
  final ProjectSkill? skill;

  const SkillEntry({
    required this.name,
    required this.description,
    required this.origin,
    this.when,
    this.userOnly = false,
    this.server,
    this.prompt,
    this.skill,
  });

  factory SkillEntry.fromProject(ProjectSkill skill) => SkillEntry(
    name: skill.name,
    description: skill.description,
    when: skill.meta.when,
    origin: SkillOrigin.project,
    userOnly: skill.meta.userOnly,
    skill: skill,
  );

  factory SkillEntry.fromPrompt(String server, McpPrompt prompt) => SkillEntry(
    name: '$server:${prompt.name}',
    description: prompt.description ?? 'Prompt di $server',
    origin: SkillOrigin.mcpPrompt,
    server: server,
    prompt: prompt,
  );
}

final Set<String> _suiteIds = {for (final a in craftSuite) a.id};

/// Project skills first (by name), then prompts (by full name). A prompt of
/// a Craft app enters only when [linkedCraftApps] is null (no filter) or
/// holds that app; prompts of other servers are always kept.
List<SkillEntry> buildSkillCatalog({
  required List<ProjectSkill> project,
  required List<({String server, McpPrompt prompt})> prompts,
  Set<String>? linkedCraftApps,
}) {
  final own = [for (final s in project) SkillEntry.fromProject(s)]
    ..sort((a, b) => a.name.compareTo(b.name));
  final fromServers = [
    for (final p in prompts)
      if (linkedCraftApps == null ||
          !_suiteIds.contains(p.server) ||
          linkedCraftApps.contains(p.server))
        SkillEntry.fromPrompt(p.server, p.prompt),
  ]..sort((a, b) => a.name.compareTo(b.name));
  return [...own, ...fromServers];
}

const String _omitted = '…[more skills omitted]';

/// Who reads the index: the agent has the `skill` tool; the plain chat has
/// only the person's `/name`; an assistant outside the app has neither.
enum SkillIndexReader { agent, chat, external }

/// The header for a reader without the `skill` tool.
const String chatSkillsIndexHeader =
    'PROJECT SKILLS (the user can type /name to use one; suggest one by '
    'name when it fits):';
const String externalSkillsIndexHeader =
    'PROJECT SKILLS (reusable playbooks the user keeps in BrainiacPlus — '
    'suggest one by name when it fits the task):';

/// The index the system prompt carries: header, then one line per entry,
/// never longer than [ProjectSkillsService.maxIndexChars]. Empty when there
/// is nothing to list. The header names only what [reader] can do.
String skillCatalogIndexBlock(
  List<SkillEntry> entries, {
  SkillIndexReader reader = SkillIndexReader.agent,
}) {
  if (entries.isEmpty) return '';
  const max = ProjectSkillsService.maxIndexChars;
  final buf = StringBuffer(switch (reader) {
    SkillIndexReader.agent => ProjectSkillsService.skillsIndexHeader,
    SkillIndexReader.chat => chatSkillsIndexHeader,
    SkillIndexReader.external => externalSkillsIndexHeader,
  });
  for (final e in entries) {
    final line =
        '\n${ProjectSkillsService.skillIndexLine(name: e.name, description: e.description, when: e.when, userOnly: e.userOnly, arguments: e.prompt?.requiredArguments ?? const [])}';
    if (buf.length + line.length + 1 + _omitted.length > max) {
      buf.write('\n$_omitted');
      break;
    }
    buf.write(line);
  }
  return buf.toString();
}
