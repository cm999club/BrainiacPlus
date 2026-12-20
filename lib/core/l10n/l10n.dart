import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:brainiac_plus/core/l10n/app_language.dart';
import 'package:brainiac_plus/core/utils/relative_time.dart';

import 'package:brainiac_plus/l10n/app_localizations.dart';

export 'package:brainiac_plus/l10n/app_localizations.dart';
export 'package:brainiac_plus/core/utils/relative_time.dart' show RelativeWords;

/// Le parole dell'interfaccia nella lingua scelta: `context.l10n.chiave`.
///
/// Fuori da un albero con [AppLocalizations] (un test che monta un widget
/// da solo, una finestra staccata che non ha ancora i delegati) risponde
/// l'italiano, la lingua sorgente: così un widget estratto non si rompe
/// dove prima funzionava.
extension AppL10nContext on BuildContext {
  AppLocalizations get l10n =>
      Localizations.of<AppLocalizations>(this, AppLocalizations) ?? italianL10n;
}

/// L'italiano, per chi non ha un contesto (una funzione che costruisce
/// etichette fuori da un widget, i suoi test).
final AppLocalizations italianL10n = lookupAppLocalizations(const Locale('it'));

/// Le lingue del sistema, come le legge [appL10nProvider]. I test le fissano
/// all'italiano (`test/flutter_test_config.dart`): la macchina dei test dice
/// en_US, e i messaggi composti dai provider cambierebbero lingua.
@visibleForTesting
List<Locale> Function() readSystemLocales = () =>
    PlatformDispatcher.instance.locales;

/// Le parole nella lingua scelta per chi non ha un contesto ma ha un `ref`
/// (un provider che compone frasi): segue [appLanguageProvider], e con
/// «Sistema» la lingua del sistema ([resolveSystemLocale]).
final appL10nProvider = Provider<AppLocalizations>((ref) {
  final language = ref.watch(appLanguageProvider);
  final locale = language.locale ?? resolveSystemLocale(readSystemLocales());
  return lookupAppLocalizations(locale);
});

/// The words of `formatRelativeTime` in [t].
RelativeWords relativeWordsOf(AppLocalizations t) => RelativeWords(
  now: t.machineNow,
  minutes: (n) => t.historyAgoMinutes('$n'),
  hours: (n) => t.historyAgoHours('$n'),
  days: (n) => t.historyAgoDays('$n'),
);
