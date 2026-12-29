import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/colors.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import 'settings_text.dart';

/// Il velo che il fuoco da tastiera stende sulle righe delle impostazioni,
/// nelle schede e nelle pagine dedicate. È una superficie dietro il testo,
/// non il colore di un testo: perché sia questo, vedi `ModernSettingsScreen`.
final Color settingsRowFocusVeil = Colors.white.withValues(alpha: 0.2);

/// La superficie delle impostazioni: il vetro del crepuscolo della plancia,
/// non il GlassCard generico con i colori del tema.
///
/// Prima le schede Voce e Generali se la copiavano a mano (pannello al
/// 50%, raggio 16, bordo di un pixel) mentre la scheda AI usava GlassCard:
/// quattro superfici e tre rientri diversi per lo stesso compito. È l'unico
/// posto dove si cambia l'aspetto delle card delle impostazioni.
class SettingsCard extends StatelessWidget {
  final Widget child;

  /// La card che conta di più nella scheda: pannello più pieno e bordo
  /// corallo tenue.
  final bool emphasis;

  final EdgeInsetsGeometry padding;

  /// [Clip.antiAlias] quando le righe dentro hanno uno sfondo o un'onda
  /// d'inchiostro che deve rispettare gli angoli.
  final Clip clipBehavior;

  const SettingsCard({
    super.key,
    required this.child,
    this.emphasis = false,
    this.padding = const EdgeInsets.all(16),
    this.clipBehavior = Clip.none,
  });

  /// Quanto è pieno il pannello, nel tema di [context].
  ///
  /// Nel tema scuro la pagina dietro è quasi nera e il pannello al 50%
  /// basta. Nel chiaro dietro c'è il gradiente indaco-viola chiaro: al 50%
  /// la card restava chiara, e il bianco al 60% di sottotitoli, riassunti
  /// e righe d'aiuto (centinaia di righe, in ogni scheda) scendeva a
  /// 4,0–4,4:1. All'80% lo stesso bianco sta a 5,2–5,4:1, quello al 55% a
  /// 4,65–4,8:1, e il pannello resta un vetro scuro sul gradiente.
  static double panelAlphaOf(BuildContext context, {bool emphasis = false}) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (emphasis) return dark ? 0.7 : 0.85;
    return dark ? 0.5 : 0.8;
  }

  @override
  Widget build(BuildContext context) {
    // Un nodo di semantica suo, con i figli separati. Prima la card non
    // lo era: tutto il suo testo finiva nel nodo di un controllo vicino,
    // e un lettore di schermo leggeva il menu della lingua con dentro
    // l'intera card «Trascrizione», righe «presente» comprese.
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        padding: padding,
        clipBehavior: clipBehavior,
        decoration: BoxDecoration(
          color: HudTheme.panel.withValues(
            alpha: panelAlphaOf(context, emphasis: emphasis),
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: emphasis
                ? HudTheme.accent.withValues(alpha: 0.25)
                : Colors.white.withValues(alpha: 0.06),
          ),
        ),
        // L'inchiostro di un InkWell si dipinge sul Material più vicino.
        // Senza questo era quello dello Scaffold, sotto il gradiente opaco
        // della pagina, e righe e menu non mostravano né fuoco né passaggio.
        //
        // Il Material dà anche il colore al testo che non ne dice uno: il
        // bodyMedium del tema. Nel tema scuro 0xFFEBEBF5; nel chiaro il
        // grigio scuro delle pagine bianche, 0xFF3C3C43, 1,3:1 sulla card
        // viola. Ora è quello del tema scuro in tutti e due.
        child: Material(
          type: MaterialType.transparency,
          textStyle: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: AppColors.textSecondaryDark),
          child: child,
        ),
      ),
    );
  }
}

/// La testata di una [SettingsCard]: icona facoltativa, titolo e
/// sottotitolo.
class SettingsCardHeader extends StatelessWidget {
  final IconData? icon;
  final String title;
  final String? subtitle;

  /// The icon on a small glass tile, as the logos of the engine cards: the
  /// sections of the Motore tab, which stand among them.
  final bool badge;

  const SettingsCardHeader({
    super.key,
    this.icon,
    required this.title,
    this.subtitle,
    this.badge = false,
  });

  @override
  Widget build(BuildContext context) {
    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // Un titolo vero: un lettore di schermo salta di titolo in titolo.
        Semantics(
          header: true,
          child: Text(title, style: SettingsText.cardTitle),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(subtitle!, style: SettingsText.cardSubtitle),
        ],
      ],
    );
    // Senza icona la testata è solo il testo: niente Row che chieda una
    // larghezza limitata a chi la ospita.
    final icon = this.icon;
    if (icon == null) return texts;
    if (badge) {
      return Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: 0.16),
                  Colors.white.withValues(alpha: 0.06),
                ],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
            ),
            child: Icon(
              icon,
              size: AppIcons.smallSize,
              color: Colors.white.withValues(alpha: 0.9),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: texts),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          icon,
          size: AppIcons.smallSize,
          color: Colors.white.withValues(alpha: 0.75),
        ),
        const SizedBox(width: 12),
        Expanded(child: texts),
      ],
    );
  }
}
