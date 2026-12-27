/// The pictures the pages of a project ask for, and whether they are there:
/// the check that was missing when a site was called finished with four
/// addresses that answered with an error.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// A picture named in a source file.
class ImageRef {
  const ImageRef({required this.file, required this.line, required this.ref});

  /// The page, relative to the project, with `/`.
  final String file;
  final int line;

  /// As written: a web address or a path.
  final String ref;

  bool get remote => ref.startsWith('http://') || ref.startsWith('https://');

  @override
  String toString() => '$ref ($file:$line)';
}

const _pageExtensions = {
  '.html', '.htm', '.css', '.scss', '.less', //
  '.js', '.jsx', '.ts', '.tsx', '.mjs', '.vue', '.svelte', '.astro',
};

const _skipped = {
  'node_modules', 'dist', 'build', 'out', 'target', 'coverage', //
  'test', 'tests', '__tests__', 'vendor',
};

const _maxFiles = 1500;
const _maxFileBytes = 512 * 1024;

bool isPageFile(String path) =>
    _pageExtensions.contains(p.extension(path).toLowerCase());

/// The source files of the pages under [root], links not followed.
List<String> pageFiles(String root) {
  final out = <String>[];
  void walk(Directory dir) {
    final List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException {
      return;
    }
    for (final e in entries) {
      if (out.length >= _maxFiles) return;
      final name = p.basename(e.path);
      if (e is Directory) {
        if (!name.startsWith('.') && !_skipped.contains(name)) walk(e);
      } else if (e is File && isPageFile(name)) {
        out.add(e.path);
      }
    }
  }

  walk(Directory(root));
  return out;
}

/// The pictures named in [files] (absolute paths inside [root]), each
/// address once. A file gone or too long is skipped.
List<ImageRef> imageRefs(String root, Iterable<String> files) {
  final seen = <String>{};
  final out = <ImageRef>[];
  for (final path in files) {
    final String text;
    try {
      final file = File(path);
      if (!file.existsSync() || file.lengthSync() > _maxFileBytes) continue;
      text = file.readAsStringSync();
    } on FileSystemException {
      continue;
    }
    final rel = p.split(p.relative(path, from: root)).join('/');
    for (final (ref, offset) in imageRefsIn(text)) {
      // The same relative path from two folders is two pictures.
      final remote = ref.startsWith('http');
      if (!seen.add(remote ? ref : '${p.dirname(path)}|$ref')) continue;
      out.add(
        ImageRef(
          file: rel,
          line: '\n'.allMatches(text.substring(0, offset)).length + 1,
          ref: ref,
        ),
      );
    }
  }
  return out;
}

final _tag = RegExp(
  '<(?:img|source|Image)\\b[^>]{0,2000}?\\ssrc(?:[sS]et)?\\s*=\\s*\\{?\\s*'
  '["\'`]([^"\'`]+)["\'`]',
);
final _cssUrl = RegExp('url\\(\\s*["\']?([^"\')]+)["\']?\\s*\\)');
final _quoted = RegExp(
  '["\'`]((?:https?://|/|\\.{1,2}/|@/)[^"\'`\\s<>]+)["\'`]',
);

final _pictureFile = RegExp(
  r'\.(?:jpe?g|png|webp|gif|avif|svg)$',
  caseSensitive: false,
);
final _otherFile = RegExp(
  r'\.(?:woff2?|ttf|otf|eot|css|js|mp4|webm|m3u8)$',
  caseSensitive: false,
);

/// Services that make up or serve pictures at addresses with no extension.
final _pictureHost = RegExp(
  r'(?:^|\.)(?:loremflickr\.com|picsum\.photos|placehold\.co|placekitten\.com|'
  r'dummyimage\.com|placeimg\.com|via\.placeholder\.com|'
  r'source\.unsplash\.com|images\.unsplash\.com|images\.pexels\.com|'
  r'staticflickr\.com)$',
);

/// The pictures named in [text], with where each begins.
List<(String, int)> imageRefsIn(String text) {
  final out = <(String, int)>[];
  void take(RegExp shape, {required bool surely}) {
    for (final m in shape.allMatches(text)) {
      final raw = m.group(1)!.trim();
      // A srcset lists several: the first is enough to know.
      final ref = raw.split(RegExp(r',?\s+')).first;
      if (_isPicture(ref, surely: surely)) out.add((ref, m.start));
    }
  }

  take(_tag, surely: true);
  take(_cssUrl, surely: true);
  take(_quoted, surely: false);
  return out;
}

bool _isPicture(String ref, {required bool surely}) {
  // Built while the page runs: nothing to check here.
  if (ref.isEmpty || RegExp(r'[{}$*]|<%').hasMatch(ref)) return false;
  if (ref.startsWith('data:') || ref.startsWith('#')) return false;
  if (ref.startsWith('blob:') || ref.startsWith('//')) return false;
  final uri = Uri.tryParse(ref);
  if (uri == null) return false;
  if (_pictureFile.hasMatch(uri.path)) return true;
  if (!uri.hasScheme) return false;
  if (uri.host.isEmpty) return false;
  if (_pictureHost.hasMatch(uri.host)) return true;
  return surely &&
      !_otherFile.hasMatch(uri.path) &&
      !uri.host.startsWith('fonts.');
}

/// Whether the file a local [ref] names is in the project: next to the page,
/// under `src/` for `@/`, or, for `/name.jpg`, in the `public/` or `static/`
/// folder or the root of the site the page belongs to.
bool localImageExists(String root, ImageRef ref) {
  final clean = Uri.tryParse(ref.ref)?.path ?? ref.ref;
  String path;
  try {
    path = Uri.decodeComponent(clean);
  } on ArgumentError {
    path = clean;
  }
  final page = p.joinAll([root, ...ref.file.split('/')]);
  bool there(List<String> parts) =>
      File(p.normalize(p.joinAll(parts))).existsSync();

  if (path.startsWith('@/')) {
    path = path.substring(2);
    for (final dir in _upTo(root, p.dirname(page))) {
      if (there([dir, 'src', path]) || there([dir, path])) return true;
    }
    return false;
  }
  if (path.startsWith('/')) {
    path = path.substring(1);
    for (final dir in _upTo(root, p.dirname(page))) {
      for (final site in const ['public', 'static', '']) {
        if (there([dir, if (site.isNotEmpty) site, path])) return true;
      }
    }
    return false;
  }
  return there([p.dirname(page), path]);
}

/// [dir] and the folders above it, up to and including [root].
Iterable<String> _upTo(String root, String dir) sync* {
  var at = p.normalize(dir);
  final top = p.normalize(root);
  while (true) {
    yield at;
    if (at == top || !p.isWithin(top, at)) return;
    at = p.dirname(at);
  }
}
