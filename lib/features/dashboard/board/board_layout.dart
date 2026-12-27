// La plancia a widget, come dato: quali widget, in che ordine, quanto grandi
// e con quali impostazioni. Dart puro, senza import: lo leggono il
// controller, la griglia e i test (spec 2026-10-26-dashboard-board §5).

/// La plancia è pensata per 4 corsie: ogni `span` salvato è riferito a 4.
const int kBoardMaxLanes = 4;

/// L'altezza massima di un widget, in righe.
const int kBoardMaxRows = 10;

/// Uguaglianza per valore di dati JSON: mappe e liste si confrontano
/// elemento per elemento, il resto con `==`.
bool jsonValueEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !jsonValueEquals(a[key], b[key])) {
        return false;
      }
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!jsonValueEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// Una copia immutabile di un dato JSON: mappe e liste, anche annidate,
/// diventano non modificabili; il resto resta com'è. Le chiavi di una mappa
/// tutta di stringhe restano `String`.
Object? _frozenJson(Object? value) {
  if (value is Map) {
    final entries = {
      for (final e in value.entries) e.key: _frozenJson(e.value),
    };
    return value.keys.every((k) => k is String)
        ? Map<String, Object?>.unmodifiable(entries)
        : Map<Object?, Object?>.unmodifiable(entries);
  }
  if (value is List) {
    return List<Object?>.unmodifiable([for (final v in value) _frozenJson(v)]);
  }
  return value;
}

/// La config di un widget come valore: una copia profonda e immutabile, così
/// chi la modifica sul posto non cambia la plancia alle spalle del
/// controller (e della scrittura).
Map<String, Object?> _frozenConfig(Map<Object?, Object?> config) =>
    Map<String, Object?>.unmodifiable({
      for (final e in config.entries)
        if (e.key is String) e.key as String: _frozenJson(e.value),
    });

/// Quanto è grande un widget: [w] corsie per [h] righe.
class TileSpan {
  const TileSpan(this.w, this.h);

  final int w, h;

  TileSpan clampTo({required TileSpan min, required TileSpan max}) =>
      TileSpan(w.clamp(min.w, max.w), h.clamp(min.h, max.h));

  Map<String, Object?> toJson() => {'w': w, 'h': h};

  /// Interi, ridotti a 1..[kBoardMaxLanes] corsie e 1..[kBoardMaxRows]
  /// righe; altrimenti null.
  static TileSpan? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final w = json['w'];
    final h = json['h'];
    if (w is! int || h is! int) return null;
    return TileSpan(w.clamp(1, kBoardMaxLanes), h.clamp(1, kBoardMaxRows));
  }

  @override
  bool operator ==(Object other) =>
      other is TileSpan && other.w == w && other.h == h;

  @override
  int get hashCode => Object.hash(w, h);

  @override
  String toString() => '$w×$h';
}

/// Le celle fini della plancia larga: 12 colonne per corsia e 4 righe per
/// riga, così ogni `span` vi cade esatto.
const int kCanvasColumns = 48, kColumnsPerLane = 12, kCellsPerRow = 4;

/// Il posto scelto per un widget sulla plancia larga, in celle fini.
class BoardRect {
  const BoardRect(this.x, this.y, this.w, this.h);

  final int x, y, w, h;

  int get right => x + w;
  int get bottom => y + h;

  bool overlaps(BoardRect o) =>
      x < o.right && o.x < right && y < o.bottom && o.y < bottom;

  BoardRect copyWith({int? x, int? y, int? w, int? h}) =>
      BoardRect(x ?? this.x, y ?? this.y, w ?? this.w, h ?? this.h);

  Map<String, Object?> toJson() => {'x': x, 'y': y, 'w': w, 'h': h};

  /// Quattro interi, riportati dentro le 48 colonne; altrimenti null.
  static BoardRect? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final x = json['x'], y = json['y'], w = json['w'], h = json['h'];
    if (x is! int || y is! int || w is! int || h is! int) return null;
    final width = w.clamp(1, kCanvasColumns);
    return BoardRect(
      x.clamp(0, kCanvasColumns - width),
      y.clamp(0, 10000),
      width,
      h.clamp(1, kBoardMaxRows * kCellsPerRow),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BoardRect &&
      other.x == x &&
      other.y == y &&
      other.w == w &&
      other.h == h;

  @override
  int get hashCode => Object.hash(x, y, w, h);

  @override
  String toString() => '$w×$h @ $x,$y';
}

/// Un widget sulla plancia. L'[id] è unico nella plancia; il [type] dice
/// quale widget disegnare (più istanze dello stesso tipo hanno id diversi).
class BoardTile {
  const BoardTile({
    required this.id,
    required this.type,
    required this.span,
    this.config = const {},
    this.rect,
  });

  final String id, type;
  final TileSpan span;

  /// Il posto scelto sulla plancia larga (4 corsie). Null su tutti i widget:
  /// la plancia segue ordine e [span], com'era prima che si potesse
  /// disporre liberamente. Le versioni vecchie lo ignorano.
  final BoardRect? rect;

  /// Le impostazioni del widget. Da [tryFromJson], [copyWith] e
  /// `BoardLayout.setConfig` arriva una copia profonda immutabile; il
  /// costruttore `const` tiene quella che riceve.
  final Map<String, Object?> config;

  BoardTile copyWith({
    TileSpan? span,
    Map<String, Object?>? config,
    BoardRect? rect,
  }) => BoardTile(
    id: id,
    type: type,
    span: span ?? this.span,
    config: config == null ? this.config : _frozenConfig(config),
    rect: rect ?? this.rect,
  );

  /// Lo stesso widget, senza un posto suo.
  BoardTile withoutRect() => rect == null
      ? this
      : BoardTile(id: id, type: type, span: span, config: config);

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type,
    'span': span.toJson(),
    'config': config,
    'rect': ?rect?.toJson(),
  };

  /// Tollerante campo per campo: senza un `type` non vuoto è null; un id
  /// mancante diventa il tipo, uno span rotto 1×3, una config che non è una
  /// mappa `{}`, e quella letta è immutabile, come in [copyWith]. Un tipo
  /// sconosciuto si conserva: un ritorno a una versione vecchia non perde i
  /// widget.
  static BoardTile? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final type = json['type'];
    if (type is! String || type.isEmpty) return null;
    final id = json['id'];
    final config = json['config'];
    return BoardTile(
      id: id is String && id.isNotEmpty ? id : type,
      type: type,
      span: TileSpan.tryFromJson(json['span']) ?? const TileSpan(1, 3),
      config: config is Map ? _frozenConfig(config) : const {},
      rect: BoardRect.tryFromJson(json['rect']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BoardTile &&
      other.id == id &&
      other.type == type &&
      other.span == span &&
      other.rect == rect &&
      jsonValueEquals(other.config, config);

  @override
  int get hashCode => Object.hash(id, type, span, rect, config.length);

  @override
  String toString() => 'BoardTile($id, $type, $span, $config)';
}

/// La plancia intera: i widget nell'ordine di lettura, che è anche l'ordine
/// di Tab. Immutabile: ogni modifica ne crea una nuova.
class BoardLayout {
  static const int version = 2;

  const BoardLayout(this.tiles);

  final List<BoardTile> tiles;

  /// I widget di [kDesignedBoard] il cui tipo è in [available], in
  /// quell'ordine.
  factory BoardLayout.defaults(Set<String> available) => BoardLayout(
    List.unmodifiable([
      for (final t in kDesignedBoard)
        if (available.contains(t.type)) t,
    ]),
  );

  /// Dalla plancia v1 (`dashboard_sections_v1`): quella di default diventa
  /// la disposizione predefinita; una personalizzata tiene i suoi tipi
  /// visibili nel suo ordine, con le dimensioni predefinite. `ribbon`
  /// confluisce nel Core e non diventa un widget.
  factory BoardLayout.fromV1(
    List<String> visibleV1Ids, {
    required bool v1IsDefault,
    required Set<String> available,
  }) {
    if (v1IsDefault) return BoardLayout.defaults(available);
    final seen = <String>{};
    return BoardLayout(
      List.unmodifiable([
        for (final id in visibleV1Ids)
          if (id != 'ribbon' && available.contains(id) && seen.add(id))
            BoardTile(id: id, type: id, span: designedSpan(id)),
      ]),
    );
  }

  /// Qualcuno ha un posto scelto: la plancia larga lo rispetta.
  bool get isPlaced => tiles.any((t) => t.rect != null);

  BoardTile? byId(String id) {
    for (final t in tiles) {
      if (t.id == id) return t;
    }
    return null;
  }

  int indexOf(String id) => tiles.indexWhere((t) => t.id == id);

  /// Sposta il widget da [from] alla posizione finale [to] (semantica di
  /// `ReorderableListView.onReorderItem`, come `DashboardLayout.move`).
  BoardLayout move(int from, int to) {
    if (from < 0 || from >= tiles.length) return this;
    final list = [...tiles];
    final item = list.removeAt(from);
    list.insert(to.clamp(0, list.length), item);
    return BoardLayout(List.unmodifiable(list));
  }

  /// Un passo avanti o indietro (il menu ⋯ della tastiera); ai bordi non fa
  /// nulla.
  BoardLayout moveBy(String id, int delta) {
    final from = indexOf(id);
    final to = from + delta;
    if (from < 0 || delta == 0 || to < 0 || to >= tiles.length) return this;
    return move(from, to);
  }

  /// Mette [id] subito prima di [targetId] (il rilascio di un trascinamento).
  BoardLayout moveBefore(String id, String targetId) {
    final from = indexOf(id);
    if (from < 0 || id == targetId || indexOf(targetId) < 0) return this;
    final list = [...tiles];
    final item = list.removeAt(from);
    list.insert(list.indexWhere((t) => t.id == targetId), item);
    return BoardLayout(List.unmodifiable(list));
  }

  BoardLayout resize(String id, TileSpan span) =>
      _update(id, (t) => t.copyWith(span: span));

  BoardLayout setConfig(String id, Map<String, Object?> config) =>
      _update(id, (t) => t.copyWith(config: config));

  BoardLayout remove(String id) {
    if (indexOf(id) < 0) return this;
    return BoardLayout(
      List.unmodifiable([
        for (final t in tiles)
          if (t.id != id) t,
      ]),
    );
  }

  /// In fondo; un id già presente non fa nulla.
  BoardLayout add(BoardTile tile) {
    if (indexOf(tile.id) >= 0) return this;
    return BoardLayout(List.unmodifiable([...tiles, tile]));
  }

  BoardLayout _update(String id, BoardTile Function(BoardTile) change) {
    if (indexOf(id) < 0) return this;
    return BoardLayout(
      List.unmodifiable([for (final t in tiles) t.id == id ? change(t) : t]),
    );
  }

  /// Con [known], anche i tipi che chi scrive conosce (vedi [knownFromJson]),
  /// in ordine alfabetico.
  Map<String, Object?> toJson({Set<String>? known}) => {
    'version': version,
    'tiles': [for (final t in tiles) t.toJson()],
    if (known != null) 'known': [...known]..sort(),
  };

  /// I tipi di widget che conosceva la build che ha scritto [json]: un tipo
  /// conosciuto e assente dalla plancia l'ha tolto l'utente. Senza `known`
  /// (le build delle prime quattro tile non lo scrivevano) sono
  /// [kFirstBoardTypes].
  static Set<String> knownFromJson(Object? json) {
    final known = json is Map ? json['known'] : null;
    if (known is! List) return kFirstBoardTypes;
    return {
      for (final t in known)
        if (t is String) t,
    };
  }

  /// Questa plancia salvata da una build che conosceva i tipi [known], con i
  /// tipi di [kDesignedBoard] arrivati dopo: quelli che questa build disegna
  /// ([available]), non in [known] e non già sulla plancia. Ognuno va al suo
  /// posto di progetto, prima del primo widget della plancia che lo segue in
  /// [kDesignedBoard] (altrimenti in fondo); i widget dell'utente restano
  /// com'erano, ordine e dimensioni compresi.
  ///
  /// Una plancia mai personalizzata, cioè uguale alla predefinita della
  /// build che l'ha scritta ([kEarlierDesignedBoards]), diventa intera la
  /// predefinita di oggi, dimensioni nuove comprese.
  BoardLayout withNewTypes({
    required Set<String> available,
    required Set<String> known,
  }) {
    final fresh = [
      for (final t in kDesignedBoard)
        if (available.contains(t.type) &&
            !known.contains(t.type) &&
            byId(t.id) == null &&
            !tiles.any((b) => b.type == t.type))
          t,
    ];
    if (fresh.isEmpty) return this;
    if (_isEarlierDesignedBoard(known) && available.containsAll(known)) {
      return BoardLayout.defaults(available);
    }
    final list = [...tiles];
    for (final t in fresh) {
      final after = kDesignedBoard.skip(kDesignedBoard.indexOf(t) + 1);
      var at = list.length;
      for (final next in after) {
        final i = list.indexWhere((b) => b.type == next.type);
        if (i >= 0) {
          at = i;
          break;
        }
      }
      list.insert(at, t);
    }
    return BoardLayout(List.unmodifiable(list));
  }

  bool _isEarlierDesignedBoard(Set<String> known) {
    for (final board in kEarlierDesignedBoards) {
      final types = {for (final t in board) t.type};
      if (types.length == known.length &&
          types.containsAll(known) &&
          this == BoardLayout(board)) {
        return true;
      }
    }
    return false;
  }

  /// Null quando non è una mappa o `tiles` non è una lista. I widget
  /// illeggibili si scartano uno per uno; di due id uguali resta il primo.
  static BoardLayout? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final raw = json['tiles'];
    if (raw is! List) return null;
    final seen = <String>{};
    final tiles = <BoardTile>[];
    for (final item in raw) {
      final tile = BoardTile.tryFromJson(item);
      if (tile != null && seen.add(tile.id)) tiles.add(tile);
    }
    return BoardLayout(List.unmodifiable(tiles));
  }

  @override
  bool operator ==(Object other) {
    if (other is! BoardLayout || other.tiles.length != tiles.length) {
      return false;
    }
    for (var i = 0; i < tiles.length; i++) {
      if (other.tiles[i] != tiles[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(tiles);

  @override
  String toString() => 'BoardLayout($tiles)';
}

/// La disposizione predefinita (spec §4.3), pensata per 4 corsie. Gli id
/// coincidono con i tipi.
const List<BoardTile> kDesignedBoard = [
  // La prima riga è alta quattro righe e a 4 corsie è piena: Ultimo progetto
  // 2×4 e, accanto, il Core 1×4 e le Azioni rapide 1×4.
  BoardTile(id: 'lastProject', type: 'lastProject', span: TileSpan(2, 4)),
  BoardTile(id: 'core', type: 'core', span: TileSpan(1, 4)),
  BoardTile(id: 'quickActions', type: 'quickActions', span: TileSpan(1, 4)),
  BoardTile(id: 'projects', type: 'projects', span: TileSpan(4, 5)),
  BoardTile(id: 'news', type: 'news', span: TileSpan(2, 4)),
  BoardTile(id: 'github', type: 'github', span: TileSpan(2, 4)),
  // 1×4: in una corsia le tre scelte e il risparmio energia si vedono
  // senza scorrere (a 1×3 «Proattivo» finiva sotto il bordo).
  BoardTile(id: 'autonomy', type: 'autonomy', span: TileSpan(1, 4)),
  BoardTile(id: 'recap', type: 'recap', span: TileSpan(2, 2)),
];

/// I tipi che conoscevano le build delle prime quattro tile: una v2 senza
/// `known` l'ha scritta una di loro.
const Set<String> kFirstBoardTypes = {'core', 'projects', 'autonomy', 'recap'};

/// Le disposizioni predefinite che build precedenti scrivevano, quando una
/// dimensione di progetto è cambiata dopo: chi l'ha ancora salvata così non
/// l'ha mai personalizzata, e riceve la predefinita di oggi intera. Ognuna
/// vale per la build i cui tipi conosciuti sono esattamente i suoi. Chi cambia
/// una dimensione in [kDesignedBoard] aggiunge qui la disposizione di prima.
const List<List<BoardTile>> kEarlierDesignedBoards = [
  // Prime quattro tile: Core 1×3, prima di «Ultimo progetto».
  [
    BoardTile(id: 'core', type: 'core', span: TileSpan(1, 3)),
    BoardTile(id: 'projects', type: 'projects', span: TileSpan(4, 5)),
    BoardTile(id: 'autonomy', type: 'autonomy', span: TileSpan(1, 4)),
    BoardTile(id: 'recap', type: 'recap', span: TileSpan(2, 2)),
  ],
];

/// La dimensione di [type] in [kDesignedBoard]; 1×3 per gli altri tipi.
TileSpan designedSpan(String type) {
  for (final t in kDesignedBoard) {
    if (t.type == type) return t.span;
  }
  return const TileSpan(1, 3);
}
