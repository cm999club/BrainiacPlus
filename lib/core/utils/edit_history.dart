/// Cronologia di Ctrl+Z / Ctrl+Maiusc+Z per un campo di testo dell'app.
///
/// Dart puro: la tengono il composer della chat (testo più chip) e l'editor
/// dei file (solo testo). Il campo di Flutter ne ha già una sua, ma non
/// basta: non conosce le chip del composer, non parte dal testo vuoto
/// (un valore senza selezione non entra), e un file aperto dopo un altro
/// restava nella stessa cronologia, così Ctrl+Z riportava il file di prima.
///
/// Le battute vicine si uniscono in un passo solo, come negli editor: un
/// Ctrl+Z toglie una parola, non una lettera. Un passo nuovo comincia dopo
/// una pausa ([pause]), dopo uno spazio o un a capo, e a ogni cambiamento
/// che non è una battuta (incolla, chip, dettatura, Tab, Invio dell'editor).
class EditHistory<T> {
  EditHistory(
    T initial, {
    this.limit = 200,
    this.pause = const Duration(milliseconds: 900),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       _undo = [initial];

  /// Quanti passi indietro si tengono al massimo.
  final int limit;

  /// Oltre questa pausa una battuta apre un passo nuovo.
  final Duration pause;

  final DateTime Function() _clock;

  /// In fondo il più vecchio, in cima il valore attuale.
  final List<T> _undo;
  final List<T> _redo = [];

  /// Il passo in cima accetta ancora battute fino a questo momento.
  DateTime? _openUntil;

  T get current => _undo.last;
  bool get canUndo => _undo.length > 1;
  bool get canRedo => _redo.isNotEmpty;

  /// Registra [value], il valore nuovo del campo.
  ///
  /// Con [typing] è una battuta: si unisce al passo in cima se è ancora
  /// aperto. [closes] chiude il passo dopo questa battuta (uno spazio, un a
  /// capo): la prossima ne apre uno nuovo.
  void record(T value, {bool typing = false, bool closes = false}) {
    if (value == current) return;
    final now = _clock();
    final open = _openUntil;
    if (typing && open != null && now.isBefore(open) && _undo.length > 1) {
      _undo[_undo.length - 1] = value;
    } else {
      _undo.add(value);
      if (_undo.length > limit + 1) _undo.removeAt(0);
    }
    _redo.clear();
    _openUntil = typing && !closes ? now.add(pause) : null;
  }

  /// Il valore di prima, o null se non c'è niente da annullare.
  T? undo() {
    if (!canUndo) return null;
    _redo.add(_undo.removeLast());
    _openUntil = null;
    return current;
  }

  /// Il valore annullato per ultimo, o null.
  T? redo() {
    if (!canRedo) return null;
    _undo.add(_redo.removeLast());
    _openUntil = null;
    return current;
  }

  /// Riparte da [value] senza passi indietro: un file appena aperto, un
  /// messaggio appena mandato.
  void reset(T value) {
    _undo
      ..clear()
      ..add(value);
    _redo.clear();
    _openUntil = null;
  }

  /// Passa ogni passo, avanti e indietro, da [replace]: una chip che riceve
  /// il suo testo dopo, senza che un Ctrl+Z rimetta la versione vuota.
  void updateAll(T Function(T value) replace) {
    for (var i = 0; i < _undo.length; i++) {
      _undo[i] = replace(_undo[i]);
    }
    for (var i = 0; i < _redo.length; i++) {
      _redo[i] = replace(_redo[i]);
    }
  }
}

/// Se il passaggio da [before] a [after] è una battuta: al più due
/// caratteri in più o in meno, e il resto uguale prima e dopo il punto
/// cambiato. Un incolla o una sostituzione non lo sono.
({bool typing, bool closes}) typingStep(String before, String after) {
  final diff = after.length - before.length;
  if (diff.abs() > 2 || diff == 0) return (typing: false, closes: false);
  var start = 0;
  final shorter = diff > 0 ? before : after;
  final longer = diff > 0 ? after : before;
  while (start < shorter.length && shorter[start] == longer[start]) {
    start++;
  }
  final tail = shorter.length - start;
  if (shorter.substring(start) !=
      longer.substring(longer.length - tail, longer.length)) {
    return (typing: false, closes: false);
  }
  final changed = longer.substring(start, start + diff.abs());
  return (typing: true, closes: diff > 0 && changed.trim().isEmpty);
}
