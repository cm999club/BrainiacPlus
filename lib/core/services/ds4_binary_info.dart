import 'dart:io';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Quale binario ds4 c'è sul disco, e se il processo vivo è ancora quello.
///
/// Il 2026-09-16 una ricompilazione ha sovrascritto `~/ai/ds4/ds4-server`
/// mentre il server girava: il processo ha continuato dall'inode vecchio
/// e `/proc/<pid>/exe` è diventato `… (deleted)`. Da fuori tutto sembrava
/// normale, ma il binario in esecuzione e quello su disco erano due cose
/// diverse — e al riavvio successivo sarebbe partito l'altro, senza
/// preavviso.
class Ds4BinaryInfo {
  final String path;
  final bool exists;
  final int sizeBytes;
  final DateTime? modified;

  /// Un processo ds4-server è vivo.
  final bool running;

  /// Il processo vivo esegue un binario che sul disco non c'è più:
  /// riavviarlo cambierebbe versione.
  final bool runningReplaced;

  const Ds4BinaryInfo({
    required this.path,
    required this.exists,
    required this.sizeBytes,
    required this.modified,
    required this.running,
    required this.runningReplaced,
  });

  /// La riga da mostrare: dimensione e data di build, o il motivo per cui
  /// non c'è niente da mostrare.
  String get label {
    if (!exists) return 'Nessun binario in $path';
    // Con la virgola, come i GB del resto della scheda: diceva «8.9 MB».
    final mb = (sizeBytes / (1024 * 1024))
        .toStringAsFixed(1)
        .replaceAll('.', ',');
    final when = modified == null ? '' : ' · ${_stamp(modified!)}';
    return '$mb MB$when';
  }

  /// L'avvertimento, o null quando non c'è niente da avvertire.
  String? get warning => runningReplaced
      ? 'Il ds4 in esecuzione non è più il binario su disco: è stato '
            'ricompilato o sostituito dopo l\'avvio. Riavvialo per usare '
            'quello nuovo.'
      : null;

  static String _stamp(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:'
        '${two(d.minute)}';
  }
}

/// Legge [Ds4BinaryInfo] dal filesystem. I due accessi al sistema sono
/// iniettabili: i test non hanno né un binario ds4 né un `/proc`.
class Ds4BinaryReader {
  final String binaryPath;
  final FileStat? Function(String path) _stat;

  /// I target di `/proc/<pid>/exe` dei processi visibili. Un target che
  /// finisce con ` (deleted)` è un binario sostituito sotto i piedi del
  /// processo — è così che Linux lo dice.
  final List<String> Function() _runningExePaths;

  Ds4BinaryReader({
    String? binaryPath,
    FileStat? Function(String path)? stat,
    List<String> Function()? runningExePaths,
  }) : binaryPath = binaryPath ?? '${userHomeDir() ?? ''}/ai/ds4/ds4-server',
       _stat = stat ?? _defaultStat,
       _runningExePaths = runningExePaths ?? runningExeTargets;

  static FileStat? _defaultStat(String path) {
    try {
      final file = File(path);
      return file.existsSync() ? file.statSync() : null;
    } on FileSystemException {
      return null;
    }
  }

  /// I target di `/proc/<pid>/exe` di tutti i processi visibili; vuoto fuori
  /// da Linux. Pubblico perché anche `EngineProcesses` legge i server dei
  /// motori da qui (in un isolate: la scansione tocca ogni processo).
  static List<String> runningExeTargets() {
    if (!Platform.isLinux) return const [];
    final targets = <String>[];
    try {
      for (final entry in Directory('/proc').listSync()) {
        final name = entry.path.split('/').last;
        if (int.tryParse(name) == null) continue;
        try {
          targets.add(Link('${entry.path}/exe').targetSync());
        } on FileSystemException {
          // Processo di un altro utente, o morto nel frattempo: si salta.
        }
      }
    } on FileSystemException {
      return const [];
    }
    return targets;
  }

  Ds4BinaryInfo read() {
    final stat = _stat(binaryPath);
    var running = false;
    var replaced = false;
    for (final target in _runningExePaths()) {
      final deleted = target.endsWith(' (deleted)');
      final clean = deleted
          ? target.substring(0, target.length - ' (deleted)'.length)
          : target;
      if (clean != binaryPath) continue;
      running = true;
      if (deleted) replaced = true;
    }
    return Ds4BinaryInfo(
      path: binaryPath,
      exists: stat != null,
      sizeBytes: stat?.size ?? 0,
      modified: stat?.modified,
      running: running,
      runningReplaced: replaced,
    );
  }
}
