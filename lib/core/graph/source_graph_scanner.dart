import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'dart_import_resolver.dart';
import 'source_graph.dart';

/// Reads a project's [SourceGraph] off the UI thread (spec F3 §4.1).
///
/// La camminata e la lettura delle direttive costano ~100 ms su un progetto
/// di 900 file: in un isolate, mai sul thread UI. Una scansione si può
/// cancellare: chi la sostituisce (un ricaricamento) o chi non la vuole più
/// (la pagina chiusa) ferma l'isolate invece di aspettarne il risultato.
class SourceGraphScanner {
  /// [inIsolate] false scans on the calling isolate: widget tests, where
  /// time is fake and an isolate's reply never arrives.
  const SourceGraphScanner({this.inIsolate = true, this.debugHold});

  final bool inIsolate;

  /// For tests only: the isolate spins this long before it walks, a walk
  /// that only killing it can cut short. (Pure Dart here, no
  /// `@visibleForTesting`: `tool/graph_lod_stats.dart` runs with `dart`.)
  final Duration? debugHold;

  /// For tests only: how many scan isolates are alive (spawned, not yet
  /// exited). A cancelled scan's must go before its walk would end.
  static int get debugLiveIsolates => _IsolateScan._live;

  /// Starts reading the project at [projectRoot]; see [SourceScan].
  SourceScan start(
    String projectRoot, {
    int maxFiles = SourceGraph.defaultMaxFiles,
  }) {
    if (!inIsolate) {
      return _DoneScan(
        Future.sync(() => scanSourceGraphSync(projectRoot, maxFiles: maxFiles)),
      );
    }
    return _IsolateScan(projectRoot, maxFiles, debugHold);
  }

  /// The project's graph; throws [SourceScanException] when the project
  /// cannot be read.
  Future<SourceGraph> scan(
    String projectRoot, {
    int maxFiles = SourceGraph.defaultMaxFiles,
  }) => start(projectRoot, maxFiles: maxFiles).result;
}

/// A scan under way.
abstract interface class SourceScan {
  /// The graph; a [SourceScanException] when the project cannot be read,
  /// [SourceScanCancelled] after [cancel].
  Future<SourceGraph> get result;

  /// Stops the scan (its isolate is killed) unless it is over.
  void cancel();

  /// Whether [cancel] stopped it before it ended.
  bool get isCancelled;
}

/// The project could not be read (its folder is gone or not readable).
class SourceScanException implements Exception {
  const SourceScanException(this.message, {this.osErrorCode, String? reason})
    : _reason = reason;

  /// From [e], the error listing the project's folder raised.
  factory SourceScanException.of(FileSystemException e) => SourceScanException(
    [e.message, if (e.path != null) e.path].join(': ') +
        (e.osError == null ? '' : ' (${e.osError!.message})'),
    osErrorCode: e.osError?.errorCode,
  );

  /// What went wrong as the system says it, in English: for a tooltip.
  final String message;

  /// The system's error number (errno), when the file system gave one.
  final int? osErrorCode;

  final String? _reason;

  /// Why, in Italian, for the user: «la cartella non c'è più», «permesso
  /// negato», …
  String get reason =>
      _reason ??
      switch (osErrorCode) {
        2 => 'la cartella non c\'è più',
        1 || 13 => 'permesso negato',
        20 => 'non è una cartella',
        final int code => 'errore del sistema (codice $code)',
        null => 'errore inatteso nella lettura',
      };

  @override
  String toString() => 'SourceScanException: $message';
}

/// The scan was cancelled before it ended.
class SourceScanCancelled implements Exception {
  const SourceScanCancelled();

  @override
  String toString() => 'SourceScanCancelled';
}

class _DoneScan implements SourceScan {
  _DoneScan(Future<SourceGraph> graph)
    : result = graph.onError<FileSystemException>(
        (e, _) => throw SourceScanException.of(e),
      );

  @override
  final Future<SourceGraph> result;

  @override
  bool get isCancelled => false;

  @override
  void cancel() {}
}

/// One isolate per scan, spawned by hand rather than with `Isolate.run`,
/// which gives no handle to kill.
class _IsolateScan implements SourceScan {
  _IsolateScan(String root, int maxFiles, Duration? hold) {
    // Il risultato, un errore ([messaggio, stack]) e l'uscita (null)
    // arrivano tutti qui: per il risultato vince il primo, e la porta resta
    // aperta fino all'uscita, anche dopo una cancellazione.
    _port.handler = _onMessage;
    // Una scansione cancellata finisce in errore anche se nessuno aspetta
    // più il risultato: non è un errore da segnalare.
    _done.future.ignore();
    _spawn(root, maxFiles, hold);
  }

  /// Scan isolates spawned and not yet exited.
  static int _live = 0;

  final _done = Completer<SourceGraph>();
  final _port = RawReceivePort(null, 'source-graph-scan');
  Isolate? _isolate;
  bool _cancelled = false;

  @override
  Future<SourceGraph> get result => _done.future;

  @override
  bool get isCancelled => _cancelled;

  Future<void> _spawn(String root, int maxFiles, Duration? hold) async {
    final Isolate isolate;
    try {
      isolate = await Isolate.spawn(
        _scanEntry,
        (_port.sendPort, root, maxFiles, hold?.inMicroseconds ?? 0),
        onExit: _port.sendPort,
        onError: _port.sendPort,
        errorsAreFatal: true,
        debugName: 'source-graph-scan',
      );
    } catch (e) {
      _port.close();
      _finish(
        error: SourceScanException(
          'could not start the scan: $e',
          reason: 'non riesco ad avviare la lettura dei file',
        ),
      );
      return;
    }
    _live++;
    _isolate = isolate;
    // Cancellata mentre nasceva: si ferma adesso.
    if (_done.isCompleted) isolate.kill(priority: Isolate.immediate);
  }

  void _onMessage(Object? message) {
    if (message == null) {
      // L'uscita: finita, fallita o fermata.
      _live--;
      _isolate = null;
      _port.close();
      _finish(
        error: const SourceScanException(
          'the scan ended without a graph',
          reason: 'la lettura si è interrotta',
        ),
      );
    } else if (message is SourceGraph) {
      _finish(graph: message);
    } else if (message is SourceScanException) {
      _finish(error: message);
    } else if (message is List && message.length == 2) {
      // Da onError: [errore, stack] come stringhe.
      _finish(error: SourceScanException('${message[0]}'));
    }
  }

  void _finish({SourceGraph? graph, Object? error}) {
    if (_done.isCompleted) return;
    if (graph != null) {
      _done.complete(graph);
    } else {
      _done.completeError(error!);
    }
  }

  @override
  void cancel() {
    if (_done.isCompleted) return;
    _cancelled = true;
    // immediate: l'isolate si ferma anche nel mezzo della camminata.
    _isolate?.kill(priority: Isolate.immediate);
    _finish(error: const SourceScanCancelled());
  }
}

/// Top-level so the isolate gets only the port and three values.
void _scanEntry((SendPort, String, int, int) request) {
  final (port, root, maxFiles, holdMicros) = request;
  if (holdMicros > 0) {
    // Per i test: una camminata lunga, che solo il kill interrompe.
    final clock = Stopwatch()..start();
    while (clock.elapsedMicroseconds < holdMicros) {}
  }
  final SourceGraph graph;
  try {
    graph = scanSourceGraphSync(root, maxFiles: maxFiles);
  } on FileSystemException catch (e) {
    Isolate.exit(port, SourceScanException.of(e));
  }
  // Isolate.exit consegna il grafo senza copiarlo.
  Isolate.exit(port, graph);
}

/// Most source files the walk collects before it stops, whatever
/// `maxFiles` says: a folder with a million files (a home directory added
/// as a project root) stays a bounded walk.
const int _walkCeiling = 200000;

/// Whether [scanSourceGraphSync] reads the file at [relative] (a path
/// under the project root, `/`-separated): the `pubspec.yaml` at the top,
/// or a file it lists ([sourceScanLists]). A write anywhere else cannot
/// change the graph.
bool sourceScanReads(String relative) {
  final path = relative.replaceAll(r'\', '/');
  final parts = path.split('/').where((s) => s.isNotEmpty).toList();
  if (parts.length == 1 && parts.single == 'pubspec.yaml') return true;
  return sourceScanLists(path);
}

/// Whether the file at [relative] (a path under the project root) would be
/// among the graph's files: a source file ([isSourceFileName]) under none
/// of the folders the walk skips (those starting with a dot and
/// [skippedSourceFolders]). Not `pubspec.yaml`, which the scan reads for
/// the package's name but never lists. With the cap of `maxFiles` apart,
/// a file it lists that the graph lacks was not on disk (F4 spec §3.5).
bool sourceScanLists(String relative) {
  final parts = relative
      .replaceAll(r'\', '/')
      .split('/')
      .where((s) => s.isNotEmpty)
      .toList();
  if (parts.isEmpty) return false;
  for (var i = 0; i < parts.length - 1; i++) {
    final folder = parts[i];
    if (folder.startsWith('.') || skippedSourceFolders.contains(folder)) {
      return false;
    }
  }
  return isSourceFileName(parts.last);
}

/// Walks [projectRoot] and reads its Dart directives, on the calling
/// isolate. Throws [FileSystemException] when [projectRoot] itself cannot
/// be listed; a folder under it that cannot be read is skipped.
///
/// - Links are never followed (`followLinks: false`; a link is neither a
///   file nor a folder to walk).
/// - Folders whose name starts with `.` and [skippedSourceFolders] are
///   skipped.
/// - Files whose extension [isSourceFileName] keeps; past [maxFiles], the
///   first [maxFiles] in path order, and the graph says it is truncated.
/// - `.dart` files up to [SourceGraph.maxDartBytes] are read for their
///   directives; the package name, and whether it is a Flutter project,
///   come from the root's `pubspec.yaml`.
SourceGraph scanSourceGraphSync(
  String projectRoot, {
  int maxFiles = SourceGraph.defaultMaxFiles,
}) {
  final root = p.normalize(projectRoot);
  // Prima della camminata: un file lasciato prima di questo momento, se
  // c'è ancora, la camminata lo trova.
  final listedFrom = DateTime.now().toUtc();
  final files = <String>[];
  var ceilingHit = false;

  void walk(Directory dir, String relative, {required bool top}) {
    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } on FileSystemException {
      if (top) rethrow;
      return;
    }
    for (final entry in entries) {
      if (ceilingHit) return;
      final name = p.basename(entry.path);
      final path = relative.isEmpty ? name : '$relative/$name';
      if (entry is Directory) {
        if (name.startsWith('.') || skippedSourceFolders.contains(name)) {
          continue;
        }
        walk(entry, path, top: false);
      } else if (entry is File && isSourceFileName(name)) {
        files.add(path);
        if (files.length >= _walkCeiling) ceilingHit = true;
      }
    }
  }

  walk(Directory(root), '', top: true);
  files.sort();
  final cap = maxFiles < 0 ? 0 : maxFiles;
  final truncated = ceilingHit || files.length > cap;
  final kept = files.length > cap ? files.sublist(0, cap) : files;

  String? packageName;
  var flutter = false;
  try {
    final pubspec = File(p.join(root, 'pubspec.yaml')).readAsStringSync();
    packageName = pubspecName(pubspec);
    flutter = pubspecUsesFlutter(pubspec);
  } on FileSystemException {
    packageName = null;
  }

  return SourceGraph.build(
    root: root,
    files: kept,
    packageName: packageName,
    truncated: truncated,
    flutter: flutter,
    scannedAt: listedFrom,
    readDart: (relative) {
      final file = File(p.join(root, relative));
      try {
        if (file.lengthSync() > SourceGraph.maxDartBytes) return null;
        // Un file non UTF-8 non deve fermare la scansione.
        return utf8.decode(file.readAsBytesSync(), allowMalformed: true);
      } on FileSystemException {
        return null;
      }
    },
  );
}
