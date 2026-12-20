import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'accessibility_prefs.dart';

/// Quanto è grande il testo dell'app, scelto in Impostazioni → Sistema →
/// ASPETTO. Moltiplica la scala del sistema (quella di GNOME, «Testo
/// grande»), non la sostituisce.
///
/// Una scala sola per tutta l'app invece di cambiare le grandezze una per
/// una: le pagine scrivono quasi tutto fra 11 e 13 px, in più di mille
/// punti; la scala le porta su tutte insieme, e i widget che misurano il
/// testo (`MediaQuery.textScalerOf`) si allargano con lei.
enum AppTextSize {
  normal(1.0),
  large(1.15),
  larger(1.3),
  largest(1.45);

  const AppTextSize(this.factor);

  /// Il moltiplicatore della scala del testo.
  final double factor;

  /// Il valore salvato nelle preferenze.
  String get storageValue => name;

  static AppTextSize fromStorage(String? value) => values.firstWhere(
    (s) => s.name == value,
    orElse: () => kDefaultAppTextSize,
  );
}

/// La grandezza di chi non ha mai scelto: «Grande». Il testo a 1:1 era
/// piccolo da leggere (richiesta dell'utente, 2026-12-03).
const AppTextSize kDefaultAppTextSize = AppTextSize.large;

/// Chiave delle preferenze per la grandezza del testo.
const String kAppTextSizePrefKey = 'app_text_size';

/// La grandezza scelta, salvata in `shared_preferences`. Parte da
/// [kDefaultAppTextSize] e si allinea al valore salvato appena letto.
class AppTextSizeNotifier extends StateNotifier<AppTextSize> {
  AppTextSizeNotifier({Future<SharedPreferences>? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance(),
      super(kDefaultAppTextSize) {
    _load();
  }

  final Future<SharedPreferences> _prefs;
  bool _chosen = false;

  Future<void> _load() async {
    try {
      final saved = (await _prefs).getString(kAppTextSizePrefKey);
      // Una scelta fatta mentre si leggeva vince sul valore vecchio.
      if (saved != null && !_chosen && mounted) {
        state = AppTextSize.fromStorage(saved);
      }
    } catch (_) {
      // Preferenze illeggibili: resta la grandezza predefinita.
    }
  }

  Future<void> select(AppTextSize size) async {
    _chosen = true;
    state = size;
    try {
      await (await _prefs).setString(kAppTextSizePrefKey, size.storageValue);
    } catch (_) {
      // Non salvata: vale fino alla chiusura dell'app.
    }
  }
}

final appTextSizeProvider =
    StateNotifierProvider<AppTextSizeNotifier, AppTextSize>(
      (ref) => AppTextSizeNotifier(),
    );

/// La scala del sistema moltiplicata per quella scelta. Lineare: a 1:1 il
/// sistema resta com'è.
TextScaler composeTextScaler(TextScaler system, AppTextSize size) {
  if (size.factor == 1.0) return system;
  return TextScaler.linear(system.scale(1) * size.factor);
}

/// Mette la grandezza scelta sotto tutta l'app: va nel `builder` di
/// `MaterialApp`, così vale anche per dialoghi, menu e fogli. Porta anche
/// le scelte di ACCESSIBILITÀ (`accessibilityPrefsProvider`): un posto solo
/// nel `builder`, che sta in `lib/main.dart` (file locked).
class AppTextScale extends ConsumerWidget {
  const AppTextScale({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = ref.watch(appTextSizeProvider);
    final a11y = ref.watch(accessibilityPrefsProvider);
    final media = MediaQuery.maybeOf(context);
    if (media == null) return child;
    return MediaQuery(
      data: applyAccessibilityPrefs(
        media.copyWith(textScaler: composeTextScaler(media.textScaler, size)),
        a11y,
      ),
      child: child,
    );
  }
}
