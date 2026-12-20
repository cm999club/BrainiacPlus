# Scelta del modello di DS4 — piano

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** nella card del motore DS4 un menu dei modelli come quello del GGUF di Qwen: si sceglie fra i modelli su disco, gli altri del catalogo di DwarfStar si vedono in grigio con il comando per scaricarli; l'app avvia DS4 col modello scelto e mostra quello caricato.

**Architecture:** un catalogo in Dart puro (`Ds4Model`) riconosce i file GGUF di DwarfStar; l'impostazione `ds4Model` (il file) arriva a `ds4ctl` come `DS4_MODEL` e, come id del server, a ogni `LocalAiPresets.resolve`; due provider leggono i GGUF su disco e il modello caricato (`/v1/models`). La veste del menu di Qwen diventa un menu comune che usano tutti e due.

**Tech Stack:** Flutter 3.50 / Dart 3.14, `package:material_ui`, Riverpod 2.6, `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-11-20-ds4-model-choice-design.md`

## Global Constraints

- Widget Material da `package:material_ui/material_ui.dart`; testi in italiano.
- `~/ai/scripts/ds4-server.sh` accetta già `DS4_MODEL` (relativo alla cartella di DS4) e `DS4_DIR`; l'app passa `DS4_MODEL=gguf/<file>` solo con un file scelto; vuoto = `ds4flash.gguf`, come prima.
- La cartella di DS4 è `$HOME/ai/ds4` (quella di `ds4ctl`); i GGUF stanno in `gguf/`.
- Il catalogo copia i numeri da `docs/MODELS.md` e `download_model.sh` di upstream (`b3f5018`, 2026-11-20), con la data.
- Loghi da `ModelMaker` (DeepSeek, Z.ai, Qwen); un file sconosciuto prende il logo da `modelBrandOf(nome del file)`.
- Mai avviare DS4 senza `--ssd-streaming` (lo mette lo script); la GPU regge un motore grande per volta.
- Ramo `feat/ds4-model-choice` da `main` `14739a2c`; niente push senza ok.

## Review Focus

1. Il file DeepSeek V4 Flash già su disco ha il nome della release precedente (`…-chat-v2-imatrix.gguf`, senza `-0731`): va riconosciuto come V4 Flash Q2, non come file sconosciuto. Test in Task 1.
2. Un GGUF su disco che non gira su ROCm (Qwen3.8 Flash Next) si vede ma non si sceglie, e dice perché. Test in Task 5.
3. DS4 avviato da terminale con un altro modello: menu e nota dicono quello caricato (da `/v1/models`), non quello salvato. Test in Task 3 e Task 6.
4. Cambiare modello a DS4 acceso con lavoro in corso chiede prima; un avvio fallito lascia la scelta salvata e lo dice. Test in Task 5.
5. Senza `ds4ctl` il menu non c'è, la nota non lo promette. Test in Task 5 e Task 6.

---

### Task 1: il catalogo di DwarfStar

**Files:**
- Create: `lib/core/services/ds4_model.dart`
- Test: `test/core/services/ds4_model_test.dart`

**Interfaces:**
- Produces:
  - `enum Ds4Rocm { yes, textStreaming, no, unknown }`
  - `class Ds4Model` (const): `target` (`ds4f-q2`), `serverId` (`deepseek-v4-flash`), `label`, `quantization`, `files` (`List<String>`, il nome attuale per primo), `diskSize`, `memory`, `rocm` (`Ds4Rocm`), `maker` (`ModelMaker`), `summary`; `String get command` → `./download_model.sh <target>`.
  - `static const List<Ds4Model> catalog`; `static Ds4Model? fromFile(String? fileName)` (basename, maiuscole ignorate); `static Ds4Model? fromServerId(String? id)`; `static const Ds4Model flashQ2` (il default, `ds4flash.gguf` di oggi).

- [ ] **Passo 1: test** — sei voci: V4 Flash Q2 (`ds4f-q2`, `deepseek-v4-flash`, 81 GiB, ROCm sì, file `DeepSeek-V4-Flash-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-imatrix-0731.gguf` e quello senza `-0731`), V4.1 Flash Q2 (`ds41f-q2`, `deepseek-v4.1-flash`, 341 GiB, ROCm solo testo con SSD streaming), V4 PRO Q2 (`pro-q2-imatrix`, `deepseek-v4-pro`, 430 GB, ROCm non indicato), GLM 5.3 Flash Q2 (`glm53-q2`, `glm-5.3-flash`, 90 GiB, ROCm sì, Z.ai), GLM 5.2 Q2 (`glm-antirez-q2`, `glm-5.2`, 262 GB, ROCm sì, Z.ai), Qwen3.8 Flash Next Q2 (`qwen38-q2`, `qwen3.8-flash-next`, 137 GiB, ROCm no, Qwen). `fromFile` del file locale senza `-0731` → V4 Flash Q2 (Review Focus 1); di un percorso `gguf/GLM-5.3-Flash-Q2.gguf` → GLM 5.3 Flash; di `foo.gguf` → null; `fromServerId('glm-5.2')` → GLM 5.2; `command` di GLM 5.3 Flash → `./download_model.sh glm53-q2`.
- [ ] **Passo 2: rosso** — `flutter test test/core/services/ds4_model_test.dart` → FAIL (file mancante).
- [ ] **Passo 3: implementa**, coi numeri e la data nel doc della classe.
- [ ] **Passo 4: verde** → PASS.
- [ ] **Passo 5: commit** `feat(ds4): the DwarfStar models the engine can load`.

### Task 2: la scelta arriva a ds4ctl e alle richieste

**Files:**
- Modify: `lib/features/settings/models/extended_settings.dart` (`ds4Model`, default `''`; getter `ds4ModelId` → `Ds4Model.fromFile(ds4Model)?.serverId ?? LocalAiPresets.ds4Model`; `aiTarget` lo passa)
- Modify: `lib/core/services/local_ai_presets.dart` (`resolve`, `resolveForAgent`, `describe`: parametro `String? ds4ModelId`, default `ds4Model`, usato per DS4 principale e di riserva)
- Modify: tutte le chiamate a `LocalAiPresets.resolve/resolveForAgent/describe` in `lib/` (passano `ds4ModelId: settings.ds4ModelId`)
- Modify: `lib/core/services/ds4_control_service.dart` (`start({String? model})`: `DS4_MODEL=gguf/<model>` nell'ambiente se non vuoto; `_exec(..., environment:)`)
- Modify: `lib/features/settings/providers/engines_live_provider.dart` (`EngineControl.ds4Model`, funzione letta a ogni avvio come `qwenModel`)
- Modify: `runtime_hero_card.dart` e `onboarding/widgets/brain_step.dart` (avviano col modello scelto)
- Test: `test/core/services/ds4_control_service_test.dart`, `test/core/services/local_ai_presets_test.dart`, `test/features/settings/extended_settings_test.dart` (o dove stanno i test di `ExtendedAppSettings`), `test/features/settings/engines_live_provider_test.dart`, più una guardia nuova `test/core/services/ds4_model_id_guard_test.dart`

- [ ] **Passo 1: test** — `start(model: 'GLM-5.3-Flash-Q2.gguf')` chiama `ds4ctl start` con `DS4_MODEL=gguf/GLM-5.3-Flash-Q2.gguf`; `start()` senza modello non mette `DS4_MODEL`; `resolve(presetId: 'ds4', ds4ModelId: 'glm-5.3-flash').model == 'glm-5.3-flash'` e lo stesso come riserva; senza parametro resta `deepseek-v4-flash`; `ExtendedAppSettings(ds4Model: 'GLM-5.3-Flash-Q2.gguf')` sopravvive a `toJson`/`fromJson` e il suo `aiTarget.model` (preset ds4) è `glm-5.3-flash`; `EngineControl.start(ds4)` passa il modello letto in quel momento; la guardia: ogni chiamata a `LocalAiPresets.resolve(`, `resolveForAgent(` e `describe(` in `lib/` (fuori da `local_ai_presets.dart`) contiene `ds4ModelId:`.
- [ ] **Passo 2: rosso** → FAIL sui nuovi.
- [ ] **Passo 3: implementa.**
- [ ] **Passo 4: verde** → PASS; poi tutta `flutter test test/features/settings test/core` → verde.
- [ ] **Passo 5: commit** `feat(ds4): the chosen model reaches ds4ctl and every request`.

### Task 3: i modelli su disco e quello caricato

**Files:**
- Modify: `lib/core/services/ds4_control_service.dart` (`Future<({String id, String? name})?> loadedModel()` da `/v1/models`, sonda iniettabile come `probeModels`; `String get modelsDir` = `$home/ai/ds4/gguf`)
- Create: `lib/features/settings/providers/ds4_models_provider.dart` (`ds4DiskModelsProvider`: i `*.gguf` di `modelsDir` con nome e byte, lettore iniettabile; `ds4LoadedModelProvider`: il modello caricato mentre DS4 risponde, null altrimenti)
- Test: `test/features/settings/ds4_models_provider_test.dart`, `ds4_control_service_test.dart`

- [ ] **Passo 1: test** — un elenco finto con il file V4 Flash e `foo.gguf` → due voci, con i byte; nessuna cartella → elenco vuoto, nessun errore; `/v1/models` con `{"id":"glm-5.3-flash","name":"GLM 5.3 Flash"}` → id e nome; server spento → null (Review Focus 3).
- [ ] **Passo 2: rosso** → FAIL.
- [ ] **Passo 3: implementa.**
- [ ] **Passo 4: verde** → PASS.
- [ ] **Passo 5: commit** `feat(ds4): read the models on disk and the one DS4 holds`.

### Task 4: la veste del menu diventa comune

**Files:**
- Create: `lib/features/settings/widgets/ai/engine_model_menu.dart` (le parti di sola vista del menu di Qwen: grilletto, scheda del modello con logo, crediti, gruppi di specifiche, pillola; un modello di dati `EngineModelEntry` con titolo, riga, logo e distintivo, crediti, gruppi, `enabled`, `disabledReason`, stato caricato/prossimo avvio)
- Modify: `lib/features/settings/widgets/ai/qwen_model_dropdown.dart` (usa il menu comune; logica di scelta e riavvio invariata)
- Test: `test/features/settings/widgets/ai/qwen_model_dropdown_test.dart` (invariato: deve restare verde), `settings_light_theme_contrast_test.dart`

- [ ] **Passo 1: prima dello spostamento** — `flutter test test/features/settings/widgets/ai/qwen_model_dropdown_test.dart test/features/settings/settings_light_theme_contrast_test.dart` → verde (la base).
- [ ] **Passo 2: sposta** la vista in `engine_model_menu.dart`; il menu di Qwen costruisce le sue `EngineModelEntry` da `QwenModel`.
- [ ] **Passo 3: verde** — stessi test, senza toccarli → PASS; analyze pulito.
- [ ] **Passo 4: commit** `refactor(settings): the engine model menu's look, shared`.

### Task 5: il menu dei modelli di DS4

**Files:**
- Create: `lib/features/settings/widgets/ai/ds4_model_dropdown.dart`
- Modify: `lib/features/settings/widgets/ai/runtime_hero_card.dart` (sotto «Modello», con DS4 controllabile; il riavvio passa dal ciclo di vita della card: «Riavvio…»)
- Test: `test/features/settings/widgets/ai/ds4_model_dropdown_test.dart`, `runtime_hero_card_test.dart`

**Interfaces:**
- Consumes: `Ds4Model` (Task 1), `ds4Model` e `DS4_MODEL` (Task 2), `ds4DiskModelsProvider`, `ds4LoadedModelProvider` (Task 3), `EngineModelEntry` e il menu comune (Task 4).
- Produces: `Ds4ModelDropdown({required bool isOnline, required Future<bool> Function(String file) onRestart})`.

- [ ] **Passo 1: test** — chiuso: logo e nome del modello scelto (V4 Flash di default); aperto: una voce per file su disco (logo, specifiche, ✓ su quello caricato), poi le voci del catalogo assenti, in grigio, con dimensione, memoria, ROCm e `./download_model.sh <target>`; Qwen3.8 Flash Next su disco → non si sceglie, «non gira su ROCm» (Review Focus 2); un file sconosciuto → si sceglie, col nome del file; scegliere a DS4 spento salva `ds4Model`; a DS4 acceso con un altro modello chiama `onRestart`; con lavoro in corso chiede prima (Annulla non tocca niente); un riavvio fallito lascia la scelta salvata e il messaggio (Review Focus 4); senza `ds4ctl` la card non mostra il menu (Review Focus 5); Orca legge «Modello di DS4: …».
- [ ] **Passo 2: rosso** → FAIL.
- [ ] **Passo 3: implementa.**
- [ ] **Passo 4: verde** → PASS.
- [ ] **Passo 5: commit** `feat(ds4): choose DS4's model from a menu in the engine card`.

### Task 6: testi e loghi di DS4

**Files:**
- Modify: `lib/features/settings/widgets/ai/pinned_model_note.dart` (DS4: «Caricato: <nome>» da `/v1/models`, il logo del suo autore; spento: «Al prossimo avvio: <scelto>»; il rimando al menu solo se `ds4ctl` c'è)
- Modify: `lib/core/services/engine_profiles.dart` (DS4: DwarfStar e i suoi modelli, non solo DeepSeek V4 Flash)
- Modify: `lib/features/settings/widgets/ai/engine_picker.dart` (tessera DS4: riga «Modello» = id scelto; il logo della testata dal modello scelto)
- Test: `pinned_model_note_test.dart`, `engine_profiles_test.dart`, `engine_picker_test.dart`

- [ ] **Passo 1: test** — nota con GLM 5.3 Flash caricato → testo col suo nome e logo Z.ai; DS4 avviato da terminale con un modello diverso da quello salvato → la nota dice quello caricato (Review Focus 3); senza `ds4ctl` nessun rimando al menu (Review Focus 5); la tessera DS4 con `ds4Model` GLM → riga `glm-5.3-flash` e logo Z.ai; il testo di DS4 nomina DeepSeek, GLM e Qwen.
- [ ] **Passo 2: rosso** → FAIL.
- [ ] **Passo 3: implementa.**
- [ ] **Passo 4: verde** → PASS.
- [ ] **Passo 5: commit** `feat(ds4): DS4's texts and logos follow the model it runs`.

### Task 7: documenti e gate

**Files:**
- Modify: `.claude/CLAUDE.md` (la riga del preset `ds4`: modello scelto dal menu, `DS4_MODEL`, `/v1/models`)
- Modify: la spec (Stato: costruito)

- [ ] **Passo 1: PNG di revisione** coi font veri (test usa e getta, non nel repo): menu di DS4 aperto e chiuso, nota, tessera; tema scuro e chiaro.
- [ ] **Passo 2: i tre gate** — `dart format lib test && flutter analyze && flutter test` → verdi.
- [ ] **Passo 3: commit** `docs(claude): DS4's model comes from the engine card's menu`.
