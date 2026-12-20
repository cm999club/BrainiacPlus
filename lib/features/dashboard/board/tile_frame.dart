// La cornice comune dei widget della plancia (spec 2026-10-26-dashboard-board
// §4 e §5): vetro, titolo in frase normale, e la luce solo quando il widget
// ha lavoro nuovo e vero.
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/heading_semantics.dart';
import '../widgets/hud/hud_theme.dart';
import 'board_layout.dart';

/// Il vetro di un widget della plancia: titolo, azioni in testa e il
/// contenuto nell'altezza che resta.
class TileFrame extends StatelessWidget {
  const TileFrame({
    super.key,
    required this.title,
    this.icon,
    this.leading,
    this.trailing,
    this.lit = false,
    this.onTap,
    required this.child,
  });

  /// Il titolo di ogni widget: i test lo cercano per vedere se è tagliato.
  static const titleKey = ValueKey('tile.title');

  /// Bianco al 92 %: il titolo di un widget.
  static final Color titleColor = Colors.white.withValues(alpha: 0.92);

  /// Il vetro del crepuscolo al 55 %.
  static final Color glassColor = HudTheme.panel.withValues(alpha: 0.55);

  static const double radius = 16;

  final String title;

  /// L'icona prima del titolo, quando non c'è un [leading].
  final IconData? icon;

  /// Quello che sta prima del titolo al posto dell'icona (il punto
  /// dell'umore del Core).
  final Widget? leading;

  /// Le azioni in testa, dopo il titolo: il titolo cede per primo.
  final Widget? trailing;

  /// La luce: un bordo corallo e un alone ember. Solo quando il widget ha
  /// lavoro nuovo e vero, mai per decorare.
  ///
  /// Non solo colore (WCAG 1.4.1), ma non ancora dappertutto: acceso, il
  /// nodo del titolo porta l'hint «Novità da guardare» ed è una regione
  /// viva. Lo sente chi usa TalkBack su Android. Su Linux no: l'embedder GTK
  /// passa ad ATK solo etichetta, valore, flag e azioni
  /// (`fl_view_accessible.cc`), né l'hint né le regioni vive, e a Orca un
  /// widget acceso suona come uno spento («Ultimo progetto, intestazione»).
  /// Lì la luce resta solo colore finché le parole non stanno
  /// nell'etichetta o in un annuncio esplicito, come fanno le automazioni
  /// (`automationLiveRegionsSpoken`).
  final bool lit;

  /// Quello che il nodo del titolo porta in più, come hint, quando il widget
  /// è acceso ([lit]). Su Linux non arriva a Orca: vedi [lit].

  /// Un tocco sul vetro (l'occhiata che spegne la luce): solo del
  /// puntatore. Non è una fermata di Tab né un pulsante senza nome per chi
  /// legge lo schermo: con la tastiera il primo posto resta il primo
  /// pulsante del widget (spec §4.3, l'ordine è anche quello di Tab).
  final VoidCallback? onTap;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mark =
        leading ??
        (icon == null
            ? null
            : Icon(icon, size: 16, color: Colors.white.withValues(alpha: 0.6)));

    final frame = Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 14),
      decoration: BoxDecoration(
        color: glassColor,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: lit ? HudTheme.accent : Colors.white.withValues(alpha: 0.07),
        ),
        boxShadow: lit
            ? [
                BoxShadow(
                  color: HudTheme.accentGlow.withValues(alpha: 0.10),
                  blurRadius: 24,
                ),
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (mark != null) ...[mark, const SizedBox(width: 8)],
              Expanded(
                // Sempre lo stesso nodo, acceso o spento: cambia solo quello
                // che dice, e il sottoalbero non si rimonta. È anche il
                // titolo a cui chi legge lo schermo salta (livello 2, sotto
                // quello della pagina): ruolo e hint stanno sullo stesso
                // nodo, così diventare un titolo non toglie l'hint
                // dall'albero. Chi lo dice è un'altra cosa: Android sì,
                // Linux no (vedi [lit]).
                child: HeadingSemantics(
                  level: 2,
                  liveRegion: lit,
                  hint: lit ? context.l10n.boardTileLitHint : null,
                  child: Text(
                    title,
                    key: titleKey,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                    ),
                  ),
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          ),
          const SizedBox(height: 8),
          Expanded(child: child),
        ],
      ),
    );

    if (onTap == null) return frame;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(radius),
        onTap: onTap,
        canRequestFocus: false,
        excludeFromSemantics: true,
        child: frame,
      ),
    );
  }
}

/// Un widget che questa versione non sa disegnare (salvato da una più
/// recente): resta sulla plancia, con il suo posto e la sua config, e lo
/// dice.
class UnavailableTile extends StatelessWidget {
  const UnavailableTile({super.key, required this.tile});

  final BoardTile tile;

  @override
  Widget build(BuildContext context) {
    return TileFrame(
      title: context.l10n.boardTileUnavailable,
      icon: AppIcons.info,
      child: SingleChildScrollView(
        child: Text(
          context.l10n.boardTileUnavailableBody,
          style: TextStyle(
            fontSize: 13,
            height: 1.45,
            color: Colors.white.withValues(alpha: 0.75),
          ),
        ),
      ),
    );
  }
}
