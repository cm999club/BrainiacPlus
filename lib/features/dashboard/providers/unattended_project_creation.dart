import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/project_recipes/project_outcome.dart';
import '../../../core/project_recipes/recipe.dart';
import '../../../core/services/toolchain_probe.dart';
import '../../ai_assistant/services/projects_tool.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../controllers/projects_provider.dart';
import '../services/free_project_name.dart';
import 'project_creation_controller.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Crea un progetto senza il wizard: la stessa creazione (ricetta,
/// `.brainiac`, git, il controllo del progetto) su un controller suo, così
/// non si scontra con una creazione che la persona ha avviato a mano. La
/// usano lo strumento `projects create` della chat e il telefono
/// (`project.create`). [root] è una delle cartelle dei progetti (null = la
/// prima); un'altra cartella è rifiutata. [description] diventa il brief
/// (e la descrizione) del progetto.
///
/// Il telefono dice anche cosa si crea, come nel wizard: [outcome] con le
/// sue [choices], il nome che ha per la persona ([made]) e il `brief.md`
/// già composto ([brief]). [autoName]: il nome l'ha proposto l'app, quindi
/// se la cartella c'è già se ne prende uno libero. [agentBrief] mette in
/// coda l'agente appena il progetto c'è. [onState] segue la creazione.
Future<ScaffoldResult> createProjectUnattended(
  Ref ref, {
  required String name,
  required Recipe recipe,
  String? root,
  String description = '',
  List<String> craftApps = const [],
  ProjectOutcome? outcome,
  Map<String, String> choices = const {},
  String? made,
  String brief = '',
  bool autoName = false,
  String agentBrief = '',
  void Function(CreationState state)? onState,
}) async {
  final home = userHomeDir() ?? Directory.current.path;
  final roots = effectiveProjectRoots(
    home: home,
    extra: ref.read(extendedSettingsProvider).projectRoots,
  );
  // La sandbox dell'assistente è la prima radice: è dove l'utente si
  // aspetta di trovare ciò che l'assistente costruisce.
  final where = resolveCreationRoot(root, roots, home: home);
  if (where == null) {
    return ScaffoldResult(
      ok: false,
      message:
          '«$root» non è una cartella dei progetti. Usa una di: '
          '${roots.join(', ')}.',
    );
  }
  final creation = ProjectCreationController(
    probe: ref.read(toolchainProbeProvider),
    usedPorts: () => ref.read(usedProjectPortsProvider),
    enqueue: agentEnqueuer(ref),
    refusal: agentRefusal(ref),
  );
  if (onState != null) {
    creation.addListener(onState, fireImmediately: false);
  }
  await creation.start(
    CreationRequest(
      recipe: recipe,
      name: autoName ? freeTitle(where, name) : name,
      root: where,
      description: description,
      craftApps: craftApps,
      outcome: outcome?.id,
      choices: choices,
      made: made,
      brief: brief,
      agentBrief: agentBrief,
    ),
  );
  final s = creation.snapshot;
  creation.dispose();
  if (s.phase != CreationPhase.done || s.projectPath == null) {
    return ScaffoldResult(
      ok: false,
      message: createProjectFailureMessage(
        s.message ?? 'Creazione non riuscita.',
        partialPath: partialFolderLeft(
          s.projectPath,
          exists: (p) => Directory(p).existsSync(),
        ),
      ),
      missingTools: s.missingTools,
    );
  }
  ref.invalidate(workspaceProjectsProvider);
  return ScaffoldResult(
    ok: true,
    projectPath: s.projectPath,
    message: createdProjectMessage(
      name: s.projectName ?? name,
      recipeLabel: recipe.label,
      path: s.projectPath!,
      verifyOk: s.verifyOk,
      craftLinked: s.craftLinked,
      craftLinkFailed: s.craftLinkFailed,
      team: s.team,
    ),
  );
}
