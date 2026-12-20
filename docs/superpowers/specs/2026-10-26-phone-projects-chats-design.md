# M2 — Progetti e chat del PC sul telefono

Data: 2026-10-26 · Stato: **Android fatto, 2026-11-04** (vedi «Esito» in fondo;
la richiesta di allora era «crea solo un piano, poi lo inietteremo con il loop»). Roadmap:
[`2026-10-25-mobile-roadmap-design.md`](2026-10-25-mobile-roadmap-design.md).
Le scelte non dette dall'utente sono mie e marcate **(mia)**.

## Cosa vuole l'utente

«Dovremmo poter vedere anche le chat e i progetti simultaneamente dal PC,
avviare una nuova chat in un progetto.» Dal telefono:

1. l'elenco dei progetti del PC;
2. le chat di ogni progetto (e quelle globali), lette dal PC;
3. **in diretta**: quello che succede sul PC (un messaggio nuovo, una
   risposta che arriva) si vede sul telefono mentre succede;
4. **nuova chat** in un progetto, e scriverci.

## Stato attuale (verificato sul codice, main `cb1f3c94`)

- Il collegamento: `DeviceLinkServer` su `:9465`, solo TLS con pinning
  (S1), handshake `pair` / `stream` (`device_link_protocol.dart`). Un solo
  flusso audio alla volta; nessun canale «dati».
- Chat: `chatSessionsProvider(projectPath)` (family, `null` = globale) su
  `JsonFileChatSessionsStore`; storia per sessione in
  `JsonFileChatHistoryStore` (`chatHistoryFileName(project, sessionId:)`).
  Il progetto della chat è `activeProjectProvider`, cambiato solo attraverso
  `ChatScopeGate` (`chat_scope.dart`), che rimanda il cambio se un compito
  agente è in corso (`chatTaskRunningProvider`).
- Invio: `aiChatControllerProvider.notifier.sendComposed(text, origin:)`
  (`ComposeOrigin`: composer, retry, suggestion, voice…). La voce in modalità
  Agente **conversa soltanto** (non esegue).
- Progetti: `workspaceProjectsProvider` (`dashboard/controllers/projects_provider.dart`).
- Il server MCP (`mcp/brainiac_mcp_server.dart`) legge già progetti, chat e
  messaggi dagli stessi store: si riusano le stesse funzioni di lettura.
- Telefono Android: `PhoneMicScreen` (solo voce). iPhone: BrainiacMic (solo
  voce, target app mai compilato).

## Progetto

### Trasporto: una «sessione» autenticata accanto al flusso audio

- Nuovo handshake `{"v":2,"type":"session","deviceId","token"}` sullo stesso
  `:9465` TLS. Autenticato come `stream` (token del dispositivo), ma **niente
  audio**: dopo `{"ok":true}` il socket porta JSON richiesta/risposta ed
  eventi spinti dal PC.
- **(mia)** Più sessioni ammesse insieme (telefono + iPhone, o la stessa app
  riaperta), al massimo 2 per dispositivo e 6 in tutto; il flusso audio resta
  uno solo e indipendente.
- Richiesta: `{"id":7,"method":"chats.list","params":{...}}` → risposta
  `{"id":7,"ok":true,"result":{...}}` o `{"id":7,"ok":false,"error":"busy","reason":"…"}`.
- Evento: `{"event":"chat.delta","data":{...}}` (senza `id`).
- Scollegare il dispositivo chiude subito anche le sue sessioni (come il
  flusso, `dropDevice`).

### Metodi (v1)

| Metodo | Parametri | Risultato |
|---|---|---|
| `projects.list` | — | `[{path,name,kind}]` |
| `chats.list` | `project` (null = globali) | `{activeId, sessions:[{id,title,createdAt,updatedAt}]}` |
| `chat.read` | `project, sessionId, limit≤200, before?` | `{messages:[{role,content,at}], more}` |
| `chat.new` | `project` | `{sessionId,title}` |
| `chat.send` | `project, sessionId, text` | `{accepted:true}` (la risposta arriva per eventi) |
| `focus.get` | — | `{project, sessionId}` (cosa mostra il PC adesso) |

### Eventi (spinti a tutte le sessioni)

`chats.changed {project}` · `chat.message {project,sessionId,message}` ·
`chat.delta {project,sessionId,text}` (la risposta in arrivo, al massimo ogni
150 ms) · `chat.done {project,sessionId}` · `focus.changed {project,sessionId}`
· `busy {running}`.

### Invio dal telefono: «simultaneamente col PC» (mia)

`chat.send` porta il PC **sulla stessa chat** (scope del progetto via
`ChatScopeGate`, sessione via `chatSessionsProvider(project).select`) e invia
con `sendComposed(origin: ComposeOrigin.phone)`. PC e telefono guardano la
stessa conversazione; il PC la mostra come se l'avessi scritta lì. Rifiutato
con `busy` se un compito agente è in corso o la chat sta già rispondendo:
mai due invii sovrapposti, mai cambiare chat sotto un compito.

**Sicurezza (mia, da confermare):** `ComposeOrigin.phone` in modalità Agente
**conversa soltanto**, come la voce. Far eseguire l'agente dal telefono è
un permesso **per dispositivo**, spento di default, acceso dal pannello
«Dispositivi» («Può far lavorare l'agente»). Le regole deterministiche
(CommandGuard, trust MCP) valgono comunque.

### Telefono

- Android (`lib/features/phone/`): la schermata diventa a schede **Voce ·
  Progetti**. Progetti → chat del progetto (con «Nuova chat») → chat (messaggi,
  risposta in diretta, campo per scrivere, stato «il Core sta lavorando»).
  Un pulsante «Segui il PC» apre la chat che il PC mostra (`focus.changed`).
- iPhone (BrainiacMic): stesso protocollo, in coda (target app non
  compilabile qui finché non c'è `xtool setup`).
- Fixture JSON condivise (`mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/session_*.json`).

## Non-obiettivi

Allegati e immagini dal telefono (M5), notifiche push (M3), modificare o
cancellare chat dal telefono, rinominare, cambiare modalità Agente/Chat dal
telefono.

## Anti-obiettivi

Il telefono che fa eseguire comandi senza il permesso esplicito del
dispositivo; un invio dal telefono che cambia chat sotto un compito in
corso; una sessione dati che resta aperta dopo lo scollegamento.

## Esito (2026-11-04)

Eseguito a mano, non dal loop, sul branch `claude/phone-m2-chat-fe509a`
(task 1–9 e 11 del piano; il 10 resta da fare).

- **Protocollo**: handshake `session` (`decideLink`, `SessionAccepted`,
  `HandshakeRefusal.sessionLimit`, 2 per dispositivo / 6 in tutto), frame
  costruiti da funzioni pure (`sessionHello`, `sessionCallFrame`,
  `sessionResultFrame`, `sessionErrorFrame`, `sessionEventFrame`) letti dalle
  stesse fixture `session_*.json` da Dart e Swift.
- **Desktop**: `DeviceLinkServer.onRequest/broadcast/sessionCount`;
  `PhoneSessionApi` (`projects.list`, `chats.list`, `chat.read`),
  `PhoneChatActions` (`chat.new`, `chat.send`, `focus.get`),
  `PhoneEventBridge` (`chats.changed`, `chat.message`, `chat.delta`,
  `chat.done`, `focus.changed`, `busy`), tutto instradato da
  `routePhoneRequest` in `device_link_providers.dart`.
- **Permesso**: `ComposeOrigin.phone` conversa soltanto in Agente e Plan,
  con una nota nella chat e la riga corrispondente nel prompt;
  `LinkedDevice.canRunAgent` (spento di default) lo toglie, per
  dispositivo, dal pannello «Dispositivi» con conferma solo
  all'accensione.
- **Android**: `PhoneSessionClient` (pinning come l'audio, riconnessione
  1-2-4…30 s), schede Voce · Progetti, `PhoneChatsList`, `PhoneChatView`.

**Scelte prese eseguendo** (le «(mia)» del piano restano valide):
- `projects.list` risponde `{projects: [...]}` (una mappa, come ogni
  risposta), e `chat.read` porta anche l'`id` di ogni messaggio (serve a
  `before`).
- `chat.delta` porta `messageId` e il testo **intero** fin lì: un compito
  agente posta tante righe, non una risposta sola.
- `busy` è «compito in corso **o** la chat sta rispondendo»; `focus.get` ne
  porta il valore all'apertura.
- `chat.new` è `busy` solo se il progetto è quello che il PC mostra (la
  chat nuova diventa la sua): in un altro progetto non tocca il PC.
- I progetti si rileggono a ogni richiesta (scansione), non dalla cache.
- Il ponte ascolta le chat libere e quelle del progetto mostrato; una chat
  nuova creata dal telefono altrove la annuncia l'instradamento.

**Verificato**: test Dart (server, API, azioni, ponte, client contro un
server TLS vero, widget del telefono) e `swift test` per il protocollo.
**Non verificato dal vivo**: il giro completo telefono ↔ app desktop
(inviare davvero dal telefono con la chat aperta sul PC, due telefoni
insieme, i permessi del pannello con un agente vero).
