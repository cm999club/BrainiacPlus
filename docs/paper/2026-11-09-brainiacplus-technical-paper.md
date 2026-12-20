# BrainiacPlus: architettura di un assistente personale *local-first* con agente AI esecutivo

**Le tecnologie in uso, ciò che manca (a partire dal database vettoriale) e le traiettorie di sviluppo**

*Rapporto tecnico · 9 novembre 2026 · basato sul commit `6ff25dbc` del ramo `main`*

---

## Sommario

BrainiacPlus è un'applicazione Flutter per Linux (piattaforma primaria) e Android (secondaria), con un backend REST in Go confinato su loopback e un insieme di modelli linguistici eseguiti in locale. Non è un'interfaccia di chat: l'agente **esegue** compiti (scrive file, lancia comandi, pubblica codice dopo una conferma) sotto controlli deterministici. Questo rapporto descrive, strato per strato, le tecnologie realmente presenti nel codice, risponde a una domanda precisa — *l'applicativo ha una connessione a un database vettoriale?* — e valuta le tecnologie che potrebbero essere aggiunte, con un ordine di priorità motivato.

**Risposta breve alla domanda sul database vettoriale: no.** Non esiste alcun database vettoriale né alcun calcolo di *embedding* nel codice di applicazione. La persistenza è fatta di SQLite (4 tabelle, per le automazioni), preferenze, file JSON, file Markdown per progetto e un grafo di conoscenza serializzato in JSON. **Obsidian** è presente come *vista* di quel grafo (un vault Markdown proiettato dall'app), non come motore di ricerca semantica. **Supabase** compare come dipendenza `supabase_flutter` in `pubspec.yaml`, ma nessun file in `lib/`, `test/` o `tool/` la importa: è una dipendenza dichiarata e non usata. Il recupero di conoscenza è oggi lessicale e strutturale (grafo, mappa del codice, composizione del contesto), non semantico.

---

## 1. Introduzione e visione

Il progetto nasce come assistente personale di un singolo utente: social automation, monitoraggio di sistema, terminale e file manager incorporati, gestione pacchetti, pianificazione e un agente che porta a termine compiti. La visione di lungo periodo (`.github/agents/AI_VISION.md`) è un assistente capace di gestire a tutto tondo il lavoro dell'utente tramite conversazione.

Tre scelte di progetto, dichiarate nelle istruzioni operative del repository, spiegano gran parte delle tecnologie che seguono:

1. **Local-first e solo loopback.** Gli endpoint AI e il backend Go ascoltano solo su `127.0.0.1`. È una decisione deliberata dell'utente, non un difetto da correggere.
2. **Una sola inferenza alla volta sulla GPU.** Gli agenti in background girano su una coda seriale; non si parallelizzano.
3. **Controllo deterministico prima del modello.** Un motore di decisioni opzionale può solo *aggiungere* cautela (chiedere conferma), mai sbloccare ciò che un blocco deterministico ha vietato.

## 2. Metodo e limiti

Il rapporto deriva da un'analisi statica del repository al commit indicato: `pubspec.yaml`, `go_backend/go.mod`, i sorgenti in `lib/`, le istruzioni in `.claude/CLAUDE.md`, 58 documenti di specifica in `docs/superpowers/specs/` (circa 20 700 righe) e gli appunti di progetto. Dimensioni misurate: 744 file Dart in `lib/` (circa 229 000 righe), 747 file di test, 13 532 test eseguiti con esito verde sull'albero unito.

**Limiti.** (a) Le prestazioni dei modelli citate vengono dagli appunti e dai report di progetto, non sono state rimisurate per questo rapporto. (b) Le tecnologie *candidate* nella sezione 6 sono descritte dalla documentazione pubblica dei rispettivi progetti e **non sono state provate su questa macchina**; ogni stima di costo è una stima. (c) Il lato macOS è scritto ma mai compilato né eseguito (non c'è un Mac), e non esiste un runner Windows.

## 3. Architettura generale

```
 ┌───────────────────────────── Flutter (Dart) ─────────────────────────────┐
 │ UI: Riverpod · design system a vetro (Lucide) · plancia a widget         │
 │ Servizi core: AI client · agente · coda background · MCP · voce · grafi  │
 │ Persistenza: SQLite (automazioni) · prefs · JSON · Markdown per progetto │
 └──────┬──────────────┬─────────────────┬──────────────────┬───────────────┘
        │ HTTP loopback │ OpenAI /v1      │ stdio JSON-RPC   │ TLS :9465
   ┌────▼────┐   ┌──────▼───────┐   ┌─────▼─────┐     ┌──────▼──────┐
   │ Go/Gin  │   │ Modelli locali│   │ Server MCP│     │ Telefoni    │
   │ :8080   │   │ llama.cpp ·   │   │ di terzi  │     │ Android ·   │
   │ Facebook│   │ ds4 · Ollama  │   │ (trust    │     │ iPhone      │
   └─────────┘   └──────────────┘   │  gate)    │     └─────────────┘
                                     └───────────┘
 Osservabilità: /metrics :9464 → Prometheus/Grafana · OTLP :4318 → openlit
```

## 4. Le tecnologie in uso

### 4.1 Client e interfaccia

| Tecnologia | Ruolo | Note |
|---|---|---|
| Flutter / Dart | UI multipiattaforma | Linux primario, Android secondario, macOS in porting |
| `flutter_riverpod` | Stato | Sostituisce il vecchio `provider`, rimosso |
| `xterm` | Terminale incorporato | |
| `desktop_multi_window`, `desktop_drop`, `file_picker` | Finestre staccate, trascinamento, file | |
| `flutter_animate`, `fl_chart`, `glassmorphism_ui`, `lucide_icons_flutter` | Animazioni, grafici, tema, icone | `fl_chart` (citata nel debito noto) e `glassmorphism_ui` sono dichiarate in `pubspec.yaml` ma senza importatori in `lib/` |
| `flutter_local_notifications`, `cron` | Notifiche e pianificazione | Lo scheduler esegue davvero i compiti pianificati |
| `grpc` | Emulatore Android incorporato | Il protocollo gRPC è codificato a mano, senza `protoc` |
| `marionette_flutter` | Pilotaggio dell'app in debug | Solo in debug |

La **plancia a widget** (`features/dashboard/board/`) usa un modello di impaccamento puro e testabile, quattro corsie e registro dei tipi di widget. I grafi (`lib/core/graph/`, Dart puro) implementano un layout a forze in stile d3 con approssimazione Barnes-Hut, eseguito in un isolate oltre i 500 nodi.

La **finestra** è disegnata dall'app: il runner GTK nasconde la barra di sistema e l'app disegna la propria, con angoli arrotondati a 12 px (CSS del runner più ritaglio in Flutter), dimensione minima 800×600 e icona nella *tray* tramite AppIndicator.

### 4.2 Backend Go

`go_backend/` usa Gin 1.10 e `godotenv`, ascolta solo su `127.0.0.1:8080` e serve il solo dominio Facebook. Il backend è stato verificato e irrobustito (rimozione del codice JWT morto — middleware mai applicato e dipendenza `golang-jwt` — e dei mock, segreti ripuliti da `.env.example`; un JWT di sessione non è mai stato implementato e resta solo un `TODO` commentato in `go_backend/routes/facebook.go`). La porta 8080 è contesa con un container Docker della workstation, il che è una nota operativa, non architetturale.

### 4.3 Inferenza locale

Il client unico (`ollama_service.dart`) parla **OpenAI `/v1`**, non l'API nativa di Ollama, con *tool calling* nativo e ripiego su un parser a blocchi. I preset (`local_ai_presets.dart`):

| Preset | Endpoint | Note |
|---|---|---|
| `ollama` | `127.0.0.1:11434` | Elenco dei modelli installati |
| `ds4` | `127.0.0.1:8000` | Modello fisso `deepseek-v4-flash`, server su richiesta |
| `llamacpp` | `127.0.0.1:8081` | Qwen3.8-27B; circa 12× più veloce di ds4 secondo le note di progetto |
| `custom` | configurabile | |

Una **riserva** (failover) si sceglie in Impostazioni. I parametri sono cinque profili per uso (Chat, Agente, Sfondo e team, Ricerca, Strumenti rapidi) con **un'unica tabella dei numeri** e una tabella di capacità per motore applicata *per tentativo*; un rifiuto 400 si interpreta prima di dare la colpa al parametro. La velocità è misurata in un solo punto (`InferenceActivity`) e attribuita a un ambito (chat, compito, coda, ricerca).

Dalle note di progetto, una misura su 51 esecuzioni con il modello da 27B: lo sforzo di ragionamento `medium` riduce il tempo di modello di circa il 45–62 % a parità di esito verificato, e `high` è peggiore di entrambi; cache di contesto, *n-gram* e parallelismo non hanno dato effetto.

### 4.4 L'agente

- **Ciclo agentico** (`agentic_runner.dart`): strumenti `write_file`, `run`, `done`, `ask`, `remember`, `propose_update` e altri; modalità Agente/Chat; *autopilot* con tetti (90 minuti, 8 segmenti, 300 000 token).
- **Coda in background** e **orchestrazione di squadra**: pianificatore → persone → sintesi, su una coda seriale; i compiti sopravvivono al riavvio e quelli a metà diventano «interrotti».
- **Domande e conferme come card in chat** (`InteractionBroker`): in background `ask` risponde «decidi tu».
- **MCP**: client scritto a mano (stdio JSON-RPC) con *trust gate* per server (non fidato = chiede in chat, rifiuta in background), più un **server MCP** proprio (`brainiac_mcp_server.dart`, pacchettizzato come `.mcpb`) che espone a assistenti esterni progetti, chat, memoria, mappa del codice e dipendenti.
- **Sicurezza deterministica**: `CommandGuard` per i comandi, quoting POSIX provato per esecuzione dopo una vulnerabilità di *command injection* trovata e corretta, mandati che restringono cartelle e strumenti e non li allargano mai.
- **Motore decisioni** facoltativo (Rizzo Flow, `127.0.0.1:8017`): solo per aggiungere cautela.
- **GitHub**: client `gh` in sola lettura più uno strumento che pubblica e fa push *dopo un sì*; la capacità di pubblicazione è separata e confermata o rifiutata.

### 4.5 Persistenza e memoria

Questa è la sezione che risponde alla domanda dell'utente.

| Dato | Dove sta | Tecnologia |
|---|---|---|
| Automazioni e loro log, compiti, log | `brainiac_automation.db` | **SQLite** via `sqflite` / `sqflite_common_ffi` (4 tabelle: `tasks`, `logs`, `automations`, `automation_logs`) |
| Impostazioni, viste dei grafi, promemoria | preferenze | `shared_preferences` |
| Segreti | portachiavi | `flutter_secure_storage` (ancora linkato nel runner Linux, senza importatori) |
| Grafo di conoscenza (progetti, file, esecuzioni, scritture) | `~/.brainiac/knowledge_graph.json` | JSON, con copia di sicurezza nelle migrazioni |
| Memoria, competenze e regole di un progetto | `.brainiac/memory.md`, `skills/<slug>.md`, regole | Markdown, composti nel contesto (regole → memoria → competenze) |
| Identità, fonti, proposte, ricerche | `.brainiac/…` | JSON e Markdown; gli agenti non li scrivono, solo `propose_update` |
| Approvazioni «sempre per questo progetto» (solo MCP) | `~/.brainiac/approvals.json` | JSON, mai dentro il progetto |
| Vault di Obsidian | cartella dell'utente | Markdown con manifest di impronte e registro, **proiezione** della memoria |

**Non c'è un database vettoriale e non c'è un modello di embedding.** In particolare:

- **Obsidian** è un editor e visualizzatore di Markdown; qui è installato come Flatpak e usato come *vista* del vault che l'app scrive (`lib/features/ai_assistant/vault/`). Non effettua ricerca semantica per conto dell'app.
- **Supabase** non è usato dall'app. `supabase_flutter` è in `pubspec.yaml` ma nessun `import` lo richiama. Sulla workstation esiste uno stack Docker con Supabase, llama.cpp, Open WebUI e ComfyUI (note di infrastruttura), ma l'app non vi si collega.
- **graphify** produce un grafo del codice con simboli, usato per orientarsi sul repository; è un grafo, non un indice di vettori.

### 4.6 Recupero della conoscenza oggi

Il recupero è **lessicale e strutturale**:

- il **contesto di progetto** è composto, non interrogato: l'agente riceve regole, memoria e competenze intere;
- la **mappa del codice** (`code_map`, `code_dependents`) risponde a domande strutturali (import, dipendenti, esecuzioni) a partire dai sorgenti Dart; per i simboli si ricorre a graphify;
- il **linguaggio di query dei grafi** (`graph_query.dart`) offre filtri, gruppi e ricerca testuale;
- la **ricerca web** passa da SearXNG (container su loopback), con ripiego su DuckDuckGo;
- **Approfondisci** orchestra fonti e NotebookLM (CLI `nlm`, servizio esterno di Google) per sintesi su fonti.

Una misura del progetto è istruttiva: sul modello locale da 27B, solo la mappa del codice nel pianificatore ha superato la verifica; i suoi derivati (riassunto, strumento, interfaccia) non facevano leggere meno file né finire prima. Questo avverte che **più contesto non è automaticamente un miglior recupero**, e che ogni nuovo meccanismo va misurato.

### 4.7 Osservabilità

Esportazione **Prometheus** nell'app (`/metrics` su `:9464`, anche verso il bridge Docker), **OTLP** verso openlit (`:4318`, un *span* per esecuzione), **Grafana** con cruscotti, **host network** su loopback, e un *client* Prometheus dentro l'app per le sonde. Le esecuzioni dell'agente sono registrate nel grafo di conoscenza e visibili in una schermata dedicata; il registro dei costi è un'altra vista.

### 4.8 Voce

Ctrl+M ascolta in ogni sezione. **Handy** (`/usr/bin/handy`, circa 0,5 s a frase) trascrive, con **whisper.cpp** (modello ggml-small) come riserva; **Piper** (voce italiana `it_IT-paola`) sintetizza. Le approvazioni non passano mai dalla voce; i comandi distruttivi chiedono un clic.

### 4.9 Telefoni e dispositivi

Il *device link* (`:9465`, `DeviceLinkServer`) è **solo TLS**: certificato autofirmato creato con `openssl`, impronta SHA-256 nel QR e *pinning* sul telefono; invito monouso di 10 minuti, poi un token per dispositivo. Oltre all'audio ci sono sessioni dati per la chat del PC. Android è il volto «telefono» della stessa app; l'iPhone ha un'app compagna SwiftUI (`mobile/brainiacplus_ios/`) i cui test del protocollo girano su Linux.

### 4.10 Sicurezza e governo delle dipendenze

File *locked* da toccare solo su richiesta; politica sulle dipendenze (publisher verificato e licenza permissiva sì, plugin nativi o copyleft chiedendo); niente segreti nel repository; nessun comando distruttivo senza approvazione. È una scelta di perimetro: l'app esegue comandi, legge file e apre il microfono, quindi ogni pacchetto è codice di terzi dentro quel perimetro.

### 4.11 Qualità

Tre cancelli prima di dichiarare «fatto»: formattazione, analisi statica e test, con copertura minima dell'80 % (90 % per il codice critico). Le guardie architetturali sono test che leggono i sorgenti (colori, glifi, numeri che devono coincidere tra Dart e codice nativo). Il progetto ha anche test dal vivo opt-in (`*_LIVE=1`) e banchi di misura.

## 5. Domanda di ricerca: serve un database vettoriale?

### 5.1 Che cosa guadagnerebbe l'app

Un indice semantico serve dove la domanda non condivide parole con la risposta: «quella volta che ho sistemato il caricamento dei dati» contro una nota che dice «fix del loader». Oggi la memoria dei progetti cresce come testo composto nel contesto; oltre una certa dimensione il contesto non basta e la selezione per parole chiave perde richiamo. Il caso d'uso più forte è la **memoria a lungo termine tra progetti e conversazioni** (il vault, le note delle esecuzioni, le fonti di Approfondisci), non il codice, per cui la mappa strutturale resta superiore.

### 5.2 Vincoli del progetto sulla soluzione

1. Solo loopback; niente servizi in rete.
2. Una sola inferenza per volta sulla GPU: un modello di embedding **non può competere** con il modello di chat, quindi va su CPU o in coda serializzata.
3. Politica sulle dipendenze: un pacchetto Dart nuovo con publisher verificato è lecito; un plugin nativo o un'estensione caricata a runtime richiede il via libera.
4. Il grafo e il vault sono già la forma canonica della memoria: l'indice deve essere **derivato e ricostruibile**, mai fonte di verità.

### 5.3 Opzioni confrontate

| Opzione | Che cos'è | Pro | Contro per questo progetto |
|---|---|---|---|
| **SQLite FTS5** | Ricerca full-text con BM25, nel SQLite già presente | Zero nuove dipendenze; recupero lessicale solido; ricostruibile | Non semantico |
| **sqlite-vec** | Estensione SQLite per vettori, ricerca esatta (*brute force*) | Stesso file e stesso motore di FTS5; nessun servizio; adatto a decine di migliaia di vettori | Va caricata come estensione nativa con `sqflite_common_ffi` (richiede il via libera); non ha indice approssimato maturo |
| **pgvector su Supabase locale** | Postgres con HNSW/IVFFlat | Indici approssimati, SQL, già in infrastruttura sulla workstation | Un servizio Docker in più da tenere acceso; l'app oggi non parla con Supabase; sproporzionato per un utente |
| **Qdrant** | Server di vettori (Rust), REST/gRPC | Filtri su metadati, HNSW, prestazioni | Un processo in più; la 8080 e altre porte sono già contese |
| **LanceDB** | Libreria incorporata (Rust), formato colonnare | Incorporato, buono per dataset grandi | Nessun binding Dart: servirebbe un processo ausiliario |
| **Chroma / FAISS** | Archivio Python / libreria C++ | Diffusi | Ambienti Python da mantenere, nessun binding Dart |
| **Plugin di Obsidian** | Ricerca semantica nell'editor | Nessun codice nell'app | Terze parti da valutare, mai richiamabili dall'agente; da verificare |

Per la scala attesa (un utente, decine di migliaia di frammenti), la ricerca esatta di `sqlite-vec` è sufficiente: gli indici approssimati come HNSW (Malkov e Yashunin, 2016) pagano su scale molto maggiori.

### 5.4 Raccomandazione a fasi

**Fase 0 — misurare il bisogno (nessun codice).** Registrare per due settimane le domande dell'agente alla memoria che non trovano ciò che esiste (richiamo mancato), usando l'infrastruttura di osservabilità già presente.

**Fase 1 — FTS5.** Un indice full-text sulle note del vault, sulla memoria dei progetti e sulle fonti, derivato e ricostruibile, esposto come strumento `recall` all'agente e come tool del server MCP. È la mossa a rischio minimo e va misurata contro la linea di base.

**Fase 2 — vettori, solo se la Fase 1 lascia un richiamo insufficiente.** `sqlite-vec` nello stesso file, con un modello di embedding locale servito da llama.cpp (`/v1/embeddings`) su CPU o in coda dietro `InferenceGate`; candidati da valutare: modelli di embedding multilingue piccoli, vista la lingua italiana dell'utente. **Ricerca ibrida** (BM25 più vettori, fusione per ranghi) invece di vettori soli.

**Fase 3 — GraphRAG sul grafo esistente.** Il progetto possiede già un grafo di conoscenza; collegare il recupero semantico ai vicini nel grafo (come in Edge et al., 2024) sfrutta un capitale che altri sistemi devono costruire.

Il criterio di arresto è quello già applicato nel progetto: ogni fase passa solo se un esperimento su compiti reali mostra un miglioramento che il rumore non spiega.

## 6. Altre tecnologie candidate

Ordinate per rapporto tra beneficio atteso e costo; tutte da validare.

| # | Tecnologia | Beneficio atteso | Costo / rischio |
|---|---|---|---|
| 1 | **Isolamento dell'agente** (Landlock, bubblewrap o Firejail per i comandi dell'agente) | Riduce il danno di un comando errato oltre il solo `CommandGuard` | Medio; compatibilità con i toolchain dei progetti |
| 2 | **Decodifica vincolata da grammatica** (GBNF di llama.cpp) per le chiamate di strumento | Meno parse falliti sul modello locale | Basso; da misurare sul 27B |
| 3 | **Suite di valutazione di regressione** sui compiti dell'agente, con esito verificato (esiste già il pilota `verify`) | Impedisce regressioni silenziose quando cambiano modello o parametri | Medio; GPU occupata durante la misura |
| 4 | **Retrieval ibrido** (sezione 5) | Memoria a lungo termine | Medio |
| 5 | **Convenzioni semantiche OpenTelemetry per la GenAI** negli span esistenti | Cruscotti confrontabili tra motori | Basso |
| 6 | **Sincronizzazione locale-first** tra desktop e telefono (CRDT o registro di operazioni) per memoria e chat | Il telefono smette di essere solo un telecomando | Alto |
| 7 | **Modello sul telefono** (llama.cpp su Android) per risposte offline brevi | Autonomia | Alto; batteria e memoria |
| 8 | **Runner Windows** | Copertura di piattaforma | Alto; non è un obiettivo dichiarato |
| 9 | **SBOM e verifica delle dipendenze** | Supply chain più controllata; si accorda con la politica sulle dipendenze | Basso |
| 10 | **Potatura delle dipendenze inutilizzate** (`supabase_flutter`, `fl_chart`, `font_awesome_flutter`, `flutter_secure_storage`) | Meno superficie di attacco e meno peso del binario | Basso, ma richiede il via libera dell'utente |

Alcune opzioni sono state **già escluse con misura** e non vanno riproposte senza fatti nuovi: cache di contesto, *n-gram* e parallelismo sul modello locale (nessun effetto), e batching di tipo vLLM (non serve a una coda seriale e occuperebbe quasi tutta la VRAM).

## 7. Minacce alla validità

- **Selezione**: l'analisi è statica; un uso dinamico (reflection, caricamento da percorso) potrebbe sfuggire a un `grep` di `import`. L'assenza di `supabase_flutter` negli import è però coerente con il debito noto già annotato per altre dipendenze.
- **Stato del modello**: i numeri di velocità e di sforzo di ragionamento riguardano un singolo modello, una singola GPU e una singola data.
- **Prospettiva**: le raccomandazioni assumono un utente singolo; un uso multiutente cambierebbe l'equilibrio tra sqlite-vec e un servizio dedicato.

## 8. Conclusioni

BrainiacPlus è un sistema con molta strumentazione per *eseguire* e *osservare* (agente, coda, MCP, osservabilità, sicurezza deterministica) e pochissima per *ricordare semanticamente*: la memoria è testo composto e un grafo strutturale. Non c'è un database vettoriale, e la scelta più coerente con vincoli e filosofia del progetto non è aggiungerne uno subito, ma **misurare il richiamo mancato, introdurre FTS5, e adottare sqlite-vec con ricerca ibrida solo se i dati lo giustificano**. Supabase e Obsidian non sono la risposta a questa domanda: il primo è oggi una dipendenza inutilizzata, il secondo una vista.

## Riferimenti

**Nel repository.** `.claude/CLAUDE.md`; `.github/agents/AI_VISION.md`; `pubspec.yaml`; `go_backend/go.mod`; `lib/core/services/local_ai_presets.dart`; `lib/core/services/ollama_service.dart`; `lib/core/services/inference_activity.dart`; `lib/core/database/`; `lib/features/ai_assistant/` (`knowledge/`, `vault/`, `mcp/`, `research/`, `observability/`); `lib/core/graph/`; `lib/core/model_params/`; `lib/features/devices/`; `docs/superpowers/specs/`.

**Letteratura e progetti.**
- Lewis, P. et al. (2020). *Retrieval-Augmented Generation for Knowledge-Intensive NLP Tasks.* arXiv:2005.11401.
- Yao, S. et al. (2022). *ReAct: Synergizing Reasoning and Acting in Language Models.* arXiv:2210.03629.
- Malkov, Y. e Yashunin, D. (2016). *Efficient and robust approximate nearest neighbor search using Hierarchical Navigable Small World graphs.* arXiv:1603.09320.
- Edge, D. et al. (2024). *From Local to Global: A Graph RAG Approach to Query-Focused Summarization.* arXiv:2404.16130.
- Robertson, S. e Zaragoza, H. (2009). *The Probabilistic Relevance Framework: BM25 and Beyond.* Foundations and Trends in Information Retrieval.
- SQLite FTS5: <https://sqlite.org/fts5.html> · sqlite-vec: <https://github.com/asg017/sqlite-vec> · pgvector: <https://github.com/pgvector/pgvector> · llama.cpp: <https://github.com/ggml-org/llama.cpp> · Model Context Protocol: <https://modelcontextprotocol.io> · OpenTelemetry: <https://opentelemetry.io>.
