import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Le scelte di Impostazioni → Sistema → ACCESSIBILITÀ che l'app aggiunge a
/// quelle del sistema: le accende, non le spegne mai. Con «Rimuovi
/// animazioni» di GNOME acceso, le animazioni restano ferme anche con
/// [reduceMotion] spento.
///
/// Vanno nel `MediaQuery` sotto tutta l'app ([applyAccessibilityPrefs], dal
/// `builder` di `MaterialApp` attraverso `AppTextScale`), così ogni widget
/// che già legge `MediaQuery.disableAnimationsOf` o `boldTextOf` le segue
/// senza cambiare: plancia, automazioni, mondo «Neon cosmico», stanza 3D.
@immutable
class AccessibilityPrefs {
  const AccessibilityPrefs({this.reduceMotion = false, this.boldText = false});

  /// Ferma animazioni, respiro del Core e stelle (`disableAnimations`).
  final bool reduceMotion;

  /// Tutto il testo in grassetto (`boldText`): più facile da leggere sul
  /// vetro scuro.
  final bool boldText;

  AccessibilityPrefs copyWith({bool? reduceMotion, bool? boldText}) =>
      AccessibilityPrefs(
        reduceMotion: reduceMotion ?? this.reduceMotion,
        boldText: boldText ?? this.boldText,
      );

  @override
  bool operator ==(Object other) =>
      other is AccessibilityPrefs &&
      other.reduceMotion == reduceMotion &&
      other.boldText == boldText;

  @override
  int get hashCode => Object.hash(reduceMotion, boldText);
}

/// Chiavi delle preferenze.
const String kReduceMotionPrefKey = 'a11y_reduce_motion';
const String kBoldTextPrefKey = 'a11y_bold_text';

/// Le scelte salvate in `shared_preferences`. Parte tutto spento e si
/// allinea ai valori salvati appena letti; una scelta fatta mentre si
/// leggeva vince sul valore vecchio.
class AccessibilityPrefsNotifier extends StateNotifier<AccessibilityPrefs> {
  AccessibilityPrefsNotifier({Future<SharedPreferences>? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance(),
      super(const AccessibilityPrefs()) {
    _load();
  }

  final Future<SharedPreferences> _prefs;
  bool _chosen = false;

  Future<void> _load() async {
    try {
      final p = await _prefs;
      if (_chosen || !mounted) return;
      state = AccessibilityPrefs(
        reduceMotion: p.getBool(kReduceMotionPrefKey) ?? false,
        boldText: p.getBool(kBoldTextPrefKey) ?? false,
      );
    } catch (_) {
      // Preferenze illeggibili: resta tutto spento.
    }
  }

  Future<void> setReduceMotion(bool value) =>
      _save(state.copyWith(reduceMotion: value), kReduceMotionPrefKey, value);

  Future<void> setBoldText(bool value) =>
      _save(state.copyWith(boldText: value), kBoldTextPrefKey, value);

  Future<void> _save(AccessibilityPrefs next, String key, bool value) async {
    _chosen = true;
    state = next;
    try {
      await (await _prefs).setBool(key, value);
    } catch (_) {
      // Non salvata: vale fino alla chiusura dell'app.
    }
  }
}

final accessibilityPrefsProvider =
    StateNotifierProvider<AccessibilityPrefsNotifier, AccessibilityPrefs>(
      (ref) => AccessibilityPrefsNotifier(),
    );

/// Il `MediaQuery` del sistema con le scelte dell'app sopra: ognuna può solo
/// accendere, mai spegnere quello che il sistema ha acceso.
MediaQueryData applyAccessibilityPrefs(
  MediaQueryData media,
  AccessibilityPrefs prefs,
) {
  if (!prefs.reduceMotion && !prefs.boldText) return media;
  return media.copyWith(
    disableAnimations: media.disableAnimations || prefs.reduceMotion,
    boldText: media.boldText || prefs.boldText,
  );
}
