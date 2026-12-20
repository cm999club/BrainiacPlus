import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/agent_mode.dart';
import '../services/attached_roots.dart';
import 'package:path_provider/path_provider.dart';

import '../services/chat_history_store.dart';
import '../services/chat_sessions_store.dart';
import 'ai_chat_controller.dart' show activeProjectProvider;

/// The chat sessions of one project and which one is active.
class ChatSessionsState {
  final List<ChatSessionMeta> sessions;
  final String activeId;

  /// False until the index file has been read. Before that the state is the
  /// fallback (the legacy session), so pre-multi-chat users never flicker.
  final bool loaded;

  const ChatSessionsState({
    required this.sessions,
    required this.activeId,
    required this.loaded,
  });

  factory ChatSessionsState.initial() {
    final fallback = ChatSessionsIndex.fallback();
    return ChatSessionsState(
      sessions: fallback.sessions,
      activeId: fallback.activeId,
      loaded: false,
    );
  }

  /// Le conversazioni nell'ordine in cui vanno mostrate: la più recente
  /// per prima.
  ///
  /// Vive qui e non nel widget perché l'ordine era dato in tre posti
  /// diversi: la sidebar ordinava per `createdAt` decrescente, il menu
  /// dell'intestazione iterava la lista grezza (quindi dalla più vecchia)
  /// e lo strumento MCP pure. Sotto i 900px si vedeva un ordine, sopra un
  /// altro, per la stessa lista nella stessa app.
  List<ChatSessionMeta> get byRecent => sortedByRecent(sessions);

  ChatSessionsIndex toIndex() =>
      ChatSessionsIndex(activeId: activeId, sessions: sessions);
}

/// Manages the sessions index of one project. Every mutation persists the
/// index; deleting a session also deletes its history file. The active id is
/// what keys [chatHistoryFileName], so selecting a session swaps the history
/// store and rebuilds the chat controller — the same mechanism that already
/// handles switching project.
class ChatSessionsController extends StateNotifier<ChatSessionsState> {
  final JsonFileChatSessionsStore _store;

  /// Completes when the index has been loaded — for tests and callers that
  /// need a settled state; the UI just watches [ChatSessionsState.loaded].
  late final Future<void> ready;

  ChatSessionsController(this._store) : super(ChatSessionsState.initial()) {
    ready = _load();
  }

  Future<void> _load() async {
    final index = await _store.load();
    if (!mounted) return;
    state = ChatSessionsState(
      sessions: index.sessions,
      activeId: index.activeId,
      loaded: true,
    );
  }

  Future<void> _persist() => _store.save(state.toIndex());

  /// The current sessions, for callers outside the widget tree (moving a
  /// conversation between scopes).
  ChatSessionsState get current => state;

  /// Il numero più alto già usato, più uno.
  ///
  /// Era `sessions.length + 1`: cancellata una conversazione la lista si
  /// accorcia, e la successiva nasceva con un nome già in uso. Due «Chat
  /// 3» nell'elenco, e nessun modo di distinguerle.
  int _nextChatNumber() {
    final used = RegExp(r'^Chat (\d+)$');
    var max = 0;
    for (final s in state.sessions) {
      final n = int.tryParse(used.firstMatch(s.title)?.group(1) ?? '');
      if (n != null && n > max) max = n;
    }
    return max + 1;
  }

  Future<void> newSession() async {
    await ready;
    final id = newChatSessionId();
    final meta = ChatSessionMeta(
      id: id,
      title: 'Chat ${_nextChatNumber()}',
      createdAt: DateTime.now(),
    );
    state = ChatSessionsState(
      sessions: [...state.sessions, meta],
      activeId: id,
      loaded: true,
    );
    await _persist();
  }

  /// Takes in a conversation moved here from another scope, under [meta]'s
  /// id, and makes it the active one.
  Future<void> adoptSession(ChatSessionMeta meta) async {
    await ready;
    state = ChatSessionsState(
      sessions: [...state.sessions.where((s) => s.id != meta.id), meta],
      activeId: meta.id,
      loaded: true,
    );
    await _persist();
  }

  Future<void> select(String id) async {
    await ready;
    if (!state.sessions.any((s) => s.id == id)) return;
    state = ChatSessionsState(
      sessions: state.sessions,
      activeId: id,
      loaded: true,
    );
    await _persist();
  }

  /// Segna che in questa conversazione si è appena parlato.
  ///
  /// Un timbro solo, e sta accanto a `maybeAutoTitle` nel dispatcher: è
  /// l'unico punto che ha insieme il testo e l'identità della sessione.
  /// Un campo scritto da quattro posti diversi prima o poi ne manca uno e
  /// mente in silenzio.
  Future<void> touch() async {
    await ready;
    final now = DateTime.now();
    state = ChatSessionsState(
      sessions: [
        for (final s in state.sessions)
          s.id == state.activeId ? s.copyWith(updatedAt: now) : s,
      ],
      activeId: state.activeId,
      loaded: true,
    );
    await _persist();
  }

  Future<void> rename(String id, String title) async {
    await ready;
    final trimmed = title.trim();
    if (trimmed.isEmpty) return;
    state = ChatSessionsState(
      sessions: [
        for (final s in state.sessions)
          if (s.id == id) s.copyWith(title: trimmed) else s,
      ],
      activeId: state.activeId,
      loaded: true,
    );
    await _persist();
  }

  /// Fissa la conversazione [id] in cima alla lista, o la rimette fra le
  /// altre. Fissarla non è usarla: la data resta quella di prima.
  Future<void> setPinned(String id, bool pinned) async {
    await ready;
    state = ChatSessionsState(
      sessions: [
        for (final s in state.sessions)
          if (s.id == id) s.copyWith(pinned: pinned) else s,
      ],
      activeId: state.activeId,
      loaded: true,
    );
    await _persist();
  }

  /// Le cartelle allegate alla conversazione [id] (sola lettura per
  /// l'agente). Solo la persona le cambia, dal composer.
  Future<void> setAttachedFolders(String id, List<String> folders) async {
    await ready;
    state = ChatSessionsState(
      sessions: [
        for (final s in state.sessions)
          if (s.id == id) s.copyWith(attachedFolders: [...folders]) else s,
      ],
      activeId: state.activeId,
      loaded: true,
    );
    await _persist();
  }

  /// La modalità scelta nella conversazione [id]: ci si ritorna con quella.
  Future<void> setMode(String id, AgentMode mode) async {
    await ready;
    if (!state.sessions.any((s) => s.id == id && s.mode != mode.name)) return;
    state = ChatSessionsState(
      sessions: [
        for (final s in state.sessions)
          if (s.id == id) s.copyWith(mode: mode.name) else s,
      ],
      activeId: state.activeId,
      loaded: true,
    );
    await _persist();
  }

  /// Accende o spegne la scrittura dell'agente in [folder], già allegata
  /// alla conversazione [id]. Solo da un gesto della persona (la chip).
  Future<void> setFolderWritable(
    String id,
    String folder, {
    required bool writable,
  }) async {
    await ready;
    state = ChatSessionsState(
      sessions: [
        for (final s in state.sessions)
          if (s.id == id && s.attachedFolders.contains(folder))
            s.copyWith(
              writableFolders: [
                for (final w in s.writableFolders)
                  if (w != folder) w,
                if (writable) folder,
              ],
            )
          else
            s,
      ],
      activeId: state.activeId,
      loaded: true,
    );
    await _persist();
  }

  /// Titles that were never chosen by the user — the defaults newSession and
  /// the fallback hand out. Only these are eligible for auto-titling.
  static final _defaultTitle = RegExp(r'^Chat \d+$');

  /// Auto-titles the ACTIVE session from its first message: a list full of
  /// "Chat 1 / Chat 2" says nothing, the opening request usually says it all.
  /// No-op when the user already picked a name, or when [text] is blank.
  Future<void> maybeAutoTitle(String text) async {
    await ready;
    final firstLine = text
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    if (firstLine.isEmpty) return;
    final active = state.sessions.where((s) => s.id == state.activeId);
    if (active.isEmpty || !_defaultTitle.hasMatch(active.first.title)) return;
    final title = firstLine.length > 33
        ? '${firstLine.substring(0, 33)}…'
        : firstLine;
    await rename(state.activeId, title);
  }

  Future<void> deleteSession(String id) async {
    await ready;
    if (!state.sessions.any((s) => s.id == id)) return;
    final remaining = state.sessions.where((s) => s.id != id).toList();
    if (remaining.isEmpty) {
      // Never zero sessions: deleting the last one recreates an empty
      // default — same id, fresh history (the file goes away below).
      final fallback = ChatSessionsIndex.fallback();
      state = ChatSessionsState(
        sessions: fallback.sessions,
        activeId: fallback.activeId,
        loaded: true,
      );
    } else {
      state = ChatSessionsState(
        sessions: remaining,
        // La PIÙ RECENTE delle rimaste, non `remaining.first`: la lista
        // è in ordine di inserimento, ma a schermo è la più recente in
        // cima — cancellando quella in cima la selezione saltava in
        // fondo, all'altro capo di quello che stavi guardando.
        activeId: state.activeId == id
            ? sortedByRecent(remaining).first.id
            : state.activeId,
        loaded: true,
      );
    }
    await _store.deleteSessionHistory(id);
    await _persist();
  }
}

/// Where session indexes and histories live. Overridden in tests with a temp
/// directory; production uses the app-support dir like the history store.
final chatSessionsDirProvider = Provider<Future<Directory> Function()>(
  (ref) =>
      () => getApplicationSupportDirectory(),
);

/// The sessions of [projectPath] (null = the global chat). keepAlive: losing
/// this state on unwatch would forget which session is active mid-app.
final chatSessionsProvider =
    StateNotifierProvider.family<
      ChatSessionsController,
      ChatSessionsState,
      String?
    >((ref, projectPath) {
      final resolveDir = ref.watch(chatSessionsDirProvider);
      return ChatSessionsController(
        JsonFileChatSessionsStore(resolveDir, projectPath),
      );
    });

/// Active session id for an explicit project — the testable building block.
final activeChatSessionIdProviderFor = Provider.family<String, String?>(
  (ref, projectPath) => ref.watch(chatSessionsProvider(projectPath)).activeId,
);

/// Active session id for the ACTIVE project: what the history store watches.
final activeChatSessionIdProvider = Provider<String>(
  (ref) => ref.watch(
    activeChatSessionIdProviderFor(ref.watch(activeProjectProvider)),
  ),
);

/// Le cartelle allegate alla conversazione attiva del progetto attivo, coi
/// loro nomi brevi (`@nome`).
final activeChatAttachedRootsProvider = Provider<List<AttachedRoot>>((ref) {
  final project = ref.watch(activeProjectProvider);
  final state = ref.watch(chatSessionsProvider(project));
  for (final s in state.sessions) {
    if (s.id == state.activeId) {
      return attachedRootsOf(s.attachedFolders, writable: s.writableFolders);
    }
  }
  return const [];
});

/// La conversazione attiva del progetto attivo e la modalità che vi era
/// stata scelta (null = mai scelta): chi la ascolta rimette quella
/// modalità quando si cambia conversazione.
final activeChatModeProvider = Provider<({String id, AgentMode? mode})>((ref) {
  final project = ref.watch(activeProjectProvider);
  final state = ref.watch(chatSessionsProvider(project));
  for (final s in state.sessions) {
    if (s.id == state.activeId) {
      return (id: s.id, mode: agentModeByName(s.mode));
    }
  }
  return (id: state.activeId, mode: null);
});
