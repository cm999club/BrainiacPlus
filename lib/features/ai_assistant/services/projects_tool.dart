import '../../../core/project_recipes/catalogue.dart';
import '../../../core/project_recipes/recipe.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/services/toolchain_probe.dart';
import '../../craft_apps/craft_suite.dart';
import '../../dashboard/services/workspace_scanner.dart';

/// L'esito della risoluzione di un nome di progetto.
///
/// L'ambiguità è un errore, non una scelta: un agente che indovina quale dei
/// tuoi progetti aprire poi ci scrive dentro.
sealed class ProjectMatch {
  const ProjectMatch();
}

class ProjectFound extends ProjectMatch {
  final WorkspaceProject project;
  const ProjectFound(this.project);
}

class ProjectAmbiguous extends ProjectMatch {
  final List<WorkspaceProject> candidates;
  const ProjectAmbiguous(this.candidates);
}

class ProjectNotFound extends ProjectMatch {
  const ProjectNotFound();
}

/// Risolve [query] su [projects]: match esatto, poi case-insensitive, poi
/// prefisso. Due candidati allo stesso livello = ambiguo.
ProjectMatch resolveProject(String query, List<WorkspaceProject> projects) {
  final q = query.trim();
  if (q.isEmpty) return const ProjectNotFound();

  final exact = projects.where((p) => p.name == q).toList();
  if (exact.length == 1) return ProjectFound(exact.single);
  if (exact.length > 1) return ProjectAmbiguous(exact);

  final lower = q.toLowerCase();
  final ci = projects.where((p) => p.name.toLowerCase() == lower).toList();
  if (ci.length == 1) return ProjectFound(ci.single);
  if (ci.length > 1) return ProjectAmbiguous(ci);

  final prefix = projects
      .where((p) => p.name.toLowerCase().startsWith(lower))
      .toList();
  if (prefix.length == 1) return ProjectFound(prefix.single);
  if (prefix.length > 1) return ProjectAmbiguous(prefix);

  return const ProjectNotFound();
}

/// L'elenco dei progetti come lo legge il modello.
String formatProjectList(List<WorkspaceProject> projects) {
  if (projects.isEmpty) {
    // Una frase, non un elenco vuoto: il modello interpreterebbe il nulla
    // come «l'utente non ha progetti», che è un'affermazione diversa.
    return 'Nessun progetto trovato nelle cartelle configurate. '
        'Si può crearne uno con {"tool":"projects","action":"create",...}.';
  }
  final buf = StringBuffer('Progetti (${projects.length}):\n');
  for (final p in projects) {
    buf.writeln(
      '• ${p.name} [${p.kind.label}] — ${p.path}'
      '${p.description == null ? '' : '\n  ${p.description}'}',
    );
  }
  return buf.toString().trimRight();
}

/// Il toolchain da una parola del modello («flutter», «node», «c++»…).
ProjectKind? kindFromWord(String? word) {
  final w = word?.trim().toLowerCase();
  if (w == null || w.isEmpty) return null;
  return switch (w) {
    'flutter' => ProjectKind.flutter,
    'dart' => ProjectKind.dart,
    'node' || 'nodejs' || 'js' || 'javascript' => ProjectKind.node,
    'python' || 'py' => ProjectKind.python,
    'go' || 'golang' => ProjectKind.go,
    'rust' => ProjectKind.rust,
    'blood' => ProjectKind.blood,
    'c' || 'c++' || 'cpp' || 'c/c++' => ProjectKind.cpp,
    'java' => ProjectKind.java,
    'asm' || 'assembly' || 'nasm' => ProjectKind.asm,
    'web' || 'html' || 'sito' || 'site' || 'static' => ProjectKind.web,
    // «Qualsiasi cosa»: le parole con cui la si chiede davvero.
    'generic' ||
    'generico' ||
    'vuoto' ||
    'empty' ||
    'qualsiasi' ||
    'misc' ||
    'note' ||
    'notes' ||
    'docs' => ProjectKind.generic,
    _ => null,
  };
}

/// What `projects create` builds: the catalogue recipe named by [recipeId]
/// (visible ones only), else the toolchain's plain skeleton for
/// [toolchain]. Returns the recipe, or the reason none fits — listing the
/// ids, derived from the catalogue so the model never reads a stale list.
({Recipe? recipe, String? error}) resolveCreateRecipe({
  String? recipeId,
  String? toolchain,
}) {
  final ids = [
    for (final r in recipeCatalogue)
      if (!r.hidden) r.id,
  ].join(', ');
  final id = recipeId?.trim() ?? '';
  if (id.isNotEmpty) {
    final r = recipeById(id);
    if (r == null || r.hidden) {
      return (recipe: null, error: 'Unknown "recipe" «$id». Use one of: $ids.');
    }
    return (recipe: r, error: null);
  }
  final kind = kindFromWord(toolchain);
  final legacy = switch (kind) {
    null => null,
    // One recipe only, so no bare skeleton beside it.
    ProjectKind.blood => recipeById('cli.blood'),
    _ => recipeById('legacy.${kind.name}'),
  };
  if (legacy == null) {
    return (
      recipe: null,
      error:
          'Missing "recipe" (preferred: $ids) or "toolchain" (flutter, dart, '
          'node, python, go, rust, cpp, java, asm, web, generic).',
    );
  }
  return (recipe: legacy, error: null);
}

/// The folder a chat-created project goes in: [root] when it is one of
/// the configured project [roots] («~/» expanded, trailing «/» ignored),
/// the first root when none is asked. Null for any other folder: the
/// model doesn't get to scatter projects around the disk.
String? resolveCreationRoot(
  String? root,
  List<String> roots, {
  required String home,
}) {
  var r = root?.trim() ?? '';
  if (r.isEmpty) return roots.isEmpty ? null : roots.first;
  if (r == '~') r = home;
  if (r.startsWith('~/')) r = '$home${r.substring(1)}';
  while (r.length > 1 && r.endsWith('/')) {
    r = r.substring(0, r.length - 1);
  }
  return roots.contains(r) ? r : null;
}

/// The ArtCraft apps a `projects create` links: [raw] (ids separated by
/// commas or spaces) when given, else the [recipe]'s own. Only apps of the
/// suite, each once; anything else — the launcher too — is [unknown], said
/// back to the model instead of failing the creation. When nothing in [raw]
/// is an app (a typo), the recipe's own apps stay: a typo must not empty
/// an «Identità visiva».
({List<String> apps, List<String> unknown}) resolveCreateCraftApps(
  String? raw,
  Recipe recipe,
) {
  final words = (raw ?? '')
      .split(RegExp(r'[\s,;]+'))
      .map((w) => w.trim().toLowerCase())
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return (apps: [...recipe.craftApps], unknown: const []);
  final apps = <String>[];
  final unknown = <String>[];
  for (final w in words) {
    final app = craftAppById(w);
    final target = app != null && app.kind == CraftAppKind.app ? apps : unknown;
    if (!target.contains(w)) target.add(w);
  }
  return (apps: apps.isEmpty ? [...recipe.craftApps] : apps, unknown: unknown);
}

/// What a successful `projects create` tells the model: where the project
/// is, a red first check, and the ArtCraft apps really linked — or that
/// they are not, when `.brainiac/craft.json` could not be written.
String createdProjectMessage({
  required String name,
  required String recipeLabel,
  required String path,
  bool? verifyOk,
  List<String> craftLinked = const [],
  bool craftLinkFailed = false,
  List<String> team = const [],
}) {
  final names = [for (final id in craftLinked) craftAppById(id)?.name ?? id];
  return 'Creato $name ($recipeLabel) in $path.'
      '${verifyOk == false ? ' Attenzione: la sua verifica iniziale non passa.' : ''}'
      '${team.isEmpty ? '' : ' Squadra di sottoagenti: ${team.join(', ')}.'}'
      '${names.isEmpty ? '' : ' App collegate: ${names.join(', ')}.'}'
      '${craftLinkFailed ? ' Attenzione: non ho potuto scrivere '
                '.brainiac/craft.json, le app non sono collegate: si collegano '
                'dalla card «App creative».' : ''}';
}

/// What `projects create` reports back to the model.
class ScaffoldResult {
  final bool ok;
  final String message;
  final String? projectPath;

  /// The tools (ids) the machine lacks, when that is why it failed.
  final List<String> missingTools;

  const ScaffoldResult({
    required this.ok,
    required this.message,
    this.projectPath,
    this.missingTools = const [],
  });
}

/// The folder a failed `projects create` left on disk, or null when it left
/// none. The creation sets its path as soon as the plan is made, before any
/// file is written, so the path counts only when [exists] confirms it is there.
String? partialFolderLeft(
  String? projectPath, {
  required bool Function(String path) exists,
}) {
  if (projectPath == null || !exists(projectPath)) return null;
  return projectPath;
}

/// The text of a failed `projects create`. When the creation had already
/// written the folder ([partialPath]), it says so: that folder is left on
/// disk, and the user has to know what to remove before retrying. A message
/// that already names it is returned as it is.
String createProjectFailureMessage(String message, {String? partialPath}) {
  if (partialPath == null || message.contains(partialPath)) return message;
  return '$message La cartella parziale è in $partialPath: è rimasta sul '
      'disco e va rimossa prima di riprovare con lo stesso nome.';
}

/// What to add to a failed `projects create` so the model can act on the
/// missing tools: the apt packages that bring them, and how to install them.
/// When apt can't give one of them, the way is the wizard's own button, which
/// knows how each tool installs on this computer. Null with no missing tool.
String? missingToolsNote(Iterable<String> missingToolIds) {
  final ids = missingToolIds.toList();
  if (ids.isEmpty) return null;
  final packages = aptPackagesFor(ids);
  if (packages == null) {
    return 'The package tool cannot install ${ids.join(', ')}. Tell the user '
        'to install what is missing from the new-project wizard (Ctrl+N) or '
        'from Connessioni → «Dipendenze», where BrainiacPlus does it with one '
        'click. Then retry projects create.';
  }
  return 'apt: ${packages.join(' ')}. Install them with the package tool, '
      'one call per package (the user confirms and authenticates each): '
      '{"tool":"package","action":"install","name":"${packages.first}"}. '
      'Or tell the user to press «Installa» in the new-project wizard '
      '(Ctrl+N), which installs them all in one step. Then retry '
      'projects create.';
}
