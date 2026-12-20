import 'package:path/path.dart' as p;

import 'project_probe.dart';

/// The global stylesheets of a Next.js App Router project, and what the Kit
/// asks of them: the sheets the root layout imports, and whether one of them
/// is Tailwind v4's.
///
/// The one answer to «which stylesheet is the project's» for the Next
/// generators (v4 or v3) and for the agent brief (where `brand.css` is
/// imported): the two can never disagree.
class NextStylesheets {
  const NextStylesheets({
    required this.sheets,
    required this.primary,
    required this.importsTailwindV4,
    required this.unreadable,
  });

  /// The sheets looked at, in the layout's order: the CSS the layout imports
  /// (at most [maxNextStylesheets]), or `<dir>/globals.css` when it imports
  /// none. Never empty.
  final List<String> sheets;

  /// The sheet `brand.css` belongs in: the first that imports Tailwind v4,
  /// else the first of the layout, else `<dir>/globals.css`.
  final String primary;

  /// One of [sheets] imports Tailwind v4.
  final bool importsTailwindV4;

  /// The sheets that are there but cannot be read as text (a link, too big,
  /// not UTF-8): the Tailwind version of those is unknown.
  final List<String> unreadable;
}

/// How many of the layout's stylesheets are looked at.
const int maxNextStylesheets = 8;

const List<String> _layoutExtensions = ['tsx', 'jsx', 'ts', 'js'];

/// A side-effect `import "…css"` at the start of a line (a comment before it
/// on the same line is not one). Only spaces and tabs may come before it, so
/// the pattern cannot run from one line into the next (it stays linear on any
/// input).
final RegExp _cssImport = RegExp(
  r'''^[ \t]*import[ \t]*(["'])([^"'\r\n]+\.css)\1''',
  multiLine: true,
);

/// [js] without its `/* … */` comments; one pass, an open one runs to the end.
String _withoutJsBlockComments(String js) {
  final out = StringBuffer();
  var from = 0;
  while (true) {
    final open = js.indexOf('/*', from);
    if (open < 0) {
      out.write(js.substring(from));
      break;
    }
    out
      ..write(js.substring(from, open))
      ..write(' ');
    final close = js.indexOf('*/', open + 2);
    if (close < 0) break;
    from = close + 2;
  }
  return out.toString();
}

/// The project path of the stylesheet [spec] names in the layout that is in
/// [layoutDir]: `./` and `../` from the layout, `@/` from `src/` when the
/// project has one (else from the root). Anything else (a package) is not a
/// project file; a path that leaves the project is none either.
String? _resolveSheet(ProjectProbe probe, String layoutDir, String spec) {
  final String joined;
  if (spec.startsWith('./') || spec.startsWith('../')) {
    joined = p.posix.join(layoutDir, spec);
  } else if (spec.startsWith('@/')) {
    final rest = spec.substring(2);
    joined = probe.isDirectory('src') ? 'src/$rest' : rest;
  } else {
    return null;
  }
  final path = p.posix.normalize(joined);
  if (path.isEmpty ||
      path == '.' ||
      path == '..' ||
      path.startsWith('../') ||
      path.startsWith('/')) {
    return null;
  }
  return path;
}

/// The stylesheets the root layout in [dir] (`nextAppDir`) imports, in order,
/// without repeats, only those that are there (or are links, which are never
/// followed).
List<String> _layoutSheets(ProjectProbe probe, String dir) {
  String? layout;
  for (final ext in _layoutExtensions) {
    final path = '$dir/layout.$ext';
    if (probe.isLink(path)) continue;
    layout = probe.read(path);
    if (layout != null) break;
  }
  if (layout == null) return const [];
  final sheets = <String>[];
  for (final match in _cssImport.allMatches(_withoutJsBlockComments(layout))) {
    final path = _resolveSheet(probe, dir, match.group(2)!);
    if (path == null || sheets.contains(path)) continue;
    if (!probe.exists(path) && !probe.isLink(path)) continue;
    sheets.add(path);
    if (sheets.length == maxNextStylesheets) break;
  }
  return sheets;
}

/// The stylesheets of the App Router project in [dir] (what [nextAppDir]
/// gave): the CSS its root layout (`layout.tsx`, `.jsx`, `.ts`, `.js`)
/// imports, or `<dir>/globals.css` when there is no layout or it imports
/// none. Reads each sheet to see if it is Tailwind v4's; never follows a link.
NextStylesheets nextStylesheets(ProjectProbe probe, String dir) {
  final fromLayout = _layoutSheets(probe, dir);
  final sheets = fromLayout.isEmpty ? ['$dir/globals.css'] : fromLayout;
  String? tailwind;
  final unreadable = <String>[];
  for (final sheet in sheets) {
    final text = probe.isLink(sheet) ? null : probe.read(sheet);
    if (text == null) {
      if (probe.exists(sheet) || probe.isLink(sheet)) unreadable.add(sheet);
    } else if (tailwind == null && importsTailwindV4(text)) {
      tailwind = sheet;
    }
  }
  return NextStylesheets(
    sheets: sheets,
    primary: tailwind ?? sheets.first,
    importsTailwindV4: tailwind != null,
    unreadable: unreadable,
  );
}

/// The specifier that imports [target] from the stylesheet [sheet], both
/// project paths: `./brand.css` beside it, `../app/brand.css` from another
/// folder.
String relativeCssImport(String sheet, String target) {
  final relative = p.posix.relative(target, from: p.posix.dirname(sheet));
  return relative.startsWith('../') ? relative : './$relative';
}

// ---------------------------------------------------------------------------
// Tailwind v4 in a stylesheet

/// An `@import` of Tailwind v4 at the start of a line: `"tailwindcss"` itself
/// or one of its parts (`"tailwindcss/theme.css"`), with or without options
/// after it. `tailwindcss-animate` and the like are other packages. Only
/// spaces and tabs may come before it, so the pattern cannot run from one
/// line into the next (it stays linear on any input).
final RegExp _tailwindV4Import = RegExp(
  r'''^[ \t]*@import[ \t]+["']tailwindcss(?:/[^"'\r\n]*)?["']''',
  multiLine: true,
);

/// [css] without its `/* … */` comments, each replaced by one space; a
/// comment left open runs to the end, as in CSS. The strings (`"…"`, `'…'`)
/// are kept as they are and a `/*` or `*/` inside one is text, not a comment:
/// `content: "/*"` must not swallow the `@import` after it. A `\` escapes the
/// next character; a string left open ends at the end of its line, as in CSS
/// (a «bad string»). `//` is not a comment in CSS. One linear pass, no
/// recursion.
String _withoutBlockComments(String css) {
  final out = StringBuffer();
  final n = css.length;
  var copyFrom = 0;
  var i = 0;
  while (i < n) {
    final c = css.codeUnitAt(i);
    if (c == 0x22 || c == 0x27) {
      i++;
      while (i < n) {
        final d = css.codeUnitAt(i);
        if (d == 0x5C) {
          // An escaped CRLF is one escaped line break.
          i += css.startsWith('\r\n', i + 1) ? 3 : 2;
        } else if (d == c) {
          i++;
          break;
        } else if (d == 0x0A || d == 0x0D || d == 0x0C) {
          break;
        } else {
          i++;
        }
      }
    } else if (c == 0x2F && i + 1 < n && css.codeUnitAt(i + 1) == 0x2A) {
      out
        ..write(css.substring(copyFrom, i))
        ..write(' ');
      final close = css.indexOf('*/', i + 2);
      if (close < 0) return out.toString();
      i = close + 2;
      copyFrom = i;
    } else {
      i++;
    }
  }
  out.write(css.substring(copyFrom));
  return out.toString();
}

/// Whether the stylesheet [css] is Tailwind v4's: an `@import "tailwindcss"`
/// that is not inside a comment.
bool importsTailwindV4(String css) {
  final text = css.startsWith(utf8Bom) ? css.substring(1) : css;
  return _tailwindV4Import.hasMatch(_withoutBlockComments(text));
}
