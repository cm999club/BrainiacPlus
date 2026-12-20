import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _prefsKey = 'phone_hide_during_capture_v1';

/// Il telefono nasconde la sua faccia quando qualcuno la sta trasmettendo
/// (cast, riunione, registrazione dello schermo). Acceso di default: la
/// trascrizione e le chat del PC non devono uscire da un cast per caso.
/// Spento, la faccia resta visibile anche in condivisione.
class PhoneHideDuringCapture extends StateNotifier<bool> {
  PhoneHideDuringCapture({this.load = _defaultLoad}) : super(true) {
    loaded = _readSaved();
  }

  /// Sostituibile nei test (senza un canale di SharedPreferences).
  final Future<bool?> Function() load;

  /// Completa quando la scelta ricordata è stata letta.
  late final Future<void> loaded;

  static Future<bool?> _defaultLoad() async =>
      (await SharedPreferences.getInstance()).getBool(_prefsKey);

  Future<void> _readSaved() async {
    try {
      final saved = await load();
      if (mounted && saved != null) state = saved;
    } catch (_) {
      // Niente preferenze: resta acceso, che è la scelta sicura.
    }
  }

  Future<void> set(bool hide) async {
    state = hide;
    try {
      await (await SharedPreferences.getInstance()).setBool(_prefsKey, hide);
    } catch (_) {}
  }
}

final phoneHideDuringCaptureProvider =
    StateNotifierProvider<PhoneHideDuringCapture, bool>(
      (ref) => PhoneHideDuringCapture(),
    );

/// Avvolge la faccia telefono: con [hide] acceso, il sistema oscura la
/// finestra durante una proiezione (Android 15+), come dice la spec.
class PhoneCaptureGuard extends StatelessWidget {
  final bool hide;
  final Widget child;

  const PhoneCaptureGuard({super.key, required this.hide, required this.child});

  @override
  Widget build(BuildContext context) {
    // Solo Android sa oscurare la finestra. Altrove la faccia è com'è, e
    // nessun SensitiveContent ritarda il primo fotogramma.
    if (defaultTargetPlatform != TargetPlatform.android) return child;
    // SensitiveContent mostra il suo figlio solo quando la registrazione sul
    // canale è completa: avvolgendo la faccia, sul telefono la faccia restava
    // vuota. Qui la faccia è sempre visibile, e il widget di schermatura è un
    // fratello di dimensione zero: la finestra è marcata lo stesso.
    return Stack(
      alignment: Alignment.topLeft,
      fit: StackFit.expand,
      children: [
        child,
        IgnorePointer(
          child: SensitiveContent(
            sensitivity: hide
                ? ContentSensitivity.sensitive
                : ContentSensitivity.notSensitive,
            child: const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }
}
