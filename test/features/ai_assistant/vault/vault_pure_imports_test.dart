import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// F6 spec D20 and §16 commit 8: the vault's code is pure Dart, so the
// export runs in an isolate and in `dart run tool/vault_preview.dart`. Only
// vault_sync.dart, widgets/, vault_settings.dart (the settings' provider,
// read on the UI thread: §16 commit 17) and obsidian_app.dart (the
// launchers: §16 commit 19) may reach Flutter,
// Riverpod, url_launcher, path_provider or shared_preferences; this guard
// follows every import, export and part — of the app and of the packages —
// to tell, so no pure file can import one of them either.

const Set<String> forbiddenPackages = {
  'flutter',
  'flutter_test',
  'flutter_riverpod',
  'riverpod',
  'hooks_riverpod',
  'url_launcher',
  'path_provider',
  'shared_preferences',
};

bool isForbidden(String uri) {
  if (uri == 'dart:ui' || uri.startsWith('dart:ui_')) return true;
  if (!uri.startsWith('package:')) return false;
  final package = uri.substring('package:'.length).split('/').first;
  return forbiddenPackages.contains(package) ||
      package.startsWith('flutter_') ||
      package.startsWith('url_launcher_') ||
      package.startsWith('path_provider_') ||
      package.startsWith('shared_preferences_');
}

/// One piece of the head of a file: a comment, an annotation, `library`, or
/// a directive (its text in the group).
final RegExp _head = RegExp(
  r'\s*(?:#![^\n]*|//[^\n]*|/\*[\s\S]*?\*/|@\w+(?:\([^)]*\))?|'
  r'library\b[^;]*;|(?:import|export|part)\s+([^;]*);)',
);
final RegExp _quoted = RegExp(r'''['"]([^'"]+)['"]''');

/// The URIs [source] imports, exports or includes, conditional ones too;
/// `part of` is not one. Read down to the first declaration, where Dart wants
/// them to end: an `import` further on is text, like the files of a new
/// project in the recipes.
List<String> directivesOf(String source) {
  final out = <String>[];
  var at = 0;
  for (
    Match? m = _head.matchAsPrefix(source);
    m != null;
    m = _head.matchAsPrefix(source, at)
  ) {
    at = m.end;
    final directive = m[1];
    if (directive == null || directive.trimLeft().startsWith('of ')) continue;
    out.addAll([for (final q in _quoted.allMatches(directive)) q[1]!]);
  }
  return out;
}

/// Where each package's `package:` URIs live, from [packageConfig].
Map<String, String> packageDirs(File packageConfig) {
  final json = jsonDecode(packageConfig.readAsStringSync()) as Map;
  final base = packageConfig.absolute.parent.uri;
  final out = <String, String>{};
  for (final pkg in (json['packages'] as List).cast<Map>()) {
    final rootUri = pkg['rootUri'] as String;
    final root = base.resolve(rootUri.endsWith('/') ? rootUri : '$rootUri/');
    out[pkg['name'] as String] = root
        .resolve(pkg['packageUri'] as String? ?? '')
        .toFilePath();
  }
  return out;
}

/// The chain of URIs from [start] to the first forbidden one, or null.
List<String>? forbiddenChain(String start, Map<String, String> packages) {
  final seen = <String>{};
  List<String>? visit(String path, List<String> chain) {
    if (!seen.add(path)) return null;
    final file = File(path);
    if (!file.existsSync()) return null;
    for (final uri in directivesOf(file.readAsStringSync())) {
      if (isForbidden(uri)) return [...chain, uri];
      String? next;
      if (uri.startsWith('package:')) {
        final rest = uri.substring('package:'.length);
        final slash = rest.indexOf('/');
        final dir = packages[rest.substring(0, slash)];
        if (dir != null) next = p.join(dir, rest.substring(slash + 1));
      } else if (!uri.contains(':')) {
        next = p.normalize(p.join(p.dirname(path), uri));
      }
      if (next == null) continue;
      final found = visit(next, [...chain, uri]);
      if (found != null) return found;
    }
    return null;
  }

  return visit(start, [start]);
}

void main() {
  test('the guard finds a forbidden import files away, through a package '
      'and a conditional import', () {
    final tmp = Directory.systemTemp.createTempSync('vault_pure_test_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    void write(String rel, String text) {
      File(p.join(tmp.path, rel))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text);
    }

    write('app/a.dart', "import 'dart:io';\nimport 'b.dart' show B;\n");
    write('app/b.dart', "part of 'a.dart';\nexport 'package:altro/c.dart';\n");
    write(
      'altro/c.dart',
      "import 'd.dart'\n    if (dart.library.ui) 'package:flutter/widgets.dart';\n",
    );
    write('altro/d.dart', '// pure\n');
    write('app/pulito.dart', "import 'package:altro/d.dart';\n");
    final packages = {'altro': p.join(tmp.path, 'altro')};

    expect(forbiddenChain(p.join(tmp.path, 'app/a.dart'), packages), [
      p.join(tmp.path, 'app/a.dart'),
      'b.dart',
      'package:altro/c.dart',
      'package:flutter/widgets.dart',
    ]);
    expect(
      forbiddenChain(p.join(tmp.path, 'app/pulito.dart'), packages),
      isNull,
    );
    for (final uri in [
      'package:flutter_riverpod/flutter_riverpod.dart',
      'package:url_launcher/url_launcher.dart',
      'package:path_provider/path_provider.dart',
      'package:shared_preferences/shared_preferences.dart',
      'package:riverpod/riverpod.dart',
      'dart:ui',
    ]) {
      expect(isForbidden(uri), isTrue, reason: uri);
    }
    for (final uri in ['dart:io', 'dart:isolate', 'package:path/path.dart']) {
      expect(isForbidden(uri), isFalse, reason: uri);
    }
  });

  test('the guard reads the head of a file, not the text further on', () {
    expect(
      directivesOf('''
// A comment; with a semicolon.
/* Another
   one */
library;

import 'dart:io';
@Deprecated('old')
export 'b.dart'
    show B;

const template = """
import 'package:flutter/widgets.dart';
""";
'''),
      ['dart:io', 'b.dart'],
    );
  });

  test('no file of vault/ but vault_sync.dart, vault_settings.dart, '
      'obsidian_app.dart and widgets/ reaches Flutter, Riverpod, url_launcher, path_provider or '
      'shared_preferences, even through another file', () {
    final packages = packageDirs(File('.dart_tool/package_config.json'));
    expect(packages['brainiac_plus'], isNotNull);
    const vaultDir = 'lib/features/ai_assistant/vault';
    final files = [
      for (final e in Directory(vaultDir).listSync(recursive: true))
        if (e is File && e.path.endsWith('.dart'))
          p.relative(e.path, from: vaultDir),
    ]..sort();
    const notPure = {
      'vault_sync.dart',
      'vault_settings.dart',
      'obsidian_app.dart',
    };
    final pure = [
      for (final f in files)
        if (!notPure.contains(f) && !f.startsWith('widgets/')) f,
    ];
    expect(pure, containsAll(['vault_plan.dart', 'vault_writer.dart']));
    for (final f in pure) {
      final chain = forbiddenChain(
        File(p.join(vaultDir, f)).absolute.path,
        packages,
      );
      expect(chain, isNull, reason: '$f reaches ${chain?.join(' → ')}');
    }
  });

  test('tool/vault_preview.dart, which `dart run` runs, reaches none of '
      'them either', () {
    final packages = packageDirs(File('.dart_tool/package_config.json'));
    final chain = forbiddenChain(
      File('tool/vault_preview.dart').absolute.path,
      packages,
    );
    expect(File('tool/vault_preview.dart').existsSync(), isTrue);
    expect(chain, isNull, reason: 'it reaches ${chain?.join(' → ')}');
  });
}
