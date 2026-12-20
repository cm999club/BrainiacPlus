# M2 — Progetti e chat sul telefono: Implementation Plan

> **Stato 2026-11-04:** task 1–9 e 11 fatti a mano sul branch `claude/phone-m2-chat-fe509a`. **Task 10 (schede SwiftUI dell'iPhone) saltato**: non si può costruire né verificare qui (serve `xtool setup`). Il resto del piano è invariato.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. **Pensato per il dev-loop**: ogni task è un ciclo (un micro-change, gate verde, un branch `loop/…`). La coda pronta da incollare in `TASKS.md` è in fondo.

**Goal:** dal telefono vedere progetti e chat del PC in diretta, aprire una chat nuova in un progetto e scriverci.

**Architecture:** una «sessione» autenticata (token del dispositivo, TLS di S1) accanto al flusso audio su `:9465`: JSON richiesta/risposta + eventi spinti. Lato PC un'API pura sopra gli store esistenti delle chat e un ponte Riverpod che spinge gli eventi e porta il PC sulla chat scelta dal telefono. Lato telefono un client di sessione e le schede Voce · Progetti.

**Tech Stack:** Flutter/Dart, Riverpod, dart:io WebSocket TLS; Swift 6 (BrainiacLink) per l'iPhone.

**Spec:** `docs/superpowers/specs/2026-10-26-phone-projects-chats-design.md`

## Global Constraints

- Stessa porta `:9465`, solo TLS; la sessione si autentica col token del dispositivo come `stream` (`deviceTokensMatch`), mai con l'invito.
- Al massimo 2 sessioni per dispositivo, 6 in tutto; oltre: rifiuto `sessionLimit`.
- `chat.read`: `limit` ≤ 200; `chat.delta` al massimo ogni 150 ms per chat.
- Invio dal telefono: `ComposeOrigin.phone`; in modalità Agente conversa soltanto, salvo `LinkedDevice.canRunAgent == true` (default `false`).
- Un invio è rifiutato con `busy` se `chatTaskRunningProvider` è vero o la chat attiva sta rispondendo (`AiChatState.isLoading`).
- `project` è sempre uno dei progetti di `workspaceProjectsProvider` (o `null` = globali): un path qualunque è `badProject`, come fa il server MCP (`_knownProject`).
- `sessionId` validato come fa il server MCP (`_checkSessionId`): niente path fuori dalla cartella.
- Nessuna dipendenza nuova, nessun file locked (`lib/main.dart`, `android/app/`, `pubspec.yaml`).
- Gate: `dart format lib test && flutter analyze && flutter test`; per i task iOS anche `swift build && swift test` in `mobile/brainiacplus_ios`.

## Review Focus

- Dispositivo scollegato mentre ha una sessione aperta: la sessione si chiude subito, nessun evento dopo.
- `chat.send` mentre un compito agente lavora su un altro progetto: `busy`, il PC non cambia chat.
- `chat.read` con `sessionId` tipo `../../x`: `badSession`, nessun file letto fuori dalla cartella.
- Due telefoni collegati: entrambi ricevono gli eventi; il secondo invio durante una risposta è `busy`.
- Testo dal telefono in modalità Agente senza `canRunAgent`: la risposta dice che dal telefono si conversa soltanto, nessuno strumento eseguito.

---

### Task 1: Handshake `session` nel protocollo (puro)

**Files:** Modify `lib/core/services/device_link/device_link_protocol.dart`, `lib/core/services/audio_handshake.dart` (rifiuto `sessionLimit`). Create fixtures `mobile/brainiacplus_ios/Tests/BrainiacLinkTests/Fixtures/session_request.json`, `session_unknown_device.json`. Test: `test/core/services/device_link_protocol_test.dart`, `test/core/services/device_link_fixtures_test.dart`.

**Interfaces — Produces:** `class SessionAccepted extends LinkDecision { final LinkedDevice device; }`; `decideLink(..., int sessionsOfDevice = 0, int sessionsTotal = 0)`; costanti `maxSessionsPerDevice = 2`, `maxSessionsTotal = 6`; `HandshakeRefusal.sessionLimit`.

- [x] Test: token giusto → `SessionAccepted` anche con `busy:true` e `listening:false` (la sessione non è audio); token sbagliato → `unknownDevice`; 2 sessioni del dispositivo → `sessionLimit`; 6 totali → `sessionLimit`; fixture `session_request.json` → `session`.
- [x] FAIL → implementare → PASS; commit `feat(device-link): an authenticated data session beside the audio stream`.

### Task 2: Sessioni nel server

**Files:** Modify `lib/core/services/device_link/device_link_server.dart`. Test: `test/core/services/device_link_server_test.dart`.

**Interfaces — Produces:** `DeviceLinkServer(..., Future<Map<String, Object?>> Function(String deviceId, String method, Map<String, Object?> params)? onRequest)`; `void broadcast(String event, Map<String, Object?> data)`; `int get sessionCount`. `dropDevice(id)` chiude anche le sue sessioni; `close()` le chiude tutte.

- [x] Test (TLS con `testLinkIdentity`): sessione accettata, richiesta `{"id":1,"method":"x"}` → risposta con lo stesso `id`; eccezione in `onRequest` → `{"id":1,"ok":false,"error":"internal"}` e la sessione resta viva; messaggio non JSON o senza `id`/`method` ignorato; `broadcast` arriva a 2 sessioni; `dropDevice` chiude la sessione; binari su una sessione ignorati.
- [x] FAIL → implementare → PASS; commit `feat(device-link): sessions carry requests and pushed events`.

### Task 3: API di lettura del PC (pura)

**Files:** Create `lib/features/devices/phone_api/phone_session_api.dart`. Test: `test/features/devices/phone_session_api_test.dart` (cartelle temporanee, store veri).

**Interfaces — Produces:** `class PhoneSessionApi { PhoneSessionApi({required Future<List<WorkspaceProject>> Function() projects, required Future<Directory> Function() chatsDir}); Future<Map<String, Object?>> handle(String method, Map<String, Object?> params); }` per `projects.list`, `chats.list`, `chat.read`; `class PhoneApiError implements Exception { final String code; final String reason; }` (`badProject`, `badSession`, `unknownMethod`). Stesse regole di `_knownProject`/`_checkSessionId` del server MCP (estrarle in una funzione condivisa se serve, senza cambiare il comportamento MCP).

- [x] Test: `projects.list` dai progetti finti; `chats.list` globali e di un progetto, ordinate per recenti, con `activeId`; `chat.read` coda di `limit`, `more`, `before`; path fuori elenco → `badProject`; `../x` → `badSession`; metodo ignoto → `unknownMethod`.
- [x] FAIL → implementare → PASS; commit `feat(devices): the phone reads projects and chats from the same stores as the PC`.

### Task 4: `ComposeOrigin.phone` e permesso per dispositivo

**Files:** Modify `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (`ComposeOrigin.phone`, conversa soltanto in Agente come `voice` salvo `allowAgent`), `lib/core/services/device_link/linked_device.dart` (`canRunAgent`, JSON), `lib/features/devices/widgets/linked_devices_panel.dart` (interruttore «Può far lavorare l'agente», con conferma all'accensione). Test: i test esistenti di `sendComposed` per `voice` + nuovi per `phone`; `linked_devices_panel` test.

**Interfaces — Produces:** `sendComposed(text, {origin, bool allowAgent = false})`; `LinkedDevice.canRunAgent` (default `false`, round-trip JSON); `DeviceLinkActions.setCanRunAgent(String id, bool value)`.

- [x] Test: `phone` in Agente senza `allowAgent` → nessuno strumento, nota «dal telefono si conversa soltanto»; con `allowAgent` → come il composer; JSON senza `canRunAgent` → `false`; l'interruttore chiede conferma solo per accendere.
- [x] FAIL → implementare → PASS; commit `feat(chat): text from a phone converses unless that device may run the agent`.

### Task 5: `chat.new` e `chat.send` dal telefono

**Files:** Create `lib/features/devices/phone_api/phone_chat_actions.dart`; Modify `lib/features/devices/providers/device_link_providers.dart` (collega `onRequest` → `PhoneSessionApi` + azioni). Test: `test/features/devices/phone_chat_actions_test.dart` (`ProviderContainer`, controller chat finto).

**Interfaces — Produces:** `class PhoneChatActions { Future<Map<String, Object?>> newChat(String? project); Future<Map<String, Object?>> send(String deviceId, String? project, String sessionId, String text); Map<String, Object?> focus(); }`. `newChat` = `chatSessionsProvider(project).notifier.newSession()` (non cambia lo scope del PC). `send`: `busy` se `chatTaskRunningProvider` o `aiChatControllerProvider.isLoading`; altrimenti `ChatScopeGate.request(project)` (se rimandato → `busy`), `select(sessionId)`, `maybeAutoTitle`, `sendComposed(text, origin: ComposeOrigin.phone, allowAgent: device.canRunAgent)` senza attendere la fine; testo vuoto → `badText`.

- [x] Test: nuova chat appare in `chats.list`; send porta scope e sessione del PC sulla chat e chiama il controller una volta; compito in corso → `busy` e scope invariato; sessione inesistente → `badSession`.
- [x] FAIL → implementare → PASS; commit `feat(devices): a phone opens a chat in a project and writes to it`.

### Task 6: Eventi in diretta

**Files:** Create `lib/features/devices/phone_api/phone_event_bridge.dart` (provider che ascolta e chiama `server.broadcast`); Modify `device_link_providers.dart` / `ambientListeningSyncProvider` per tenerlo vivo (come `deviceLinkPortSyncProvider`). Test: `test/features/devices/phone_event_bridge_test.dart` (clock e server finti).

**Interfaces — Produces:** `phoneEventBridgeProvider` (`Provider<void>`). Mappa: `chatSessionsProvider(p)` cambiato → `chats.changed`; messaggi di `aiChatControllerProvider` → `chat.message` (nuovi) / `chat.delta` (l'ultimo assistente che cresce, throttle 150 ms) / `chat.done` (`isLoading` vero→falso); `activeProjectProvider` + sessione attiva → `focus.changed`; `chatTaskRunningProvider` → `busy`.

- [x] Test: una risposta di 10 aggiornamenti in 300 ms → ≤ 3 `chat.delta` + 1 `chat.done`; cambio scope → un `focus.changed`; nessun evento senza sessioni aperte (nessun lavoro inutile).
- [x] FAIL → implementare → PASS; commit `feat(devices): what happens in the PC chat reaches the phone as it happens`.

### Task 7: Client di sessione Android

**Files:** Create `lib/features/phone/phone_session_client.dart`. Test: `test/features/phone/phone_session_client_test.dart` (contro un `DeviceLinkServer` TLS vero).

**Interfaces — Produces:** `class PhoneSessionClient { Future<bool> connect({host, port, deviceId, token, fingerprint}); Future<Map<String, Object?>> call(String method, [Map<String, Object?> params]); Stream<({String event, Map<String, Object?> data})> get events; Stream<bool> get connected; Future<void> close(); }`. Pinning come `PhoneAudioSender` (senza impronta non si collega); `call` con timeout 10 s; riconnessione 1-2-4…30 s; errori `{ok:false}` → `PhoneApiException(code, reason)`.

- [x] Test: connect + `projects.list`; due `call` concorrenti con risposte invertite → ognuna la sua; timeout; impronta sbagliata → niente connessione; server che cade → `connected` false poi riconnessione.
- [x] FAIL → implementare → PASS; commit `feat(phone): a pinned data session to the PC`.

### Task 8: UI Android — schede Voce · Progetti

**Files:** Create `lib/features/phone/projects/{phone_projects_tab.dart, phone_chats_list.dart, phone_chat_view.dart, phone_session_providers.dart}`; Modify `lib/features/phone/phone_mic_screen.dart` (scheda Voce invariata dentro un `TabBar`/`NavigationBar`). Test: widget test con un client finto.

- [x] Test: Progetti mostra l'elenco; un progetto → le sue chat + «Nuova chat» (che apre la chat creata); chat: messaggi, delta in diretta, campo testo, `busy` mostrato e campo bloccato; «Segui il PC» apre la chat di `focus`; scollegato → messaggio onesto e riconnessione; la scheda Voce funziona come prima (test esistenti verdi).
- [x] FAIL → implementare → PASS; commit `feat(phone): projects and chats from the PC, live, on the phone`.

### Task 9: iPhone — protocollo di sessione (Linux)

**Files:** `mobile/brainiacplus_ios/Sources/BrainiacLink/SessionMessages.swift`, test. Fixture `session_*.json` del Task 1 + `session_event_delta.json`.

- [x] Test Swift: codifica handshake/richiesta, decodifica risposte ed eventi delle fixture; `swift test` verde.
- [x] Commit `feat(ios): session messages in BrainiacLink`.

### Task 10: iPhone — schede Progetti (non verificabile qui)

**Files:** `mobile/brainiacplus_ios/Sources/BrainiacMic/{SessionClient.swift, ProjectsView.swift, ChatView.swift}`. **Saltato il 2026-11-04**: non verificabile da qui (nessun SDK iOS, serve `xtool setup`). Da fare dopo, sul protocollo già pronto in `SessionMessages.swift`.

### Task 11: Documentazione

- [x] `.claude/CLAUDE.md` Mappa (riga Telefoni: sessione dati e metodi), roadmap M2 «fatto», «Esito» nella spec, `docs/README.md`. Commit `docs: M2 in the map and the roadmap`.

---

## Coda pronta per il loop (da incollare in `TASKS.md` → `## Dev-loop queue`)

> **Prima di iniettare:** `scripts/dev_loop_prompt.md` crea i branch da
> `gpu-detection-and-doc-checkup` e apre PR draft contro quel branch, ma il
> trunk dal 2026-07-23 è `main`. Va allineato (decisione tua) o il loop
> lavorerà su una base vecchia di mesi.

```markdown
- [ ] feat(device-link): handshake `session` (token, niente audio, max 2 per dispositivo / 6 totali) — Task 1 di docs/superpowers/plans/2026-10-26-phone-projects-chats.md · (core)
- [ ] feat(device-link): il server porta richieste/risposte e `broadcast` sulle sessioni, `dropDevice` le chiude — Task 2 · (core)
- [ ] feat(devices): `PhoneSessionApi` legge progetti, chat e messaggi dagli store del PC — Task 3 · (devices)
- [ ] feat(chat): `ComposeOrigin.phone` conversa soltanto in Agente salvo `LinkedDevice.canRunAgent` (interruttore nel pannello) — Task 4 · (ai_assistant/devices)
- [ ] feat(devices): `chat.new` e `chat.send` dal telefono, `busy` con un compito in corso — Task 5 · (devices)
- [ ] feat(devices): eventi in diretta `chats.changed`/`chat.message`/`chat.delta`/`chat.done`/`focus.changed`/`busy` — Task 6 · (devices)
- [ ] feat(phone): `PhoneSessionClient` con pinning, `call` con id e timeout, riconnessione — Task 7 · (phone)
- [ ] feat(phone): schede Voce · Progetti, chat in diretta, «Nuova chat», «Segui il PC» — Task 8 · (phone)
- [ ] feat(ios): messaggi di sessione in BrainiacLink + fixture — Task 9 · (ios)
- [!] feat(ios): schede Progetti in BrainiacMic — Task 10, serve l'SDK iOS (`xtool setup`) · (ios)
- [ ] docs: M2 nella Mappa, roadmap ed Esito — Task 11 · (docs)
```
