/// Con quale app aprire i file spuntati: il piano che la barra della
/// selezione mostra come «Apri con».
///
/// Dati puri, niente widget. Ogni estensione appartiene a una sola app della
/// suite ([craftAppForFile]), quindi ogni file ha al più un'app: il piano
/// raggruppa i file per app, mette prima l'app che ne apre di più (la
/// consigliata) e tiene a parte quelli che nessuna app apre.
library;

import 'craft_suite.dart';

/// I file che un'app apre, nell'ordine in cui sono stati spuntati.
class CraftOpenGroup {
  const CraftOpenGroup(this.app, this.paths);

  final CraftApp app;
  final List<String> paths;
}

class CraftOpenPlan {
  const CraftOpenPlan({required this.groups, required this.unmatched});

  /// Un gruppo per app: prima chi ha più file, a pari numero l'ordine del
  /// catalogo della suite.
  final List<CraftOpenGroup> groups;

  /// I file che nessuna app della suite apre.
  final List<String> unmatched;

  /// L'app consigliata: quella che apre più file della selezione. Null se
  /// nessun file ha un'app.
  CraftOpenGroup? get best => groups.isEmpty ? null : groups.first;

  /// La selezione mescola tipi che servono app diverse.
  bool get mixed => groups.length > 1;

  bool get isEmpty => groups.isEmpty && unmatched.isEmpty;
}

/// Il piano per [paths]. [appFor] si sostituisce solo nei test.
CraftOpenPlan planCraftOpen(
  Iterable<String> paths, {
  CraftApp? Function(String path) appFor = craftAppForFile,
}) {
  final byApp = <CraftApp, List<String>>{};
  final unmatched = <String>[];
  for (final path in paths) {
    final app = appFor(path);
    if (app == null) {
      unmatched.add(path);
    } else {
      (byApp[app] ??= []).add(path);
    }
  }
  final groups = [
    for (final e in byApp.entries) CraftOpenGroup(e.key, e.value),
  ];
  int rank(CraftApp app) {
    final i = craftSuite.indexWhere((a) => a.id == app.id);
    return i < 0 ? craftSuite.length : i;
  }

  groups.sort((a, b) {
    final byCount = b.paths.length.compareTo(a.paths.length);
    return byCount != 0 ? byCount : rank(a.app).compareTo(rank(b.app));
  });
  return CraftOpenPlan(groups: groups, unmatched: unmatched);
}

/// Quanti file del progetto apre ogni app (id → numero), per consigliare
/// in «Aggiungi app» quelle che servono ai file che ci sono già.
Map<String, int> craftFileCountsByApp(
  Iterable<({String path, CraftApp app})> files,
) {
  final counts = <String, int>{};
  for (final f in files) {
    counts[f.app.id] = (counts[f.app.id] ?? 0) + 1;
  }
  return counts;
}
