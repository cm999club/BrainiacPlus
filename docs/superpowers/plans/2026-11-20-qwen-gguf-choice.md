# Scelta del GGUF di Qwen — piano

> **Per chi esegue:** sottoskill richiesta: superpowers:subagent-driven-development
> (consigliata) o superpowers:executing-plans, un task alla volta. I passi
> usano le caselle (`- [ ]`).

**Obiettivo:** nella card del motore, con Qwen scelto, un menu a tendina
grande che sceglie il GGUF (Normale · Abliterated) con loghi ufficiali e
specifiche raggruppate; ogni avvio di Qwen passa la scelta a `qwenctl` come
`QWEN_MODEL`; la nota del modello dice quale GGUF è caricato.

**Architettura:** dati puri in `core/services` (`ModelMaker`, `QwenModel`),
un parametro `environment` su `ProcessRunner`, un provider che legge
`model_path` da `/props`, poi due widget delle impostazioni (il menu e la
nota) e un widget di logo nel core.

**Stack:** Flutter 3.50 / Dart 3.14, Riverpod, `material_ui` 1.11
(`MenuAnchor`, `MenuItemButton`), `lucide_icons_flutter` via `AppIcons`.

**Spec:** `docs/superpowers/specs/2026-11-20-qwen-gguf-choice-design.md`.

## Vincoli globali

- Widget da `package:material_ui/material_ui.dart`, mai
  `package:flutter/material.dart`; nei test i tooltip con `findTooltip`.
- Stringhe italiane, esattamente quelle del piano dove il piano le fissa.
- Nessuna dipendenza nuova; `pubspec.yaml` cambia solo per una riga di asset.
- Nessuna shell: la scelta arriva al processo solo come
  `QWEN_MODEL=<QwenModel.name>`, mai testo libero.
- I nomi `normale` e `abliterated` sono il contratto con `qwenctl`
  (`case "${QWEN_MODEL:-normale}"`): non si rinominano.
- Testi bianchi su pannello scuro come il resto delle impostazioni
  (`Colors.white` ≥ 0.6 di alpha, errori `SettingsText.errorColor`).
- Ogni task finisce con `dart format` dei file toccati, `flutter analyze`
  pulito, i suoi test verdi e un commit semantico in inglese con la riga
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Niente push.

## Punti da guardare in revisione

1. Un riavvio dal menu il cui `start` fallisce (DS4 tiene la GPU, file del
   GGUF mancante): Qwen resta spento, la riga di `qwenctl` si legge in rosso,
   la pillola dice «Al prossimo avvio». Test nel Task 5.
2. Un secondo tocco mentre Qwen si riavvia: il menu non si riapre e non parte
   un secondo riavvio. Test nel Task 5.
3. Un GGUF fuori elenco avviato da terminale (`QWEN_MODEL=/percorso`): il menu
   mostra il nome del file e «avviato da terminale», e sceglierne uno
   dell'elenco riavvia. Test nel Task 5.
4. Un file delle impostazioni di un'altra build con `qwenModel` sconosciuto:
   si legge `normale`. Test nel Task 2.
5. Un `QWEN_MODEL` nell'ambiente dell'app (avviata da un terminale): non deve
   decidere, l'app passa sempre il suo. Test nel Task 3.

---

### Task 1: Loghi ufficiali (`ModelMaker`, `ModelLogo`, asset)

**File:**
- Crea: `lib/core/services/model_maker.dart`
- Crea: `lib/core/widgets/model_logo.dart`
- Crea: `assets/images/model_logos/{qwen,deepseek,unsloth,huihui}.webp`
- Modifica: `pubspec.yaml` (sotto `assets:`)
- Test: `test/core/widgets/model_logo_test.dart`

**Interfacce:**
- Produce: `enum ModelMaker { qwen, deepseek, unsloth, huihui }` con
  `final String label` (`'Qwen'`, `'DeepSeek'`, `'unsloth'`, `'huihui-ai'`) e
  `final String asset` (`'assets/images/model_logos/<nome>.webp'`).
- Produce: `ModelLogo({Key? key, required ModelMaker maker, double size = 44,
  ModelMaker? badge})` — immagine con angoli a `size * 0.22`, il distintivo
  tondo in basso a destra a `size * 0.42` con un bordo di `HudTheme.panel`;
  decorativo per Orca (`excludeFromSemantics: true`), perché il nome sta nel
  testo accanto; se l'asset non si legge, una tessera con l'iniziale.

- [ ] **Passo 1: copia gli asset.** I quattro file sono in
  `/tmp/claude-1000/-home-utente-BrainiacPlus--claude-worktrees-loving-hodgkin-76b5a9/a4442d59-2a04-4a84-b3e6-8d65b58a525c/scratchpad/logos-raw/`
  (`qwen.jpeg`, `deepseek.img`, `unsloth.png`, `huihui.png`: sono tutti WebP
  200×200, scaricati il 2026-11-20 dagli avatar Hugging Face). Copiali coi
  byte originali come `qwen.webp`, `deepseek.webp`, `unsloth.webp`,
  `huihui.webp`. Se la cartella non c'è più, riscaricali:
  `curl -s https://huggingface.co/api/organizations/<Qwen|deepseek-ai|unsloth>/avatar`
  e `https://huggingface.co/api/users/huihui-ai/avatar` danno `avatarUrl`.
  Aggiungi `    - assets/images/model_logos/` in `pubspec.yaml`.

- [ ] **Passo 2: test che fallisce** (`model_logo_test.dart`):
  - `every maker points to a declared asset that decodes`: per ogni
    `ModelMaker`, dentro `tester.runAsync`, `rootBundle.load(maker.asset)` e
    `instantiateImageCodec` danno un frame 200×200.
  - `a badge draws a second image on the corner`: `ModelLogo(maker:
    ModelMaker.qwen, badge: ModelMaker.huihui, size: 52)` → due `Image`, con
    `AssetImage(ModelMaker.qwen.asset)` e `AssetImage(ModelMaker.huihui.asset)`;
    la seconda ha lato `52 * 0.42`.
  - `the logo is decorative for screen readers`: nessun nodo di semantica
    con etichetta dentro `ModelLogo`.

- [ ] **Passo 3:** `flutter test test/core/widgets/model_logo_test.dart` →
  FAIL (file mancanti).

- [ ] **Passo 4: implementa** `ModelMaker` (doc del file: per ogni voce
  l'organizzazione Hugging Face, l'URL dell'avatar, la data 2026-11-20, e la
  frase «marchi dei proprietari, usati solo per indicare il modello, non
  modificati») e `ModelLogo` (`Image.asset` con `cacheWidth` pari a
  `size * devicePixelRatio`, `errorBuilder` per la tessera).

- [ ] **Passo 5:** il test passa; `flutter analyze`.

- [ ] **Passo 6: commit** `feat(core): official model logos from the makers' Hugging Face avatars`.

### Task 2: `QwenModel` e l'impostazione `qwenModel`

**File:**
- Crea: `lib/core/services/qwen_model.dart`
- Modifica: `lib/features/settings/models/extended_settings.dart`
- Test: `test/core/services/qwen_model_test.dart`,
  `test/features/settings/metrics_setting_test.dart` (gruppo nuovo)

**Interfacce:**
- Consuma: `ModelMaker` (Task 1).
- Produce: `enum QwenModel { normale, abliterated }` con questi campi `final`
  (valori esatti, misure del 2026-11-20 nel commento):

| campo | `normale` | `abliterated` |
|---|---|---|
| `label` | `Normale` | `Abliterated` |
| `ggufFile` | `Qwen3.8-27B-UD-Q4_K_XL.gguf` | `Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf` |
| `modelName` | `Qwen3.8-27B` | `Huihui-Qwen3.8-27B-abliterated` |
| `quantization` | `UD-Q4_K_XL` | `UD-Q5_K_XL` |
| `fileSize` | `17,6 GB` | `20,7 GB` |
| `vram` | `~26,0 GB` | `~28,8 GB` |
| `context` | `64k token` | `64k token` |
| `speed` | `52–67 tok/s` | `47–59 tok/s` |
| `speedMeasured` | `ottobre–novembre` | `20 novembre` |
| `mtpDraft` | `3 token` | `3 token` |
| `refuses` | `true` | `false` |
| `refusals` | `sì, come l'originale` | `no, strati 17–52 ablati` |
| `license` | `Apache-2.0` | `Apache-2.0` |
| `provenance` | `null` | `revisione c4b90228, SHA-256 verificato` |
| `credits` | `[(qwen, 'Qwen3.8-27B · Qwen'), (unsloth, 'quantizzato da unsloth')]` | `[(qwen, 'Qwen3.8-27B'), (huihui, 'abliterato da huihui-ai'), (unsloth, 'base unsloth')]` |
| `badge` | `null` | `ModelMaker.huihui` |
| `summary` | `Qwen3.8-27B · UD-Q4_K_XL · 26,0 GB VRAM · 52–67 tok/s` | `Huihui abliterated · UD-Q5_K_XL · 28,8 GB VRAM · senza rifiuti` |

  `credits` è `List<(ModelMaker, String)>`.
  `static QwenModel parse(String? name)` (sconosciuto o null → `normale`);
  `static QwenModel? fromModelPath(String? path)` (confronta il nome del
  file dopo l'ultima `/` con `ggufFile`; null, vuoto o fuori elenco → null).
- Produce: `ExtendedAppSettings.qwenModel` (`String`, predefinito
  `'normale'`, in `copyWith`, `fromJson` con `json['qwenModel'] as String? ??
  'normale'`, `toJson` con la chiave `qwenModel`). Doc: «il [QwenModel] che
  qwenctl carica; testo, come decisionEngineDevice».

- [ ] **Passo 1: test che falliscono.**
  - `qwen_model_test.dart`: `the names are qwenctl's contract` →
    `QwenModel.values.map((m) => m.name)` è `['normale', 'abliterated']`;
    `parse` (`'abliterated'` → abliterated; `null`, `''`, `'altro'` →
    normale); `fromModelPath` (`'/home/u/ai/models/llamacpp/qwen3.8-27b-abliterated/Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf'`
    → abliterated, `'/home/u/ai/models/llamacpp/qwen3.8-27b/Qwen3.8-27B-UD-Q4_K_XL.gguf'`
    → normale, `'/x/Other-Q8_0.gguf'`, `''`, `null` → null); `only
    abliterated lacks refusals and carries a badge`.
  - `metrics_setting_test.dart`, gruppo `qwenModel`: predefinito
    `'normale'`; `fromJson(const {})` → `'normale'`; andata e ritorno di
    `'abliterated'`; `fromJson({'qwenModel': 'altro'})` resta `'altro'` e
    `QwenModel.parse` lo legge `normale`.
- [ ] **Passo 2:** i due file di test → FAIL.
- [ ] **Passo 3: implementa** l'enum (costruttore `const`, campi in ordine
  della tabella) e il campo delle impostazioni.
- [ ] **Passo 4:** test verdi, `flutter analyze`.
- [ ] **Passo 5: commit** `feat(settings): Qwen's GGUF as a saved choice with its measured specs`.

### Task 3: `QWEN_MODEL` arriva a qwenctl da ogni porta

**File:**
- Modifica: `lib/core/services/process_runner.dart`
- Modifica: `lib/core/services/local_server_control.dart`
- Modifica: `lib/features/settings/widgets/ai/local_server_controls.dart`
- Modifica: `lib/features/settings/providers/engines_live_provider.dart`
- Modifica: `lib/features/settings/widgets/ai/runtime_hero_card.dart`
  (solo il passaggio di `qwenModel` a `LocalServerControls`)
- Modifica (una riga per finto): i 27 `implements ProcessRunner` nei test —
  `test/core/services/{local_server_control,svg_to_png,ds4_control_service}_test.dart`,
  `test/core/platform/package_service_test.dart` (2),
  `test/core/platform/package_app_index_test.dart`,
  `test/features/ai_assistant/{identity_logo_controller,project_identity_panel}_test.dart`,
  `test/features/craft_apps/craft_suite_service_test.dart` (2),
  `test/features/craft_apps/craft_launcher_{panel,install,sync}_test.dart`,
  `test/features/settings/{settings_shell,settings_light_theme_contrast,system_tab,engines_live_provider,decision_engine_card,agent_tab,settings_png,ai_services_tab}_test.dart`,
  `test/features/settings/settings_screen_fakes.dart`,
  `test/features/settings/screens/pages/engine_log_page_test.dart`,
  `test/features/settings/widgets/ai/{local_server_controls,engine_log_link_row,engine_picker,runtime_hero_card}_test.dart`;
  e le tre chiusure `start:` di `test/core/services/process_runner_test.dart`.
- Test: `test/core/services/local_server_control_test.dart`,
  `test/core/services/process_runner_test.dart`,
  `test/features/settings/engines_live_provider_test.dart`,
  `test/features/settings/widgets/ai/local_server_controls_test.dart`

**Interfacce:**
- Consuma: `QwenModel`, `ExtendedAppSettings.qwenModel` (Task 2).
- Produce: `ProcessRunner.run(String executable, List<String> args,
  {Duration? timeout, Map<String, String>? environment})` — variabili
  aggiunte a quelle dell'app (`includeParentEnvironment` resta vero).
  `typedef ProcessStarter = Future<Process> Function(String executable,
  List<String> arguments, {Map<String, String>? environment});`
- Produce: `LocalServerControl.start(LocalServer server,
  {DecisionEngineDevice? device, QwenModel? qwenModel})` — per Qwen sempre
  `environment: {'QWEN_MODEL': (qwenModel ?? QwenModel.normale).name}`; Rizzo,
  `stop` e `tailLog` senza ambiente.
- Produce: `LocalServerControls(..., QwenModel? qwenModel)` passato a
  `start`.
- Produce: `EngineControl({required ds4, required servers, required probe,
  QwenModel Function() qwenModel = EngineControl.defaultQwenModel})` con
  `static QwenModel defaultQwenModel() => QwenModel.normale`; `start(llamacpp)` usa
  `qwenModel()` a ogni chiamata. `engineControlProvider` passa
  `() => QwenModel.parse(ref.read(extendedSettingsProvider).qwenModel)`.

- [ ] **Passo 1: test che falliscono.**
  - `local_server_control_test.dart` (il `_Runner` registra anche
    `environment`): `Qwen starts with QWEN_MODEL from the enum` →
    `start(qwen, qwenModel: abliterated)`: argomenti `['start']`, ambiente
    `{'QWEN_MODEL': 'abliterated'}`; `without a choice Qwen still says
    normale` → `{'QWEN_MODEL': 'normale'}`; `Rizzo and stop carry no
    environment` → `start(rizzo, device: gpu)` e `stop(qwen)` con ambiente
    `null`.
  - `process_runner_test.dart`: `SystemProcessRunner hands the variable to
    the process` → `run('/usr/bin/env', const [], environment:
    {'BRAINIAC_QWEN_TEST': 'abliterated'})` ha in `stdout` la riga
    `BRAINIAC_QWEN_TEST=abliterated` (`skip` fuori da Linux); `KillOnTimeout
    passes it to its starter` → la chiusura `start` riceve la stessa mappa.
  - `engines_live_provider_test.dart`: `Qwen starts with the GGUF saved in
    the settings` → `ProviderContainer` con `extendedSettingsProvider`
    seminato `qwenModel: 'abliterated'` e `localServerControlProvider` sul
    `_Runner`: `read(engineControlProvider).start(LocalAiBackend.llamacpp)`
    registra `{'QWEN_MODEL': 'abliterated'}`; cambiata l'impostazione in
    `'normale'`, il secondo avvio registra `normale` (letta a ogni chiamata).
  - `local_server_controls_test.dart`: `«Avvia Qwen» carries the chosen
    GGUF` → `LocalServerControls(server: qwen, qwenModel: abliterated, …)`,
    tocco su «Avvia Qwen» → ambiente `abliterated`.
- [ ] **Passo 2:** `flutter analyze` mostra i finti da aggiornare; i test
  nuovi → FAIL.
- [ ] **Passo 3: implementa** il parametro in interfaccia, `SystemProcessRunner`
  (`Process.run(…, environment: environment)`), `KillOnTimeoutProcessRunner`
  e il suo `_startProcess` (`Process.start(…, environment: environment)`);
  aggiungi `Map<String, String>? environment,` dopo `Duration? timeout,` in
  ogni finto e `{environment}` nelle tre chiusure. Poi `LocalServerControl`,
  `LocalServerControls`, `EngineControl`, `engineControlProvider`, e in
  `RuntimeHeroCard` `qwenModel: QwenModel.parse(settings.qwenModel)`.
- [ ] **Passo 4:** `flutter analyze` pulito; i quattro file di test verdi,
  più `flutter test test/features/settings test/core/services
  test/core/platform test/features/craft_apps test/features/ai_assistant/identity_logo_controller_test.dart test/features/ai_assistant/project_identity_panel_test.dart`.
- [ ] **Passo 5: commit** `feat(settings): every Qwen start passes the chosen GGUF to qwenctl`.

### Task 4: il GGUF caricato da `/props`

**File:**
- Modifica: `lib/core/services/engine_live.dart` (`QwenProps`)
- Modifica: `lib/features/settings/providers/engines_live_provider.dart`
- Test: `test/core/services/engine_live_test.dart`,
  `test/features/settings/engines_live_provider_test.dart`

**Interfacce:**
- Produce: `QwenProps.modelPath` (`String?`, da `model_path` in cima alla
  risposta, stringa non vuota); `parse` dà null solo se tutti i campi, questo
  compreso, sono null.
- Produce: `final qwenLoadedModelProvider = FutureProvider.autoDispose<String?>`
  — guarda `backendLiveStatusProvider.select((s) => s.valueOrNull)`; se non è
  `BackendLiveStatus.online` dà null senza chiamare `:8081`; altrimenti
  `(await ref.watch(engineProbeProvider).readQwenProps())?.modelPath`. Doc:
  vale per Qwen solo mentre è il motore in uso (è lì che lo si guarda).

- [ ] **Passo 1: test che falliscono.**
  - `engine_live_test.dart`, gruppo `QwenProps`: `model_path alone is props`
    → `parse({'model_path': '/m/Qwen3.8-27B-UD-Q4_K_XL.gguf'})` non null, con
    quel `modelPath` e gli altri campi null; `model_path next to the
    defaults` → entrambi letti; `an empty model_path is none` →
    `parse({'model_path': ''})` è null. I test esistenti restano verdi
    (`{'something': 1}` e `{'default_generation_settings': 5}` → null).
  - `engines_live_provider_test.dart`: `the loaded GGUF is read only while
    Qwen answers` → con `backendLiveStatusProvider` online e un `EngineProbe(getJson:)`
    che risponde a `/props` con `{'model_path': '/x/Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf'}`
    il provider dà quel percorso; offline dà null e `getJson` non è stato
    chiamato.
- [ ] **Passo 2:** → FAIL.
- [ ] **Passo 3: implementa** (in `parse`, leggi `model_path` prima del
  ritorno anticipato su `default_generation_settings` non mappa).
- [ ] **Passo 4:** verdi; `flutter test test/features/settings/model_params_section_test.dart`
  (usa `QwenProps`) resta verde.
- [ ] **Passo 5: commit** `feat(settings): read the GGUF Qwen has loaded from /props`.

### Task 5: il menu a tendina nella card del motore

**File:**
- Crea: `lib/features/settings/widgets/ai/qwen_model_dropdown.dart`
- Modifica: `lib/core/theme/app_icons.dart` (icone nuove)
- Modifica: `lib/features/settings/widgets/ai/runtime_hero_card.dart`
- Test: `test/features/settings/widgets/ai/qwen_model_dropdown_test.dart`,
  `test/features/settings/widgets/ai/runtime_hero_card_test.dart`

**Interfacce:**
- Consuma: `ModelLogo`/`ModelMaker` (Task 1), `QwenModel` e
  `qwenModel` (Task 2), `LocalServerControl.start/stop` (Task 3),
  `qwenLoadedModelProvider` (Task 4), `inferenceActivityProvider`
  (`.value.busy`), `extendedSettingsProvider.notifier.setSettings`.
- Produce: `QwenModelDropdown({Key? key, required bool isOnline, required
  VoidCallback onChanged})`; chiavi `ValueKey('qwen-model.trigger')`,
  `ValueKey('qwen-model.item.<name>')`, `ValueKey('qwen-model.state')`.
- Produce in `AppIcons`: `quantization = LucideIcons.binary`,
  `draftTokens = LucideIcons.fastForward`, `shieldOff = LucideIcons.shieldOff`,
  `license = LucideIcons.scale`, `provenance = LucideIcons.fingerprint`.
  Righe: File `AppIcons.disk`, VRAM `AppIcons.gpu`, Contesto
  `AppIcons.contextWindow`, Quantizzazione `AppIcons.quantization`, Velocità
  `AppIcons.zap`, Bozza MTP `AppIcons.draftTokens`, Rifiuti
  `AppIcons.shieldCheck`/`AppIcons.shieldOff`, Licenza `AppIcons.license`,
  Provenienza `AppIcons.provenance`.

Comportamento (testi esatti):
- Chiuso: `ModelLogo` 44 (con `badge` della voce), titolo e `summary` della
  voce mostrata; pillola `Caricato` (acceso, voce caricata), `Al prossimo
  avvio` (spento: la voce mostrata è quella salvata), `Riavvio…` (durante il
  riavvio). Acceso con un GGUF fuori elenco: titolo = nome del file, riga
  `avviato da terminale`, icona `AppIcons.brain` al posto del logo.
- Aperto (`MenuAnchor`, largo quanto il trigger, pannello `HudTheme.panel`
  a 0.97 e bordo bianco a 0.10 in entrambi i temi): una `MenuItemButton` per
  voce con logo 52, titolo, riga dei `credits` (logo 16 + testo), poi i
  gruppi `Memoria` (File, VRAM, Contesto, Quantizzazione), `Prestazioni`
  (Velocità con `speedMeasured` sotto, Bozza MTP), `Comportamento` (Rifiuti,
  Licenza, Provenienza se c'è) — tre colonne da 560 px in su, una sotto
  l'altra sotto. Voce caricata: pillola `Caricato` e ✓; da acceso, sotto
  l'altra: `Sceglierlo riavvia Qwen con questo GGUF`.
- Scegliere: da spento salva e basta; acceso con la stessa voce, niente;
  acceso con un'altra (o fuori elenco): se `inferenceActivityProvider` è
  occupato, `AlertDialog` titolo `Riavviare Qwen?`, testo `Qwen sta
  rispondendo: riavviarlo interrompe la risposta.`, azioni `Annulla` /
  `Riavvia` — `Annulla` non salva e non riavvia; poi salva, `stop`, e solo se
  riuscito `start(qwen, qwenModel: voce)`; l'esito sotto il menu in un
  `SelectableText` (grigio, o `SettingsText.errorColor` se fallisce);
  `ref.invalidate(qwenLoadedModelProvider)` e `onChanged()`. Durante il
  riavvio il trigger non apre il menu.
- `RuntimeHeroCard`, Qwen scelto e `qwenctl` presente: etichetta `Modello`,
  il menu, 12 px, poi `LocalServerControls`.

- [ ] **Passo 1: test che falliscono** (`qwen_model_dropdown_test.dart`;
  harness: `extendedSettingsProvider` seminato, `qwenLoadedModelProvider`
  sovrascritto, `LocalServerControl` su un `_Runner` che registra argomenti e
  ambiente con esito programmabile, `inferenceActivityProvider` con
  `InferenceActivity()` e, dove serve, `begin(url: 'http://127.0.0.1:8081/v1',
  model: 'qwen3.8-27b')`):
  1. `closed: the loaded GGUF, its logo, its line and «Caricato»`.
  2. `open: both GGUFs with logos, the three groups and every spec` — testi
     `Memoria`/`Prestazioni`/`Comportamento` due volte, `17,6 GB`, `20,7 GB`,
     `~26,0 GB`, `~28,8 GB`, `52–67 tok/s`, `47–59 tok/s`, `no, strati 17–52
     ablati`, `revisione c4b90228, SHA-256 verificato`, immagini
     `AssetImage` di qwen, huihui e unsloth.
  3. `off: picking saves the choice and runs nothing` → `qwenModel ==
     'abliterated'`, nessuna chiamata, pillola `Al prossimo avvio`.
  4. `on with the other GGUF: picking restarts Qwen with it` → chiamate
     `['stop']` senza ambiente poi `['start']` con `{'QWEN_MODEL':
     'abliterated'}`, `onChanged` chiamato.
  5. `on with the same GGUF: picking does nothing`.
  6. `while the model answers it asks first; Annulla changes nothing`, e
     `Riavvia` riavvia.
  7. `a failed start leaves Qwen off and says why in red` — `start` esce 1
     con `qwen: ds4 occupa la GPU. Prima: ~/ai/scripts/ds4ctl stop`.
  8. `while restarting a second tap opens nothing` — `stop` in sospeso, tocco
     sul trigger → nessuna voce nell'albero, una sola chiamata.
  9. `a GGUF out of the list reads «avviato da terminale»`.
  10. `from the keyboard: Tab reaches it, Enter opens, arrows and Enter pick`.
  - In `runtime_hero_card_test.dart`: `Qwen in use: the GGUF menu sits above
    «Avvia Qwen», and the button starts the saved GGUF` (ambiente
    `abliterated` col seme `qwenModel: 'abliterated'`), e `without qwenctl
    there is no menu`.
- [ ] **Passo 2:** → FAIL.
- [ ] **Passo 3: implementa** le icone, il widget (la scheda di una voce in
  una classe privata sua) e l'inserimento nella card.
- [ ] **Passo 4:** verdi; `flutter test test/features/settings` verde.
- [ ] **Passo 5: commit** `feat(settings): choose Qwen's GGUF from a rich menu in the engine card`.

### Task 6: la nota del modello dice cosa è caricato, col logo

**File:**
- Modifica: `lib/features/settings/widgets/ai/pinned_model_note.dart`
- Test: crea `test/features/settings/widgets/ai/pinned_model_note_test.dart`;
  il test `qwen active: the qwenctl model is named` di
  `test/features/settings/ai_services_tab_test.dart` resta verde

**Interfacce:**
- Consuma: `ModelLogo`, `QwenModel`, `qwenLoadedModelProvider`,
  `backendLiveStatusProvider`, `ExtendedAppSettings.qwenModel`.
- Produce: `PinnedModelNote` diventa `ConsumerWidget` (stesso costruttore,
  stesso `pins`). Il logo (32) prende il posto di `AppIcons.brain`: Qwen (con
  `badge` huihui se è caricato abliterated) o DeepSeek per DS4.

Testi esatti per Qwen (la frase finale è sempre `Lo avvia
~/ai/scripts/qwenctl; si cambia dal menu nella card del motore.`):
- caricato in elenco: `Caricato: <ggufFile> (<label minuscolo><', senza
  rifiuti' se !refuses>).` — es. `Caricato:
  Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf (abliterated, senza
  rifiuti).`
- fuori elenco: `Caricato: <file>, avviato da terminale.`
- spento o senza risposta: `Spento. Al prossimo avvio: <label> (<modelName>,
  <quantization>).`
Il testo di DS4 non cambia.

- [ ] **Passo 1: test che falliscono** (`pinned_model_note_test.dart`):
  `abliterated loaded: its file, «senza rifiuti» and the huihui badge`;
  `normale loaded: its file`; `out of the list: the file and «avviato da
  terminale»`; `off: what the next start loads`; `DS4: the DeepSeek logo and
  the same words as before`.
- [ ] **Passo 2:** → FAIL.
- [ ] **Passo 3: implementa.**
- [ ] **Passo 4:** verdi, e `flutter test test/features/settings/ai_services_tab_test.dart`.
- [ ] **Passo 5: commit** `feat(settings): the model note names the loaded GGUF, with the maker's logo`.

### Task 7: temi, tastiera, CLAUDE.md, gate

**File:**
- Modifica: `test/features/settings/settings_light_theme_contrast_test.dart`
- Modifica: `.claude/CLAUDE.md` (riga di `llamacpp` in «Fatti non deducibili»)

- [ ] **Passo 1: test** `the Qwen model menu reads on its card and on its
  panel — $theme theme`: `QwenModelDropdown` su una `SettingsCard` (con
  `qwenctl` presente e Qwen acceso), menu aperto; con `_shoot` e
  `_expectReads` il titolo, una riga di specifiche e un titolo di gruppo
  stanno ≥ 4,5:1 sul colore accanto, in entrambi i temi.
- [ ] **Passo 2:** se fallisce, correggi i colori del widget, non il test.
- [ ] **Passo 3: CLAUDE.md**, nella voce `llamacpp`: «il GGUF lo sceglie il
  menu del Motore (`QwenModel`: `normale` unsloth UD-Q4_K_XL, `abliterated`
  Huihui UD-Q5_K_XL senza rifiuti) e arriva a qwenctl come `QWEN_MODEL`;
  `/props` → `model_path` dice quale è caricato».
- [ ] **Passo 4: i tre gate**:
  `dart format lib test && flutter analyze && flutter test` — format senza
  modifiche, analyze `No issues found!`, tutti i test verdi.
- [ ] **Passo 5: commit** `docs(claude): Qwen's GGUF choice and how the app passes it` (più i test).
