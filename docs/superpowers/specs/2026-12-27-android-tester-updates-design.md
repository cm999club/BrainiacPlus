# Aggiornamenti dell'app Android per i tester

Richiesta dell'utente (2026-12-27): i tester Android ricevono le versioni nuove
dentro l'app, da un APK pubblicato su GitHub. iPhone e iPad restano su
TestFlight, che aggiorna già da sé.

## Scelte

| Tema | Scelta | Perché |
|---|---|---|
| Da dove | le beta di `beta-release`, col file `brainiac-plus-android-arm64.apk` | il canale c'era già: una versione a ogni novità, con le impronte |
| Due varianti | define + manifesto a parte, senza toccare `build.gradle.kts` | Google Play vieta l'aggiornamento da fuori e limita `REQUEST_INSTALL_PACKAGES`; il file Gradle è locked |
| Chiave | nuova, solo per i tester, nell'ambiente GitHub `android-tester` | se uscisse, l'app sul Play Store non c'entrerebbe; un ramo o un fork non la legge |
| Installazione | `PackageInstaller`, con `USER_ACTION_NOT_REQUIRED` | un'app che aggiorna sé stessa può farlo senza un'altra conferma da Android 12 |
| Scaricamento | solo col tocco su «Aggiorna» | la regola degli altri sistemi |

## Limiti

- La **prima** installazione è a mano, dalla pagina della release. Chi ha una
  copia con un'altra firma la disinstalla prima e ricollega il telefono.
- Chi ha l'app da Google Play non passa all'APK senza disinstallarla.
- Le novità elencate sono quelle delle ultime cinque beta, le sole che restano
  su GitHub, coi titoli delle pull request.

## Verifica degli sviluppatori Android

Google sta estendendo dal 2027 l'obbligo di registrare app e chiave anche per gli
APK fuori da Play. Il pacchetto è già dell'account Play Console dell'utente: va
aggiunta l'impronta SHA-256 della chiave dei tester (Play Console → verifica
degli sviluppatori Android → Nomi pacchetto → Aggiungi chiave). La stampa
`setup_tester_key.sh`.

## Fonti (lette il 2026-12-27)

- <https://support.google.com/googleplay/android-developer/answer/16559646>
- <https://support.google.com/googleplay/android-developer/answer/12085295>
- <https://developer.android.com/developer-verification>
- <https://support.google.com/googleplay/android-developer/answer/16762301>
- `PackageInstaller.SessionParams.setRequireUserAction`, sorgenti di Android 36
