---
paths:
  - "lib/l10n/**"
  - "lib/core/l10n/**"
  - "l10n.yaml"
  - "lib/features/settings/widgets/language_*.dart"
---

# Lingue

I testi della UI in cinque lingue (dal 2026-11-30): italiano sorgente
(`app_it.arb`), `en`, `es`, `pt` (Brasile), `zh` (semplificato). ARB in
`lib/l10n/`, accesso in `lib/core/l10n/l10n.dart`, configurazione in
`l10n.yaml`.

## Da non rompere

- Nei widget sempre `context.l10n.<chiave>`, mai un testo a mano.
- Ogni chiave e ogni segnaposto esistono in **tutte e cinque** le lingue
  (`arb_parity_test.dart`).
- I `.dart` generati si committano, e non si modificano a mano.

## Aggiungere un testo

1. La chiave in `app_it.arb`, coi segnaposto descritti.
2. La stessa chiave negli altri quattro ARB, tradotta.
3. `flutter gen-l10n`, poi `context.l10n.<chiave>` nel widget.

## Cosa resta solo in italiano, per scelta

- I messaggi composti dal cuore e dai servizi Dart puri (raggiungibili da
  `tool/`), le frasi che vanno al modello, le frasi dei comandi vocali.

## Da sapere

- La lingua si sceglie in Impostazioni → Sistema → «LINGUA»
  (`appLanguageProvider`, prefs `app_language`); di serie quella del
  **sistema** (`kDefaultAppLanguage`), su ogni sistema operativo.
- Senza delegati nell'albero `context.l10n` risponde in italiano: un test può
  montare un widget da solo. Nei test la lingua del sistema è l'italiano
  (`readSystemLocales` in `test/flutter_test_config.dart`).
- I testi nelle altre lingue sono più lunghi: controlla che il widget regga.
