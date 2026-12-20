import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/dart_import_resolver.dart';
import 'package:brainiac_plus/core/graph/graphify_graph.dart';
import 'package:brainiac_plus/core/graph/graphify_graph_loader.dart';
import 'package:flutter_test/flutter_test.dart';

const _fixture = 'test/fixtures/graphify/graph-200.json';

void main() {
  group('resolveDartImport', () {
    const from = 'lib/features/c/d.dart';

    test('package:<own>/X -> lib/X', () {
      expect(
        resolveDartImport(
          'package:brainiac_plus/core/x.dart',
          from,
          'brainiac_plus',
        ),
        'lib/core/x.dart',
      );
    });

    test('another package -> null', () {
      expect(
        resolveDartImport('package:altro/x.dart', from, 'brainiac_plus'),
        isNull,
      );
    });

    test('without a package name, package: URIs stay unresolved', () {
      expect(
        resolveDartImport('package:brainiac_plus/core/x.dart', from, null),
        isNull,
      );
    });

    test('dart: -> null', () {
      expect(resolveDartImport('dart:io', from, 'brainiac_plus'), isNull);
    });

    test('../a/b.dart from lib/features/c/d.dart -> lib/features/a/b.dart', () {
      expect(
        resolveDartImport('../a/b.dart', from, 'brainiac_plus'),
        'lib/features/a/b.dart',
      );
    });

    test('./x.dart and x.dart -> the same folder', () {
      expect(
        resolveDartImport('./x.dart', from, null),
        'lib/features/c/x.dart',
      );
      expect(resolveDartImport('x.dart', from, null), 'lib/features/c/x.dart');
    });

    test('.. beyond the project root -> null', () {
      expect(resolveDartImport('../../../../x.dart', from, null), isNull);
      expect(
        resolveDartImport(
          'package:brainiac_plus/../x.dart',
          from,
          'brainiac_plus',
        ),
        isNull,
      );
    });

    test('from lib/, .. stops at the package root, as Dart resolves '
        'package:<own>/… (the analyzer and the compiler agree)', () {
      // Uri.parse('package:p/notifications/a.dart')
      //     .resolve('../../firebase_options.dart') == package:p/firebase_options.dart
      expect(
        resolveDartImport(
          '../../firebase_options.dart',
          'lib/notifications/firebase_service.dart',
          'lumenbistro',
        ),
        'lib/firebase_options.dart',
      );
      expect(
        resolveDartImport(
          '../../../features/automation/models/automation.dart',
          'lib/core/services/automation_assistant_service.dart',
          'brainiac_plus',
        ),
        'lib/features/automation/models/automation.dart',
      );
      expect(
        resolveDartImport('../../../../../x.dart', from, 'brainiac_plus'),
        'lib/x.dart',
      );
      // Il resto non cambia: dentro lib/ si risolve come prima.
      expect(
        resolveDartImport('c/../d/./e.dart', from, 'brainiac_plus'),
        'lib/features/c/d/e.dart',
      );
    });

    test('outside lib/, or without a package, .. above the project is '
        'nowhere', () {
      expect(
        resolveDartImport('../../../x.dart', 'test/a/b.dart', 'brainiac_plus'),
        isNull,
      );
      expect(resolveDartImport('../../../../../x.dart', from, null), isNull);
      // Una cartella che si chiama «lib» più in basso non è il pacchetto.
      expect(
        resolveDartImport(
          '../../../x.dart',
          'tool/lib/a.dart',
          'brainiac_plus',
        ),
        isNull,
      );
    });

    test('a relative URI needs the importing file', () {
      expect(resolveDartImport('x.dart', null, 'brainiac_plus'), isNull);
    });

    test('non-Dart and absolute URIs are not resolved', () {
      expect(resolveDartImport('fl_value.h', from, null), isNull);
      expect(resolveDartImport('/abs/x.dart', from, null), isNull);
      expect(resolveDartImport('file:///abs/x.dart', from, null), isNull);
      expect(
        resolveDartImport('package:brainiac_plus/', from, 'brainiac_plus'),
        isNull,
      );
    });
  });

  test('pubspecUsesFlutter: a Flutter app, not a plain Dart package', () {
    expect(
      pubspecUsesFlutter(
        'name: app\ndependencies:\n  flutter:\n    sdk: flutter\n',
      ),
      isTrue,
    );
    expect(
      pubspecUsesFlutter('name: app\nflutter:\n  uses-material-design: true\n'),
      isTrue,
    );
    expect(
      pubspecUsesFlutter('name: cli\ndependencies:\n  path: ^1.9.0\n'),
      isFalse,
    );
    expect(pubspecUsesFlutter('name: cli\n# sdk: flutter\n'), isFalse);
  });

  group('relativeImportCandidates', () {
    test('the rest of the URI under the folder and every ancestor, '
        'deepest first', () {
      expect(
        relativeImportCandidates('../../core/x.dart', 'lib/features/a/y.dart'),
        [
          'lib/features/a/core/x.dart',
          'lib/features/core/x.dart',
          'lib/core/x.dart',
          'core/x.dart',
        ],
      );
      expect(relativeImportCandidates('./x.dart', 'main.dart'), ['x.dart']);
    });

    test('only relative Dart URIs have candidates', () {
      const from = 'lib/a/y.dart';
      expect(relativeImportCandidates('package:p/x.dart', from), isEmpty);
      expect(relativeImportCandidates('dart:io', from), isEmpty);
      expect(relativeImportCandidates('/abs/x.dart', from), isEmpty);
      expect(relativeImportCandidates('fl_value.h', from), isEmpty);
      expect(relativeImportCandidates('../..', from), isEmpty);
    });
  });

  group('normalizePosixPath', () {
    test('collapses . and .. and repeated slashes', () {
      expect(normalizePosixPath('lib/./a//b/../c.dart'), 'lib/a/c.dart');
      expect(normalizePosixPath('./lib/../lib/x.dart'), 'lib/x.dart');
    });

    test('a relative path that climbs out -> null', () {
      expect(normalizePosixPath('../x.dart'), isNull);
      expect(normalizePosixPath('lib/../../x.dart'), isNull);
    });

    test('an absolute path stays absolute and stops at /', () {
      expect(normalizePosixPath('/p/lib/../x.dart'), '/p/x.dart');
      expect(normalizePosixPath('/../x.dart'), '/x.dart');
    });

    test('backslashes read as separators', () {
      expect(normalizePosixPath(r'lib\a\b.dart'), 'lib/a/b.dart');
    });
  });

  group('pubspecName', () {
    test('reads name: with comments and spaces', () {
      expect(
        pubspecName(
          '# il pacchetto\n'
          '\n'
          'name:   brainiac_plus   # nome del pacchetto\n'
          'description: x\n',
        ),
        'brainiac_plus',
      );
    });

    test('quoted names and CRLF', () {
      expect(pubspecName('name: "my_app"\r\nversion: 1.0.0\r\n'), 'my_app');
      expect(pubspecName("name: 'other'"), 'other');
    });

    test('an indented name: belongs to something else', () {
      expect(
        pubspecName(
          'dependencies:\n'
          '  name: nope\n'
          'name: real_one\n',
        ),
        'real_one',
      );
      expect(pubspecName('dependencies:\n  name: nope\n'), isNull);
    });

    test('the real pubspec of this repo', () {
      expect(
        pubspecName(File('pubspec.yaml').readAsStringSync()),
        'brainiac_plus',
      );
    });
  });

  group('file imports on the real fixture', () {
    final text = File(_fixture).readAsStringSync();

    test('resolves the import arcs between file nodes', () {
      final g = GraphifyGraph.parse(text, packageName: 'brainiac_plus');
      // Contati a parte, in Python, sulla stessa fixture: 203 import da
      // file .dart, 114 coppie file→file risolvibili.
      expect(g.fileImportCount, 114);
      expect(g.resolvedImportRatio, closeTo(114 / 203, 1e-9));
    });

    test('without the package name only relative imports resolve', () {
      final g = GraphifyGraph.parse(text);
      expect(g.fileImportCount, 48);
      expect(g.resolvedImportRatio, inInclusiveRange(0, 1));
    });

    test('arcs go importer -> imported, between file nodes', () {
      final g = GraphifyGraph.parse(text, packageName: 'brainiac_plus');
      final ollama = g.fileIndexOf('lib/core/services/ollama_service.dart')!;
      final controller = g.fileIndexOf(
        'lib/features/ai_assistant/controllers/ai_chat_controller.dart',
      )!;
      final pairs = {
        for (var k = 0; k < g.fileImportCount; k++)
          (g.fileImporter(k), g.fileImported(k)),
      };
      expect(pairs, contains((controller, ollama)));
      expect(pairs, isNot(contains((ollama, controller))));
      for (final (a, b) in pairs) {
        expect(g.sourceFileOf(a), isNotNull);
        expect(g.labelOf(b), g.sourceFileOf(b)!.split('/').last);
      }
      // ollama_service.dart importa solo dart: e package:dio.
      expect(pairs.where((p) => p.$1 == ollama), isEmpty);
    });

    test('fileIndexOf finds file nodes only', () {
      final g = GraphifyGraph.parse(text, packageName: 'brainiac_plus');
      final i = g.fileIndexOf('lib/core/services/ollama_service.dart')!;
      expect(g.labelOf(i), 'ollama_service.dart');
      expect(g.fileIndexOf('lib/non/esiste.dart'), isNull);
    });

    test('no Dart imports -> ratio 0, no arcs', () {
      final g = GraphifyGraph.parse('{"nodes": [{"id": "a"}]}');
      expect(g.fileImportCount, 0);
      expect(g.resolvedImportRatio, 0);
    });
  });

  group('file imports on graphs shaped like 0.9.12', () {
    // graphify 0.9.12 dà all'URI relativo un id senza i `../` iniziali:
    // `../../core/theme/colors.dart` e `../../../core/theme/colors.dart`
    // diventano un nodo solo, con l'etichetta del primo file che l'ha
    // creato. Letta alla lettera da un file di un'altra profondità, punta
    // fuori strada: sul grafo vero si perdevano 215 import su 2.043.
    test('a merged relative URI resolves for importers at every depth', () {
      final g = GraphifyGraph.parse(
        jsonEncode(
          _graph(
            files: [
              'lib/core/theme/colors.dart',
              'lib/features/a/x.dart',
              'lib/features/b/w/y.dart',
            ],
            uris: {'core_theme_colors_dart': '../../core/theme/colors.dart'},
            imports: [
              ('lib/features/a/x.dart', 'core_theme_colors_dart'),
              ('lib/features/b/w/y.dart', 'core_theme_colors_dart'),
            ],
          ),
        ),
      );
      expect(_arcs(g), {
        ('lib/features/a/x.dart', 'lib/core/theme/colors.dart'),
        ('lib/features/b/w/y.dart', 'lib/core/theme/colors.dart'),
      });
      expect(g.resolvedImportRatio, 1.0);
    });

    test('two files that fit the merged URI: unresolved, never guessed', () {
      final g = GraphifyGraph.parse(
        jsonEncode(
          _graph(
            files: [
              'lib/features/a/models/m.dart',
              'lib/models/m.dart',
              'lib/features/a/z.dart',
            ],
            uris: {'models_m_dart': 'models/m.dart'},
            imports: [('lib/features/a/z.dart', 'models_m_dart')],
          ),
        ),
      );
      expect(g.fileImportCount, 0);
      expect(g.resolvedImportRatio, 0.0);
    });

    test('the importing file is never its own candidate', () {
      final g = GraphifyGraph.parse(
        jsonEncode(
          _graph(
            files: ['lib/a/widgets/foo.dart', 'lib/widgets/foo.dart'],
            uris: {'widgets_foo_dart': '../../widgets/foo.dart'},
            imports: [('lib/a/widgets/foo.dart', 'widgets_foo_dart')],
          ),
        ),
      );
      expect(_arcs(g), {('lib/a/widgets/foo.dart', 'lib/widgets/foo.dart')});
    });

    // Il grafo non è diretto: se il file compare come «target» l'URI è
    // l'altro estremo, e l'arco va comunque importatore → importato.
    test('an import listed URI-first still goes importer -> imported', () {
      final g = GraphifyGraph.parse(
        jsonEncode(
          _graph(
            files: ['lib/a.dart', 'lib/b/c.dart'],
            uris: {'b_c_dart': 'b/c.dart'},
            imports: [('lib/a.dart', 'b_c_dart')],
            uriFirst: true,
          ),
        ),
      );
      expect(_arcs(g), {('lib/a.dart', 'lib/b/c.dart')});
    });
  });

  group('GraphifyGraphLoader reads the package name', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('graphify_imports');
      Directory('${dir.path}/graphify-out').createSync();
      File(
        '${dir.path}/graphify-out/graph.json',
      ).writeAsStringSync(File(_fixture).readAsStringSync());
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('from pubspec.yaml', () async {
      File(
        '${dir.path}/pubspec.yaml',
      ).writeAsStringSync('name: brainiac_plus\n');
      final g = (await const GraphifyGraphLoader().load(dir.path))!;
      expect(g.fileImportCount, 114);
    });

    test('no pubspec: relative imports only', () async {
      final g = (await const GraphifyGraphLoader().load(dir.path))!;
      expect(g.fileImportCount, 48);
    });
  });
}

/// Un grafo minimo nella forma della 0.9.12: un nodo per file (etichetta =
/// nome del file), un nodo per URI importato (senza `source_file`) e un
/// arco `imports` per import, estratto dal file che importa.
Map<String, Object?> _graph({
  required List<String> files,
  required Map<String, String> uris,
  required List<(String, String)> imports,
  bool uriFirst = false,
}) => {
  'directed': false,
  'nodes': [
    for (final f in files)
      {'id': f, 'label': f.split('/').last, 'source_file': f},
    for (final MapEntry(:key, :value) in uris.entries)
      {'id': key, 'label': value, 'source_file': null},
  ],
  'links': [
    for (final (from, uri) in imports)
      {
        'relation': 'imports',
        'confidence': 'EXTRACTED',
        'source_file': from,
        'source': uriFirst ? uri : from,
        'target': uriFirst ? from : uri,
      },
  ],
};

/// The resolved arcs as (importer, imported) paths.
Set<(String, String)> _arcs(GraphifyGraph g) => {
  for (var k = 0; k < g.fileImportCount; k++)
    (g.sourceFileOf(g.fileImporter(k))!, g.sourceFileOf(g.fileImported(k))!),
};
