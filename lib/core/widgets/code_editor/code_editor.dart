import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../features/ai_assistant/widgets/chat/code_highlight.dart';
import '../../../features/ai_assistant/widgets/chat/markdown_text.dart'
    show codeTokenStyle;
import '../../l10n/l10n.dart';
import '../../platform/primary_shortcut.dart';
import '../cosmic/cosmic_backdrop.dart' show Neon;
import '../../utils/edit_history.dart';
import 'code_text_ops.dart';

export 'code_text_ops.dart';

/// Il testo dell'editor: colora il codice mentre si scrive e accende le
/// occorrenze della ricerca. Mentre una tastiera IME compone una parola
/// lascia il disegno di Flutter (con la sottolineatura della composizione).
class CodeEditorController extends TextEditingController {
  CodeEditorController({super.text, String? language}) : _language = language {
    _history = EditHistory(value);
  }

  late final EditHistory<TextEditingValue> _history;
  bool _restoring = false;

  /// Mette [text] nell'editor come testo di partenza (un file aperto, letto
  /// di nuovo dal disco, una bozza scartata): Ctrl+Z non torna più indietro
  /// di qui. Prima un file aperto dopo un altro restava nella stessa
  /// cronologia: Ctrl+Z riportava il testo del file di prima, e Ctrl+S lo
  /// salvava sopra quello aperto.
  void load(String text, {int caret = 0}) {
    final next = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret.clamp(0, text.length)),
    );
    _restoring = true;
    try {
      value = next;
    } finally {
      _restoring = false;
    }
    _history.reset(next);
  }

  bool _ownStep = false;

  /// Un cambiamento fatto dall'editor (Tab, Invio col rientro, Sostituisci):
  /// un passo di Ctrl+Z suo, mai unito alle battute intorno.
  void applyEdit(TextEditingValue next) {
    _ownStep = true;
    try {
      value = next;
    } finally {
      _ownStep = false;
    }
  }

  bool get canUndo => _history.canUndo;
  bool get canRedo => _history.canRedo;

  /// Ctrl+Z: torna al passo di prima. False se non c'era niente.
  bool undo() => _restore(_history.undo());

  /// Ctrl+Maiusc+Z (o Ctrl+Y): rifà il passo annullato.
  bool redo() => _restore(_history.redo());

  bool _restore(TextEditingValue? to) {
    if (to == null) return false;
    _restoring = true;
    try {
      value = to.selection.isValid
          ? to
          : to.copyWith(
              selection: TextSelection.collapsed(offset: to.text.length),
            );
    } finally {
      _restoring = false;
    }
    return true;
  }

  @override
  set value(TextEditingValue next) {
    final before = super.value;
    super.value = next;
    if (_restoring) return;
    // Lettere in composizione (IME) entrano quando la parola è fatta.
    if (next.composing.isValid && !next.composing.isCollapsed) return;
    if (before.text == next.text) return;
    final step = _ownStep
        ? (typing: false, closes: false)
        : typingStep(before.text, next.text);
    _history.record(next, typing: step.typing, closes: step.closes);
  }

  String? _language;
  String? get language => _language;
  set language(String? value) {
    if (value == _language) return;
    _language = value;
    _tokensFor = null;
    notifyListeners();
  }

  List<TextRange> _matches = const [];
  int _current = -1;

  /// Le occorrenze accese e quella corrente (-1 nessuna).
  List<TextRange> get matches => _matches;
  int get currentMatch => _current;

  void showMatches(List<TextRange> matches, int current) {
    _matches = matches;
    _current = current;
    notifyListeners();
  }

  void clearMatches() {
    if (_matches.isEmpty) return;
    showMatches(const [], -1);
  }

  String? _tokensFor;
  String? _tokensLanguage;
  List<CodeToken> _tokens = const [];

  List<CodeToken> _tokensOf(String code) {
    if (!identical(code, _tokensFor) || _tokensLanguage != _language) {
      _tokens = highlightCode(code, _language);
      _tokensFor = code;
      _tokensLanguage = _language;
    }
    return _tokens;
  }

  static final _matchBg = Neon.orange.withValues(alpha: 0.30);
  static final _currentBg = Neon.magenta.withValues(alpha: 0.55);

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (withComposing && value.isComposingRangeValid) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final code = text;
    final out = <InlineSpan>[];
    var pos = 0;
    var mi = 0;
    for (final t in _tokensOf(code)) {
      final end = pos + t.text.length;
      final base = codeTokenStyle(t.kind);
      var s = pos;
      while (s < end) {
        while (mi < _matches.length && _matches[mi].end <= s) {
          mi++;
        }
        if (mi < _matches.length && _matches[mi].start <= s) {
          final e = math.min(end, _matches[mi].end);
          out.add(
            TextSpan(
              text: code.substring(s, e),
              style: (base ?? const TextStyle()).copyWith(
                backgroundColor: mi == _current ? _currentBg : _matchBg,
              ),
            ),
          );
          s = e;
        } else {
          final e = mi < _matches.length
              ? math.min(end, _matches[mi].start)
              : end;
          out.add(TextSpan(text: code.substring(s, e), style: base));
          s = e;
        }
      }
      pos = end;
    }
    return TextSpan(style: style, children: out);
  }
}

/// Un editor di codice come quelli degli IDE: numeri di riga, la riga del
/// cursore accesa, colori del linguaggio mentre si scrive, niente a capo
/// (si scorre di lato), Tab/Maiusc+Tab che rientrano anche più righe, Invio
/// che tiene il rientro, Ctrl+F per cercare (e sostituire, «:42» per andare
/// alla riga 42), Ctrl+S che salva, e una barra di stato con riga e colonna.
///
/// Lo usano l'editor dei file del progetto, la finestra del documento e il
/// pannello dei file della chat: uno solo, così migliora ovunque insieme.
class CodeEditor extends StatefulWidget {
  final CodeEditorController controller;
  final bool readOnly;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSave;
  final bool autofocus;
  final double fontSize;
  final bool showStatusBar;

  /// Quello che la barra di stato mostra a destra (il contatore, un chip).
  final Widget? statusTrailing;

  const CodeEditor({
    super.key,
    required this.controller,
    this.readOnly = false,
    this.onChanged,
    this.onSave,
    this.autofocus = false,
    this.fontSize = 13,
    this.showStatusBar = true,
    this.statusTrailing,
  });

  @override
  State<CodeEditor> createState() => CodeEditorState();
}

class CodeEditorState extends State<CodeEditor> {
  final _focus = FocusNode(debugLabel: 'code-editor');
  final _vScroll = ScrollController();
  final _hScroll = ScrollController();
  final _find = TextEditingController();
  final _replace = TextEditingController();
  final _findFocus = FocusNode(debugLabel: 'code-editor-find');

  bool _findOpen = false;
  bool _replaceOpen = false;
  bool _caseSensitive = false;

  // Misure del testo, ricalcolate quando cambiano carattere o scala.
  double _lineH = 18;
  double _charW = 8;
  Object? _metricsFor;

  String? _gutterFor;
  int _lineCount = 1;
  int _longest = 0;

  CodeEditorController get _c => widget.controller;

  TextStyle get _mono => TextStyle(
    fontFamily: 'monospace',
    fontSize: widget.fontSize,
    height: 1.45,
    color: const Color(0xFFE6E9F5),
  );

  StrutStyle get _strut => StrutStyle(
    fontFamily: 'monospace',
    fontSize: widget.fontSize,
    height: 1.45,
    forceStrutHeight: true,
  );

  @override
  void initState() {
    super.initState();
    _c.addListener(_onText);
    _focus.addListener(_repaint);
    _onText();
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.requestFocus();
      });
    }
  }

  @override
  void didUpdateWidget(CodeEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onText);
      widget.controller.addListener(_onText);
      _gutterFor = null;
      _onText();
    }
  }

  @override
  void dispose() {
    _c.removeListener(_onText);
    _focus.dispose();
    _vScroll.dispose();
    _hScroll.dispose();
    _find.dispose();
    _replace.dispose();
    _findFocus.dispose();
    super.dispose();
  }

  void _repaint() {
    if (mounted) setState(() {});
  }

  void _onText() {
    final text = _c.text;
    if (!identical(text, _gutterFor)) {
      _gutterFor = text;
      _lineCount = '\n'.allMatches(text).length + 1;
      _longest = longestLineColumns(text);
      if (_findOpen) _refreshMatches(keepCurrent: true);
    }
    _repaint();
  }

  void _measure(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final key = (scaler, widget.fontSize);
    if (key == _metricsFor) return;
    _metricsFor = key;
    final painter = TextPainter(
      text: TextSpan(text: '0000000000', style: _mono),
      strutStyle: _strut,
      textScaler: scaler,
      textDirection: TextDirection.ltr,
    )..layout();
    _charW = painter.width / 10;
    _lineH = painter.height;
    painter.dispose();
  }

  void _setValue(TextEditingValue next) {
    if (next == _c.value) return;
    _c.applyEdit(next);
    widget.onChanged?.call(next.text);
  }

  KeyEventResult _onEditorKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final primary = keys.isControlPressed || keys.isMetaPressed;
    final key = event.logicalKey;
    if (primary && key == LogicalKeyboardKey.keyS) {
      widget.onSave?.call();
      return KeyEventResult.handled;
    }
    if (primary && key == LogicalKeyboardKey.keyF) {
      openFind();
      return KeyEventResult.handled;
    }
    if (primary && key == LogicalKeyboardKey.keyH && !widget.readOnly) {
      openFind(replace: true);
      return KeyEventResult.handled;
    }
    if (primary && key == LogicalKeyboardKey.keyG) {
      openFind(query: ':');
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.f3) {
      _step(keys.isShiftPressed ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && _findOpen) {
      closeFind();
      return KeyEventResult.handled;
    }
    // Ctrl+Z, Ctrl+Maiusc+Z e Ctrl+Y: la cronologia è dell'editor (vedi
    // [CodeEditorController.load]), non quella del campo di Flutter.
    if (primary && !widget.readOnly && !keys.isAltPressed) {
      final z = key == LogicalKeyboardKey.keyZ;
      final y = key == LogicalKeyboardKey.keyY;
      if (z || y) {
        final changed = z && !keys.isShiftPressed ? _c.undo() : _c.redo();
        if (changed) {
          widget.onChanged?.call(_c.text);
          _reveal(_c.selection.isValid ? _c.selection.extentOffset : 0);
        }
        return KeyEventResult.handled;
      }
    }
    if (widget.readOnly || primary || keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    if (_c.value.isComposingRangeValid) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.tab) {
      _setValue(indentLines(_c.value, outdent: keys.isShiftPressed));
      return KeyEventResult.handled;
    }
    if ((key == LogicalKeyboardKey.enter ||
            key == LogicalKeyboardKey.numpadEnter) &&
        !keys.isShiftPressed) {
      _setValue(newlineWithIndent(_c.value));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  // ── Ricerca ──────────────────────────────────────────────────────────

  /// Apre la barra della ricerca (con [replace] anche la sostituzione),
  /// col testo selezionato se sta su una riga.
  void openFind({bool replace = false, String? query}) {
    final sel = _c.selection;
    String? seed = query;
    if (seed == null && sel.isValid && !sel.isCollapsed) {
      final picked = sel.textInside(_c.text);
      if (!picked.contains('\n') && picked.length <= 200) seed = picked;
    }
    setState(() {
      _findOpen = true;
      _replaceOpen = replace && !widget.readOnly;
    });
    if (seed != null) {
      _find.value = TextEditingValue(
        text: seed,
        selection: TextSelection.collapsed(offset: seed.length),
      );
    } else {
      _find.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _find.text.length,
      );
    }
    _refreshMatches();
    _findFocus.requestFocus();
  }

  void closeFind() {
    final m = _c.matches;
    final cur = _c.currentMatch;
    final pick = (cur >= 0 && cur < m.length) ? m[cur] : null;
    _c.clearMatches();
    setState(() => _findOpen = false);
    if (pick != null) {
      _c.selection = TextSelection(
        baseOffset: pick.start,
        extentOffset: pick.end,
      );
    }
    _focus.requestFocus();
  }

  void _refreshMatches({bool keepCurrent = false}) {
    final q = _find.text;
    if (goToLineQuery(q) != null) {
      _c.clearMatches();
      _repaint();
      return;
    }
    final found = findMatches(_c.text, q, caseSensitive: _caseSensitive);
    var cur = -1;
    if (found.isNotEmpty) {
      if (keepCurrent && _c.currentMatch >= 0) {
        cur = _c.currentMatch.clamp(0, found.length - 1);
      } else {
        final caret = _c.selection.isValid ? _c.selection.start : 0;
        cur = found.indexWhere((r) => r.start >= caret);
        if (cur < 0) cur = 0;
      }
    }
    _c.showMatches(found, cur);
    if (cur >= 0 && !keepCurrent) _reveal(found[cur].start);
  }

  void _step(int by) {
    final m = _c.matches;
    if (m.isEmpty) {
      if (!_findOpen) openFind();
      return;
    }
    final next = ((_c.currentMatch + by) % m.length + m.length) % m.length;
    _c.showMatches(m, next);
    _reveal(m[next].start);
  }

  void _submitFind({bool back = false}) {
    final line = goToLineQuery(_find.text);
    if (line != null) {
      final at = offsetOfLine(_c.text, line);
      setState(() => _findOpen = false);
      _c.selection = TextSelection.collapsed(offset: at);
      _reveal(at);
      _focus.requestFocus();
      return;
    }
    _step(back ? -1 : 1);
  }

  void _replaceOne() {
    final m = _c.matches;
    final cur = _c.currentMatch;
    if (widget.readOnly || cur < 0 || cur >= m.length) return;
    final r = m[cur];
    final with_ = _replace.text;
    final text = _c.text.replaceRange(r.start, r.end, with_);
    _setValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: r.start + with_.length),
      ),
    );
    final found = findMatches(text, _find.text, caseSensitive: _caseSensitive);
    var next = found.indexWhere((x) => x.start >= r.start + with_.length);
    if (next < 0 && found.isNotEmpty) next = 0;
    _c.showMatches(found, next);
    if (next >= 0) _reveal(found[next].start);
  }

  void _replaceAll() {
    final m = _c.matches;
    if (widget.readOnly || m.isEmpty) return;
    final with_ = _replace.text;
    final buf = StringBuffer();
    var last = 0;
    for (final r in m) {
      buf
        ..write(_c.text.substring(last, r.start))
        ..write(with_);
      last = r.end;
    }
    buf.write(_c.text.substring(last));
    _setValue(
      TextEditingValue(
        text: buf.toString(),
        selection: const TextSelection.collapsed(offset: 0),
      ),
    );
    _c.clearMatches();
  }

  /// Porta [offset] dentro la vista: in verticale a un terzo dall'alto, di
  /// lato solo se è fuori.
  void _reveal(int offset) {
    final pos = caretPosition(_c.text, offset);
    if (_vScroll.hasClients) {
      final p = _vScroll.position;
      final y = (pos.line - 1) * _lineH;
      if (y < p.pixels || y > p.pixels + p.viewportDimension - _lineH * 2) {
        _vScroll.jumpTo(
          (y - p.viewportDimension / 3).clamp(0, p.maxScrollExtent),
        );
      }
    }
    if (_hScroll.hasClients) {
      final p = _hScroll.position;
      final x = (pos.column - 1) * _charW;
      if (x < p.pixels || x > p.pixels + p.viewportDimension - _charW * 8) {
        _hScroll.jumpTo(
          (x - p.viewportDimension / 2).clamp(0, p.maxScrollExtent),
        );
      }
    }
  }

  // ── Disegno ──────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    _measure(context);
    final l10n = context.l10n;
    final sel = _c.selection;
    final caret = caretPosition(_c.text, sel.isValid ? sel.extentOffset : 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_findOpen) _findBar(l10n),
        Expanded(child: _body(caret.line)),
        if (widget.showStatusBar) _statusBar(l10n, caret),
      ],
    );
  }

  Widget _body(int caretLine) {
    final digits = math.max(3, '$_lineCount'.length);
    final gutterW = digits * _charW + 22;
    const pad = EdgeInsets.symmetric(vertical: 10);
    return DecoratedBox(
      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.28)),
      child: LayoutBuilder(
        builder: (context, box) {
          final viewH = box.maxHeight.isFinite ? box.maxHeight : 400.0;
          final textW = math.max(
            box.maxWidth - gutterW,
            _longest * _charW + _charW * 6,
          );
          final minLines = math.max(
            1,
            ((viewH - pad.vertical) / _lineH).floor(),
          );
          return Scrollbar(
            controller: _vScroll,
            notificationPredicate: (n) =>
                n.depth == 0 && n.metrics.axis == Axis.vertical,
            child: Scrollbar(
              controller: _hScroll,
              notificationPredicate: (n) =>
                  n.depth == 1 && n.metrics.axis == Axis.horizontal,
              child: SingleChildScrollView(
                controller: _vScroll,
                padding: pad,
                child: Stack(
                  children: [
                    if (_focus.hasFocus || widget.readOnly)
                      Positioned(
                        key: const ValueKey('code.editor.caretLine'),
                        top: (caretLine - 1) * _lineH,
                        left: 0,
                        right: 0,
                        height: _lineH,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(
                                alpha: _focus.hasFocus ? 0.06 : 0.03,
                              ),
                              border: Border(
                                left: BorderSide(
                                  color: Neon.magenta.withValues(
                                    alpha: _focus.hasFocus ? 0.8 : 0.3,
                                  ),
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _gutter(gutterW, caretLine),
                        Expanded(
                          child: SingleChildScrollView(
                            controller: _hScroll,
                            scrollDirection: Axis.horizontal,
                            child: SizedBox(
                              width: textW,
                              child: _field(minLines),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _gutter(double width, int caretLine) {
    final before = caretLine > 1
        ? [for (var i = 1; i < caretLine; i++) '$i'].join('\n')
        : '';
    final after = caretLine < _lineCount
        ? [for (var i = caretLine + 1; i <= _lineCount; i++) '$i'].join('\n')
        : '';
    final dim = _mono.copyWith(color: Colors.white.withValues(alpha: 0.55));
    return ExcludeSemantics(
      child: SizedBox(
        key: const ValueKey('code.editor.gutter'),
        width: width,
        child: Padding(
          padding: const EdgeInsets.only(right: 14),
          child: Text.rich(
            TextSpan(
              children: [
                if (before.isNotEmpty) TextSpan(text: '$before\n', style: dim),
                TextSpan(
                  text: '$caretLine',
                  style: _mono.copyWith(
                    color: _focus.hasFocus ? Neon.peach : Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (after.isNotEmpty) TextSpan(text: '\n$after', style: dim),
              ],
            ),
            textAlign: TextAlign.right,
            strutStyle: _strut,
            softWrap: false,
          ),
        ),
      ),
    );
  }

  Widget _field(int minLines) => Focus(
    onKeyEvent: _onEditorKey,
    skipTraversal: true,
    canRequestFocus: false,
    child: TextField(
      key: const ValueKey('code.editor'),
      controller: _c,
      focusNode: _focus,
      readOnly: widget.readOnly,
      showCursor: true,
      onChanged: widget.onChanged,
      maxLines: null,
      minLines: minLines,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      autocorrect: false,
      enableSuggestions: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      cursorColor: Neon.magenta,
      cursorWidth: 2,
      style: _mono,
      strutStyle: _strut,
      scrollPhysics: const NeverScrollableScrollPhysics(),
      decoration: const InputDecoration.collapsed(hintText: null),
    ),
  );

  Widget _findBar(AppLocalizations l10n) {
    final m = _c.matches;
    final goTo = goToLineQuery(_find.text) != null;
    final count = _find.text.isEmpty || goTo
        ? ''
        : m.isEmpty
        ? l10n.codeEditorNoMatches
        : l10n.codeEditorMatchCount(_c.currentMatch + 1, m.length);
    return Focus(
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final keys = HardwareKeyboard.instance;
        final primary = keys.isControlPressed || keys.isMetaPressed;
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          closeFind();
          return KeyEventResult.handled;
        }
        if (primary && event.logicalKey == LogicalKeyboardKey.keyS) {
          widget.onSave?.call();
          return KeyEventResult.handled;
        }
        if (primary && event.logicalKey == LogicalKeyboardKey.keyF) {
          _find.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _find.text.length,
          );
          _findFocus.requestFocus();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.f3) {
          _step(keys.isShiftPressed ? -1 : 1);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Container(
        key: const ValueKey('code.editor.find'),
        padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
        decoration: BoxDecoration(
          color: Neon.deep.withValues(alpha: 0.92),
          border: Border(
            bottom: BorderSide(color: Neon.violet.withValues(alpha: 0.45)),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (!widget.readOnly)
                  _barIcon(
                    key: 'code.editor.toggleReplace',
                    icon: _replaceOpen
                        ? Icons.expand_more_rounded
                        : Icons.chevron_right_rounded,
                    tip: l10n.codeEditorReplace,
                    onTap: () => setState(() => _replaceOpen = !_replaceOpen),
                  ),
                Expanded(
                  child: _barField(
                    key: 'code.editor.findField',
                    controller: _find,
                    focus: _findFocus,
                    hint: l10n.codeEditorFindHint,
                    onChanged: (_) => _refreshMatches(),
                    onSubmit: () => _submitFind(
                      back: HardwareKeyboard.instance.isShiftPressed,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  count,
                  key: const ValueKey('code.editor.findCount'),
                  style: TextStyle(
                    color: m.isEmpty && _find.text.isNotEmpty && !goTo
                        ? Neon.peach
                        : Colors.white70,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(width: 4),
                _barIcon(
                  key: 'code.editor.case',
                  icon: Icons.text_fields_rounded,
                  tip: l10n.codeEditorMatchCase,
                  active: _caseSensitive,
                  onTap: () {
                    setState(() => _caseSensitive = !_caseSensitive);
                    _refreshMatches();
                  },
                ),
                _barIcon(
                  key: 'code.editor.prev',
                  icon: Icons.keyboard_arrow_up_rounded,
                  tip: l10n.codeEditorPrevious,
                  onTap: m.isEmpty ? null : () => _step(-1),
                ),
                _barIcon(
                  key: 'code.editor.next',
                  icon: Icons.keyboard_arrow_down_rounded,
                  tip: l10n.codeEditorNext,
                  onTap: m.isEmpty ? null : () => _step(1),
                ),
                _barIcon(
                  key: 'code.editor.closeFind',
                  icon: Icons.close_rounded,
                  tip: l10n.codeEditorCloseFind,
                  onTap: closeFind,
                ),
              ],
            ),
            if (_replaceOpen && !widget.readOnly) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  const SizedBox(width: 30),
                  Expanded(
                    child: _barField(
                      key: 'code.editor.replaceField',
                      controller: _replace,
                      hint: l10n.codeEditorReplaceHint,
                      onSubmit: _replaceOne,
                    ),
                  ),
                  const SizedBox(width: 6),
                  TextButton(
                    key: const ValueKey('code.editor.replaceOne'),
                    onPressed: m.isEmpty ? null : _replaceOne,
                    style: _barButton,
                    child: Text(l10n.codeEditorReplace),
                  ),
                  TextButton(
                    key: const ValueKey('code.editor.replaceAll'),
                    onPressed: m.isEmpty ? null : _replaceAll,
                    style: _barButton,
                    child: Text(l10n.codeEditorReplaceAll),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  static final _barButton = TextButton.styleFrom(
    foregroundColor: Colors.white,
    disabledForegroundColor: Colors.white38,
    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
    visualDensity: VisualDensity.compact,
  );

  Widget _barField({
    required String key,
    required TextEditingController controller,
    FocusNode? focus,
    required String hint,
    ValueChanged<String>? onChanged,
    required VoidCallback onSubmit,
  }) => SizedBox(
    height: 30,
    child: TextField(
      key: ValueKey(key),
      controller: controller,
      focusNode: focus,
      onChanged: onChanged,
      onSubmitted: (_) {
        onSubmit();
        focus?.requestFocus();
      },
      style: const TextStyle(fontSize: 13, color: Colors.white),
      cursorColor: Neon.magenta,
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: TextStyle(
          color: Colors.white.withValues(alpha: 0.55),
          fontSize: 13,
        ),
        filled: true,
        fillColor: Colors.black.withValues(alpha: 0.3),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: Neon.magenta.withValues(alpha: 0.7)),
        ),
      ),
    ),
  );

  Widget _barIcon({
    required String key,
    required IconData icon,
    required String tip,
    VoidCallback? onTap,
    bool active = false,
  }) => IconButton(
    key: ValueKey(key),
    tooltip: tip,
    onPressed: onTap,
    icon: Icon(icon, size: 18),
    color: active ? Neon.peach : Colors.white70,
    disabledColor: Colors.white24,
    style: IconButton.styleFrom(
      backgroundColor: active ? Neon.violet.withValues(alpha: 0.4) : null,
    ),
    visualDensity: VisualDensity.compact,
    constraints: const BoxConstraints.tightFor(width: 30, height: 30),
    padding: EdgeInsets.zero,
  );

  Widget _statusBar(AppLocalizations l10n, ({int line, int column}) caret) {
    final sel = _c.selection;
    final picked = sel.isValid && !sel.isCollapsed ? sel.end - sel.start : 0;
    const style = TextStyle(color: Colors.white70, fontSize: 11.5);
    final parts = [
      l10n.codeEditorPosition(caret.line, caret.column),
      if (picked > 0) l10n.codeEditorSelected(picked),
      l10n.codeEditorLines(_lineCount),
      if ((_c.language ?? '').isNotEmpty) _c.language!,
      if (widget.readOnly) l10n.codeEditorReadOnly,
    ];
    return Container(
      key: const ValueKey('code.editor.status'),
      height: 28,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              parts.join('  ·  '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style,
            ),
          ),
          ?widget.statusTrailing,
          _barIcon(
            key: 'code.editor.openFind',
            icon: Icons.search_rounded,
            tip: l10n.codeEditorFindTip.withKeys,
            onTap: () => _findOpen ? closeFind() : openFind(),
            active: _findOpen,
          ),
        ],
      ),
    );
  }
}

/// La scorciatoia per cercare nel file, per chi la mostra in un suggerimento.
SingleActivator get codeEditorFindActivator =>
    primaryActivator(LogicalKeyboardKey.keyF);
