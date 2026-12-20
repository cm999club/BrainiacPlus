import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../settings/providers/extended_settings_provider.dart';
import '../services/workspace_scanner.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// A project root as an absolute, normalised path: «~» and «~/» expand to
/// [home], a relative path is taken from [home] (where the installed app
/// starts, and where a typed «progetti» lives), the trailing slash and
/// `.`/`..` go.
///
/// Prima una radice relativa restava tale: la scansione la risolveva
/// contro la cartella di lavoro, il progetto diventava `progetti/foo`, e
/// la run registrata su quella base relativa non si univa più al codice
/// (F4: gli anelli non comparivano, la memoria si annidava a ogni avvio).
/// Empty for an empty [raw].
String absoluteProjectRoot(String raw, {required String home}) {
  var path = raw.trim();
  if (path.isEmpty) return '';
  if (path == '~') {
    path = home;
  } else if (path.startsWith('~/')) {
    path = '$home${path.substring(1)}';
  }
  if (!p.isAbsolute(path)) path = p.join(home, path);
  return p.normalize(path);
}

/// Le radici effettive della scansione: le due di default più quelle che
/// l'utente ha aggiunto nelle impostazioni.
///
/// Pura, perché l'ordine e la deduplicazione sono decisioni verificabili:
/// i default vengono prima, ogni radice diventa assoluta
/// ([absoluteProjectRoot]: «~/» si espande, un relativo parte da [home]),
/// i duplicati (anche con lo slash finale) spariscono, l'ordine di
/// inserimento si conserva.
List<String> effectiveProjectRoots({
  required String home,
  List<String> extra = const [],
}) {
  final result = <String>[];
  final seen = <String>{};

  void add(String raw) {
    final path = absoluteProjectRoot(raw, home: home);
    if (path.isEmpty) return;
    if (seen.add(path)) result.add(path);
  }

  add('$home/BrainiacPlus/agent_workspace');
  add('$home/sviluppo');
  extra.forEach(add);
  return result;
}

/// Scanner over the places the user works. Prima erano due cartelle fisse:
/// «vedo solo i progetti di alcune cartelle» — ora le radici si aggiungono
/// dalle impostazioni, e il provider osserva la lista.
final workspaceScannerProvider = Provider<WorkspaceScanner>((ref) {
  final home = userHomeDir() ?? Directory.current.path;
  final extra = ref.watch(
    extendedSettingsProvider.select((s) => s.projectRoots),
  );
  return WorkspaceScanner.roots(
    effectiveProjectRoots(home: home, extra: extra),
  );
});

/// Projects/apps the assistant has built, for the dashboard panel.
final workspaceProjectsProvider = FutureProvider<List<WorkspaceProject>>((
  ref,
) async {
  return ref.watch(workspaceScannerProvider).scan();
});
