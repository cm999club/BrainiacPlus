---
paths:
  - "lib/l10n/**"
  - "lib/core/l10n/**"
  - "l10n.yaml"
  - "lib/features/settings/widgets/language_*.dart"
---

# Lingue (dal 2026-11-30)

- Gen-l10n (`l10n.yaml`), ARB in `lib/l10n/` con l'italiano sorgente
  (`app_it.arb`) + `en`, `es`, `pt` (Brasile), `zh` (semplificato); i `.dart`
  generati sono committati (`flutter gen-l10n`).
- Nei widget `context.l10n.<chiave>` (`core/l10n/l10n.dart`: senza delegati
  nell'albero risponde l'italiano, così i test che montano un widget da solo
  restano uguali).
- Scelta in Impostazioni → Sistema → «LINGUA» (`appLanguageProvider`, prefs
  `app_language`); predefinita la lingua del **sistema**
  (`kDefaultAppLanguage`, dal 2026-12-01).
- Restano solo in italiano, per scelta: i messaggi composti dal cuore e dai
  servizi Dart puri (raggiungibili da `tool/`), le frasi che vanno al modello
  e le frasi dei comandi vocali (lavoro a parte).
- Nei test la lingua del sistema è l'italiano (`readSystemLocales` in
  `test/flutter_test_config.dart`).
- `arb_parity_test.dart` vuole ogni chiave e ogni segnaposto in tutte le
  lingue.
