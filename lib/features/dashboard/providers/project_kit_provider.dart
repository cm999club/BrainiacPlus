import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/project_recipes/app_type.dart';
import '../../../core/services/brand_apply/generators.dart';
import '../../../core/services/cloud/cloud_engine_store.dart';
import '../../../core/services/cloud/project_env_store.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/services/project_manifest.dart';
import '../../../core/supabase/io/supabase_cloud_store.dart';
import '../../../core/supabase/supabase_local.dart' show supabaseConfigNames;
import '../../ai_assistant/research/project_research_link.dart';
import '../../ai_assistant/research/project_sources_service.dart';
import '../../ai_assistant/services/project_agents_service.dart';
import '../../ai_assistant/services/project_description_service.dart';
import '../../ai_assistant/services/project_identity_service.dart';
import '../../ai_assistant/services/project_memory_service.dart';
import '../../ai_assistant/services/project_plan_service.dart';
import '../../ai_assistant/services/project_rules_model.dart';
import '../../ai_assistant/services/project_rules_service.dart';
import '../../ai_assistant/services/project_skills_service.dart';
import '../../craft_apps/craft_suite.dart' show craftAppById;
import '../../craft_apps/providers/project_craft_provider.dart';
import '../../settings/providers/cloud_engine_providers.dart';
import 'project_identity_provider.dart';

/// Where the database of a project lives, for the Kit's «Database» section:
/// null when the project has none.
enum KitDatabase { local, cloud }

/// What the Kit of a project says, at a glance: its identity and which of
/// its generators have fallen behind it, what the agent finds in the project
/// (description, plan, rules, skills, memory, team, sources), how the
/// project runs, and the services it uses.
class KitStatus {
  /// The saved identity; null when there is none — or the file is not one
  /// ([identityCorrupt] tells the two apart).
  final ProjectIdentity? identity;

  /// `.brainiac/identity.json` exists and is not an identity.
  final bool identityCorrupt;

  /// Why, when [identityCorrupt]: [ProjectIdentityStore.linkReason] for a
  /// symbolic link, else a file that does not parse.
  final String? identityCorruptReason;

  /// The project's description (its own, or its manifest's), trimmed.
  final String description;

  /// The rules in force (`.brainiac/rules.md`, or an adopted file): the ones
  /// switched off are left out.
  final List<String> rules;

  /// The steps of the plan; empty without one.
  final List<PlanStep> plan;

  /// The names of the project's skills, what its memory holds, the names of
  /// its agents and the titles of its sources.
  final List<String> skills;
  final List<String> notes;
  final List<String> agents;
  final List<String> sources;

  /// The title of the Gemini Notebook linked to the project; null without.
  final String? notebook;

  /// The services the project uses. Of the `.env` only the names: a value
  /// never gets here.
  final KitDatabase? database;
  final List<String> envNames;
  final List<String> craftApps;
  final ProjectCloudEngine? engine;

  /// The project's run command and port as its manifest holds them; null
  /// without a manifest, or when the manifest has none.
  final String? runCommand;
  final int? port;

  /// The manifest's kind, else the one the folder's files say.
  final ProjectKind kind;

  /// A project of files only, with nothing to start: the card leaves out the
  /// line about the command («Nessun comando di avvio» says nothing there).
  final bool madeOfFiles;

  /// Ids of the generators in the identity's ledger whose fingerprint is not
  /// the one the identity has now, among those that apply to the project:
  /// what «Riapplica» would write again.
  final List<String> staleGenerators;

  const KitStatus({
    this.identity,
    this.identityCorrupt = false,
    this.identityCorruptReason,
    this.description = '',
    this.rules = const [],
    this.plan = const [],
    this.skills = const [],
    this.notes = const [],
    this.agents = const [],
    this.sources = const [],
    this.notebook,
    this.database,
    this.envNames = const [],
    this.craftApps = const [],
    this.engine,
    this.runCommand,
    this.port,
    this.kind = ProjectKind.unknown,
    this.madeOfFiles = false,
    this.staleGenerators = const [],
  });

  bool get hasDescription => description.isNotEmpty;
  bool get hasRules => rules.isNotEmpty;

  /// Steps of the plan done, and in all; 0 and 0 without a plan.
  int get planDone => plan.where((s) => s.done).length;
  int get planTotal => plan.length;
}

/// The generators of [identity]'s ledger (`applied`) that are out of date: the
/// stored fingerprint differs from what the identity fingerprints to now, in
/// ledger order. Empty for an identity that has never been applied.
///
/// With [applicable], only those generators count: an entry left by a stack
/// the project no longer has (a recipe swapped) is not stale — «Riapplica»
/// could not write it — and the next Applica drops it.
List<String> staleGeneratorsOf(
  ProjectIdentity identity, {
  Set<String>? applicable,
}) => [
  for (final entry in identity.applied.entries)
    if ((applicable == null || applicable.contains(entry.key)) &&
        entry.value != identity.fingerprintFor(entry.key))
      entry.key,
];

/// The disk reads behind [kitStatusProvider]. A seam: tests swap it for one
/// that counts, to show the card reads once and never in `build`.
class KitSources {
  const KitSources();

  String description(String projectPath) =>
      const ProjectDescriptionService().read(projectPath).trim();

  /// The rules in force; for a file with no list, its lines.
  List<String> rules(String projectPath) {
    final text = const ProjectRulesService().resolve(projectPath).content;
    final rules = RulesDoc.parse(text).rules;
    if (rules.isNotEmpty) {
      return [
        for (final r in rules)
          if (r.enabled) r.text,
      ];
    }
    return _lines(text);
  }

  List<String> skills(String projectPath) => [
    for (final s in const ProjectSkillsService().list(projectPath)) s.name,
  ];

  /// What the memory holds, without the bullets and the dates.
  List<String> notes(String projectPath) => [
    for (final line in _lines(const ProjectMemoryService().read(projectPath)))
      line.replaceFirst(_noteMark, ''),
  ];

  List<String> agents(String projectPath) => [
    for (final a in const ProjectAgentsService().list(projectPath)) a.name,
  ];

  List<String> sources(String projectPath) => [
    for (final s in const ProjectSourcesService().list(projectPath))
      s.title.trim().isEmpty ? s.url : s.title.trim(),
  ];

  /// The notebook the project is linked to, as its file says: Google is not
  /// asked.
  String? notebook(String projectPath) {
    final link = const ProjectResearchLinkService().read(projectPath);
    if (link == null) return null;
    final title = link.notebookTitle.trim();
    return title.isEmpty ? link.notebookId : title;
  }

  /// A cloud project chosen by the person wins over the files of a local one.
  KitDatabase? database(String projectPath) {
    if (const SupabaseCloudStore().read(projectPath) != null) {
      return KitDatabase.cloud;
    }
    final local = supabaseConfigNames.any(
      (name) => File(p.join(projectPath, name)).existsSync(),
    );
    return local ? KitDatabase.local : null;
  }

  /// The names in the project's `.env`, never a value. A link is not
  /// followed, as the panel does not.
  List<String> envNames(String projectPath) {
    final path = projectEnvFile(projectPath).path;
    if (FileSystemEntity.isLinkSync(path)) return const [];
    return {
      for (final e in readProjectEnvSync(projectPath).entries) e.name,
    }.toList();
  }

  static final _noteMark = RegExp(r'^[-*]\s+(\[\d{4}-\d{2}-\d{2}\]\s*)?');

  /// The lines that say something: no blanks, no titles.
  static List<String> _lines(String text) => [
    for (final line in text.split('\n'))
      if (line.trim().isNotEmpty && !line.trimLeft().startsWith('#'))
        line.trim(),
  ];

  PlanChecklist? plan(String projectPath) =>
      const ProjectPlanService().load(projectPath);

  ProjectManifest? manifest(String projectPath) =>
      ProjectManifest.load(projectPath);

  ProjectKind kindOf(String projectPath) => detectProjectKind(projectPath);

  /// The ids of the Kit's generators that apply to the project.
  Set<String> generatorIds(String projectPath) => {
    for (final g in brandGeneratorsFor(projectPath)) g.id,
  };
}

final kitSourcesProvider = Provider<KitSources>((ref) => const KitSources());

/// The status of the project at the given absolute path, for its Kit card.
///
/// The files are read here, once, and not again until someone invalidates
/// it: the screen on `_refreshProject`, when a run ends and when a panel
/// saves. A card in `build` asks nothing of the disk. The reads are
/// synchronous, like every service of the project's files, so the value is
/// there on the first frame: no skeleton flash.
///
/// The identity alone is not read here: it is the state
/// `projectIdentityProvider` already holds (the header, the first-steps card
/// and the panels read the same), so the card follows a save of the Identità
/// panel on the next frame and `identity.json` is not read a second time.
final kitStatusProvider = FutureProvider.autoDispose.family<KitStatus, String>((
  ref,
  path,
) {
  final identity = ref.watch(projectIdentityProvider(path));
  final corrupt = ref.watch(projectIdentityCorruptProvider(path));
  final reason = ref.watch(projectIdentityCorruptReasonProvider(path));
  // Two more states the app already holds: they follow their panels alone.
  final craft = ref.watch(projectCraftProvider(path));
  final engine = ref.watch(projectCloudEngineProvider(path));
  final sources = ref.read(kitSourcesProvider);

  final plan = sources.plan(path);
  final manifest = sources.manifest(path);
  return KitStatus(
    identity: identity,
    identityCorrupt: corrupt,
    identityCorruptReason: reason,
    description: sources.description(path),
    rules: sources.rules(path),
    plan: plan?.steps ?? const [],
    skills: sources.skills(path),
    notes: sources.notes(path),
    agents: sources.agents(path),
    sources: sources.sources(path),
    notebook: sources.notebook(path),
    database: sources.database(path),
    envNames: sources.envNames(path),
    craftApps: [
      for (final id in craft.apps) craftAppById(id)?.name ?? id,
      ...craft.unknown,
    ],
    engine: engine,
    runCommand: manifest?.run,
    port: manifest?.port,
    kind: manifest?.kind ?? sources.kindOf(path),
    madeOfFiles: manifest?.type == AppType.creative.name,
    staleGenerators: identity == null || identity.applied.isEmpty
        ? const []
        : staleGeneratorsOf(identity, applicable: sources.generatorIds(path)),
  );
});
