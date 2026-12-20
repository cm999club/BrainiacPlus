# Multi-chat per progetto — design

Data: 2026-08-24 · Stato: approvato (delega autonoma) · Branch: `feat/multi-chat`

## Obiettivo

Più conversazioni parallele per progetto (e per la chat globale), ognuna con
la propria history persistita. Oggi ogni progetto ha UNA conversazione: file
`chat_history_<slug>_<hash>.json` scelto da `chatHistoryStoreProvider`, che
guarda `activeProjectProvider`; il controller si ricostruisce quando lo store
cambia. La feature estende la chiave da `progetto` a `(progetto, sessione)` e
cavalca lo stesso meccanismo di rebuild: cambiare sessione = cambiare store =
controller ricostruito con la history giusta. Niente nuovi cicli di vita.

## Decisioni

1. **Zero migrazione**: la sessione con id riservato `default` mappa sul nome
   file LEGACY (senza suffisso). Ogni history esistente appare come prima
   sessione ("Chat 1") senza toccare i file. Le nuove sessioni aggiungono un
   suffisso `_s<id>` prima di `.json`.
2. **Indice sessioni per progetto**: `chat_sessions[_<slug>_<hash>].json` con
   `{activeId, sessions:[{id,title,createdAt}]}`. File assente o corrotto →
   indice sintetizzato con la sola sessione `default` ("Chat 1"): lettura
   sempre difensiva, come lo store della history.
3. **Sessione attiva persistita** (`activeId` nell'indice): al riavvio
   ritrovi la chat in cui stavi lavorando, per ciascun progetto.
4. **Titoli**: "Chat N" alla creazione + rinomina manuale. Niente auto-titolo
   dal primo messaggio (coupling col controller per un abbellimento — YAGNI).
5. **Eliminazione**: cancella entry + file history. Eliminare l'attiva
   seleziona la prima rimasta; eliminare l'ultima ricrea una `default` vuota
   (la UI non ha mai zero sessioni).
6. Run in background, knowledge graph e Agent Runs restano per-progetto,
   NON per-sessione: l'osservabilità non cambia.

## Componenti

- `chat_history_store.dart`: `chatHistoryFileName(projectPath, {sessionId})`
  (default = legacy, ergo i chiamanti esistenti non cambiano) +
  `chatSessionsIndexFileName(projectPath)`.
- `chat_sessions_store.dart` (nuovo): `ChatSessionMeta {id,title,createdAt}`,
  `ChatSessionsIndex {activeId, sessions}`, `JsonFileChatSessionsStore` con
  `load()/save(index)` difensivi + `deleteSessionHistory(sessionId)`.
- `chat_sessions_controller.dart` (nuovo): `ChatSessionsController`
  (StateNotifier, family per projectPath): `newSession()`, `select(id)`,
  `rename(id, title)`, `deleteSession(id)`; ogni mutazione salva l'indice.
  `activeChatSessionIdProvider` deriva l'id attivo per il progetto attivo
  (fallback `default` mentre l'indice carica → i legacy non vedono flicker).
- `chatHistoryStoreProvider` guarda anche la sessione attiva.
- UI: `ChatSessionsMenu` nell'header del panel (accanto a Settings): popup
  con l'elenco (check sull'attiva), «Nuova chat», «Rinomina…», «Elimina»
  (conferma). Compatto: l'header è embedded in layout stretti.

## Error handling

Indice corrotto → default sintetizzato, mai crash. Salvataggi best-effort
(pattern dello store esistente). Id generati (`s<base36 timestamp>`), mai
input utente nei nomi file — il titolo vive solo nell'indice.

## Testing

Nomi file (legacy invariato = regressione chiave, suffisso per sessioni);
store: sintesi default, roundtrip, delete che rimuove il file history;
controller: create/select/rename/delete con ProviderContainer e directory
temporanea, `chatHistoryStoreProvider` che risolve file diversi per sessioni
diverse; widget test del menu (elenco, nuova chat, switch). Gate soliti.

## Fuori scope

Auto-titolo, ricerca nelle chat, archiviazione, ordinamento per recency,
sessioni per le run in background.
