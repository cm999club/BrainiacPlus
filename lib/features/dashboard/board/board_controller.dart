// La plancia a widget salvata tra un avvio e l'altro (spec
// 2026-10-26-dashboard-board §5): `dashboard_board_v2`, con la migrazione
// dalle sezioni v1 e la scrittura in differita.

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../controllers/dashboard_customization_controller.dart';
import '../models/dashboard_layout.dart';
import 'board_canvas.dart';
import 'board_layout.dart';
import 'tile_registry.dart';

/// I tipi di widget che questa versione sa disegnare: quelli del registro.
final boardTileTypeIdsProvider = Provider<Set<String>>(
  (ref) => ref.watch(tileRegistryProvider).ids,
);

/// Una modifica alla plancia, applicabile adesso o dopo la lettura.
typedef _BoardChange = BoardLayout Function(BoardLayout);

/// La disposizione della plancia.
///
/// Parte dalla predefinita e la sostituisce con quella salvata appena l'ha
/// letta: la v2, altrimenti la v1 migrata, altrimenti la predefinita. Un
/// dato illeggibile vale come assente. Leggere non scrive mai, e la chiave
/// v1 non si tocca: tornare a una versione vecchia resta sicuro.
///
/// Prima della lettura non si scrive nulla: una modifica resta in coda e si
/// riapplica sulla disposizione letta. (La guardia `_touched` del
/// controller v1 salterebbe la lettura e salverebbe «predefinita meno la
/// modifica» sopra la v2 salvata.) Dopo, ogni modifica si scrive 400 ms
/// dopo l'ultima.
class BoardController extends StateNotifier<BoardLayout> {
  static const storageKey = 'dashboard_board_v2';
  static const writeDelay = Duration(milliseconds: 400);

  BoardController({
    required this.available,
    this.spanOf,
    Duration delay = writeDelay,
    DateTime Function() now = DateTime.now,
  }) : _delay = delay,
       _now = now,
       super(BoardLayout.defaults(available)) {
    _load();
  }

  /// I tipi di widget disponibili: decidono la disposizione predefinita.
  final Set<String> available;

  /// La dimensione di un widget dentro i limiti del suo tipo; null: quella
  /// salvata.
  final TileSpan Function(BoardTile tile)? spanOf;

  final Duration _delay;
  final DateTime Function() _now;
  final _ready = Completer<void>();
  final _queued = <_BoardChange>[];
  Timer? _timer;
  bool _loaded = false;

  /// I tipi che conosceva la v2 letta; vuoto senza v2. Ogni scrittura salva
  /// questi più [available]: un tipo conosciuto che manca dalla plancia l'ha
  /// tolto l'utente, e alla lettura dopo non torna.
  Set<String> _known = const {};

  /// Una modifica applicata e non ancora scritta.
  bool _dirty = false;

  /// Le disposizioni prima di ogni modifica di questa sessione, la più
  /// recente in fondo: «Annulla» ci torna un passo alla volta. Solo in
  /// memoria, al più [undoDepth].
  final _history = <BoardLayout>[];

  /// Quanti passi indietro «Annulla» ricorda.
  static const undoDepth = 30;

  /// C'è una modifica di questa sessione da annullare.
  bool get canUndo => _history.isNotEmpty;

  /// Torna alla disposizione di prima dell'ultima modifica e la scrive come
  /// ogni altra modifica. Senza niente da annullare non fa nulla.
  void undo() {
    if (!_loaded || _history.isEmpty) return;
    state = _history.removeLast();
    _schedule();
  }

  /// Vero quando la disposizione salvata è stata letta, o trovata assente o
  /// illeggibile.
  bool get loaded => _loaded;

  /// Si completa quando [loaded] diventa vero; non fallisce mai.
  Future<void> get ready => _ready.future;

  Future<void> _load() async {
    var layout = BoardLayout.defaults(available);
    try {
      final prefs = await SharedPreferences.getInstance();
      layout = _readV2(prefs) ?? _readV1(prefs) ?? layout;
    } catch (_) {
      // Preferenze irraggiungibili: resta la predefinita.
    }
    final queued = [..._queued];
    _queued.clear();
    _loaded = true;
    try {
      if (!mounted) return;
      final replayed = queued.fold(layout, (l, change) => change(l));
      state = replayed;
      if (replayed != layout) _schedule();
    } finally {
      _ready.complete();
    }
  }

  /// La v2 salvata, con i tipi arrivati dopo la build che l'ha scritta
  /// (`BoardLayout.withNewTypes`). Solo in memoria: il disco cambia alla
  /// prima modifica.
  BoardLayout? _readV2(SharedPreferences prefs) {
    final json = _readJson(prefs, storageKey);
    final saved = BoardLayout.tryFromJson(json);
    if (saved == null) return null;
    _known = BoardLayout.knownFromJson(json);
    return saved.withNewTypes(available: available, known: _known);
  }

  BoardLayout? _readV1(SharedPreferences prefs) {
    final json = _readJson(prefs, DashboardLayoutController.storageKey);
    if (json is! Map<String, dynamic>) return null;
    final v1 = DashboardLayout.fromJson(json);
    return BoardLayout.fromV1(
      v1.visible.map((s) => s.id).toList(),
      v1IsDefault: v1.isDefault,
      available: available,
    );
  }

  /// Il JSON salvato sotto [key]; null se manca o è illeggibile.
  static Object? _readJson(SharedPreferences prefs, String key) {
    try {
      final raw = prefs.getString(key);
      return raw == null ? null : jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  /// Prima della lettura mette [change] in coda; dopo la applica e rimanda
  /// la scrittura di [_delay]. Una modifica che non cambia nulla non scrive.
  void _change(_BoardChange change) {
    if (!_loaded) {
      _queued.add(change);
      return;
    }
    final next = change(state);
    if (next == state) return;
    _history.add(state);
    if (_history.length > undoDepth) _history.removeAt(0);
    state = next;
    _schedule();
  }

  void _schedule() {
    _dirty = true;
    _timer?.cancel();
    _timer = Timer(_delay, () => unawaited(_writePending()));
  }

  Future<void> _writePending() async {
    _timer?.cancel();
    _timer = null;
    if (!_dirty || !mounted) return;
    _dirty = false;
    await _write(state);
  }

  Future<void> _write(BoardLayout layout) async {
    final known = {..._known, ...available};
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        storageKey,
        jsonEncode(layout.toJson(known: known)),
      );
    } catch (_) {
      // La plancia resta applicata per questa sessione anche se il disco
      // rifiuta: perderla al riavvio è meno grave che non applicarla.
    }
  }

  /// Una modifica qualunque: la usa la plancia larga, che dispone i widget
  /// da sé (`BoardCanvas.applyTo`).
  void apply(BoardLayout Function(BoardLayout layout) change) =>
      _change(change);

  void move(int from, int to) => _change((l) => movedInList(l, from, to));

  /// Un passo avanti o indietro nell'elenco; ai bordi non fa nulla.
  void moveBy(String id, int delta) => _change((l) {
    final from = l.indexOf(id);
    final to = from + delta;
    if (from < 0 || delta == 0 || to < 0 || to >= l.tiles.length) return l;
    return movedInList(l, from, to);
  });

  /// Con [from] parte da quella disposizione, scritta nello stesso passo.
  void resize(
    String id,
    TileSpan span, {
    BoardLayout Function(BoardLayout layout)? from,
  }) => _change((l) => resizedToSpan(from?.call(l) ?? l, id, span));

  void remove(String id) => _change((l) {
    final next = l.remove(id);
    if (!l.isPlaced || identical(next, l)) return next;
    return BoardCanvas.of(
      l.tiles,
      spanOf: spanOf,
    ).removed(id).applyTo(next, spanOf: spanOf);
  });

  /// Aggiunge in fondo un widget di [type] e restituisce il suo id.
  ///
  /// Di un tipo a istanza singola l'id è il tipo, e un tipo già sulla
  /// plancia non fa nulla. Per [multiInstance] l'id è il tipo più l'istante,
  /// con `-2`, `-3`, … quando è già preso.
  ///
  /// Con [at] va in quel posto della plancia larga e gli altri gli fanno
  /// spazio; senza, su una plancia disposta a mano prende il primo spazio
  /// libero. [from] è la disposizione da cui partire ([resize]).
  String add(
    String type, {
    TileSpan? span,
    bool multiInstance = false,
    Map<String, Object?> config = const {},
    BoardRect? at,
    BoardLayout Function(BoardLayout layout)? from,
  }) {
    var id = type;
    if (multiInstance) {
      final board = _loaded
          ? state
          : _queued.fold(state, (l, change) => change(l));
      final base = '$type-${_now().microsecondsSinceEpoch}';
      id = base;
      for (var n = 2; board.byId(id) != null; n++) {
        id = '$base-$n';
      }
    }
    final tile = BoardTile(
      id: id,
      type: type,
      span: span ?? designedSpan(type),
    ).copyWith(config: config);
    _change((was) {
      final l = from?.call(was) ?? was;
      final next = l.add(tile);
      if (identical(next, l) || (at == null && !l.isPlaced)) return next;
      final canvas = BoardCanvas.of(l.tiles, spanOf: spanOf);
      final size = BoardCanvas.cellsOf(spanOf?.call(tile) ?? tile.span);
      return (at == null ? canvas.added(id, size) : canvas.placed(id, at))
          .applyTo(next, spanOf: spanOf);
    });
    return id;
  }

  void setConfig(String id, Map<String, Object?> config) =>
      _change((l) => l.setConfig(id, config));

  /// Torna alla disposizione predefinita e la scrive subito (dopo la
  /// lettura, come [flush]).
  void reset() {
    _change((_) => BoardLayout.defaults(available));
    unawaited(flush());
  }

  /// Aspetta la lettura, poi scrive subito la modifica in sospeso, se c'è.
  Future<void> flush() async {
    await ready;
    await _writePending();
  }

  /// Dopo la lettura scrive subito la modifica in sospeso; prima non scrive
  /// nulla, così chiudere durante la lettura non copre la v2 salvata.
  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    if (_loaded && _dirty) {
      _dirty = false;
      unawaited(_write(state));
    }
    super.dispose();
  }
}

/// La plancia in modifica: intestazioni da trascinare, angoli, menu ⋯ e la
/// barra in alto. Non si salva: ogni avvio parte fuori dalla modifica.
final boardEditModeProvider = StateProvider<bool>((ref) => false);

final boardControllerProvider =
    StateNotifierProvider<BoardController, BoardLayout>((ref) {
      final registry = ref.read(tileRegistryProvider);
      final controller = BoardController(
        available: ref.read(boardTileTypeIdsProvider),
        spanOf: registry.spanOf,
      );
      // Uscire dalla modifica («Fine», Esc, la chat che si apre) scrive
      // subito i trascinamenti ancora in differita: su Linux l'app chiusa
      // non smonta il container, e una scrittura al dispose non arriverebbe.
      ref.listen<bool>(boardEditModeProvider, (was, on) {
        if (was == true && !on) unawaited(controller.flush());
      });
      return controller;
    });

final boardReadyProvider = FutureProvider<void>(
  (ref) => ref.watch(boardControllerProvider.notifier).ready,
);
