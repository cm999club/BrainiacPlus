import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/personal_catalog.dart';
import '../data/workspace_store.dart';
import '../guide/room_guide.dart' show problemWords;
import '../scene/components.dart';
import '../scene/editing.dart';
import '../scene/entity.dart';
import 'workspace_scene_provider.dart';

/// «Il mio catalogo» come lo vede lo schermo.
class PersonalCatalogView {
  final List<CatalogItem> items;

  /// Cosa la persona deve sapere della lettura: si sommano agli avvisi
  /// della stanza.
  final List<String> notices;
  final bool loading;

  /// Letto almeno una volta (il catalogo si legge al primo bisogno, non
  /// all'avvio).
  final bool loaded;

  /// Si mostra, non si cambia: un file più nuovo o un collegamento
  /// simbolico.
  final bool readOnly;

  const PersonalCatalogView({
    this.items = const [],
    this.notices = const [],
    this.loading = false,
    this.loaded = false,
    this.readOnly = false,
  });

  PersonalCatalogView _with({
    List<CatalogItem>? items,
    List<String>? notices,
    bool? loading,
    bool? loaded,
    bool? readOnly,
  }) => PersonalCatalogView(
    items: items ?? this.items,
    notices: notices ?? this.notices,
    loading: loading ?? this.loading,
    loaded: loaded ?? this.loaded,
    readOnly: readOnly ?? this.readOnly,
  );
}

/// Le creazioni della persona: si leggono la prima volta che servono, si
/// cambiano una alla volta e si salvano subito. Ogni metodo che cambia
/// restituisce null se è fatto, altrimenti il perché in italiano.
///
/// Qui niente tocca la stanza: rimettere una creazione è un `addEntity`
/// dello schermo, col validatore.
class PersonalCatalog extends StateNotifier<PersonalCatalogView> {
  final WorkspaceStore _store;
  final DateTime Function() _now;

  PersonalCatalog(
    this._store, {
    DateTime Function()? now,
    AppLocalizations Function()? l10n,
  }) : _now = now ?? DateTime.now,
       _l10n = l10n,
       super(const PersonalCatalogView());

  /// La lingua degli avvisi: quella dell'app, italiano senza.
  final AppLocalizations Function()? _l10n;
  AppLocalizations get _t => _l10n?.call() ?? italianL10n;

  Future<void>? _loading;

  /// Legge il catalogo, una volta sola.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    if (mounted) state = state._with(loading: true);
    try {
      final read = await _store.loadCatalog();
      if (!mounted) return;
      state = PersonalCatalogView(
        items: List.unmodifiable(read.items),
        notices: List.unmodifiable(read.notices),
        loaded: true,
        readOnly: read.readOnly,
      );
    } catch (e) {
      if (!mounted) return;
      state = PersonalCatalogView(
        notices: [
          'Non riesco a leggere ${_t.rgMyCatalog}: ${problemWords(e, l10n: _t)}. Riapri la '
              'pagina per riprovare.',
        ],
        loaded: true,
        readOnly: true,
      );
    }
  }

  Future<void> _queue = Future.value();

  /// Una modifica alla volta, sul catalogo lasciato dalla precedente.
  Future<String?> _enqueue(Future<String?> Function() job) {
    final done = _queue.then((_) async {
      await load();
      if (!mounted) return 'La pagina è chiusa.';
      if (state.readOnly) {
        return '${_t.rgMyCatalog} è in sola lettura: vedi gli avvisi.';
      }
      return job();
    });
    _queue = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// Perché adesso non si aggiunge niente; null se si può. Da chiamare
  /// dopo [load].
  String? cannotAdd() {
    if (state.readOnly) {
      return '${_t.rgMyCatalog} è in sola lettura: vedi gli avvisi.';
    }
    if (state.items.length >= kCatalogMax) {
      return '${_t.rgMyCatalog} è pieno ($kCatalogMax): togline uno.';
    }
    return null;
  }

  Future<String?> _save(List<CatalogItem> items) async {
    try {
      await _store.saveCatalog(items);
    } catch (e) {
      return 'Non riesco a salvare ${_t.rgMyCatalog}: ${problemWords(e, l10n: _t)}. Riprova.';
    }
    if (mounted) state = state._with(items: List.unmodifiable(items));
    return null;
  }

  /// Salva [e] col nome [name] (pulito da [cleanName]).
  Future<String?> add(SceneEntity e, String name) => _enqueue(() async {
    if (cannotAdd() case final why?) return why;
    final clean = cleanName(name);
    if (clean == null) return 'Scrivi un nome per salvarlo.';
    if (e.get<Workstation>() != null) {
      return 'Una postazione non si salva nel catalogo: è del suo agente.';
    }
    final id = freshId(slugFor(clean, fallback: 'creazione'), [
      for (final i in state.items) i.id,
    ]);
    final item = templateOf(e, id: id, name: clean, now: _now());
    if (item == null) {
      return 'Una postazione non si salva nel catalogo: è del suo agente.';
    }
    return _save([...state.items, item]);
  });

  /// Toglie la creazione [id] dal catalogo.
  Future<String?> remove(String id) => _enqueue(() async {
    if (!state.items.any((i) => i.id == id)) {
      return 'Non è più in ${_t.rgMyCatalog}.';
    }
    return _save([
      for (final i in state.items)
        if (i.id != id) i,
    ]);
  });

  /// Rimette [item] (appena tolto) al posto [at]: «Rimetti».
  Future<String?> putBack(CatalogItem item, int at) => _enqueue(() async {
    if (state.items.any((i) => i.id == item.id)) return null;
    if (state.items.length >= kCatalogMax) {
      return '${_t.rgMyCatalog} è pieno ($kCatalogMax): togline uno.';
    }
    final items = [...state.items]
      ..insert(at.clamp(0, state.items.length), item);
    return _save(items);
  });

  /// Dà a [id] il nome [name] (pulito da [cleanName]); l'id resta.
  Future<String?> rename(String id, String name) => _enqueue(() async {
    final clean = cleanName(name);
    if (clean == null) return 'Scrivi un nome per rinominarlo.';
    if (!state.items.any((i) => i.id == id)) {
      return 'Non è più in ${_t.rgMyCatalog}.';
    }
    return _save([
      for (final i in state.items) i.id == id ? i.copyWith(name: clean) : i,
    ]);
  });
}

final personalCatalogProvider =
    StateNotifierProvider<PersonalCatalog, PersonalCatalogView>(
      (ref) => PersonalCatalog(
        ref.watch(workspaceStoreProvider),
        l10n: () => ref.read(appL10nProvider),
      ),
    );
