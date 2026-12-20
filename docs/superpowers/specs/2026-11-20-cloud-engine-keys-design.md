# Motori cloud con chiave API, per progetto — design

Data: 2026-11-20. Richiesta dell'utente (testuale): «avvia una nuova chat in
cui si possono configurare i progetti specifici che utilizzino come ai una key
che può essere dalla console.claude.ai; o altri tipi di configurazioni simili;
così che possiamo utilizzare il credito della console api di claude; controlla
se è fattibile e implementalo».

Stato: **decisioni dell'utente prese (§8), revisione del costruttore fatta
e integrata, in attesa di approvazione.**

## 1. Perché, e cosa cambia

BrainiacPlus oggi parla solo con motori locali (Ollama, DS4, Qwen su
llama.cpp, «Personalizzato»), tutti su loopback per una scelta di sicurezza
scritta in `.claude/CLAUDE.md`. L'utente vuole spendere il credito API che ha
nella Console di Claude, ma solo nei progetti che sceglie. Il resto dell'app
resta locale.

È un'**eccezione deliberata** alla regola del solo loopback. Non tocca la
regola: la restringe a ciò che l'utente accende progetto per progetto.

## 2. Fattibilità (fonti ufficiali, lette il 2026-11-20)

- **Console**: le chiavi si creano su `platform.claude.com/settings/keys`
  (la «Claude Console»). `console.anthropic.com/settings/keys` risponde 301
  verso quell'indirizzo. Il credito prepagato si compra in
  `platform.claude.com/settings/billing`. I limiti di spesa si impostano in
  `platform.claude.com/settings/spend-limits`, anche per workspace
  ([Rate limits](https://platform.claude.com/docs/en/api/rate-limits)).
- **Il credito dell'abbonamento claude.ai non è credito API.** Pro non
  include l'API. Max, Ultra e Team includono un credito API mensile (100 $
  Max, 200 $ Ultra, fino a 500 $ Team). Si riscatta da claude.ai →
  Impostazioni → Fatturazione collegando un'organizzazione della Console.
  Scade a fine ciclo e non si riporta
  ([API credits for subscribers](https://platform.claude.com/docs/en/about-claude/api-credits-for-subscribers)).
  Anthropic stessa consiglia un workspace per progetto, con il suo limite di
  spesa, per tenere separata la spesa dei progetti.
- **Modelli e prezzi** (dollari per milione di token,
  [Pricing](https://platform.claude.com/docs/en/about-claude/pricing),
  [Models overview](https://platform.claude.com/docs/en/about-claude/models/overview)):

  | Modello | id | input | scrittura cache 5 min | lettura cache | output |
  |---|---|---|---|---|---|
  | Claude Fable 5.2 | `claude-fable-5-2` | 8 | 10 | 0,20 | 40 |
  | Claude Opus 5.5 | `claude-opus-5-5` | 4 | 5 | 0,20 | 20 |
  | Claude Sonnet 5.5 | `claude-sonnet-5-5` | 2 | 2,50 | 0,10 | 10 |
  | Claude Haiku 5.5 (prompt ≤ 100K) | `claude-haiku-5-5` | 0,10 | 0,125 | 0,01 | 0,50 |
  | Claude Haiku 5.5 (prompt > 100K) | `claude-haiku-5-5` | 0,50 | 0,625 | 0,05 | 2,50 |

  Contesto 1M per tutti, output fino a 128K.
- **Strato «compatibile OpenAI» di Anthropic**
  ([OpenAI SDK compatibility](https://platform.claude.com/docs/en/api/openai-sdk)):
  esiste, ma Anthropic lo dichiara adatto a test e confronti, non alla
  produzione. Rispetto all'API Messages nativa perde:
  - la **cache dei prompt** (non supportata). È il punto decisivo: un loop
    agentico rimanda tutto il contesto a ogni giro, e con la cache l'input
    ripetuto costa il 5 % (Opus e Sonnet) o il 10 % (Haiku) del prezzo pieno;
  - lo **sforzo**: `reasoning_effort` viene ignorato;
  - il **ragionamento**: non viene restituito (il nativo lo dà riassunto);
  - il **conteggio dei token in cache**: `prompt_tokens_details` resta vuoto;
  - `strict` sugli strumenti: ignorato.

  Tiene: streaming con `stream_options`, strumenti con `tool_choice: auto`,
  immagini `image_url`. Sui Claude 5.5 `tool_choice` forzato e `temperature`
  sotto 1 danno 400, come nel nativo.
- **Versione dell'API**: `anthropic-version: 2026-10-21`. Con questa versione
  `temperature`, `top_p` e `top_k` danno 400 su ogni modello.
- **SDK**: Anthropic non ha un SDK ufficiale per Dart, quindi la strada è HTTP
  diretto. Dio è già nel progetto.
- **Verifica della chiave senza spendere**: `GET /v1/models` con la chiave
  risponde 200 o 401 e non consuma token.
- **Dati**: per l'API, Anthropic cancella input e output entro 30 giorni e non
  li usa per l'addestramento senza permesso esplicito
  ([Privacy Center](https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data),
  [API and data retention](https://platform.claude.com/docs/en/manage-claude/api-and-data-retention)).
  Fanno eccezione i contenuti segnalati dai sistemi di sicurezza (fino a 2
  anni).
- **Credito esaurito**: la risposta dice «Your credit balance is too low to
  access the Anthropic API…». I codici sono 402 `billing_error` e 429
  `rate_limit_error`, che vale anche per il tetto mensile del livello
  ([Errors](https://platform.claude.com/docs/en/api/errors)).
- **Rifiuti dei classificatori**: sui Claude 5.5 la risposta può finire con
  `stop_reason: "refusal"` (HTTP 200). Il ripiego lato server
  (`anthropic-beta: server-side-fallback-2026-07-01`, `fallbacks: "default"`)
  ripete la richiesta su un altro modello. Vale per Fable 5.2, Opus 5.5 e
  Sonnet 5.5; Haiku 5.5 non lo ha.

## 3. Obiettivi, non-obiettivi, anti-obiettivi

Obiettivi:

- Un progetto può scegliere come motore un servizio cloud con chiave API.
  Prima Anthropic, poi OpenAI, Google Gemini e OpenRouter, sullo stesso ramo.
- Dentro quel progetto usano il cloud la chat del progetto, l'agente in primo
  piano, i compiti in background e i team, e «Approfondisci». Le automazioni
  pianificate no.
- La spesa è contata dai token che l'API restituisce, con un tetto mensile
  per progetto e un avviso all'80 %.
- Se il cloud non risponde, il lavoro continua sul motore locale dell'app, con
  un avviso visibile.
- La chiave sta nel `.env` del progetto, che BrainiacPlus sa modificare.
- La persona vede cosa esce dalla macchina prima di accendere il cloud.

Non-obiettivi:

- Il cloud fuori dai progetti: chat libera, pagine della macchina, voce,
  strumenti rapidi, assistente delle automazioni, procedura «Nuovo progetto».
- Il cloud come riserva di un motore locale. Dal locale non si passa mai al
  cloud.
- Il cloud sul telefono: il device link non vede chiavi né `.env`.
- Batch API, Files API, Managed Agents e strumenti lato server (ricerca web di
  Anthropic). Potranno venire dopo.
- Cambiare i motori locali, il loro instradamento o le assegnazioni per agente
  fuori dai progetti cloud.

Anti-obiettivi (il lavoro fallisce anche se «funziona»):

- La chiave compare in un prompt, in un log, in un'eccezione, nel vault
  Obsidian, nella telemetria, sul telefono, in un commit o nella trascrizione
  di una run.
- Un progetto passa al cloud senza che la persona l'abbia acceso, o un agente
  riesce ad accenderlo.
- Si spende credito senza che la persona lo veda, o un compito in background
  supera il tetto in silenzio.
- Un passaggio silenzioso dal locale al cloud.

## 4. Vincoli

- **Dipendenze**: nessuna nuova. Dio c'è già; la chiave non usa il
  portachiavi, quindi `flutter_secure_storage` resta com'è (debito noto).
- UI: widget da `package:material_ui/material_ui.dart`, Riverpod,
  `GlassCard`/`BlurContainer` e `AppIcons`.
- La GPU regge un'inferenza per volta. Un motore cloud non usa la GPU, ma la
  coda in background **resta seriale**: è più semplice e la spesa resta
  prevedibile. Nessun lavoro sulla GPU viene parallelizzato.
- `.brainiac/` del progetto è scrivibile dagli agenti: la scelta del motore
  non va lì. Va in `~/.brainiac`, come `approvals.json`.
- Nessun file locked da toccare (`lib/main.dart`, `go_backend/.env`,
  `android/app/build.gradle.kts`).
- I tre gate verdi. Nessuna chiamata a pagamento senza l'ok esplicito della
  persona. Nei test solo chiavi finte.

## 5. Approcci

### 5.1 Come si parla al servizio (scelta dell'assistente)

| Strada | Come | Pro | Contro |
|---|---|---|---|
| A. Strato compatibile OpenAI | `OllamaService` così com'è, URL `https://api.anthropic.com/v1/` e `Authorization: Bearer` | Pochissimo codice | Niente cache (costo dell'input ripetuto molto più alto), niente sforzo né ragionamento, niente conteggio della cache; «non per produzione» |
| **B. API Messages nativa, tradotta sotto il client unico** | Un adattatore Dio (`HttpClientAdapter`, il punto d'innesto che il client ha già per i test) traduce la richiesta OpenAI in Messages e lo stream Messages in chunk OpenAI | Chat, agenti e coda non cambiano; tutte le funzioni native (cache automatica, sforzo, ragionamento riassunto, token in cache, ripiego sui rifiuti); un posto solo per le stranezze di ogni servizio | La traduzione va scritta e provata bene (fixture registrate) |
| C. Secondo client con un'interfaccia comune | Un `LlmClient` astratto, `OllamaService` e `AnthropicClient` dietro | Architettura più pulita | Refactor di decine di file tipizzati su `OllamaService`: contro la regola delle micro-modifiche |

**Scelta: B.** La sessione che ha avviato il lavoro ha lasciato la scelta
all'assistente («scegli cosa serve al loop agentico»), e l'utente l'ha letta
senza obiezioni. A costa troppo sul loop agentico, C costa troppo nel codice.

### 5.2 Dove sta la chiave (scelta dell'utente)

| Strada | Pro | Contro |
|---|---|---|
| Portachiavi di sistema (libsecret) | Cifrata col login | Una chiave sola per l'app; non visibile al codice del progetto |
| File 0600 in `~/.brainiac` | Semplice | In chiaro; leggibile con `cat` da una run con la shell |
| **`.env` del progetto, con un editor nell'app** | Una chiave per progetto, quindi un workspace e un limite di spesa per progetto nella Console; il codice del progetto la trova al suo posto standard | In chiaro come ogni `.env`; gli agenti lo leggono e lo modificano (§6.4) |

**Scelta dell'utente: `.env` del progetto**, con le protezioni di §6.4.

## 6. Il design

### 6.1 I servizi (`CloudProvider`)

Un catalogo in Dart puro (`lib/core/services/cloud/cloud_provider.dart`), una
voce per servizio:

| Servizio | URL base | Protocollo | Variabile nel `.env` | Logo |
|---|---|---|---|---|
| Anthropic | `https://api.anthropic.com` | Messages nativo | `ANTHROPIC_API_KEY` | `ServiceLogo.claude` |
| OpenAI | `https://api.openai.com` | Chat Completions | `OPENAI_API_KEY` | `ServiceLogo.chatGpt` |
| Google Gemini | `https://generativelanguage.googleapis.com/v1beta/openai` | Chat Completions (endpoint compatibile di Google) | `GEMINI_API_KEY` | `ServiceLogo.google` |
| OpenRouter | `https://openrouter.ai/api` | Chat Completions | `OPENROUTER_API_KEY` | nuovo `ServiceLogo.openRouter` (logo ufficiale, fonte e data nel doc come per gli altri) |

Ogni voce porta anche il catalogo dei modelli con i prezzi (con data e
fonte), il percorso per verificare la chiave, e dove si gestiscono le chiavi
(per Anthropic `platform.claude.com/settings/keys`).

- **Anthropic** (fase 1): i quattro modelli di §2. Predefinito
  `claude-opus-5-5`.
- **OpenAI, Gemini, OpenRouter** (fase 2): modelli e prezzi si leggono dalle
  pagine ufficiali **quando si costruisce la fase 2**, con data e fonte, non
  ora. Per OpenRouter il listino viene dalla sua API dei modelli, che riporta
  i prezzi per modello.

Il cloud **non è un `LocalAiBackend`**. Quell'enum ha 20 `switch` esaustivi e
una dozzina di cicli su `.values` (menu dei motori, instradamento,
assegnazioni per agente): un valore in più metterebbe il cloud nei menu
globali, contro la decisione «solo per progetto».

### 6.2 La scelta del progetto (`~/.brainiac/cloud_engines.json`)

`ProjectCloudEngine`: servizio, modello, tetto mensile in dollari, e data e
ora in cui la persona ha accettato «Cosa esce dalla macchina». Si salva in
`~/.brainiac/cloud_engines.json` con lo stesso schema di `ProjectApprovals`
(`{schema: 1, projects: {<percorso>: {...}}}`, file temporaneo + rename,
illeggibile vuol dire vuoto), con due differenze:

- il percorso del progetto si normalizza (c'è già un normalizzatore in
  `history_providers.dart:35`);
- il file nasce con permessi 0600.

Lo scrive solo l'interfaccia, quando la persona agisce. Un agente non lo
scrive: i suoi strumenti di file restano dentro il progetto, e la guardia dei
comandi (`credential_file_guard.dart`) rifiuta anche i comandi che nominano
`cloud_engines.json`, come fa per i file con credenziali. Gli agenti possono
modificare il `.env` (§6.4), ma non accendere il cloud.

### 6.3 La chiave e l'editor «Variabili d'ambiente»

- `ProjectEnvFile` (Dart puro): legge e scrive il `.env` della radice del
  progetto. Conserva commenti, righe vuote, ordine, il prefisso `export ` e le
  virgolette. Scrive con file temporaneo + rename. Un file creato dall'app
  nasce 0600; un file che esiste già tiene i suoi permessi.
- Il motore cerca la chiave **a ogni chiamata** nel `.env` del progetto: la
  variabile del servizio scelto (`ANTHROPIC_API_KEY` per Anthropic). Tiene una
  cache per percorso, data di modifica e dimensione, così non rilegge il file a
  ogni giro. L'ambiente del processo di BrainiacPlus **non** si usa: una
  `ANTHROPIC_API_KEY` esportata nella shell non accende nulla.
- Se la chiave manca, il progetto passa al motore locale e lo dice: «Manca
  ANTHROPIC_API_KEY nel .env del progetto» (decisione «passa al locale e
  avvisa»).
- **Pannello «Variabili d'ambiente»** del progetto (su `panel_chrome.dart`,
  nel menu ⋯ come gli altri pannelli del progetto):
  - elenca le variabili del `.env`, con i nomi in chiaro e i valori mascherati,
    e un pulsante per mostrare, copiare, modificare o togliere ciascuno;
  - permette di aggiungere variabili e chiede «Scartare le modifiche?» su una
    bozza non salvata;
  - le variabili dei servizi noti hanno il loro logo e un pulsante «Verifica»
    (`GET /v1/models`, gratis), che dice «valida», «non valida» o «nessuna
    rete»;
  - al primo salvataggio in un progetto git aggiunge `.env` al `.gitignore`,
    se `git check-ignore` dice che non è già ignorato;
  - se git **traccia** il `.env`, mostra un avviso rosso con il pulsante
    «Smetti di tracciarlo» (`git rm --cached .env`, con conferma);
  - non tocca `.env.example`.
- Il pannello non va sul telefono, non entra nel vault e non passa dal server
  MCP di BrainiacPlus.

### 6.4 I `.env` agli agenti, e la chiave che non arriva al modello

**Decisione dell'utente (2026-11-21): gli agenti possono sempre vedere i
`.env` e modificarli.** Oggi no:

- `.env` è in `ExecutionPolicy.alwaysForbidden`, quindi un agente non lo
  scrive;
- la guardia dei comandi (`credential_file_guard.dart`, fix del 19/11)
  rifiuta ogni comando che nomina un `.env`, anche `cp .env.example .env`;
- `read_file` invece lo legge già, perché i percorsi vietati valgono solo per
  le scritture (`execution_policy.dart:447`).

Cosa cambia:

1. **I `.env` si leggono e si scrivono come gli altri file.**
   - `.env` esce da `alwaysForbidden` (`secrets` resta).
   - La guardia dei comandi smette di rifiutare i file dotenv: `.env`,
     `*.env` e `.env.*`. Continua a rifiutare i nomi con `secret` o
     `credential`, di cui l'utente non ha parlato.
   - Nessuna conferma in più: il costruttore toglie `.env` anche dagli altri
     elenchi che lo trattano come rischio per gli agenti (per esempio
     `safety_agent.dart:31`). Restano la protezione dei push
     (`gh_publisher.dart`), quella delle app creative (`apps_tool.dart`) e
     il `.gitignore`: non riguardano gli agenti.
   - Questo vale per tutti i progetti, cloud o no.
2. **Il valore delle chiavi dei motori cloud non arriva al modello.** Un
   `SecretScrubber` costruito per la run interviene prima che il risultato di
   uno strumento (file, comando, MCP) entri nella conversazione e nella
   trascrizione salvata.
   - Sostituisce i valori delle quattro variabili dei servizi
     (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY`,
     `OPENROUTER_API_KEY`) del `.env` del progetto con
     `[valore nascosto: NOME]`.
   - Le altre variabili arrivano al modello così come sono.
   - Copre `read_file`, `cat .env`, `grep -r`, `printenv` e i test che
     stampano l'ambiente.
   - Il motivo: la chiave andrebbe al servizio cloud dentro il prompt e
     resterebbe nella trascrizione, nel vault e nella telemetria. All'agente
     non serve: gli basta sapere che c'è.
3. **I segnaposto non rovinano la chiave.** Quando un agente scrive un `.env`
   con gli strumenti di file (`write_file`, `edit_file`), l'esecutore rimette
   al posto di ogni `[valore nascosto: NOME]` il valore vero di `NOME`, prima
   di scrivere e prima di confrontare il testo vecchio di `edit_file`.
   L'agente può quindi riscrivere tutto il file senza cancellare la chiave.
   - Caso limite: un comando di shell che scrive il segnaposto nel file
     (`echo … > .env`) la rovina davvero. Il motore lo nota alla chiamata
     dopo («chiave non valida»), e il progetto passa al locale e lo dice.
3. **Il trasporto non scrive mai la chiave.** L'adattatore aggiunge
   l'intestazione per conto suo, su una copia della richiesta: né le
   `RequestOptions` che finiscono in una `DioException`, né un
   `FailoverEvent`, né un messaggio d'errore la contengono. Nessun
   intercettore di log esiste oggi in `lib/`, e non se ne aggiungono.
4. Il vault continua a oscurare le forme `sk-…`, come oggi.

### 6.5 Quale motore usa una chiamata

- `projectEngineProvider(percorso)` dice «motore dell'app» (il locale di
  sempre) oppure «cloud» (`ProjectCloudEngine` acceso, accettazione presente).
- Un nuovo provider di client per progetto restituisce un `OllamaService`:
  - **progetto cloud**:
    - `baseUrl`: l'URL del servizio, `model`: il modello scelto;
    - `httpClientAdapter`: l'adattatore cloud di §6.6;
    - **riserva**: il motore locale dell'app (`settings.aiTarget`, il suo URL
      e il suo modello), sempre accesa per i progetti cloud (decisione
      «passa al locale e avvisa»), anche se l'interruttore del failover
      globale è spento: quello riguarda i motori locali fra loro;
  - **altrimenti**: `llmClientForAgentProvider(agentId)`, esattamente come
    oggi.
- Chi passa dal client del progetto (la mappa del codice è nell'appendice):

  | Chi | Da dove legge il progetto |
  |---|---|
  | Chat del progetto (`ai_chat_controller.dart`, getter `llm`) | `activeProjectProvider` |
  | Agente in primo piano (`buildAgenticRunner`) | `projectPath` |
  | Coda in background e team (pianificatore, sintesi, lavoratori, sottoagenti) | `task.projectPath` |
  | «Approfondisci» (`research_controller.dart`) | `r.projectPath` |

- **Il lavoro avviato da un programma resta locale.** `BackgroundTask` prende
  un campo `origin`, salvato col compito, con i valori `person`,
  `automation` e `mcp`. Un compito senza origine (file vecchi) vale
  `person`. Due fonti accodano con un'origine diversa da `person`:
  - l'`AutomationEngine` accoda con `origin: automation` (decisione
    dell'utente);
  - lo spool MCP (`mcp_spool_provider.dart`, `enqueue_agent` chiamato da
    strumenti esterni come una sessione di Claude Code) accoda con
    `origin: mcp`.

  Un compito con origine `automation` o `mcp` usa il motore dell'app anche in
  un progetto cloud. Nessuno in BrainiacPlus l'ha chiesto, e non deve poter
  spendere credito.
- **Telefono e voce sono la chat.** Un messaggio dal telefono
  (`ComposeOrigin.phone`, con l'agente se il dispositivo ha `canRunAgent`) o
  dettato con Ctrl+M (`ComposeOrigin.voice`) entra nella chat del progetto, e
  usa il cloud se il progetto lo usa: la persona c'è, sul telefono o al
  microfono. La conversazione ambientale passa prima alla chat libera e
  resta locale.
- **Assegnazioni per agente** (Impostazioni → Agente): in un progetto cloud
  vince il progetto, e la persona ha acceso il cloud per tutto il progetto.
  **Sottoagenti del progetto** (`.brainiac/agents/<id>.md`):
  - un modello del servizio del progetto (per esempio `claude-haiku-5-5` per
    risparmiare) va al cloud con quel modello;
  - un modello locale va al locale come oggi;
  - senza modello, va il modello cloud del progetto.
- **Immagini**: in un progetto cloud le immagini della chat vanno a Claude,
  che le legge. Il dirottamento verso il modello vision locale si salta.
- La chat libera, le pagine della macchina, la voce, la cronologia del
  progetto («Spiega»), le notizie e la procedura «Nuovo progetto» non hanno un
  progetto nel provider, e restano locali.

### 6.6 L'adattatore cloud (`CloudBridgeAdapter`)

Un `HttpClientAdapter` di Dio, sotto l'`OllamaService` del progetto. Riceve
le richieste che il trasporto fa già e risponde nella forma che il trasporto
già capisce. Il trasporto resta com'è, salvo i tre ritocchi di §6.7.

**Instradamento**

- `POST <base>/v1/chat/completions`:
  - Anthropic: tradotta in `POST https://api.anthropic.com/v1/messages`;
  - gli altri servizi: il corpo va al loro percorso, con
    `Authorization: Bearer`.
- `GET <base>/v1/models` va all'elenco modelli del servizio. Per Anthropic
  `data[].id` ha la stessa forma di OpenAI, e serve alla sonda, all'elenco
  dei modelli e al controllo del modello mancante.
- Ogni altro percorso riceve un 404 locale e non parte nessuna richiesta.

**Richiesta Anthropic**

- Intestazioni: `x-api-key`, `anthropic-version: 2026-10-21`,
  `content-type: application/json`, e
  `anthropic-beta: server-side-fallback-2026-07-01` quando parte `fallbacks`.
- I messaggi `system` in testa diventano il campo `system`. Un `system` più
  avanti:
  - diventa un messaggio di sistema a metà conversazione dove la posizione è
    ammessa (dopo un `user`, e ultimo o seguito da un `assistant`);
  - altrimenti entra nel turno `user` seguente, come testo preceduto da
    «[Istruzione di sistema]».
- I messaggi:
  - turni dello stesso ruolo consecutivi si uniscono;
  - se il primo turno è `assistant`, davanti va un turno `user` minimo;
  - i turni vuoti cadono;
  - un `image_url` con data URI diventa un blocco `image` base64.
- Strumenti:
  - `{type: function, function: {name, description, parameters}}` diventa
    `{name, description, input_schema}`;
  - `tool_choice` è sempre `{type: auto}`: `any` e `tool` danno 400 sui 5.5.
- `max_tokens`: quello della richiesta, nell'intervallo da 1 a 128 000.
  Senza un valore («Nessun limite») va **64 000**, perché il campo è
  obbligatorio.
- `stop` diventa `stop_sequences`. `stream_options` cade: l'adattatore
  produce comunque l'uso finale.
- **Cache automatica sempre accesa**: `cache_control: {type: "ephemeral"}` al
  primo livello del corpo, con il TTL di 5 minuti.
- `fallbacks: "default"` per Fable 5.2, Opus 5.5 e Sonnet 5.5; per Haiku 5.5
  niente.
- Ogni altra chiave del corpo passa così com'è: sono le chiavi native della
  colonna Anthropic (§6.8) e del «JSON extra».
- Una richiesta non in streaming (`chat`) parte comunque in streaming verso
  Anthropic, e l'adattatore restituisce la risposta intera. Una risposta
  lunga non scade per tempo.

**Stream Anthropic tradotto in chunk OpenAI**

| Evento Anthropic | Chunk OpenAI prodotto |
|---|---|
| `message_start` | niente; ricorda il modello servito e l'uso iniziale (input, scrittura e lettura della cache) |
| `content_block_start` di tipo `tool_use` | `delta.tool_calls[{index, id, function: {name, arguments: ""}}]` |
| `content_block_delta` di tipo `text_delta` | `delta.content` |
| `content_block_delta` di tipo `thinking_delta` | `delta.reasoning_content`: il trasporto lo mostra già come ragionamento |
| `content_block_delta` di tipo `input_json_delta` | `delta.tool_calls[{index, function: {arguments}}]` |
| `signature_delta`, blocchi `fallback`, tipi sconosciuti, `ping` | ignorati; un blocco `fallback` registra però il cambio di modello |
| `message_delta` | `finish_reason` (vedi sotto) e `output_tokens` |
| `message_stop` | un chunk d'uso finale, poi `data: [DONE]` |
| `error` a metà stream | lo stream si chiude con un errore che il trasporto mostra |

- `finish_reason`: `end_turn` e `stop_sequence` diventano `stop`,
  `max_tokens` diventa `length`, `tool_use` diventa `tool_calls`.
- `refusal`, quando tutta la catena di ripiego ha rifiutato: errore chiaro
  «Claude ha rifiutato la richiesta (categoria: …)», con la categoria di
  `stop_details`.
- Il chunk d'uso finale porta:
  - `prompt_tokens` = input + scrittura cache + lettura cache;
  - `completion_tokens` = output;
  - `prompt_tokens_details.cached_tokens` = lettura cache.
- Se c'è `usage.iterations` (ripiego avvenuto), la spesa somma ogni
  iterazione al prezzo del modello di quell'iterazione.

**Errori.** Lo stato HTTP resta quello. Il corpo diventa
`{error: {message, type, code}}` con un messaggio in italiano:

- 401: chiave non valida;
- 403: la chiave non ha accesso al modello;
- 402, oppure un 400 con «credit balance is too low»: credito esaurito, con il
  link a Billing;
- 429: limite di velocità o tetto mensile del livello;
- 500 e 529: Anthropic sovraccarico;
- 400 «prompt is too long»: va nella forma di overflow di contesto che
  `rejection.dart` riconosce già.

**Quando si passa al locale.** Il trasporto oggi passa alla riserva solo su
un errore di connessione: un 4xx o 5xx vuol dire che il server è vivo. Per il
cloud passano alla riserva anche:

- assenza di rete;
- chiave mancante, 401 e 403;
- credito esaurito (402 o il 400 del credito);
- 429, 500 e 529.

L'adattatore li solleva come errore di connessione con dentro un
`CloudUnavailable(motivo)`. Così il ripiego del trasporto parte senza
cambiare la sua logica, e `FailoverEvent.describe` dice il motivo. Non
passano alla riserva:

- un 400 di richiesta sbagliata, che è un difetto da vedere;
- l'overflow di contesto, perché il locale ha meno contesto;
- il tetto mensile, perché il progetto si ferma e chiede (§6.9).

Uno stream già partito non cambia motore a metà.

### 6.7 I ritocchi al trasporto (`ollama_service.dart`)

1. `_parseUsage` legge anche `prompt_tokens_details.cached_tokens` in
   `promptCached`. È il campo standard di OpenAI, e lo usano anche i servizi
   della fase 2.
2. `_wireFor` mappa una chiamata cloud con il dialetto del servizio, preso
   dall'URL (`dialectForUrl`), e non con `LocalAiPresets.backendForUrl`, che
   per un URL sconosciuto risponde «custom».
3. `_engineFor` e le etichette («ha risposto X»,
   `LocalAiPresets.labelForUrl`) riconoscono gli URL cloud. Lo stesso vale
   per l'autore dei commit dell'agente: `BrainiacPlus (Claude ·
   claude-opus-5-5)`.

### 6.8 La colonna Anthropic della tabella dei parametri

`Dialect.anthropic`, una cella in ogni riga di `kCapRows`
(`backend_caps.dart`). È la regola del file: «un motore nuovo è una colonna
più il suo test». Le celle scrivono **chiavi native di Messages**, che
l'adattatore lascia passare.

| Riga | Cella Anthropic |
|---|---|
| `answerTokens` | `Send`: `max_tokens`, nell'intervallo da 1 a 128 000 |
| `temperature`, `topP`, `presencePenalty`, `frequencyPenalty`, `seed`, `topK`, `minP`, tutti i campionatori di Qwen, `samplers` | `Drop`: «Claude 5.5 rifiuta i parametri di campionamento (400)» |
| `stop` | `Send`: `stop`, che l'adattatore trasforma in `stop_sequences` |
| `stopOnRepetition`, `contextChars`, `timeLimit` | come oggi: li fa l'app |
| `thinking` | acceso o predefinito: `thinking: {type: adaptive, display: summarized}`; spento: lo stesso, più `output_config.effort: low`, perché su Opus 5.5 e Fable il ragionamento non si spegne. «Spento» vince sullo sforzo |
| `effort` | `Send`: `output_config.effort` (`low`, `medium`, `high`); nota «Opus 5.5 parte da medium, Sonnet 5.5 da high» |
| `thinkingTokens`, `reasoningBudgetMessage` | `Drop`: «`budget_tokens` rifiutato dai Claude 5: usa lo sforzo» |
| `keepAlive` | `Drop` |
| `extraJson` | `Drop`: «Non disponibile sui motori cloud» |

- Due righe scrivono `output_config`, quindi il mapper unisce le mappe annidate
  invece di sostituirle.
- **Una chiamata cloud non legge la regolazione di nessun motore locale.**
  `engineOfDialect(Dialect.anthropic)` restituisce `LocalAiBackend.custom`
  solo perché il mapper vuole un motore. Le righe che leggono
  `p.tuningFor(engine)` non si applicano al cloud:
  - i campionatori sono `Drop`;
  - `extraJson` è `Drop`, così il «JSON extra» di Personalizzato non finisce
    nelle richieste a Claude;
  - `contextChars` viene dal progetto (§6.9 bis).
- I servizi della fase 2 usano la colonna `openai` già esistente (server
  rigido).
- Le schermate che mostrano i pallini per dialetto (Q · O · D · P) mostrano un
  quinto pallino «A».

### 6.9 La spesa: contatore, registro, tetto

- **Listino** (`CloudPriceTable`, Dart puro): per servizio e modello, input,
  scrittura cache 5 min, lettura cache e output, più la fascia di Haiku 5.5
  sopra i 100K token di prompt. Ogni voce porta la sua fonte e la data
  (2026-11-20 per Anthropic).
  - Per Anthropic il listino ha **tutti** i modelli correnti della pagina
    Pricing, non solo i quattro del menu. Così ha un prezzo anche il modello
    che risponde dopo un ripiego per rifiuto (per esempio `claude-opus-5` o
    `claude-opus-4-8`, 5/25 $).
  - Un modello che il listino non conosce si paga **alla tariffa più alta del
    servizio**, che per Anthropic è quella di Fable 5.1 (10/50 $). La riga
    porta `estimated: true` e conta per il tetto. La UI dice «stimato».
- **Registro** `~/.brainiac/cloud_spend.jsonl` (0600, una riga per chiamata,
  solo in coda, una riga rovinata si salta, come `JsonlUsageLedger`). Ogni
  riga ha:
  - quando, progetto, servizio, modello servito;
  - token di input, scrittura cache, lettura cache e output;
  - dollari a prezzo di listino.

  **Nessun contenuto.** Scrive l'adattatore a fine chiamata, perché è lui che
  vede l'uso nativo.
- **Tetto mensile per progetto** in dollari, perché Anthropic fattura in
  dollari. Al momento dell'accensione il campo è obbligatorio e propone
  20 $. Il mese è il mese di calendario locale. La Console azzera il suo
  tetto alle 00:00 UTC del primo del mese, e la UI lo spiega in una riga.
- **Controllo prima di ogni chiamata** (nell'adattatore):
  - se la spesa del mese ha raggiunto il tetto, la chiamata non parte e
    l'errore è `CloudCapReached`;
  - non c'è passaggio al locale: il progetto si ferma e chiede (decisione
    sulla spesa);
  - il tetto può essere superato al più dal costo di una sola chiamata, e la
    UI lo dice.
- **Al tetto, in chat**: una card con tre azioni.
  - «Alza il tetto»;
  - «Continua in locale questo mese»: un'esenzione salvata nella scelta del
    progetto, che scade a fine mese;
  - «Ferma».
- **Al tetto, in background**: il compito si ferma con il motivo e si può
  riprendere, come un tetto di tempo.
- **Avviso all'80 %**: una volta al mese per progetto, nella chat del
  progetto e come notifica.
- **Registro dei consumi già esistente**:
  - le risposte e le run cloud continuano a finirci per le vie di oggi;
  - si corregge il difetto trovato: oggi una run registra il modello del
    client **globale** (`usage_providers.dart:97-99`, `:126`), e deve
    registrare quello del client che ha davvero lavorato;
  - la schermata dei consumi prende una sezione «Spesa cloud reale» per
    progetto, letta da `cloud_spend.jsonl`, distinta da «quanto avresti
    speso» dei motori locali.
- La UI di attivazione consiglia un workspace per il progetto con il suo
  limite di spesa nella Console: è il blocco vero, lato server.

### 6.9 bis Il contesto per chiamata

- Ogni progetto cloud ha il suo **contesto per chiamata** in caratteri,
  salvato in `cloud_engines.json`. Il predefinito è **120 000** (circa 30K
  token, come Qwen oggi), per decisione dell'utente.
- L'intervallo è quello che l'app già permette
  (`ParamLimits.contextChars`, da 8 000 a 400 000).
- Dove oggi il runner legge `tuningFor(backendForUrl(url)).contextChars`
  (`ai_chat_controller.dart:536-538` e i punti simili del background), un
  client cloud usa invece il valore del progetto.
- Il pannello mette accanto al campo una stima del costo di una chiamata
  oltre il limite, con il modello scelto. Il motivo: lì la cache si rompe e la
  chiamata ripaga tutto il contesto, circa 0,15 $ con Opus 5.5 a 120 000
  caratteri.

### 6.10 L'interfaccia

- **Pannello «Motore AI» del progetto** (menu ⋯; nel rail solo quando il
  cloud è acceso):
  - due scelte: «Motore dell'app (locale)» e «Cloud con chiave API»;
  - con il cloud: il servizio (Anthropic; gli altri in fase 2) e il menu del
    modello, con il logo del servizio e il prezzo per milione accanto al nome;
  - lo stato della chiave: «ANTHROPIC_API_KEY nel .env: trovata / manca», con
    «Verifica» e «Apri Variabili d'ambiente»;
  - il tetto mensile, con la barra della spesa del mese e il segno dell'80 %;
  - il contesto per chiamata (§6.9 bis), con la stima del costo;
  - l'interruttore «Se Claude rifiuta, riprova con un altro modello» (il
    ripiego lato server), acceso di base;
  - il blocco **«Cosa esce dalla macchina»**: prompt di sistema e contesto
    del progetto, messaggi, file letti dagli agenti, output dei comandi,
    risultati degli strumenti MCP, immagini. Più la conservazione di 30
    giorni e il non-addestramento. La casella «Ho capito» è obbligatoria per
    accendere, e la data finisce in `cloud_engines.json`;
  - il consiglio sul workspace con limite di spesa nella Console, con i link.
- **Chat di un progetto cloud**: il chip del motore in testata mostra il logo
  del servizio, il modello, «cloud» e la spesa del mese («3,40 / 20 $»). Il
  passaggio al locale usa l'avviso «Motore di riserva attivo» che c'è già,
  con il motivo.
- **Impostazioni → Motore**: una sezione in sola lettura, «Progetti con
  motore cloud», con progetto, servizio, modello e spesa del mese. Nessun
  interruttore globale.

### 6.11 `.claude/CLAUDE.md`

- La riga «Gli endpoint AI sono solo loopback…» resta e prende l'eccezione:
  «…salvo i motori cloud con chiave API accesi per singolo progetto (spec
  2026-11-20-cloud-engine-keys): chiave nel `.env` del progetto, scelta in
  `~/.brainiac/cloud_engines.json`».
- Una voce nella Mappa per la funzione (cartelle, file chiave, design).

### 6.12 Le prove

- **Dart puro**:
  - catalogo dei servizi;
  - `ProjectEnvFile` andata e ritorno (commenti, virgolette, `export`,
    righe rotte);
  - listino (cache, fascia di Haiku);
  - registro della spesa (confini del mese, righe rovinate);
  - tetto (avviso, blocco, esenzione locale fino a fine mese);
  - traduzione della richiesta (JSON atteso);
  - traduzione dello stream: fixture registrate di stream Anthropic (testo,
    strumento, ragionamento, ripiego, errore a metà) e i chunk attesi;
  - mappa degli errori e scelta del ripiego;
  - `SecretScrubber`: le quattro chiavi oscurate, le altre variabili
    intatte;
  - gli agenti leggono e scrivono i `.env`, e i segnaposto tornano valori
    veri in `write_file` e `edit_file`;
  - la guardia dei comandi lascia passare i `.env` e rifiuta ancora
    `cloud_engines.json` e i nomi con `secret` o `credential`;
  - la colonna Anthropic (ogni riga ha la sua cella).
- **Trasporto con l'adattatore** su un adattatore interno finto, senza rete:
  - stream di testo, chiamata di strumento, ragionamento e uso;
  - 401, credito esaurito e 529 portano al locale finto, e il
    `FailoverEvent` dice il motivo;
  - il tetto ferma la chiamata.
- **Fuga della chiave**: una chiave finta (`sk-ant-test-…`) non compare in
  nessuna eccezione, `FailoverEvent`, riga dei registri, file scritto o
  trascrizione.
- **Widget**: i due pannelli e il chip della chat, con `findTooltip` per i
  suggerimenti.
- **Prova dal vivo** (solo con l'ok della persona, costa credito):
  `CLOUD_LIVE=1 flutter test test/live/cloud_engine_live_check_test.dart`.
  - verifica della chiave (gratis);
  - una risposta breve e una chiamata di strumento con Haiku 5.5, il modello
    più economico;
  - stampa token e spesa, attesa sotto 0,01 $.

### 6.13 Fasi

1. **Anthropic, da capo a fondo**:
   - `.env` con il suo editor e le protezioni;
   - catalogo, adattatore e colonna;
   - scelta per progetto e chiamanti;
   - spesa e tetto;
   - interfaccia;
   - `CLAUDE.md`.

   Poi i gate e la prova dal vivo.
2. **OpenAI, Gemini, OpenRouter**:
   - cataloghi e prezzi verificati alla costruzione;
   - `Authorization: Bearer` e i percorsi propri di ogni servizio;
   - `stream_options.include_usage` sempre acceso, perché l'adattatore conti
     la spesa.

   Prova dal vivo di ognuno solo con l'ok, e se la persona ha la chiave.

## 7. Cosa resta al costruttore

- I nomi esatti dei file e dei provider, purché la struttura segua §6
  (`lib/core/services/cloud/` per il Dart puro, l'interfaccia in
  `features/ai_assistant/widgets/project/` e `features/settings/`).
- Come il provider dei client per progetto si chiama e si compone con
  `llmClientForAgentProvider`. Contano due cose: un progetto senza cloud
  riceve lo stesso client di oggi, e nessun chiamante fuori dai progetti
  cambia.
- Il punto preciso del runner dove i risultati degli strumenti diventano
  turni, per lo `SecretScrubber`.
- Quali altri strumenti restituiscono contenuti di file, da elencare leggendo
  `agent_tool_executor.dart`.
- Il formato delle fixture di stream.
- Il comportamento esatto del gate d'inferenza: i compiti cloud in background
  possono continuare ad aspettare la chat in primo piano come oggi.

## 8. Decisioni dell'utente (2026-11-20)

1. **Ambito**: solo per progetto. Fuori dai progetti tutto resta locale.
2. **Chiave**: nel `.env` del progetto (`ANTHROPIC_API_KEY`, …), con l'editor
   «Variabili d'ambiente» in BrainiacPlus e le due protezioni di §6.4.
3. **Spesa**: tetto mensile per progetto, avviso all'80 %, al tetto il
   progetto si ferma e chiede.
4. **Servizi**: tutti e quattro, Anthropic per primo, poi OpenAI, Gemini e
   OpenRouter sullo stesso ramo.
5. **Quale lavoro**: tutto tranne le automazioni pianificate.
6. **Guasti**: si passa al motore locale con un avviso visibile; dal locale
   non si passa mai al cloud.
7. **Contesto per chiamata**: 120 000 caratteri, modificabile per progetto
   (dopo la revisione del costruttore).
8. **`.env` agli agenti** (2026-11-21, revisione della spec): gli agenti
   possono sempre vedere i `.env` e modificarli (§6.4).

## 9. Scelte dell'assistente (da rivedere)

- API Messages nativa tradotta sotto il client unico (§5.1).
- Modello predefinito `claude-opus-5-5`, e menu con i quattro modelli.
- Cache automatica sempre accesa (TTL di 5 minuti); ragionamento riassunto e
  mostrato come quello dei modelli locali.
- Ripiego lato server sui rifiuti (`fallbacks: "default"`) per Fable, Opus e
  Sonnet: acceso di base, con un interruttore per progetto nel pannello
  «Motore AI», salvato in `cloud_engines.json`. **L'utente ne è stato
  informato.**
- Il lavoro avviato da un programma (automazioni, spool MCP) resta locale;
  telefono e voce sono la chat e usano il cloud del progetto.
- Un modello fuori listino si paga alla tariffa più alta del servizio, ed è
  segnato «stimato».
- `max_tokens` 64 000 quando il profilo non ha un limite.
- In un progetto cloud vince il progetto sulle assegnazioni per agente; i
  sottoagenti del progetto seguono la regola di §6.5.
- La coda in background resta seriale.
- Il tetto è in dollari, sul mese di calendario locale, proposto a 20 $.
- Lo `SecretScrubber` oscura le quattro chiavi dei motori cloud anche dopo
  la decisione 8. È la regola «la chiave non va nei prompt»; le altre
  variabili restano visibili agli agenti.
- I segnaposto tornano valori veri quando un agente scrive un `.env`.
- L'ambiente del processo di BrainiacPlus non conta: la chiave viene solo dal
  `.env` del progetto.
- La cronologia del progetto («Spiega») resta locale.

## 10. Rischi noti

- **Chiave in chiaro sul disco**, come ogni `.env`, e quindi nei backup della
  home. Mitigazioni: permessi 0600 quando la crea l'app, `.gitignore`, avviso
  se git lo traccia, e la protezione di `gh_publisher` sui primi push, che
  c'è già.
- **Un agente può cambiare o cancellare la chiave** nel `.env`, ora che può
  modificarlo. Il progetto passa al locale e dice perché.
- **I valori degli altri segreti del `.env`** (password di database, token)
  arrivano al modello quando un agente legge il file: è la decisione 8.
  Con un progetto cloud vanno anche al servizio cloud.
- **Superamento del tetto di una chiamata.** Accettato e detto nella UI. Il
  blocco vero è il limite del workspace nella Console.
- **Cambio di modello a metà lavoro** quando si passa al locale, che ha meno
  contesto. L'overflow lo gestisce il runner come oggi, e l'avviso dice cosa
  è successo.
- **Cache invalidata** se il prompt di sistema cambia a ogni giro (ora,
  contatori): costa solo denaro. Il costruttore verifica che
  `cache_read_input_tokens` cresca su due giri di prova.

## Appendice: la mappa del codice (2026-11-20)

- Il client unico: `OllamaService` (`lib/core/services/ollama_service.dart`),
  costruito da `llmClientForAgentProvider`
  (`features/settings/providers/llm_client_provider.dart`), che ha come
  chiave solo l'agente. Nessun client è oggi legato al progetto.
- La chat legge `activeProjectProvider` (`ai_chat_controller.dart:164`); il
  client è a `:1156`, `:1159` e `:1317`.
- L'agente in primo piano: `buildAgenticRunner` (`:431`) riceve `ollama` e
  `projectPath`.
- Background e team:
  - il progetto è `BackgroundTask.projectPath`;
  - i client sono a `background_agents_provider.dart:217`, `:253`, `:265` e
    `:361`;
  - i sottoagenti usano `projectAgentClientProvider` (`:74-91`).
- Automazioni: `automation_controller.dart:729` accoda con `projectPath` e
  senza origine.
- Ricerca: `research_controller.dart:157` (`r.projectPath`).
- I registri in `~/.brainiac`:
  - `ProjectApprovals` (`project_approvals.dart:15`);
  - `BrowserChoiceStore` (`core/browser/browser_choice.dart:125`).
- Le impostazioni stanno in SharedPreferences
  (`extended_settings_storage.dart`, file 0664): **mai** la chiave lì.
- Il telefono riceve solo i booleani motore su o giù
  (`phone_status.dart:44-45`).
- OTLP esporta il prompt (fino a 500 caratteri) verso un collettore su
  loopback, senza modello, URL né intestazioni.
