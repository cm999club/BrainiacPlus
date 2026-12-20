import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../settings/providers/extended_settings_provider.dart';
import '../craft_mcp.dart';
import '../craft_mcp_controller.dart';
import '../craft_suite.dart';
import '../project_craft_link.dart';

/// Accende il server MCP dell'app [id] per l'agente, se non lo è già.
/// Collegare un'app la rende usabile dall'agente (spec D7); togliere un
/// collegamento non spegne niente: altri progetti possono usarla.
typedef CraftAgentEnabler = Future<void> Function(String id);

final craftAgentEnablerProvider = Provider<CraftAgentEnabler>((ref) {
  return (id) async {
    final on = ref
        .read(extendedSettingsProvider)
        .mcpServers
        .any((s) => s.name == id && s.enabled && isCraftServer(s));
    if (on) return;
    await setCraftAgentEnabled(ref.read, id, true);
  };
});

/// Le app collegate a un progetto (chiave: il percorso), lette da
/// `.brainiac/craft.json` e scritte qui: dalla card e dal pannello.
final projectCraftProvider =
    StateNotifierProvider.family<
      ProjectCraftController,
      ProjectCraftLink,
      String
    >((ref, projectPath) {
      return ProjectCraftController(
        projectPath,
        enable: (id) => ref.read(craftAgentEnablerProvider)(id),
      );
    });

class ProjectCraftController extends StateNotifier<ProjectCraftLink> {
  ProjectCraftController(this.projectPath, {required this.enable})
    : super(const ProjectCraftLinkStore().read(projectPath));

  final String projectPath;
  final CraftAgentEnabler enable;

  /// Collega [id] e ne accende il server per l'agente. False se
  /// `.brainiac/craft.json` non si scrive: lo stato resta com'era e niente
  /// si accende. L'errore dell'accensione (impostazioni non ancora lette,
  /// un server dell'utente con lo stesso nome) torna a chi chiama come
  /// eccezione: il collegamento resta.
  Future<bool> link(String id) async {
    final next = state.withApp(id);
    if (!identical(next, state)) {
      if (!const ProjectCraftLinkStore().write(projectPath, next)) {
        return false;
      }
      state = next;
    }
    await enable(id);
    return true;
  }

  /// Toglie [id]. False se il file non si scrive: lo stato resta com'era.
  /// Un'app che non c'è (né fra le note né fra le sconosciute) non scrive
  /// niente, come [link] di un'app già collegata.
  Future<bool> unlink(String id) async {
    if (!state.links(id) && !state.unknown.contains(id)) return true;
    final next = state.withoutApp(id);
    if (!const ProjectCraftLinkStore().write(projectPath, next)) return false;
    state = next;
    return true;
  }

  /// Rilegge il file: un `apps link` dell'agente l'ha cambiato.
  void reload() => state = const ProjectCraftLinkStore().read(projectPath);
}

/// I file del progetto che un'app della suite apre: prima `assets/` ed
/// `exports/` (tutta la loro profondità), poi la radice fino a due livelli,
/// i più recenti per primi. Mai dentro cartelle di dipendenze o di build.
List<({String path, CraftApp app})> craftFilesOf(
  String projectPath, {
  int limit = 50,
}) {
  final found = <String, ({String path, CraftApp app, DateTime at})>{};

  void visit(Directory dir, int depth, int? maxDepth) {
    List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } catch (_) {
      return;
    }
    for (final e in entries) {
      final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
      if (e is Directory) {
        if (name.startsWith('.') || _skipped.contains(name)) continue;
        if (maxDepth == null || depth < maxDepth) {
          visit(e, depth + 1, maxDepth);
        }
      } else if (e is File && !found.containsKey(e.path)) {
        final app = craftAppForFile(e.path);
        if (app == null) continue;
        DateTime at;
        try {
          at = e.lastModifiedSync();
        } catch (_) {
          continue;
        }
        found[e.path] = (path: e.path, app: app, at: at);
      }
    }
  }

  final ordered = <({String path, CraftApp app, DateTime at})>[];
  for (final folder in const ['assets', 'exports']) {
    final dir = Directory('$projectPath/$folder');
    if (dir.existsSync()) visit(dir, 0, null);
  }
  final preferred = found.values.toList()..sort((a, b) => b.at.compareTo(a.at));
  ordered.addAll(preferred);
  final seen = {...found.keys};
  found.clear();
  visit(Directory(projectPath), 0, 2);
  final rest = found.values.where((f) => !seen.contains(f.path)).toList()
    ..sort((a, b) => b.at.compareTo(a.at));
  ordered.addAll(rest);
  return [for (final f in ordered.take(limit)) (path: f.path, app: f.app)];
}

const _skipped = {
  'node_modules',
  'build',
  'dist',
  'target',
  'vendor',
  'Pods',
  '__pycache__',
};
