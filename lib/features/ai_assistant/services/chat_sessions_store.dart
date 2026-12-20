import 'dart:convert';
import 'dart:io';

import 'chat_history_store.dart';

/// One chat session as listed in the per-project index. The title is display
/// text only — it never reaches a file name (session ids do that).
class ChatSessionMeta {
  final String id;
  final String title;
  final DateTime createdAt;

  /// L'ultima volta che ci si è parlato dentro.
  ///
  /// La lista ordinava per creazione, che è la domanda sbagliata: la
  /// conversazione che cerchi è quella che hai **usato** per ultima, non
  /// quella che hai creato per ultima. Una aperta lunedì e lavorata tutta
  /// la settimana affondava sotto una aperta una volta venerdì.
  ///
  /// Nullo quando non si sa — un indice scritto prima che il campo
  /// esistesse. Chi ordina usa [lastActivity], che ricade su [createdAt].
  final DateTime? updatedAt;

  /// Le cartelle allegate a questa conversazione oltre al suo progetto
  /// (altri progetti, cartelle del PC), assolute: l'agente le legge
  /// in lettura (`attached_roots.dart`). Stanno nell'indice della cartella
  /// dati dell'app, mai nel progetto: un agente non può allegarsene da sé.
  final List<String> attachedFolders;

  /// Quelle di [attachedFolders] dove l'agente può anche scrivere: le
  /// accende la persona, una per una, dalla sua chip. Sempre un
  /// sottoinsieme di [attachedFolders] (togliere una cartella la spegne).
  final List<String> writableFolders;

  /// La modalità (`chat`, `plan`, `agent`) scelta l'ultima volta in questa
  /// conversazione: tornandoci si ritrova quella, non l'ultima usata in
  /// un'altra. Una conversazione per esplorare resta in Plan, una di lavoro
  /// in Agente (Karpathy, «Software 3.0»: il cursore dell'autonomia sta
  /// accanto al lavoro). Nullo = mai scelta: resta la modalità corrente.
  final String? mode;

  /// Fissata dalla persona in cima alla lista, sopra i gruppi per data.
  final bool pinned;

  const ChatSessionMeta({
    required this.id,
    required this.title,
    required this.createdAt,
    this.updatedAt,
    this.attachedFolders = const [],
    this.writableFolders = const [],
    this.mode,
    this.pinned = false,
  });

  /// Quando è stata toccata l'ultima volta, con la creazione come
  /// ripiego: mai null, così chi ordina non deve conoscere la storia del
  /// formato.
  DateTime get lastActivity => updatedAt ?? createdAt;

  ChatSessionMeta copyWith({
    String? title,
    DateTime? updatedAt,
    List<String>? attachedFolders,
    List<String>? writableFolders,
    String? mode,
    bool? pinned,
  }) => ChatSessionMeta(
    id: id,
    title: title ?? this.title,
    createdAt: createdAt,
    attachedFolders: attachedFolders ?? this.attachedFolders,
    writableFolders: [
      for (final w in writableFolders ?? this.writableFolders)
        if ((attachedFolders ?? this.attachedFolders).contains(w)) w,
    ],
    mode: mode ?? this.mode,
    pinned: pinned ?? this.pinned,
    // Rinominare NON è usare: `rename` è chiamata anche
    // dall'auto-titolo, e timbrare qui farebbe risalire in cima una
    // conversazione solo perché ha preso un nome.
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'createdAt': createdAt.toIso8601String(),
    if (updatedAt != null) 'updatedAt': updatedAt!.toIso8601String(),
    if (attachedFolders.isNotEmpty) 'attachedFolders': attachedFolders,
    if (writableFolders.isNotEmpty) 'writableFolders': writableFolders,
    if (mode != null) 'mode': mode,
    if (pinned) 'pinned': true,
  };

  factory ChatSessionMeta.fromJson(Map<String, dynamic> json) {
    final attached = [
      if (json['attachedFolders'] case final List<dynamic> list)
        for (final e in list)
          if (e is String && e.startsWith('/')) e,
    ];
    return ChatSessionMeta(
      id: json['id'] as String,
      title: json['title'] as String? ?? 'Chat',
      // Adesso, non l'epoca zero: una data illeggibile è ignota, non
      // vecchissima, e mandava la riga in fondo alla lista — il capo
      // opposto a dove sta una conversazione di cui non si sa nulla.
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? ''),
      attachedFolders: attached,
      writableFolders: [
        if (json['writableFolders'] case final List<dynamic> list)
          for (final e in list)
            if (e is String && attached.contains(e)) e,
      ],
      mode: json['mode'] is String ? json['mode'] as String : null,
      pinned: json['pinned'] == true,
    );
  }
}

/// L'ordine in cui le conversazioni vanno mostrate: la più recente per
/// prima.
///
/// Una funzione sola perché l'ordine era dato in tre posti — la sidebar,
/// il menu dell'intestazione e lo strumento MCP — e due di quei tre
/// iteravano la lista grezza, cioè dalla più vecchia. Stessa lista, due
/// ordini, a seconda di dove la guardavi.
List<ChatSessionMeta> sortedByRecent(List<ChatSessionMeta> sessions) =>
    [...sessions]..sort((a, b) => b.lastActivity.compareTo(a.lastActivity));

/// The sessions of one project (or of the global chat) plus which one is
/// active. Persisting [activeId] means a restart lands you back in the chat
/// you were working in.
class ChatSessionsIndex {
  final String activeId;
  final List<ChatSessionMeta> sessions;

  const ChatSessionsIndex({required this.activeId, required this.sessions});

  /// The index every project starts from: the one legacy session. Also what a
  /// missing or corrupt index file degrades to — never a crash, never zero
  /// sessions.
  factory ChatSessionsIndex.fallback({DateTime? now}) => ChatSessionsIndex(
    activeId: kDefaultChatSessionId,
    sessions: [
      ChatSessionMeta(
        id: kDefaultChatSessionId,
        title: 'Chat 1',
        createdAt: now ?? DateTime.now(),
      ),
    ],
  );

  Map<String, dynamic> toJson() => {
    'activeId': activeId,
    'sessions': sessions.map((s) => s.toJson()).toList(),
  };

  factory ChatSessionsIndex.fromJson(Map<String, dynamic> json) {
    final raw = json['sessions'];
    final sessions = <ChatSessionMeta>[];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map<String, dynamic>) {
          try {
            sessions.add(ChatSessionMeta.fromJson(item));
          } catch (_) {
            // Skip one malformed row rather than dropping the whole index.
          }
        }
      }
    }
    if (sessions.isEmpty) return ChatSessionsIndex.fallback();
    final activeId = json['activeId'] as String?;
    final active = sessions.any((s) => s.id == activeId)
        ? activeId!
        : sessions.first.id;
    return ChatSessionsIndex(activeId: active, sessions: sessions);
  }
}

/// A generated, filesystem-safe session id: `s` + creation time in base36.
String newChatSessionId({DateTime? now}) =>
    's${(now ?? DateTime.now()).millisecondsSinceEpoch.toRadixString(36)}';

/// Persists the sessions index of one project, defensively — same contract as
/// [JsonFileChatHistoryStore]: a broken file yields the fallback, a failed
/// save never breaks the chat.
class JsonFileChatSessionsStore {
  final Future<Directory> Function() _resolveDir;
  final String? projectPath;

  JsonFileChatSessionsStore(this._resolveDir, this.projectPath);

  Future<File> _indexFile() async {
    final dir = await _resolveDir();
    return File('${dir.path}/${chatSessionsIndexFileName(projectPath)}');
  }

  // File IO is deliberately SYNC (the index is a few KB): the only await is
  // resolving the directory. Widget tests run under fake async, where real
  // async file IO never completes without runAsync gymnastics — sync IO makes
  // every store future microtask-only, so a plain pumpAndSettle settles it.

  Future<ChatSessionsIndex> load() async {
    try {
      final file = await _indexFile();
      if (!file.existsSync()) return ChatSessionsIndex.fallback();
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map<String, dynamic>) {
        return ChatSessionsIndex.fallback();
      }
      return _backfillActivity(
        ChatSessionsIndex.fromJson(decoded),
        await _resolveDir(),
      );
    } catch (_) {
      return ChatSessionsIndex.fallback();
    }
  }

  /// Dà un ultimo-uso onesto alle conversazioni che non ce l'hanno,
  /// leggendo quando il loro file di cronologia è stato scritto.
  ///
  /// Serve perché il campo è arrivato dopo: senza, ogni conversazione già
  /// esistente ricadrebbe sulla data di creazione e l'ordinamento nuovo
  /// non direbbe niente di nuovo fino alla prossima volta che ci scrivi.
  /// Una passata sola all'apertura e nessuna migrazione da scrivere.
  ///
  /// È un riempimento, non la fonte: il campo persistito vince sempre,
  /// perché il mtime mente in due casi noti — svuotare una conversazione
  /// ne cancella il file e la fa sembrare nuova, e un ripristino da
  /// backup senza `-p` timbra tutti i file con l'ora del ripristino.
  ///
  /// I/O sincrona di proposito, come il resto di questo store: i widget
  /// test si assestano sotto il finto async.
  ChatSessionsIndex _backfillActivity(ChatSessionsIndex index, Directory dir) {
    return ChatSessionsIndex(
      activeId: index.activeId,
      sessions: [
        for (final s in index.sessions)
          s.updatedAt != null ? s : s.copyWith(updatedAt: _mtime(dir, s)),
      ],
    );
  }

  DateTime? _mtime(Directory dir, ChatSessionMeta session) {
    try {
      final file = File(
        '${dir.path}/'
        '${chatHistoryFileName(projectPath, sessionId: session.id)}',
      );
      if (!file.existsSync()) return null;
      final modified = file.statSync().modified;
      // Mai PRIMA della creazione: un orologio storto o un file toccato a
      // mano non deve produrre una conversazione usata prima di esistere.
      return modified.isBefore(session.createdAt) ? null : modified;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> save(ChatSessionsIndex index) async {
    try {
      final file = await _indexFile();
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(index.toJson()));
    } catch (_) {
      // Best-effort: losing the index degrades to the fallback on next load.
    }
  }

  /// Deletes the history FILE of [sessionId] — called when the session is
  /// removed from the index, so no orphan conversations pile up on disk.
  Future<void> deleteSessionHistory(String sessionId) async {
    try {
      final dir = await _resolveDir();
      final file = File(
        '${dir.path}/${chatHistoryFileName(projectPath, sessionId: sessionId)}',
      );
      if (file.existsSync()) file.deleteSync();
    } catch (_) {
      // ignore — an undeleted file is invisible once out of the index.
    }
  }
}
