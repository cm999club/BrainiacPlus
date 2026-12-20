import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/layout/breakpoints.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/widgets/page_nav.dart';
import '../../../../core/window/app_title_bar.dart';
import '../../../../core/window/page_title.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_focus.dart';
import '../../widgets/settings_spacing.dart';

/// Una pagina dedicata delle impostazioni: quello che in una scheda
/// allungherebbe la pagina per tutti, usato di rado (l'editor dei parametri
/// del modello, il registro del server, i server MCP), e che si apre da una
/// riga della scheda (`SettingsLinkRow`).
///
/// Lo sfondo delle impostazioni; in cima la barra del titolo della finestra
/// con menu, «Indietro» e marchio ([PageNavCluster]) e il titolo come
/// intestazione ([PageTitle]); sotto, una riga che dice cosa c'è qui; poi il
/// contenuto, nella colonna leggibile delle schede e con il loro margine.
/// Esc torna indietro, come su ogni pagina spinta.
///
/// Si apre con `Navigator.of(context).push(MaterialPageRoute(...))`: è una
/// pagina sopra la shell, non una sua scheda.
class SettingsSubpage extends StatefulWidget {
  /// Il nome della pagina, quello della riga che la apre.
  final String title;

  /// Una riga sotto il titolo: cosa si trova qui.
  final String subtitle;

  /// Il contenuto: le card della pagina, una sotto l'altra.
  final List<Widget> children;

  /// Quanto può allargarsi il contenuto. Di norma la colonna leggibile dei
  /// moduli; una pagina fatta di card affiancate (i server MCP) prende di
  /// più, e decide lei quando affiancarle.
  final double maxContentWidth;

  const SettingsSubpage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.children,
    this.maxContentWidth = Breakpoints.readableForm,
  });

  /// Il colore della riga sotto il titolo: bianco al 70% sulla notte del
  /// tema scuro; sul gradiente indaco-viola del tema chiaro solo il bianco
  /// pieno arriva a 4,5:1.
  static Color subtitleColorOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? Colors.white.withValues(alpha: 0.7)
      : Colors.white;

  /// Quello che Orca sente all'apertura: il nome della pagina, poi la riga
  /// sotto. Su Linux il nome della rotta non gli arriva, e il titolo è
  /// un'intestazione che non prende il fuoco.
  static String openWords(String title, String subtitle) => '$title. $subtitle';

  @override
  State<SettingsSubpage> createState() => _SettingsSubpageState();
}

class _SettingsSubpageState extends State<SettingsSubpage> {
  @override
  void initState() {
    super.initState();
    // All'apertura il fuoco va al nodo della pagina (PageEscapeScope), che
    // non dice niente di suo: prima prendeva in prestito la riga sotto il
    // titolo, un testo senza nodo, e Orca sentiva «Quale ds4 gira…» senza
    // sapere in quale pagina. Ora la riga ha il suo nodo, e la pagina si
    // presenta da sé, una volta, come i dialoghi della stanza.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final view = View.maybeOf(context);
      if (view == null) return;
      unawaited(
        SemanticsService.sendAnnouncement(
          view,
          SettingsSubpage.openWords(widget.title, widget.subtitle),
          TextDirection.ltr,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // La colonna leggibile delle schede, in alto a sinistra sulla loro
    // griglia a 24: passando dalla scheda alla pagina il contenuto non
    // salta di lato né cambia larghezza.
    Widget readable(Widget child, {double width = Breakpoints.readableForm}) =>
        Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width),
            child: child,
          ),
        );

    return PageEscapeScope(
      child: Scaffold(
        body: Container(
          decoration: AppTheme.backgroundGradient(isDark),
          child: SafeArea(
            // La barra e il contenuto in un gruppo solo: anche il passo
            // dalla barra al primo controllo della pagina lo porta in vista.
            child: SettingsTraversalGroup(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Fuori dalla lista: − □ × della finestra non scorrono via.
                  AppTitleBar(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                      child: Row(
                        children: [
                          const PageNavCluster(),
                          const SizedBox(width: 8),
                          Flexible(
                            child: PageTitle(
                              child: Text(
                                widget.title,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  readable(
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 6, 24, 6),
                      // Un nodo suo: senza, il testo finiva nel nodo della
                      // pagina, quello che prende il fuoco all'apertura, e
                      // ne diventava il nome.
                      child: Semantics(
                        container: true,
                        child: Text(
                          widget.subtitle,
                          style: TextStyle(
                            color: SettingsSubpage.subtitleColorOf(context),
                            fontSize: 13,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    // Il velo del fuoco delle righe, lo stesso delle schede.
                    child: Theme(
                      data: Theme.of(
                        context,
                      ).copyWith(focusColor: settingsRowFocusVeil),
                      // Il contenuto è un blocco solo per il Tab, dopo la
                      // barra, nell'ordine del codice; ogni controllo si
                      // porta in vista quando prende il fuoco. Con l'ordine
                      // di lettura i controlli scorsi sopra la parte
                      // visibile venivano dopo «Prova sul motore», fuori
                      // dallo schermo (settings_focus.dart).
                      child: SettingsTraversalGroup(
                        child: readable(
                          ListView(
                            padding: SettingsSpacing.page,
                            // Tutta la pagina: le righe scorse via in alto
                            // la lista le buttava, e al giro dopo il Tab
                            // saltava le prime (i profili dei parametri).
                            scrollCacheExtent: settingsWholeTabCache,
                            children: widget.children,
                          ),
                          width: widget.maxContentWidth,
                        ),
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
