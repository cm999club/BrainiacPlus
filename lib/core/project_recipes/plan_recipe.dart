import 'package:path/path.dart' as p;

import 'recipe.dart';

/// One step ready to run: argv with placeholders filled, absolute cwd.
class PlannedStep {
  final List<String> argv;
  final String cwd;
  final Duration timeout;
  final bool network;

  const PlannedStep(this.argv, this.cwd, this.timeout, this.network);

  /// For the summary and «Copia comandi»: each element shell-quoted when it
  /// needs to be, so what is shown can be pasted and runs the same.
  String get display => argv.map(_quoteIfNeeded).join(' ');
}

String _quoteIfNeeded(String a) =>
    RegExp(r'^[A-Za-z0-9_@%+=:,./-]+$').hasMatch(a)
    ? a
    : "'${a.replaceAll("'", r"'\''")}'";

/// The dry run of a recipe — exactly what creating the project will do,
/// shown in the wizard's summary before anything happens.
class RecipePlan {
  final Recipe recipe;
  final String targetPath;
  final List<PlannedStep> steps;
  final Map<String, String> files;
  final int? port;

  /// Relative paths removed after the steps (see [Recipe.removeAfter]).
  final List<String> removeAfter;

  const RecipePlan({
    required this.recipe,
    required this.targetPath,
    required this.steps,
    required this.files,
    this.port,
    this.removeAfter = const [],
  });

  bool get usesNetwork => steps.any((s) => s.network);

  /// The recipe's command templates with `{port}` filled.
  /// The project's folder name: [a-z0-9_] by construction, so safe to put
  /// in a shell command as is.
  String get slug => p.basename(targetPath);

  /// A recipe's run/build/test/verify/clean with its placeholders filled.
  String? command(String? template) => template
      ?.replaceAll('{port}', port == null ? '' : '$port')
      .replaceAll('{slug}', slug);
}

class RecipePlanError implements Exception {
  final String message;
  const RecipePlanError(this.message);
  @override
  String toString() => 'RecipePlanError: $message';
}

/// Whether [slug] is a folder name a recipe may put in a shell command:
/// lowercase letters, digits and underscores, starting with a letter, at
/// most 64 characters. Nothing a shell reads as syntax gets through — the
/// wizard makes the folder from it, and «Ripristina dalla ricetta» fills
/// `{slug}` from an existing folder's name, which nobody validated.
bool isValidRecipeSlug(String slug) =>
    RegExp(r'^[a-z][a-z0-9_]{0,63}$').hasMatch(slug);

/// Fills [recipe] for project [slug] under [root]. Pure: no filesystem,
/// no process. Throws [RecipePlanError] for a recipe that breaks the
/// catalogue's rules (a placeholder inside an argument, a file escaping the
/// project folder) — the invariant test runs every recipe through here.
RecipePlan planRecipe(
  Recipe recipe, {
  required String slug,
  required String root,
  String name = '',
  String description = '',
  int? port,
  List<String>? craftApps,
  String? made,
  String? brief,
}) {
  if (!isValidRecipeSlug(slug)) {
    throw RecipePlanError('nome di cartella non valido: «$slug»');
  }
  if (recipe.needsPort && port == null) {
    throw RecipePlanError('${recipe.id} ha bisogno di una porta');
  }
  // Joined as the system does when it lists [root]: the project's chats and
  // threads are found by this path, and the project list opens it with that.
  final dir = p.join(root, slug);
  final values = {
    '{slug}': slug,
    '{dir}': dir,
    '{name}': name.isEmpty ? slug : name,
    '{port}': port == null ? '' : '$port',
  };
  final steps = <PlannedStep>[];
  for (final step in recipe.steps) {
    final argv = <String>[];
    for (final a in step.argv) {
      final whole = values[a];
      if (whole != null) {
        argv.add(whole);
        continue;
      }
      if (RegExp(r'\{(slug|dir|name|port)\}').hasMatch(a)) {
        throw RecipePlanError(
          '${recipe.id}: segnaposto dentro un argomento («$a»)',
        );
      }
      argv.add(a);
    }
    steps.add(
      PlannedStep(
        argv,
        step.cwd == StepCwd.dir ? dir : root,
        step.timeout,
        step.network,
      ),
    );
  }
  final files = recipe.files(
    RecipeContext(
      slug: slug,
      name: name.isEmpty ? slug : name,
      description: description,
      dir: dir,
      port: port,
      craftApps: craftApps,
      made: made,
      brief: brief,
    ),
  );
  for (final path in [...files.keys, ...recipe.removeAfter]) {
    final parts = path.split('/');
    if (path.isEmpty ||
        path.startsWith('/') ||
        parts.contains('..') ||
        parts.contains('')) {
      throw RecipePlanError('${recipe.id}: file fuori dal progetto («$path»)');
    }
  }
  return RecipePlan(
    recipe: recipe,
    targetPath: dir,
    steps: steps,
    files: files,
    port: port,
    removeAfter: recipe.removeAfter,
  );
}

/// How a step reads in the creation progress: what it does, not its argv.
String stepLabel(List<String> argv) {
  final a = argv;
  String at(int i) => i < a.length ? a[i] : '';
  if (at(0) == 'npm' && at(1) == 'create') {
    return 'Genero con create-${at(2).split('@').first}';
  }
  if (at(0) == 'npx' || at(0) == 'bunx') {
    return 'Genero con ${at(1).split('@').first}';
  }
  if ((at(0) == 'npm' || at(0) == 'bun') && at(1) == 'install') {
    return 'Installo le dipendenze';
  }
  if ((at(0) == 'uv' || at(0) == 'bun') && at(1) == 'add') {
    return a.contains('--dev')
        ? 'Installo gli strumenti di sviluppo'
        : 'Installo le dipendenze';
  }
  if (at(0) == 'uv' && at(1) == 'init') return 'Preparo il progetto Python';
  if (at(0) == 'flutter' && at(1) == 'create') {
    return 'Genero con flutter create';
  }
  if (at(0) == 'flutter' && at(1) == 'pub') return 'Aggiungo i pacchetti';
  if (at(0) == 'dart' && at(1) == 'create') return 'Genero con dart create';
  if (at(0) == 'cargo' && at(1) == 'new') return 'Genero con cargo';
  if (at(0) == 'cargo' && at(1) == 'fetch') return 'Scarico le dipendenze';
  if (at(0) == 'go' && at(1) == 'mod') return 'Inizializzo il modulo Go';
  if (at(0) == 'curl') {
    final host = Uri.tryParse(a.last)?.host ?? '';
    return host.isEmpty ? 'Scarico il modello' : 'Scarico da $host';
  }
  if (at(0) == 'unzip') return 'Estraggo il progetto';
  // Placeholders are rendered later: never show «{dir}» to the user.
  return 'Eseguo ${a.where((x) => !x.contains('{')).take(2).join(' ')}';
}
