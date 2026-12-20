# Loghi ufficiali dei modelli in tutta l'app — design

Stato: approvato e costruito (2026-11-20). Ramo `feat/model-logos-everywhere`,
sopra `claude/clever-northcutt-a85567` (VRAM di Qwen secondo il GGUF,
`bd79968b`), a sua volta sopra `claude/silly-ramanujan-7146f4` (scelta del
GGUF di Qwen, da cui viene il registro dei loghi); nessuno dei tre è unito a
`main`.

## Perché

Il 2026-11-20 l'utente ha chiesto: «cerca di mettere sempre le immagini loghi
ufficiali dei modelli». Il modello si deve riconoscere a colpo d'occhio:
l'icona generica del cervello non dice quale modello è. Oggi i loghi ci sono
solo nel menu GGUF di Qwen e nella nota del modello
(`2026-11-20-qwen-gguf-choice-design.md` li teneva fuori dal resto).

## Decisioni dell'utente (2026-11-20)

- **Autori nuovi**: quelli del catalogo dell'app (Meta, Mistral AI, Google,
  Z.ai), altri diffusi su Ollama (OpenAI, Microsoft, IBM, NVIDIA) e Anthropic,
  quest'ultima **solo nella pagina dei costi** (dove l'app confronta la spesa
  coi prezzi di Claude). Con Qwen, DeepSeek, unsloth e huihui-ai, già
  presenti, fanno 13.
- **Dove l'app nomina solo un motore** (tessere, menu della riserva, pallini
  della chat): il logo del **modello che quel motore fa girare**, non un logo
  del motore.
  - Superato il 2026-11-20 (pomeriggio): vedi
    `2026-11-20-engine-service-logos-design.md`. Nella scheda Motore il
    motore mostra il logo del suo servizio; i pallini della chat restano col
    modello.

## Obiettivi, non obiettivi, anti-obiettivi

- **Obiettivo**: ogni punto dove un modello ha un nome proprio (una riga, una
  voce di menu, una tessera, un titolo, un chip) mostra il logo del suo
  autore. Una regola sola ricava l'autore dal nome.
- **Non obiettivi**: i loghi dei motori (Ollama, llama.cpp); i modelli delle
  immagini (ComfyUI), della voce (whisper.cpp, piper) e di Rizzo Flow; i
  segmenti per motore di «Parametri del modello» e le lettere Q/O/D/P (dicono
  il dialetto della richiesta, non chi risponde).
  - Superato il 2026-11-20 (pomeriggio), per i loghi dei motori: vedi
    `2026-11-20-engine-service-logos-design.md`.
- **Mai dentro**: frasi, pulsanti, avvisi, suggerimenti (tooltip), log, testi
  per l'esperto della macchina, nomi dei processi della GPU.
- **Anti-obiettivi**:
  - Un logo sbagliato è peggio di nessun logo: un nome dubbio non ha logo.
  - Nessuna immagine scaricata mentre l'app gira: i loghi stanno nel bundle e
    funzionano offline.
  - Orca legge le stesse cose di prima: il logo è decorativo, il nome resta
    nel testo accanto.

## Approcci

1. **Regola sul nome del modello** — scelto. Funziona per ogni motore (tag di
   Ollama, id fissi di DS4 e Qwen, id del server personalizzato, nomi dei
   GGUF), offline, in Dart puro e testabile con una tabella di esempi.
2. **La `family` di Ollama** (`/api/show` → `details.family`) — scartato:
   dice l'architettura, non l'autore (per `deepseek-r1:7b` dice `qwen2`),
   esiste solo per Ollama e costa una chiamata per modello.
3. **Una tabella fissa id → autore** — scartato: si rompe a ogni tag nuovo.

## Il registro

`ModelMaker` (`lib/core/services/model_maker.dart`) guadagna nove voci; ogni
immagine è l'avatar Hugging Face dell'organizzazione, con fonte e data nel
doc dell'enum, come per le quattro di oggi. Le nove sono già scaricate (il
2026-11-20, nella cartella di lavoro della sessione): `api/organizations/<org>/avatar`
dà `avatarUrl`, e da lì arrivano tutte e nove come WebP 200×200, tenute
com'erano. Il test che vuole ogni logo a 200×200 resta com'è.

| Voce | Etichetta | Organizzazione Hugging Face | File |
|---|---|---|---|
| `meta` | Meta | `meta-llama` | `meta.webp` |
| `mistral` | Mistral AI | `mistralai` | `mistral.webp` |
| `google` | Google | `google` | `google.webp` |
| `zai` | Z.ai | `zai-org` | `zai.webp` |
| `openai` | OpenAI | `openai` | `openai.webp` |
| `microsoft` | Microsoft | `microsoft` | `microsoft.webp` |
| `ibm` | IBM | `ibm-granite` | `ibm.webp` |
| `nvidia` | NVIDIA | `nvidia` | `nvidia.webp` |
| `anthropic` | Anthropic | `Anthropic` | `anthropic.webp` |

Tutti in `assets/images/model_logos/` (la riga in `pubspec.yaml` c'è già).

## La regola nome → autore

Dart puro, in `lib/core/services/model_brand.dart`:
`ModelBrand? modelBrandOf(String? name)`, dove `ModelBrand` ha `maker` (chi
ha fatto il modello) e `remaker` (chi l'ha rifatto, facoltativo: il
distintivo nell'angolo).

- **Pulizia**: minuscole; via il `:tag` finale e `.gguf`; i segmenti separati
  da `/` (`hf.co/unsloth/Qwen3-32B-GGUF`, `huihui_ai/qwen3-abliterated`,
  `meta-llama/Llama-3.1-8B-Instruct`) contano tutti.
- **Parole**: le sequenze di lettere (`llama3.1-nemotron` → `llama`,
  `nemotron`). Si confrontano parole intere: `dolphin` non vale `phi`,
  `tinyllama` non vale `llama`.
- **Famiglie, in ordine di precedenza** (chi rifà i modelli di altri viene
  prima; Meta per ultima, perché Llama è la base più rifatta):
  1. `nemotron` → NVIDIA
  2. `deepseek` → DeepSeek
  3. `qwen`, `qwq`, `qvq`, `codeqwen` → Qwen
  4. `mistral`, `mixtral`, `ministral`, `codestral`, `devstral`, `magistral`,
     `pixtral`, `mathstral`, `voxtral` → Mistral AI
  5. `gemma`, `codegemma`, `paligemma`, `medgemma`, `shieldgemma`,
     `embeddinggemma` → Google
  6. `phi` → Microsoft
  7. `glm`, `chatglm`, `codegeex` → Z.ai
  8. `granite` → IBM
  9. `gpt` seguito da `oss` (`gpt-oss`, i pesi aperti) → OpenAI
  10. `llama`, `codellama` → Meta
- **Nomi del cloud, nessun logo**: `claude`, `gemini`, `gpt-4o`, `gpt-5`,
  `sonnet`, `opus` e simili non sono nella regola. In Ollama sono modelli
  locali rinominati (su questa macchina `claude-3-5-sonnet-latest` era un
  Qwen2.5 32B, nota in `ollama_admin.dart`), e la card «Modelli di Ollama»
  avvisa già «Nonostante il nome, non è il modello del cloud: gira qui». Il
  logo del cloud lì sarebbe sbagliato. Anthropic compare solo sui chip dei
  prezzi della pagina Costi, che sono Claude per costruzione: lì il logo
  viene dal preset del prezzo, non dal nome.
- **Distintivo**: un segmento o una parola `huihui` (anche `huihui_ai`,
  `huihui-ai`) → huihui-ai; `unsloth` → unsloth. Solo se diverso dall'autore.
- **Nessuna famiglia nota** → `null`: nessun logo, resta quello che c'è oggi.

Esempi (diventano i test):

| Nome | Autore | Distintivo |
|---|---|---|
| `qwen3:32b`, `qwen3.8-27b`, `qwen2.5-coder:14b` | Qwen | — |
| `deepseek-v4-flash`, `deepseek-r1:7b` (base Qwen) | DeepSeek | — |
| `deepseek-r1-distill-llama-8b` | DeepSeek | — |
| `llama3.1:8b`, `codellama`, `llava-llama3` | Meta | — |
| `llama3.1-nemotron:70b` | NVIDIA | — |
| `dolphin-mixtral`, `mistral-nemo` | Mistral AI | — |
| `gemma3:12b`, `codegemma` | Google | — |
| `phi4-mini` | Microsoft | — |
| `glm-5.2` | Z.ai | — |
| `gpt-oss:20b` | OpenAI | — |
| `granite3.3` | IBM | — |
| `claude-3-5-sonnet-latest`, `gemini-2.5-pro`, `gpt-4o` | nessuno | — |
| `huihui_ai/qwen3-abliterated:32b` | Qwen | huihui-ai |
| `Huihui-Qwen3.8-27B-abliterated-UD-Q5_K_XL.gguf` | Qwen | huihui-ai |
| `hf.co/unsloth/Qwen3-32B-GGUF:Q4_K_M` | Qwen | unsloth |
| `dolphin-phi` | Microsoft | — |
| `tinyllama`, `orca-mini`, `neural-chat`, `zephyr`, `gpt4all`, `nomic-embed-text`, `""`, `null` | nessuno | — |

## Motori senza un modello accanto

Il logo del modello che il motore fa girare in quel punto:

- **DS4** → il modello che fa girare lì, se il punto lo sa (un agente può
  avere GLM 5.2 su DS4); senza, `deepseek-v4-flash` → DeepSeek. Un nome
  senza autore noto: nessun logo, come altrove (revisione, 2026-11-20).
- **Qwen (llama.cpp)** → il GGUF che Qwen tiene mentre è acceso, altrimenti
  quello scelto nel menu (`qwenVramModelProvider`, lo stesso delle cifre
  della VRAM): Qwen, con huihui-ai se è l'abliterated. Scelta di chi
  costruisce, al posto di `modelBrandOf` del nome del file: un GGUF fuori
  dall'elenco, avviato da terminale, prende il distintivo di quello scelto;
  e aprendo la pagina, se il GGUF tenuto è diverso da quello salvato, il
  distintivo cambia una volta.
- **Ollama** → l'autore del modello che Ollama usa lì: come motore
  principale `ollamaModelName`, come riserva `aiFallbackModel`.
- **Personalizzato** → l'autore del modello scritto, se noto.

Superato il 2026-11-20 (pomeriggio): vedi
`2026-11-20-engine-service-logos-design.md`. Nella scheda Motore il motore
mostra il logo del suo servizio (Qwen tiene il suo) e il modello ha il suo
logo accanto al nome; questa regola resta per i pallini dei motori della chat
e per la riga del motore nella barra laterale.

## Dove, e quanto grande

Il distintivo si disegna solo da 24 px in su: sotto è un puntino illeggibile.

| Punto | File | Grandezza |
|---|---|---|
| Card del motore: accanto al nome del motore. Superato il 2026-11-20 (pomeriggio): vedi `2026-11-20-engine-service-logos-design.md` | `runtime_hero_card.dart` | 40 |
| Tessere dei motori: nella testata, fra il pallino di scelta e il nome; lascia il posto al nome quando gli toglierebbe una riga o la fine (2 e 4 colonne, testo grande). Superato il 2026-11-20 (pomeriggio): vedi `2026-11-20-engine-service-logos-design.md` | `engine_picker.dart` | 24 |
| Card «Modelli di Ollama»: prima del tag | `ollama_models_section.dart` | 20 |
| Scelta del modello: righe dei modelli installati, «Consigliati» (lo spazio a sinistra è libero), voci del catalogo e campo chiuso (al posto del cervello), titolo della scheda dei dettagli (24) | `model_picker_section.dart` | 20 / 16 / 24 |
| Instradamento: le due tappe (accanto al motore), voci del menu della riserva e del modello per Ollama, righe «Chi risponde». Superato il 2026-11-20 (pomeriggio) per le tappe e il menu della riserva: vedi `2026-11-20-engine-service-logos-design.md` | `routing_section.dart` | 20 / 16 / 14 |
| Card del motore, riga «Riserva» | `runtime_hero_card.dart` | 14 |
| Modelli per agente: pulsante e voci del menu | `agent_models_section.dart` | 16 |
| Parametri del modello: «motore · modello» per ogni uso | `profile_summary.dart` | 14 |
| Modello per le immagini: nel campo, a sinistra | `vision_model_field.dart` | 16 |
| Chat: testata «Assistente · modello» e pallini dei motori (la testata va su due righe sotto i 700 px, non più 640: i loghi dei pallini) | `ai_chat_panel.dart` | 14 |
| Chat: riga sotto ogni risposta (il modello che l'ha scritta; vedi sotto) | `answer_meta.dart` | 12 |
| Chat a tutta pagina: sottotitolo «motore · modello» | `ai_chat_screen.dart` | 14 |
| Chat: riga del motore in fondo alla barra laterale (al posto del fulmine) | `sidebar_destinations.dart` | 16 |
| Sottoagenti: prima del modello nel sottotitolo | `project_agents_panel.dart` | 14 |
| Ufficio 3D: «Modello: …» nella scheda dell'agente | `agent_card.dart` | 14 |
| Costi: tabella «Per modello» (con la regola) e chip dei prezzi di Claude (Anthropic, dal preset) | `usage_screen.dart` | 16 |
| Onboarding: riga «Modello» | `brain_step.dart` | 16 |

Un nome senza autore noto lascia il punto com'è oggi (il cervello dove c'era,
niente dove non c'era). Le righe che non nominano un modello («Globale»,
«quello della coda», «per agente») restano senza logo.

**La riga sotto la risposta** (scelta di chi scrive, approvata col design): è
l'unico punto senza il nome accanto («1,2k token · 41 tok/s · 18 s»). Il
logo va da solo, a sinistra; il nome resta dov'è, nel suggerimento
(«Modello: …»), che Orca legge. Il testo della riga non cambia: aggiungere
il nome la allungherebbe in ogni risposta.

## Leggibilità e accessibilità

- Sotto ogni logo c'è già la tessera bianca opaca. Anthropic e Z.ai sono
  tessere scure col segno bianco: si leggono sul vetro scuro. Si controlla
  sui PNG di revisione, in tema scuro e chiaro.
- Il logo è decorativo (`ExcludeSemantics`): nessuna etichetta letta da Orca
  cambia, nessun nuovo fermo del Tab.
- I testi toccati restano nel controllo di contrasto del tema chiaro
  (`settings_light_theme_contrast_test.dart`).

## Test

- La regola: la tabella di esempi qui sopra (positivi, negativi,
  precedenze, distintivi, vuoto e `null`).
- Gli asset: ogni `ModelMaker` si decodifica a 200×200 (il test che c'è già
  li scorre tutti).
- I widget: per ogni punto, c'è il logo giusto; un nome sconosciuto lascia il
  punto com'era.
- PNG di revisione coi font veri: tessere, Instradamento, chat.

## Lasciato a chi costruisce

- La posizione esatta dentro ogni riga, nella grandezza della tabella.
- Un widget di comodo che va dal nome al logo (per esempio `ModelMark`), e un
  provider per il marchio di un motore.
