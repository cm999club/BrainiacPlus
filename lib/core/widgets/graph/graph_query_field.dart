import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../graph/graph_query.dart';
import '../../theme/app_icons.dart';

/// A field that takes a graph query (spec F3 §6.1): the search on top,
/// «Filtra», a group's query. It says under itself what is wrong with a
/// query in error, and on focus, while empty, it suggests the examples its
/// graph knows ([suggestions] whose fields are all in [fields]); a tap puts
/// one in the field. The list opens under the field when it fits there,
/// else above when it fits there, else on the roomier side, scrolling: it
/// never leaves the window.
///
/// The field only shows: when a query applies (at once, after a pause, on
/// Enter) is the caller's, through [onChanged], [onSubmitted] and
/// [onFocusLost].
class GraphQueryField extends StatefulWidget {
  const GraphQueryField({
    super.key,
    required this.controller,
    required this.fields,
    required this.hintText,
    this.fieldKey,
    this.suggestions = const [],
    this.onChanged,
    this.onSubmitted,
    this.onFocusLost,
    this.onKeyEvent,
    this.showError = true,
    this.icon,
    this.trailing,
    this.fontSize = 12,
    this.autofocus = false,
  });

  final TextEditingController controller;

  /// The fields the query's graph knows: they decide what is an error and
  /// which suggestions apply.
  final Set<String> fields;

  final String hintText;

  /// The key of the text field itself (`graph.search`, `graph.filter`,
  /// `graph.group.<i>`).
  final Key? fieldKey;

  final List<QuerySuggestion> suggestions;

  /// Every edit, a picked suggestion included.
  final ValueChanged<String>? onChanged;

  /// Enter (or the keyboard's «done»).
  final VoidCallback? onSubmitted;

  /// The field lost the focus.
  final VoidCallback? onFocusLost;

  /// Keys on their way to the field, before it handles them (the search's
  /// Enter and Shift+Enter walk the matches).
  final FocusOnKeyEventCallback? onKeyEvent;

  /// False: the caller says what is wrong somewhere else (the search, whose
  /// row has no room under it).
  final bool showError;

  final IconData? icon;

  /// After the field, on its row (the search's ⏷).
  final Widget? trailing;

  final double fontSize;

  /// Takes the focus when first shown (a group just added).
  final bool autofocus;

  @override
  State<GraphQueryField> createState() => _GraphQueryFieldState();
}

class _GraphQueryFieldState extends State<GraphQueryField> {
  final _focus = FocusNode(debugLabel: 'GraphQueryField');
  final _overlay = OverlayPortalController();
  GraphQueryError? _error;

  @override
  void initState() {
    super.initState();
    _error = _parse();
    widget.controller.addListener(_onText);
    _focus.addListener(_onFocus);
  }

  @override
  void didUpdateWidget(GraphQueryField old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_onText);
      widget.controller.addListener(_onText);
    }
    _error = _parse();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onText);
    _focus.dispose();
    super.dispose();
  }

  GraphQueryError? _parse() =>
      GraphQuery.parse(widget.controller.text, fields: widget.fields).error;

  List<QuerySuggestion> get _suggestions =>
      suggestionsFor(widget.fields, widget.suggestions);

  void _onText() {
    final error = _parse();
    if (error?.message != _error?.message || error?.offset != _error?.offset) {
      setState(() => _error = error);
    }
    _syncSuggestions();
  }

  void _onFocus() {
    _syncSuggestions();
    if (!_focus.hasFocus) widget.onFocusLost?.call();
  }

  /// The list shows while the field has the focus and nothing in it.
  void _syncSuggestions() {
    final scheduler = SchedulerBinding.instance;
    if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      // Il testo cambiato da fuori durante una build («Azzera»): la lista
      // si aggiorna a frame finito.
      scheduler.addPostFrameCallback((_) {
        if (mounted) _syncSuggestions();
      });
      return;
    }
    final show =
        _focus.hasFocus &&
        widget.controller.text.isEmpty &&
        _suggestions.isNotEmpty;
    if (show == _overlay.isShowing) return;
    show ? _overlay.show() : _overlay.hide();
  }

  void _pick(QuerySuggestion s) {
    final c = widget.controller;
    final text = c.text.trim().isEmpty
        ? s.text
        : '${c.text.trimRight()} ${s.text}';
    c.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    widget.onChanged?.call(text);
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.showError ? _error : null;
    final border = error != null ? HudTheme.danger : HudTheme.accent;
    final field = Focus(
      skipTraversal: true,
      onKeyEvent: widget.onKeyEvent,
      child: TextField(
        key: widget.fieldKey,
        controller: widget.controller,
        focusNode: _focus,
        autofocus: widget.autofocus,
        onChanged: widget.onChanged,
        onSubmitted: (_) => widget.onSubmitted?.call(),
        // Invio non deve togliere il focus: si continua a scrivere.
        onEditingComplete: () {},
        // Senza la spaziatura del tema (0,5 px a lettera): a 37 caratteri
        // erano 18 px, quanto basta a tagliare la query più lunga dei preset
        // nel campo da 300 px.
        style: TextStyle(
          color: Colors.white,
          fontFamily: 'monospace',
          fontSize: widget.fontSize,
          letterSpacing: 0,
        ),
        cursorColor: HudTheme.accent,
        decoration: InputDecoration(
          isDense: true,
          hintText: widget.hintText,
          hintStyle: TextStyle(
            color: HudTheme.accent,
            fontFamily: 'monospace',
            fontSize: widget.fontSize - 1,
            letterSpacing: 0.5,
          ),
          prefixIcon: widget.icon == null
              ? null
              : Icon(
                  widget.icon,
                  size: 16,
                  color: HudTheme.accent.withValues(alpha: 0.6),
                ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 34,
            minHeight: 32,
          ),
          contentPadding: EdgeInsets.symmetric(
            horizontal: widget.icon == null ? 8 : 0,
            vertical: 9,
          ),
          filled: true,
          fillColor: HudTheme.panel.withValues(alpha: 0.6),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: border.withValues(alpha: 0.35)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: border.withValues(alpha: 0.75)),
          ),
        ),
      ),
    );
    // La lista si dispone al layout, sapendo dove sta il campo: lo segue
    // quando il pannello scorre.
    final row = OverlayPortal.overlayChildLayoutBuilder(
      controller: _overlay,
      overlayChildBuilder: _suggestionList,
      child: Row(
        children: [
          Expanded(child: field),
          ?widget.trailing,
        ],
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 2),
            child: Semantics(
              liveRegion: true,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: Icon(
                      AppIcons.error,
                      size: 12,
                      color: HudTheme.danger,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      error.message,
                      style: const TextStyle(
                        color: HudTheme.danger,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// Room kept between the list and the window's edges.
  static const double _windowMargin = 8;

  Widget _suggestionList(BuildContext context, OverlayChildLayoutInfo info) {
    final transform = info.childPaintTransform;
    // Il campo non si vede (fuori scena): niente lista.
    if (transform.determinant() == 0) return const SizedBox.shrink();
    final items = _suggestions;
    final room = MediaQuery.paddingOf(context)
        .deflateRect(
          MediaQuery.viewInsetsOf(
            context,
          ).deflateRect(Offset.zero & info.overlaySize),
        )
        .deflate(_windowMargin);
    return CustomSingleChildLayout(
      delegate: _SuggestionsLayout(
        field: MatrixUtils.transformRect(
          transform,
          Offset.zero & info.childSize,
        ),
        room: room,
      ),
      // Toccare un suggerimento non conta come toccare fuori dal campo: il
      // focus resta nel campo.
      child: TextFieldTapRegion(
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Material(
            key: const ValueKey('graph.query.suggestions'),
            color: HudTheme.panel,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.3)),
            ),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final s in items)
                    InkWell(
                      canRequestFocus: false,
                      onTap: () => _pick(s),
                      // Su due righe: la query intera sopra, che cosa fa
                      // sotto; in un pannello da 300 px non stanno in una.
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontFamily: 'monospace',
                                fontSize: 12,
                              ),
                            ),
                            Text(
                              s.hint,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.6),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lays the suggestions out by the [field] (both in the overlay's
/// coordinates), inside [room]: as wide as the field, under it when they
/// fit there, else above when they fit there, else on the side with more
/// room, as tall as that side allows (the list scrolls).
class _SuggestionsLayout extends SingleChildLayoutDelegate {
  _SuggestionsLayout({required this.field, required this.room});

  final Rect field;
  final Rect room;

  /// Between the field and the list.
  static const double gap = 4;

  double get _below => math.max(0, room.bottom - field.bottom - gap);
  double get _above => math.max(0, field.top - gap - room.top);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final width = math.min(field.width, room.width);
    return BoxConstraints(
      minWidth: width,
      maxWidth: width,
      maxHeight: math.max(math.max(_below, _above), kMinInteractiveDimension),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final down = childSize.height <= _below || _below >= _above;
    final left = field.left
        .clamp(room.left, math.max(room.left, room.right - childSize.width))
        .toDouble();
    return Offset(
      left,
      down ? field.bottom + gap : field.top - gap - childSize.height,
    );
  }

  @override
  bool shouldRelayout(_SuggestionsLayout old) =>
      old.field != field || old.room != room;
}
