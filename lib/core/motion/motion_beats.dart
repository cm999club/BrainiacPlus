import 'package:flutter/widgets.dart';

/// Il ritmo del movimento dell'hub del brand (piano 2026-11-15, uso «a» di
/// NullMotion): un «beat» è l'unità di tempo, una scena è una mossa semplice
/// fatta di un numero di beat. Ridotto (il sistema lo chiede, o il risparmio
/// energia è acceso) ogni mossa dura zero: lo stato finale arriva subito.
class MotionBeats {
  MotionBeats._();

  /// Un beat. Le mosse dell'hub sono 1–4 beat: resta sotto i 700 ms.
  static const Duration beat = Duration(milliseconds: 160);

  /// Durata di una mossa di [count] beat, o zero se [reduced] o se non c'è
  /// nessun beat da fare.
  static Duration beatsFor(int count, {required bool reduced}) {
    if (reduced || count <= 0) return Duration.zero;
    return beat * count;
  }

  /// Ridotto quando il sistema chiede meno movimento o il risparmio energia
  /// è acceso (fermi fuori schermo, meno frame).
  static bool shouldReduce({
    required bool systemReduce,
    required bool powerSave,
  }) => systemReduce || powerSave;

  /// La versione con il contesto: legge «riduci movimento» dal sistema.
  static bool reducedIn(BuildContext context, {bool powerSave = false}) =>
      shouldReduce(
        systemReduce: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
        powerSave: powerSave,
      );
}
