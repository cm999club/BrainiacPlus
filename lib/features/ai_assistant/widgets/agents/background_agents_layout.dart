import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/background_task.dart';

/// Come il pannello degli agenti in background dispone i compiti: righe
/// piene una sotto l'altra, o schede più piccole affiancate.
enum AgentsLayout { list, grid }

/// La scelta resta fra un avvio e l'altro, nelle prefs dell'app: è una
/// comodità di chi guarda, non un dato di un progetto.
const backgroundAgentsLayoutPrefsKey = 'background_agents_layout_v1';

class AgentsLayoutController extends StateNotifier<AgentsLayout> {
  AgentsLayoutController() : super(AgentsLayout.list) {
    _load();
  }

  /// Messo da [set]: un valore salvato che arriva dopo la scelta non la
  /// disfa.
  bool _chosen = false;

  Future<void> _load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(
        backgroundAgentsLayoutPrefsKey,
      );
      if (raw == null || _chosen || !mounted) return;
      state = raw == AgentsLayout.grid.name
          ? AgentsLayout.grid
          : AgentsLayout.list;
    } catch (_) {
      // Illeggibile: la lista, come prima.
    }
  }

  Future<void> set(AgentsLayout layout) async {
    _chosen = true;
    state = layout;
    try {
      await (await SharedPreferences.getInstance()).setString(
        backgroundAgentsLayoutPrefsKey,
        layout.name,
      );
    } catch (_) {
      // Vale comunque per questa sessione.
    }
  }
}

final agentsLayoutProvider =
    StateNotifierProvider<AgentsLayoutController, AgentsLayout>(
      (ref) => AgentsLayoutController(),
    );

/// I compiti di un progetto, come il pannello li mostra sotto un titolo.
class AgentTaskGroup {
  /// Il percorso normalizzato del progetto; vuoto per i compiti senza.
  final String key;

  /// Il nome da mostrare: la cartella, con quella sopra se due progetti
  /// hanno lo stesso nome. Vuoto per «Senza progetto».
  final String label;

  /// I compiti, il più recente per primo.
  final List<BackgroundTask> tasks;

  const AgentTaskGroup({
    required this.key,
    required this.label,
    required this.tasks,
  });

  bool get isNoProject => key.isEmpty;

  /// In coda o al lavoro.
  int get activeCount => tasks.where((t) => t.isActive).length;

  /// Fermi ad aspettare una risposta.
  int get waitingCount =>
      tasks.where((t) => t.status == TaskStatus.needsInput).length;
}

String _keyOf(BackgroundTask t) {
  final path = t.projectPath?.trim() ?? '';
  return path.isEmpty ? '' : p.normalize(path);
}

/// Raggruppa i compiti per progetto. L'ordine dice cosa guardare prima:
/// il progetto [focusProject] (quello aperto), poi i progetti con un
/// compito che aspetta te o al lavoro, poi quelli toccati più di recente;
/// «Senza progetto» chiude. Dentro un gruppo, il più recente per primo.
List<AgentTaskGroup> groupTasksByProject(
  List<BackgroundTask> tasks, {
  String? focusProject,
}) {
  final byKey = <String, List<BackgroundTask>>{};
  for (final t in tasks) {
    (byKey[_keyOf(t)] ??= []).add(t);
  }
  for (final list in byKey.values) {
    list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  // Due progetti con lo stesso nome di cartella: si distinguono con la
  // cartella sopra.
  final names = <String, int>{};
  for (final key in byKey.keys.where((k) => k.isNotEmpty)) {
    final base = p.basename(key);
    names[base] = (names[base] ?? 0) + 1;
  }
  String labelOf(String key) {
    if (key.isEmpty) return '';
    final base = p.basename(key);
    if ((names[base] ?? 0) < 2) return base;
    return '${p.basename(p.dirname(key))}/$base';
  }

  final focus = (focusProject?.trim().isEmpty ?? true)
      ? null
      : p.normalize(focusProject!.trim());
  final groups = [
    for (final e in byKey.entries)
      AgentTaskGroup(key: e.key, label: labelOf(e.key), tasks: e.value),
  ];
  int rank(AgentTaskGroup g) {
    if (g.key == focus) return 0;
    if (g.isNoProject) return 3;
    if (g.waitingCount > 0 || g.activeCount > 0) return 1;
    return 2;
  }

  groups.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    if (r != 0) return r;
    return b.tasks.first.createdAt.compareTo(a.tasks.first.createdAt);
  });
  return groups;
}
