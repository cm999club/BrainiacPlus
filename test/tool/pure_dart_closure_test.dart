import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/graph/source_graph.dart';
import 'package:brainiac_plus/core/graph/source_graph_scanner.dart';
import 'package:flutter_test/flutter_test.dart';

// F7 spec, commit 1 (D13, F7-TEST-06): the files the MCP server and the
// tools of `tool/` run with `dart` — no Flutter engine — must reach no
// Flutter through any chain of imports. A comment saying «Dart puro di
// proposito» is not enough: `run_touches.dart` said it and reached Flutter
// through `graph_recorder.dart`, for three path functions.
//
// The deny set is derived, never written by hand: `dart:ui`, and every
// package of `.dart_tool/package_config.json` whose pubspec depends on the
// Flutter SDK (`sdk: flutter` under `dependencies:`, read as text: `yaml`
// is no direct dependency) or on a package that does.

/// The files that must stay pure Dart, project-relative.
const _pureRoots = [
  'tool/brainiac_mcp_server.dart',
  'lib/features/ai_assistant/mcp/brainiac_mcp_factory.dart',
  'lib/core/gateway/gateway_mcp_backend.dart',
  'lib/core/gateway/gateway_core_router.dart',
  'lib/features/ai_assistant/knowledge/run_touches.dart',
  'lib/features/dashboard/services/project_run_overlay.dart',
  'lib/features/ai_assistant/services/code_map_text.dart',
  'lib/features/ai_assistant/services/code_map_tool.dart',
  'lib/features/ai_assistant/services/code_graph_access.dart',
  'lib/core/graph/dart_outline.dart',
  'lib/features/ai_assistant/services/type_api_notes.dart',
  'tool/model_catalog_check.dart',
  'lib/core/model_catalog/fit.dart',
  'lib/core/model_catalog/recipe_state.dart',
  'lib/core/model_catalog/image_route.dart',
];

/// The `dependencies:` block of [pubspec]: the names it lists, and whether
/// one of them is the Flutter SDK. Text only: top-level keys start at
/// column 0, the block's entries are its least indented lines.
({Set<String> names, bool flutterSdk}) _dependenciesOf(String pubspec) {
  final names = <String>{};
  var flutterSdk = false;
  var inside = false;
  int? indent;
  for (final raw in const LineSplitter().convert(pubspec)) {
    final line = raw.replaceFirst(RegExp(r'\s+#.*$'), '');
    final trimmed = line.trimLeft();
    if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
    if (!line.startsWith(' ') && !line.startsWith('\t')) {
      inside = RegExp(r'^dependencies\s*:').hasMatch(line);
      indent = null;
      continue;
    }
    if (!inside) continue;
    final depth = line.length - trimmed.length;
    indent ??= depth;
    if (RegExp(r'''sdk\s*:\s*['"]?flutter['"]?''').hasMatch(trimmed)) {
      flutterSdk = true;
    }
    if (depth == indent) {
      final name = RegExp(r'^([A-Za-z_][A-Za-z0-9_]*)\s*:').firstMatch(trimmed);
      if (name != null) names.add(name.group(1)!);
    }
  }
  return (names: names, flutterSdk: flutterSdk);
}

/// `dart:ui` and the packages under [packageRoot]'s package config that
/// need Flutter, directly or through another package; never the root
/// package itself, whose files the walk follows one by one.
Set<String> flutterBoundLibraries(String packageRoot) {
  final configFile = File('$packageRoot/.dart_tool/package_config.json');
  final config =
      jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
  final configUri = configFile.absolute.uri;
  final deps = <String, Set<String>>{};
  final denied = <String>{};
  String? self;
  for (final entry in config['packages'] as List) {
    final package = entry as Map<String, dynamic>;
    final name = package['name'] as String;
    var rootUri = package['rootUri'] as String;
    if (!rootUri.endsWith('/')) rootUri = '$rootUri/';
    final root = configUri.resolve(rootUri);
    final pubspec = File.fromUri(root.resolve('pubspec.yaml'));
    if (root.toFilePath() == Directory(packageRoot).absolute.uri.toFilePath()) {
      self = name;
    }
    if (!pubspec.existsSync()) continue;
    final read = _dependenciesOf(pubspec.readAsStringSync());
    deps[name] = read.names;
    if (read.flutterSdk) denied.add(name);
  }
  // Un pacchetto che dipende da uno che vuole Flutter lo vuole anche lui.
  var grew = true;
  while (grew) {
    grew = false;
    for (final MapEntry(key: name, value: uses) in deps.entries) {
      if (!denied.contains(name) && uses.any(denied.contains)) {
        grew = denied.add(name);
      }
    }
  }
  if (self != null) denied.remove(self);
  return {'dart:ui', ...denied};
}

/// The chains of imports from [root] (an index into [source]'s files) to a
/// file that imports one of [denied], one per offending file, as
/// `a → b → c (flutter)`. Empty when the closure is pure.
List<String> flutterLeaks(SourceGraph source, int root, Set<String> denied) {
  final out = <int, List<int>>{};
  for (var a = 0; a < source.arcCount; a++) {
    (out[source.importerOf(a)] ??= []).add(source.importedOf(a));
  }
  final parent = <int, int?>{root: null};
  final queue = Queue<int>()..add(root);
  final leaks = <String>[];
  while (queue.isNotEmpty) {
    final file = queue.removeFirst();
    final bad = [
      for (final l in source.librariesOf(file))
        if (denied.contains(source.libraries[l])) source.libraries[l],
    ];
    if (bad.isNotEmpty) {
      final chain = <String>[];
      for (int? f = file; f != null; f = parent[f]) {
        chain.add(source.files[f]);
      }
      leaks.add('${chain.reversed.join(' → ')} (${bad.join(', ')})');
    }
    for (final next in out[file] ?? const <int>[]) {
      if (parent.containsKey(next)) continue;
      parent[next] = file;
      queue.add(next);
    }
  }
  return leaks;
}

void main() {
  final here = Directory.current.path;
  final source = scanSourceGraphSync(here);
  final denied = flutterBoundLibraries(here);

  int indexOf(String path) {
    final i = source.indexOf(path);
    if (i == null) fail('$path is not in the scan of $here');
    return i;
  }

  test('the deny set is derived: Flutter and its plugins in, pure out', () {
    expect(
      denied,
      containsAll([
        'dart:ui',
        'flutter',
        'flutter_test',
        'flutter_riverpod',
        'path_provider',
      ]),
    );
    for (final pure in ['path', 'dart_mcp', 'riverpod', 'brainiac_plus']) {
      expect(denied, isNot(contains(pure)), reason: pure);
    }
  });

  test('the walk sees Flutter where it is', () {
    expect(flutterLeaks(source, indexOf('lib/main.dart'), denied), isNotEmpty);
  });

  test('the pubspec reader keeps to the dependencies block', () {
    final read = _dependenciesOf('''
name: x
dependencies:
  # a comment
  path: ^1.9.0
  foo:
    path: ../foo
dev_dependencies:
  flutter_test:
    sdk: flutter
''');
    expect(read.names, {'path', 'foo'});
    expect(read.flutterSdk, isFalse);
    final sdk = _dependenciesOf(
      'dependencies:\n  flutter:\n    sdk: flutter\n',
    );
    expect(sdk.names, {'flutter'});
    expect(sdk.flutterSdk, isTrue);
  });

  for (final root in _pureRoots) {
    test('$root reaches no Flutter', () {
      final leaks = flutterLeaks(source, indexOf(root), denied);
      expect(leaks, isEmpty, reason: leaks.take(5).join('\n'));
    });
  }
}
