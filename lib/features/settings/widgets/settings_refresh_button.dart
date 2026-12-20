import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';

/// «Ricontrolla»: la piccola icona accanto allo stato che rilegge.
///
/// Prima lo stesso gesto si disegnava in cinque modi: un IconButton da 20
/// tinto col colore dello stato, uno da 16 grigio, uno da 18 quasi bianco,
/// un pulsante contornato «Rileggi» e un suggerimento in inglese. Qui è
/// uno solo: piccola, un passo indietro rispetto allo stato che aggiorna,
/// ma ancora un bersaglio da 32 px.
class SettingsRefreshButton extends StatelessWidget {
  /// null mentre un controllo è già in corso: un secondo clic non parte.
  final VoidCallback? onPressed;

  /// Che cosa rilegge, quando «Ricontrolla» non basta a dirlo.
  final String tooltip;

  const SettingsRefreshButton({
    super.key,
    required this.onPressed,
    this.tooltip = 'Ricontrolla',
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      icon: const Icon(AppIcons.refresh, size: 16),
      color: Colors.white54,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      // La densità compatta toglie 8 px alla base: con 32 qui su Linux il
      // bersaglio era 24×24. Con 40 è 32 su Linux e 40 su Android, dove il
      // tap target imbottito decide comunque lui.
      constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
      onPressed: onPressed,
    );
  }
}
