import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_icons.dart';
import '../settings_card.dart';

/// A titled section container.
///
/// On narrow (mobile-style) widths it works as an expand/collapse card for
/// progressive disclosure. On wide desktop layouts, pass `collapsible: false`
/// to render the same header as an always-open panel — there the horizontal
/// space is used to show several panels at once, so hiding content behind a
/// chevron would waste the screen.
class CollapsibleSection extends StatefulWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget child;
  final bool initiallyExpanded;

  /// When false the section is a static panel: header shown, no chevron, no
  /// toggle, child always visible.
  final bool collapsible;

  /// Opens the section, when folded, each time it notifies: a link elsewhere
  /// on the page that brings the section into view («Tutti i modelli»
  /// for «Modelli di Ollama»). Folding stays the reader's choice.
  final Listenable? openOn;

  /// The header's icon on a glass tile ([SettingsCardHeader.badge]).
  final bool badge;

  /// An always-open section with little to say, on a wide page: what it
  /// says beside its header instead of under it, so one sentence does not
  /// take a card three lines tall.
  final bool beside;

  const CollapsibleSection({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    this.subtitle,
    this.initiallyExpanded = false,
    this.collapsible = true,
    this.openOn,
    this.badge = false,
    this.beside = false,
  }) : assert(!beside || !collapsible);

  @override
  State<CollapsibleSection> createState() => _CollapsibleSectionState();
}

class _CollapsibleSectionState extends State<CollapsibleSection> {
  late bool _expanded = widget.initiallyExpanded || !widget.collapsible;

  @override
  void initState() {
    super.initState();
    widget.openOn?.addListener(_open);
  }

  @override
  void dispose() {
    widget.openOn?.removeListener(_open);
    super.dispose();
  }

  void _open() {
    if (!_expanded) setState(() => _expanded = true);
  }

  @override
  void didUpdateWidget(CollapsibleSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.openOn != oldWidget.openOn) {
      oldWidget.openOn?.removeListener(_open);
      widget.openOn?.addListener(_open);
    }
    // Prima initiallyExpanded si leggeva solo alla nascita: un valore che
    // diventava vero dopo (un esito da leggere arrivato a sezione già
    // costruita) non apriva niente. Solo in apertura: chiudere resta una
    // scelta di chi legge.
    if (widget.initiallyExpanded && !oldWidget.initiallyExpanded) {
      _expanded = true;
    }
  }

  Widget _header() {
    // La testata delle card di Voce e Generali: prima qui c'era una copia
    // a 14/11 px, e nella stessa pagina i titoli avevano due taglie.
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: SettingsCardHeader(
              icon: widget.icon,
              title: widget.title,
              subtitle: widget.subtitle,
              badge: widget.badge,
            ),
          ),
          if (widget.collapsible) ...[
            const SizedBox(width: 12),
            // Chiusa ⌄, aperta ⌃, come le righe che si espandono di GNOME:
            // si apre qui. Era › come le righe che aprono una pagina
            // (SettingsLinkRow), e sotto i 1200 px nella stessa scheda le
            // due cose non si distinguevano.
            AnimatedRotation(
              turns: _expanded ? 0.5 : 0,
              duration: const Duration(milliseconds: 150),
              child: Icon(
                AppIcons.chevronDown,
                color: Colors.white.withValues(alpha: 0.5),
                size: AppIcons.smallSize,
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // La superficie delle impostazioni, come Voce e Generali: era un
    // GlassCard bianco a raggio 20, una seconda superficie nella stessa
    // pagina.
    if (widget.beside) {
      return SettingsCard(
        padding: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Expanded(flex: 2, child: _header()),
            Expanded(
              flex: 3,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 14, 16, 14),
                child: widget.child,
              ),
            ),
          ],
        ),
      );
    }
    return SettingsCard(
      padding: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.collapsible)
            // Il lettore di schermo sente un pulsante che si apre e si
            // chiude, e se ora è aperto: prima era una riga muta. Il
            // Material trasparente tiene l'onda sopra il colore della card.
            Semantics(
              button: true,
              expanded: _expanded,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: _header(),
                ),
              ),
            )
          else
            _header(),
          AnimatedCrossFade(
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: widget.child,
            ),
            crossFadeState: _expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 150),
            sizeCurve: Curves.easeOut,
          ),
        ],
      ),
    );
  }
}
