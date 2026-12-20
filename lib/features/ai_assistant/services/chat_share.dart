import 'dart:io';

import '../models/ai_message.dart';
import 'chat_history_store.dart' show isSafeChatSessionId;
import 'chat_sessions_store.dart';
import '../../../core/services/trusted_tools.dart';

/// Condividere una chat con un altro assistente (Claude Desktop, Claude Code,
/// Codex) per farla esaminare: cosa ha fatto, dove poteva fare meglio.
///
/// Nessuna rete: la chat diventa un file Markdown locale, e l'identificativo
/// e il prompt servono a passarla. Il ragionamento interno del modello resta
/// fuori: non è la risposta, e chi valuta deve vedere quella.
class ChatShare {
  ChatShare._();

  /// L'identificativo da copiare: progetto e conversazione, nient'altro.
  static String identifier({
    required String projectPath,
    required String sessionId,
  }) => 'brainiac-chat://${Uri.encodeComponent(projectPath)}/$sessionId';

  /// La chat come Markdown: intestazione, poi un turno per messaggio.
  static String markdown({
    required ChatSessionMeta session,
    required String projectName,
    required String projectPath,
    required List<AiMessage> messages,
  }) {
    final b = StringBuffer()
      ..writeln('# ${session.title}')
      ..writeln()
      ..writeln(
        '- Identificativo: `${identifier(projectPath: projectPath, sessionId: session.id)}`',
      )
      ..writeln('- Progetto: $projectName (`$projectPath`)')
      ..writeln('- Creata: ${_stamp(session.createdAt)}')
      ..writeln('- Ultimo uso: ${_stamp(session.lastActivity)}')
      ..writeln('- Messaggi: ${messages.length}')
      ..writeln()
      ..writeln(
        '> Il ragionamento interno del modello non è incluso: '
        'non è la risposta.',
      )
      ..writeln();
    for (var i = 0; i < messages.length; i++) {
      final m = messages[i];
      final who = m.role == 'user' ? 'Tu' : 'Assistente';
      final flag = m.isError ? ' · errore' : '';
      b
        ..writeln('## ${i + 1} · $who · ${_clock(m.timestamp)}$flag')
        ..writeln()
        ..writeln(m.content.trimRight())
        ..writeln();
      final actions = m.actions;
      if (actions != null && actions.isNotEmpty) {
        b.writeln('Azioni:');
        for (final a in actions) {
          b.writeln('- $a');
        }
        b.writeln();
      }
    }
    return b.toString();
  }

  /// Il prompt da incollare nell'altro assistente, con il file e l'identificativo.
  static String prompt({
    required String filePath,
    required String identifier,
  }) =>
      'Esamina la conversazione in $filePath (identificativo $identifier), '
      'scritta con BrainiacPlus. Dimmi cosa ha fatto l\'assistente, dove '
      'sbaglia o è impreciso, come avrebbe potuto fare meglio, e se le azioni '
      'dichiarate corrispondono a quello che è successo. Poi riscrivi le '
      'risposte alle domande dell\'utente come le daresti tu, così posso '
      'confrontarle.';

  static String _stamp(DateTime t) => '${_day(t)} ${_clock(t)}';

  static String _day(DateTime t) =>
      '${t.year.toString().padLeft(4, '0')}-'
      '${t.month.toString().padLeft(2, '0')}-'
      '${t.day.toString().padLeft(2, '0')}';

  static String _clock(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';
}

/// Scrive la chat condivisa in una cartella propria, fuori dal progetto.
///
/// Il file è la conversazione intera: è solo del suo utente (`0600`, come le
/// corse sospese di `JsonFileSuspendedRunStore`), con i permessi messi sul
/// file temporaneo prima di scriverci, poi rinominato al suo posto. Anche la
/// cartella è solo sua (`0700`): gli altri non vedono nemmeno i nomi.
class ChatShareStore {
  final Future<Directory> Function() _resolveDir;

  /// Dà a [path] i permessi [mode] (`600` al file, `700` alla cartella);
  /// true quando ci riesce. Iniettabile perché il fallimento si possa
  /// provare.
  final Future<bool> Function(String path, String mode) chmod;

  ChatShareStore(this._resolveDir, {this.chmod = _chmod});

  /// Su Windows non ci sono permessi POSIX: nulla da fare.
  static Future<bool> _chmod(String path, String mode) async {
    if (Platform.isWindows) return true;
    return trustedChmod(path, mode);
  }

  /// Scrive `<dir>/<sessionId>.md` e dà il percorso. Un id che non è un id
  /// (contiene `/`, `..`) è rifiutato prima di toccare il disco. Se i
  /// permessi (`0700` alla cartella, `0600` al file) non si applicano non
  /// esporta nulla.
  Future<String> write({
    required ChatSessionMeta session,
    required String projectName,
    required String projectPath,
    required List<AiMessage> messages,
  }) async {
    if (!isSafeChatSessionId(session.id)) {
      throw ArgumentError.value(session.id, 'session.id', 'not a chat id');
    }
    final dir = await _resolveDir();
    dir.createSync(recursive: true);
    if (!await chmod(dir.path, '700')) {
      throw FileSystemException(
        'i permessi 0700 non sono stati applicati',
        dir.path,
      );
    }
    final file = File('${dir.path}/${session.id}.md');
    final tmp = File('${file.path}.tmp');
    try {
      tmp.writeAsStringSync('', flush: true);
      if (!await chmod(tmp.path, '600')) {
        throw FileSystemException(
          'i permessi 0600 non sono stati applicati',
          tmp.path,
        );
      }
      tmp.writeAsStringSync(
        ChatShare.markdown(
          session: session,
          projectName: projectName,
          projectPath: projectPath,
          messages: messages,
        ),
        flush: true,
      );
      tmp.renameSync(file.path);
    } catch (_) {
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } catch (_) {}
      rethrow;
    }
    return file.path;
  }
}
