import 'package:material_ui/material_ui.dart';

/// Il bianco traslucido della faccia telefono (testo secondario, bordi) con
/// il «Contrasto colore» di sistema: se Android chiede contrasto Medio o
/// Alto, il bianco va a piena opacità e i bordi si fanno netti. Altrimenti
/// resta com'è, con [alpha] e [hairlineAlpha] di sempre.
Color hudMuted(BuildContext context, double alpha) =>
    MediaQuery.highContrastOf(context)
    ? Colors.white
    : Colors.white.withValues(alpha: alpha);

/// Il filo sottile delle tessere: più visibile quando il sistema chiede
/// contrasto alto.
Color hudHairline(BuildContext context, {double alpha = 0.08}) =>
    MediaQuery.highContrastOf(context)
    ? Colors.white.withValues(alpha: 0.6)
    : Colors.white.withValues(alpha: alpha);
