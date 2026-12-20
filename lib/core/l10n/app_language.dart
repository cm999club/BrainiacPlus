import 'dart:ui' show Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Le lingue dell'interfaccia. L'italiano è la sorgente (`app_it.arb`):
/// ogni chiave nasce lì e le altre la seguono. Il portoghese è quello del
/// Brasile (`app_pt.arb`), il cinese quello semplificato (`app_zh.arb`).
///
/// [system] segue la lingua del computer; se non è fra queste, l'inglese.
enum AppLanguage {
  system(null, null),
  it('it', 'Italiano'),
  en('en', 'English'),
  es('es', 'Español'),
  pt('pt', 'Português (Brasil)'),
  zh('zh', '中文（简体）');

  const AppLanguage(this.code, this.nativeName);

  /// Il codice della lingua (`Locale.languageCode`); null per [system].
  final String? code;

  /// Il nome nella sua lingua, così chi non legge l'italiano la trova.
  /// Null per [system], che si scrive nella lingua di adesso.
  final String? nativeName;

  /// La locale da imporre all'app; null = la decide il sistema.
  Locale? get locale => code == null ? null : Locale(code!);

  /// Le locale che l'app sa parlare, l'italiano per primo.
  static final List<Locale> supportedLocales = [
    for (final l in values)
      if (l.code != null) Locale(l.code!),
  ];

  static AppLanguage fromCode(String? code) => values.firstWhere(
    (l) => l.code != null && l.code == code,
    orElse: () => code == 'system' ? system : kDefaultAppLanguage,
  );

  /// Il valore salvato nelle preferenze.
  String get storageValue => code ?? 'system';
}

/// La lingua di chi non ha mai scelto: quella del sistema, da quando
/// l'estrazione copre tutte le schermate (2026-12-01; fino ad allora era
/// l'italiano, decisione del 2026-11-30).
const AppLanguage kDefaultAppLanguage = AppLanguage.system;

/// Vero finché resta qualcosa solo in italiano (messaggi dei motori e dei
/// servizi, comandi vocali): il selettore lo dice.
const bool kTranslationInProgress = true;

/// Con [AppLanguage.system]: la prima lingua del sistema che l'app parla,
/// confrontata per lingua (pt_PT e pt_BR vanno entrambe al portoghese,
/// zh_TW al cinese semplificato); nessuna = inglese.
Locale resolveSystemLocale(List<Locale>? systemLocales) {
  for (final wanted in systemLocales ?? const <Locale>[]) {
    for (final supported in AppLanguage.supportedLocales) {
      if (supported.languageCode == wanted.languageCode) return supported;
    }
  }
  return const Locale('en');
}

/// Chiave delle preferenze per la lingua scelta.
const String kAppLanguagePrefKey = 'app_language';

/// La lingua scelta, salvata in `shared_preferences`. Parte da
/// [kDefaultAppLanguage] e si allinea al valore salvato appena letto.
class AppLanguageNotifier extends StateNotifier<AppLanguage> {
  AppLanguageNotifier({Future<SharedPreferences>? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance(),
      super(kDefaultAppLanguage) {
    _load();
  }

  final Future<SharedPreferences> _prefs;
  bool _chosen = false;

  Future<void> _load() async {
    try {
      final saved = (await _prefs).getString(kAppLanguagePrefKey);
      // Una scelta fatta mentre si leggeva vince sul valore vecchio.
      if (saved != null && !_chosen && mounted) {
        state = AppLanguage.fromCode(saved);
      }
    } catch (_) {
      // Preferenze illeggibili: resta la lingua predefinita.
    }
  }

  Future<void> select(AppLanguage language) async {
    _chosen = true;
    state = language;
    try {
      await (await _prefs).setString(
        kAppLanguagePrefKey,
        language.storageValue,
      );
    } catch (_) {
      // Non salvata: vale fino alla chiusura dell'app.
    }
  }
}

final appLanguageProvider =
    StateNotifierProvider<AppLanguageNotifier, AppLanguage>(
      (ref) => AppLanguageNotifier(),
    );
