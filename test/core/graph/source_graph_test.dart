import 'dart:typed_data';

import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:flutter_test/flutter_test.dart';

/// The directives of [source] as `directive uri` strings.
List<String> _directives(String source) => [
  for (final d in parseDartDirectives(source)) '${d.directive} ${d.uri}',
];

/// A [SourceGraph] over in-memory files: [dart] maps a path to its text,
/// [others] are files that are not read.
SourceGraph _graph(
  Map<String, String> dart, {
  List<String> others = const [],
  String? packageName = 'demo',
  bool truncated = false,
}) => SourceGraph.build(
  root: '/demo',
  files: [...dart.keys, ...others],
  packageName: packageName,
  readDart: (path) => dart[path],
  truncated: truncated,
);

/// The arcs of [g] as `importer -> imported` paths.
List<String> _arcs(SourceGraph g) => [
  for (var k = 0; k < g.arcCount; k++)
    '${g.files[g.importerOf(k)]} -> ${g.files[g.importedOf(k)]}',
];

/// The libraries [g]'s file at [path] imports.
List<String> _libsOf(SourceGraph g, String path) => [
  for (final l in g.librariesOf(g.indexOf(path)!)) g.libraries[l],
];

void main() {
  group('parseDartDirectives', () {
    test('reads import, export and part, in order', () {
      expect(
        _directives('''
library demo;

import 'dart:io';
import "package:flutter/material.dart" show Widget;
export 'src/a.dart' hide B;
import '../b.dart' as b;
import 'c.dart' deferred as c;
part 'demo.g.dart';

void main() {}
'''),
        [
          'import dart:io',
          'import package:flutter/material.dart',
          'export src/a.dart',
          'import ../b.dart',
          'import c.dart',
          'part demo.g.dart',
        ],
      );
    });

    test('part of is not a directive to follow', () {
      expect(_directives("part of 'demo.dart';\n\nclass A {}\n"), isEmpty);
      expect(_directives('part of demo;\n'), isEmpty);
    });

    test('a conditional import gives its first URI', () {
      expect(
        _directives('''
import 'stub.dart'
    if (dart.library.io) 'io.dart'
    if (dart.library.js_interop) 'web.dart';
import 'after.dart';
'''),
        ['import stub.dart', 'import after.dart'],
      );
    });

    test('comments are not directives, and do not stop the reading', () {
      expect(
        _directives('''
// import 'line_comment.dart';
/// import 'doc_comment.dart';
/*
import 'block_comment.dart';
/* nested: import 'nested.dart'; */
import 'still_in_block.dart';
*/
import /* inline */ 'real.dart'; // import 'trailing.dart';
'''),
        ['import real.dart'],
      );
    });

    test('a multi-line string is not a directive', () {
      expect(
        _directives("""
import 'a.dart';

const template = '''
import 'in_string.dart';
''';
"""),
        ['import a.dart'],
      );
      // Anche dopo una dichiarazione con una stringa su più righe che
      // contiene direttive: dopo la prima dichiarazione non ce ne sono più.
      expect(
        _directives('''
import 'a.dart';
void f() {
  print("""
export 'not_this.dart';
""");
}
import 'not_valid_here.dart';
'''),
        ['import a.dart'],
      );
    });

    test('annotations, a script tag and a BOM before the directives', () {
      expect(
        _directives(
          '﻿#!/usr/bin/env dart\n'
          "@TestOn('vm')\n"
          '@Tags(["slow", "io"])\n'
          'library;\n'
          "import 'package:test/test.dart';\n",
        ),
        ['import package:test/test.dart'],
      );
    });

    test('double quotes, raw strings and adjacent strings', () {
      expect(
        _directives(
          'import "a.dart";\n'
          "import r'b.dart';\n"
          "import 'c' '.dart';\n",
        ),
        ['import a.dart', 'import b.dart', 'import c.dart'],
      );
    });

    test('a name that starts like a directive is a declaration', () {
      expect(_directives("importantThing() {}\nimport 'x.dart';\n"), isEmpty);
    });

    test('a single-quoted string ends at its line: a broken one stops the '
        'reading', () {
      expect(_directives("import 'a\nb.dart';\nimport 'c.dart';\n"), isEmpty);
    });

    test('a file cut in the middle of a directive keeps what came before', () {
      expect(_directives("import 'a.dart';\nimport 'b.da"), ['import a.dart']);
      expect(_directives("import 'a.dart';\nimport"), ['import a.dart']);
      expect(_directives(''), isEmpty);
    });
  });

  group('classifySourcePath', () {
    test('tests by folder', () {
      for (final path in [
        'test/a_helper.dart',
        'tests/conftest.py',
        'integration_test/app.dart',
        'src/__tests__/button.js',
        'packages/core/test/util.dart',
        'Tests/AppTests/AppTests.swift',
        'src/test/java/AppSpec.java',
      ]) {
        expect(classifySourcePath(path), SourceKind.test, reason: path);
      }
    });

    test('tests by name', () {
      for (final path in [
        'lib/a_test.dart',
        'pkg/server_test.go',
        'src/button.test.tsx',
        'src/api.spec.ts',
        'app/test_models.py',
        'scripts/test_deploy.sh',
      ]) {
        expect(classifySourcePath(path), SourceKind.test, reason: path);
      }
    });

    test('documents are the .md files, wherever they are', () {
      expect(classifySourcePath('README.md'), SourceKind.doc);
      expect(classifySourcePath('docs/guide.MD'), SourceKind.doc);
      expect(classifySourcePath('test/README.md'), SourceKind.doc);
    });

    test('everything else is code', () {
      for (final path in [
        'lib/main.dart',
        'lib/testing_utils.dart',
        'src/contest.py',
        'main.go',
        'lib/attestation/a.dart',
        // test_ è la convenzione di pytest: in Dart un test è *_test.dart,
        // e lib/…/test_agent.dart è codice (un agente che propone test).
        'lib/services/test_agent.dart',
      ]) {
        expect(classifySourcePath(path), SourceKind.code, reason: path);
      }
    });
  });

  group('the platform folders of a Flutter project', () {
    test('android/, ios/, linux/, macos/, windows/, web/ and the generated '
        'plugin registrants are «platform», tests in them too', () {
      for (final path in [
        'android/app/src/main/kotlin/com/x/MainActivity.kt',
        'android/app/build.gradle.kts',
        'android/app/src/test/java/MainActivityTest.kt',
        'ios/Runner/AppDelegate.swift',
        'ios/RunnerTests/RunnerTests.swift',
        'ios/Flutter/flutter_export_environment.sh',
        'linux/runner/main.cc',
        'linux/flutter/generated_plugin_registrant.cc',
        'macos/Flutter/GeneratedPluginRegistrant.swift',
        'windows/runner/flutter_window.h',
        'web/sw.js',
        'lib/generated_plugin_registrant.dart',
      ]) {
        expect(
          classifySourcePath(path, flutter: true),
          SourceKind.platform,
          reason: path,
        );
      }
    });

    test('the app\'s own code, tests and documents keep their kind', () {
      expect(
        classifySourcePath('lib/main.dart', flutter: true),
        SourceKind.code,
      );
      expect(
        classifySourcePath('packages/linux/a.dart', flutter: true),
        SourceKind.code,
        reason: 'only at the top of the project',
      );
      expect(
        classifySourcePath('test/widget_test.dart', flutter: true),
        SourceKind.test,
      );
      expect(
        classifySourcePath('ios/Runner/README.md', flutter: true),
        SourceKind.doc,
      );
    });

    test('outside a Flutter project they are code', () {
      expect(classifySourcePath('linux/runner/main.cc'), SourceKind.code);
      expect(classifySourcePath('web/main.dart'), SourceKind.code);
    });

    test('a Flutter graph says so, and keeps it through JSON and in its '
        'fingerprint', () {
      SourceGraph of({required bool flutter}) => SourceGraph.build(
        root: '/demo',
        files: const ['lib/main.dart', 'linux/runner/main.cc'],
        packageName: 'demo',
        readDart: (_) => '',
        flutter: flutter,
      );
      final app = of(flutter: true);
      expect(app.flutter, isTrue);
      expect(
        app.kindOf(app.indexOf('linux/runner/main.cc')!),
        SourceKind.platform,
      );
      final back = SourceGraph.fromJson(app.toJson());
      expect(back.flutter, isTrue);
      expect(back.kindOf(1), SourceKind.platform);
      expect(back.fingerprint, app.fingerprint);
      final plain = of(flutter: false);
      expect(plain.kindOf(1), SourceKind.code);
      expect(plain.fingerprint, isNot(app.fingerprint));
    });
  });

  test('isSourceFileName keeps the toolchains\' code and the .md', () {
    for (final name in [
      'a.dart',
      'b.py',
      'c.go',
      'd.rs',
      'E.java',
      'f.kt',
      'build.gradle.kts',
      'g.js',
      'h.ts',
      'i.tsx',
      'j.jsx',
      'k.c',
      'l.cc',
      'm.cpp',
      'n.h',
      'o.hpp',
      'p.asm',
      'q.s',
      'r.sh',
      's.swift',
      't.m',
      'README.md',
    ]) {
      expect(isSourceFileName(name), isTrue, reason: name);
    }
    for (final name in [
      'pubspec.yaml',
      'logo.png',
      'data.json',
      'Makefile',
      'notes.txt',
      'a.dart.bak',
    ]) {
      expect(isSourceFileName(name), isFalse, reason: name);
    }
  });

  group('SourceGraph.build', () {
    test('package: and relative imports become arcs to the files', () {
      final g = _graph({
        'lib/main.dart':
            "import 'package:demo/src/a.dart';\nimport 'src/b.dart';\n",
        'lib/src/a.dart': "import 'b.dart';\nexport '../util/u.dart';\n",
        'lib/src/b.dart': '',
        'lib/util/u.dart': '',
        'test/a_test.dart': "import 'package:demo/src/a.dart';\n",
      });
      expect(_arcs(g), [
        'lib/main.dart -> lib/src/a.dart',
        'lib/main.dart -> lib/src/b.dart',
        'lib/src/a.dart -> lib/src/b.dart',
        'lib/src/a.dart -> lib/util/u.dart',
        'test/a_test.dart -> lib/src/a.dart',
      ]);
      expect(g.unresolvedImports, 0);
    });

    test('a relative import from lib/ that climbs above it lands in lib/, '
        'as Dart imports it (lumenbistro, bp, verdeurbano)', () {
      final g = _graph({
        'lib/firebase_options.dart': '',
        'lib/notifications/firebase_service.dart':
            "import '../../firebase_options.dart';\n",
      });
      expect(_arcs(g), [
        'lib/notifications/firebase_service.dart -> lib/firebase_options.dart',
      ]);
      expect(g.unresolvedImports, 0);
    });

    test('part directives are arcs too', () {
      final g = _graph({
        'lib/model.dart': "part 'model.g.dart';\n",
        'lib/model.g.dart': "part of 'model.dart';\n",
      });
      expect(_arcs(g), ['lib/model.dart -> lib/model.g.dart']);
    });

    test('an internal URI without its file is counted, never guessed', () {
      final g = _graph({
        'lib/main.dart':
            "import 'package:demo/gone.dart';\n"
            "import 'missing.dart';\n"
            "import '../../outside.dart';\n"
            "import 'package:demo/a.dart';\n",
        'lib/a.dart': '',
      });
      expect(_arcs(g), ['lib/main.dart -> lib/a.dart']);
      expect(g.unresolvedImports, 3);
    });

    test('file: and http: URIs are neither files of the project nor '
        'imports to count as unresolved', () {
      final g = _graph({
        'lib/main.dart':
            "import 'file:///abs/x.dart';\nimport 'http://host/y.dart';\n",
      });
      expect(_arcs(g), isEmpty);
      expect(g.libraries, isEmpty);
      expect(g.unresolvedImports, 0);
    });

    test('dart: and other packages are libraries, by name', () {
      final g = _graph({
        'lib/main.dart':
            "import 'dart:io';\n"
            "import 'dart:async';\n"
            "import 'package:flutter/material.dart';\n"
            "import 'package:flutter/widgets.dart';\n"
            "import 'package:flutter_riverpod/flutter_riverpod.dart';\n",
        'lib/b.dart': "import 'dart:io';\n",
        'lib/c.dart': '',
      });
      expect(g.libraries, [
        'dart:async',
        'dart:io',
        'flutter',
        'flutter_riverpod',
      ]);
      expect(_libsOf(g, 'lib/main.dart'), [
        'dart:async',
        'dart:io',
        'flutter',
        'flutter_riverpod',
      ]);
      expect(_libsOf(g, 'lib/b.dart'), ['dart:io']);
      expect(_libsOf(g, 'lib/c.dart'), isEmpty);
      expect(g.arcCount, 0);
      expect(g.unresolvedImports, 0);
    });

    test('without a package name, package: URIs are libraries', () {
      final g = _graph({
        'lib/main.dart': "import 'package:demo/a.dart';\n",
        'lib/a.dart': '',
      }, packageName: null);
      expect(g.arcCount, 0);
      expect(g.libraries, ['demo']);
    });

    test('files, kinds and folders, sorted and without duplicates', () {
      final g = _graph(
        {'lib/b.dart': '', 'lib/a.dart': ''},
        others: ['README.md', 'test/x_test.py', 'lib/a.dart', 'main.go'],
      );
      expect(g.files, [
        'README.md',
        'lib/a.dart',
        'lib/b.dart',
        'main.go',
        'test/x_test.py',
      ]);
      expect(
        [for (var i = 0; i < g.fileCount; i++) g.kindOf(i)],
        [
          SourceKind.doc,
          SourceKind.code,
          SourceKind.code,
          SourceKind.code,
          SourceKind.test,
        ],
      );
      expect(g.folders, ['.', 'lib', 'test']);
      expect(
        [for (var i = 0; i < g.fileCount; i++) g.folders[g.folderOf(i)]],
        ['.', 'lib', 'lib', '.', 'test'],
      );
      expect(g.indexOf('lib/b.dart'), 2);
      expect(g.indexOf('lib/nope.dart'), isNull);
    });

    test('arcs are sorted and without duplicates or self-loops', () {
      final g = _graph({
        'lib/z.dart':
            "import 'a.dart';\nexport 'a.dart';\nimport 'z.dart';\n"
            "import 'package:demo/a.dart';\n",
        'lib/a.dart': "import 'z.dart';\n",
      });
      expect(_arcs(g), [
        'lib/a.dart -> lib/z.dart',
        'lib/z.dart -> lib/a.dart',
      ]);
      expect(g.arcs, Int32List.fromList([0, 1, 1, 0]));
    });

    test('a project in another language has files and no arcs', () {
      final g = _graph(
        const {},
        others: ['app/main.py', 'app/models.py', 'tests/test_models.py'],
      );
      expect(g.fileCount, 3);
      expect(g.arcCount, 0);
      expect(g.libraries, isEmpty);
    });

    test('imports are read only where there is Dart: no arcs means none '
        'there, or none read', () {
      expect(
        _graph({'lib/main.dart': "import 'dart:io';"}).readsImports,
        isTrue,
      );
      expect(
        _graph(const {}, others: ['app/main.py', 'README.md']).readsImports,
        isFalse,
      );
    });

    test('a file that cannot be read gives no arcs and no error', () {
      final g = SourceGraph.build(
        root: '/demo',
        files: ['lib/a.dart', 'lib/b.dart'],
        packageName: 'demo',
        readDart: (path) => path == 'lib/b.dart' ? "import 'a.dart';" : null,
      );
      expect(_arcs(g), ['lib/b.dart -> lib/a.dart']);
    });

    test('the same input gives the same fingerprint; other arcs, another', () {
      final files = {
        'lib/main.dart': "import 'a.dart';\nimport 'dart:io';\n",
        'lib/a.dart': '',
      };
      final a = _graph(files);
      final b = _graph(Map.of(files));
      expect(a.fingerprint, b.fingerprint);
      expect(a.fingerprint, matches(RegExp(r'^[0-9a-f]{16}$')));

      final otherArc = _graph({...files, 'lib/a.dart': "import 'main.dart';"});
      final otherLib = _graph({...files, 'lib/a.dart': "import 'dart:async';"});
      final otherFile = _graph(files, others: ['README.md']);
      final cut = _graph(files, truncated: true);
      // Solo un import rotto in più: la mappa deve sapere che è cambiato.
      final broken = _graph({...files, 'lib/a.dart': "import 'gone.dart';"});
      expect(broken.unresolvedImports, 1);
      expect(broken.arcs, a.arcs);
      final fingerprints = {
        a.fingerprint,
        otherArc.fingerprint,
        otherLib.fingerprint,
        otherFile.fingerprint,
        cut.fingerprint,
        broken.fingerprint,
      };
      expect(fingerprints, hasLength(6));
    });

    test('toJson and fromJson round-trip', () {
      final g = _graph(
        {
          'lib/main.dart':
              "import 'a.dart';\nimport 'dart:io';\nimport 'missing.dart';\n",
          'lib/a.dart': "import 'package:path/path.dart';\n",
        },
        others: ['README.md', 'test/a_test.dart'],
        truncated: true,
      );
      final back = SourceGraph.fromJson(g.toJson());
      expect(back.root, g.root);
      expect(back.files, g.files);
      expect(back.folders, g.folders);
      expect(back.arcs, g.arcs);
      expect(back.libraries, g.libraries);
      for (var i = 0; i < g.fileCount; i++) {
        expect(back.kindOf(i), g.kindOf(i));
        expect(back.folderOf(i), g.folderOf(i));
        expect(back.librariesOf(i), g.librariesOf(i));
      }
      expect(back.truncated, isTrue);
      expect(back.unresolvedImports, 1);
      expect(back.fingerprint, g.fingerprint);
    });

    test('fromJson refuses what is not a source graph', () {
      expect(() => SourceGraph.fromJson({'v': 2}), throwsFormatException);
      expect(
        () => SourceGraph.fromJson({
          'v': 1,
          'root': '/x',
          'files': ['a.dart', 'b.dart'],
          'arcs': [0, 1, 0],
          'libraries': <String>[],
          'libraryImports': <int>[],
        }),
        throwsFormatException,
        reason: 'an arc without its other end',
      );
      expect(
        () => SourceGraph.fromJson({
          'v': 1,
          'root': '/x',
          'files': ['a.dart'],
          'arcs': [0, 3],
          'libraries': <String>[],
          'libraryImports': <int>[],
        }),
        throwsFormatException,
      );
    });
  });
}
