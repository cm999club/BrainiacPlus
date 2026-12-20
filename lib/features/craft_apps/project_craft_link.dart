/// Quali app ArtCraft usa un progetto (spec 2026-11-05, D6):
/// `<progetto>/.brainiac/craft.json` = `{ "schema": 1, "apps": ["photocraft"] }`.
///
/// Un file suo, non `project.json`: anche un progetto trovato sul disco,
/// senza manifest, si può collegare. Lo scrivono solo la card «App creative»
/// e `apps link|unlink` in una conversazione con qualcuno davanti, mai una
/// run in background.
library;

import 'dart:convert';
import 'dart:io';

import 'craft_suite.dart';
import '../ai_assistant/services/project_file_io.dart';

/// Quando `.brainiac/craft.json` non si scrive: lo dicono la card, il
/// pannello e (con «Refused: » davanti) lo strumento `apps` dell'agente.
const String kCraftLinkUnwritable =
    'Non riesco a scrivere .brainiac/craft.json del progetto.';

/// Le app collegate a un progetto, nell'ordine in cui sono state scelte.
class ProjectCraftLink {
  static const schemaVersion = 1;

  /// Gli id della suite collegati, senza doppioni.
  final List<String> apps;

  /// Gli id che questa versione non conosce: restano nel file (una suite
  /// più nuova li capisce), la card li mostra come «app sconosciuta».
  final List<String> unknown;

  const ProjectCraftLink({required this.apps, this.unknown = const []});

  static const empty = ProjectCraftLink(apps: []);

  bool get isEmpty => apps.isEmpty;

  /// Le app della suite collegate.
  List<CraftApp> get craftApps => [for (final id in apps) ?_suiteApp(id)];

  bool links(String id) => apps.contains(id);

  /// Con [id] in coda. [ArgumentError] per un id che non è un'app della
  /// suite (il launcher compreso: non apre file).
  ProjectCraftLink withApp(String id) {
    final app = _suiteApp(id);
    if (app == null) {
      throw ArgumentError.value(id, 'id', 'non è un\'app della suite ArtCraft');
    }
    if (apps.contains(app.id)) return this;
    return ProjectCraftLink(apps: [...apps, app.id], unknown: unknown);
  }

  ProjectCraftLink withoutApp(String id) => ProjectCraftLink(
    apps: [
      for (final a in apps)
        if (a != id) a,
    ],
    unknown: [
      for (final u in unknown)
        if (u != id) u,
    ],
  );

  Map<String, dynamic> toJson() => {
    'schema': schemaVersion,
    'apps': [...apps, ...unknown],
  };

  /// Qualunque cosa non abbia la forma giusta vale «nessun collegamento»:
  /// un file rovinato a mano non rompe niente, e il prossimo salvataggio
  /// lo riscrive valido.
  static ProjectCraftLink fromJson(Object? json) {
    if (json is! Map || json['schema'] != schemaVersion) return empty;
    final raw = json['apps'];
    if (raw is! List) return empty;
    final apps = <String>[];
    final unknown = <String>[];
    for (final entry in raw) {
      if (entry is! String) continue;
      final id = entry.trim().toLowerCase();
      if (id.isEmpty) continue;
      final target = _suiteApp(id) == null ? unknown : apps;
      if (!target.contains(id)) target.add(id);
    }
    return ProjectCraftLink(apps: apps, unknown: unknown);
  }

  static CraftApp? _suiteApp(String id) {
    final q = id.trim().toLowerCase();
    for (final app in craftSuite) {
      if (app.id == q) return app;
    }
    return null;
  }
}

/// Legge e scrive `.brainiac/craft.json` di un progetto.
class ProjectCraftLinkStore {
  const ProjectCraftLinkStore();

  File fileFor(String projectPath) => File('$projectPath/.brainiac/craft.json');

  ProjectCraftLink read(String projectPath) {
    try {
      final text = readProjectFileText(fileFor(projectPath).path);
      if (text == null) return ProjectCraftLink.empty;
      return ProjectCraftLink.fromJson(jsonDecode(text));
    } catch (_) {
      return ProjectCraftLink.empty;
    }
  }

  /// Scrittura atomica (file temporaneo + rename); false se il disco dice
  /// di no.
  bool write(String projectPath, ProjectCraftLink link) {
    try {
      writeBookkeepingFile(
        fileFor(projectPath).path,
        '${const JsonEncoder.withIndent('  ').convert(link.toJson())}\n',
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
