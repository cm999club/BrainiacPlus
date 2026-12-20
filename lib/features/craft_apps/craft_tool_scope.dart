/// Quali strumenti delle app ArtCraft porta una run (spec 2026-11-05, D7):
/// quelli delle app collegate al progetto attivo, subito; quelli di un'altra
/// app accesa solo dopo `apps tools name=<app>`, per quella run. Gli altri
/// server MCP non cambiano. Dart puro.
library;

import 'craft_suite.dart';

const String _prefix = 'mcp__';

class CraftToolScope {
  CraftToolScope({required this.linked});

  /// Le app collegate al progetto della run, lette a ogni chiamata: un
  /// collegamento fatto a metà conversazione vale dal passo dopo.
  final Set<String> Function() linked;

  /// Le app caricate con `apps tools` in questa run.
  final Set<String> loaded = {};

  void load(String appId) => loaded.add(appId);

  /// All'inizio di ogni run nuova: un'app caricata non passa alla prossima.
  void reset() => loaded.clear();

  static final Set<String> _suiteIds = {for (final a in craftSuite) a.id};

  /// Se gli strumenti del server [server] partono con la run: sempre per un
  /// server che non è della suite.
  bool includesServer(String server) =>
      !_suiteIds.contains(server) ||
      linked().contains(server) ||
      loaded.contains(server);

  List<Map<String, dynamic>> filter(List<Map<String, dynamic>> schemas) {
    final allowed = {...linked(), ...loaded};
    return [
      for (final s in schemas)
        if (_keep(s, allowed)) s,
    ];
  }

  static bool _keep(Map<String, dynamic> schema, Set<String> allowed) {
    final fn = schema['function'];
    final name = fn is Map ? fn['name'] : null;
    if (name is! String || !name.startsWith(_prefix)) return true;
    final rest = name.substring(_prefix.length);
    final cut = rest.indexOf('__');
    if (cut <= 0) return true;
    final server = rest.substring(0, cut);
    return !_suiteIds.contains(server) || allowed.contains(server);
  }
}
