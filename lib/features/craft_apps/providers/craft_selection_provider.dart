import 'package:flutter_riverpod/flutter_riverpod.dart';

/// I file spuntati nella lista «App creative» di un progetto (chiave: il
/// percorso del progetto). Stanno qui e non nel widget: pannello e card
/// dello stesso progetto leggono la stessa selezione, e la barra di gruppo
/// la vede in tutti e due.
///
/// Il `Set` tiene l'ordine di selezione (è un `LinkedHashSet`): «Copia
/// percorsi» scrive i file nell'ordine in cui li hai spuntati.
final craftSelectionProvider =
    StateNotifierProvider.family<CraftSelectionController, Set<String>, String>(
      (ref, projectPath) => CraftSelectionController(),
    );

class CraftSelectionController extends StateNotifier<Set<String>> {
  CraftSelectionController() : super(const <String>{});

  /// Spunta o toglie [path]. Niente di nuovo se lo stato è già quello.
  void setSelected(String path, bool on) {
    if (on == state.contains(path)) return;
    state = on ? {...state, path} : ({...state}..remove(path));
  }

  /// Spunta o toglie tutti i [paths] insieme (la spunta del gruppo di
  /// un'app). L'ordine di selezione resta quello di [paths]; niente di
  /// nuovo se lo stato è già quello.
  void setAll(Iterable<String> paths, bool on) {
    final next = on ? {...state, ...paths} : ({...state}..removeAll(paths));
    if (next.length != state.length) state = next;
  }

  void toggle(String path) => setSelected(path, !state.contains(path));

  /// Deseleziona tutto. Senza nulla da togliere non notifica nessuno.
  void clear() {
    if (state.isNotEmpty) state = const <String>{};
  }

  /// Tiene solo le spunte per cui [keep] dice di sì (i file spariti dal disco
  /// escono). L'ordine di selezione resta. Senza nulla da togliere non notifica.
  void keepWhere(bool Function(String path) keep) {
    final kept = {
      for (final path in state)
        if (keep(path)) path,
    };
    if (kept.length != state.length) state = kept;
  }
}
