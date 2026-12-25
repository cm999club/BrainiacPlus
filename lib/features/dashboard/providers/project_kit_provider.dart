import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/project_recipes/app_type.dart';
import '../../../core/services/brand_apply/generators.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/services/project_manifest.dart';
import '../../ai_assistant/services/project_description_service.dart';
import '../../ai_assistant/services/project_identity_service.dart';
import '../../ai_assistant/services/project_plan_service.dart';
import '../../ai_assistant/services/project_rules_service.dart';
import 'project_identity_provider.dart';

/// What the Kit card of a project says, at a glance: its identity and how far
/// the description, the rules and the plan have got, how it runs, and which
/// generators of the Kit have fallen behind the identity.
class KitStatus {
  /// The saved identity; null when there is none — or the file is not one
  /// ([identityCorrupt] tells the two apart).
  final ProjectIdentity? identity;

  /// `.brainiac/identity.json` exists and is not an identity.
  final bool identityCorrupt;

  /// Why, when [identityCorrupt]: [ProjectIdentityStore.linkReason] for a
  /// symbolic link, else a file that does not parse.
  final String? identityCorruptReason;

  /// The project has a description (its own, or its manifest's).
  final bool hasDescription;

  /// The project has rules (`.brainiac/rules.md`, or an adopted file).
  final bool hasRules;

  /// Steps of the plan done, and in all; 0 and 0 without a plan.
  final int planDone;
  final int planTotal;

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
    this.hasDescription = false,
    this.hasRules = false,
    this.planDone = 0,
    this.planTotal = 0,
    this.runCommand,
    this.port,
    this.kind = ProjectKind.unknown,
    this.madeOfFiles = false,
    this.staleGenerators = const [],
  });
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

/// The disk reads behind [kitStatusProvider] — description, rules, plan and
/// manifest of a project, and its kind. A seam: tests swap it for one that
/// counts, to show the card reads once and never in `build`.
class KitSources {
  const KitSources();

  bool hasDescription(String projectPath) =>
      const ProjectDescriptionService().read(projectPath).trim().isNotEmpty;

  bool hasRules(String projectPath) => const ProjectRulesService()
      .resolve(projectPath)
      .content
      .trim()
      .isNotEmpty;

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
  final sources = ref.read(kitSourcesProvider);

  final plan = sources.plan(path);
  final manifest = sources.manifest(path);
  return KitStatus(
    identity: identity,
    identityCorrupt: corrupt,
    identityCorruptReason: reason,
    hasDescription: sources.hasDescription(path),
    hasRules: sources.hasRules(path),
    planDone: plan?.doneCount ?? 0,
    planTotal: plan?.steps.length ?? 0,
    runCommand: manifest?.run,
    port: manifest?.port,
    kind: manifest?.kind ?? sources.kindOf(path),
    madeOfFiles:
        manifest?.type == AppType.creative.name && manifest?.run == null,
    staleGenerators: identity == null || identity.applied.isEmpty
        ? const []
        : staleGeneratorsOf(identity, applicable: sources.generatorIds(path)),
  );
});
