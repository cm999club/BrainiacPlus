import '../../../features/ai_assistant/services/project_identity_service.dart';
import '../project_manifest.dart';
import '../stack_detector.dart';
import 'brand_generator.dart';
import 'project_probe.dart';

const String _start = '<!-- brainiac:brand start -->';
const String _end = '<!-- brainiac:brand end -->';

/// The stored PNG path of a Kit logo; anything else is not put in a README.
final RegExp _logoPath = RegExp(r'^identity/[A-Za-z0-9._-]+\.png$');

/// Every project's README gets the brand: a region between two HTML comments
/// at the top, with the logo (96 px), the name, the tagline and the palette.
/// A project without a Markdown README gets a new `README.md` holding just the
/// region; a README with the region has the region (and only the region)
/// replaced; one without gets it prepended — after the YAML front-matter, if
/// the README opens with one, which has to stay the first thing in the file
/// to be front-matter at all. A region an older Kit put above the
/// front-matter is moved to just after it.
///
/// The README is the user's file, so what is not clearly the Kit's region is
/// left alone: markers that do not pair up are reported, never guessed at.
/// The SVG logo is never put in a README (it may carry scripts); the PNG is
/// referenced with an `<img>`, never inlined.
class ReadmeGenerator extends BrandGenerator {
  const ReadmeGenerator();

  @override
  String get id => 'readme';

  @override
  String get label => 'README';

  @override
  List<String> get consumes => identityFieldsByGenerator['readme']!;

  @override
  bool applies(
    ProjectProbe probe,
    ProjectManifest? manifest,
    DetectedStack? stack,
  ) => true;

  @override
  Future<KitProposal> plan(GeneratorInputs inputs) async {
    final probe = inputs.probe;
    final names = probe.list('');
    final existing = _markdownReadme(names);

    if (existing == null) {
      final notes = [
        for (final name in names)
          if (_otherReadme.hasMatch(name))
            '$name non è Markdown: non l\'ho toccato, il blocco del brand va '
                'in un README.md nuovo.',
      ];
      final region = _region(inputs.identity);
      return KitProposal(
        changes: [FileChange.text('README.md', '$region\n')],
        notes: notes,
      );
    }

    final link = linkNote(probe, existing);
    if (link != null) return KitProposal(notes: [link]);
    final text = probe.read(existing);
    if (text == null) {
      return KitProposal(
        notes: ['$existing non si legge come testo: non l\'ho toccato.'],
      );
    }
    final newline = text.contains('\r\n') ? '\r\n' : '\n';
    final region = _region(inputs.identity).replaceAll('\n', newline);

    final starts = _count(text, _start);
    final ends = _count(text, _end);
    String updated;
    if (starts == 0 && ends == 0) {
      updated = _prepend(text, region, newline);
    } else if (starts == 1 &&
        ends == 1 &&
        text.indexOf(_start) < text.indexOf(_end)) {
      final before = text.substring(0, text.indexOf(_start));
      final after = text.substring(text.indexOf(_end) + _end.length);
      final below = after.replaceFirst(RegExp(r'^(\r?\n)+'), '');
      updated =
          (before.isEmpty || before == utf8Bom) &&
              _frontMatterEnd(below) != null
          // Put there by a Kit that did not know front-matter: where a first
          // apply puts it now.
          ? _prepend('$before$below', region, newline)
          : before + region + after;
    } else {
      return KitProposal(
        notes: [
          '$existing: i marcatori brainiac:brand non sono una coppia sola '
              '(inizio e fine, in quest\'ordine): non l\'ho toccato.',
        ],
      );
    }
    // Already right, the change stays: the review shows it «identico».
    return KitProposal(
      changes: [FileChange.text(existing, updated, previous: text)],
    );
  }

  /// `README.md` if there is one, else the first `readme.md` / `README.markdown`
  /// in any case; null when the project has no Markdown README.
  static String? _markdownReadme(List<String> names) {
    if (names.contains('README.md')) return 'README.md';
    for (final name in names) {
      if (_markdownName.hasMatch(name)) return name;
    }
    return null;
  }

  static final RegExp _markdownName = RegExp(
    r'^readme\.(md|markdown)$',
    caseSensitive: false,
  );
  static final RegExp _otherReadme = RegExp(
    r'^readme(\.[a-z0-9]+)?$',
    caseSensitive: false,
  );

  /// [text] with [region] on top: after the byte order mark, which has to
  /// stay the first thing in the file, and after the YAML front-matter if
  /// [text] opens with one; a blank line between the region and the rest.
  static String _prepend(String text, String region, String newline) {
    final bom = text.startsWith(utf8Bom) ? utf8Bom : '';
    final rest = text.substring(bom.length);
    final end = _frontMatterEnd(rest);
    if (end == null) return '$bom$region$newline$newline$rest';
    final front = rest.substring(0, end);
    final close = front.endsWith('\n') ? '' : newline;
    return '$bom$front$close$region$newline$newline${rest.substring(end)}';
  }

  /// Where the YAML front-matter [text] opens with ends: just past its
  /// closing line and that line's break. Null when [text] does not open
  /// with one. Fenced as GitHub and Jekyll fence it: the first line is
  /// `---`, and a later line `---` (or YAML's `...`) closes it; trailing
  /// spaces allowed on both.
  ///
  /// Two `---` rules of the user's fence a block the same way, so the body
  /// has to read as YAML too: empty, or a first line that is not blank, a
  /// `key:` line before any list item or indented line, and nothing but
  /// those, blank lines and `#` comments. A block of comments alone reads
  /// as Markdown headings, and is not front-matter. So a README the Kit
  /// made, with sections between rules added under the region, keeps the
  /// region on top; and one that opens with such a section gets it there.
  static int? _frontMatterEnd(String text) {
    final open = RegExp(r'---[ \t]*\r?\n').matchAsPrefix(text);
    if (open == null) return null;
    var at = open.end;
    var first = true;
    var keyed = false;
    while (at < text.length) {
      final lineBreak = text.indexOf('\n', at);
      final lineEnd = lineBreak < 0 ? text.length : lineBreak;
      final line = text.substring(at, lineEnd).trimRight();
      if (line == '---' || line == '...') {
        if (!first && !keyed) return null;
        return lineBreak < 0 ? text.length : lineBreak + 1;
      }
      if (line.isEmpty) {
        if (first) return null;
      } else if (line.trimLeft().startsWith('#')) {
        // A comment: allowed, but not what makes the block YAML.
      } else if (_yamlKey.hasMatch(line)) {
        keyed = true;
      } else if (!keyed || !_yamlNested.hasMatch(line)) {
        return null;
      }
      first = false;
      if (lineBreak < 0) return null;
      at = lineBreak + 1;
    }
    return null;
  }

  /// A mapping key at the start of the line — a plain one (letters, digits,
  /// `_`, `.`, `-`; no spaces, so prose like «See also: x» is not one) or a
  /// quoted one — then `:` and a space or the end of the line.
  static final RegExp _yamlKey = RegExp(
    r'''^(?:[\p{L}\p{N}_][\p{L}\p{N}_.\-]*|"[^"]*"|'[^']*'):(?:[ \t]|$)''',
    unicode: true,
  );

  /// What only goes under a key: a list item (`- `) or an indented line.
  static final RegExp _yamlNested = RegExp(r'^(?:[ \t]*-(?:[ \t]|$)|[ \t]+\S)');

  static int _count(String text, String needle) {
    var count = 0;
    var from = 0;
    while (true) {
      final at = text.indexOf(needle, from);
      if (at < 0) return count;
      count++;
      from = at + needle.length;
    }
  }

  /// The region, with `\n` line ends, markers included.
  static String _region(ProjectIdentity id) {
    final lines = <String>[_start];
    final png = id.logo?.png;
    if (png != null && _logoPath.hasMatch(png)) {
      lines
        ..add('<img src=".brainiac/$png" width="96">')
        ..add('');
    }
    lines
      ..add('# ${_markdown(id.name)}')
      ..add('');
    final tagline = _markdown(id.tagline);
    if (tagline.isNotEmpty) {
      lines
        ..add(tagline)
        ..add('');
    }
    String code(BrandColor c) => '`${c.hex}`';
    String pair(SchemePair p) =>
        '${code(p.light)} light · ${code(p.dark)} dark';
    lines
      ..add('| Role | Value |')
      ..add('| --- | --- |')
      ..add('| primary | ${code(id.primary)} |');
    if (id.secondary != null) {
      lines.add('| secondary | ${code(id.secondary!)} |');
    }
    if (id.accent != null) lines.add('| accent | ${code(id.accent!)} |');
    lines
      ..add('| background | ${pair(id.background)} |')
      ..add('| surface | ${pair(id.surface)} |')
      ..add('| text | ${pair(id.text)} |')
      ..add(_end);
    return lines.join('\n');
  }

  /// [text] as one line of Markdown that shows as written: whitespace (line
  /// breaks included) collapsed, and every character that is markup — and so
  /// could open an HTML tag, close the region, start a heading or strike
  /// text through (`~`) — backslash-escaped. So is what would make the line
  /// a block of its own: a list or a rule (`-`, `+`, `=` first), an ordered
  /// list (`1.`, `2)` — the backslash goes before the punctuation, since one
  /// before a digit would show).
  static String _markdown(String text) => text
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAllMapped(RegExp(r'[\\`*_\[\]<>&|#~]'), (m) => '\\${m[0]}')
      .replaceFirstMapped(RegExp(r'^[-+=]'), (m) => '\\${m[0]}')
      .replaceFirstMapped(RegExp(r'^(\d+)([.)])'), (m) => '${m[1]}\\${m[2]}');
}
