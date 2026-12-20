import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// One failure, plus how many times it has happened.
///
/// [count] exists because the errors that matter most repeat: something that
/// throws during build throws again on every frame. Without collapsing them,
/// fifty identical lines push every other error out of the list and the one
/// clue you needed is gone.
class ErrorEntry {
  final Object error;
  final StackTrace? stackTrace;

  /// When this error was seen the first time.
  final DateTime timestamp;

  /// When it was last seen. Equals [timestamp] until it repeats.
  final DateTime lastSeen;

  final String context;

  /// Number of occurrences collapsed into this entry. Always ≥ 1.
  final int count;

  /// [error] as text, computed once when the entry is made.
  ///
  /// Never `'$error'` again after that: describing a `FlutterErrorDetails`
  /// in a debug build asks the Widget Inspector about the widget, and for a
  /// widget already taken off the tree that raises a new error, which used to
  /// come back here, be described again, and freeze the UI thread in a loop
  /// (2026-12-02, test 5 of the browser on the workstation: 9113 repeats).
  final String message;

  ErrorEntry({
    required this.error,
    required this.stackTrace,
    required this.timestamp,
    required this.context,
    DateTime? lastSeen,
    this.count = 1,
    String? message,
  }) : lastSeen = lastSeen ?? timestamp,
       message = message ?? describeError(error);

  /// True while [describeError] is running: an error reported meanwhile is a
  /// side effect of describing another one, and [ErrorReporter] drops it.
  static bool get isDescribing => _describing;
  static bool _describing = false;

  /// [error] as text, without letting the description fail or recurse: if
  /// `toString` throws, the exception alone (for framework errors) or the
  /// type name.
  static String describeError(Object error) {
    if (_describing) return '${error.runtimeType}';
    _describing = true;
    try {
      return error.toString();
    } catch (_) {
      try {
        if (error is FlutterErrorDetails) return error.exceptionAsString();
      } catch (_) {}
      return '${error.runtimeType} (descrizione non disponibile)';
    } finally {
      _describing = false;
    }
  }

  /// What makes two reports "the same error". The first stack frame is part
  /// of it so that one message thrown from two places stays two problems.
  String get signature => '$context|$message|${firstFrame ?? ''}';

  /// The first non-empty line of the stack trace — usually the throw site.
  String? get firstFrame {
    final trace = stackTrace?.toString();
    if (trace == null) return null;
    for (final line in trace.split('\n')) {
      if (line.trim().isNotEmpty) return line.trim();
    }
    return null;
  }

  ErrorEntry seenAgain(DateTime at) => ErrorEntry(
    error: error,
    stackTrace: stackTrace,
    timestamp: timestamp,
    lastSeen: at,
    context: context,
    count: count + 1,
    message: message,
  );

  /// One line, for the log file and for the clipboard.
  String toLogLine() {
    final repeats = count > 1 ? ' (×$count)' : '';
    return '${lastSeen.toIso8601String()} [$context]$repeats $message';
  }

  /// Everything known about this error, for the clipboard: the line above
  /// plus the stack trace, so a pasted report is actually actionable.
  String toReport() => '${toLogLine()}\n${stackTrace ?? 'nessuno stack trace'}';
}

/// Where errors are persisted so they survive the app being closed.
abstract class ErrorSink {
  void write(ErrorEntry entry);
}

/// Appends errors to a plain-text file, newest last.
///
/// Deliberately best-effort: a logger that throws while logging an error
/// would replace the problem you are chasing with one of its own.
class FileErrorSink implements ErrorSink {
  final File file;

  /// Truncate once the file passes this size, so a crash loop cannot fill
  /// the disk overnight.
  final int maxBytes;

  FileErrorSink(this.file, {this.maxBytes = 1024 * 1024});

  @override
  void write(ErrorEntry entry) {
    try {
      file.parent.createSync(recursive: true);
      if (file.existsSync() && file.lengthSync() > maxBytes) {
        file.writeAsStringSync('');
      }
      file.writeAsStringSync(
        '${entry.toReport()}\n\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Losing a log line is acceptable; crashing the app over one is not.
    }
  }
}

class ErrorReporter {
  ErrorReporter._();

  static final ErrorReporter instance = ErrorReporter._();

  /// Maximum number of distinct entries kept in [errors].
  static const int maxEntries = 50;

  final ValueNotifier<List<ErrorEntry>> errors =
      ValueNotifier<List<ErrorEntry>>(<ErrorEntry>[]);

  /// Optional persistence. Configured lazily on the first error, or injected
  /// by tests. [useSink] replaces it without any filesystem access.
  ErrorSink? sink;

  /// Where [sink] writes, shown in the UI so the file can be found.
  String? logPath;

  bool _sinkResolved = false;

  /// Points persistence at [sink], or disables it with null. Tests call this
  /// so reporting an error never touches the disk.
  void useSink(ErrorSink? sink, {String? logPath}) {
    this.sink = sink;
    this.logPath = logPath;
    _sinkResolved = true;
  }

  /// Default persistence: `$XDG_DATA_HOME/brainiac_plus/errors.log`.
  ///
  /// Resolved from the environment rather than path_provider so it needs no
  /// async call and no plugin, which keeps the error path free of anything
  /// that could itself fail while an error is being handled.
  void _resolveSink() {
    _sinkResolved = true;
    try {
      final env = Platform.environment;
      final base =
          env['XDG_DATA_HOME'] ??
          (userHomeFrom(env) != null
              ? '${userHomeFrom(env)}/.local/share'
              : null);
      if (base == null) return;
      final path = '$base/brainiac_plus/errors.log';
      sink = FileErrorSink(File(path));
      logPath = path;
    } catch (_) {
      // No home directory, read-only filesystem, unsupported platform: the
      // banner still works, only the file copy is missing.
    }
  }

  // Pending entries not yet published to [errors].
  final List<ErrorEntry> _buffer = <ErrorEntry>[];

  // True while [errors.value] is being assigned. A listener that throws during
  // notification (e.g. a ValueListenableBuilder calling markNeedsBuild during a
  // build) would route back here through FlutterError.onError; without this
  // guard each such error would be reported again, recursing infinitely and
  // freezing the UI.
  bool _isPublishing = false;
  bool _flushScheduled = false;

  /// A coding agent driving the app through Marionette (debug builds only)
  /// sometimes asks for an element that isn't there. That failure belongs to
  /// the agent's tool call, which already gets the error back; shown in the
  /// red banner it read as an app crash to the person using the app.
  /// `presentError` has printed it to the console anyway.
  static bool isDevToolNoise(Object error) {
    if (error is! FlutterErrorDetails) return false;
    final context = error.context?.toString() ?? '';
    return context.contains('ext.flutter.marionette');
  }

  /// Records a failure.
  ///
  /// [echo] mirrors the error to the console. It defaults to on for every
  /// context except `flutter`, because the asynchronous paths — the zone
  /// guard and `PlatformDispatcher.onError` — used to report *only* to the
  /// on-screen banner: the terminal stayed clean while the app was showing an
  /// error, which made those failures impossible to diagnose from logs.
  /// Framework errors are excluded because `FlutterError.presentError` has
  /// already printed them, in more detail than this would.
  void report(
    Object error,
    StackTrace? stackTrace, {
    String context = 'app',
    bool? echo,
  }) {
    // Drop errors raised while we are publishing a batch: they are caused by a
    // listener of [errors] and reporting them would recurse without end.
    if (_isPublishing) return;
    // Drop errors raised while another one is being described (see
    // [ErrorEntry.message]): reporting them would describe them in turn.
    if (ErrorEntry.isDescribing) return;
    if (isDevToolNoise(error)) return;

    if (!_sinkResolved) _resolveSink();

    final entry = ErrorEntry(
      error: error,
      stackTrace: stackTrace,
      timestamp: DateTime.now(),
      context: context,
    );
    if (echo ?? context != 'flutter') {
      debugPrint('❌ [$context] ${entry.message}');
      if (stackTrace != null) debugPrintStack(stackTrace: stackTrace);
    }

    _buffer.add(entry);

    _scheduleFlush();
  }

  void _scheduleFlush() {
    if (_flushScheduled) return;
    _flushScheduled = true;

    // notifyListeners() must not fire while a frame is being built/laid
    // out/painted, otherwise a listening widget throws "markNeedsBuild called
    // during build". Defer to after the current frame when one is in flight.
    final binding = SchedulerBinding.instance;
    final phase = binding.schedulerPhase;
    final inFrame =
        phase != SchedulerPhase.idle &&
        phase != SchedulerPhase.postFrameCallbacks;

    if (inFrame) {
      binding.addPostFrameCallback((_) => _flush());
    } else {
      _flush();
    }
  }

  void _flush() {
    _flushScheduled = false;
    if (_buffer.isEmpty) return;

    final next = List<ErrorEntry>.from(errors.value);
    for (final entry in _buffer) {
      final at = _mergeInto(next, entry);
      sink?.write(next[at]);
    }
    _buffer.clear();

    if (next.length > maxEntries) {
      next.removeRange(0, next.length - maxEntries);
    }

    _isPublishing = true;
    try {
      errors.value = next;
    } finally {
      _isPublishing = false;
    }
  }

  /// Adds [entry] to [list], collapsing it onto an identical earlier one.
  /// Returns the index it ended up at — always the last, so "the newest
  /// error" and "the one the banner shows" stay the same thing.
  int _mergeInto(List<ErrorEntry> list, ErrorEntry entry) {
    final existing = list.indexWhere((e) => e.signature == entry.signature);
    if (existing >= 0) {
      final merged = list.removeAt(existing).seenAgain(entry.timestamp);
      list.add(merged);
    } else {
      list.add(entry);
    }
    return list.length - 1;
  }

  /// Forgets a single error — used by the banner's per-error dismiss, so
  /// reading one message does not throw away the others.
  void dismiss(ErrorEntry entry) {
    final next = List<ErrorEntry>.from(errors.value)
      ..removeWhere((e) => e.signature == entry.signature);
    _isPublishing = true;
    try {
      errors.value = next;
    } finally {
      _isPublishing = false;
    }
  }

  void clear() {
    _buffer.clear();
    errors.value = <ErrorEntry>[];
  }
}

Future<Future<T>?> runWithErrorReporting<T>(Future<T> Function() body) async {
  return runZonedGuarded(body, (error, stackTrace) {
    ErrorReporter.instance.report(error, stackTrace, context: 'zone');
  });
}
