import 'package:material_ui/material_ui.dart';

import '../../../dashboard/widgets/hud/hud_theme.dart';

/// I colori del badge di un giudizio («Ideale», «Accettabile»…) dato il
/// colore del giudizio [c].
///
/// Prima era testo bianco a 9 px sul colore pieno: 2,5:1 sul verde, 2,1:1
/// sull'ambra, il testo più piccolo della card e quello che porta il
/// consiglio. Ora il colore tinge il fondo e il bordo, e il testo è lo
/// stesso colore schiarito: almeno 4,5:1 sul fondo della riga per ogni
/// giudizio. A metà strada verso il bianco, non meno: a 0,45 il blu, il
/// rosso e il grigio restavano sotto la soglia.
({Color fill, Color border, Color text}) ratingBadgeColors(Color c) => (
  fill: c.withValues(alpha: 0.18),
  border: c.withValues(alpha: 0.5),
  text: Color.lerp(c, Colors.white, 0.5)!,
);

/// Il colore di «In uso»: sulla card del motore, sulle righe delle ricette
/// e dei lettori di immagini.
///
/// Era il corallo pieno a 10 px: 3,4:1 sulla riga del consigliato. Schiarito
/// di tre decimi verso il bianco resta il corallo di «acceso» e passa
/// 4,5:1 su entrambe le righe. Accanto ai colori dei giudizi: lo stesso
/// rimedio, schiarire il colore invece di cambiarlo.
final inUseLabelColor = Color.lerp(HudTheme.accent, Colors.white, 0.3)!;
