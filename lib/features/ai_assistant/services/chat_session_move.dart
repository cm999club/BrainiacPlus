import 'dart:io';

import '../controllers/chat_sessions_controller.dart';
import '../models/ai_message.dart';
import 'chat_history_store.dart';
import 'chat_sessions_store.dart';

String _scopeName(String? project) => project == null
    ? 'Chat libera'
    : project.split('/').where((s) => s.isNotEmpty).last;

/// Moves conversation [sessionId] from the [from] scope to the [to] scope
/// and returns its id there.
///
/// It always gets a fresh id in the destination: the `default` session maps
/// to the legacy file name with no suffix, so keeping the id could overwrite
/// the destination's own default conversation. The history is copied first,
/// with a note on top saying where it came from, and only then removed
/// from the source — a failure halfway leaves a copy, never a loss.
Future<String> moveChatSession({
  required ChatSessionsController from,
  required ChatSessionsController to,
  required String sessionId,
  required String? fromProject,
  required String? toProject,
  required Future<Directory> Function() resolveDir,
}) async {
  await from.ready;
  await to.ready;
  final meta = from.current.sessions.firstWhere((s) => s.id == sessionId);
  final newId = newChatSessionId();
  final dir = await resolveDir();

  File fileFor(String? project, String id) =>
      File('${dir.path}/${chatHistoryFileName(project, sessionId: id)}');

  final source = JsonFileChatHistoryStore(
    () async => fileFor(fromProject, sessionId),
  );
  final dest = JsonFileChatHistoryStore(() async => fileFor(toProject, newId));
  final messages = await source.load();
  await dest.save([
    assistantMessage(
      '↪ Spostata da ${_scopeName(fromProject)} in ${_scopeName(toProject)}.',
      agentId: 'coordinator',
    ),
    ...messages,
  ]);

  await to.adoptSession(
    ChatSessionMeta(
      id: newId,
      title: meta.title,
      createdAt: meta.createdAt,
      updatedAt: DateTime.now(),
    ),
  );
  await from.deleteSession(sessionId);
  return newId;
}
