import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../../features/dashboard/widgets/hud/hud_theme.dart';
import '../../graph/graph_query.dart';
import '../../theme/app_icons.dart';
import 'graph_query_field.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// The search on top of a full-screen graph (spec F3 §2.2, §2.3, §6.5): a
/// query field that highlights («Evidenzia nel grafo…»), how many nodes it
/// takes (announced to screen readers as it changes) or what is wrong with
/// it, ‹ › to walk them (Enter and Shift+Enter in the field too), ⏷ to
/// make it the map's «Filtra»; then the screen's own selector («Tutto |
/// Vicinato», «Cartelle | File»), built by [mode].
///
/// Below [foldedWidth] (a narrow window, a phone) the field keeps the
/// width: the error goes under it, as in «Filtra», the count and ‹ › on a
/// line of their own, and [mode] is asked for its compact form.
///
/// The row only shows: when a query applies (after a pause, on a walk) is
/// the screen's, through [onChanged] and [onWalk].
class GraphSearchRow extends StatelessWidget {
  const GraphSearchRow({
    super.key,
    required this.controller,
    required this.fields,
    required this.searching,
    required this.error,
    required this.count,
    required this.onChanged,
    required this.onWalk,
    required this.onUseAsFilter,
    required this.mode,
    this.suggestions = const [],
    this.closedCount = 0,
    this.foldedWidth = defaultFoldedWidth,
  });

  /// Below this width the row folds on two lines, unless [foldedWidth]
  /// says otherwise (a wider selector needs more room).
  static const double defaultFoldedWidth = 600;

  final double foldedWidth;

  final TextEditingController controller;

  /// The fields the graph's queries know.
  final Set<String> fields;

  final List<QuerySuggestion> suggestions;

  /// Whether a query applies now: the count shows only then.
  final bool searching;

  /// What is wrong with the query that applies; shown instead of the count.
  final GraphQueryError? error;

  /// The nodes the query takes, and of them how many lie inside closed
  /// folders (the code graph's «· K in cartelle chiuse»).
  final int count;
  final int closedCount;

  final ValueChanged<String> onChanged;

  /// ‹ (−1) and › (1), Enter and Shift+Enter in the field, the keyboard's
  /// «done» on a phone.
  final ValueChanged<int> onWalk;

  /// ⏷ «Usa come filtro»: called with the field's text, only while it is a
  /// valid query that is not empty.
  final ValueChanged<String> onUseAsFilter;

  /// The selector after the search; [compact] asks for icons only.
  final Widget Function({required bool compact}) mode;

  /// «Nessun risultato», «1 risultato», «3 risultati · 2 in cartelle
  /// chiuse».
  static String countText(int count, {int closed = 0, AppLocalizations? l10n}) {
    final t = l10n ?? italianL10n;
    final head = t.grResults(count);
    return closed > 0 ? t.grInClosed(head, closed) : head;
  }

  /// Enter walks forward, Shift+Enter back, without leaving the field.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    onWalk(HardwareKeyboard.instance.isShiftPressed ? -1 : 1);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    Widget field({required bool showError}) => GraphQueryField(
      fieldKey: const ValueKey('graph.search'),
      controller: controller,
      fields: fields,
      suggestions: suggestions,
      hintText: context.l10n.grHighlightDots,
      icon: AppIcons.search,
      fontSize: 13,
      showError: showError,
      onChanged: onChanged,
      // Su un telefono il tasto «fatto» va avanti come Invio.
      onSubmitted: () => onWalk(1),
      onKeyEvent: _onKey,
      trailing: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final text = controller.text.trim();
          final usable =
              text.isNotEmpty && GraphQuery.parse(text, fields: fields).isValid;
          return IconButton(
            tooltip: context.l10n.grUseAsFilter,
            onPressed: usable ? () => onUseAsFilter(text) : null,
            icon: Icon(
              AppIcons.funnel,
              size: 17,
              color: usable
                  ? HudTheme.accent
                  : Colors.white.withValues(alpha: 0.3),
            ),
            visualDensity: VisualDensity.compact,
          );
        },
      ),
    );
    final counter = Semantics(
      container: true,
      liveRegion: true,
      child: Text(
        countText(count, closed: closedCount, l10n: context.l10n),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.7),
          fontFamily: 'monospace',
          fontSize: 11,
        ),
      ),
    );
    final walk = [
      _walkButton(
        AppIcons.chevronLeft,
        context.l10n.grPrev,
        count == 0 ? null : () => onWalk(-1),
      ),
      _walkButton(
        AppIcons.chevronRight,
        context.l10n.grNext,
        count == 0 ? null : () => onWalk(1),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < foldedWidth) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // L'errore sotto il campo, come in «Filtra».
                    Expanded(child: field(showError: true)),
                    const SizedBox(width: 8),
                    mode(compact: true),
                  ],
                ),
                if (error == null && searching)
                  Row(
                    children: [
                      const SizedBox(width: 4),
                      Expanded(child: counter),
                      ...walk,
                    ],
                  ),
              ],
            );
          }
          return Row(
            children: [
              // La riga non ha spazio sotto: l'errore va al posto del
              // contatore.
              Expanded(child: field(showError: false)),
              if (error != null) ...[
                const SizedBox(width: 10),
                // Larghezza propria, senza flex: il campo non si dimezza
                // quando la query diventa sbagliata.
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 190),
                  child: Semantics(
                    container: true,
                    liveRegion: true,
                    child: Text(
                      error.message,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: HudTheme.danger,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ] else if (searching) ...[
                const SizedBox(width: 10),
                // Larghezza propria, come l'errore: il conteggio con le
                // cartelle chiuse va a capo invece di stringere il campo.
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: counter,
                ),
                const SizedBox(width: 4),
                ...walk,
              ],
              const SizedBox(width: 10),
              mode(compact: false),
            ],
          );
        },
      ),
    );
  }

  Widget _walkButton(IconData icon, String tooltip, VoidCallback? onPressed) =>
      IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        // Il colore sull'icona: quello del pulsante non arriva all'icona
        // spenta con il tema dell'app.
        icon: Icon(
          icon,
          size: 18,
          color: onPressed == null
              ? Colors.white.withValues(alpha: 0.3)
              : HudTheme.accent,
        ),
        visualDensity: VisualDensity.compact,
      );
}
