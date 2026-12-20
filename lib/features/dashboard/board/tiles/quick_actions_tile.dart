import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/contrast.dart';
import '../../../ai_assistant/controllers/background_agents_provider.dart';
import '../../widgets/hud/hud_theme.dart';
import '../board_layout.dart';
import '../board_packing.dart';
import '../tile_frame.dart';
import 'quick_actions.dart';

/// Gli id salvati in `config['actions']` di [tile], così come sono (anche
/// quelli che ora non si offrono), senza doppioni; quelli di default se la
/// config non ha una lista (la chiave manca o è altro).
Set<String> _storedIds(BoardTile tile) {
  final raw = tile.config['actions'];
  return raw is List
      ? {
          for (final id in raw)
            if (id is String) id,
        }
      : {...kDefaultQuickActionIds};
}

/// Le voci che la `config` di [tile] sceglie, nell'ordine del catalogo. Un
/// id che il catalogo non offre (sconosciuto, o di una scheda messa da
/// parte) non si mostra.
List<QuickAction> _chosen(BoardTile tile) {
  final ids = _storedIds(tile);
  return [
    for (final action in availableQuickActions())
      if (ids.contains(action.id)) action,
  ];
}

/// «Azioni rapide»: le azioni frequenti a un tocco, ognuna con la sua
/// scorciatoia. Si adatta alla larghezza che riceve: in colonna, una riga
/// per voce, sotto le due corsie; da due corsie in su, schede in una
/// griglia che riempie l'altezza del widget. Scorre se le voci non ci
/// stanno.
class QuickActionsTile extends ConsumerWidget {
  const QuickActionsTile({super.key, required this.tile});

  final BoardTile tile;

  /// Da questa larghezza del widget (due corsie, le più strette) le voci
  /// diventano schede in una griglia; sotto stanno in colonna.
  static const double gridFrom = 2 * kLaneMinWidth + kBoardGap;

  static const columnKey = ValueKey('quickActions.column');
  static const gridKey = ValueKey('quickActions.grid');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = _chosen(tile);
    return LayoutBuilder(
      builder: (context, box) {
        final Widget body;
        if (actions.isEmpty) {
          body = SingleChildScrollView(
            child: Text(
              context.l10n.quickActionsEmpty,
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: Colors.white.withValues(alpha: 0.75),
              ),
            ),
          );
        } else if (box.maxWidth >= gridFrom) {
          body = _ActionGrid(actions: actions);
        } else {
          body = SingleChildScrollView(
            child: Column(
              key: columnKey,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [for (final a in actions) _ActionButton(action: a)],
            ),
          );
        }
        return TileFrame(
          title: context.l10n.boardTileLabel('quickActions', 'Azioni rapide'),
          icon: AppIcons.zap,
          child: body,
        );
      },
    );
  }
}

/// Le voci in schede, due o tre per riga secondo la larghezza, alte quanto
/// serve a riempire l'altezza del widget: mai una riga sola in cima e il
/// resto vuoto. Quando sono troppe per l'altezza, le schede si fermano a
/// [minCardHeight] e la griglia scorre.
class _ActionGrid extends StatelessWidget {
  const _ActionGrid({required this.actions});

  final List<QuickAction> actions;

  static const double gap = 8;

  /// Una scheda non si stringe sotto questa larghezza: decide fra due e tre
  /// colonne.
  static const double minCardWidth = 220;

  /// Sotto questa altezza una scheda non scende: la griglia scorre.
  static const double minCardHeight = 48;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final byWidth = box.maxWidth >= 3 * minCardWidth + 2 * gap ? 3 : 2;
        final columns = math.min(byWidth, actions.length);
        final rows = (actions.length / columns).ceil();
        final fill = box.maxHeight.isFinite
            ? ((box.maxHeight - gap * (rows - 1)) / rows).floorToDouble()
            : minCardHeight;
        final height = math.max(minCardHeight, fill);
        return SingleChildScrollView(
          child: Column(
            key: QuickActionsTile.gridKey,
            spacing: gap,
            children: [
              for (var r = 0; r < rows; r++)
                SizedBox(
                  height: height,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: gap,
                    children: [
                      for (var c = 0; c < columns; c++)
                        Expanded(
                          child: r * columns + c < actions.length
                              ? _ActionButton(
                                  action: actions[r * columns + c],
                                  card: true,
                                )
                              : const SizedBox.shrink(),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Una voce: l'icona, il nome e i tasti (o, per «Agenti in background» quando
/// qualcuno lavora, quanti sono).
///
/// In colonna è una riga: il nome cede (una riga, poi i puntini) e i tasti
/// restano sulla sua riga, contro il bordo destro, così tutte le righe sono
/// alte uguali e i tasti finiscono in colonna. In griglia ([card]) è una
/// scheda: l'icona e i tasti in cima, il nome in fondo; se la scheda è
/// bassa (tante voci in poca altezza) torna una riga.
class _ActionButton extends ConsumerWidget {
  const _ActionButton({required this.action, this.card = false});

  final QuickAction action;
  final bool card;

  /// L'altezza interna da cui una scheda mette il nome sotto l'icona.
  static const double stackedFrom = 48;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final count = action.id == 'agents'
        ? ref.watch(backgroundAgentQueueProvider.select((s) => s.activeCount))
        : 0;
    final keys = shortcutFor(action.helpAction);
    final Widget? trailing = count > 0
        ? _AgentsCount(count)
        : keys == null
        ? null
        : _KeyChip(keys, id: action.id);
    final icon = Icon(
      action.icon,
      size: card ? 20 : 16,
      color: HudTheme.accent,
    );
    final label = Text(
      action.labelIn(context),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        height: 1.3,
        color: Colors.white.withValues(alpha: 0.85),
      ),
    );
    final line = Row(
      children: [
        icon,
        const SizedBox(width: 10),
        Expanded(child: label),
        if (trailing != null) ...[const SizedBox(width: 8), trailing],
      ],
    );

    final Widget content = card
        ? LayoutBuilder(
            builder: (context, box) => box.maxHeight < stackedFrom
                ? line
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(children: [icon, const Spacer(), ?trailing]),
                      label,
                    ],
                  ),
          )
        // Con e senza tasti le righe hanno la stessa altezza.
        : ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 21),
            child: line,
          );

    return Semantics(
      button: true,
      child: Material(
        key: ValueKey('quickActions.action.${action.id}'),
        color: Colors.white.withValues(alpha: 0.04),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.07)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => runQuickAction(context, ref, action),
          child: Padding(
            padding: card
                ? const EdgeInsets.symmetric(horizontal: 14, vertical: 12)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// Quanti agenti sono in coda o al lavoro, al posto dei tasti di «Agenti in
/// corso» finché ce n'è almeno uno. Un chip pieno: il viola non si legge
/// come testo sul vetro.
class _AgentsCount extends StatelessWidget {
  const _AgentsCount(this.count);

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: HudTheme.violet,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        '$count',
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 12,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
          color: onColor(HudTheme.violet),
        ),
      ),
    );
  }
}

/// I tasti di una scorciatoia, come nel foglio d'aiuto: monospace 12.
class _KeyChip extends StatelessWidget {
  const _KeyChip(this.keys, {this.id});

  final String keys;

  /// La voce di cui sono i tasti: dà la chiave al chip.
  final String? id;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: id == null ? null : ValueKey('quickActions.keys.$id'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        keys,
        maxLines: 1,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 12,
          fontFeatures: const [FontFeature.tabularFigures()],
          color: Colors.white.withValues(alpha: 0.65),
        ),
      ),
    );
  }
}

/// Le impostazioni del widget: una riga per voce disponibile, con il nome e
/// i tasti. [onChanged] riceve una config nuova in cui cambia solo la voce
/// toccata: gli id salvati che ora non si offrono (una scheda messa da
/// parte, una voce di una versione più recente) restano, per quando
/// tornano. Le voci del catalogo vanno nel suo ordine, le sconosciute dopo.
Widget quickActionsSettings(
  BuildContext context,
  BoardTile tile,
  ValueChanged<Map<String, Object?>> onChanged,
) {
  final available = availableQuickActions();
  final chosen = {for (final a in _chosen(tile)) a.id};

  Widget row(QuickAction action) {
    final keys = shortcutFor(action.helpAction);
    return CheckboxListTile(
      value: chosen.contains(action.id),
      onChanged: (on) {
        final next = _storedIds(tile);
        if (on ?? false) {
          next.add(action.id);
        } else {
          next.remove(action.id);
        }
        final known = {for (final a in kQuickActions) a.id};
        onChanged({
          ...tile.config,
          'actions': [
            for (final a in kQuickActions)
              if (next.contains(a.id)) a.id,
            for (final id in next)
              if (!known.contains(id)) id,
          ],
        });
      },
      controlAffinity: ListTileControlAffinity.leading,
      dense: true,
      contentPadding: EdgeInsets.zero,
      activeColor: HudTheme.accent,
      checkColor: onColor(HudTheme.accent),
      title: Text(
        action.labelIn(context),
        style: TextStyle(
          fontSize: 13,
          color: Colors.white.withValues(alpha: 0.85),
        ),
      ),
      secondary: keys == null ? null : _KeyChip(keys),
    );
  }

  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [for (final action in available) row(action)],
  );
}
