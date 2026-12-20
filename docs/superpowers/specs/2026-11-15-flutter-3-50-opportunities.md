# Cosa sblocca Flutter 3.50 per BrainiacPlus

> Nota di ricerca del 2026-11-15, scritta da cinque ricercatori e verificata voce per voce su sorgenti dell'SDK (`~/flutter`), git log, changelog e pagine ufficiali. Nessun build, test o avvio dell'app è stato fatto per scriverla: i comportamenti a schermo sono dedotti, e ogni voce dice cosa va provato dal vivo. Le voci di «Si può fare subito» costruite dopo questa nota sono elencate in fondo, in «Stato».

## 1. Cosa è cambiato oggi

La macchina è passata da Flutter 3.44.0 / Dart 3.12 a Flutter 3.50.0 / Dart 3.14.0 (`/home/utente/flutter`). Quattro cose sono cambiate senza che il progetto abbia scelto nulla:

- **Renderer.** Su Linux il motore disegna con Impeller invece di Skia (default dalla 3.47, backend OpenGL ES): vale per ogni bundle ricostruito con la 3.50.
- **Material.** Quello dentro l'SDK è congelato e deprecato; correzioni e novità escono solo in `package:material_ui`. La migrazione è già su `main` in locale (merge `659195ad`: `material_ui: ^1.11.0`, `intl: ^0.20.2`). Non è ancora su origin.
- **Android.** L'APK del telefono non si costruisce più: la 3.50 rifiuta AGP sotto 9.1.1 e Kotlin sotto 2.4.10, il progetto ha 8.11.1 e 2.2.20.
- **Orca.** Il motore Linux ora gli passa il testo dei titoli.

Tutto ciò che segue viene da sorgenti, git log, changelog e pagine ufficiali. Non sono stati eseguiti build, test, banchi, l'app o la GPU, quindi ogni comportamento a schermo è dedotto e non osservato.

## 2. Si può fare subito

In ordine di guadagno per chi usa l'app rispetto allo sforzo.

### 2.1 Orca legge il testo dei titoli, ed estenderlo a pannelli e widget della plancia

- **Cos'è.** Fino alla 3.44 un `Semantics(header: true)` su Linux era annunciato solo come «header». Nella 3.50 il ruolo è `ATK_ROLE_HEADING` e il testo passa da AtkText, che è ciò che Orca legge.
- **Dove atterra.**
  - Nessun file per i 19 `header: true` già in `lib/` (automazioni 8, impostazioni 4, workspace3d 5, pagine macchina 1, cronologia 1): basta ricostruire il bundle Linux con la 3.50.
  - Estensione a costo S: `ProjectPanelHeader` in `lib/features/ai_assistant/widgets/project/panel_chrome.dart` (7 pannelli) e `TileFrame` in `lib/features/dashboard/board/tile_frame.dart`.
  - I titoli di pagina sono un `Text` scritto da ciascuna delle circa 15 schermate che usano `AppTitleBar`: una PR per area, con una guardia nuova in `test/core/window/`.
- **Cosa ottiene la persona.** Con Orca sente «Attive, intestazione» quando arriva sul titolo (revisione piatta, mouse, navigazione strutturale). Non lo sente da solo entrando in pagina: i titoli non prendono il fuoco e su Linux i nomi delle route non arrivano a Orca.
- **Sforzo.** Zero codice per l'esistente; S per pannelli e widget; S–M per i titoli di pagina.
- **Da provare dal vivo con Orca 50.3.**
  - AtkText ora è su ogni nodo semantico, non solo sui titoli: ascoltare che pulsanti ed etichette non vengano letti due volte.
  - `lib/features/workspace3d/widgets/room_dialog.dart` annuncia già il titolo a mano: controllare che non si senta doppio.
  - In `TileFrame` il ruolo passa da PANEL a HEADING: controllare che l'`hint` resti letto.
    - Dal sorgente del motore (non ancora ascoltato con Orca): su Linux l'`hint` non è mai arrivato, né prima né dopo. `fl_view_accessible.cc:169-178` passa ad ATK solo etichetta, valore, flag e azioni, e nemmeno le regioni vive. Per Orca un widget acceso («Novità da guardare») suona come uno spento: la luce lì è solo colore. Il test di `TileFrame` guarda l'albero di Flutter (quello che legge TalkBack), non è una prova per Orca.
    - Aperto, da decidere con l'utente: portare le parole nell'etichetta quando il widget è acceso, o annunciarle, come fanno le automazioni (`automationLiveRegionsSpoken`).
- **Evidenza.** Commit 7c18a85ef91 «[linux] Read heading text through the AtkText interface (#188005)»; `/home/utente/flutter/engine/src/flutter/shell/platform/linux/fl_accessible_node.cc:245-246`; `/usr/lib/python3/dist-packages/orca/speech_generator.py:3172-3180`; https://github.com/flutter/flutter/issues/187925.

### 2.2 Passata di accessibilità sull'app di debug con le valutazioni dell'SDK

- **Cos'è.** La 3.50 registra estensioni del VM service che leggono l'albero semantico dell'app viva.
  - `ext.flutter.accessibility.getIssuesAndSemanticsTree` applica tre regole: bersaglio minimo (soglia fissa 48×48 su Linux), bersaglio tappabile senza etichetta, foglia senza nome.
  - `ext.flutter.accessibilityEvaluations` accetta `type=minimumTapTarget` con `targetSize` libero (40, la regola dell'area Automazioni), `type=labeledTapTarget` e `type=minimumTextContrast`.
  - Il contrasto dei controlli non testuali non è raggiungibile da nessuna estensione.
- **Dove atterra.** Nessun file dell'app. Si chiama con `call_custom_extension` di Marionette, già nel bundle di debug: `accessibility.enableSemantics`, poi le due sopra, poi `accessibility.disposeSemantics`. Per farlo su tutte le schermate serve uno script nuovo in `tool/`, senza dipendenze (JSON-RPC su WebSocket con `dart:io`). Le correzioni cadono in `lib/features/dashboard/board/`, `lib/features/settings/`, `lib/features/ai_assistant/widgets/`, una PR per area, su richiesta.
- **Cosa ottiene la persona.** Un elenco per schermata dei controlli che Orca non sa nominare, dei bersagli sotto 40 e dei `Text` sotto soglia, fuori dall'area Automazioni che è l'unica già curata.
- **Sforzo.** S per una schermata, M per tutta l'app. Correzioni e guardie sono lavoro a parte.
- **Limiti.**
  - Solo debug. API dichiarata interna («Do not use in production»): strumento d'ispezione, mai importata in `lib/` o `test/`.
  - Il contrasto legge i pixel, quindi sul vetro sono plausibili falsi positivi; copre solo i `Text` semplici, non `Text.rich` né il testo dipinto su Canvas.
  - Serve l'app aperta, non a metà di una run. Non provato dal vivo.
- **Evidenza.** `/home/utente/flutter/packages/flutter/lib/src/widgets/accessibility_inspector.dart`; `/home/utente/flutter/packages/flutter/lib/src/widgets/binding.dart` righe 687-822; `/home/utente/flutter/packages/flutter/lib/src/widgets/_accessibility_evaluations.dart`; commit 198e1cefd26 (#189635), 4c2db318698 (#192266), 6cfc09922cc (#191994).

### 2.3 Faccia telefono: rispettare il «Contrasto colore» di Android

- **Cos'è.** Dalla 3.45 su Android 14+ `MediaQuery.highContrastOf(context)` diventa vero quando il «Contrasto colore» di sistema è Medio o Alto. Non è il vecchio interruttore «Testo ad alto contrasto».
- **Dove atterra.** Circa 57 bianchi traslucidi fissi in sei file:
  - `lib/features/phone/phone_mic_screen.dart` (22)
  - `lib/features/phone/projects/phone_projects_tab.dart` (12)
  - `lib/features/phone/projects/phone_chat_view.dart` (8)
  - `lib/features/phone/projects/phone_chats_list.dart` (7)
  - `lib/features/phone/projects/phone_target_selector.dart` (5)
  - `lib/features/phone/projects/phone_link_banner.dart` (3)

  Un piccolo aiutante va accanto a `lib/features/dashboard/widgets/hud/hud_theme.dart`. `lib/main.dart` non si tocca.
- **Cosa ottiene la persona.** Etichette a piena opacità e bordi più netti in Voce e Progetti. Si vede solo dopo che l'APK torna a costruirsi (3.1).
- **Sforzo.** S per aiutante e barra di navigazione; S–M per tutti i punti, con test.
- **Evidenza.** Commit 8bd5cd5e919 «Add support for high contrast and color inversion on Android (#182263)»; `/home/utente/flutter/packages/flutter/lib/src/widgets/media_query.dart` righe 320-333.

### 2.4 Una sola fonte per la versione dell'app (`appBuildName` / `appBuildNumber`)

- **Cos'è.** La 3.50 esporta da `package:flutter/services.dart` due costanti di compilazione prese da `version:` del pubspec. Valgono su Linux, Android e anche sotto `flutter test`; sono null solo con `dart run` / `dart compile` puri.
- **Dove atterra.** Una costante con ripiego in `lib/core/config/` (accanto a `feature_flags.dart`), importata da:
  - `lib/features/settings/screens/tabs/preferences_tab.dart:310`
  - `lib/features/ai_assistant/observability/metrics_registry.dart:8`
  - `lib/features/ai_assistant/mcp/mcp_client.dart:187`

  Gli ultimi due oggi non importano Flutter, quindi è meglio non importare `services.dart` lì dentro.
- **Cosa ottiene la persona.** Oggi nulla di visibile: il pubspec dice `2.0.0+1` da febbraio e si leggerebbe lo stesso «2.0.0». Il guadagno è che Impostazioni, `/metrics` e l'handshake MCP non possono più divergere dal pubspec al primo cambio di versione.
- **Per riconoscere una build vecchia** servirebbe passare un numero che cambia: `flutter build linux --build-number=…` (non esiste su `flutter run`) o uno sha via `--dart-define`. È una scelta tua, a parte.
- **Sforzo.** S.
- **Avviso.** `FLUTTER_BUILD_NAME` e `FLUTTER_BUILD_NUMBER` sono nomi riservati: il tool esce con errore se li trova nell'ambiente o in `--dart-define`.
- **Evidenza.** `/home/utente/flutter/packages/flutter/lib/src/services/app_version.dart`; `/home/utente/flutter/packages/flutter/lib/services.dart:13`; `/home/utente/flutter/packages/flutter_tools/lib/src/runner/flutter_command.dart` righe 1110-1124 e 1163-1173; commit 874101206d8 (#187935).

### 2.5 Build di sviluppo che non rovina il bundle del launcher (`--flavor`, metà senza CMake)

- **Cos'è.** `flutter run -d linux --flavor dev` costruisce in `build/linux/x64/dev/<mode>/bundle/` senza modifiche al progetto.
- **Dove atterra.** Serve una guardia in Dart. A ogni avvio l'app riscrive `~/.local/share/applications/com.cm999club.brainiac_plus.desktop` e l'autostart con il proprio eseguibile, quindi la build `dev` dirotterebbe l'icona del dock. Si saltano `syncLauncher()` e `sync()` quando `appFlavor != null` in `lib/core/providers/linux_desktop_integration_provider.dart`, con test in `test/core/providers/linux_desktop_integration_provider_test.dart` e una riga in `.claude/CLAUDE.md` «Comandi».
- **Cosa ottiene la persona.** Sviluppare nel checkout a cui punta il launcher non cancella più il bundle dell'app in uso e non cambia ciò che parte dal dock. Non permette due istanze insieme (vedi 3.13).
- **Sforzo.** S. È un cambio di comportamento della sincronizzazione del launcher: va detto nella PR.
- **Evidenza.** Commit 3e48f7a7c18 «Add --flavor support for Linux desktop builds (#187029)»; https://docs.flutter.dev/deployment/flavors-linux; `/home/utente/flutter/packages/flutter_tools/lib/src/build_info.dart:971-979`.

### 2.6 Due lint di sicurezza: `simple_directive_paths` e `unawaited_futures`

- **Cos'è.** Misurati su `main` (659195ad) in `lib` + `tool` + `test`:
  - `simple_directive_paths`: 6, correzione automatica con `dart fix`.
  - `unawaited_futures`: 36 (lib 12, test 24), da decidere uno per uno fra `await` e `unawaited(...)`.
- **Dove atterra.** `analysis_options.yaml` più i punti segnalati, per esempio `lib/core/platform/panel_windows.dart:110-113` e `lib/features/ai_assistant/controllers/ai_chat_controller.dart:1568`.
- **Cosa ottiene la persona.** Un errore di una finestra che non si apre, o di un salvataggio fallito, arriva a chi mostra il motivo invece di finire in un errore non raccolto.
- **Sforzo.** S per il primo, S–M per il secondo. Un lint per PR, con tutte le correzioni dentro: `flutter analyze` ha `--fatal-infos` di default e `main` oggi è a zero segnalazioni.
- **Lasciati fuori.** `no_dynamic_casts` (77) e `no_raw_types` (39) rendono solo visibili i cast. Un guadagno vero chiede di riscrivere ogni punto con un parse controllato: solo se li vuoi.
- **Evidenza.** https://raw.githubusercontent.com/dart-lang/sdk/3.14.0/CHANGELOG.md; `/home/utente/flutter/packages/flutter_tools/lib/src/commands/analyze.dart:108`.

### 2.7 Correggere le spec che descrivono un renderer che non c'è più

- **Dove atterra.**
  - `docs/superpowers/specs/2026-10-10-graph-observability-design.md`, righe 366 (§8.5) e 446: dice Vulkan, ma sul runner GTK Impeller usa OpenGL ES.
  - `docs/superpowers/specs/2026-11-11-workspace-3d-design.md`, righe 33-34 e 146: «Skia su GL».
  - `.claude/CLAUDE.md`, righe 157-163: registra la 3.50 senza nominare Impeller.
- **Cosa ottiene la persona.** Nulla di visibile; chi lavora su grafo e stanza 3D parte da fatti giusti.
- **Sforzo.** S.
- **Evidenza.** `/home/utente/flutter/engine/src/flutter/shell/platform/linux/fl_engine.cc` righe 695-709 e 789-794 (solo `opengl`/`software`; `kVulkan` dà «Unsupported renderer type»); `/home/utente/flutter/engine/src/flutter/shell/platform/linux/fl_dart_project.cc:65`.

### 2.8 Preset dei test (`flutter test -P`)

- **Dove atterra.** Un blocco `presets:` in `dart_test.yaml`, per esempio `perf: {include_tags: perf, run_skipped: true}`, più i commenti che citano i comandi in `test/eval/agent_eval_test.dart` e `test/features/ai_assistant/code_map_wiring_test.dart`.
- **Cosa ottiene la persona.** Nulla di visibile. `flutter test -P perf` sostituisce `flutter test -t perf --run-skipped`.
- **Sforzo.** S.
- **Avviso.** Un `-P eval` più corto rende più facile avviare per sbaglio una run col modello: le variabili `KIT_LIVE` e `MODEL_PARAMS_LIVE` restano la vera protezione.
- **Evidenza.** Commit db3ac0219f8 (#190878) ed e930aa72476 (#190541); `/home/utente/flutter/packages/flutter_tools/lib/src/commands/test.dart` righe 114-131.

### 2.9 `debugPaintFocusBoxes` per chi sviluppa

- **Cos'è.** Disegna l'albero del fuoco in cinque colori: verde il primario, blu la catena, ciano i nodi nel giro di Tab, giallo quelli fuori dal Tab, rosso i non focalizzabili.
- **Dove atterra.** Nessun file: si accende da DevTools, non da `lib/main.dart`.
- **Cosa ottiene la persona.** Nulla di diretto; meno punti in cui il fuoco da tastiera si perde, una volta usato.
- **Sforzo.** S.
- **Evidenza.** `/home/utente/flutter/packages/flutter/lib/src/widgets/debug.dart:181-201`; commit 89412d50ea2.

## 3. Serve una tua decisione

### 3.1 Far tornare costruibile l'APK del telefono (AGP 9.x + Kotlin 2.4.x)

- **Cos'è.** `flutter build apk` si ferma alla configurazione di Gradle. `--android-skip-build-dependency-validation` non evita il crash.
- **Dove atterra.**
  - `android/settings.gradle.kts`: `com.android.application` 8.11.1 → 9.3.1 e `org.jetbrains.kotlin.android` 2.2.20 → 2.4.20 (valori del template 3.50; i minimi 9.1.1 / 2.4.10 funzionano ma stampano un avviso).
  - `android/app/build.gradle.kts` (locked) solo se la build rifiuta `kotlinOptions`.
  - `pubspec.yaml` e `pubspec.lock` solo se un plugin vecchio cade.
  - Nessun cambio a Gradle 9.5.1, a `android/gradle.properties` né al codice Dart.
- **Cosa ottiene la persona.** Oggi niente di ciò che si scrive in `lib/features/phone` può arrivare al telefono Android. Dopo, la faccia telefono si aggiorna di nuovo e prende le correzioni del motore 3.45–3.50 (crash all'avvio su Android modificati dai produttori, driver Vulkan difettosi). L'app iPhone non è toccata.
- **Sforzo.** M: la modifica è S, la build vera e l'eventuale caduta dei plugin la portano a M.
- **Rischio.** Medio. Cinque plugin Android precedono AGP 9: `file_picker` 8.3.7, `desktop_drop` 0.5.0, `device_info_plus` 10.1.2, `flutter_local_notifications` 18.0.1, `flutter_secure_storage` 9.2.4. Quali cadono si scopre solo costruendo.
- **Evidenza.** `/home/utente/flutter/packages/flutter_tools/gradle/src/main/kotlin/DependencyVersionChecker.kt` righe 94-111; commit ce6e766ad1c (#193813) e 0bd6a252587; `/home/utente/flutter/packages/flutter_tools/lib/src/android/gradle_utils.dart`; https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin/for-app-developers.
- **Decisione.**
  1. Sì all'upgrade maggiore della toolchain Android in `android/settings.gradle.kts`.
  2. Sì allo scaricamento di AGP 9.3.1 e KGP 2.4.20 alla prima build.
  3. Se serve: modifica del file locked `android/app/build.gradle.kts`.
  4. Se serve: upgrade maggiore di un plugin, uno per PR.

### 3.2 Verifica dell'irrigidimento degli Intent sul link di abbinamento

- **Cos'è.** In un APK release costruito con la 3.50 un'altra app non può più scegliere route iniziale, entrypoint o motore in cache passando dall'activity esportata. Chiude anche la via «dal telefono alla plancia» contro altre app. Le build debug e profile accettano ancora tutto.
- **Dove atterra.** Nessun sorgente. Una passata su un dispositivo, in release, dei flussi di `lib/features/phone/phone_mic_screen.dart` (link a freddo, link a caldo, scansione QR), più la prova negativa `adb shell am start -n com.cm999club.brainiac_plus/.MainActivity --es route /settings`, che deve atterrare sulla home del telefono.
- **Sforzo.** S. **Rischio.** Basso.
- **Evidenza.** https://docs.flutter.dev/release/breaking-changes/stricter-android-entrypoint-intent-verification; https://docs.flutter.dev/release/breaking-changes/restrict-android-engine-flags-release-mode; commit 4759fcb1907 (#190249).
- **Decisione.** Nessuna propria: è bloccata dalla 3.1. La release resta firmata con la chiave di debug, condizione già esistente.

### 3.3 Voci di sistema di Material in italiano

- **Cos'è.** Nessun `MaterialApp` dichiara delegati di localizzazione, quindi il menu del tasto destro e i nomi automatici sono in inglese. Con `material_ui` le traduzioni sono nel pacchetto.
- **Dove atterra.** Una costante condivisa (delegati `GlobalMaterialLocalizations.delegates`, `locale: const Locale('it')`, `supportedLocales: const [Locale('it')]`) usata dai cinque `MaterialApp`:
  - `lib/main.dart:96` e `:103` (locked)
  - `lib/features/dashboard/screens/panel_window.dart:70` e `:89`
  - `lib/features/dashboard/screens/document_window.dart:54`

  Serve un test nuovo che apra il menu contestuale.
- **Cosa ottiene la persona.** Tasto destro su 75 campi di testo e 35 testi selezionabili: «Taglia / Copia / Incolla / Seleziona tutto», anche nelle finestre staccate; «Indietro» sulle frecce automatiche; il menu ⋮ dei Pacchetti dice «Mostra il menu». Con Orca, le stesse etichette in italiano.
- **Sforzo.** S. **Rischio.** Basso, reversibile.
- **Evidenza.** `~/.pub-cache/hosted/pub.dev/material_ui-1.11.0/lib/src/global_material_localizations.dart:674-678`; `~/.pub-cache/hosted/pub.dev/material_ui-1.11.0/lib/src/l10n/material_it.arb`; https://docs.flutter.dev/release/breaking-changes/material-ui-and-cupertino-ui.
- **Decisione.**
  1. Sì a modificare `lib/main.dart`.
  2. Forzare l'italiano (consigliato: il sistema è `en_US`, seguire il sistema lascerebbe tutto in inglese) oppure farne un'impostazione.
  3. Tenere le traduzioni ufficiali come sono («Ignora», «Rete», «Menu popup») o sovrascriverne alcune.

### 3.4 Impeller: misurarlo e decidere se restarci

- **Cos'è.** Il runner non chiama `fl_dart_project_set_enable_impeller`, quindi ogni bundle ricostruito con la 3.50 usa Impeller. I tetti di prestazione nelle spec sono stati misurati su Skia 3.44, e la scelta `FL_UI_THREAD_POLICY_RUN_ON_SEPARATE_THREAD` nasceva da quei numeri.
- **Dove atterra.**
  - Misura: `tool/workspace3d_frames_bench.dart` e `tool/graph_canvas_bench.dart`, in `--profile`, nelle due gambe. Vanno guardati a occhio anche il vetro (`lib/core/theme/glassmorphism.dart`), gli angoli trasparenti (`lib/core/window/window_corners.dart`) e il testo chiaro su scuro.
  - Gamba Skia: `flutter run --profile -d linux --no-enable-impeller -t …`, oppure `FLUTTER_ENGINE_SWITCHES=1 FLUTTER_ENGINE_SWITCH_1=enable-impeller=false` (solo debug e profile). Non è lo Skia di ieri: il framebuffer resta MSAA 4× perché legge il flag del progetto.
  - Scelta: nessuna riga se si resta su Impeller. Solo `fl_dart_project_set_enable_impeller(project, FALSE)` in `linux/runner/my_application.cc` cambia qualcosa, con una guardia in `test/linux/`.
- **Cosa ottiene la persona.** Sapere con numeri se grafo e stanza 3D sono più fluidi o più lenti di ieri, e avere una via d'uscita provata. «Testo più nitido» non è dimostrato.
- **Sforzo.** S per le due gambe dei due banchi, M con le varianti del grafo e le schermate a vista. Non esiste un banco della plancia.
- **Rischio.** Medio. Già visto un segfault di Mesa libgallium nel raster thread con i banchi accanto all'app. Profile e release cambieranno renderer alla prima ricostruzione, senza avviso.
- **Evidenza.** `/home/utente/flutter/engine/src/flutter/shell/platform/linux/fl_dart_project.cc:65`; `/home/utente/flutter/engine/src/flutter/shell/platform/linux/fl_engine.cc` righe 297-299 e 820-844; commit fa137457bad «Turn linux impeller on by default (#187573)»; https://flutter.dev/blog/whats-new-in-flutter-3-47; https://docs.flutter.dev/perf/impeller.
- **Decisione.**
  1. Ok a far girare i banchi: usano la GPU, quindi a GPU libera e con l'app chiusa senza run in corso, oppure con `dbus-run-session -- flutter run --profile …`.
  2. Restare su Impeller oppure tornare a Skia con la riga `FALSE` nel runner, sapendo che l'opt-out verrà tolto.
  3. Se vuoi la gamba Skia pulita: quella riga su un ramo usa e getta.

### 3.5 Tooltip che restano aperti sotto il puntatore (WCAG 1.4.13)

- **Dove atterra.** `tooltipTheme: TooltipThemeData(ignorePointer: false)` in `lightTheme` e `darkTheme` di `lib/core/theme/app_theme.dart`. Copre i 112 `Tooltip(` e i 194 parametri `tooltip:`.
- **Cosa ottiene la persona.** Chi ingrandisce lo schermo o legge piano può portare il puntatore sul suggerimento senza vederlo sparire.
- **Sforzo.** S (due righe), più la verifica a mano delle barre fitte. **Rischio.** Medio-basso: finché è visibile il tooltip intercetta clic, hover e scroll di ciò che sta sotto (barre del grafo del codice e della stanza 3D).
- **Evidenza.** `~/.pub-cache/hosted/pub.dev/material_ui-1.11.0/lib/src/tooltip_theme.dart:142-148`; `/home/utente/flutter/packages/flutter/lib/src/widgets/raw_tooltip.dart:875-895`.
- **Decisione.** Scelta di UX: accettare che il tooltip blocchi il puntatore sopra i controlli vicini.

### 3.6 Chiudere davvero le finestre staccate

- **Cos'è.** Oggi il runner le nasconde, perché distruggerle faceva cadere l'app. Ogni apertura crea un motore Flutter che resta in memoria fino all'uscita: le finestre nascoste non vengono mai riusate. Fra 3.44 e 3.50 il motore Linux ha corretto proprio la distruzione di una view mentre il raster thread disegna. Regge come esperimento, non come correzione accertata: `fl_view_dispose` rifiuta ancora la vista implicita, e su Wayland c'è un renderer nuovo mai provato su questo caso.
- **Dove atterra.** `linux/runner/my_application.cc:267-312` (`panel_window_delete_event_cb`, `panel_window_created_cb`); `lib/core/platform/panel_windows.dart` (`hidePanelWindow`); `lib/features/dashboard/screens/panel_window.dart:37`; `lib/features/dashboard/controllers/window_bus_provider.dart:81-83`. Il messaggio «closed» su `brainiac/panel` va tenuto e mandato prima di distruggere.
- **Cosa ottiene la persona.** Chiudere una finestra staccata libera memoria e superfici grafiche, sulla stessa macchina che tiene un modello da 27B.
- **Sforzo.** M: prima la riproduzione su un'app minima con id GApplication diverso, con cicli ripetuti apri/chiudi. **Rischio.** Alto finché non provato: fallire è un segfault di tutto il processo.
- **Evidenza.** Commit c2e79e16c95 (#188702), 71876e6231d (#193268), becb39948f2 (#186848); `/home/utente/flutter/engine/src/flutter/shell/platform/linux/fl_view.cc` righe 556-589 e 698-716; `~/.pub-cache/hosted/pub.dev/desktop_multi_window-0.2.1/linux/flutter_window.cc:19` e `:48`.
- **Decisione.** Ok a costruire e lanciare un bundle di prova che apre finestre, a nessuna run in corso; poi ok a modificare `linux/runner/my_application.cc` togliendo una protezione contro un crash.

### 3.7 Seguire il «Contrasto elevato» di GNOME

- **Cos'è.** Il motore Linux passa già il flag (dal 2022, via portale XDG): non è una novità 3.50. L'app non lo legge mai.
- **Dove atterra.**
  - Prima fetta (M): vetro opaco e bordi più netti nei primitivi condivisi, `lib/core/theme/glassmorphism.dart` e `lib/features/ai_assistant/widgets/chat/message_bubble.dart`, leggendo `MediaQuery.highContrastOf(context)`.
  - Palette completa (L): `lib/features/dashboard/widgets/hud/hud_theme.dart` ha 11 costanti statiche usate 1165 volte in 197 file.
  - La guardia `test/core/theme/text_contrast_guard_test.dart` va estesa.
- **Cosa ottiene la persona.** Chi accende il contrasto elevato nel sistema ha bordi e testi più netti anche in BrainiacPlus; oggi è l'unica finestra che resta uguale.
- **Rischio.** Medio. Non provato con l'interruttore acceso; fuori da GNOME il flag non arriva.
- **Evidenza.** `/home/utente/flutter/engine/src/flutter/shell/platform/linux/fl_settings_handler.cc:36-57`; `/home/utente/flutter/engine/src/flutter/shell/platform/linux/fl_settings_portal.cc:27-33`.
- **Decisione.** Seconda palette sì o no, e quanto estesa. `lib/main.dart` serve solo se vuoi anche `highContrastTheme` per i widget Material: è facoltativo.

### 3.8 Annunci a Orca che passano avanti nella coda

- **Cos'è.** `SemanticsService.sendAnnouncement` accetta `assertiveness`, e su Linux il livello arriva fino a Orca. Orca 50.3 però lo usa solo per la priorità in coda, non per interrompere il parlato: il beneficio è piccolo e non dimostrato.
- **Dove atterra.** `lib/features/automation/widgets/automation_feedback.dart:340-350` (`announceAfterFocus`); `lib/features/ai_assistant/widgets/chat/interaction_card.dart:60`; `lib/features/voice/voice_key.dart:237` e `:268`; `lib/features/automation/widgets/automation_editor.dart:784`. Nella card di approvazione l'annuncio parte nello stesso fotogramma di `requestFocus()`: lì probabilmente conta di più aspettare i due fotogrammi che il livello assertivo.
- **Sforzo.** S più una prova con Orca. **Rischio.** Basso.
- **Evidenza.** `/home/utente/flutter/engine/src/flutter/shell/platform/linux/fl_view_accessible.cc:214-225`; `/usr/lib/python3/dist-packages/orca/event_manager.py:137-143`.
- **Decisione.** Quali messaggi (errori, approvazioni di comandi rischiosi) meritano la precedenza; e se vuoi anche l'annuncio del titolo all'ingresso in pagina, che è ciò che darebbe davvero «sento dove sono».

### 3.9 Clic col tasto centrale su chat e progetti

- **Dove atterra.** `lib/features/ai_assistant/widgets/chat/chat_sessions_sidebar.dart` (`_SessionTile`, riga 256) e `lib/features/dashboard/board/tiles/projects/project_card.dart` (`_Tappable`, riga 103), con `onTertiaryTapUp` di `material_ui`.
- **Cosa ottiene la persona.** Una scorciatoia verso azioni che esistono già: sul progetto aprire la cartella, la chat o il grafo (`lib/features/dashboard/board/tiles/project_actions.dart`) o un terminale nella sua cartella. Non una finestra per chat o per progetto: quella sarebbe una funzione nuova.
- **Sforzo.** S. **Rischio.** Basso; mai un'azione distruttiva diretta.
- **Evidenza.** `~/.pub-cache/hosted/pub.dev/material_ui-1.11.0/lib/src/ink_well.dart:318-320`; `/home/utente/flutter/engine/src/flutter/shell/platform/linux/fl_pointer_manager.cc:53-54`.
- **Decisione.** Cosa fa il tasto centrale.

### 3.10 Sfondo sfocato dietro il menu laterale (`barrierBuilder`)

- **Cos'è.** `barrierBuilder` esiste solo su `showGeneralDialog` e `RawDialogRoute`. `showDialog` non ce l'ha, né nell'SDK né in `material_ui` 1.11.0, anche se il blog 3.50 lo scrive.
- **Dove atterra.** `lib/core/widgets/app_sidebar.dart:42-46`, l'unico `showGeneralDialog`, riusando il vetro di `lib/core/theme/glassmorphism.dart`. Per le 62 chiamate a `showDialog` servirebbe una sottoclasse di `DialogRoute` che sovrascrive `buildModalBarrier()`, cosa che non richiede la 3.50.
- **Cosa ottiene la persona.** La pagina dietro il menu sfocata oltre che scurita.
- **Sforzo.** S per il menu; M per i dialoghi, a piccole PR. **Rischio.** Medio-basso: la sfocatura a finestra intera si ricalcola a ogni fotogramma in cui la plancia sotto ridisegna, sulla GPU dell'inferenza. Il repo ha già tolto una sfocatura per questo.
- **Evidenza.** `/home/utente/flutter/packages/flutter/lib/src/widgets/routes.dart` righe 2602, 2631-2634, 2793, 2886-2900; commit edcf4c868b9 (#187992).
- **Decisione.** Scelta di design e di costo GPU; la misura a modello acceso va concordata.

### 3.11 Telefono: schermo oscurato durante la condivisione (`SensitiveContent`)

- **Cos'è.** Su Android 15+ oscura l'intera finestra dell'app durante una proiezione, non il solo widget. Non è nuovo nella 3.50.
- **Dove atterra.** Il corpo di `lib/features/phone/phone_mic_screen.dart`; `android/app` non si tocca. I test in `test/features/phone/` possono chiedere un pump in più.
- **Cosa ottiene la persona.** Durante un cast o una riunione, trascrizioni e chat del PC non entrano nella trasmissione. Il rovescio: non può più mostrare l'app in condivisione.
- **Sforzo.** S. **Rischio.** Basso, ma un fotogramma può sfuggire e si verifica solo su un dispositivo, dopo la 3.1.
- **Evidenza.** `/home/utente/flutter/packages/flutter/lib/src/widgets/sensitive_content.dart:296-333`.
- **Decisione.** Oscurare sempre tutta la faccia telefono, oppure dietro un interruttore.

### 3.12 Togliere i due plugin nativi senza importatori

- **Cos'è.** `device_info_plus` e `flutter_secure_storage` non hanno importatori in `lib/`, `test/`, `tool/`, e nessun pacchetto dipende da loro. Il primo è una scoperta nuova rispetto a «Debito noto».
- **Dove atterra.** `pubspec.yaml` e `pubspec.lock`. Per `flutter_secure_storage` anche `linux/flutter/generated_plugins.cmake` e `generated_plugin_registrant.cc`, rigenerati.
- **Cosa ottiene la persona.** Nulla di visibile; meno codice nativo di terzi nell'APK che apre microfono e fotocamera e nel bundle Linux.
- **Sforzo.** S, due PR. **Rischio.** Basso.
- **Evidenza.** `/home/utente/BrainiacPlus/.flutter-plugins-dependencies`.
- **Decisione.** Sì alle due rimozioni. Gli upgrade di `file_picker`, `desktop_drop` e `flutter_local_notifications` hanno senso solo se la build della 3.1 li rifiuta.

### 3.13 Una build di prova che gira accanto all'app di tutti i giorni (flavor, metà CMake)

- **Dove atterra.**
  - `linux/CMakeLists.txt`, tra riga 55 e riga 63: suffisso al solo `APPLICATION_ID`. `BINARY_NAME` deve restare letterale, perché il tool lo legge con una regex.
  - `lib/core/services/linux_desktop_integration.dart:35`.
  - Porte per flavor: `lib/features/devices/providers/device_link_providers.dart:38` (9465) e `lib/features/ai_assistant/observability/metrics_providers.dart:30` (9464).
- **Cosa ottiene la persona.** Provare una build nuova senza chiudere l'app vera né interrompere un agente. La build di prova parte con un profilo vuoto, perché la cartella dati deriva dall'id.
- **Sforzo.** M. **Rischio.** Medio-alto senza freno: `InferenceGate` è per processo, quindi due istanze possono mandare due inferenze insieme; `~/.brainiac/` resta condivisa.
- **Evidenza.** `/home/utente/flutter/packages/flutter_tools/lib/src/cmake.dart` righe 14-26 e 110-117; https://docs.flutter.dev/deployment/flavors-linux.
- **Decisione.** Modifica al CMake nativo; se la build di prova può usare microfono e GPU o parte muta; dove vive il suo stato.

### 3.14 Stanza 3D con profondità vera (R2)

Quattro passi, nell'ordine.

**a) Spike con `flutter_scene` 0.24.3 su un ramo usa e getta (M).**
- Il runner non serve: `flutter run -d linux --enable-flutter-gpu`. `dart run flutter_scene:init` non serve per le primitive.
- Misura: se il contesto sale su Mesa 26.0.8 / OpenGL ES, tempi di fotogramma su una scena come `affollato`, scatto alla prima pipeline, finestra trasparente, VRAM accanto a Qwen, quale delle due GPU disegna.
- Non è «una dipendenza»: cambia 17 voci del lock.
  - 12 pacchetti nuovi, fra cui `flat_buffers` senza publisher verificato.
  - 5 upgrade forzati: `hooks` 1.0.1→2.2.0, `code_assets` 1.0.0→2.2.0, `native_toolchain_c`, `objective_c`, `sqlite3` 3.1.6→3.9.1 (la libreria nativa del database).
- Porta un build hook che scrive nella pub cache.
- Evidenza: https://pub.dev/packages/flutter_scene; https://pub.dev/packages/flutter_scene/changelog; `/home/utente/flutter/packages/flutter_tools/lib/src/desktop_device.dart:302-303`; `/home/utente/flutter/docs/engine/impeller/Flutter-GPU.md`.

**b) R2 in prodotto (L, rischio alto).**
- `fl_dart_project_set_enable_flutter_gpu(project, TRUE)` dopo `fl_dart_project_new()` in `linux/runner/my_application.cc:389`, con guardia in `test/linux/`. In release è l'unica via.
- Un'interfaccia di renderer da creare in `lib/features/workspace3d/render/` (oggi non esiste).
- `RendererCaps(depthBuffer: true)` in `lib/features/workspace3d/scene/validator.dart`.
- La geometria va costruita dal `GlbModel` già convalidato da `lib/features/workspace3d/assets/glb_reader.dart`.
- La dipendenza vale per tutta l'app: gli hook girano e l'APK cresce anche su Android.
- Cosa ottiene la persona: oggetti che possono toccarsi senza errori d'ordine, ombre, materiali PBR, texture vere. «Luci emissive che illuminano i vicini» non è scritto da nessuna parte.
- Evidenza: `/home/utente/flutter/engine/src/flutter/shell/platform/linux/public/flutter_linux/fl_dart_project.h:181-198`; commit 4ff86d444fb (#190684); `/home/utente/flutter/engine/src/flutter/lib/gpu/context.cc:39-80`.

**c) Alternativa se lo spike boccia `flutter_scene`: z-buffer di casa su `flutter_gpu` (L, rischio alto).**
- Dove: `lib/features/workspace3d/render/` dopo un refactor di `room_frame.dart`, due shader, `flutter_gpu: sdk: flutter` in `pubspec.yaml`, lo stesso flag nel runner.
- Cosa ottiene la persona: ordine giusto per pixel fra gli oggetti, senza PBR né ombre.
- Evidenza: `/home/utente/flutter/engine/src/flutter/lib/gpu/lib/src/context.dart`; https://pub.dev/api/packages/flutter_gpu_shaders.

**d) Il solo flag nel runner** è una riga inerte finché nessuno usa `flutter_gpu` (S).

- **Decisione.** Prima dello spike: il pacchetto con i 5 upgrade forzati (due maggiori più SQLite nativo), `flat_buffers` non verificato, l'uso della GPU accanto a Qwen. Dopo: la riga nel runner, la regola per una stanza con compenetrazioni quando si ripiega su R1, se i modelli tuoi passano dall'importatore di `flutter_scene` o restano dietro `glb_reader.dart`.

### 3.15 Panorama sferico e alone degli oggetti luminosi (fragment shader)

- **Cos'è.** Lo skybox è un `FragmentShader` usato come `Paint.shader` e funzionava anche su Skia: mancava solo la riga `shaders:`. `ImageFilter.shader`, che serve per l'alone, richiede Impeller, ora di default.
- **Dove atterra.** Sezione `flutter:` di `pubspec.yaml` e una cartella per i `.frag`; uno strato nuovo in fondo allo `Stack` di `lib/features/workspace3d/screens/workspace3d_screen.dart`, prima di `roomLayer` (oggi non esiste); un `ImageFiltered` attorno al livello della stanza, con ripiego quando `ImageFilter.isShaderFilterSupported` è falso.
- **Cosa ottiene la persona.** Quando si costruirà lo sfondo, un panorama che segue la camera invece della versione piatta, e un alone sugli oggetti emissivi. Oggi dietro la stanza c'è il colore piatto della `Scaffold`.
- **Sforzo.** L insieme allo sfondo del piano materiali, non ancora costruito; M il solo alone. **Rischio.** Medio.
- **Evidenza.** `/home/utente/flutter/bin/cache/pkg/sky_engine/lib/ui/painting.dart` righe 4405-4500; commit 0c52dee3bc3 (#188544); `docs/superpowers/specs/2026-11-13-workspace-environment-materials-design.md` righe 437-454 e 720-727.
- **Decisione.** La riga `shaders:`, il via al piano ambiente e materiali (fermo per scelta), e la domanda 5 della spec sulle immagini tue.

### 3.16 Server MCP di Dart per l'agente dell'app sui progetti Flutter

- **Cos'è.** `dart mcp-server` (pacchetto `dart_mcp_server` 1.2.2) dà diagnostica dell'analyzer con file e riga, ricerca di simboli e test che riportano solo i falliti. Non l'ha sbloccato la 3.50, e si può già aggiungere a mano in Impostazioni → AI → server MCP.
- **Dove atterra.** `lib/features/ai_assistant/mcp/` (radici del progetto attivo: oggi il client manda `capabilities: {}`; timeout oltre i 30 s; percorso di `dart`), filtro per tipo di progetto come `lib/features/craft_apps/craft_tool_scope.dart`. Il gate `verify` di `lib/core/services/project_kind.dart:381` resta.
- **Cosa ottiene la persona.** L'agente vede errori esatti invece di log lunghi. Non misurato: le misure del progetto dicono che strumenti in più non hanno fatto leggere meno il 27B, quindi va misurato prima di accenderlo di default.
- **Sforzo.** M. **Rischio.** Il server scarica da pub.dev l'ultima versione a ogni avvio, senza pin; senza allowlist il modello riceve anche `pub` (modifica il pubspec, rete).
- **Evidenza.** `/home/utente/.pub-cache/hosted/pub.dev/dart_mcp_server-1.2.2/README.md`; https://docs.flutter.dev/ai/tools.
- **Decisione.** Un server nel perimetro dell'agente che scarica codice di terzi non fissato; quali strumenti in allowlist (`analyze_files` + `lsp` + `run_tests` + `roots` sono circa 8,3 KB di schema); se è fidato, così le run in background lo usano senza card.

### 3.17 Strumenti di sviluppo

Nessun guadagno visibile nell'app.

| Voce | Dove atterra | Sforzo | Decisione |
|---|---|---|---|
| `run_tests` nel server MCP delle sessioni Claude | `~/.claude.json`, args `--enable run_tests` | S | Modifica alla tua configurazione Claude. Consiglio: solo `run_tests`, non `flutter_app_lifecycle` (l'app lanciata muore con la sessione). Il gate Bash resta quello canonico. |
| Misurare `flutter test --experimental-faster-testing` | Eventuale riga in `.claude/CLAUDE.md` «Gate di qualità» | S | Una run completa di confronto a macchina libera. Prima va verificato su due file che `dart_test.yaml` salti ancora `eval`, `perf`, `live`. `--coverage` in questa modalità non funziona. |
| SDK `^3.14.0` con `dart migrate` | `pubspec.yaml` e 357–361 file riformattati | M | Cambio di versione SDK, e quando prendere il riformatto: aumento e riformatto arrivano insieme e confliggono con ogni ramo aperto. |
| Widget Previewer | Funzioni `@Preview` dentro `lib/`, a partire da `lib/core/theme/glassmorphism.dart` | S–M | Codice solo-anteprima accanto al codice di produzione; il tool modifica `.gitignore`, scarica pacchetti nella sua impalcatura, apre un server web e Chrome. |
| Plugin dell'analyzer per le guardie | Pacchetto nuovo, es. `tool/brainiac_lints/`, e blocco `plugins:` in `analysis_options.yaml` | M (3–4 regole), L (tutte) | Un secondo pacchetto nel repo che cambia il gate `flutter analyze` per ogni sessione e chiede pub.dev alla prima analisi. |
| Pub workspace per il codice Dart puro | `pubspec.yaml` e una cartella `packages/` | L | Ristrutturazione fuori dalla regola micro-change. Consiglio: non ora, `test/tool/pure_dart_closure_test.dart` dà già lo stesso beneficio. |

Evidenza: `/home/utente/.pub-cache/hosted/pub.dev/dart_mcp_server-1.2.2/lib/src/mixins/dash_cli.dart:122`; `/home/utente/flutter/packages/flutter_tools/lib/src/commands/test.dart:95-101`; commit 05ee849d124 (#190875); https://dart.dev/tools/dart-migrate; https://docs.flutter.dev/tools/widget-previewer; https://dart.dev/tools/analyzer-plugins; `/home/utente/flutter/dev/flutter_analyzer_plugin`; https://dart.dev/tools/pub/workspaces.

### 3.18 Kotlin integrato in AGP (stato d'arrivo, senza scadenza)

- **Dove atterra.** Dopo la 3.1: `android/gradle.properties` (`android.builtInKotlin=false` → `true`, per ultimo); `android/app/build.gradle.kts` (locked: via `id("kotlin-android")`, e `kotlinOptions` diventa `kotlin { compilerOptions { … } }`); `pubspec.yaml` per `desktop_drop` (0.8.4 tiene l'API attuale) e `device_info_plus` (o la sua rimozione, 3.12).
- **Cosa ottiene la persona.** Nulla di visibile: la build del telefono non si rompe una seconda volta quando Flutter toglierà il plugin Kotlin.
- **Sforzo.** S–M. **Rischio.** Medio.
- **Evidenza.** https://docs.flutter.dev/release/breaking-changes/migrate-to-built-in-kotlin; commit 5c55b772c55 (#188543).
- **Decisione.** Modifica del file locked e gli upgrade; conviene deciderla insieme alla 3.1, così il file locked si apre una volta sola.

### 3.19 Wayland nativo come opzione (priorità bassa)

- **Cos'è.** Il launcher forza `GDK_BACKEND=x11` per scelta. Su Wayland la 3.50 usa un renderer nuovo, che evita una copia in memoria per fotogramma.
- **Dove atterra.** `backendPrefix` in `lib/core/services/linux_desktop_integration.dart`, una voce in Impostazioni, `docs/ui-commands.md`, e i test `test/core/services/linux_desktop_integration_test.dart:355` e `:375`.
- **Cosa ottiene la persona.** Su questa macchina nessun guadagno HiDPI: gli schermi sono a scala 1. Forse fotogrammi meno costosi, da misurare.
- **Sforzo.** S la prova, S–M l'opzione. **Rischio.** Alto: renderer di tre mesi con correzioni per finestre nere; si perde la cattura con `xwd`; angoli, trascinamento, tray e finestre staccate vanno riprovati.
- **Evidenza.** Commit 706edcdc32f (#191389), 684c00404cc, e44e7f7a016 (#192910); `/home/utente/flutter/engine/src/flutter/shell/platform/linux/fl_view.cc:698-712`.
- **Decisione.** Cambiare, anche solo come opzione, una scelta che hai dichiarato.

### 3.20 Finestre multiple dell'SDK: aspettare

- **Cos'è.** `Window`, `DialogWindow`, `PopupWindow`, `TooltipWindow` sono nel sorgente ma interni, dietro il flag `windowing`, disponibile solo sul canale master.
- **Dove atterrerebbe.** `lib/core/platform/panel_windows.dart`, `lib/core/platform/window_bus.dart`, `lib/main.dart` (radice con `runWidget`, un `MaterialApp` per finestra), runner.
- **Cosa otterrebbe la persona.** Finestre staccate che leggono lo stato vivo senza specchio a messaggi.
- **Sforzo.** L. **Rischio.** Alto.
- **Evidenza.** `/home/utente/flutter/packages/flutter/lib/src/widgets/_window.dart`; `/home/utente/flutter/packages/flutter_tools/lib/src/features.dart:266-272`.
- **Decisione.** Nessuna ora. Segnale per ripartire: `windowingFeature` con `stable: FeatureChannelSetting(available: true)` in quel file.

### 3.21 Code della migrazione a `material_ui`

- La migrazione è su `main` in locale (659195ad). Resta da decidere il push.
- Marionette 0.7.0 riconosce i controlli con `is` sui tipi del Material vecchio, quindi `get_interactive_elements` non vede più quelli di `material_ui`. Il rimedio è passare `isInteractiveElement` a `MarionetteBinding.ensureInitialized` in `lib/main.dart` (locked). Tocca solo il loop di debug.
- Evidenza: `~/.pub-cache/hosted/pub.dev/marionette_flutter-0.7.0/lib/src/binding/marionette_configuration.dart:282-308`; https://github.com/flutter/flutter/issues/184093.

## 4. Rotture e avvisi da sapere

**Renderer**
- Ogni bundle Linux ricostruito con la 3.50 passa a Impeller senza avviso. Quelli con date vecchie (profile del 2026-10-12, release del 2026-10-20) restano su Skia finché non si ricostruiscono.
- In release non c'è via d'uscita da ambiente: `FLUTTER_ENGINE_SWITCHES` è compilato fuori. Vale solo la riga nel runner, e https://docs.flutter.dev/perf/impeller dice che verrà tolta.
- `flutter test` disegna con Skia software: i PNG di revisione (`WORKSPACE3D_PNG`, `DASHBOARD_PNG`, `HISTORY_PNG`, `AUTOMATIONS_PNG`) non mostrano i pixel del motore che gira nell'app. `flutter test --enable-impeller` esiste ma usa Vulkan software, diverso dall'app.
- Angoli trasparenti e finestra `rgba(0,0,0,0)` passano da un percorso di presentazione riscritto: serve un'occhiata dal vivo.
- Il rilascio sintetico in `start_move_drag` (`linux/runner/my_application.cc:191-203`) è ora coperto anche dal motore (commit 4ea9887b9f6): ridondante ma innocuo, non toglierlo senza prova.
- Dal 3.47 il contenuto render-to-texture su OpenGL ES è «top-down» (https://docs.flutter.dev/release/breaking-changes/opengles-render-to-texture-top-down). Il commento in `painting.dart:4435-4437` dice ancora di invertire la y: le due fonti si contraddicono, verificare a schermo prima di scrivere uno shader.

**Android**
- L'APK non si costruisce (vedi 3.1). Entrambe le versioni stanno in `android/settings.gradle.kts`, non in `android/app`.
- Costruire il telefono con un Flutter più vecchio non è una via d'uscita: albero e lock sono già della 3.50.
- `flutter build apk` fa girare i migratori del tool, che possono scrivere dentro `android/`. Oggi non hanno nulla da fare.
- Dal 3.47 `Semantics(header: true)` su Android non fa nulla: serve `headingLevel`. Su Linux è il contrario, conta solo `header: true`. Un titolo aggiunto alla faccia telefono deve tenerne conto.

**Tastiera e testo**
- Con un tooltip aperto il primo Esc lo chiude e viene consumato (`/home/utente/flutter/packages/flutter/lib/src/widgets/raw_tooltip.dart:831-850`, commit 5048996dd0d). Col puntatore fermo su un pulsante, per chiudere un dialogo possono servire due Esc. È già attivo, senza fare nulla.
- Un a-capo che cade su un soft hyphen (U+00AD) ora disegna un trattino (commit 3c5450855c1). In `lib/` non ce ne sono, ma il testo del modello o del web può contenerli.

**Material**
- `package:flutter/material.dart` è deprecato e congelato, senza data di rimozione.
- `find.byTooltip` di `flutter_test` guarda ancora il `Tooltip` dell'SDK: nei test si usa `findTooltip` (`test/support/find_tooltip.dart`).
- Dialoghi, tooltip e menu restano overlay dentro la finestra.
- Hanno zero importatori e tengono in vita il Material vecchio nel grafo: `fl_chart`, `xterm`, `glassmorphism_ui`, `flutter_speed_dial`, `supabase_flutter`, più `flutter_animate` e `font_awesome_flutter`. Toglierli chiede il tuo ok.

**Orca su Linux**
- Migliorano solo i titoli e i campi di testo (offset con accenti). Regioni vive e nomi di dialoghi non sono ancora mappati: `automationLiveRegionsSpoken` in `lib/features/automation/widgets/automation_feedback.dart` resta necessario.
- `MediaQuery.reduceMotion` non è alimentato su Linux: continuare a leggere `disableAnimations`.

**Strumenti**
- `dart mcp-server` si aggiorna da solo da pub.dev: 1.2.0, 1.2.1 e 1.2.2 scaricate in un mese, senza pin.
- La telemetria è accesa (`~/.dart-tool/dart-flutter-telemetry.config`, `reporting=1`) e dal commit 7fbcc089571 il tool registra quale agente AI lo invoca. Spegnerla è una scelta tua.
- `dart run -e` vuole un programma intero, con `main`.
- Dart 3.14 non rompe nulla nell'app: nessun uso di `Float32x4`, `dart:mirrors` o della famiglia `Isolate.runSync`.

**Niente di nuovo, per non cercarlo**
- Barra dei menu nativa su Linux, drag and drop nativo, IME su Linux, predictive back, edge-to-edge, DevTools, hot reload.
- `desktop_multi_window` 0.3.x è una riscrittura maggiore che non risolve lo stato condiviso.
- Hybrid Composition++ non serve: l'app non ha platform view, e non regge la sfocatura.

## 5. Scartate

- **Plugin ufficiale Flutter per agenti e skill di pacchetto nei progetti creati dal wizard.**
  - Nessuna delle 25 skill nomina `material_ui`; 7 delle 10 `flutter-*` importano il `package:flutter/material.dart` deprecato, quindi spingerebbero un progetto nuovo all'indietro.
  - Lato prodotto non atterra: una skill di BrainiacPlus è un file piatto `.brainiac/skills/<slug>.md`, nel prompt entra solo un indice di 1500 caratteri e l'agente non può leggere quella cartella.
  - La sola regola ufficiale chiede un hot restart dopo ogni modifica, che azzererebbe un'app a metà run.
  - Se lo scopo è far scrivere `material_ui` all'agente, basta una frase in `agentNotes` di `_flutterApp` (`lib/core/project_recipes/catalogue.dart`).
  - Fonti: https://docs.flutter.dev/ai/get-started; https://dart.dev/ai/package-skills; https://pub.dev/packages/skills.
- **«Il desktop riconosce un APK del telefono vecchio» mettendo `appBuildName` nell'handshake.**
  - Ogni build da febbraio dichiara `2.0.0+1`: un APK di un mese fa e uno di oggi mandano lo stesso valore.
  - Il protocollo ha già la sua versione (`deviceLinkProtocolVersion = 2`) e rifiuta in modo esplicito.
  - L'app iPhone è Swift e non ha quelle costanti.
  - Resta valida solo la parte «una sola fonte per la versione» (2.4). Mostrare la build del telefono nel pannello Dispositivi avrebbe senso solo dopo una regola per alzare la versione.

Parti tolte da proposte che per il resto reggono:

- `FocusableActionDetector.skipTraversal`, `ListView.separated(itemExtentBuilder:)` e `RawScrollbar.mouseCursor` esistono, ma oggi nel repo non hanno un posto: i cinque detector devono restare tappe del Tab, nessuna delle liste citate ha altezze note, non c'è nessun `RawScrollbar`.
- Scanline e vignetta dell'HUD a shader: sono già disegnate una volta sola, nessun guadagno.
- Inversione dei colori su Android: il sistema inverte già tutto lo schermo.
- Le basi M3 a contrasto medio/alto di `material_ui` 1.5.0: `AppTheme` passa uno schema esplicito, non danno nulla.
- Nuovo default della `TabBar` a 24dp: non tocca l'unica `TabBar`, che ha un indicatore suo.
## Stato

Costruito il 2026-11-15 sul ramo `feat/flutter-3-50-gains`, una voce per commit. Niente di questo è stato provato nell'app aperta né ascoltato con Orca: la prova è nei test.

| Voce | Commit | Cosa resta |
| --- | --- | --- |
| 2.1 Titoli come intestazioni | `fb4db9ef`, `0bf6f741` | `HeadingSemantics` e `PageTitle` sono l'unico posto che scrive un titolo (mettono `header: true` e `headingLevel`). I 19 `header: true` di prima non sono stati spostati lì. Le tre prove dal vivo con Orca restano da fare. La prima tappa del wizard e la barra della plancia non hanno un titolo. |
| 2.4 Versione da una fonte sola | `c957f642` | `lib/core/config/app_version.dart`, Dart puro, legge gli stessi define dell'SDK. Il numero di build non ha ancora un lettore. |
| 2.5 Build `--flavor dev` | `66237b2f` | Guardia nel controller dell'avvio automatico. Il ramo macOS non è guardato. `flutter run -d linux --flavor dev` non è stato eseguito. |
| 2.6 `simple_directive_paths` | `ca16b3ac` | Fatto. |
| 2.6 `unawaited_futures` | `36354f0d` | Un solo cambio di comportamento: `openPanelWindow` aspetta `setFrame`/`setTitle`/`show`, e se `show` fallisce l'errore arriva a chi ha chiesto la finestra. |
| 2.7 Spec sul renderer | `9bff732a` | Corrette le frasi sbagliate. Le frasi «serve l'ok all'SDK 3.47» nelle spec del grafo e della stanza 3D sono rimaste: dipendono dalle decisioni 3.4 e 3.14. |
| 2.8 Preset dei test | `9bff732a` | Solo `perf`. Nessun preset `eval` o `live`, per non rendere più facile avviare una run col modello: una guardia lo vieta. |
| 2.2 Passata di accessibilità | — | Non costruita: chiede l'app aperta. |
| 2.3 Contrasto colore sul telefono | — | Passata alla sessione che cura l'app mobile. |
| 2.9 `debugPaintFocusBoxes` | — | Nessun file: si accende da DevTools. |
