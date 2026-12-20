# Gateway Go: correzioni dalla revisione dopo il merge (2026-11-24) — piano

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** chiudere i due critici e i tre importanti trovati da DEV B+ rivedendo le correzioni
della parte A dopo il merge (main `a7222ebe`), più i minori negli stessi file.

**Architecture:**
- I file di progetto che l'app legge da sola (regole, descrizione, memoria, piano, skill)
  non portano più un token nel contesto. Se il loro percorso fisico è una cartella dei
  token vengono rifiutati, e il contesto composto passa dallo scrubber dei segreti.
- Le scritture di contabilità in `.brainiac/` non seguono più un link.
- Il controllo dei segreti confronta il percorso fisico con le cartelle dei token risolte.
- Claude Desktop ha un file del token suo, che il ponte 1.1.0 non legge: i client Desktop
  della parte A si revocano all'avvio.

**Tech Stack:** come la parte A; nessuna dipendenza nuova.

**Spec:** `docs/superpowers/specs/2026-11-22-go-gateway-design.md` (§6.3, §6.7).
**Revisione:** file di DEV B+ `review-gateway-fixes-a7222ebe.txt`, copia in
`.superpowers/review/` del worktree; gli id dei rilievi sono i suoi.

## Global Constraints

- I vincoli del piano `2026-11-23-gateway-review-fixes.md` e della parte A, con il ramo
  `fix/gateway-review-2` da `main`.
- Nessun token di client o di Meta arriva a un modello. Vale per il prompt della chat, il
  contesto dell'agente, una risposta MCP o un allegato.
- Nessuna scrittura dell'app segue un link verso una cartella dei token.
- Il ponte 1.1.0 non trova più un token valido sul disco.

## Review Focus

- **Un clone con `AGENTS.md -> ../../.brainiac/gateway/claude-code.token`**: né la chat, né
  il contesto dell'agente, né `project_context` o `read_memory` via gateway contengono il
  token. Test in G1.
- **`remember` con `memory.md` link a un token**: rifiutato, e il file del token resta
  intatto. Test in G1.
- **`~/.brainiac` spostato su un altro disco con un link**: un link del progetto alla
  cartella vera è rifiutato. Test in G1.
- **Estensione 1.1.0 ancora installata**: dopo l'avvio dell'app, `desktop.token` non c'è
  più e i client Desktop della parte A sono revocati; il ponte vecchio usa la sua riserva
  stdio. Test in G2.
- **grep in una cartella che un link porta fuori dal progetto**: i risultati si aprono con
  `read_file`. Test in G4.

---

### Task G1 (Dart): niente token dal contesto, dalla memoria e dai link

Rilievi: `context-loaders-read-tokens-through-links` (critico),
`remember-writes-token-file-through-link`, `secret-path-check-matches-names-not-the-folder`
(importanti).

**Files:**
- Modify: `lib/features/ai_assistant/models/execution_policy.dart` (`isGatewaySecretPath`)
- Modify: `lib/features/ai_assistant/services/project_context.dart`,
  `project_rules_service.dart`, `project_memory_service.dart` e i lettori di descrizione,
  piano e skill che `projectAssistantContext` usa
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (allegati),
  `tool/brainiac_mcp_server.dart` (risposte di `project_context` e `read_memory`)
- Modify: `gateway/internal/mcpfront/front.go` (filtro `bpgw_` sui risultati)
- Modify: le scritture di contabilità che seguono link: `remember` (agente e MCP), `apps
  link` (`project_craft_link.dart`), i pannelli Regole e Memoria, le proposte accettate

**Interfaces:**
- `isGatewaySecretPath(path)` confronta anche il percorso fisico con
  `realpath(~/.brainiac/gateway)` e `realpath(~/.brainiac/social)`, risolti una volta e
  tenuti in memoria. Resta anche il controllo per nome.
- Un lettore di file di progetto per l'app: rifiuta un percorso fisico dentro le cartelle
  dei token. Il testo letto passa da `scrubGatewaySecrets` con i valori noti (client e
  social).
- `projectAssistantContext`, `project_context` e `read_memory` (anche via gateway) e gli
  allegati della chat passano dallo stesso scrubber.
- Le scritture di contabilità in `<progetto>/.brainiac/` non seguono un link:
  - un `memory.md` o `rules.md` che è un link si rifiuta con un messaggio chiaro;
  - un file temporaneo si crea in esclusiva, con un nome casuale.
- Il fronte Go oscura `bpgw_` seguito da 43 caratteri in ogni risultato che manda ai client.
- Le scritture degli strumenti dei file dell'agente (`write_file`, `edit_file`) rifiutano un
  percorso fisico dentro `realpath(~/.brainiac)`, anche attraverso un link del progetto. Lì
  stanno lo stato e le scelte dell'app: `agent_sandbox.json` (Docker per progetto),
  `approvals.json` e `cloud_engines.json`. L'agente le può leggere, non cambiare. Il lato
  `run` lo copre la sandbox di B1c, che monta `~/.brainiac` in sola lettura.

- [ ] **Step 1: test che falliscono** (HOME temporanea, token veri fatti da `newGatewayToken`)
  - Un clone con `AGENTS.md` e `.brainiac/memory.md` link ai token: `projectAssistantContext`,
    il corpo inviato al motore dalla chat, `project_context` e `read_memory` via
    `GatewayMcpBackend` non contengono nessun token.
  - `remember` (agente e MCP) con `memory.md` link a un token: rifiutato, il file del token
    non cambia.
  - `~/.brainiac -> data/brainiac`: un link del progetto a `data/brainiac` è rifiutato per
    lettura, scrittura, elenco e grep.
  - Go: un risultato con `bpgw_…` arriva oscurato.
- [ ] **Step 2:** → FAIL. **Step 3:** implementa. **Step 4:** → PASS; gate Flutter e
  `gateway/gate.sh` verdi.
- [ ] **Step 5: Commit** — `fix(agent): no token reaches a model through project files, memory or a moved ~/.brainiac`.

### Task G2: Claude Desktop ha un file del token suo; i client della parte A si revocano

Rilievi: `build-1-old-1.1.0-extension-still-leaks-desktop-token` (critico);
`partA-desktop-token-not-rotated` (minore).

**Files:**
- Modify: `gateway/cmd/brainiac-gateway/main.go` (file del token di difetto del ponte,
  `Version` 0.3.0), `gateway/internal/bridge/bridge.go` (`clientInfo` del ponte con la
  versione vera)
- Modify: `lib/core/gateway/gateway_client.dart`,
  `lib/features/connections/gateway/gateway_providers.dart` (migrazione all'avvio),
  `gateway_clients_card.dart` («Aggiungi Claude Desktop» scrive il file nuovo; avviso)
- Modify: `tool/mcpb/manifest.json` (1.3.0), `mcpb_sidecar.dart` (`kMcpbMinVersion` 1.3.0),
  le ricette e i documenti che dicono 1.2.0

**Interfaces:**
- Il file del token di Claude Desktop diventa `~/.brainiac/gateway/claude-desktop.token`.
  È il default del ponte nuovo e lo scrive «Aggiungi Claude Desktop».
- All'avvio, prima che il gateway parta, la migrazione:
  - revoca ogni client Claude Desktop il cui SHA-256 non corrisponde a
    `claude-desktop.token`;
  - cancella `desktop.token`, se c'è;
  - mostra una volta l'avviso: reinstallare l'estensione 1.3.0, premere «Aggiungi Claude
    Desktop», riavviare Claude Desktop.
- Il ponte 1.1.0 o 1.2.0 cerca `desktop.token`, non lo trova e usa la sua riserva stdio.
- Il ponte annuncia `brainiac-bridge` con la versione del gateway, non 0.1.0.

- [ ] **Step 1: test che falliscono**
  - All'avvio con un client Desktop e `desktop.token`: client revocato, file cancellato,
    avviso. Un client Desktop con `claude-desktop.token` giusto resta.
  - Il ponte senza `--token-file` legge `claude-desktop.token`.
  - Il manifest è 1.3.0 e il sidecar vuole 1.3.0.
- [ ] **Step 2:** → FAIL. **Step 3:** implementa. **Step 4:** → PASS; i due gate verdi.
- [ ] **Step 5: Commit** — `fix(gateway): Claude Desktop gets its own token file; part A Desktop clients are revoked`.

### Task G3 (Go e build): minori del bordo, del ponte e di CMake

Rilievi: `edge-pipeline-pin`, `bridge-misleading-unreachable`,
`build-2-min-go-copy-drifts-from-go-mod-and-the-reason-stays-hidden` (minori).

**Files:**
- Modify: `gateway/internal/edge/edge.go`, `gateway/internal/bridge/bridge.go` e i loro test
- Modify: `linux/CMakeLists.txt` e il suo test di guardia

**Interfaces:**
- `/health` ha un tempo massimo di scrittura, così una richiesta in pipeline non tiene ferma
  una connessione. Lo stream MCP non cambia.
- Dopo un 401 il ponte dice che il token non vale più e di premere di nuovo «Aggiungi …»,
  non «è chiuso».
- CMake legge la versione minima di Go da `gateway/go.mod`, non da una copia, e il motivo
  del salto si vede nell'output di Flutter.

- [ ] **Step 1–4:** test che falliscono, implementazione, PASS, `gateway/gate.sh` verde.
- [ ] **Step 5: Commit** — `fix(gateway): health write deadline, honest 401 message, Go floor read from go.mod`.

### Task G4 (Dart e documenti): grep apribile, testi della card, documenti

Rilievi: `grep-through-link-shows-unopenable-paths` (importante); `card-says-token-shown-once`,
`build-3-claude-code-removal-step-misses-local-registrations` (minori).

**Files:**
- Modify: `lib/features/ai_assistant/services/agent_tool_executor.dart` (`shown()` di grep)
- Modify: `lib/features/connections/gateway/gateway_clients_card.dart`,
  `gateway_bridge_command.dart`
- Modify: `.claude/CLAUDE.md` (voce **Gateway**), `docs/mcp-server.md`, la nota della spec
  in §6.7

**Interfaces:**
- Un risultato di grep raggiunto attraverso un link del progetto si mostra col percorso del
  link (relativo al progetto), che `read_file` ed `edit_file` aprono.
- La card non dice più che il token si vede una volta sola.
- Il passo di rimozione di Claude Code dice che una registrazione `local` va tolta in ogni
  cartella dove era stata aggiunta (`claude mcp list` lì lo mostra).
- Documenti:
  - i lettori del contesto e la memoria non seguono i link verso i token;
  - Desktop ha `claude-desktop.token` ed estensione 1.3.0;
  - la nota RF4 corretta: i link fuori dal progetto riguardavano anche i token, attraverso
    il contesto.

- [ ] **Step 1–4:** test che falliscono (grep via `packages/common -> ../../common` →
  `read_file` ed `edit_file` del risultato riescono), implementazione, PASS, gate verdi.
- [ ] **Step 5: Commit** — `fix(agent): grep hits through a link open with read_file; card and docs follow`.

### Task G5 (Dart e Go): un filtro solo per ogni testo che esce dal cuore

Rilievi: `vault-2`, `vault-3`, `vault-4` (critici) della revisione della copia cifrata del
`.env` (DEV B+, 2026-11-24, main `c6911766`; copia in `.superpowers/review/` del worktree:
`review-env-vault-c6911766.txt`, righe 5–27). Sono della stessa famiglia di G1, ma per la
chiave age in `~/.brainiac/env_vault`.

**Files:**
- Modify: il lettore dei file di progetto di G1 (le cartelle rifiutate), lo scrubber di G1
  (un'unica funzione per l'uscita)
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (prompt di sistema,
  contesto del runner `_authoredContextFor`, `_recordRun`)
- Modify: `lib/features/ai_assistant/mcp/brainiac_mcp_server.dart` (il wrapper `_tool` e le
  risorse)
- Modify: `gateway/internal/mcpfront/front.go` (il filtro di G1 impara la chiave age)

**Interfaces:**
- `String scrubOutgoing(String text)`, un nome a scelta purché unico. È un solo filtro per
  tutto ciò che esce dal cuore e mette insieme `scrubGatewaySecrets` (con i valori noti),
  `hideAgeSecretKeys` e `hideCloudKeys`.
- Il filtro si applica:
  - al prompt di sistema della chat (oggi il blocco delle regole non passa da nessun filtro)
    e al contesto del runner;
  - a ogni risultato degli strumenti MCP e a ogni risorsa (`read_chat`, `list_chats`,
    `agent_runs`, `project_context`, `read_memory` e le altre), nel wrapper del server;
  - alla richiesta che `_recordRun` registra, cioè l'etichetta del grafo in
    `knowledge_graph.json`, `agent_runs` e `gen_ai.prompt` di OTLP.
- I lettori di G1 rifiutano anche `~/.brainiac/env_vault`, oltre a `gateway` e `social`, con
  il confronto per percorso fisico.
- Il fronte Go oscura anche `AGE-SECRET-KEY-1…`.

- [ ] **Step 1: test che falliscono** (chiave age finta nel formato vero)
  - `.brainiac/rules.md` link al file della chiave: né il prompt di sistema inviato al
    motore, né il contesto del runner, né `project_context` e `read_memory` contengono la
    chiave.
  - `remember` con `memory.md` link al file della chiave: rifiutato, il file non cambia.
  - Una chiave incollata in chat: `read_chat` via MCP non la contiene.
  - Una richiesta in modalità Agente che contiene la chiave: l'etichetta del grafo,
    `agent_runs` e il corpo OTLP non la contengono.
  - Go: un risultato con una chiave age arriva oscurato.
- [ ] **Step 2:** → FAIL. **Step 3:** implementa. **Step 4:** → PASS; gate Flutter e
  `gateway/gate.sh` verdi.
- [ ] **Step 5: Commit** — `fix(agent): one scrub for every text that leaves the core (tokens, age key, cloud keys)`.
