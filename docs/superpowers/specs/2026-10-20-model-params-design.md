# Parametri del modello — design

Data: 2026-10-20 · Stato: realizzato (task 1–8); la verifica dal vivo del 2026-10-22 è in «Esito», DS4 ancora da verificare · Design vincente di un pannello a tre giudici («profili per uso», 24 punti contro 19 e 16,5), con gli innesti degli altri due; ogni punto che i design lasciavano all'utente è chiuso qui e segnato «scelta mia» · Branch: `fix/overflow-not-refusal` (task 1) e `feat/model-params` (task 2–8) da `main`, dopo il merge di `fix/research-thinking-budget` e del lavoro in corso su `ollama_service.dart` e sulla ricerca.

Fonti: `2026-10-20-model-params-backends.md` (cosa accetta ogni server, letto nel sorgente e nei binari che girano) e `2026-10-20-model-params-call-sites.md` (ogni chiamata al modello e ogni budget scritto nel codice), entrambi accanto a questo file; codice letto a `2133663b` (righe riancorate: dopo i merge del 2026-10-21 citare i simboli, non le righe). Nessun modello chiamato, nessun server avviato o fermato. Le stringhe d'errore dei server citate sotto sono state lette con `strings` nei binari vivi [bin].

## Intento

La richiesta: «perchè ci sono questi budget piccoli per queste sezioni? possiamo dare nessun limite ed i tool avanzati attivi? migliora impostazioni del modello, vorrei che dalle impostazioni AI delle settings potessi configurare nel dettaglio i parametri e tutte le impostazioni del modello».

Quattro risposte, prese alla lettera:

1. **Perché i budget sono piccoli.** Ci sono due tipi di limite, e nessuno dei due è mai stato un'impostazione.
   - *Tetti di sicurezza*: 16 384 token per chat e passi dell'agente (`f82363df`, `808783ed`). Esistono perché un modello che ragiona, preso in un giro, ha tenuto l'unica GPU per un quarto d'ora su Qwen (33K–65K token) e l'avrebbe tenuta per ore su DS4 (2,4 tok/s).
   - *Budget per risposte brevi*: ricerca 600 / 400 / 3 000, architetto 4 096, automazioni 2 000. Erano dimensionati per un modello che risponde senza ragionare: su Qwen il ragionamento se li mangiava e la risposta arrivava vuota (Esito del 20/10 nella spec della ricerca).

   Dopo questo design sono tutti impostazioni, ciascuna con quello che costa in minuti sul motore che risponde.
2. **«Nessun limite».** Sì, su ogni campo di lunghezza, come scelta di prima classe. In rete vuol dire che `max_tokens` **non si manda**, mai `-1` o `0`: DS4 trasforma `≤ 0` in zero token. Il server si ferma allora al suo contesto: circa 65 000 token su Qwen, 100 000 su DS4. **Ollama non si ferma mai** (context shift): lì restano «Tempo massimo», «Fermati se si ripete» e un tetto di riserva al contesto del modello.
3. **«Tool avanzati attivi».** Nell'app la frase copre tre cose, e tutte e tre partono accese dove il motore le regge:
   - **il ragionamento**: acceso per ogni uso, salvo le chiamate letterali della ricerca, che restano a ragionamento spento per una misura (e l'utente lo vede e lo può cambiare);
   - **le chiamate native agli strumenti**: già accese, ora visibili come interruttore;
   - **gli strumenti della mappa del codice**: la mappa nel contesto e lo strumento `code_map` partono **accesi** (scelta mia, contro la misura del 13/10, che la UI cita per intero); le note API automatiche restano spente (non sono uno strumento e rallentano).
4. **«Configurare nel dettaglio … tutte le impostazioni del modello».** Ogni parametro di generazione che almeno un motore capisce ha un campo; quello che un motore ignora è detto accanto al campo (pallini Q·O·D·P, nota, campo attenuato); il resto passa da «JSON extra». La UI e la rete leggono la stessa tabella delle capacità, quindi non possono dire cose diverse.

### Stato di partenza (verificato nel codice)

- `OllamaService` (`lib/core/services/ollama_service.dart`, 1 309 righe) è il solo trasporto: `chat`, `chatStream`, `chatCollected` prendono `temperature = 0.7` (sempre inviata), `maxTokens` (omesso se null) e `bool? thinking`. Con `false` il corpo porta `chat_template_kwargs: {enable_thinking: false}` + `reasoning_effort: "none"` (misurato dal vivo il 20/10 su llama-server e Ollama `/v1`; DS4 non provato); con `true`, `enable_thinking: true`. I rifiuti si ricordano per `(url, model)` in `_noThinkingSwitch` e `_noNativeTools` (r. 37–42).
- `_isRejection` (r. 493) è «qualunque 400 o 422». In `_postStream` (r. 405–420) e in `chat` (r. 303–309) il primo 400 dà la colpa agli interruttori del pensiero, il secondo ai `tools`, ed entrambe le colpe restano per tutta la sessione.
- Agente: `kAgentReplyMaxTokens = kChatReplyMaxTokens = 16384` (`ai_chat_controller.dart` r. 468, 473); `truncated` = completion ≥ tetto; `buildOllamaChat` manda sempre `tools` (r. 535–543).
- `agentic_runner.dart` `_chatSafe` (r. 1392–1421): su `TransportKind.rejected` riprova una volta con `call(6000)`, «di solito un overflow di contesto».
- Ricerca: `gatedResearchLlm` (`research_controller.dart` r. 95–143) manda `thinking: false` scritto nel codice; `_ask` (`research_pipeline.dart` r. 517–542) raddoppia una volta su `ResearchOutOfTokens`; temperature e lunghezze scritte a r. 324–325, 374–375, 448–449; `totalCeiling` 15 min (r. 216).
- Impostazioni → AI: nessun parametro di generazione da nessuna parte; `codeMapFeaturesProvider` è una costante (`code_map_providers.dart` r. 31) e F7 D11 vietava un interruttore in Impostazioni.
- `ExtendedAppSettings` ha `copyWith`/`fromJson`/`toJson` scritti a mano; una chiave che il modello non conosce si perde al salvataggio dopo.

### Il difetto trasversale (si corregge per primo)

Nessuno dei tre design l'aveva visto. Un passo dell'agente su Qwen con 120 000 caratteri di contesto supera i 65 536 token dello slot. llama-server risponde **400** `exceed_context_size_error` «request (N tokens) exceeds the available context size (65536 tokens), try increasing it» [bin]. Oggi `_postStream` lo legge come un rifiuto dei parametri:

1. se nel corpo ci sono gli interruttori del pensiero, li toglie e ricorda `(url, model)` in `_noThinkingSwitch`; riprova, altro 400;
2. toglie i `tools` e ricorda `(url, model)` in `_noNativeTools`; riprova, altro 400;
3. lancia; il runner riprova con `call(6000)` e passa.

Il passo riesce, ma da quel momento quel modello lavora **senza chiamate native agli strumenti e senza interruttori del pensiero per tutta la sessione**. Oggi le chiamate dell'agente non portano interruttori, quindi il primo overflow spegne già le chiamate native. Con questo design l'Agente parte «Acceso» e il danno raddoppierebbe. DS4 fa lo stesso con «Prompt has N tokens, but the configured context size is M tokens» [bin]. Il task 1 lo corregge prima di tutto il resto (vedi «Rifiuti: prima si legge il 400»).

## Decisioni

| # | Decisione | Perché |
|---|---|---|
| D1 | **Cinque profili per uso** — Chat · Agente · Sfondo e team · Ricerca · Strumenti rapidi — ognuno con l'elenco delle sue chiamate («Domande», «Note», «Testo proposto» …). I parametri seguono l'uso; il selettore del *modello* per agente resta com'è, ortogonale. | L'utente vuole vedere *con cosa gira ogni uso*. La ricerca ha bisogno di tre lunghezze diverse in un profilo. Un agente è *chi* risponde, un profilo è *come*. |
| D2 | **La lunghezza è in due**: «Risposta» per chiamata + «Spazio per ragionare» per profilo. `max_tokens` = la somma; omesso se una delle due è «Nessun limite»; la sola risposta a ragionamento spento. Su Qwen anche `reasoning_budget_tokens` = lo spazio per ragionare. | Toglie la causa di «il ragionamento si è mangiato il budget»: accendere il ragionamento aggiunge spazio invece di affamare la risposta. Su llama.cpp è il budget nativo, sugli altri un totale onesto. |
| D3 | **«Avanzato» è per motore, non per profilo**: top-k, min-p, penalità di ripetizione, DRY, XTC, mirostat, dynatemp, ordine dei campionatori, frase di chiusura del ragionamento, keep-alive, contesto per chiamata, dialetto di Personalizzato, «JSON extra». | Appartengono al modello e al server, non all'uso. Cinque profili × quattro motori sarebbero 20 copie che nessuno controlla. |
| D4 | **Un resolver letto per chiamata**; il corpo per motore viene da **una tabella delle capacità**, applicata **per tentativo** col motore di quel tentativo. | Il failover può trasformare una chiamata a Qwen in una a Ollama, e la chat con immagine va sempre a Ollama. Leggere per chiamata evita che uno slider ricostruisca client e runner. |
| D5 | **Default = i numeri di oggi**, con i cambi deliberati C1–C6 di «Migrazione». «Nessun limite» e «Senza limiti» a un tocco. *Scelta mia* (chiude Q2 del vincente). | Stesso tempo di GPU di oggi finché l'utente non sceglie altro; il giro documentato non torna di nascosto. L'utente ha chiesto che «nessun limite» si *possa* dare, non che sia imposto a DS4 (≈ 11 h a contesto pieno). |
| D6 | **Ricerca a ragionamento spento per default**, scritto accanto all'interruttore con la misura; ogni riga può cambiarlo; lo stesso campo si cambia anche dalla sezione «Ricerca» esistente. | Le chiamate letterali (JSON, elenchi) non si rompono; la scelta dell'utente sta dove la cerca. |
| D7 | **Onestà per campo**: pallini **Q · O · D · P** (pieno = rispettato, anello = ignorato o non inviato, mezzo = a condizione) con la nota della tabella come tooltip; un campo che il **motore attivo** ignora è attenuato (opacità 0,55) ma resta modificabile, con «Il motore attivo (Ollama) lo ignora». | Niente manopole mute. La riserva può raggiungere un motore che lo usa, quindi non si blocca. |
| D8 | **«Anteprima della richiesta»** con due liste: «Non inviato» (tolto, col perché) e «Senza effetto» (inviato ma ignorato, col perché: DS4 riceve temperatura 0,7 e la sovrascrive mentre ragiona). | «Vedere con cosa gira» vuol dire il corpo, e anche quello che il corpo non ottiene. |
| D9 | **«Prova sul motore» con verifica**: 16 token su «Conta da 1 a 40…», così un tetto rispettato deve finire con `length`; su Qwen `GET /slots` confrontato campo per campo con quanto inviato (✓/✗); «non verificabile» su DS4 e Personalizzato. Le righe ✓/✗ escono solo dopo aver verificato la forma di `/slots` a GPU libera. | «Accettato» non dice se il valore ha avuto effetto; la lettura dal server sì. |
| D10 | **Prima si legge il 400, poi si dà la colpa** (difetto trasversale): overflow di contesto → nessuna colpa, niente memoria, l'errore va al runner; corpo che nomina una chiave inviata → si toglie il suo gruppo e si ricorda; 400 muto → si tolgono i gruppi in ordine *extra → pensiero → estensioni → strumenti* **solo per questa richiesta**, senza memoria. Ogni rinuncia arriva a `paramsRejectedProvider`. *Scelta mia* sul 400 muto. | Un overflow non è un parametro rifiutato. Un 400 è rapido (nessuna generazione), quindi ripeterlo costa millisecondi, mentre ricordarlo a torto spegne gli strumenti per la sessione. |
| D11 | **Tre protezioni per «Nessun limite»**, tutte per profilo: «Tempo massimo per risposta» (lo stream finisce col testo arrivato, `time_limit`; la `chat` non in streaming lancia `OllamaReplyTimeLimitException`); «Fermati se si ripete» (acceso ovunque, prende solo i giri identici); un tetto di riserva su Ollama al contesto del modello. Un avviso quando nessuna delle tre si applica. | Ollama col context shift non si ferma; un tetto di tempo da solo taglierebbe le risposte lunghe sane; un giro identico si riconosce presto. |
| D12 | **Strumenti avanzati accesi**: ragionamento Acceso (salvo Ricerca), chiamate native accese, **mappa nel contesto e `code_map` accesi** (scelta mia, contro F7 §15.9, citato per intero nella UI), note API spente (scelta mia), pianificatore con la mappa acceso. Gli strumenti del server llama.cpp (`--tools`, `--agent`) mai. | L'utente ha chiesto capacità, non velocità; la misura dice che `code_map` migliora la checklist e costa tempo, e la UI lo dice. Le note API non sono uno strumento e su T1 triplicano il tempo. `--tools` scavalcherebbe CommandGuard. |
| D13 | **Personalizzato ha un dialetto**: «OpenAI rigido · llama.cpp · Ollama», default OpenAI rigido. | Un llama-server o un Ollama su una porta non di preset riceve le sue chiavi vere invece del solo nucleo OpenAI. |
| D14 | **Preciso e Creativo** sono bottoni «Applica a questo profilo» che riempiono i campi una volta, non preset condivisi. | Un inizio rapido senza l'indirezione che nasconde i numeri per uso. |
| D15 | **Le chiavi sconosciute si conservano** (una mappa `unknown` a ogni livello del JSON). | Un campo di una build più nuova sopravvive al salvataggio di una più vecchia (da questa build in poi). |
| D16 | **Ricerca: avvisi contro il tetto dei 15 minuti**; la stima di GPU usa `min(token ÷ tok/s, tempo massimo)`. | Col ragionamento acceso otto chiamate possono superare il tetto della ricerca intera. |
| D17 | Intensità del ragionamento solo **Bassa · Media · Alta** (mai `minimal`/`max`). | Sul template Qwen fanno `raise_exception` → 500, che nessun percorso di rifiuto prende. |
| D18 | **Quando vale un cambio**: lunghezze, campionamento, ragionamento e protezioni dalla prossima chiamata al modello (anche a metà compito); strumenti e mappa dal prossimo compito. | Un catalogo di strumenti non cambia sotto un agente che lavora. |
| D19 | **«Tempo massimo» è per profilo**, non per motore; la UI mostra quanti token valgono quei minuti su ogni motore. *Scelta mia* (chiude Q4). | L'utente pensa «la chat non deve tenermi più di mezz'ora», non «DS4 non più di …». |
| D20 | **Architetto e assistente delle automazioni restano fuori da `InferenceGate`** in questo lavoro; segnalati come PR a parte. *Scelta mia* (chiude Q6). | Micro-change; il loro tempo massimo di 90 s li limita intanto. |

## Modello dati

### Dove vive

Tutte le classi sono Dart puro in **`lib/core/model_params/`**: `core` non può importare `features`, e `ollama_service.dart` (core) ha bisogno di questi tipi, come già `AgentModelOverride` vive in `local_ai_presets.dart`. `ExtendedAppSettings` guadagna **un** campo, `modelProfiles: ModelProfiles` (chiave JSON `modelProfiles`), in `copyWith`, `fromJson` e `toJson` insieme.

```dart
// lib/core/model_params/model_profile.dart
enum ModelProfileId { chat, agent, background, research, quick }

enum ModelUse {
  chatReply(ModelProfileId.chat),
  agentStep(ModelProfileId.agent),
  backgroundStep(ModelProfileId.background),
  teamPlanner(ModelProfileId.background),
  teamSynthesis(ModelProfileId.background),
  researchQuestions(ModelProfileId.research),
  researchNote(ModelProfileId.research),
  researchCompose(ModelProfileId.research),
  architect(ModelProfileId.quick),
  automationAssistant(ModelProfileId.quick);
  const ModelUse(this.profile);
  final ModelProfileId profile;
}

enum ThinkingMode { engineDefault, on, off }   // «Predefinito del motore» · «Acceso» · «Spento»
enum ReasoningEffort { low, medium, high }     // null = «Predefinita»
enum CustomDialect { openai, llamacpp, ollama } // «OpenAI rigido» · «llama.cpp» · «Ollama»

/// limited(n) | unlimited. JSON: un intero o "unlimited".
sealed class TokenLimit { … }

// Nei campi di campionamento null in Dart = «Predefinito del server» (la
// chiave non parte); nel JSON si scrive "server" (vedi «La regola del null»).

class CallSettings {               // una chiamata di un profilo
  final TokenLimit answerTokens;   // «Risposta»
  final double? temperature;       // null = «Predefinito del server»
  final ThinkingMode? thinking;    // null = «come il profilo»
  final Map<String, Object?> unknown;
}

class ModelProfile {
  final ThinkingMode thinking;
  final ReasoningEffort? effort;
  final TokenLimit thinkingTokens;           // «Spazio per ragionare»
  final Map<ModelUse, CallSettings> calls;   // esattamente gli usi del profilo
  final double? topP;
  final int? seed;                           // null = «Casuale»
  final List<String> stop;                   // ≤ 4
  final double? presencePenalty, frequencyPenalty;
  final Duration? timeLimit;                 // «Tempo massimo per risposta», null = «Nessuno»
  final bool stopOnRepetition;               // «Fermati se si ripete»
  // Solo sul profilo a cui appartengono; altrove fromJson li ignora.
  final int? historyMessages;                // chat
  final Duration? researchCeiling;           // ricerca (oggi 15 min)
  final AgentTools? tools;                   // agente, sfondo
  final Map<String, Object?> unknown;
}

class AgentTools {
  final bool nativeToolCalls;  // tools + tool_choice:auto; spento = solo il parser a blocchi
  final bool codeMapBrief;     // CodeMapFeatures.brief
  final bool codeMapTool;      // CodeMapFeatures.tool (richiede brief: la UI lo spegne senza)
  final bool codeMapApi;       // CodeMapFeatures.api
  final bool plannerMap;       // solo sfondo: CodeMapFeatures.plannerMap
  CodeMapFeatures toFeatures();
}

/// «Avanzato» per un motore. Ogni null = «Predefinito del server».
class EngineTuning {
  final int? topK;  final double? minP;  final double? typicalP;
  final double? repeatPenalty;  final int? repeatLastN;
  final double? dryMultiplier;  final double? dryBase;
  final int? dryAllowedLength;  final int? dryPenaltyLastN;
  final double? xtcProbability; final double? xtcThreshold;
  final double? topNSigma;
  final double? dynatempRange;  final double? dynatempExponent;
  final int? mirostat; final double? mirostatTau; final double? mirostatEta;
  final String? samplers;                    // llamacpp: "penalties;dry;top_k;…"
  final String? reasoningBudgetMessage;      // llamacpp
  final String? keepAlive;                   // ollama: '0' | '5m' | '30m' | '1h' | '-1'
  final int contextChars;                    // input dell'agente per chiamata (sostituisce contextBudgetChars)
  final Map<String, Object?> extraJson;      // unito per ultimo; chiavi riservate rifiutate (I5)
  final Map<String, Object?> unknown;
}

class ModelProfiles {
  final Map<ModelProfileId, ModelProfile> profiles;
  final Map<LocalAiBackend, EngineTuning> engines;
  final CustomDialect customDialect;
  final Map<String, Object?> unknown;
  static final ModelProfiles defaults = …;   // l'UNICO posto dei numeri, ciascuno col commit d'origine
}
```

**La regola del null** (scelta mia, una sola per tutto il JSON): ogni campo è un valore oppure un marcatore scritto — `"unlimited"` (lunghezze), `"none"` (tempo massimo), `"server"` (campionamento) — e **un null, una chiave assente o un tipo sbagliato vogliono dire il default del campo**, mai «Nessun limite», mai «Nessuno», mai «Predefinito del server». «Nessun limite» va scritto apposta: un null randagio non diventa mai una generazione senza fine.

### Usi e profili

| Profilo (id) | UI | ModelUse | Riga | Dove (call-sites #) | Client |
|---|---|---|---|---|---|
| `chat` | **Chat** | `chatReply` | «Risposta» | #1 `ai_chat_controller.dart` `_streamReply` → `chatStream`; #2 il suo ripiego non in streaming (`chat`, **oggi senza tetto**); #3 `sendMessage` (solo test). La chat con immagine va a Ollama via `baseUrlOverride` e si mappa come Ollama. | globale |
| `agent` | **Agente** | `agentStep` | «Passo» | #4/#4b Agente e Piano in primo piano: `agentRunnerProvider` → `buildAgenticRunner(attended: true)` → `buildOllamaChat` → `chatCollected` | globale |
| `background` | **Sfondo e team** | `backgroundStep` | «Passo» | #4 run singole in sfondo e lavoratori del team (`background_agents_provider.dart` `buildRunner`) | per agente |
| | | `teamPlanner` | «Pianificatore» | #5 `TeamPlanner.plan` (`withTools:false`) | coordinator |
| | | `teamSynthesis` | «Sintesi» | #6 `_synthesize` | coordinator |
| `research` | **Ricerca** | `researchQuestions` | «Domande» | #7 `research_pipeline.dart` → `_ask` → `gatedResearchLlm` → `chatStream` | globale |
| | | `researchNote` | «Note» | #8 una nota per pagina | globale |
| | | `researchCompose` | «Testo proposto» | #9 | globale |
| `quick` | **Strumenti rapidi** | `architect` | «Proponi un piano» | #10 `project_architect.dart` `propose` → `chat` | globale |
| | | `automationAssistant` | «Automazioni» | #11 `suggestAutomation` → `generateCode`; i metodi morti #12 usano la stessa riga | globale |

**Esenti, per scelta documentata**: `probeGeneration` (#13: `max_tokens:1`, `temperature:0`, è una diagnosi); raggiungibilità (#14) e carico/scarico di Ollama (#15), che non portano parametri di generazione.

### Default (= oggi, salvo C1–C6)

| Profilo | Riga | Ragionamento | Spazio per ragionare | Risposta | **Totale → `max_tokens`** | Temperatura | Tempo massimo | Fermati se si ripete | Altro |
|---|---|---|---|---|---|---|---|---|---|
| Chat | Risposta | **Acceso** | 8 192 | 8 192 | **16 384** | 0,7 | Nessuno | sì | messaggi ricordati 10 |
| Agente | Passo | **Acceso** | 8 192 | 8 192 | **16 384** | 0,7 | Nessuno | sì | strumenti nativi sì · mappa sì · `code_map` sì · note API no |
| Sfondo e team | Passo | **Acceso** | 8 192 | 8 192 | **16 384** | 0,7 | Nessuno | sì | come Agente + pianificatore con la mappa sì |
| | Pianificatore | come il profilo | ″ | 8 192 | **16 384** | 0,7 | ″ | ″ | |
| | Sintesi | come il profilo | ″ | 8 192 | **16 384** | 0,7 | ″ | ″ | |
| Ricerca | Domande | **Spento** | 4 096 (conta solo se acceso) | 600 | **600** | 0,2 | Nessuno | sì | ricerca intera 15 min |
| | Note | come il profilo | ″ | 400 | **400** | 0,1 | ″ | ″ | |
| | Testo proposto | come il profilo | ″ | 3 000 | **3 000** | 0,3 | ″ | ″ | |
| Strumenti rapidi | Proponi un piano | **Acceso** | 2 048 | 2 048 | **4 096** | 0,2 | **90 s** | sì | |
| | Automazioni | come il profilo | ″ | 1 024 | **3 072** | 0,3 | ″ | ″ | |

Ogni profilo parte con intensità «Predefinita», top-p, seme, stop e penalità «Predefinito del server». Motori: ogni campionatore null; `contextChars` **120 000 su llamacpp, 24 000 altrove** (esattamente l'attuale `contextBudgetChars`); `keepAlive` null (5 min di Ollama); `extraJson` `{}`; dialetto di Personalizzato «OpenAI rigido».

### Esempio del JSON salvato

```json
"modelProfiles": {
  "v": 1,
  "profiles": {
    "chat": {
      "thinking": "on", "thinkingTokens": 8192, "timeLimitSec": "none",
      "stopOnRepetition": true, "historyMessages": 10,
      "calls": { "chatReply": { "answerTokens": "unlimited", "temperature": 0.7 } }
    },
    "research": {
      "thinking": "off", "researchCeilingMin": 15,
      "calls": { "researchCompose": { "answerTokens": 3000, "temperature": 0.3, "thinking": "on" } }
    }
  },
  "engines": { "llamacpp": { "topK": 40, "contextChars": 120000, "extraJson": {} } },
  "customDialect": "openai"
}
```

Un profilo, una riga o un motore assenti valgono il default; un profilo corrotto non costa gli altri; le chiavi sconosciute di ogni oggetto finiscono nel suo `unknown` e si riscrivono identiche.

### Intervalli

`fromJson` è indulgente (come `decisionEngineThreshold`): fuori intervallo o tipo sbagliato → il default. La UI non può produrre un valore fuori intervallo; il mapper rifà il clamp (I7).

| Campo | Controllo | Intervallo · passo | Perché il limite |
|---|---|---|---|
| Risposta | `TokenStepper` (− ÷2 · campo · ×2 +) + chip «Nessun limite» | 64 – 262 144 | < 64 non risponde niente di utile; DS4 trasforma ≤ 0 in 0 token |
| Spazio per ragionare | lo stesso, visibile solo se il ragionamento ≠ Spento | 256 – 262 144 | 0 su Qwen vuol dire «chiudi subito»: per quello c'è Spento |
| Temperatura | `ParamSlider` + campo + chip «Predefinito del server» | 0,00 – 2,00 · 0,05 | |
| Top-p | lo stesso | 0,05 – 1,00 · 0,05 | |
| Seme | campo intero + chip «Casuale» | 1 – 2 147 483 647 | DS4: ≤ 0 = casuale |
| Penalità di presenza / frequenza | slider | −2,0 – 2,0 · 0,1 | intervallo OpenAI |
| Parole di stop | chip | ≤ 4 voci, ≤ 32 caratteri | OpenAI: al massimo 4 |
| Tempo massimo per risposta | chip «Nessuno · 90 s · 5 min · 15 min · 30 min · 1 h · 2 h» + «Altro…» | 30 s – 6 h | |
| Tempo massimo per tutta la ricerca | chip «10 · 15 · 30 · 60 min» | 5 – 120 min | |
| Messaggi ricordati | stepper | 2 – 50 | |
| Top-k | stepper, 0 = «spento» | 0 – 200 | |
| Min-p · Typical-p | slider | 0 – 1 · 0,01 / 0,05 – 1 · 0,05 | |
| Penalità di ripetizione | slider | 1,00 – 2,00 · 0,01 (1 = spenta) | |
| Finestra della penalità | stepper | 0 – 4 096 | b11081: `-1` → **400** |
| DRY moltiplicatore / base / lunghezza / finestra | slider / slider / stepper / stepper | 0–2 · 1,0–4,0 · 1–20 · 0–4 096 | base < 1 torna in silenzio a 1,75; finestra < 0 → 400 |
| XTC probabilità / soglia | slider | 0–1 · 0–0,5 | |
| Top-n σ | slider + «spento» | 0 – 5 | |
| Dynatemp intervallo / esponente | slider | 0 – 2 · 0,1 – 4 | |
| Mirostat | segmented 0 · 1 · 2, poi tau 0–10, eta 0–1 | | |
| Ordine dei campionatori | campo testo, voci separate da `;`, validate contro l'elenco di b11081 | ≤ 12 voci note | una voce sconosciuta → 400 |
| Contesto per chiamata (agente) | stepper in migliaia di caratteri | 8 000 – 400 000 | avviso W6 |
| JSON extra | campo multilinea, letto all'uscita dal campo | un oggetto JSON ≤ 4 KB; chiavi riservate rifiutate | I5 |

### Avvisi (non bloccano, stanno accanto al campo)

- **W1** ragionamento acceso, motore senza tetto per il ragionamento (DS4, Ollama), totale < 2 048: «su DS4 il ragionamento può prendersi tutto».
- **W2** «Nessun limite» e «Tempo massimo» «Nessuno» con Ollama primario o riserva: «Ollama non si ferma da solo: resta «Fermati se si ripete», che prende solo i giri identici».
- **W3** «Nessun limite», nessun tempo massimo **e** «Fermati se si ripete» spento, su qualunque motore: «Senza limiti e senza protezioni, un modello in loop tiene la GPU finché non premi Ferma: su DS4 possono essere ore, e la coda in sfondo aspetta.»
- **W4** una lunghezza oltre il contesto del server: «oltre il contesto di Qwen (65 536): vale il contesto».
- **W5** keep-alive «Sempre»: «Qwen e DS4 non partono finché Ollama tiene la memoria».
- **W6** contesto per chiamata > 3 × il contesto del server in token: «Il primo passo supererà il contesto: il server lo rifiuta e l'agente lo ritaglia a 6 000 caratteri».
- **W7** (ricerca) la stima della ricerca intera, o il tempo massimo per chiamata × 8 chiamate, supera il tetto della ricerca: «La ricerca intera resta entro 15 minuti: col ragionamento acceso le 8 chiamate possono arrivare a ≈ 13 min su Qwen e ≈ 4 h 29 min su DS4. Alza il tetto o lascia il ragionamento spento.»
- `codeMapTool` senza `codeMapBrief` non è possibile: la UI spegne l'interruttore, come l'`assert` di `CodeMapFeatures`.

## Risoluzione dei parametri

### Un resolver, letto per chiamata

```dart
// lib/core/model_params/model_params.dart
/// Tutto quello con cui parte una chiamata, prima di sapere il motore.
class ModelParams {
  final ModelUse use;
  final ThinkingMode thinking;          // riga ?? profilo
  final ReasoningEffort? effort;
  final TokenLimit answerTokens, thinkingTokens;
  final double? temperature, topP, presencePenalty, frequencyPenalty;
  final int? seed;
  final List<String> stop;
  final Duration? timeLimit;
  final bool stopOnRepetition;
  final int? backstopTokens;            // Ollama: contesto del modello (da /api/show), null = 262 144
  final Map<LocalAiBackend, EngineTuning> engines;  // l'istantanea di «Avanzato»
  final CustomDialect customDialect;

  /// Cosa dice max_tokens: null = la chiave non parte («Nessun limite»).
  int? get maxTokens;
  /// Il tetto del ragionamento (solo llamacpp): null = non si manda.
  int? get reasoningBudget;
  /// Gli stessi parametri con il doppio della lunghezza; null resta null.
  ModelParams doubled();
  /// Niente inviato: il default di test e dei finti client.
  static const serverDefaults = …;
}

// lib/core/model_params/model_params_resolver.dart
ModelParams resolveModelParams(ModelProfiles profiles, ModelUse use, {int? backstopTokens});
```

L'aritmetica di D2, esatta:

```text
maxTokens       = thinking == off
                    ? answer                       (null se unlimited)
                    : answer unlimited || space unlimited ? null : answer + space
reasoningBudget = thinking != off && space limited ? space : null
```

«Predefinito del motore» conta come acceso per l'aritmetica (il motore può ragionare) e porta `reasoning_budget_tokens` su Qwen: lo spazio è comunque il numero dell'utente, e non accende niente (scelta mia).

```dart
// lib/features/settings/providers/model_params_provider.dart
final modelProfilesProvider = Provider<ModelProfiles>(
  (ref) => ref.watch(extendedSettingsProvider.select((s) => s.modelProfiles)),
);

/// Letto per chiamata, dal container preso una volta (come ProviderCodeGraphAccess):
/// mai ref.watch dentro un builder di client o di runner (F7-ENG-01).
final modelParamsSourceProvider =
    Provider<ModelParamsSource>((ref) => ModelParamsSource(ref.container));

class ModelParamsSource {
  ModelParams call(ModelUse use);   // resolve + backstopTokens dalla cache di /api/show
  AgentTools tools(ModelProfileId p); // letto alla costruzione del runner
}
```

### Quando vale un cambio

Lunghezze, campionamento, ragionamento, tempo massimo e «Fermati se si ripete» valgono **dalla prossima chiamata al modello**, anche a metà compito: il piede del profilo dice «Valgono dalla prossima chiamata al modello; gli strumenti dal prossimo compito». **Strumenti e mappa** si leggono quando si costruisce il runner, come il catalogo MCP: un catalogo non cambia sotto un agente che lavora.

### Perché si ferma una risposta

`lastFinishReason` vale `stop` · `length` · `time_limit` · `repetition` (gli ultimi due sono dell'app). Un overflow di contesto non è un fine: è `OllamaContextOverflowException` (status 400), che il runner legge come `TransportKind.rejected` e ritaglia a 6 000 come oggi.

### Numeri che restano in `lib/` (solo limiti documentati)

Dopo la migrazione un test di guardia (`no_hardcoded_params_test.dart`) fallisce su ogni `temperature: <numero>` o `maxTokens: <numero>` fuori da questo elenco:

| Numero | Dove | Perché resta |
|---|---|---|
| `ModelProfiles.defaults` | `model_profile.dart` | l'unica tabella dei default, ognuno col commit d'origine in commento |
| `max_tokens: 1`, `temperature: 0` | `probeGeneration` | diagnosi: un token vero |
| `max_tokens: 16`, `reasoning_budget_tokens: 8` | «Prova sul motore» (`param_probe.dart`) | prova del tetto, non della lunghezza |
| i limiti di validazione (64, 256, 30 s, ≤ 4 stop) | `model_profile.dart` | «Intervalli» |
| `turnCap` minimo 6 000, ritaglio 6 000 caratteri | `agentic_runner.dart` | tagli dell'input, non parametri di generazione (`defcc291`) |
| 12 000 / 512 / 256 / 3 | `repetition_guard.dart` | soglie della guardia, documentate lì |
| 262 144 | `ollama_service.dart` | tetto di riserva di Ollama senza `/api/show` |
| contesto 65 536 / 100 000 | `engine_profiles.dart` | fatti di `qwenctl -c` e `ds4-server.sh --ctx`, sostituiti da `/props` `n_ctx` quando risponde |

## Mappatura per backend

### Il motore di un tentativo

`LocalAiPresets.backendForUrl(String url)` (nuovo, accanto a `labelForUrl`) dà `llamacpp` / `ollama` / `ds4` per prefisso e `custom` altrimenti. Il **dialetto** del tentativo è il motore stesso, salvo `custom`, che segue `customDialect`: «llama.cpp» usa la colonna Q, «Ollama» la colonna O, «OpenAI rigido» la colonna P. `contextChars` resta quello di Personalizzato qualunque sia il dialetto.

### Cosa vuol dire «ragionamento» su ogni motore

| | **Qwen (llama.cpp b11081)** | **DS4 (binario del 13 luglio)** | **Ollama 0.40.3 `/v1`** | **Personalizzato «OpenAI rigido»** |
|---|---|---|---|---|
| Default del server | **acceso**, intensità `xhigh` (template) | **acceso**, high | acceso se il modello ha la capacità «thinking» | sconosciuto |
| «Acceso» manda | `chat_template_kwargs.enable_thinking: true` (un booleano JSON: la stringa `"false"` → 400) | niente (ragiona comunque) | niente (ragiona se sa farlo) | niente (scelta mia: un server rigido rifiuterebbe `chat_template_kwargs`) |
| «Spento» manda | `enable_thinking: false` + `reasoning_effort: "none"` (misurato il 20/10) | `reasoning_effort: "none"` + `think: false` ([src]; da provare dal vivo) | `reasoning_effort: "none"` (misurato il 20/10; `think` è ignorato su `/v1`) | `reasoning_effort: "none"`; un 400 che lo nomina → gruppo «pensiero» tolto e ricordato |
| «Predefinito del motore» manda | solo `reasoning_budget_tokens` se lo spazio è limitato | niente | niente | niente |
| Intensità Bassa/Media/Alta | `reasoning_effort: low/medium/high` (high = xhigh); **mai `minimal`/`max`** (500) | **non inviata**, nota «DS4 ragiona sempre ad alta intensità» | `reasoning_effort: low/medium/high`; un modello senza pensiero risponde 400 «does not support thinking» → gruppo «pensiero» tolto e ricordato | `reasoning_effort` (standard OpenAI) |
| Tetto del ragionamento | **`reasoning_budget_tokens`** = lo spazio (+ `reasoning_budget_message`) | nessuno: lo spazio si somma al totale | nessuno: lo stesso | nessuno |
| Campionamento mentre ragiona | rispettato | **sovrascritto** con 1,0 / 1,0 / 0 / 0,05 → «Senza effetto» | rispettato | ? |
| Dove arriva | `reasoning_content` → `<think>` | `reasoning_content` | `reasoning` | l'uno o l'altro |

Con dialetto «llama.cpp» Personalizzato segue la colonna Qwen, con «Ollama» la colonna Ollama.

### La tabella delle capacità

`lib/core/model_params/backend_caps.dart`: **una riga per parametro**; per ogni dialetto una cella `send(key, transform)` · `drop(nota)` · `inert(nota)` · `whenThinkingOff(key, nota)`, più la nota italiana che la UI mostra. I pallini Q·O·D·P sono le celle: pieno = `send`, anello = `drop`/`inert`, mezzo = `whenThinkingOff`.

| Campo (UI) | Q · llamacpp | O · Ollama `/v1` | D · DS4 | P · OpenAI rigido |
|---|---|---|---|---|
| Risposta + Spazio → totale | `max_tokens` | `max_tokens` (mai `max_completion_tokens`: lì è ignorato) | `max_tokens` | `max_tokens` |
| «Nessun limite» | chiave assente → `n_predict -1`, si ferma al contesto dello slot | chiave assente → `num_predict -1`, **non si ferma mai** (tetto di riserva) | chiave assente → 393 216 ridotto a 100 000 − prompt | chiave assente (alcuni server si fermano a 16 o 256: nota) |
| Spazio per ragionare | `reasoning_budget_tokens` | drop «Ollama non ha un tetto per il ragionamento: conta nel totale» | drop «DS4 non ha un tetto per il ragionamento: conta nel totale» | drop |
| Frase alla chiusura | `reasoning_budget_message` | drop | drop | drop |
| Ragionamento / Intensità | sopra | sopra | sopra | sopra |
| Temperatura | `temperature` | `temperature`; null → **Ollama forza 1,0** (nota «Predefinito qui vuol dire 1,0, non il Modelfile») | `temperature`, `whenThinkingOff` «ignorata mentre ragiona» | `temperature` |
| Top-p | `top_p` | `top_p` (null → 1,0 forzato, stessa nota) | `top_p`, `whenThinkingOff` | `top_p` |
| Seme | `seed` | `seed` | `seed` | `seed` |
| Stop | `stop` | `stop` | `stop` | `stop` |
| Penalità presenza / frequenza | send | send | drop «ignorata da DS4» | send |
| Tempo massimo | `t_max_predict_ms` + timer dell'app | timer dell'app | timer dell'app | timer dell'app |
| Fermati se si ripete | app (nessuna chiave) | app | app | app |
| Top-k · Min-p | `top_k` · `min_p` | drop «Ollama `/v1` lo ignora: si imposta nel Modelfile» | `top_k` · `min_p`, `whenThinkingOff` «solo a ragionamento spento» | drop «non inviato: un server OpenAI rigido risponde 400 — mettilo nel JSON extra se lo regge» |
| Typical-p, ripetizione (+ finestra), DRY ×4, XTC ×2, top-n σ, dynatemp ×2, mirostat ×3, ordine dei campionatori | send | drop | drop | drop |
| Tieni in memoria | drop | `keep_alive` | drop | drop |
| JSON extra | unito per ultimo | unito per ultimo | unito per ultimo | unito per ultimo (l'unico modo di mandare estensioni) |
| Contesto per chiamata | non si manda: è il budget d'ingresso dell'agente (`maxContextChars`) | ″ | ″ | ″ |
| **Non esposti, per scelta** | `n` (1), `logprobs`, `logit_bias`, `grammar`/`json_schema`/`response_format` (forma della chiamata, non una manopola; `grammar`+`tools` → 400), `reasoning_format` (il pannello del ragionamento legge `reasoning_content`), `cache_prompt`/`id_slot`/`n_keep`/`n_cache_reuse` (interni del server), `ignore_eos`, `parallel_tool_calls` (il runner esegue in ordine), `adaptive_*`, `min_keep`. Chi li vuole li scrive in «JSON extra», salvo i riservati. | | | |

```dart
// lib/core/model_params/request_mapper.dart
enum ParamGroup { extra, thinking, extensions, tools }   // l'ordine è quello delle rinunce

MappedRequest mapRequest(ModelParams p, Dialect dialect);
class MappedRequest {
  final Map<String, Object> body;                // unito al corpo chat-completions
  final Map<ParamGroup, Set<String>> groups;     // quali chiavi appartengono a quale gruppo
  final List<ParamNote> dropped;                 // «Non inviato» + perché
  final List<ParamNote> inert;                   // «Senza effetto» + perché
  final Duration? appTimeLimit;                  // il timer dell'app
  MappedRequest without(Set<ParamGroup> refused);
}
```

Gruppi: **nucleo** (mai tolto: `model`, `messages`, `stream`, `stream_options`, `max_tokens`, `temperature`, `top_p`, `seed`, `stop`, e le penalità dove il dialetto le ha nel nucleo); **pensiero** (`chat_template_kwargs`, `reasoning_effort`, `think`, `reasoning_budget_tokens`, `reasoning_budget_message`); **estensioni** (ogni altra chiave non OpenAI: `top_k`, `min_p`, `typical_p`, `repeat_*`, `dry_*`, `xtc_*`, `top_n_sigma`, `dynatemp_*`, `mirostat*`, `samplers`, `t_max_predict_ms`, `keep_alive`); **extra** (le chiavi di «JSON extra»); **strumenti** (`tools`, `tool_choice`, aggiunti dal trasporto).

### Invarianti in rete (ognuna un test)

- **I1** Nessun JSON `null` parte mai: null vuol dire chiave assente.
- **I2** `max_tokens` non è mai ≤ 0; «Nessun limite» è sempre la chiave assente.
- **I3** `reasoning_effort` ∈ {`none`, `low`, `medium`, `high`} soltanto; DS4 riceve solo `none`.
- **I4** «OpenAI rigido» riceve solo il nucleo, il gruppo pensiero se l'utente l'ha chiesto, e «JSON extra».
- **I5** «JSON extra» non può impostare `model`, `messages`, `stream`, `stream_options`, `tools`, `tool_choice`, `max_tokens`: il campo dice «"model" è riservata: la decide l'app».
- **I6** Spento manda `reasoning_effort:"none"` su ogni dialetto, più quello del motore (tabella sopra).
- **I7** Ogni valore è nell'intervallo rigido del motore prima di partire (la UI lo garantisce, il mapper rifà il clamp).
- **I8** La mappatura si fa **per tentativo**, col motore e il dialetto di quel tentativo.
- **I9** Le chiavi escono in un ordine fisso (nucleo → campionamento → pensiero → estensioni → extra), così i corpi si confrontano nei test golden.

### Rifiuti: prima si legge il 400

`lib/core/model_params/rejection.dart`, Dart puro:

```dart
sealed class Rejection {}
final class ContextOverflow extends Rejection { final int? promptTokens, contextTokens; }
final class NamedParams extends Rejection { final Set<ParamGroup> groups; final Set<String> keys; }
final class Anonymous extends Rejection {}

/// null se non è un 400/422.
Rejection? classifyRejection({
  required int? status,
  required String body,                           // al massimo 4 KB
  required Map<ParamGroup, Set<String>> sent,     // MappedRequest.groups + strumenti
});
```

1. **Overflow di contesto** (si guarda per primo). Il corpo contiene `exceed_context_size_error`, «exceeds the available context size» (llama-server b11081 [bin]), «Prompt has N tokens, but the configured context size is M tokens» o «prompt exceeds context» (DS4 [bin]), `context_length_exceeded` o «maximum context length» (OpenAI, vLLM). → `ContextOverflow`: **niente tolto, niente ricordato**; il trasporto lancia `OllamaContextOverflowException` (status 400) e il runner ritaglia a 6 000 come oggi. Ollama `/v1` non dà mai questo errore: scorre il contesto in silenzio (Rischi R2).
2. **Il corpo nomina una chiave inviata** (`'repeat_last_n'`, `"enable_thinking"`, `reasoning_effort`, «does not support tools», «does not support thinking», «Unrecognized request argument supplied: top_k»…). → `NamedParams`: si tolgono quei gruppi, si ricordano per `(url, model)`, si riprova lo stesso tentativo. «thinking» nel corpo nomina il gruppo pensiero, «tools» il gruppo strumenti.
3. **400 muto** (il corpo non nomina niente di inviato). → `Anonymous`: si tolgono i gruppi presenti **uno alla volta** nell'ordine *extra → pensiero → estensioni → strumenti* e si riprova, **solo per questa richiesta, senza memoria**. Se passa, la rinuncia vale per quella chiamata; se l'ultimo tentativo fallisce ancora, si lancia il 400 originale (che il runner legge come oggi). L'ordine mette per primo il gruppo che pesa meno: dare la colpa ai `tools` spegne le chiamate native.

Per le richieste in streaming il corpo d'errore è un `ResponseBody` da leggere: il trasporto ne legge al massimo 4 KB con 2 s di tempo (`_errorBody(e)`), poi decide. Ogni rinuncia esce da `OllamaService.onParamsRejected(ParamRejection)` (fuoco-e-dimentica, come `onServed`/`onFailover`) verso `paramsRejectedProvider`, che il profilo e «Avanzato» mostrano: «Qwen ha rifiutato `repeat_last_n` alle 14:32: ora lo omette» oppure «Qwen ha risposto 400 senza dire perché: inviata senza JSON extra, solo questa volta». «Avanzato» ha «Riprova i parametri rifiutati» (`OllamaService.forgetRefusals(url, model)`). Un 500 non è mai un rifiuto.

### Il trasporto (`OllamaService`)

> **Un altro agente sta modificando `ollama_service.dart`.** I task 1 e 3 partono solo dopo il merge di quel lavoro.

- **Firma.** `chat`, `chatStream`, `chatCollected`, `_postStream` prendono `ModelParams params = ModelParams.serverDefaults`. Gli argomenti `temperature` (default 0.7), `maxTokens` e `thinking` restano accettati nel task 3 (tradotti in `ModelParams`) e si **tolgono** nel task 4, quando nessun chiamante li usa più: sparisce anche lo 0.7 nascosto in tre firme. `generateCode` perde il suo `maxTokens = 2000`.
- **Per tentativo.** Dentro il ciclo esistente: `final m = mapRequest(params, dialectFor(url)).without(_refused['$url|$mdl'])`, poi `data: {…nucleo, ...m.body}`. `_noThinkingSwitch` diventa `_refused: Map<String, Set<ParamGroup>>`; `_noNativeTools` resta, e alimenta il gruppo strumenti.
- **Tempo massimo.** Con `params.timeLimit` un `CancelToken` interno è legato a quello del chiamante, e un `Timer` **dall'invio della richiesta** (lettura del prompt compresa: è quello che l'utente aspetta) lo annulla con motivo `time_limit`. Lo stream **finisce normalmente** col testo arrivato e `lastFinishReason = 'time_limit'`; non lancia `OllamaCancelledException` (l'utente non ha annullato; un suo annulla vince sempre). Su Qwen lo stesso tempo parte anche come `t_max_predict_ms`, che il server conta dal primo token e applica **solo dopo un a-capo** (misurato il 22/10: vedi «Esito»), quindi non è lui a garantire il taglio; se Qwen chiude con `length` dopo che il tempo è scaduto e prima del tetto, il fine si riscrive `time_limit`. La `chat` non in streaming (ripiego della chat, architetto, automazioni) non può tenere un testo a metà: lancia `OllamaReplyTimeLimitException` («Tempo massimo per risposta raggiunto»).
- **«Fermati se si ripete».** `lib/core/model_params/repetition_guard.dart`, puro: tiene gli ultimi 12 000 caratteri di risposta **e** ragionamento, nell'ordine d'arrivo; ogni 256 caratteri nuovi guarda gli ultimi 512; se quel tratto compare almeno 3 volte nella finestra la guardia scatta. Un tratto per più di metà spazi o punteggiatura non conta. Allo scatto annulla lo stream (motivo `repetition`), `lastFinishReason = 'repetition'`, il testo arrivato resta. Prende **solo i giri identici**: un giro che parafrasa è il lavoro del tempo massimo. `chatCollected` oggi scarta i delta del ragionamento: la guardia li vede comunque.
- **`chatCollected` registra `finish_reason`** come già `chatStream`: è quello che permette al `truncated` dell'agente di non confrontarsi più con una costante.
- **Tetto di riserva su Ollama.** Senza `max_tokens`, senza tempo massimo, su un tentativo Ollama: si contano i delta (≈ un token ciascuno su Ollama) e oltre `params.backstopTokens` (il contesto del modello da `/api/show` → `OllamaModel.contextLength`, già letto da `ollama_admin.dart`; sconosciuto → 262 144) lo stream si ferma come `length`. Con context shift acceso, una risposta più lunga del suo contesto è un giro per definizione.

## UI Impostazioni → AI

### Dove

Il tab AI guadagna un gruppo, **«PARAMETRI DEL MODELLO»**, fra MODELLI e AGENTI, in entrambe le disposizioni, con sezioni definite una volta come `_AiSection`. Larga: a tutta larghezza sotto le due colonne (l'editor è denso). Stretta: dopo MODELLI; riepilogo ed editor aperti, «Avanzato» chiuso.

File: `lib/features/settings/widgets/ai/model_params/` — `model_params_section.dart` (il gruppo), `param_controls.dart` (`TokenStepper`, `ParamSlider`, `NullableChoice`, `EngineSupportDots`, `DurationChips`, `DimmedWhenIgnored`), `profile_summary.dart`, `profile_editor.dart`, `agent_tools_block.dart`, `engine_advanced.dart`, `request_preview.dart`, `param_probe_panel.dart`. Ogni widget è un `ConsumerWidget` con `SettingsText`/`SettingsSwitchRow`/`SettingsWarning`, `SegmentedButton` come in `autopilot_card.dart`, icone `AppIcons` (Lucide). In Impostazioni non esistono ancora slider né stepper: questi sono i primi, condivisi da tutte le sezioni.

### «Come risponde, uso per uso» (riepilogo, sempre aperto)

Icona `AppIcons.slidersHorizontal`; sottotitolo «Ragionamento, lunghezza e tempo di ogni uso, sul motore che risponde adesso». Una riga per profilo (un tocco la apre nell'editor), con **motore · modello** (dall'instradamento o dall'agente; per Sfondo «per agente»), **ragionamento**, **lunghezza** col totale in token, **≈ durata** sul motore primario — `min(token ÷ tok/s, tempo massimo)`, tok/s dal vivo da `/metrics` di Qwen (`enginesLiveProvider`), altrimenti `EngineProfile.referenceTokPerSec` (nuovo gemello numerico di `referenceSpeed`: Qwen 50, DS4 2,4; Ollama nessuno → solo token) — e **tempo massimo**:

> **Chat** · Qwen (llama.cpp) · ragiona (fino a 8 192) · fino a 16 384 token ≈ 5 min · nessun tempo massimo
> **Ricerca** · ragionamento spento (acceso nel testo proposto) · 600 / 400 / 3 000 + 4 096 token · ricerca entro 15 min
> **Agente** · DeepSeek (DS4) · ragiona · fino a 16 384 token ≈ 1 h 54 min ⚠

Con «Nessun limite» si mostra il tetto del server: «fino al contesto (~65 000) ≈ 22 min» su Qwen, «fino al contesto (~100 000) ≈ 11 h 34 min» su DS4, «nessun tetto: si ferma col tempo massimo o se si ripete» su Ollama. ⚠ sopra i 30 minuti.

### «Profilo: <nome>» (l'editor)

- **Testata.** `SegmentedButton` «Chat · Agente · Sfondo e team · Ricerca · Strumenti rapidi», la descrizione del profilo, e le azioni **«Ripristina»** (`AppIcons.replay`), **«Senza limiti»**, **«Applica: Preciso · Creativo»**.
  - Chat: «Le risposte che leggi nella chat. Con un'immagine allegata risponde il modello per le immagini di Ollama, con questi stessi parametri.»
  - Agente: «Ogni passo della modalità Agente e Piano: una chiamata a uno strumento, un file scritto, un «fatto».»
  - Sfondo e team: «I compiti in sfondo: i passi degli agenti, il pianificatore che decide se serve un team, la sintesi finale. Chi risponde lo scegli in «Modelli per agente».»
  - Ricerca: «Approfondisci: le domande, una nota per ogni pagina letta, il testo proposto.»
  - Strumenti rapidi: «Risposte brevi che aspetti davanti a uno spinner: «Proponi un piano» nel nuovo progetto e l'assistente delle automazioni.»
- **Blocco «Ragionamento».** `NullableChoice` «Predefinito del motore · Acceso · Spento», con l'aiuto per stato (Acceso: «Il modello pensa prima di rispondere. Il pensiero si legge nel pannello del ragionamento e conta nei token.»; Spento: «Risponde subito: per risposte brevi e letterali (JSON, elenchi) è più veloce e non resta vuoto.»; Predefinito: «Decide il motore: Qwen e DS4 ragionano, Ollama solo con i modelli che lo sanno fare.»; in Ricerca il testo di «Ricerca e thinking»). «Intensità» «Predefinita · Bassa · Media · Alta» se non Spento (pallino D ad anello). «Spazio per ragionare» `TokenStepper` + «Nessun limite»: «Si aggiunge alla risposta. Qwen chiude il ragionamento a questo punto e risponde; DS4 e Ollama non hanno un tetto per il ragionamento: lì conta solo il totale.»
- **Blocco «Chiamate».** Una riga per chiamata del profilo: nome, «Risposta» `TokenStepper` + «Nessun limite», «Temperatura» `ParamSlider` + «Predefinito del server», nei profili a più chiamate «Ragionamento: come il profilo ▾». Sotto ogni riga il totale: «Tetto totale 16 384 token · ≈ 5 min su Qwen · ≈ 1 h 54 min su DS4».
- **Blocco «Tempo e protezioni».** «Tempo massimo per risposta» `DurationChips`: «Conta dall'invio. Oltre questo tempo la risposta si ferma e tieni quello che è arrivato. Su Qwen lo applica anche il server, ma solo dopo un a-capo: è l'app a fermare la risposta, e Qwen libera subito la GPU.» «Fermati se si ripete» `SettingsSwitchRow`: «Se il modello riscrive lo stesso pezzo di testo, ragionamento compreso, l'app interrompe la risposta e te lo dice. Prende solo le ripetizioni identiche: per i giri che cambiano parole serve il tempo massimo.» Ricerca aggiunge «Tempo massimo per tutta la ricerca». Avvisi W1–W3, W7 qui.
- **Blocco «Campionamento»** (chiuso): Top-p, Seme (+ «Casuale»), Penalità di presenza, di frequenza, Parole di stop. Ogni campo ha i suoi pallini Q·O·D·P e, se il motore attivo lo ignora, l'opacità 0,55 e «Il motore attivo (Ollama) lo ignora».
- **Solo Chat**: «Messaggi ricordati»: «Quanti messaggi della conversazione il modello rilegge a ogni risposta. Di più: risponde con più contesto e legge più a lungo.»
- **Agente / Sfondo e team**: il blocco «Strumenti» (sotto).
- **Piede.** «Valgono dalla prossima chiamata al modello; gli strumenti dal prossimo compito.» Poi «Anteprima della richiesta» e «Prova sul motore».

**«Ripristina»** rimette i default del profilo subito, con SnackBar «Profilo Chat ripristinato · Annulla». **«Senza limiti»** porta ogni «Risposta» e lo «Spazio per ragionare» del profilo a «Nessun limite»; se il tempo massimo è «Nessuno» propone, in una conferma in linea, il tempo suggerito (Chat 30 min, Agente 30 min, Sfondo 60 min, Ricerca 10 min per chiamata, Strumenti rapidi 2 min): «Senza un tempo massimo, su Ollama una risposta in loop che cambia parole non si ferma mai. Metto 30 min?» [Metti 30 min] [Nessun tempo]. **«Preciso»** scrive una volta temperatura 0,2 su ogni riga, top-p 0,9, penalità 0; **«Creativo»** temperatura 0,9, top-p 0,95, presenza 0,3; entrambi con «Annulla» e senza legame successivo: dopo, i campi sono dell'utente.

### Blocco «Strumenti» (Agente, Sfondo e team)

| Interruttore | Default | Aiuto |
|---|---|---|
| «Chiamate native agli strumenti» (`nativeToolCalls`) | acceso | «Il modello chiama gli strumenti nel formato del server. Spento: solo i blocchi di testo, per un modello che li chiama male.» |
| «Mappa del codice nel contesto» (`brief`) | **acceso** | «Al posto dell'elenco dei file l'agente legge la mappa del progetto. Misurato il 13/10 su Qwen 27B, 5 prove: su T2 meno turni (6 contro 8) a tempo pari, ma su T3 più turni (8 contro 5, 2 prove) e su T1, con lo strumento, più lento (57 s contro 40 s). Acceso perché hai chiesto gli strumenti avanzati: spegnilo se preferisci la velocità.» |
| «Strumento code_map» (`tool`, richiede la mappa) | **acceso** | «L'agente chiede chi usa un file e cosa espone. Misurato, 5 prove: su T2 completa la lista 1,0 contro 0,6 della sola mappa, ma in 156 s contro 118 s; su T3 1,0 contro 0,5 (2 prove).» |
| «Note API automatiche» (`api`) | spento | «Misurato, 5 prove: rallenta, su T1 187 s contro 57 s, senza leggere meno all'inizio.» |
| «Il pianificatore legge la mappa» (`plannerMap`, solo Sfondo) | acceso | «Acceso dal 13/10; non rimisurato con 5 prove.» |

Piede: «Gli strumenti del server llama.cpp (--tools, --agent) non si accendono da qui: eseguirebbero comandi fuori dal controllo dei comandi dell'app.» I numeri sono di F7 §15.9 (n = 5) e solo quelli: le cifre di §15.7 (n = 3) sono superate e non si citano. Esporre questi interruttori **rovescia F7 D11** («nessun interruttore in Impostazioni»): il costo ora è misurato e l'utente lo chiede; la spec F7 riceve una nota sotto D11 (task 8).

### «Avanzato per motore» (chiuso)

Sottotitolo: «Campionatori e opzioni che solo un motore capisce. Valgono per ogni uso su quel motore.» `SegmentedButton` «Qwen (llama.cpp) · DS4 · Ollama · Personalizzato», aperto sul motore in uso. In fondo a ogni motore: i rifiuti recenti da `paramsRejectedProvider` e «Riprova i parametri rifiutati».

- **Qwen**: Top-k (0 = spento), Min-p, Typical-p, Penalità di ripetizione, Finestra della penalità, DRY (4), XTC (2), Top-n σ, Dynatemp (2), Mirostat (3), Ordine dei campionatori, Frase alla chiusura del ragionamento, Contesto per chiamata (agente), JSON extra. Nota: «Lasciati su «Predefinito del server», valgono quelli scritti nel modello (GGUF: temperatura 1,0, top-k 20, top-p 0,95).» Quando `GET :8081/props` risponde, i default veri si leggono da lì (nessuna GPU).
- **DS4**: Top-k e Min-p col chip «solo a ragionamento spento», Contesto per chiamata, JSON extra. Nota: «Con il ragionamento acceso DS4 usa sempre temperatura 1,0, top-p 1,0, top-k 0, min-p 0,05 (binario del 13 luglio). Non conosce penalità né risposte JSON vincolate.»
- **Ollama**: «Tieni in memoria» «Predefinito (5 min) · Scarica subito · 30 min · 1 h · Sempre» (W5 su Sempre); «Contesto del modello: non si imposta da qui» in sola lettura, col valore in uso quando `/api/ps` lo riporta e i due modi per cambiarlo, copiabili (`PARAMETER num_ctx` in un Modelfile, o `OLLAMA_CONTEXT_LENGTH` con `systemctl edit ollama`), che l'app non esegue mai; Contesto per chiamata; JSON extra. Nota: «Su Ollama «Predefinito del server» per temperatura e top-p vuol dire 1,0: Ollama lo forza quando manca, e il Modelfile non conta. Top-k, min-p e ripetizione da qui non arrivano: si impostano nel Modelfile.»
- **Personalizzato**: «Il server parla» «OpenAI rigido · llama.cpp · Ollama». Con «OpenAI rigido»: «Un server OpenAI rigido rifiuta le chiavi che non conosce, quindi qui partono solo quelle standard. Le estensioni del tuo server vanno in «JSON extra».» Con gli altri due appaiono i campi di quel motore. Più JSON extra, Contesto per chiamata e la nota «Alcuni server, se manca la lunghezza, si fermano a 16 o 256 token: se le risposte arrivano troncate, togli «Nessun limite».»

«JSON extra» si controlla all'uscita dal campo: «Deve essere un oggetto JSON, per esempio {"top_k": 40}»; «"model" è riservata: la decide l'app»; «Fino a 4 KB».

### «Anteprima della richiesta»

`AppIcons.fileCode`, gratis, mai sulla GPU. Per il profilo e la chiamata scelti, schede «Qwen · Ollama · DS4 · Personalizzato» con «attivo» sul motore primario e «riserva» sull'altro: il JSON esatto (`mapRequest(...).body`, chiavi nell'ordine I9) in monospazio, con `messages` ripiegato in `["…"]` e `tools` in `["… 23 strumenti"]`, e «Copia». Sotto, **«Non inviato»** («top_k, min_p — Ollama `/v1` li ignora: si impostano nel Modelfile») e **«Senza effetto»** («temperatura 0,7 — DS4 col ragionamento acceso usa 1,0»), più la parte dell'app («Tempo massimo: 30 min, timer dell'app · Fermati se si ripete: sì»). Con «Nessun limite» si vede l'assenza di `max_tokens` con la nota «niente max_tokens: si ferma al contesto del server».

### «Prova sul motore»

`lib/core/model_params/param_probe.dart` (puro, con un Dio iniettato) + `param_probe_panel.dart`. Una chiamata vera, mai automatica, `AppIcons.flaskConical`.

1. **GPU.** Aspetta `InferenceGate.whenIdle` («In coda: la GPU sta rispondendo a un'altra richiesta», con Annulla), poi tiene il gate. Tempo 120 s, 5 min su DS4 («a cache fredda DS4 legge i pesi dal disco»). Il bottone è spento, col motivo, mentre un compito dell'agente tiene la GPU.
2. **Richiesta.** Il corpo mappato del profilo e della chiamata per il motore della scheda, `stream: false`, nessuno strumento, `max_tokens: 16` al posto della lunghezza e, su Qwen a ragionamento non spento, `reasoning_budget_tokens: 8`. Un solo messaggio: «Conta da 1 a 40, separando i numeri con una virgola.» Serve più di 16 token: un tetto rispettato deve finire con `length`.
3. **Lettura** (solo quello che si osserva davvero): su ogni motore stato HTTP e tempo, `usage.completion_tokens`, `finish_reason`, se è arrivato ragionamento, il corpo d'errore su 4xx/5xx (`_shortBody`, 200 caratteri) e le rinunce di D10; **Qwen**: `GET /slots` (attivo per default su b11081 [bin]), lo slot con `id_task` più alto [inf], i suoi `params` confrontati con quanto inviato (temperatura, top_k, top_p, min_p, typical_p, penalità, dry_*, xtc_*, `n_predict` = 16, seed); **Ollama**: `GET /api/ps` (contesto del modello caricato [inf: nome del campo da verificare]) e `POST /api/show` (capacità «thinking»); **DS4 / Personalizzato «OpenAI rigido»**: niente oltre la risposta, e il pannello lo dice.
4. **Esiti**, una riga ciascuno, ✓ / ✗ / «non verificabile»:
   - «Lunghezza: rispettata — 16 token, fermata per limite» · «ignorata — 37 token» · «non riportata dal server».
   - «Ragionamento: spento come chiesto» · «chiesto spento, ma ha ragionato: questo motore ignora l'interruttore» · «chiuso dopo 8 token, come chiesto» (Qwen) · «acceso: 16 token di pensiero e nessuna risposta, normale con 16 token».
   - Qwen: «temperatura 0,10 ✓ · top_k 20 ✓ · min_p 0,05 ✓ · …» oppure «top_k: inviato 20, il server usa 40 ✗». **Queste righe escono solo dopo che il task 8 ha registrato una risposta vera di `/slots` come fixture** (`kSlotsReadBackVerified`); fino ad allora: «Parametri: non verificabile (lettura di /slots non ancora provata)».
   - Ollama: «Contesto in uso: 4 096 token. Il budget di input dell'agente è 24 000 caratteri (≈ 6 000 token): oltre il contesto Ollama scorre e perde l'inizio.»
   - DS4: «DS4 non riporta i parametri: vale la tabella. Col ragionamento acceso temperatura e top-p sono senza effetto.» Personalizzato «OpenAI rigido»: «non verificabile: il server non riporta i parametri».
   - La richiesta intera, sotto «Inviato» (ripiegata).

`probeGeneration` (1 token, senza gate, usato da Instradamento) resta com'è.

### Le parole per le fermate che ora decide l'utente

| Fine | Testo in chat |
|---|---|
| `length` con un totale limitato | «*Risposta troncata: ha raggiunto il limite di 16 384 token del profilo Chat. Scrivi «continua» per il resto, o alza la lunghezza in Impostazioni → AI.*» |
| `length` con «Nessun limite» | «*Risposta troncata: ha riempito il contesto del motore. Scrivi «continua» per il resto.*» |
| `time_limit` | «*Risposta fermata dopo 30 min (tempo massimo del profilo Chat). Scrivi «continua» per il resto.*» |
| `repetition` | «*Fermata: stava ripetendo lo stesso testo. Riprova, o riformula la domanda.*» |

L'agente tratta `length`, `time_limit` e `repetition` come `truncated`: la spinta esistente, al massimo due volte, vale per tutti e tre.

## Ricerca e thinking

- **Il bisogno** (misurato su Qwen il 20/10, Esito della spec della ricerca): col ragionamento acceso la chiamata delle domande restituiva 600 token di `reasoning_content` e una risposta vuota, e così ogni nota; spento, la ricerca dal vivo ha dato una proposta in 41 s con 3 fonti e 0 risposte vuote.
- **La scelta.** Il profilo Ricerca parte con «Ragionamento» **Spento**. Sotto l'interruttore, sempre visibile:

  > «Spento di proposito: il 20/10 su Qwen il ragionamento si mangiava tutti i 600 token delle domande e ogni nota, e la ricerca finiva senza fonti. Se lo accendi si aggiunge lo spazio per ragionare qui sotto, e la ricerca dura di più.»

- **In due posti, un campo solo.** La sezione «Ricerca» di AGENTI (SearXNG / NotebookLM) guadagna l'interruttore **«Lascia ragionare il modello durante la ricerca»**, spento: «Spento, il modello risponde subito: la ricerca chiede risposte brevi e letterali (JSON, elenchi). Acceso, si aggiunge lo spazio per ragionare e la ricerca dura di più.» Scrive `profiles[research].thinking` (Acceso ↔ `on`, Spento ↔ `off`), lo stesso campo dell'editor, più un collegamento «Lunghezze e tempi della ricerca: in Parametri del modello → Ricerca». Se una riga ha un suo ragionamento diverso, l'interruttore lo dice («acceso nel testo proposto») e resta sul valore del profilo.
- **Per chiamata.** Ogni riga («Domande», «Note», «Testo proposto») ha «Ragionamento: come il profilo · Acceso · Spento». Un'impostazione naturale è il ragionamento acceso solo sul «Testo proposto»: una chiamata che ragiona invece di otto.
- **DS4.** Spento su DS4 manda `reasoning_effort: "none"` + `think: false` [src]: la correzione del 20/10 non è stata provata su DS4 (era spento). Da provare dal vivo al task 8; fino ad allora la rete di sicurezza qui sotto copre un DS4 che ragionasse comunque.
- **Codice.** In `gatedResearchLlm` il `thinking: false` scritto diventa `params`. Il typedef `ResearchLlm` prende `{required ModelParams params, CancellationSignal? signal}`. `_ask(run, prompt, use)` risolve i parametri dell'uso e, su `ResearchOutOfTokens`, riprova una volta con `params.doubled()`: la rete «raddoppia e avvisa» resta, perché serve ancora per un server che ignora l'interruttore. **Con «Nessun limite» non c'è niente da raddoppiare**: l'avviso arriva senza ripetere la chiamata. `totalCeiling` diventa `researchCeiling` del profilo, perché col ragionamento acceso è il limite che morde per primo; W7 avvisa prima che succeda.
- **La forma resta.** 120 s di silenzio per chiamata, 3 domande, 4 ricerche, 6 fonti, 6 000/800 caratteri: sono la forma di una ricerca, non parametri del modello.

> I file della ricerca (`research_pipeline.dart`, `research_controller.dart`) li sta modificando l'agente parallelo: il task 5 aspetta il merge di quel lavoro.

## Migrazione

### Chiamata per chiamata

| Oggi | Dove | Dopo |
|---|---|---|
| `kChatReplyMaxTokens` = 16 384 | `ai_chat_controller.dart` r. 473, 3026, 3051 | `source(ModelUse.chatReply)`; il testo del troncamento usa il totale risolto; la costante sparisce |
| ripiego `chat(...)` senza tetto | `ai_chat_controller.dart` r. 3102 | gli stessi `params` (C1) |
| `kAgentReplyMaxTokens` = 16 384, `truncated: completion ≥ cap` | `ai_chat_controller.dart` r. 468, 539, 563 | `buildOllamaChat(ollama, params: () => source(use), …)`; `truncated` = `lastFinishReason ∈ {length, time_limit, repetition}`, o completion ≥ `params.maxTokens` se il motore non dice il fine; la costante sparisce |
| `buildAgenticRunner` (primo piano e sfondo) | `ai_chat_controller.dart` r. 270 | nuovo `required ModelUse use`: `agentStep` da `agentRunnerProvider`, `backgroundStep` da `background_agents_provider.dart`; `maxContextChars` = `engines[backendForUrl(ollama.baseUrl)].contextChars` (sparisce `LocalAiPresets.contextBudgetChars`); le funzioni dalla mappa da `tools.toFeatures()` |
| pianificatore e sintesi a 16 384 | `background_agents_provider.dart` r. 199–206 | `buildOllamaChat(…, withTools:false, params: () => source(teamPlanner))`, e `teamSynthesis` per la sintesi (le due chat si separano) |
| `ServerLogDigest.replyCap` = 16 384 | `server_log_digest.dart` r. 36, 310 | `hitCap` = `generated ∈ caps`, `caps` = ogni totale limitato dei profili correnti, passato da fuori; il test confronta con `ModelProfiles.defaults` |
| ricerca 0,2/600 · 0,1/400 · 0,3/3 000, `thinking:false`, 15 min | `research_pipeline.dart`, `research_controller.dart` | «Ricerca e thinking» |
| architetto 0,2 / 4 096, timer di 90 s | `project_architect.dart` r. 286–303 | `ProjectArchitect(ollama:, params:)` da `step_idea.dart`; il timer è `params.timeLimit` (`OllamaReplyTimeLimitException` → «nessuna risposta» come oggi) |
| automazioni 0,3/0,5/0,1/0,2 · 2 000 | `automation_assistant_service.dart` | `source(automationAssistant)`; i quattro metodi morti prendono la stessa riga |
| `temperature = 0.7` ×3, `generateCode maxTokens = 2000` | `ollama_service.dart` | tolti |
| `contextBudgetChars` 120 000 / 24 000 per URL | `local_ai_presets.dart` r. 225 | `EngineTuning.contextChars`, per motore invece che per URL |
| cronologia della chat 10 messaggi | `ai_chat_controller.dart` `_buildChatHistory` | `historyMessages` di Chat |
| `CodeMapFeatures.shipped`, provider costante | `code_map_providers.dart` r. 31 | `codeMapFeaturesProvider` legge `tools.toFeatures()` dei profili Agente/Sfondo; `shipped` resta la fonte del default fino al task 8 |

### Le impostazioni

`modelProfiles` assente → `ModelProfiles.defaults`, uguale a oggi salvo i cambi sotto. Nessuna migrazione di dati: nessun parametro esisteva. Le chiavi sconosciute di ogni livello si conservano (D15); una build precedente a questa, che non conosce `modelProfiles`, lo perde al suo prossimo salvataggio (Rischi R13).

### Test di parità

`test/core/model_params/defaults_parity_test.dart` scrive la tabella di oggi: uso → (temperatura, totale, interruttore del pensiero, funzioni della mappa). Afferma che `resolveModelParams(ModelProfiles.defaults, use)` dà esattamente quei valori, salvo i cambi deliberati, fissati ai valori nuovi. Un default che cambia in futuro deve modificare questo test apposta.

### I cambi deliberati

- **C1.** Il ripiego non in streaming della chat ha il tetto dello stream (oggi senza tetto, l'incoerenza di call-sites #2).
- **C2.** Su Qwen il ragionamento si **chiude a 8 192** dei 16 384 (`reasoning_budget_tokens`) in Chat, Agente e Sfondo; a 2 048 in Strumenti rapidi. I totali non cambiano su nessun motore. Oggi un giro di ragionamento può prendersi tutti i 16 384 e lasciare la risposta vuota (lo stop a 16 384 token dopo 348 s nel log); dopo, la risposta ha sempre almeno la sua metà. Chat e Agente mandano anche `enable_thinking: true`, con lo stesso effetto del template di oggi.
- **C3.** «Automazioni» passa da 2 000 a 3 072 (1 024 + 2 048 per ragionare) e prende i 90 s del profilo: oggi non ha tempo e può aspettare DS4 per sempre con uno spinner.
- **C4.** «Fermati se si ripete» acceso ovunque: un giro identico si ferma prima dei 16 384 token.
- **C5.** Un overflow di contesto non spegne più chiamate native né interruttori del pensiero per la sessione (task 1). Un 400 muto non si ricorda più.
- **C6.** Mappa nel contesto e strumento `code_map` accesi in Agente e Sfondo (task 8, un commit di default con i numeri di §15.9 nel messaggio).

## Test

**Puri** (`test/core/model_params/`):

- `rejection_test.dart`: ogni messaggio d'overflow [bin] (llama-server b11081 in JSON con `exceed_context_size_error`, DS4 «Prompt has … configured context size …», «prompt exceeds context», OpenAI `context_length_exceeded`, vLLM «maximum context length») → `ContextOverflow` con i token letti quando ci sono; chiavi nominate → i gruppi giusti («Field 'repeat_last_n'», «invalid type for "enable_thinking"», «does not support tools», «does not support thinking», «Unrecognized request argument supplied: top_k»); un nome che non è stato inviato non conta; corpo vuoto o generico → `Anonymous`; 500, 404, 503 → null.
- `model_profiles_json_test.dart`: andata e ritorno; `modelProfiles` assente → `defaults`; `"unlimited"`, `"none"`, `"server"` ↔ i loro valori; `null`, chiave assente, numero negativo o tipo sbagliato → il default, **mai** illimitato né «Nessuno»; fuori intervallo → il default; usi o profili sconosciuti ignorati senza perdere gli altri; `codeMapTool` senza `codeMapBrief` → falso; campi sul profilo sbagliato tolti; un profilo corrotto non costa gli altri; **`unknown` a ogni livello si riscrive identico**.
- `defaults_parity_test.dart`: sopra.
- `model_params_resolver_test.dart`: ogni `ModelUse` passa dal suo profilo; il ragionamento della riga vince su quello del profilo; l'aritmetica di D2 (spento → la sola risposta; uno illimitato → null; altrimenti la somma; «Predefinito» porta il budget); `doubled()` (null resta null); `serverDefaults` non manda niente.
- `request_mapper_test.dart`, a tabella: **ogni riga della tabella delle capacità × i quattro dialetti** (chiave, valore, nota di «Non inviato» o di «Senza effetto»); I1–I9 come proprietà su `ModelParams` generati; «JSON extra» non scavalca le chiavi riservate; `t_max_predict_ms` solo su Qwen; `reasoning_budget_tokens` solo con ragionamento ≠ spento e spazio limitato; DS4 non riceve mai un'intensità; Spento manda il dialetto di ogni motore; Personalizzato segue `customDialect`; `groups` assegna ogni chiave a un solo gruppo; `without` toglie esattamente i gruppi.
- `backend_caps_test.dart`: ogni campo della UI ha una riga, ogni riga ha una nota italiana per ogni dialetto che la toglie o la rende senza effetto (è quello che tiene UI e rete allineate).
- `repetition_guard_test.dart`: un tratto di 512 ripetuto 3 volte scatta; 2 volte no; un tratto per più di metà spazi o punteggiatura no; ragionamento e risposta si sommano; una risposta lunga e varia di 100 000 caratteri non scatta mai.
- `gpu_time_estimate_test.dart`: `min(token ÷ tok/s, tempo massimo)`; «Nessun limite» usa il contesto; Ollama senza velocità → solo token.
- `no_hardcoded_params_test.dart` (guardia, come `runner_ui_thread_policy_test.dart`): cerca in `lib/**.dart` `temperature:\s*\d` e `maxTokens:\s*\d` fuori dall'elenco dei numeri ammessi.

**Trasporto** (`test/core/services/`, con l'adattatore finto di `ollama_service_thinking_test.dart`):

- `ollama_service_rejection_test.dart` (task 1): un overflow con interruttori e `tools` nel corpo → `OllamaContextOverflowException`, **nessuna** memoria, la chiamata dopo manda ancora `tools` e interruttori; «does not support tools» → memoria strumenti come oggi; 400 muto → tolti in ordine per questa richiesta, la chiamata dopo li rimanda; il corpo d'errore di una richiesta in streaming si legge; il runner su `OllamaContextOverflowException` riprova con 6 000 caratteri (`agentic_runner_overflow_test.dart`).
- `ollama_service_params_test.dart`: il corpo si mappa per tentativo (un Qwen primario che non si connette, poi la riserva Ollama riceve il corpo Ollama, senza `top_k` né `reasoning_budget_tokens`); `baseUrlOverride` della visione mappato come Ollama; l'ordine delle rinunce extra → pensiero → estensioni → strumenti; `onParamsRejected` chiamato a ogni rinuncia; `forgetRefusals`; il tempo massimo (lo stream finisce col testo arrivato, `time_limit`, nessuna eccezione, l'annulla del chiamante vince ancora; Qwen `length` dopo la scadenza → `time_limit`; `chat` → `OllamaReplyTimeLimitException`); la guardia (`repetition`, testo tenuto, vede anche il ragionamento in `chatCollected`); `chatCollected` imposta `lastFinishReason`; il tetto di riserva su Ollama.

**Chiamate**: `ai_chat_controller_test.dart` si aspetta `resolveModelParams(defaults, chatReply).maxTokens`; un test di testo per ognuno dei quattro fini; `server_log_digest_test.dart` prende `caps` dai profili; l'architetto prende il tempo dal profilo; `research_controller_test.dart` / `research_pipeline_test.dart` (task 5): `thinking` dal profilo, la riga che lo cambia, il raddoppio, «Nessun limite» senza raddoppio, il tetto dal profilo; `code_map_wiring_test.dart`: le funzioni dal profilo. I finti client che sovrascrivono `chat`/`chatStream`/`chatCollected` (≈ 15 file, lo stesso insieme che `b5e678f8` toccò) passano a `ModelParams params`: un cambio meccanico.

**Widget** (`test/features/settings/model_params_section_test.dart`, più `ai_services_tab_test.dart` e `research_section_test.dart`): il riepilogo con cinque righe e la stima per motore (`enginesLiveProvider` finto); Ricerca Spento col testo della misura, Acceso → «Spazio per ragionare», su DS4 W1; l'interruttore della sezione «Ricerca» e quello dell'editor scrivono lo stesso campo; «Nessun limite» → `TokenLimit.unlimited` e l'anteprima perde `max_tokens`; W2 e W3; «Senza limiti» propone il tempo; «Ripristina» e Annulla; «Preciso»/«Creativo» riempiono una volta; pallini Q·O·D·P e campo attenuato a 0,55 col motore attivo che lo ignora, ancora modificabile; «Non inviato» e «Senza effetto» nell'anteprima; i limiti (lo stepper non scende sotto 64, più di 4 stop rifiutati); «JSON extra» rifiuta `model`; il dialetto di Personalizzato cambia i campi; «Prova» aspetta un gate occupato (finto `InferenceGate`), mostra gli esiti di un client finto, e senza `kSlotsReadBackVerified` dice «non verificabile»; i cambi passano da `extendedSettingsProvider` (storage finto) e sopravvivono a una rilettura; entrambe le disposizioni hanno il gruppo; resa a 1280×720 e 760 di larghezza (`test/zz_render` locale, come nella spec del 12/10); il `select` del client non include `modelProfiles` (R8).

**Copertura**: ≥ 80 % (niente auth né pagamenti). Classificatore, mapper e resolver puntano al 100 %: sono il confine di sicurezza di quello che arriva al server.

### Da verificare a GPU libera (task 8, mai accanto a un controllo in corso)

> Fatto il 2026-10-22 per Qwen e Ollama; i risultati, voce per voce, sono in «Esito». DS4 non era acceso: le sue voci restano da fare, coi comandi scritti là.

- `GET :8081/props` → `default_generation_settings` (temp, top-k, top-p, min-p veri) e `n_ctx`: alimentano la nota «Predefinito» di Qwen e W4.
- `GET :8081/slots` dopo una «Prova»: la forma di `params`, registrata come fixture; solo allora `kSlotsReadBackVerified = true`.
- Qwen: `reasoning_budget_tokens` in streaming con la bozza MTP; `reasoning_budget_message` arriva prima di `</think>`?; `t_max_predict_ms` e il `finish_reason` che dà; un overflow vero e il suo corpo.
- DS4 (binario vivo): `reasoning_effort:"none"` + `think:false` spengono davvero il ragionamento; **smette di generare quando il client chiude?** (R9); lo stato di un numero JSON `null`; il corpo di «Prompt has …».
- Ollama: `/api/ps` riporta il contesto per modello caricato?; `keep_alive` su `/v1`; `reasoning_effort: low/medium/high` su `qwen3:32b`; il 400 su un modello senza pensiero e il suo testo.
- La «Prova» da capo a fondo su ogni motore, dal tab vero, in un'istanza separata.

## Rischi

| # | Rischio | Mitigazione |
|---|---|---|
| R1 | **Il tempo di GPU esplode: «Nessun limite» + ragionamento.** DS4 100 000 token ≈ 11 h 34 min; Qwen 65 000 ≈ 22 min; Ollama senza fine. Coda seriale e ricerca aspettano. | Default = i totali di oggi (D5); il budget del ragionamento su Qwen (C2); tempo massimo per profilo, lato app e `t_max_predict_ms`; «Fermati se si ripete» acceso; il tetto di riserva su Ollama; «≈ durata» su ogni lunghezza e ⚠ oltre 30 min; «Senza limiti» propone un tempo; W2/W3; i tetti dell'autopilota per compito; Ferma. **Resta**: un giro che parafrasa su Ollama, con tempo «Nessuno» e un compito senza autopilota, tiene la GPU finché non si preme Ferma — W2 lo dice. |
| R2 | **Ollama ignora `num_ctx` su `/v1`** (e top-k, min-p, ripetizione); il suo contesto su questa macchina non è impostato: un prompt più lungo si taglia in silenzio, senza 400. | «Contesto del modello» in sola lettura col valore vero (`/api/ps`, da verificare), i due modi copiabili per cambiarlo, «Contesto per chiamata» a 24 000 caratteri (≈ 6K token, come oggi). L'endpoint nativo `/api/chat` è fuori scopo. |
| R3 | **Il binario vivo di DS4**: `max_tokens ≤ 0` → zero token; un'intensità sconosciuta → 400 muto («invalid JSON request»); un numero `null` → 400 [inf]; `chat_template_kwargs` ignorato; campionamento sovrascritto mentre ragiona. Se qualcuno ricollega `ds4-server` da HEAD, le righe cambiano. | I1–I3; DS4 riceve solo `none`; le note «Senza effetto»; le righe DS4 di `backend_caps.dart` portano `// binario 03967ef (13 lug)` e un test, così un ricollegamento è una riga e un test. |
| R4 | Ollama: `temperature`/`top_p` mancanti → **1,0 forzato**, non il Modelfile. | I default mandano 0,7 come oggi; la nota su «Predefinito del server». |
| R5 | Ollama + un modello senza pensiero + un'intensità → 400 «does not support thinking»: si toglie il gruppo pensiero per quel `(url, model)`, Spento compreso. | Accettabile e già vero: a un modello senza pensiero non serve Spento. Lo si vede in `paramsRejectedProvider`. |
| R6 | Un `raise_exception` del template Qwen (`minimal`/`max`) è un **500**, non un 400. | Mai offerti né inviati (I3), con un test. |
| R7 | Limiti rigidi di llama.cpp → 400 (`repeat_last_n -1`, `dry_penalty_last_n < 0`, `n > 4`, voce sconosciuta in `samplers`). | Intervalli della UI, clamp del mapper (I7), il percorso dei rifiuti nominati come ultima rete, visibile. |
| R8 | **Tempeste di ricostruzione**: uno slider nel `select` del client ricostruirebbe `llmClientForAgentProvider` → `agentRunnerProvider` → la chat, e staccherebbe un compito in corso. | I parametri non stanno mai nel client: si leggono per chiamata da `ModelParamsSource` (il container); gli strumenti alla costruzione del runner. Un test afferma che il `select` del client esclude `modelProfiles`. |
| R9 | **DS4 smette di generare quando il client chiude?** Se no, tempo massimo, guardia e Ferma lasciano la GPU occupata e la chiamata dopo aspetta l'unica sessione di DS4. | Da verificare (task 8). Se non smette, la nota di DS4 sul tempo massimo dice «DS4 continua a generare finché non finisce: fermalo dal motore», e il riepilogo lo segnala. |
| R10 | La ricerca col ragionamento acceso supera i suoi 15 minuti. | Il tetto è nel profilo, accanto all'interruttore; W7 lo stima prima. |
| R11 | Architetto e automazioni **senza gate**: con ragionamento e budget più grandi possono scontrarsi con una chiamata in sfondo. | Fuori scopo (D20), PR a parte; i 90 s li limitano intanto. |
| R12 | Modifiche parallele: un altro agente sta toccando `ollama_service.dart` e i file della ricerca. | I task 1, 3 e 5 partono solo dopo il merge di quel lavoro; i task 2 e 6 non toccano quei file. |
| R13 | Una build *precedente a questa* legge le impostazioni e perde `modelProfiles` al suo salvataggio (la convenzione di `toJson`). | Accettato, come per ogni campo nuovo: i default sono quelli di oggi, si perdono solo le modifiche dell'utente. Da questa build in poi i campi sconosciuti si conservano (D15). |
| R14 | Il pool KV condiviso di llama.cpp (4 slot, `kv_unified`, 65 536 in tutto): una risposta illimitata può stringere le sonde accanto. | Una inferenza per volta è la regola; le sonde sono 1 token. Nessun cambio. |
| R15 | Un Personalizzato con un default basso di `max_tokens` quando manca [inf]. | La nota in Avanzato → Personalizzato; il testo del troncamento rimanda all'impostazione. |
| R16 | **Falsi positivi della guardia**: un file generato con blocchi lunghi identici (tre copie esatte di 512 caratteri). | Soglie alte (512 × 3 in 12 000), tratti di soli spazi o punteggiatura esclusi, un interruttore per profilo, e il testo dice perché si è fermata; l'agente la tratta come `truncated` e riprende. |
| R17 | **Il classificatore non riconosce un messaggio d'overflow** di un server nuovo. | Il ramo muto non ricorda mai niente: al peggio quella sola chiamata parte senza `tools` (e l'agente usa i blocchi di testo) o arriva al runner, che ritaglia a 6 000. Il messaggio nuovo si aggiunge con un test. |
| R18 | Un server che dà sempre 400 muti paga fino a quattro tentativi per chiamata. | Un 400 arriva prima della generazione (millisecondi); `paramsRejectedProvider` lo mostra, e l'utente toglie la chiave o sceglie il dialetto giusto. |
| R19 | `/slots` di llama.cpp: lo slot giusto e la forma di `params` sono [inf]. | Le righe ✓/✗ restano nascoste finché il task 8 non registra una risposta vera (D9). |

## Fuori scopo

- I flag dei server (`qwenctl -c`, bozza MTP, `-np`, `ds4-server --ctx`, `--batched-session`): vivono in `~/ai/scripts`, fuori dal repo; la UI legge il contesto solo per avvisare. Ricollegare `ds4-server` da HEAD (rispetterebbe il campionamento mentre ragiona e `enable_thinking`) e impostare `OLLAMA_CONTEXT_LENGTH` in systemd sono azioni dell'utente fuori dal repo.
- Portare Ollama sull'endpoint nativo `/api/chat` (darebbe `num_ctx`, top-k, min-p e `think` per richiesta): un cambio del client, da decidere a parte.
- Risposte JSON vincolate (`response_format`/`json_schema`) per pianificatore, domande della ricerca e architetto: un cambio della forma della chiamata, non una manopola, e DS4 lo ignora. Merita un design suo.
- La forma della ricerca (domande, ricerche, fonti, dimensioni di pagine e note, tempo di silenzio), i tetti dell'autopilota (già un'impostazione), i tetti d'uscita degli strumenti dell'agente (8 000 caratteri, 120 risultati, 300 voci, 120 s / 5 min) e i 12 passi per segmento.
- Un rilevatore di giri che parafrasano (semantico): la guardia prende solo i giri identici, il tempo massimo il resto.
- Parametri per agente: gli agenti continuano a scegliere il *modello*, i parametri seguono l'uso (D1).
- Mettere architetto e automazioni sotto `InferenceGate` (D20): PR a parte.
- Una nuova `TransportKind.contextOverflow` nel runner o un testo dedicato in chat per l'overflow: l'overflow resta `rejected` e il runner ritaglia come oggi.
- Gli endpoint solo loopback: invariati, per scelta.

## Piano in task

Il piano completo, con file, interfacce, test che falliscono prima e messaggi di commit, è `../plans/2026-10-20-model-params.md`. Otto task, una responsabilità ciascuno, gate verdi dopo ognuno (`dart format lib test && flutter analyze && flutter test`), `merge --no-ff`, nessun push senza ok esplicito.

| # | Task | Dipende da |
|---|---|---|
| 1 | `fix(llm)`: un overflow di contesto non è un parametro rifiutato (`rejection.dart` + cablaggio in `ollama_service.dart`) — branch `fix/overflow-not-refusal` | il merge del lavoro parallelo su `ollama_service.dart` (il file puro e i suoi test si scrivono subito) |
| 2 | Il nucleo puro: modello dei profili, JSON con `unknown`, `ExtendedAppSettings.modelProfiles`, resolver, tabella delle capacità, mapper, guardia, stima di GPU | — |
| 3 | Il trasporto prende `ModelParams`: mappatura per tentativo, rinunce in ordine, `onParamsRejected`, tempo massimo, guardia, tetto di riserva, `finish_reason` in `chatCollected` | 1, 2 |
| 4 | Le chiamate fuori dalla ricerca: chat, agente, sfondo, pianificatore/sintesi, architetto, automazioni, log digest, contesto per motore, mappa dal profilo, testi dei fini; via gli argomenti vecchi | 3 |
| 5 | La ricerca: `ResearchLlm` con `ModelParams`, raddoppio, tetto dal profilo, interruttore nella sezione «Ricerca» | 4 e il merge del lavoro parallelo sulla ricerca |
| 6 | UI 1: gruppo, riepilogo, editor del profilo, blocco Strumenti, Preciso/Creativo, avvisi | 2 (in parallelo a 3–5) |
| 7 | UI 2: Avanzato per motore (dialetto, JSON extra, rifiuti), Anteprima, Prova con verifica | 3, 6 |
| 8 | Strumenti avanzati accesi (C6), documenti (spec in `docs/`, nota F7 D11, Mappa in `.claude/CLAUDE.md`), verifica a GPU libera, `kSlotsReadBackVerified` | 4–7 |

Ordine: **1 → 2 → (6 ∥ 3) → 4 → 5 → 7 → 8**. Se il lavoro parallelo su `ollama_service.dart` non è ancora entrato quando si comincia, si scrivono `rejection.dart` e i suoi test, poi il task 2, e si torna al cablaggio del task 1 appena il file è libero.

## Esito

Task 8, 2026-10-22 (branch `feat/model-params`). Il controllo dal vivo della lista «Da verificare a GPU libera», un test per voce in `test/live/model_params_live_check_test.dart`, saltato senza `MODEL_PARAMS_LIVE=1`:

```bash
MODEL_PARAMS_LIVE=1 flutter test test/live/model_params_live_check_test.dart
# MODEL_PARAMS_LIVE_OUT=/una/cartella salva le risposte grezze (da lì vengono le fixture)
```

**Come si è fatto.** Precondizione riletta prima di ogni gruppo, e il test stesso rifiuta di partire (non attende, non riprova) se manca: nessun `project_agent_drive_test` (`pgrep -f '[p]roject_agent_drive_test'` vuoto) e nessuno slot di llama-server con `is_processing: true`. Su Qwen ≈ 40 s di GPU. Su Ollama `qwen3:32b` si è caricato per metà sulla CPU (7,98 GB di VRAM su 29,15 GB; 6–10 s a caldo) e si è scaricato alla fine: `/api/ps` vuoto com'era. Nessun server è stato avviato o fermato.

### Qwen — llama.cpp b11081 (Qwen3.8-27B, bozza MTP)

| Voce della lista | Risultato |
|---|---|
| `GET /props` | `default_generation_settings.params`: temperatura 1,0 · top-k 20 · top-p 0,95 · min-p 0,05 · ripetizione 1,0 su 64 · campionatori `penalties, dry, top_n_sigma, top_k, typ_p, top_p, min_p, xtc, temperature`. `n_ctx` **dentro** `default_generation_settings`: 65 536; 4 slot. La nota «Predefinito» di Qwen e W4 dicono il vero. `QwenProps.parse` leggeva già questa forma: ora ha la risposta vera come fixture (`test/fixtures/llamacpp_props_b11081.json`). |
| `GET /slots` dopo una «Prova» | Una lista di 4 voci: `id`, `n_ctx`, `speculative`, `is_processing`, `id_task`, `n_prompt_tokens`…, `params` coi nomi della richiesta (`max_tokens` anche come `n_predict`) e `next_token`. Lo slot che ha risposto è quello con **`id_task` più alto** (slot 1, `id_task` 681294: `n_predict` 16, `seed` 4242, `top_k` 37; gli altri tre tenevano richieste più vecchie dell'app, con altri numeri). Ogni campionatore mandato **fuori dal default** è tornato identico: 20 righe ✓, `seed` compreso (i float come float32: 0,31 torna 0,3100000023841858). → **`kSlotsReadBackVerified = true`**, fixture `llamacpp_slots_b11081.json`. Limite: se un client esterno manda una richiesta fra la risposta e la lettura, la voce più recente non è più la nostra e le righe darebbero ✗ per colpa d'altri; la Prova tiene il gate della GPU dell'app, che copre la chat, lo sfondo e la ricerca ma non l'architetto né l'assistente delle automazioni (D20, R11): una loro chiamata nel mezzo può dare lo stesso ✗, e un'altra richiesta dell'app non è esclusa (R19 resta come rischio piccolo). |
| `reasoning_budget_tokens` in streaming con la bozza MTP | Budget 24 → 24 pezzi di `reasoning_content`, poi la risposta (62 pezzi); 88 token = `max_tokens` (24 + 64), `finish_reason: length`. Il budget regge con la bozza. Nella «Prova», col ragionamento acceso: «chiuso dopo 8 token, come chiesto». |
| `reasoning_budget_message` prima di `</think>`? | Sì: arriva **dentro `reasoning_content`**, come ultima cosa prima che il ragionamento si chiuda («… [FINE-DEL-RAGIONAMENTO]» e un a-capo), mai nella risposta. |
| `t_max_predict_ms` e il `finish_reason` che dà | Con 2 000 ms: primo token a ≈ 0,26–0,28 s, generazione ferma dopo 2,9 s (122 token) e dopo 3,5 s (139 token), `finish_reason: length` (non `time_limit`: il trasporto lo riscrive, come previsto). Una risposta **su una sola riga**, senza a-capo, ha girato 5,3 s fino al suo tetto di 400 token: **il limite del server scatta solo dopo un a-capo**, quindi non garantisce il taglio. Corretti la nota della riga e il testo dell'editor (`fix(model-params): the Qwen time limit waits for a newline…`). Il timer dell'app: 3,007 s su un limite di 3 s, `lastFinishReason = time_limit`, testo tenuto (354 caratteri), nessuna eccezione. |
| Il client chiude: Qwen smette? (non in lista; da questo dipende il timer dell'app) | Sì: chiuso dopo 1,6 s, lo slot era libero dopo **0,2 s**. Il timer dell'app e «Ferma» liberano la GPU su Qwen. |
| Un overflow vero e il suo corpo | HTTP 400 in 230 ms (prima di ogni prefill) a un prompt di 195 060 token: `{"error":{"code":400,"message":"request (195060 tokens) exceeds the available context size (65536 tokens), try increasing it","type":"exceed_context_size_error","n_prompt_tokens":195060,"n_ctx":65536}}`. Il classificatore dà `ContextOverflow(195060, 65536)`; il trasporto lancia `OllamaContextOverflowException`, senza memoria. Il corpo porta anche i due numeri come campi (il «verbatim» della prima stesura non li aveva). |

### Ollama 0.40.3 su `/v1` (`qwen3:32b`)

| Voce della lista | Risultato |
|---|---|
| `/api/ps` riporta il contesto per modello caricato? | **Sì**, nel campo `context_length`: 32 768 token per `qwen3:32b` (lo sceglie Ollama al caricamento; l'app non lo imposta). Chiavi della voce: `name, model, size, digest, details, expires_at, size_vram, context_length, runner` (`runner: "llamacpp"`). Fixture `ollama_ps_0.40.3.json`. Il budget d'ingresso di 24 000 caratteri (≈ 6 000 token) ci sta e la «Prova» lo dice. **R2 va letto così**: su questa macchina il contesto è 32 768, non «non impostato»; oltre, Ollama scorre in silenzio, come da spec. |
| `keep_alive` su `/v1` | **Rispettato**: con `"2m"` la voce scade 126–130 s dopo la richiesta (il default sarebbe 5 min). La riga «Tieni in memoria» è giusta. |
| `reasoning_effort` low/medium/high su `qwen3:32b` | Tutte e tre accettate (200); in tutte ragiona (`reasoning` presente, nessuna risposta nei 48 token). La differenza fra le intensità non si legge in 48 token: non è stata misurata. |
| Il 400 su un modello senza pensiero, e il suo testo | `qwen2.5-coder:32b-instruct-q4_K_M`: HTTP 400 in 1 ms (non carica il modello): `{"error":{"message":"\"qwen2.5-coder:32b-instruct-q4_K_M\" does not support thinking","type":"invalid_request_error","param":null,"code":null}}`. Si classifica `NamedParams {thinking}`: R5 è vero com'è scritto. |

### La «Prova» da capo a fondo

Il pannello vero (`ParamProbePanel`) con la `ParamProbe` vera, l'`InferenceGate` vero e HTTP vera, in un widget test: su **Qwen** «Lunghezza: rispettata — 16 token, fermata per limite · Ragionamento: chiuso dopo 8 token, come chiesto · Parametri: temperature 0,7 ✓ · n_predict 16 ✓»; su **Ollama** lunghezza rispettata, «Contesto in uso: 32 768 token. Il budget di input dell'agente (24 000 caratteri, ≈ 6 000 token) ci sta.», poi il modello si scarica. Non è l'app in un'istanza separata: da qui l'app avviata non si pilota (xdotool non arriva alla finestra) e un'istanza di debug non parte con quella di release aperta; il giro dal tab a mano resta all'utente.

### Cosa è cambiato per questi risultati

- `kSlotsReadBackVerified = true`: la «Prova» su Qwen mostra le righe ✓/✗ (D9). Se un llama-server più nuovo cambia la forma, si rimette a `false` e si registra un'altra fixture.
- La nota di `t_max_predict_ms` su llama.cpp e l'aiuto di «Tempo massimo per risposta» dicono che il server aspetta un a-capo e che a fermare la risposta è l'app. Niente cambia in rete.
- C6 (task 8, primo commit): mappa nel contesto e `code_map` accesi in Agente e Sfondo, con i numeri di F7 §15.9. `CodeMapFeatures.shipped` resta la base di una esecuzione senza profilo (solo la mappa del pianificatore); le esecuzioni dell'app leggono il loro profilo.

### In attesa: DS4

DS4 non era acceso, e accenderlo vuol dire fermare Qwen, che stava servendo (la GPU regge una sola inferenza): non è un'azione di questo controllo. Il gruppo DS4 del test è scritto e si salta da solo. Da verificare:

1. `reasoning_effort:"none"` + `think:false` spengono davvero il ragionamento (§ «Ricerca e thinking», DS4);
2. **R9**: DS4 smette di generare quando il client chiude? Se no, tempo massimo, guardia e Ferma lasciano la GPU occupata: la nota di DS4 sul tempo massimo deve dire «DS4 continua a generare finché non finisce: fermalo dal motore», e il riepilogo lo segnala. Finché non è verificato la UI non dice niente di DS4 su questo;
3. lo stato di un numero JSON `null`;
4. il corpo di «Prompt has …» (il test lo prova solo se R9 è risultato «smette»: non lascia un prefill da 100 000 token dietro di sé).

```bash
~/ai/scripts/qwenctl stop && ~/ai/scripts/ds4ctl start
MODEL_PARAMS_LIVE=1 flutter test test/live/model_params_live_check_test.dart --name DS4   # il gruppo DS4 e la «Prova» dal pannello su DS4
~/ai/scripts/ds4ctl stop && ~/ai/scripts/qwenctl start
```
