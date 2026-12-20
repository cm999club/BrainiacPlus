# Loghi ufficiali dei modelli in tutta l'app — piano

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** ogni punto dove BrainiacPlus nomina un modello mostra il logo ufficiale del suo autore, da una regola sola nome → autore.

**Architecture:** il registro `ModelMaker` guadagna nove loghi; una funzione pura `modelBrandOf` ricava autore e distintivo dal nome, `engineBrand` dà il modello che un motore fa girare. Due widget di comodo (`ModelMark` per un nome, `EngineMark` per un motore) disegnano `ModelLogo` o lasciano il punto com'era; ogni schermata li mette accanto al nome che mostra già.

**Tech Stack:** Flutter 3.50 / Dart 3.14, `package:material_ui`, Riverpod 2.6, `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-11-20-model-logos-everywhere-design.md`

## Global Constraints

- Widget Material da `package:material_ui/material_ui.dart`, mai da `package:flutter/material.dart`.
- Testi dell'interfaccia in italiano; nessun testo esistente cambia (il logo si aggiunge, non sostituisce parole).
- Il logo è decorativo: `ModelLogo` esclude già la semantica; nessuna etichetta letta da Orca cambia, nessun nuovo fermo del Tab.
- Grandezze (px): 40 card del motore; 24 tessere e titoli di scheda; 20 righe di elenco e tappe; 16 voci di menu, campi, chip; 14 dentro righe di testo; 12 riga sotto la risposta. Distintivo solo da 24 in su.
- Nomi del cloud (`claude`, `gemini`, `gpt-4o`, `gpt-5`, `sonnet`, `opus`) senza logo; Anthropic solo sui chip dei prezzi dei Costi, dal preset.
- Un nome senza autore noto lascia il punto com'è oggi (il cervello dove c'era).
- Nessuna dipendenza nuova; nessun file locked; niente `print`/`debugPrint`.
- Ramo `feat/model-logos-everywhere` (sopra `bd79968b`, VRAM, sopra il GGUF); niente push.

## Review Focus

1. Un id lungo (`hf.co/unsloth/Qwen3-30B-A3B-Instruct-2507-GGUF:UD-Q4_K_XL`) in una riga di una sola linea: logo più testo non devono traboccare (`RenderFlex overflowed`); il testo si tronca come prima. Test in Task 4 (tessera Ollama) e Task 5 (tappa della riserva).
2. Testo grande (scala 2.0): il logo resta della sua grandezza e la riga non trabocca. Test in Task 4 (tessere).
3. Orca: le etichette semantiche dei punti toccati restano identiche. Test in Task 3 (`ModelMark` non aggiunge etichette) e Task 7 (riga sotto la risposta: il suggerimento dice ancora «Modello: …»).
4. Il distintivo segue il GGUF: scegliere abliterated aggiorna tessera e card senza riavviare la pagina. Test in Task 3 (`EngineMark`).
5. Nessuna sonda nuova: un `EngineMark` sotto i 24 px non legge lo stato di Qwen (niente timer pendenti nei test della chat). Test in Task 3.

---

### Task 1: nove loghi nel registro

**Files:**
- Modify: `lib/core/services/model_maker.dart`
- Create: `assets/images/model_logos/{meta,mistral,google,zai,openai,microsoft,ibm,nvidia,anthropic}.webp`
- Test: `test/core/widgets/model_logo_test.dart` (esistente)

**Interfaces:**
- Produces: `ModelMaker.meta`, `.mistral`, `.google`, `.zai`, `.openai`, `.microsoft`, `.ibm`, `.nvidia`, `.anthropic`, con `label` (Meta, Mistral AI, Google, Z.ai, OpenAI, Microsoft, IBM, NVIDIA, Anthropic) e `asset`.

- [ ] **Passo 1: le voci nuove nell'enum**, con fonte (`https://huggingface.co/api/organizations/<org>/avatar` → `avatarUrl`) e data 2026-11-20 nel doc, come le quattro di oggi; le organizzazioni sono nella tabella della spec.
- [ ] **Passo 2: il test che c'è fallisce** — `flutter test test/core/widgets/model_logo_test.dart` → FAIL su `every maker points to a declared asset that decodes` (asset mancanti).
- [ ] **Passo 3: copia i nove WebP** dalla cartella di lavoro (`scratchpad/hf_avatars_new/<org>.img`) con i nomi della spec, byte per byte.
- [ ] **Passo 4: verde** — stesso comando → PASS (ogni logo 200×200).
- [ ] **Passo 5: commit** `feat(models): nine more official maker logos`.

### Task 2: la regola nome → autore

**Files:**
- Create: `lib/core/services/model_brand.dart`
- Test: `test/core/services/model_brand_test.dart`

**Interfaces:**
- Consumes: `ModelMaker` (Task 1), `LocalAiBackend` e `LocalAiPresets.ds4Model` (`local_ai_presets.dart`), `QwenModel.badge`.
- Produces:
  - `class ModelBrand { const ModelBrand(this.maker, {this.remaker}); final ModelMaker maker; final ModelMaker? remaker; }` con `==`/`hashCode`.
  - `ModelBrand? modelBrandOf(String? name)`.
  - `ModelBrand? engineBrand(LocalAiBackend engine, {String? model, QwenModel? qwenGguf})`: ds4 → DeepSeek; llamacpp → Qwen con `remaker: qwenGguf?.badge`; ollama e custom → `modelBrandOf(model)`.

- [ ] **Passo 1: test** — `modelBrandOf` su tutta la tabella di esempi della spec (ogni riga un `expect`), più: maiuscole/minuscole, `:latest`, `registry.ollama.ai/library/llama3.1:8b` → Meta, `meta-llama/Llama-3.1-8B-Instruct` → Meta senza distintivo, `unsloth/gemma-3-12b-it-GGUF` → Google + unsloth, `huihui_ai/deepseek-r1-abliterated` → DeepSeek + huihui-ai, `qwen` dentro una parola più lunga (`aqwenb`) → null. `engineBrand`: ds4 → DeepSeek; llamacpp con `QwenModel.abliterated` → Qwen + huihui-ai; con `normale` → Qwen senza; ollama `gemma3` → Google; custom `''` → null.
- [ ] **Passo 2: rosso** — `flutter test test/core/services/model_brand_test.dart` → FAIL (file mancante).
- [ ] **Passo 3: implementa** come la spec: pulizia (minuscole, via `:tag` e `.gguf`, segmenti su `/`), parole = sequenze di lettere, famiglie in ordine di precedenza (una tabella `const` di coppie parole → autore), `gpt` vale solo seguito da `oss`, distintivo da `huihui*`/`unsloth` se diverso dall'autore.
- [ ] **Passo 4: verde** — stesso comando → PASS.
- [ ] **Passo 5: commit** `feat(models): one rule from a model's name to its maker`.

### Task 3: `ModelMark` ed `EngineMark`

**Files:**
- Modify: `lib/core/widgets/model_logo.dart` (aggiunge `ModelMark`)
- Create: `lib/features/settings/widgets/ai/engine_mark.dart`
- Create: `test/support/find_model_logo.dart`
- Test: `test/core/widgets/model_mark_test.dart`, `test/features/settings/widgets/ai/engine_mark_test.dart`

**Interfaces:**
- Consumes: `modelBrandOf`, `engineBrand` (Task 2); `qwenVramModelProvider` (`engines_live_provider.dart`: il GGUF caricato o, a Qwen spento, quello scelto).
- Produces:
  - `ModelMark({Key? key, required String? model, double size = 16, Widget? fallback})`: `ModelLogo(maker, size, badge: size >= 24 ? remaker : null)`, oppure `fallback ?? SizedBox.shrink()`.
  - `ModelMark.brand({required ModelBrand? brand, ...})` per chi ha già il marchio.
  - `EngineMark({Key? key, required LocalAiBackend engine, String? model, double size = 16, Widget? fallback})` (`ConsumerWidget`): legge `qwenVramModelProvider` **solo** per llamacpp a 24 px o più.
  - `Finder findModelLogo(ModelMaker maker, {ModelMaker? badge})` nei test.

- [ ] **Passo 1: test** — `ModelMark`: `qwen3:32b` → un `ModelLogo` Qwen da 16; `size: 12` → 12; `tinyllama` con `fallback: Icon(AppIcons.brain)` → l'icona, nessun logo; senza fallback → nessun widget visibile; `hf.co/unsloth/Qwen3-32B-GGUF` a 24 → distintivo unsloth, a 20 → nessun distintivo; nessuna etichetta semantica nuova (`find.bySemanticsLabel(RegExp(r'\S'))` vuoto). `EngineMark`: ds4 → DeepSeek; ollama + `gemma3` → Google; custom + nome ignoto → fallback; llamacpp a 24 con `qwenModel: 'abliterated'` nelle impostazioni → Qwen + huihui-ai, e cambiando l'impostazione in `normale` il distintivo sparisce (Review Focus 4); llamacpp a 16 con `qwenVramModelProvider` sovrascritto da un provider che lancia se letto → nessun errore (Review Focus 5).
- [ ] **Passo 2: rosso** — `flutter test test/core/widgets/model_mark_test.dart test/features/settings/widgets/ai/engine_mark_test.dart` → FAIL.
- [ ] **Passo 3: implementa** le due classi e l'helper.
- [ ] **Passo 4: verde** — stesso comando → PASS.
- [ ] **Passo 5: commit** `feat(models): ModelMark and EngineMark draw a model's logo by name`.

### Task 4: tessere dei motori e card del motore

**Files:**
- Modify: `lib/features/settings/widgets/ai/engine_picker.dart` (`_header`: `EngineMark` 24 fra il pallino e il nome; per Ollama e Personalizzato il modello è `settings.ollamaModelName`)
- Modify: `lib/features/settings/widgets/ai/runtime_hero_card.dart` (`EngineMark` 40 a sinistra del nome del motore; riga «Riserva»: `EngineMark` 14 del motore di riserva col suo modello prima del valore)
- Test: `test/features/settings/widgets/ai/engine_picker_test.dart`, `test/features/settings/widgets/ai/runtime_hero_card_test.dart`

**Interfaces:**
- Consumes: `EngineMark`, `findModelLogo` (Task 3).

- [ ] **Passo 1: test** — tessere: DS4 → DeepSeek, Qwen → Qwen, Ollama con `qwen3:32b` → Qwen, Personalizzato con `foo-bar` → nessun logo; Ollama con l'id lungo di Review Focus 1 su 360 px di larghezza → nessuna eccezione di overflow; scala del testo 2.0 → nessun overflow (Review Focus 2). Card: logo da 40 dell'autore del motore in uso; riga «Riserva» col logo del modello di riserva.
- [ ] **Passo 2: rosso** — `flutter test test/features/settings/widgets/ai/engine_picker_test.dart test/features/settings/widgets/ai/runtime_hero_card_test.dart` → FAIL sui test nuovi.
- [ ] **Passo 3: implementa.**
- [ ] **Passo 4: verde** — stesso comando → PASS.
- [ ] **Passo 5: commit** `feat(settings): engine tiles and card show the model's logo`.

### Task 5: Instradamento, modelli per agente, parametri

**Files:**
- Modify: `lib/features/settings/widgets/ai/routing_section.dart` (tappe: `EngineMark` 20 accanto al motore, col modello della tappa; voci del menu della riserva: `EngineMark` 16; voci «Modello per Ollama»: `ModelMark` 16; «Chi risponde»: `EngineMark` 14 prima del valore, nessuno sulle righe senza modello)
- Modify: `lib/features/settings/widgets/ai/agent_models_section.dart` (pulsante e voci «motore · modello»: `EngineMark` 16; «Globale» senza logo)
- Modify: `lib/features/settings/widgets/ai/model_params/profile_summary.dart` («motore · modello» per uso: `EngineMark` 14; «per agente» senza)
- Test: `routing_section_test.dart`, `agent_models_section_test.dart`, `profile_summary_test.dart` (esistenti, in `test/features/settings/widgets/ai/…`)

- [ ] **Passo 1: test** — tappa 1 col logo del motore in uso, tappa 2 col logo della riserva (Ollama + `aiFallbackModel: 'gemma3'` → Google); la tappa della riserva con l'id lungo non trabocca (Review Focus 1); menu della riserva: una voce per motore col suo logo; «Modello per Ollama»: un logo per tag installato; «Chi risponde»: logo per chat e per agente con override; agenti: voce `DeepSeek (DS4) · deepseek-v4-flash` col logo DeepSeek, «Globale» senza; parametri: «motore · modello» col logo, «per agente» senza.
- [ ] **Passo 2: rosso** — i tre file di test → FAIL sui nuovi.
- [ ] **Passo 3: implementa.**
- [ ] **Passo 4: verde** → PASS.
- [ ] **Passo 5: commit** `feat(settings): routing, per-agent models and profiles show model logos`.

### Task 6: elenchi dei modelli e campo delle immagini

**Files:**
- Modify: `lib/features/settings/widgets/ai/ollama_models_section.dart` (titolo di ogni card: `ModelMark` 20 prima del tag)
- Modify: `lib/features/settings/widgets/ai/model_picker_section.dart` (righe installate: `ModelMark` 20 dopo il pallino; «Consigliati»: `ModelMark` 24 nello spazio a sinistra, col nome del catalogo; voci del catalogo: `ModelMark` 16 prima del nome; campo chiuso: `ModelMark` 16 con fallback il cervello di oggi; titolo della scheda dei dettagli: `ModelMark` 24)
- Modify: `lib/features/settings/widgets/ai/vision_model_field.dart` (a sinistra nel campo: `ModelMark` 16 sul tag scritto)
- Test: i tre file di test esistenti in `test/features/settings/widgets/ai/`

- [ ] **Passo 1: test** — card Ollama `qwen3:32b` → Qwen; un tag col nome del cloud (`claude-3-5-sonnet-latest`) → nessun logo e l'avviso di oggi resta; Consigliati: Llama → Meta, CodeGemma → Google, GLM 5.2 → Z.ai, TinyLlama → nessuno; campo chiuso con un tag ignoto → il cervello; campo delle immagini `qwen2.5vl:7b` → Qwen.
- [ ] **Passo 2: rosso** → FAIL sui nuovi.
- [ ] **Passo 3: implementa.**
- [ ] **Passo 4: verde** → PASS.
- [ ] **Passo 5: commit** `feat(settings): model lists show each model's logo`.

### Task 7: chat

**Files:**
- Modify: `lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart` (testata: `ModelMark` 14 prima del modello; pallini dei motori: `EngineMark` 14 accanto al nome)
- Modify: `lib/features/ai_assistant/widgets/chat/answer_meta.dart` (`ModelMark` 12 a sinistra, da `stats.model`; testo e suggerimento invariati)
- Modify: `lib/features/ai_assistant/screens/ai_chat_screen.dart` (sottotitolo: `EngineMark` 14)
- Modify: `lib/features/ai_assistant/widgets/chat/sidebar_destinations.dart` (riga del motore: `EngineMark` 16 al posto del fulmine; fallback il fulmine)
- Test: i file di test esistenti di questi widget

- [ ] **Passo 1: test** — testata col logo del modello; pallini col logo del modello di ogni motore; riga sotto la risposta: logo di `stats.model`, `answerMetaLine` invariata, suggerimento ancora con «Modello: …» (Review Focus 3), modello ignoto → nessun logo; barra laterale: logo al posto del fulmine.
- [ ] **Passo 2: rosso** → FAIL sui nuovi.
- [ ] **Passo 3: implementa.**
- [ ] **Passo 4: verde** → PASS.
- [ ] **Passo 5: commit** `feat(chat): the chat names its model with the maker's logo`.

### Task 8: sottoagenti, ufficio, costi, onboarding

**Files:**
- Modify: `lib/features/ai_assistant/widgets/project/project_agents_panel.dart` (sottotitolo: `ModelMark` 14 prima del modello, se c'è)
- Modify: `lib/features/workspace3d/widgets/agent_card.dart` («Modello: …»: `ModelMark` 14)
- Modify: `lib/features/ai_assistant/usage/usage_screen.dart` (tabella «Per modello»: `ModelMark` 16 nella prima cella; chip dei prezzi: `ModelLogo(ModelMaker.anthropic, 16)` come avatar, dal preset)
- Modify: `lib/features/onboarding/widgets/brain_step.dart` (riga «Modello»: `ModelMark` 16)
- Test: i file di test esistenti di questi widget (o nuovi accanto, se mancano)

- [ ] **Passo 1: test** — sottoagente con `qwen3.8-27b` → Qwen, senza modello → nessun logo; scheda dell'ufficio idem; costi: riga `deepseek-v4-flash` → DeepSeek, riga `claude-3-5-sonnet-latest` → nessuno, ogni chip dei prezzi → Anthropic; onboarding: logo del modello.
- [ ] **Passo 2: rosso** → FAIL sui nuovi.
- [ ] **Passo 3: implementa.**
- [ ] **Passo 4: verde** → PASS; `flutter test test/features/workspace3d/office_guards_test.dart` → PASS.
- [ ] **Passo 5: commit** `feat(models): subagents, office, costs and onboarding show model logos`.

### Task 9: revisione visiva e documenti

**Files:**
- Modify: `.claude/CLAUDE.md` (una riga: il registro dei loghi, la regola e i nomi del cloud)
- Modify: `docs/superpowers/specs/2026-11-20-model-logos-everywhere-design.md` (Stato: approvato)

- [ ] **Passo 1: PNG di revisione coi font veri** (test usa e getta nella cartella di lavoro, non nel repo): tessere, Instradamento, testata della chat e riga sotto la risposta, tema scuro e chiaro; guardali.
- [ ] **Passo 2: i tre gate** — `dart format lib test && flutter analyze && flutter test` → verdi.
- [ ] **Passo 3: commit** `docs(claude): where the official model logos come from`.
