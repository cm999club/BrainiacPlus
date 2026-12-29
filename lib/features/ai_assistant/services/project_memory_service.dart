import 'dart:io';
import 'project_file_io.dart';

/// Long-lived notes the assistant carries into every chat and agent run of a
/// project — what the project "already knows" (rules say HOW to work, memory
/// says WHAT we learned). Canonical file: `.brainiac/memory.md`. Same
/// defensive-sync-IO contract as ProjectRulesService: reads degrade to empty,
/// writes are best-effort, nothing here ever crashes the UI.
class ProjectMemoryService {
  /// Cap on injected memory, so a fat memory file can't crowd out the local
  /// model's context window.
  static const int maxInjectedChars = 4000;

  const ProjectMemoryService();

  File canonicalFile(String projectPath) =>
      File('$projectPath/.brainiac/memory.md');

  String read(String projectPath) {
    try {
      return readProjectFileText(canonicalFile(projectPath).path) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Restituisce se la scrittura è riuscita: il pannello lo dice, invece di
  /// mostrare «Saved» su un file che non è stato scritto.
  bool save(String projectPath, String content) {
    try {
      writeBookkeepingFile(canonicalFile(projectPath).path, content);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Appends one dated fact (`- [YYYY-MM-DD] fact`) — the same format the
  /// agent itself can use by writing the file with its confined write_file.
  /// Throws [ProjectFileWriteRefused] when `memory.md` (or `.brainiac`) is a
  /// link: the fact would land where the link points, not in the memory.
  void append(String projectPath, String fact, {DateTime? now}) {
    final date = (now ?? DateTime.now()).toIso8601String().substring(0, 10);
    final path = canonicalFile(projectPath).path;
    // A link is refused before anything is read: the existing text of a
    // linked file is not the memory.
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.link) {
      writeBookkeepingFile(path, '');
    }
    final existing = read(projectPath);
    final base = existing.isEmpty
        ? ''
        : existing.endsWith('\n')
        ? existing
        : '$existing\n';
    try {
      writeBookkeepingFile(path, '$base- [$date] ${fact.trim()}\n');
    } on ProjectFileWriteRefused {
      rethrow;
    } catch (_) {
      // Best-effort, as before: a full disk is not a crash.
    }
  }

  /// The memory formatted for injection into a system prompt, or an empty
  /// string when the project has no (non-blank) memory.
  String projectMemoryBlock(String projectPath) {
    final memory = read(projectPath).trim();
    if (memory.isEmpty) return '';
    return 'PROJECT MEMORY (facts saved earlier for this project — rely on '
        'them; persist NEW long-lived facts with the remember tool, which '
        'appends to .brainiac/memory.md):\n${_capped(memory)}';
  }

  /// La memoria della sandbox globale — lo STESSO file dove il tool
  /// remember scrive quando nessun progetto è attivo, finora scritto e
  /// mai riletto. Stesso cap del gemello di progetto, etichetta onesta.
  String globalMemoryBlock(String sandboxRoot) {
    final memory = read(sandboxRoot).trim();
    if (memory.isEmpty) return '';
    return 'MEMORIA GLOBALE (fatti salvati nelle conversazioni passate con '
        'il tool remember — fidati di questi; i NUOVI fatti durevoli '
        'salvali con remember):\n${_capped(memory)}';
  }

  /// The memory in [maxInjectedChars] at most. The facts are appended, so
  /// the newest are at the end: those stay, and the oldest go. It kept the
  /// head before, and a full memory hid every fact saved after it filled.
  String _capped(String memory) {
    final from = injectedFrom(memory);
    return from == 0 ? memory : '$olderNotShown\n${memory.substring(from)}';
  }

  /// Where the part the assistant reads begins in [memory]: 0 when it all
  /// fits, otherwise the first whole line within [maxInjectedChars] of the
  /// end.
  static int injectedFrom(String memory) {
    if (memory.length <= maxInjectedChars) return 0;
    final from = memory.length - maxInjectedChars;
    final nl = memory.indexOf('\n', from);
    return nl >= 0 && nl < memory.length - 1 ? nl + 1 : from;
  }

  /// The line in place of the facts that did not fit.
  static const olderNotShown =
      '…[memory truncated: older facts not shown — the memory needs tidying]';
}
