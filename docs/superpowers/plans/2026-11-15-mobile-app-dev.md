# Mobile — piano di sviluppo (Android «telefono» + iPhone BrainiacMic)

Data: 2026-11-15 · Branch: `claude/mobile-app-dev-134fbb` (da `main` 3fb34feb) ·
Nessun push, nessun merge in `main`.
Spec di riferimento: [`2026-10-25-mobile-roadmap-design.md`](../specs/2026-10-25-mobile-roadmap-design.md),
[`2026-11-05-device-target-design.md`](../specs/2026-11-05-device-target-design.md),
piano M2: [`2026-10-26-phone-projects-chats.md`](2026-10-26-phone-projects-chats.md).

## Stato verificato (2026-11-15)

| Verifica | Esito |
|---|---|
| `flutter test test/features/phone test/features/devices test/core/services/device_link` | **321 test verdi** (exit 0) |
| `swift test` in `mobile/brainiacplus_ios/` | **74 test verdi**, 0 fallimenti (protocollo + fixture) |
| `flutter build apk --debug` (Flutter 3.50.0) | vedi «Build Android» in fondo |

Roadmap contro codice:

- **M1** (voce Android + iPhone, device link v2): fatto, nel codice.
- **S1** (TLS con pinning): fatto, `device_link_server.dart`, test `tls_support.dart`.
- **M2** (chat dal telefono): *Android fatto* (`features/phone/projects/`,
  `features/devices/phone_api/`). *iPhone*: solo il protocollo
  (`SessionMessages.swift`, 15 test sessione). Le schede SwiftUI (task 10 del piano
  M2) **non esistono ancora** e non si compilano su Linux: SwiftUI richiede
  l'SDK Apple (`xtool setup` con l'Apple ID del titolare).
- **Selettore bersaglio** (device-target spec T1–T5): fatto, `features/devices/target/`,
  `PhoneTargetSelector`, strumento `phone` dell'agente. Il T6 (review finale) è
  aperto.
- **M3** (notifiche e approvazioni), **M4** (sguardo alla macchina), **M5**
  (condividere verso il desktop): non iniziati.

Il piano di roadmap è in ritardo solo su M2-iPhone; il resto del codice è avanti
rispetto al documento (il documento dice «M2 a metà» dal 2026-11-04).

## Difetti UX trovati (schermate telefono)

Riferimenti al codice al 2026-11-15.

1. **Errore senza via d'uscita.** Quando `projects.list`, `chats.list` o la
   lettura dei messaggi fallisce, la schermata mostra solo il testo dell'errore.
   Non c'è «Riprova» (solo il tirare giù, e solo quando la lista è già caricata).
   - `lib/features/phone/projects/phone_projects_tab.dart` `_list` (~r.161–176)
   - `lib/features/phone/projects/phone_chats_list.dart` `build` (~r.128–141)
   - `lib/features/phone/projects/phone_chat_view.dart` `_body` (~r.261–272)
2. **Dati vecchi senza avviso.** Con il collegamento caduto, la scheda Progetti
   e l'elenco chat mostrano l'ultimo elenco come se fosse attuale. Nessuna
   riga dice «aggiornato prima / non collegato».
3. **TalkBack.** Le tessere di progetto e chat sono `InkWell` senza
   `Semantics`: non si annunciano come pulsanti e l'icona freccia non ha
   etichetta né è esclusa (`phone_projects_tab.dart` `_tile` ~r.210,
   `phone_chats_list.dart` `_tile` ~r.191). VoiceOver su iPhone: la vista
   SwiftUI non esiste ancora.
4. **«Segui il PC» spento** dice «aspetta» solo col colore; il motivo sta nella
   banda sopra. Va detto sul pulsante stesso (testo, non solo colore).
   (Non costruito: viene dopo 1–3.)
5. **Schermo stretto non verificato.** Il selettore `SegmentedButton`
   («Computer» / «Questo telefono», `phone_target_selector.dart` ~r.75–88) e la
   riga della chat (tasto invio 52 px + campo) non sono stati provati a 360 px
   di larghezza. Serve un emulatore Android o un test di layout: non fatto qui.
6. **Tocchi.** Le misure sono già ≥ 48 px nelle schede telefono (`minimumSize`
   48–54, tessere 64–68). Il pulsante icona «Invia» è 52×52. Nessun difetto
   trovato, da ricontrollare con TalkBack reale.

## Ordine di valore per chi tiene il telefono

1. Riprova dopo un errore (difetto 1).
2. Dire quando i dati sono vecchi (difetto 2).
3. TalkBack legge tessere come pulsanti con un'etichetta sola (difetto 3).
4. Motivo sul pulsante «Segui il PC» (difetto 4).
5. Verifica schermo stretto (difetto 5), su dispositivo o emulatore.
6. Roadmap: M2 schede SwiftUI iPhone (dopo `xtool setup`), poi M3, M4, M5.

## Task costruiti in questa sessione (uno per commit, test prima)

- **T1 — Riprova dopo un errore** (difetto 1): widget comune
  `PhoneRetryState` (`lib/features/phone/projects/phone_retry_state.dart`,
  `FilledButton` «Riprova» alta 52 px, usa `AppIcons`, `HudTheme`). Usato nelle
  tre schermate. Test: errore → c'è «Riprova» → tocco richiama il caricamento.
- **T2 — Tessere come pulsanti** (difetto 3): `Semantics(button: true,
  label: …)` con `excludeSemantics` sull'icona decorativa, in
  `phone_projects_tab.dart` e `phone_chats_list.dart`. Test con
  `tester.getSemantics`.
- **T3 — Dati vecchi** (difetto 2): riga «Non collegato · elenco di prima»
  sopra gli elenchi quando `connected == false` e l'elenco c'è. Test: elenco
  caricato, poi `connected` cade → la riga compare; torna → sparisce.

Il difetto 4 e il difetto 5 restano nella lista sotto.

## Protocollo

Nessun messaggio cambia in questo piano: T1–T3 sono solo UI del telefono.
Se un task futuro cambia un messaggio, prima si aggiorna la fixture in
`mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/`, poi i test Dart
e Swift.

## Da decidere con il titolare (non costruito)

1. **AGP / Gradle / Kotlin per Flutter 3.50** — se il build Android lo chiede,
   il file è `android/app/build.gradle.kts` (locked). Vedi esito sotto.
2. **M2-iPhone (schede SwiftUI)**: serve `xtool setup` con l'Apple ID del
   titolare (credenziali solo sua). Senza, le schede non si compilano.
3. **M3 notifiche e approvazioni**: il telefono potrebbe dire sì ad approvazioni
   del desktop. Allarga ciò che il telefono può fare sul PC: decisione sua.
   Resta: nessuna approvazione a voce, mai sbloccare un blocco deterministico.
4. **M4 sguardo alla macchina**: un metodo nuovo di sola lettura (`machine.get`)
   è un allargamento di ciò che il telefono vede del PC. Serve il suo ok.
5. **M5 condivisione verso il desktop**: target «share» su Android
   (`android/app` locked) e estensione su iOS (`xtool.yml`). Serve il suo ok.
6. **Strumento `phone` dell'agente**: oggi vede solo la cartella privata
   dell'app. Togliere i file del PC quando il bersaglio è il telefono è un
   passo a parte (device-target spec, «Esito»).
7. **Migrazione `material_ui`** (branch `chore/material-ui-migration`): quando
   entra in `main`, i test dei tooltip usano `findTooltip` da
   `test/support/find_tooltip.dart`, non `find.byTooltip`.
8. **Pacchetti nuovi**: nessuno in questo piano.

## Esito (2026-11-15, fine sessione)

**Task costruiti** (test prima, un commit ciascuno, nessun push):

- T1 `a22fab5a` Riprova su errore in Progetti, Chat e lettura chat
  (`phone_retry_state.dart`, test `phone_retry_test.dart`): 4 test.
- T2 `ebe93e25` tessere come un pulsante con etichetta sola
  (`phone_tiles_semantics_test.dart`): 2 test.
- T3 `fe4e879e` riga «Non collegato… elenco di prima» sopra gli elenchi
  scollegati (`phone_stale_list_test.dart`): 2 test.

Verificato dai test, **non su telefono vero**: nessuna prova con TalkBack,
né a 360 px di larghezza (difetti 5 e 6 restano aperti).

**Gate**:
- `dart format lib test`: 0 file cambiati.
- `flutter analyze`: 0 errori, 0 warning; 556 info = 552 di prima + 4 nuovi
  `deprecated_member_use` dai 4 file nuovi che importano
  `package:flutter/material.dart`. Spariscono con la migrazione `material_ui`.
  Il gate «nessuna info oltre le 552» non regge per questi 4: lo dico qui.
- `flutter test test/features/phone test/features/devices test/core/services/device_link`: 321 verdi prima dei task, poi verdi.
- `flutter test` completo: vedi riga finale della sessione.
- `swift test`: 74 verdi (nessun file Swift toccato).

**Build Android (Flutter 3.50.0, `flutter build apk --debug`)**: **fallisce**.
Errore esatto: «Your project's Android Gradle Plugin version (8.11.1) is lower
than Flutter's minimum supported version of AGP 9.1.1».
Dove: `android/settings.gradle.kts` riga 22
(`id("com.android.application") version "8.11.1" apply false`).
Con `--android-skip-build-dependency-validation` (solo diagnosi, nessun file
cambiato) il build va avanti e cade su `android/build.gradle.kts` riga 19
(`project.evaluationDependsOn(":app")`): API `ApplicationExtension.getDefaultConfig()`
non compatibile con AGP 8.11.1. Per passare serve AGP 9.1.1 in
`android/settings.gradle.kts` e, probabilmente, una riga in
`android/app/build.gradle.kts` (locked). Decisione del titolare: non toccato.

**Decisioni per il titolare**: vedi lista «Da decidere» sopra; in più
l'AGP 9.1.1 (sopra).

## Seguito (stessa sessione, dopo il merge di `main` 659195ad)

- Merge di `main` (`11a1153f`): migrazione `material_ui` entrata. I file nuovi
  della fase phone importano `package:material_ui/material_ui.dart` (`160c3558`):
  con `flutter/material` i test di ricarica non vedevano i widget. Gate
  analyzer di nuovo «No issues found!».
- Difetto 4 (`fea346c2`): «Segui il PC» spento dice perché sotto il pulsante
  («Il computer non risponde: si apre quando torna.»). Test in
  `phone_stale_list_test.dart`.
- Difetto 5 (`fea346c2`): test di layout a 360 dp (`phone_narrow_layout_test.dart`)
  su scheda Progetti, elenco chat e chat con nomi e descrizioni lunghe. Passano
  senza modifiche al layout. Verificato con test di widget, non su telefono.
- Restano aperti: TalkBack reale (difetto 3 solo verificato via semantics test);
  schermata Voce (`phone_mic_screen.dart`, 1410 righe) non riletta per stati
  «nessun collegamento» / «collegamento perso»; M2-iPhone; M3–M5; AGP 9.1.1.

## Contrasto colore di sistema (da nota sorella, sez. 2.3)

- `hudMuted` / `hudHairline` (`lib/features/dashboard/widgets/hud/hud_contrast.dart`):
  con «Contrasto colore» Medio/Alto il bianco traslucido va a piena opacità.
  Test in `test/features/dashboard/widgets/hud/hud_contrast_test.dart`.
- Applicato in `phone_projects_tab.dart` (nota «Apre la chat», note tessera, bordo
  tessera) e `phone_link_banner.dart` (riga secondaria). Restano circa 50 bianchi
  fissi in `phone_mic_screen.dart` e nelle altre schede: da fare a parte.

## Decisioni del titolare (aggiunte dalla nota sorella)

- **3.11 Schermo oscurato in condivisione (`SensitiveContent`)**: oscurare sempre
  tutta la faccia telefono, o dietro un interruttore?
- **3.2 Intent sul link di abbinamento**: passata su dispositivo in release
  (link a freddo/caldo, scansione QR). Non costruita: serve un APK release.
- **APK Flutter 3.50**: serve AGP ≥ 9.1.1 e Kotlin ≥ 2.4.10 in
  `android/settings.gradle.kts` (oggi 8.11.1 e 2.2.20). `android/` non toccato;
  `git status` pulito dopo i build di prova.
- **Titoli come heading** (`headingLevel` + `header: true`, sez. 2.x): non ancora fatti.

## Build Android su Flutter 3.50 (ok del titolare in chat, 2026-11-15)

Esito: **APK debug costruito** (`build/app/outputs/flutter-apk/app-debug.apk`,
207.549.838 byte, firma debug). Non provato su telefono vero, nessuna release firmata.

- `744e3042` AGP 9.3.1 e Kotlin 2.4.20 in `android/settings.gradle.kts`
  (versioni del template 3.50). In `android/app/build.gradle.kts`: `kotlinOptions`
  → `kotlin { compilerOptions }` top-level; rimossa `id("kotlin-android")`
  (Kotlin integrato con AGP 9; la riga è sparita durante una prova di migrazione
  del tool: da confermare che il titolare la approvi come parte dell'upgrade).
- `22a6bd7a` `desktop_drop` ^0.5.0 → ^0.8.4 (compileSdk 33 → 36, Kotlin integrato).
- `2458a632` `file_picker` ^8.1.6 → ^10.3.3 (lock 10.3.10; la 11.x toglie il getter
  `FilePicker.platform` usato in 7 punti).
- Non toccati: `device_info_plus`, `flutter_local_notifications`, `flutter_secure_storage`
  (il build non li ha chiesti). Avviso del tool su `device_info_plus` e
  `shared_preferences_android` che applicano KGP: da seguire.

Gate: `dart format` 0 modifiche; `flutter analyze` «No issues found!»;
`flutter test` completo 15335 passati, 0 falliti.

## Seguito (dopo il merge di `main` 87ee1ada, sessione «continua sviluppo mobile»)

Fatto, un commit per voce (test prima):

- `c1b1ce0c` titoli di elenco chat e chat come intestazioni (`PageTitle.inAppBar`):
  Android sente `headingLevel`, Linux `header`. Test `phone_headings_test.dart`.
- `2f54ddfb` titolo di stato della schermata Voce è una regione viva: TalkBack
  annuncia «Sto trasmettendo» / «Non raggiungibile» quando cambia. Test in
  `phone_mic_screen_test.dart`.
- `df4d9cd0` contrasto colore di sistema anche nella schermata Voce (`hudMuted`).
- `9207f443` `android/build/` in `.gitignore`.
- `2f8c608e` iPhone: `SessionResults.swift` legge `projects.list` e `chats.list`
  con le stesse regole del telefono Android; fixture condivise
  `session_projects_list.json` / `session_chats_list.json` lette da Swift
  (`SessionResultsTests`, 79 test `swift test` verdi) e da Dart
  (`device_link_session_results_test.dart`).

Restano aperti (decisioni o fuori portata senza Apple SDK):
- 3.11 `SensitiveContent` e 3.2 Intent: decisioni del titolare, non costruite.
- Schede SwiftUI iPhone (M2): non compilabili su Linux; serve `xtool setup` con l'Apple ID del titolare.
- M3–M5: richiedono protocollo nuovo e/o allargamento di ciò che il telefono può fare sul PC.
- TalkBack e Voce su telefono vero: non provati.

## Round del titolare: 3.11, 3.2, M3, M4 (2026-11-15)

Decisioni del titolare in chat: 3.11 con interruttore; 3.2 procedi; M3–M5 procedi;
xtool dopo; M3–M5 solo dove non servono file locked, plugin nativi o permessi nuovi.

- **3.11 `SensitiveContent`** (`6b3eede5`): `PhoneCaptureGuard` avvolge la faccia
  telefono in `SensitiveContent(sensitive)` quando l'interruttore è acceso. Interruttore:
  bottone in testata (`phone.privacy.toggle`), salvato in `shared_preferences`, di
  default acceso (una preferenza illeggibile lascia acceso). Solo Android: altrove il guard
  è trasparente, nessun ritardo al primo fotogramma. Il test della guardia sulla plancia
  ammette solo questo bottone in testata.
- **3.2 Intent sul link di abbinamento**: audit di codice, nessuna modifica.
  Trovato: `MainActivity.getInitialRoute()` (`android/app/src/main/kotlin/…/MainActivity.kt:81`)
  forza `/` solo per lo schema `brainiacmic`; per gli altri intent resta la lettura
  dell'extra `route` di Flutter. Il link di abbinamento passa dal canale (`takeLink`) e
  `parsePairingLink` valida host, porta e codice (`lib/core/services/pairing_link.dart`).
  Da fare su dispositivo, release: un intent esterno con extra `route` finisce su una
  rotta? Se sì, la correzione è una riga (`override fun getInitialRoute() = "/"`) in
  `MainActivity.kt`, file locked: serve il tuo ok.
- **M4 `machine.get`** (`0cd0eb29`, `11bcb819`, `3a1e62d8`): sola lettura,
  `{part: cpu|memory|gpu|disk}`, risponde le sezioni del pannello macchina
  (`MachineSnapshotCollector`). Nome di parte fuori lista rifiutato (`badPart`) prima di
  leggere. Scheda «Macchina» sul telefono con quattro parti e «Riprova». Fixture
  `session_machine_get.json` per Dart e Swift.
- **M3 notifica fine run** (`009a51e5`): `chat.done` del PC diventa una riga
  «Il PC ha finito una risposta.» (TalkBack l'annuncia). Nessuna approvazione dal
  telefono: quella resta decisione del titolare (allarga ciò che il telefono può fare sul PC).
- **M5 condivisione verso il desktop**: NON costruito. Lato Android serve una voce
  `ACTION_SEND` nel manifest (`android/app/src/main/AndroidManifest.xml`, locked); lato iPhone
  un'estensione di condivisione in `xtool.yml` (`ios/`, locked). Serve il tuo ok per
  ciascuno.
- **xtool / iPhone**: `xtool setup` richiede l'Apple ID del titolare (credenziali
  solo sue). Le schede SwiftUI non si compilano su Linux: non fatte.
