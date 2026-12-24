import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../../core/layout/breakpoints.dart';
import '../../dashboard/dashboard_screen.dart' show kBottomNavHeight;

/// Le misure della pagina delle impostazioni, in un posto solo.
///
/// Prima ogni scheda aveva le sue: la scheda AI stretta un margine di 20,
/// Voce e Generali 24 come la striscia delle schede, e le card dell'AI
/// sporgevano di 4 px oltre il suo bordo. L'AI partiva anche 12 px più in
/// basso, e passando da una scheda all'altra il contenuto saltava.
abstract final class SettingsSpacing {
  /// Il margine della lista di ogni scheda: 24 ai lati come la striscia
  /// delle schede, 8 sopra, e in fondo un po' d'aria dopo l'ultima card.
  /// kBottomNavHeight porta il nome di una barra in basso che non c'è più:
  /// oggi sono 24 px di respiro, non lo spazio di qualcosa che copre.
  static const page = EdgeInsets.fromLTRB(24, 8, 24, kBottomNavHeight);

  /// [page] with the content held to a readable width on the left of a tab
  /// [width] wide. The list itself fills the tab: narrower than it, the
  /// wheel did nothing over the empty part on the right.
  static EdgeInsets readablePage(double width) => page.copyWith(
    right: page.right + math.max(0, width - Breakpoints.readableForm),
  );

  /// Fra due card dello stesso gruppo.
  static const double cardGap = 16;

  /// Fra due gruppi, prima del loro occhiello.
  static const double groupGap = 26;
}
