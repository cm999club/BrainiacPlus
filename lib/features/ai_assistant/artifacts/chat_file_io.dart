/// I file che la chat nomina (allegati, file scritti da una run, percorsi
/// citati nella risposta) si aprono nel pannello flottante accanto alla
/// conversazione, si leggono e si modificano. Qui la lettura e la
/// scrittura, Dart puro: si provano senza widget.
///
/// Le regole sono quelle degli altri lettori dell'app: niente dentro
/// `~/.brainiac` né nelle cartelle dei token ([isOffLimitsToReaders], che
/// segue i link), niente di troppo grande, niente di binario. Il testo
/// resta sullo schermo della persona: non va a nessun modello.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/services/bookkeeping_io.dart' show isOffLimitsToReaders;

/// Oltre questo un file non si apre nel pannello: un editor di testo in
/// Flutter con milioni di caratteri si siede.
const kChatFileMaxBytes = 2 * 1024 * 1024;

/// [raw] come percorso assoluto e normalizzato: un percorso relativo (una
/// risposta che cita `lib/main.dart`) si legge dalla cartella del progetto
/// della chat, [base]; senza progetto, null.
String? resolveChatPath(String raw, {String? base}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (p.isAbsolute(trimmed)) return p.normalize(trimmed);
  if (base == null || base.trim().isEmpty) return null;
  final joined = p.normalize(p.join(base, trimmed));
  // `../../etc/passwd` citato in una risposta non esce dal progetto.
  if (!p.isWithin(p.normalize(base), joined)) return null;
  return joined;
}

/// Perché un file non si apre nel pannello.
enum ChatFileProblem { missing, refused, tooBig, binary, unreadable }

sealed class ChatFileLoad {
  const ChatFileLoad();
}

/// Il file, letto come testo.
class ChatFileText extends ChatFileLoad {
  final String path;
  final String text;

  /// L'ultima modifica sul disco quando è stato letto: «Salva» la confronta
  /// per non scrivere sopra un cambiamento fatto da altri (l'agente, un
  /// editor) nel frattempo.
  final DateTime modified;
  final int bytes;

  const ChatFileText({
    required this.path,
    required this.text,
    required this.modified,
    required this.bytes,
  });
}

class ChatFileUnavailable extends ChatFileLoad {
  final String path;
  final ChatFileProblem problem;

  /// Il dettaglio per [ChatFileProblem.unreadable] e la misura per
  /// [ChatFileProblem.tooBig].
  final String? detail;
  final int? bytes;

  const ChatFileUnavailable(this.path, this.problem, {this.detail, this.bytes});
}

/// Legge [path] per il pannello.
ChatFileLoad loadChatFile(String path, {int maxBytes = kChatFileMaxBytes}) {
  try {
    if (isOffLimitsToReaders(path)) {
      return ChatFileUnavailable(path, ChatFileProblem.refused);
    }
    final file = File(path);
    final type = FileSystemEntity.typeSync(path);
    if (type == FileSystemEntityType.notFound) {
      return ChatFileUnavailable(path, ChatFileProblem.missing);
    }
    if (type == FileSystemEntityType.directory) {
      return ChatFileUnavailable(path, ChatFileProblem.binary);
    }
    final stat = file.statSync();
    if (stat.size > maxBytes) {
      return ChatFileUnavailable(
        path,
        ChatFileProblem.tooBig,
        bytes: stat.size,
      );
    }
    final bytes = file.readAsBytesSync();
    if (looksBinary(bytes)) {
      return ChatFileUnavailable(path, ChatFileProblem.binary);
    }
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      return ChatFileUnavailable(path, ChatFileProblem.binary);
    }
    return ChatFileText(
      path: path,
      text: text,
      modified: stat.modified,
      bytes: bytes.length,
    );
  } on FileSystemException catch (e) {
    return ChatFileUnavailable(
      path,
      ChatFileProblem.unreadable,
      detail: e.osError?.message ?? e.message,
    );
  }
}

/// Un byte zero nei primi 8 KiB: un'immagine, un archivio, un eseguibile.
bool looksBinary(List<int> bytes) {
  final n = bytes.length < 8192 ? bytes.length : 8192;
  for (var i = 0; i < n; i++) {
    if (bytes[i] == 0) return true;
  }
  return false;
}

enum ChatFileSaveOutcome {
  saved,

  /// Il file è cambiato sul disco dopo che il pannello l'ha letto: niente
  /// è stato scritto. Con `overwrite: true` si scrive lo stesso.
  changedOnDisk,
  refused,
  failed,
}

class ChatFileSave {
  final ChatFileSaveOutcome outcome;

  /// La nuova ultima modifica, dopo [ChatFileSaveOutcome.saved].
  final DateTime? modified;
  final String? detail;

  const ChatFileSave(this.outcome, {this.modified, this.detail});
}

/// Scrive [text] in [path], solo su un clic della persona. Rifiuta le
/// stesse cartelle della lettura; se il file è cambiato sul disco dopo
/// [readAt] chiede conferma ([ChatFileSaveOutcome.changedOnDisk]).
ChatFileSave saveChatFile(
  String path,
  String text, {
  DateTime? readAt,
  bool overwrite = false,
}) {
  try {
    if (isOffLimitsToReaders(path)) {
      return const ChatFileSave(ChatFileSaveOutcome.refused);
    }
    final file = File(path);
    if (!overwrite && readAt != null && file.existsSync()) {
      final now = file.statSync().modified;
      if (now.isAfter(readAt)) {
        return const ChatFileSave(ChatFileSaveOutcome.changedOnDisk);
      }
    }
    // Sul file stesso, non un temporaneo rinominato: tiene permessi,
    // proprietario e i link fisici che la persona ha.
    file.writeAsStringSync(text, flush: true);
    return ChatFileSave(
      ChatFileSaveOutcome.saved,
      modified: file.statSync().modified,
    );
  } on FileSystemException catch (e) {
    return ChatFileSave(
      ChatFileSaveOutcome.failed,
      detail: e.osError?.message ?? e.message,
    );
  }
}

/// Il linguaggio per l'evidenziazione, dall'estensione.
String? languageOfPath(String path) {
  final ext = p.extension(path).toLowerCase().replaceFirst('.', '');
  return switch (ext) {
    'md' || 'markdown' => 'md',
    'htm' || 'html' || 'svg' || 'xml' => 'html',
    'yml' => 'yaml',
    'py' => 'python',
    'js' || 'mjs' || 'cjs' => 'javascript',
    'ts' || 'tsx' => 'typescript',
    'sh' || 'bash' || 'zsh' => 'bash',
    'rs' => 'rust',
    'kt' || 'kts' => 'kotlin',
    '' => null,
    _ => ext,
  };
}

/// «12,4 KB», «1,8 MB»: la misura detta a una persona.
String humanBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1).replaceAll('.', ',')} KB';
  final mb = kb / 1024;
  return '${mb.toStringAsFixed(1).replaceAll('.', ',')} MB';
}
