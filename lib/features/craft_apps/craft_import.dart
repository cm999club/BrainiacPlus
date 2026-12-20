/// «Importa asset»: più file scelti dal disco entrano insieme nel progetto,
/// ognuno in `assets/<app>/` dell'app ArtCraft che lo apre. Un nome già
/// preso diventa `nome (2).ext`, mai una sovrascrittura; un file che nessuna
/// app apre resta fuori e si dice quale.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import 'craft_suite.dart';

/// Dove andrà un file scelto: [source] → [dest], per [app].
typedef CraftImportStep = ({String source, String dest, CraftApp app});

/// Il piano di un'importazione: cosa si copia e cosa resta fuori.
class CraftImportPlan {
  const CraftImportPlan({required this.steps, required this.unsupported});

  final List<CraftImportStep> steps;

  /// I file che nessuna app ArtCraft apre: non si copiano.
  final List<String> unsupported;
}

/// Il piano per [sources] in [projectPath]. Puro tranne le `exists` sui nomi
/// di arrivo: due file con lo stesso nome nello stesso giro non si pestano.
CraftImportPlan planCraftImport(String projectPath, List<String> sources) {
  final steps = <CraftImportStep>[];
  final unsupported = <String>[];
  final taken = <String>{};
  for (final source in sources) {
    final app = craftAppForFile(source);
    if (app == null) {
      unsupported.add(source);
      continue;
    }
    final dir = p.join(projectPath, 'assets', app.id);
    final dest = _freeName(dir, p.basename(source), taken);
    taken.add(dest);
    steps.add((source: source, dest: dest, app: app));
  }
  return CraftImportPlan(steps: steps, unsupported: unsupported);
}

String _freeName(String dir, String name, Set<String> taken) {
  bool free(String path) =>
      !taken.contains(path) &&
      FileSystemEntity.typeSync(path, followLinks: false) ==
          FileSystemEntityType.notFound;
  final first = p.join(dir, name);
  if (free(first)) return first;
  final stem = p.basenameWithoutExtension(name);
  final ext = p.extension(name);
  for (var n = 2; ; n++) {
    final next = p.join(dir, '$stem ($n)$ext');
    if (free(next)) return next;
  }
}

/// L'esito: i file arrivati e quelli che non si sono copiati, col perché.
class CraftImportResult {
  const CraftImportResult({
    required this.copied,
    required this.unsupported,
    required this.failed,
  });

  final List<String> copied;
  final List<String> unsupported;
  final Map<String, String> failed;

  /// La frase per l'avviso: «3 file importati · 1 non è di un'app ArtCraft».
  String get summary {
    final parts = <String>[
      copied.length == 1
          ? '1 file importato'
          : '${copied.length} file importati',
      if (unsupported.isNotEmpty)
        unsupported.length == 1
            ? '1 non è di un\'app ArtCraft'
            : '${unsupported.length} non sono di un\'app ArtCraft',
      if (failed.isNotEmpty)
        failed.length == 1
            ? '1 non si è copiato'
            : '${failed.length} non si sono copiati',
    ];
    return parts.join(' · ');
  }
}

/// Esegue [plan]: crea le cartelle e copia, un file per volta. Un errore
/// su un file non ferma gli altri.
Future<CraftImportResult> runCraftImport(CraftImportPlan plan) async {
  final copied = <String>[];
  final failed = <String, String>{};
  for (final step in plan.steps) {
    try {
      await Directory(p.dirname(step.dest)).create(recursive: true);
      await File(step.source).copy(step.dest);
      copied.add(step.dest);
    } on FileSystemException catch (e) {
      failed[step.source] = e.osError?.message ?? e.message;
    }
  }
  return CraftImportResult(
    copied: copied,
    unsupported: plan.unsupported,
    failed: failed,
  );
}
