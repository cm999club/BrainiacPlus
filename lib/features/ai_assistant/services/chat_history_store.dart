import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/ai_message.dart';

/// The reserved id of the pre-multi-chat conversation. Its history lives in
/// the LEGACY file name (no session suffix), so every history written before
/// sessions existed shows up as the first session with zero migration.
const kDefaultChatSessionId = 'default';

/// The file name a conversation is persisted under, scoped to [projectPath]
/// and [sessionId].
///
/// The global (no-project) chat uses the base name; each project gets its own
/// file keyed by a readable slug of its folder name plus a stable hash of the
/// full path, so two projects — even two with the same folder name in
/// different locations — never share a history. Sessions other than
/// [kDefaultChatSessionId] append a `_s<id>` suffix; ids are generated
/// ([newChatSessionId]), never user input, so they are filesystem-safe.
String chatHistoryFileName(
  String? projectPath, {
  String sessionId = kDefaultChatSessionId,
}) {
  final suffix = sessionId == kDefaultChatSessionId ? '' : '_$sessionId';
  if (projectPath == null || projectPath.trim().isEmpty) {
    return 'chat_history$suffix.json';
  }
  final hash = _projectHash(projectPath);
  return 'chat_history_${_projectSlug(projectPath)}_$hash$suffix.json';
}

final _sessionIdPattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

/// Whether [id] is an id and not a path. Ids are `s` + base36
/// ([newChatSessionId]) or [kDefaultChatSessionId]: no `/`, no `.`. Anything
/// that comes from outside the app (MCP client, phone) is checked here before
/// it can end up in a file name.
bool isSafeChatSessionId(String id) => _sessionIdPattern.hasMatch(id);

/// The file name of the per-project chat sessions index.
String chatSessionsIndexFileName(String? projectPath) {
  if (projectPath == null || projectPath.trim().isEmpty) {
    return 'chat_sessions.json';
  }
  return 'chat_sessions_${_projectSlug(projectPath)}_${_projectHash(projectPath)}.json';
}

/// The `<slug>_<hash>` that names a project's files in the app's data
/// folder: the same project maps to the same name every launch. Shared by
/// the chat files and the project threads.
String projectFileKey(String projectPath) =>
    '${_projectSlug(projectPath)}_${_projectHash(projectPath)}';

String _projectSlug(String projectPath) {
  final segments = projectPath
      .split(RegExp(r'[/\\]'))
      .where((s) => s.isNotEmpty);
  final name = segments.isEmpty ? 'project' : segments.last;
  return name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
}

String _projectHash(String projectPath) =>
    _fnv1a32(projectPath).toRadixString(16).padLeft(8, '0');

/// FNV-1a 32-bit hash — small, dependency-free, and deterministic across runs
/// (unlike String.hashCode), so a project maps to the same file every launch.
int _fnv1a32(String s) {
  const prime = 0x01000193;
  var hash = 0x811c9dc5;
  for (final unit in s.codeUnits) {
    hash = (hash ^ unit) & 0xFFFFFFFF;
    hash = (hash * prime) & 0xFFFFFFFF;
  }
  return hash;
}

/// Persists the assistant conversation so it survives an app restart — the
/// difference between a tool that forgets you every launch and one that feels
/// like a continuous assistant.
abstract class ChatHistoryStore {
  Future<List<AiMessage>> load();
  Future<void> save(List<AiMessage> messages);
  Future<void> clear();
}

/// A store that can hold its place in line: what a chat closed mid-task
/// uses to write the run's closing line BEFORE the chat that replaces it
/// reads the file.
abstract class ReservableChatHistory implements ChatHistoryStore {
  /// [timeout]: how long the turn is held; the store's own default when
  /// null.
  ChatHistorySlot reserve({Duration? timeout});

  /// What a closed chat added to this store's file after its reserved
  /// turn had run out, as it lands. The chat open on the file takes it
  /// in: it read the file before, and its next save would erase it.
  Stream<List<AiMessage>> get lateArrivals;
}

/// A reserved turn in a store's queue. Everything asked after
/// [ReservableChatHistory.reserve] waits until [save] has written, or
/// [release], or the timeout.
class ChatHistorySlot {
  final JsonFileChatHistoryStore _store;
  final _turn = Completer<void>();
  final _released = Completer<void>();
  bool _expired = false;
  bool _writing = false;

  ChatHistorySlot._(this._store);

  /// Writes [messages] in this turn and frees the line. Past the timeout
  /// the turn is gone and whoever came next may already have written:
  /// then what [messages] adds is appended, nothing is overwritten, and
  /// the chat open on the file hears of it
  /// ([ReservableChatHistory.lateArrivals]).
  Future<void> save(List<AiMessage> messages) async {
    if (!_expired && !_released.isCompleted) {
      await _turn.future;
      if (!_expired) {
        // A write under way finishes in its turn, timeout or not.
        _writing = true;
        try {
          await _store._write(messages);
        } finally {
          release();
        }
        return;
      }
    }
    await _store._append(messages);
  }

  /// Frees the line without writing. Idempotent.
  void release() {
    if (!_released.isCompleted) _released.complete();
  }
}

/// A [ChatHistoryStore] backed by a single JSON file. The file location is
/// resolved lazily (so production can point it at the app-support directory
/// via path_provider while a test points it at a temp file), and every read is
/// defensive: a missing or corrupt file yields an empty history instead of
/// crashing the chat on launch.
class JsonFileChatHistoryStore implements ReservableChatHistory {
  final Future<File> Function() _resolveFile;

  /// Only the most recent [maxMessages] are kept on disk, so a long-running
  /// install can't grow the file without bound.
  final int maxMessages;

  /// How long a reserved turn holds the line when [reserve] is not told.
  final Duration reserveTimeout;

  JsonFileChatHistoryStore(
    this._resolveFile, {
    this.maxMessages = 300,
    this.reserveTimeout = const Duration(seconds: 5),
  });

  /// Every load, save and clear of every chat history, one after the
  /// other, in the order they were asked — across store instances, since
  /// a rebuilt chat gets a new store on the same file.
  ///
  /// Saves used to run side by side: two writes in flight landed in either
  /// order (the bigger, older list could win), and a chat rebuilt mid-task
  /// read the file before the old one wrote the run's closing line, then
  /// overwrote it with its own list. The files are a few hundred KB at
  /// most; one line for all of them costs nothing measurable.
  static Future<void> _line = Future<void>.value();

  /// Appends past an expired turn, for every store: the chat that reads
  /// the file next is on another store instance.
  static final _appended =
      StreamController<({String path, List<AiMessage> added})>.broadcast();

  @override
  Stream<List<AiMessage>> get lateArrivals async* {
    await for (final e in _appended.stream) {
      final String path;
      try {
        path = (await _resolveFile()).path;
      } catch (_) {
        continue;
      }
      if (path == e.path) yield e.added;
    }
  }

  static Future<T> _serial<T>(Future<T> Function() op) {
    final result = _line.then((_) => op());
    _line = result.then((_) {}, onError: (_) {});
    return result;
  }

  @override
  ChatHistorySlot reserve({Duration? timeout}) {
    final slot = ChatHistorySlot._(this);
    _serial(() async {
      slot._turn.complete();
      await slot._released.future.timeout(
        timeout ?? reserveTimeout,
        onTimeout: () {},
      );
      if (slot._writing) await slot._released.future;
      slot._expired = !slot._released.isCompleted;
      slot.release();
    });
    return slot;
  }

  @override
  Future<List<AiMessage>> load() => _serial(_read);

  @override
  Future<void> save(List<AiMessage> messages) =>
      _serial(() => _write(messages));

  @override
  Future<void> clear() => _serial(_delete);

  /// Adds [messages] to a conversation that exists, open or not: the chat
  /// open on the file takes them in ([lateArrivals]). A conversation deleted
  /// or moved meanwhile is not made again.
  Future<void> appendIfThere(List<AiMessage> messages) async {
    try {
      if (!await (await _resolveFile()).exists()) return;
    } catch (_) {
      return;
    }
    await _append(messages);
  }

  /// Adds the messages the file does not have yet, at the end, and tells
  /// the chat open on the file ([lateArrivals]).
  Future<void> _append(List<AiMessage> messages) => _serial(() async {
    final current = await _read();
    final known = {for (final m in current) m.id};
    final added = [
      for (final m in messages)
        if (!known.contains(m.id)) m,
    ];
    if (added.isEmpty) return;
    await _write([...current, ...added]);
    try {
      _appended.add((path: (await _resolveFile()).path, added: added));
    } catch (_) {
      // Nobody to tell: the next read of the file has them.
    }
  });

  Future<List<AiMessage>> _read() async {
    try {
      final file = await _resolveFile();
      if (!await file.exists()) return const [];
      final text = await file.readAsString();
      if (text.trim().isEmpty) return const [];
      final decoded = jsonDecode(text);
      if (decoded is! List) return const [];
      final out = <AiMessage>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          try {
            out.add(AiMessage.fromJson(item));
          } catch (_) {
            // Skip a single malformed row rather than dropping the whole log.
          }
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _write(List<AiMessage> messages) async {
    try {
      final file = await _resolveFile();
      await file.parent.create(recursive: true);
      final capped = messages.length > maxMessages
          ? messages.sublist(messages.length - maxMessages)
          : messages;
      await file.writeAsString(
        jsonEncode(capped.map((m) => m.toJson()).toList()),
      );
    } catch (_) {
      // Persistence is best-effort — a failed save must never break the chat.
    }
  }

  Future<void> _delete() async {
    try {
      final file = await _resolveFile();
      if (await file.exists()) await file.delete();
    } catch (_) {
      // ignore
    }
  }
}
