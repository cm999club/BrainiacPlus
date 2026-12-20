import 'dart:io';

import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('source_scan'));
  tearDown(() {
    // Una cartella resa illeggibile da un test va riaperta per cancellarla.
    Process.runSync('chmod', ['-R', 'u+rwx', root.path]);
    root.deleteSync(recursive: true);
  });

  void write(String relative, [String content = '']) {
    final file = File(p.join(root.path, relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  /// A small Flutter-like project: pubspec, lib/, test/, a README.
  void flutterProject() {
    write('pubspec.yaml', 'name: demo\n');
    write(
      'lib/main.dart',
      "import 'package:flutter/material.dart';\n"
          "import 'package:demo/src/a.dart';\n"
          "import 'src/b.dart';\n",
    );
    write('lib/src/a.dart', "import 'dart:io';\nimport 'gone.dart';\n");
    write('lib/src/b.dart', "export 'a.dart';\n");
    write('test/a_test.dart', "import 'package:demo/src/a.dart';\n");
    write('README.md', '# demo\n');
    write('assets/logo.png', 'png');
  }

  List<String> arcs(SourceGraph g) => [
    for (var k = 0; k < g.arcCount; k++)
      '${g.files[g.importerOf(k)]} -> ${g.files[g.importedOf(k)]}',
  ];

  group('scanSourceGraphSync', () {
    test('reads files, imports and libraries of a Dart project', () {
      flutterProject();
      final g = scanSourceGraphSync(root.path);
      expect(g.root, root.path);
      expect(g.files, [
        'README.md',
        'lib/main.dart',
        'lib/src/a.dart',
        'lib/src/b.dart',
        'test/a_test.dart',
      ]);
      expect(arcs(g), [
        'lib/main.dart -> lib/src/a.dart',
        'lib/main.dart -> lib/src/b.dart',
        'lib/src/b.dart -> lib/src/a.dart',
        'test/a_test.dart -> lib/src/a.dart',
      ]);
      expect(g.unresolvedImports, 1, reason: 'gone.dart');
      expect(g.libraries, ['dart:io', 'flutter']);
      expect(g.kindOf(g.indexOf('test/a_test.dart')!), SourceKind.test);
      expect(g.kindOf(g.indexOf('README.md')!), SourceKind.doc);
      expect(g.truncated, isFalse);
    });

    test('in a Flutter project the platform folders are «platform»', () {
      flutterProject();
      write(
        'pubspec.yaml',
        'name: demo\ndependencies:\n  flutter:\n    sdk: flutter\n',
      );
      write('linux/runner/main.cc');
      write('android/app/src/main/kotlin/MainActivity.kt');
      final g = scanSourceGraphSync(root.path);
      expect(g.flutter, isTrue);
      for (final f in [
        'linux/runner/main.cc',
        'android/app/src/main/kotlin/MainActivity.kt',
      ]) {
        expect(g.kindOf(g.indexOf(f)!), SourceKind.platform, reason: f);
      }
      expect(g.kindOf(g.indexOf('lib/main.dart')!), SourceKind.code);
    });

    test('a JavaScript build output (dist/) is skipped too', () {
      flutterProject();
      write('dist/assets/index-abc.js');
      write('web/dist/x.js');
      expect(
        scanSourceGraphSync(root.path).files.where((f) => f.contains('dist')),
        isEmpty,
      );
    });

    test('hidden folders, build outputs and dependencies are skipped', () {
      flutterProject();
      for (final dir in [
        '.dart_tool',
        '.claude/worktrees/x/lib',
        'build',
        'node_modules/pkg',
        'ios/Pods',
        'linux/flutter/ephemeral',
        'graphify-out',
        'macos/DerivedData',
        'tool/__pycache__',
      ]) {
        write('$dir/skipped.dart', "import 'package:demo/src/a.dart';\n");
      }
      write('.hidden.dart');
      final g = scanSourceGraphSync(root.path);
      expect(g.files.where((f) => f.contains('skipped')), isEmpty);
      // Un file nascosto si tiene: si saltano le cartelle che iniziano
      // con «.», non i file.
      expect(g.files, contains('.hidden.dart'));
      expect(g.arcCount, 4);
    });

    test('symbolic links are not followed', () {
      flutterProject();
      final outside = Directory.systemTemp.createTempSync('source_outside');
      addTearDown(() => outside.deleteSync(recursive: true));
      File(p.join(outside.path, 'far.dart')).writeAsStringSync('');
      Link(p.join(root.path, 'lib', 'linked_dir')).createSync(outside.path);
      Link(
        p.join(root.path, 'lib', 'linked.dart'),
      ).createSync(p.join(outside.path, 'far.dart'));
      // Un ciclo: seguirlo non finirebbe mai.
      Link(p.join(root.path, 'lib', 'loop')).createSync(root.path);

      final g = scanSourceGraphSync(root.path);
      expect(g.files.where((f) => f.contains('link')), isEmpty);
      expect(g.files.where((f) => f.contains('loop')), isEmpty);
      expect(g.files, hasLength(5));
    });

    test('a Dart file over 1 MB is listed but not read', () {
      flutterProject();
      write(
        'lib/huge.dart',
        "import 'src/a.dart';\n// ${'x' * (SourceGraph.maxDartBytes + 1)}\n",
      );
      final g = scanSourceGraphSync(root.path);
      expect(g.files, contains('lib/huge.dart'));
      expect(arcs(g).where((a) => a.startsWith('lib/huge.dart')), isEmpty);
    });

    test('a folder that cannot be read is skipped, the rest is read', () {
      flutterProject();
      write('lib/locked/secret.dart', "import '../src/a.dart';\n");
      final locked = p.join(root.path, 'lib', 'locked');
      Process.runSync('chmod', ['000', locked]);
      var readable = true;
      try {
        Directory(locked).listSync();
      } on FileSystemException {
        readable = false;
      }
      if (readable) {
        markTestSkipped('chmod 000 does not stop this user from reading');
        return;
      }
      final g = scanSourceGraphSync(root.path);
      expect(g.files.where((f) => f.contains('locked')), isEmpty);
      expect(g.files, hasLength(5));
    });

    test('past maxFiles it keeps the first ones in path order, truncated', () {
      for (var i = 0; i < 12; i++) {
        write('lib/f${i.toString().padLeft(2, '0')}.dart');
      }
      write('a.md');
      write('z/last.py');
      final g = scanSourceGraphSync(root.path, maxFiles: 10);
      expect(g.files, hasLength(10));
      expect(g.files.first, 'a.md');
      expect(g.files.last, 'lib/f08.dart');
      expect(g.truncated, isTrue);
      expect(scanSourceGraphSync(root.path, maxFiles: 14).truncated, isFalse);
    });

    test('a project in another language gives files without arcs', () {
      write('requirements.txt', 'flask\n');
      write('app/__init__.py');
      write('app/main.py', 'from app import models\n');
      write('app/models.py');
      write('tests/test_models.py', 'import app.models\n');
      final g = scanSourceGraphSync(root.path);
      expect(g.files, [
        'app/__init__.py',
        'app/main.py',
        'app/models.py',
        'tests/test_models.py',
      ]);
      expect(g.arcCount, 0);
      expect(g.libraries, isEmpty);
    });

    test('a root that is not there gives an error', () {
      expect(
        () => scanSourceGraphSync(p.join(root.path, 'nope')),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('scanning the same tree twice gives the same fingerprint', () {
      flutterProject();
      final a = scanSourceGraphSync(root.path);
      final b = scanSourceGraphSync(root.path);
      expect(b.fingerprint, a.fingerprint);
      write('lib/src/b.dart', "export 'a.dart';\nimport '../main.dart';\n");
      expect(scanSourceGraphSync(root.path).fingerprint, isNot(a.fingerprint));
    });
  });

  group('SourceGraphScanner', () {
    test('scans in an isolate, with the same result', () async {
      flutterProject();
      final g = await const SourceGraphScanner().scan(root.path);
      expect(g.fingerprint, scanSourceGraphSync(root.path).fingerprint);
      expect(g.files, hasLength(5));
    });

    test('a root that is gone says so in Italian, in the isolate and '
        'inline, with the system\'s words kept for the tooltip', () async {
      for (final scanner in const [
        SourceGraphScanner(),
        SourceGraphScanner(inIsolate: false),
      ]) {
        final error = await scanner
            .scan(p.join(root.path, 'nope'))
            .then<Object?>((_) => null, onError: (Object e) => e);
        expect(error, isA<SourceScanException>(), reason: '$scanner');
        final scan = error! as SourceScanException;
        expect(scan.osErrorCode, 2, reason: 'ENOENT');
        expect(scan.reason, 'la cartella non c\'è più');
        expect(scan.message, contains('nope'));
      }
    });

    test('a root that cannot be read says the permission is denied', () async {
      final locked = Directory(p.join(root.path, 'locked'))..createSync();
      Process.runSync('chmod', ['000', locked.path]);
      final error = await const SourceGraphScanner(
        inIsolate: false,
      ).scan(locked.path).then<Object?>((_) => null, onError: (Object e) => e);
      // Da root i permessi non contano: niente da dire, allora.
      if (error == null) {
        markTestSkipped('this user reads a folder with mode 000');
        return;
      }
      expect((error as SourceScanException).reason, 'permesso negato');
    });

    test('the reasons the user reads', () {
      String reason(int? code) =>
          SourceScanException('x', osErrorCode: code).reason;
      expect(reason(2), 'la cartella non c\'è più');
      expect(reason(13), 'permesso negato');
      expect(reason(1), 'permesso negato');
      expect(reason(20), 'non è una cartella');
      expect(reason(5), 'errore del sistema (codice 5)');
      expect(reason(null), 'errore inatteso nella lettura');
    });

    test('a cancelled scan ends with SourceScanCancelled', () async {
      flutterProject();
      final scan = const SourceGraphScanner().start(root.path);
      scan.cancel();
      await expectLater(scan.result, throwsA(isA<SourceScanCancelled>()));
      expect(scan.isCancelled, isTrue);
      // Cancellarla ancora, o dopo, non fa niente.
      scan.cancel();
    });

    /// Waits, for real, until no scan isolate is left beyond [base], and
    /// says whether it happened within [within].
    Future<bool> exited(int base, Duration within) async {
      final clock = Stopwatch()..start();
      while (SourceGraphScanner.debugLiveIsolates > base) {
        if (clock.elapsed > within) return false;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      return true;
    }

    test(
      'cancelling stops the isolate, long before its walk would end',
      () async {
        flutterProject();
        final base = SourceGraphScanner.debugLiveIsolates;
        // Una camminata che durerebbe 30 s: solo il kill la ferma prima.
        const scanner = SourceGraphScanner(debugHold: Duration(seconds: 30));
        final scan = scanner.start(root.path);
        final clock = Stopwatch()..start();
        while (SourceGraphScanner.debugLiveIsolates == base &&
            clock.elapsed < const Duration(seconds: 5)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(SourceGraphScanner.debugLiveIsolates, base + 1, reason: 'born');
        scan.cancel();
        await expectLater(scan.result, throwsA(isA<SourceScanCancelled>()));
        expect(await exited(base, const Duration(seconds: 5)), isTrue);
      },
    );

    test('cancelled while it is being born, the isolate is killed as soon '
        'as it is', () async {
      flutterProject();
      final base = SourceGraphScanner.debugLiveIsolates;
      const scanner = SourceGraphScanner(debugHold: Duration(seconds: 30));
      final scan = scanner.start(root.path)..cancel();
      await expectLater(scan.result, throwsA(isA<SourceScanCancelled>()));
      // Il tempo di nascere, e di essere fermato.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(await exited(base, const Duration(seconds: 5)), isTrue);
    });

    test('cancelling after the result changes nothing', () async {
      flutterProject();
      final scan = const SourceGraphScanner().start(root.path);
      final g = await scan.result;
      scan.cancel();
      expect(scan.isCancelled, isFalse);
      expect(g.files, hasLength(5));
    });

    test('inline, it scans on the calling isolate (for widget tests)', () {
      flutterProject();
      final scan = const SourceGraphScanner(inIsolate: false).start(root.path);
      expect(scan.result, completion(isA<SourceGraph>()));
    });
  });
}
