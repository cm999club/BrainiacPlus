import '../../craft_apps/craft_context_block.dart';
import '../../craft_apps/project_craft_link.dart';
import '../mcp/mcp_client.dart';
import 'context_audience.dart';
import 'project_description_service.dart';
import 'project_identity_store.dart';
import 'project_memory_service.dart';
import 'project_rules_service.dart';
import 'project_skills_service.dart';
import 'project_plan_service.dart';
import 'skill_catalog.dart';
import '../../../core/project_recipes/catalogue.dart';
import '../../../core/project_recipes/recipe.dart';
import '../../../core/services/port_allocator.dart';
import '../../../core/services/project_manifest.dart';
import '../../../core/services/stack_detector.dart';
import '../../../core/supabase/supabase_context.dart';
import 'project_file_io.dart';

/// The user-authored context of a project, composed for injection into a
/// system prompt: description (WHAT the project is) → identity (HOW it looks)
/// → rules (HOW to work) → memory (WHAT we know) → skills index (WHICH
/// playbooks exist) → Craft apps (WHICH creative apps it uses) → plan. Only non-empty blocks appear; a project that
/// uses none of them contributes nothing to the prompt. Both the chat path
/// and the agent runner build on this one function, so the assistant can
/// never see different context depending on the door it came in through.
///
/// [audience] is who reads it: the MCP server composes it for an external
/// assistant, whose identity header points at the user, not at a tool only
/// the app's agent has ([ProjectIdentityStore.identityBlock]).
///
/// [mcpPrompts] are the prompts of the connected servers; the skills index
/// lists them next to the project's skills, Craft ones only for the apps
/// linked to this project ([projectSkillCatalog]). [skillTool] false = the
/// reader has no `skill` tool (the plain chat): the index header says so.
String projectAssistantContext(
  String projectPath, {
  ContextAudience audience = ContextAudience.app,
  List<({String server, McpPrompt prompt})> mcpPrompts = const [],
  bool skillTool = true,
}) {
  final blocks = <String>[
    const ProjectDescriptionService().descriptionBlock(projectPath),
    const ProjectIdentityStore().identityBlock(projectPath, audience: audience),
    const ProjectRulesService().projectRulesBlock(projectPath),
    const ProjectMemoryService().projectMemoryBlock(projectPath),
    skillCatalogIndexBlock(
      projectSkillCatalog(projectPath, mcpPrompts),
      reader: audience == ContextAudience.mcpClient
          ? SkillIndexReader.external
          : skillTool
          ? SkillIndexReader.agent
          : SkillIndexReader.chat,
    ),
    craftContextBlockFor(projectPath),
    supabaseContextBlock(projectPath),
    const ProjectPlanService().planBlock(projectPath),
    projectStackBlock(projectPath),
  ].where((b) => b.isNotEmpty);
  // Every loader already hides the tokens; this is the second layer.
  return scrubForModel(blocks.join('\n\n'));
}

/// The skills of [projectPath]: its own, then the prompts in [mcpPrompts]
/// of non-Craft servers and of the Craft apps linked to it.
List<SkillEntry> projectSkillCatalog(
  String projectPath,
  List<({String server, McpPrompt prompt})> mcpPrompts,
) => buildSkillCatalog(
  project: const ProjectSkillsService().list(projectPath),
  prompts: mcpPrompts,
  linkedCraftApps: const ProjectCraftLinkStore().read(projectPath).apps.toSet(),
);

/// What BrainiacPlus recognised a project to be built with, its
/// conventions and its commands — for a project the wizard did NOT make.
///
/// A wizard project has its recipe's notes in rules.md; an existing one had
/// nothing, and the agent guessed: `npm install` in a pnpm project, a
/// global `mvn` where only the wrapper works, the dev server started by
/// hand and left hanging. Empty when nothing is recognised, or when the
/// project comes from a catalogue recipe.
String projectStackBlock(String projectPath) {
  final manifest = ProjectManifest.load(projectPath);
  if (manifest != null && recipeById(manifest.recipe) != null) return '';
  final stack = detectStack(projectPath);
  if (stack == null || stack.notes.isEmpty) return '';
  // I comandi del manifest quando il progetto è stato adottato (la porta è
  // fissata lì), altrimenti quelli dello stack con la porta stabile.
  final port = stack.needsPort ? stablePortFor(projectPath) : null;
  final run = manifest?.run ?? fillPort(stack.run, port);
  final test = manifest?.test ?? stack.test;
  final verify = manifest?.verify ?? stack.verify;
  final b = StringBuffer()
    ..writeln(
      'PROJECT STACK (recognised by BrainiacPlus from the project files): '
      '${stack.title}.',
    )
    ..writeln(stack.notes);
  if (run != null) {
    b.writeln(
      stack.shape == RunShape.server
          ? '- run: `$run` — the app starts it from «Avvia»: never run it '
                'yourself, it would not return.'
          : '- run: `$run`',
    );
  }
  if (test != null) b.writeln('- test: `$test`');
  if (verify != null) b.writeln('- check: `$verify`');
  return b.toString().trimRight();
}

/// Il contesto della chat SENZA progetto attivo: prima era la stringa
/// vuota — la chat globale non sapeva né che giorno fosse né i fatti che
/// remember aveva già salvato nella sandbox. Funzione pura: chi chiama
/// passa i pezzi (orologio, memoria, recap), così i test non toccano
/// filesystem né orologio.
String globalAssistantContext({
  required DateTime now,
  required String memoryBlock,
  String? recapLine,
}) {
  String two(int v) => v.toString().padLeft(2, '0');
  final blocks = <String>[
    'OGGI: ${now.year}-${two(now.month)}-${two(now.day)}.',
    if (recapLine != null && recapLine.trim().isNotEmpty)
      'GIORNATA: ${recapLine.trim()}',
    memoryBlock,
  ].where((b) => b.isNotEmpty);
  return blocks.join('\n\n');
}
