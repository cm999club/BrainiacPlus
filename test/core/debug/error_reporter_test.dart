import 'dart:io';

import 'package:brainiac_plus/core/debug/error_reporter.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _RecordingSink implements ErrorSink {
  final List<ErrorEntry> written = [];

  @override
  void write(ErrorEntry entry) => written.add(entry);
}

StackTrace _traceFrom(String firstFrame) =>
    StackTrace.fromString('$firstFrame\n#1      altro (file.dart:2:3)');

void main() {
  // SchedulerBinding.instance must exist for the deferred-flush logic.
  TestWidgetsFlutterBinding.ensureInitialized();

  final reporter = ErrorReporter.instance;
  late _RecordingSink sink;

  setUp(() {
    reporter.clear();
    sink = _RecordingSink();
    // Never let a test write to the real ~/.local/share log.
    reporter.useSink(sink, logPath: '/tmp/test-errors.log');
  });

  tearDown(() => reporter.useSink(null));

  test('a reported error is published to the notifier', () {
    reporter.report(Exception('boom'), StackTrace.current, context: 'test');

    expect(reporter.errors.value, hasLength(1));
    expect(reporter.errors.value.single.context, 'test');
    expect(reporter.errors.value.single.count, 1);
  });

  test('a failed Marionette tool call is not shown as an app error', () {
    reporter.report(
      FlutterErrorDetails(
        exception: Exception('Element matching {text: Consumi} not found'),
        context: ErrorDescription(
          'during a service extension callback for '
          '"ext.flutter.marionette.tap"',
        ),
      ),
      StackTrace.current,
      context: 'flutter',
    );
    expect(reporter.errors.value, isEmpty);

    reporter.report(
      FlutterErrorDetails(
        exception: Exception('real'),
        context: ErrorDescription('during layout'),
      ),
      StackTrace.current,
      context: 'flutter',
    );
    expect(reporter.errors.value, hasLength(1));
  });

  test('does not recurse when a listener re-reports during notification', () {
    // Reproduces the freeze: a listener throwing/reporting during publish
    // used to route back through report() and recurse without end.
    var notifications = 0;
    void listener() {
      notifications++;
      // Simulate the error-overlay throwing during build, which the global
      // FlutterError.onError handler turns into another report() call.
      reporter.report(Exception('reentrant'), null, context: 'reentrant');
    }

    reporter.errors.addListener(listener);
    addTearDown(() => reporter.errors.removeListener(listener));

    // Must return promptly instead of hanging.
    reporter.report(Exception('first'), null, context: 'first');

    // The re-entrant report is dropped, so the listener fires exactly once
    // and the loop terminates.
    expect(notifications, 1);
    expect(reporter.errors.value, hasLength(1));
    expect(reporter.errors.value.single.context, 'first');
  });

  test('keeps at most maxEntries distinct entries', () {
    for (var i = 0; i < ErrorReporter.maxEntries + 10; i++) {
      reporter.report(Exception('e$i'), null);
    }

    expect(reporter.errors.value, hasLength(ErrorReporter.maxEntries));
    // Oldest entries are trimmed; the last one survives.
    expect(
      (reporter.errors.value.last.error).toString(),
      contains('e${ErrorReporter.maxEntries + 9}'),
    );
  });

  test('clear empties both the buffer and the notifier', () {
    reporter.report(Exception('x'), null);
    expect(reporter.errors.value, isNotEmpty);

    reporter.clear();
    expect(reporter.errors.value, isEmpty);
  });

  group('errori ripetuti', () {
    test('lo stesso errore si accorpa invece di riempire la lista', () {
      // An error thrown during build repeats on every frame. Without
      // collapsing, 60 frames evict every other error from the list.
      final trace = _traceFrom('#0      build (schermata.dart:10:5)');
      for (var i = 0; i < 60; i++) {
        reporter.report(StateError('rotto'), trace, context: 'flutter');
      }

      expect(reporter.errors.value, hasLength(1));
      expect(reporter.errors.value.single.count, 60);
    });

    test('un errore accorpato non scaccia gli altri', () {
      reporter.report(Exception('raro ma importante'), null, context: 'zone');
      final trace = _traceFrom('#0      build (schermata.dart:10:5)');
      for (var i = 0; i < 100; i++) {
        reporter.report(StateError('rumoroso'), trace, context: 'flutter');
      }

      expect(reporter.errors.value, hasLength(2));
      expect(
        reporter.errors.value.first.error.toString(),
        contains('raro ma importante'),
      );
    });

    test('stesso messaggio da due punti diversi resta due problemi', () {
      reporter.report(
        StateError('rotto'),
        _traceFrom('#0      a (uno.dart:1:1)'),
        context: 'flutter',
      );
      reporter.report(
        StateError('rotto'),
        _traceFrom('#0      b (due.dart:1:1)'),
        context: 'flutter',
      );

      expect(reporter.errors.value, hasLength(2));
    });

    test('la ripetizione aggiorna lastSeen ma non il primo avvistamento', () {
      reporter.report(StateError('x'), _traceFrom('#0 a (u.dart:1:1)'));
      final first = reporter.errors.value.single;
      reporter.report(StateError('x'), _traceFrom('#0 a (u.dart:1:1)'));
      final second = reporter.errors.value.single;

      expect(second.timestamp, first.timestamp);
      expect(
        second.lastSeen.isAfter(first.lastSeen) ||
            second.lastSeen == first.lastSeen,
        isTrue,
      );
    });
  });

  group('descrizione senza giri', () {
    test('un errore si descrive una volta sola, anche se si ripete', () {
      final error = _CountingError();
      final trace = _traceFrom('#0      giro (a.dart:1:1)');
      for (var i = 0; i < 5; i++) {
        reporter.report(error, trace, context: 'test', echo: false);
      }
      expect(reporter.errors.value.single.count, 5);
      expect(reporter.errors.value.single.message, 'contato');
      // Once per report, never again for the signature, the log or the
      // banner.
      expect(error.described, 5);
    });

    test('un toString che esplode non blocca e lascia il tipo', () {
      reporter.report(_ExplodingError(), null, context: 'test', echo: false);
      final entry = reporter.errors.value.single;
      expect(entry.message, contains('_ExplodingError'));
      expect(sink.written.single.toReport(), contains('_ExplodingError'));
    });

    test('un FlutterErrorDetails che non si descrive mostra l\'eccezione', () {
      reporter.report(
        FlutterErrorDetails(
          exception: Exception('widget smontato'),
          informationCollector: () => throw StateError('inspector'),
        ),
        null,
        context: 'flutter',
      );
      expect(reporter.errors.value.single.message, contains('widget smontato'));
    });

    test('l\'errore nato descrivendo un altro non si registra', () {
      reporter.report(
        _ReportingError(reporter),
        null,
        context: 'test',
        echo: false,
      );
      expect(reporter.errors.value, hasLength(1));
      expect(reporter.errors.value.single.message, 'descritto');
    });
  });

  group('persistenza', () {
    test('ogni errore finisce nel sink, ripetizioni comprese', () {
      reporter.report(Exception('uno'), null);
      reporter.report(Exception('uno'), null);

      expect(sink.written, hasLength(2));
      expect(sink.written.last.count, 2);
    });

    test('il report copiabile contiene contesto, conteggio e stack', () {
      reporter.report(
        StateError('rotto'),
        _traceFrom('#0      build (schermata.dart:10:5)'),
        context: 'flutter',
      );
      reporter.report(
        StateError('rotto'),
        _traceFrom('#0      build (schermata.dart:10:5)'),
        context: 'flutter',
      );

      final report = reporter.errors.value.single.toReport();
      expect(report, contains('[flutter]'));
      expect(report, contains('×2'));
      expect(report, contains('rotto'));
      expect(report, contains('schermata.dart:10:5'));
    });

    test('FileErrorSink scrive, e tronca quando supera il limite', () {
      final file = File(
        '${Directory.systemTemp.createTempSync('bp-err').path}/errors.log',
      );
      final fileSink = FileErrorSink(file, maxBytes: 200);

      ErrorEntry entry(String message) => ErrorEntry(
        error: Exception(message),
        stackTrace: null,
        timestamp: DateTime(2026, 8, 27),
        context: 'test',
      );

      fileSink.write(entry('primo'));
      expect(file.readAsStringSync(), contains('primo'));

      for (var i = 0; i < 20; i++) {
        fileSink.write(entry('riempimento $i'));
      }

      // Rotated rather than grown without bound, and still usable after.
      expect(file.lengthSync(), lessThan(600));
      fileSink.write(entry('dopo la rotazione'));
      expect(file.readAsStringSync(), contains('dopo la rotazione'));
    });

    test('un sink che esplode non propaga l\'errore', () {
      // A directory sits where the log file should be, so every write fails.
      final dir = Directory.systemTemp.createTempSync('bp-err-dir');
      Directory('${dir.path}/errors.log').createSync();
      final fileSink = FileErrorSink(File('${dir.path}/errors.log'));

      expect(
        () => fileSink.write(
          ErrorEntry(
            error: Exception('x'),
            stackTrace: null,
            timestamp: DateTime(2026),
            context: 'test',
          ),
        ),
        returnsNormally,
      );
    });
  });

  group('dismiss', () {
    test('chiude solo l\'errore scelto', () {
      reporter.report(Exception('uno'), null, context: 'a');
      reporter.report(Exception('due'), null, context: 'b');

      reporter.dismiss(reporter.errors.value.first);

      expect(reporter.errors.value, hasLength(1));
      expect(reporter.errors.value.single.context, 'b');
    });
  });
}

class _CountingError {
  int described = 0;

  @override
  String toString() {
    described++;
    return 'contato';
  }
}

class _ExplodingError {
  @override
  String toString() => throw StateError('Looking up a deactivated widget');
}

/// Like the Widget Inspector in a debug build: describing this error
/// reports a new one.
class _ReportingError {
  final ErrorReporter reporter;
  _ReportingError(this.reporter);

  @override
  String toString() {
    reporter.report(StateError('nuovo'), null, context: 'flutter');
    return 'descritto';
  }
}
