# Client MCP — design

**Data**: 2026-08-20
**Stato**: proposed
**Domini**: `ai_assistant`, `core`

---

## 1. Problema

«Come Claude Code, ma con molte più integrazioni» non si risolve scrivendo
un'integrazione per servizio. MCP è un protocollo aperto: un client MCP dà
accesso all'intero ecosistema di server già esistenti — filesystem, git,
database, browser, issue tracker — senza che noi si scriva nulla per ciascuno.

Oggi l'agente ha 8 tool cablati in `AgentToolSchemas`. Dopo questo incremento
ne ha 8 più tutti quelli esposti dai server che l'utente configura.

Il tool calling nativo (branch precedente) era il prerequisito: i tool MCP
vanno offerti al modello come **tool veri** nel campo `tools`, non descritti a
parole in un system prompt.

---

## 2. DIM1 — Logica

### Trasporto

JSON-RPC 2.0 su **stdio**, un messaggio JSON per riga. Ciclo di vita:

1. `initialize` → il server risponde con `protocolVersion` / `capabilities`
2. notifica `notifications/initialized` (senza `id`)
3. `tools/list` → `{tools: [{name, description, inputSchema}]}`
4. `tools/call` con `{name, arguments}` → `{content: [...], isError: bool}`

Formato verificato sulla spec MCP 2025-06-18, non ricordato.

### Namespacing

Un tool MCP entra nel catalogo del modello come **`mcp__<server>__<tool>`**.
Il doppio underscore rende impossibile la collisione con i nomi built-in
(`write_file`, `run`, …), che non ne contengono. Il nome del server viene
sanificato a `[a-zA-Z0-9_-]`.

Questo risolve anche il routing: `AgentToolExecutor` riconosce il prefisso e
delega al registry invece di cercare un tool locale.

### Modello dati

`AgentToolCall` guadagna `ToolType.mcp` più due campi (`mcpTool`,
`mcpArguments`): i suoi campi attuali (`path`, `command`, `url`, …) sono un
insieme chiuso, mentre gli argomenti MCP sono arbitrari e restano JSON grezzo
fino alla chiamata.

`ToolCallParser.parseNative` oggi **scarta** i nomi sconosciuti; d'ora in poi
un nome che inizia con `mcp__` diventa `ToolType.mcp` invece di essere perso.

### Edge case

- **Server che non parte** (comando inesistente) → il registry lo marca fallito
  e prosegue con gli altri; una integrazione rotta non deve azzerare l'agente.
- **Server che muore a metà chiamata** → le richieste pendenti vengono
  completate con errore, mai lasciate appese. È il bug che trasforma un
  processo morto in un run bloccato per sempre.
- **Righe non-JSON su stdout** (server che logga) → saltate, non fatali.
- **Server lento** → timeout per richiesta; il risultato è un errore leggibile
  dal modello, che può cambiare strada.
- **Output enorme** → troncato, come già fa `fetch` a 8000 caratteri.
- **Nessun server configurato** → è il default, e il comportamento è
  esattamente quello di oggi.

---

## 3. DIM2 — Evidenza e scelte

**Trasporto scritto a mano, nessuna dipendenza nuova.** Esistono `mcp_dart`
(2.4.0) e `dart_mcp` del team Dart. Sarebbero la scelta giusta per HTTP/SSE e
OAuth — ma `pubspec.yaml` è **file locked (§7)** e aggiungere una dipendenza
richiede HID (§14). La superficie che serve a noi (initialize, tools/list,
tools/call su stdio) è piccola e stabile: scriverla evita di bloccare il lavoro
su un'approvazione, e non preclude nulla. **Se in futuro servono server HTTP/SSE
o OAuth, la mossa è adottare `dart_mcp` — e quella richiede il tuo ok su
pubspec.yaml.**

**stdio prima di HTTP.** I server MCP più utili in locale (filesystem, git,
sqlite) sono processi stdio. HTTP/SSE serve per i server remoti, che portano
anche il problema auth: fuori scope per la v1.

**Namespace `mcp__server__tool`** invece di un campo separato: il modello vede
un solo elenco piatto di tool, che è come ragiona meglio, e il routing resta
una decisione locale sul nome.

---

## 4. DIM3 — Rischi e mitigazioni

**P(bug critico) ≈ 15%.** Il rischio non è il protocollo, è la gestione di
processi esterni: è lì che si annidano i deadlock.

| Rischio | Mitigazione |
|---|---|
| **Processo morto lascia richieste appese per sempre** | `exitCode` completa tutti i pending con errore; test dedicato |
| Server che non risponde mai | Timeout per richiesta, con errore restituito al modello |
| Server che scrive log su stdout | Righe non-JSON saltate |
| Un server rotto azzera tutti i tool | Ogni server è isolato: fallisce da solo |
| Collisione di nomi con i tool built-in | Prefisso `mcp__`, impossibile per costruzione |
| Output enorme che riempie il contesto | Troncamento |

### Sicurezza — da dire chiaramente

Due cose che la spec MCP stessa segnala e che vanno scritte, non sottintese:

1. **Configurare un server MCP significa lanciare un processo arbitrario** con
   i permessi dell'utente. È lo stesso livello di fiducia del tool `run`, che
   però passa dal `CommandGuard`. Il default resta **nessun server
   configurato**, e l'aggiunta è un'azione esplicita dell'utente.
2. **Le descrizioni dei tool MCP sono testo di terze parti che finisce nel
   contesto del modello.** È superficie di prompt injection: un server ostile
   può provare a dirigere l'agente. La spec dice che i client *devono*
   considerare non fidate le annotazioni dei tool salvo server fidati. Per la
   v1 questo è documentato, non mitigato tecnicamente; la mitigazione (conferma
   umana sulle chiamate MCP) è il passo successivo.

---

## 5. Non in scope

- **Trasporto HTTP/SSE e OAuth** — richiede `dart_mcp` e quindi HID su pubspec.
- **Resources e prompts MCP** — solo i tool per la v1; sono la parte che paga.
- **Conferma umana per chiamata MCP** — la spec la raccomanda, e va fatta, ma
  è un incremento a sé con la sua UI.
- **`notifications/tools/list_changed`** — i tool si rileggono all'avvio.

---

## 6. Verifica

- Handshake completo contro un server MCP finto in-process.
- `tools/list` → schemi namespaced nel catalogo del modello.
- `tools/call` → risultato testuale restituito al runner.
- `isError: true` → risultato marcato fallito, non silenziosamente ok.
- Processo che muore con richieste in volo → completate con errore.
- Server che non parte → gli altri continuano a funzionare.
- Nessun server → catalogo e comportamento identici a oggi.
- `flutter analyze` 0 errori, `flutter test` verde.
