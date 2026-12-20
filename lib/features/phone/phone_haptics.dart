import 'package:flutter/services.dart';

/// Riscontro tattile leggero su un'azione principale. Dove il sistema non lo
/// offre, o il canale non risponde, non fa nulla: l'azione va comunque avanti.
Future<void> phoneTapFeedback() async {
  try {
    await HapticFeedback.lightImpact();
  } catch (_) {
    // Nessun motore di vibrazione: niente da fare.
  }
}
