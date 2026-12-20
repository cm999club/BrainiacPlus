# Multi-chat Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Più conversazioni per progetto, persistite, con switcher nell'header della chat.

**Architecture:** La chiave di persistenza passa da `progetto` a `(progetto, sessione)`; `chatHistoryStoreProvider` guarda anche `activeChatSessionIdProvider` e il controller si ricostruisce al cambio sessione (stesso meccanismo del cambio progetto). Indice sessioni per progetto in un JSON difensivo; id `default` = file legacy, zero migrazione.

**Tech Stack:** Dart puro + Riverpod 2.x (StateNotifier family), nessuna dipendenza nuova.

**Spec:** `docs/superpowers/specs/2026-08-24-multi-chat-design.md`

## Global Constraints

- `default` è l'id riservato della sessione legacy: `chatHistoryFileName(p)` e `chatHistoryFileName(p, sessionId: 'default')` DEVONO produrre lo stesso nome di oggi (regressione chiave).
- Id sessione generati (`s` + base36), MAI derivati dal titolo; il titolo vive solo nell'indice.
- Letture difensive: file assente/corrotto → indice `{activeId: default, sessions: [default/"Chat 1"]}`.
- Mai zero sessioni; delete dell'ultima ricrea `default` vuota.
- Gate per task: `dart format` + `flutter analyze` + test mirati verdi.

---

### Task 1: naming + ChatSessionsStore

**Files:**
- Modify: `lib/features/ai_assistant/services/chat_history_store.dart` (solo la firma di `chatHistoryFileName` + nuova `chatSessionsIndexFileName`)
- Create: `lib/features/ai_assistant/services/chat_sessions_store.dart`
- Test: `test/features/ai_assistant/chat_sessions_store_test.dart` (+ estendere `chat_history_store_test.dart` per i nomi)

**Interfaces (Produces):**
```dart
const kDefaultChatSessionId = 'default';
String chatHistoryFileName(String? projectPath, {String sessionId = kDefaultChatSessionId});
String chatSessionsIndexFileName(String? projectPath); // 'chat_sessions.json' | 'chat_sessions_<slug>_<hash>.json'

class ChatSessionMeta { final String id; final String title; final DateTime createdAt; toJson/fromJson; ChatSessionMeta copyWith({String? title}); }
class ChatSessionsIndex { final String activeId; final List<ChatSessionMeta> sessions; toJson/fromJson; static ChatSessionsIndex fallback(); }
String newChatSessionId({DateTime? now}); // 's' + millis in base36

class JsonFileChatSessionsStore {
  JsonFileChatSessionsStore(this._resolveDir, this.projectPath); // Future<Directory> Function()
  Future<ChatSessionsIndex> load();      // difensivo → fallback()
  Future<void> save(ChatSessionsIndex);  // best-effort
  Future<void> deleteSessionHistory(String sessionId); // cancella il file history
}
```

- [ ] Step 1: test — nomi file: `chatHistoryFileName('/a/b')` invariato vs valore atteso odierno; con `sessionId: 'default'` identico; con `sessionId: 's123'` contiene `_s123.json` e resta distinto tra progetti; `chatSessionsIndexFileName` per null e per progetto. Store: load su dir vuota → fallback (1 sessione `default` "Chat 1"); save/load roundtrip con 2 sessioni e activeId custom; file corrotto (`"not json"`) → fallback; `deleteSessionHistory('s1')` cancella il file creato ad hoc e non tocca gli altri.
- [ ] Step 2: run → FAIL. Step 3: implementa (pattern difensivo identico a `JsonFileChatHistoryStore`). Step 4: run → PASS. Step 5: commit `feat(chat): session-aware history file naming + sessions index store`.

---

### Task 2: controller sessioni + wiring dello store

**Files:**
- Create: `lib/features/ai_assistant/controllers/chat_sessions_controller.dart`
- Modify: `lib/features/ai_assistant/controllers/ai_chat_controller.dart` (solo `chatHistoryStoreProvider`)
- Test: `test/features/ai_assistant/chat_sessions_controller_test.dart`

**Interfaces (Produces):**
```dart
class ChatSessionsState { final List<ChatSessionMeta> sessions; final String activeId; final bool loaded; }
class ChatSessionsController extends StateNotifier<ChatSessionsState> {
  ChatSessionsController(this._store);  // carica l'indice in costruzione
  Future<void> newSession();            // titolo "Chat N" (N = max+1), attiva, salva
  Future<void> select(String id);
  Future<void> rename(String id, String title);
  Future<void> deleteSession(String id); // regole della spec; cancella history file
}
final chatSessionsProvider = StateNotifierProvider.family<ChatSessionsController, ChatSessionsState, String?>(...); // store su getApplicationSupportDirectory
final activeChatSessionIdProvider = Provider<String>((ref) {
  final project = ref.watch(activeProjectProvider);
  return ref.watch(chatSessionsProvider(project)).activeId;
});
```
**Consumes:** Task 1. `chatHistoryStoreProvider` diventa:
```dart
final project = ref.watch(activeProjectProvider);
final sessionId = ref.watch(activeChatSessionIdProvider);
final fileName = chatHistoryFileName(project, sessionId: sessionId);
```

- [ ] Step 1: test con ProviderContainer + store su dir temp (override del provider dello store o family testata direttamente sul controller con store iniettato): stato iniziale = default/"Chat 1"; `newSession()` → 2 sessioni, attiva la nuova, titolo "Chat 2", indice salvato su disco; `select` cambia activeId e persiste; `rename` persiste; `deleteSession(attiva)` → attiva la prima rimasta; delete dell'ultima → ricrea default; il file history della sessione eliminata sparisce. Integrazione: con due sessioni, `chatHistoryFileName(project, sessionId: ...)` dei due activeId dà nomi diversi.
- [ ] Step 2-5: FAIL → implementa → PASS → commit `feat(chat): per-project chat sessions controller, store keyed by (project, session)`.

---

### Task 3: ChatSessionsMenu nell'header

**Files:**
- Create: `lib/features/ai_assistant/widgets/chat/chat_sessions_menu.dart`
- Modify: `lib/features/ai_assistant/widgets/chat/ai_chat_panel.dart` (header row, dopo l'IconButton Settings ~riga 350-357)
- Test: `test/features/ai_assistant/chat_sessions_menu_test.dart`

Menu compatto (`PopupMenuButton<String>`, icona `Icons.forum_outlined`, tooltip 'Chat sessions'): voci = sessioni (titolo, check sull'attiva) + divider + 'Nuova chat' + 'Rinomina…' (AlertDialog con TextField, conferma → rename dell'attiva) + 'Elimina chat' (AlertDialog di conferma → deleteSession dell'attiva). Callback via `ref.read(chatSessionsProvider(project).notifier)`.

- [ ] Step 1: widget test (ProviderScope + override dello store su dir temp): il menu mostra "Chat 1"; tap 'Nuova chat' → appare "Chat 2" e diventa attiva; select di "Chat 1" dal menu la riattiva. Step 2-5: FAIL → implementa → PASS → commit `feat(chat): chat sessions switcher in the panel header`.

---

### Task 4: QA + merge + push

- [ ] `dart format` invariato, `flutter analyze` 0, `flutter test` tutti verdi, `flutter build linux --debug` OK.
- [ ] Merge `--no-ff` su main, graph rigenerato, push (autorizzato: "procedi in autonomia" nella modalità corrente), memoria aggiornata.
