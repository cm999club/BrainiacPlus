import 'package:material_ui/material_ui.dart';

/// Una riga con un interruttore: tutta la riga lo commuta, e lo switch ha
/// un nome.
///
/// Prima gli interruttori delle impostazioni erano tre componenti diversi:
/// SwitchListTile nella Voce, una riga in Generali dove rispondeva solo lo
/// switch (e l'icona diventava corallo da accesa), e Row(Text, Switch)
/// nude altrove. In tutte le copie a mano lo switch era un nodo senza
/// etichetta per il lettore di schermo, e toccare il titolo non faceva
/// niente.
class SettingsSwitchRow extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool value;

  /// Null rende la riga inerte e lo switch disabilitato.
  final ValueChanged<bool>? onChanged;

  /// Sempre dello stesso grigio: dire «acceso» è compito dello switch.
  final IconData? icon;

  /// Una riga di stato sotto i testi. Fa parte della riga (toccarla
  /// commuta, e il lettore di schermo la legge col titolo): niente
  /// pulsanti qui.
  final Widget? footer;

  final EdgeInsetsGeometry padding;

  /// Il nome che il lettore di schermo dice al posto di [title], quando il
  /// titolo da solo non basta: in un elenco di server, «Attivo» di quale?
  final String? semanticsLabel;

  const SettingsSwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    this.onChanged,
    this.icon,
    this.footer,
    this.padding = const EdgeInsets.fromLTRB(16, 14, 12, 14),
    this.semanticsLabel,
  });

  static const double _iconSize = 18;
  static const double _iconGap = 14;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    // MergeSemantics: titolo, sottotitolo e switch diventano un nodo solo,
    // così lo switch si annuncia col suo nome. Il Material trasparente
    // serve all'onda dell'InkWell, che altrimenti finirebbe sotto il
    // colore della card.
    return MergeSemantics(
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: change == null ? null : () => change(!value),
          child: Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (icon != null) ...[
                      Icon(
                        icon,
                        size: _iconSize,
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                      const SizedBox(width: _iconGap),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            semanticsLabel: semanticsLabel,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (subtitle != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              subtitle!,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.6),
                                fontSize: 12.5,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Come in SwitchListTile, la tastiera si ferma una volta
                    // sola, sulla riga: Spazio la commuta da lì. Prima anche
                    // lo switch era una fermata, la seconda per la stessa
                    // scelta.
                    ExcludeFocus(
                      child: Switch(value: value, onChanged: change),
                    ),
                  ],
                ),
                if (footer != null)
                  Padding(
                    padding: EdgeInsets.only(
                      left: icon == null ? 0 : _iconSize + _iconGap,
                      top: 8,
                    ),
                    child: footer,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
