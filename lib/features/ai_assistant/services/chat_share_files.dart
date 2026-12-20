import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'chat_history_store.dart';
import 'chat_share.dart';
import 'chat_sessions_store.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Scrive la chat [session] del progetto [projectPath] (null: nessun progetto)
/// nella cartella delle condivisioni, `~/.brainiac/shares/chat/`, e dà il
/// percorso del file (solo dell'utente, `0600`: vedi [ChatShareStore]).
/// Legge la cronologia dove la scrive la chat.
Future<String> exportChatShare({
  required String? projectPath,
  required ChatSessionMeta session,
}) async {
  final support = await getApplicationSupportDirectory();
  final history = JsonFileChatHistoryStore(
    () async => File(
      '${support.path}/'
      '${chatHistoryFileName(projectPath, sessionId: session.id)}',
    ),
  );
  final messages = await history.load();
  final home = userHomeDir() ?? Directory.systemTemp.path;
  final projectName = projectPath == null
      ? 'nessun progetto'
      : projectPath.split('/').where((p) => p.isNotEmpty).last;
  return ChatShareStore(
    () async => Directory('$home/.brainiac/shares/chat'),
  ).write(
    session: session,
    projectName: projectName,
    projectPath: projectPath ?? '',
    messages: messages,
  );
}
