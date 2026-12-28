/// The parts the guided view of «Descrizione» asks for, in their order.
enum DescriptionPart { what, audience, does, not, words }

/// One stretch of a description: the text before any heading
/// ([DescriptionPart.what], no [heading]), a part the guided view knows, or a
/// heading somebody wrote by hand ([part] null).
class DescriptionBlock {
  final DescriptionPart? part;

  /// The heading's line as it is written, `## ` included.
  final String? heading;
  final String body;

  const DescriptionBlock({this.part, this.heading, required this.body});

  /// The heading's words, for a block the guided view does not know.
  String get title => (heading ?? '').replaceFirst(_mark, '').trim();

  DescriptionBlock _with(String body) =>
      DescriptionBlock(part: part, heading: heading, body: body);
}

final _mark = RegExp(r'^#{1,6}\s+');

/// `.brainiac/description.md` read as parts. The file stays plain Markdown:
/// text first, then `## Per chi è`, `## Cosa fa`… Whatever the guided view
/// does not know keeps its place and its words.
class DescriptionDoc {
  final List<DescriptionBlock> blocks;

  const DescriptionDoc(this.blocks);

  /// [headings]: for each part, the names it goes by (one per language of the
  /// app, so a file written in one reads in the others).
  factory DescriptionDoc.parse(
    String text,
    Map<DescriptionPart, Set<String>> headings,
  ) {
    final blocks = <DescriptionBlock>[];
    String? heading;
    DescriptionPart? part = DescriptionPart.what;
    final body = <String>[];
    var inFence = false;
    void close() {
      final words = body.join('\n').trim();
      if (heading != null || words.isNotEmpty) {
        blocks.add(DescriptionBlock(part: part, heading: heading, body: words));
      }
      body.clear();
    }

    for (final line in text.split('\n')) {
      if (line.trimLeft().startsWith('```')) inFence = !inFence;
      if (inFence || !_mark.hasMatch(line)) {
        body.add(line);
        continue;
      }
      close();
      heading = line.trimRight();
      final name = heading.replaceFirst(_mark, '').trim().toLowerCase();
      part = null;
      for (final MapEntry(:key, :value) in headings.entries) {
        final known = value.any((h) => h.toLowerCase() == name);
        // The second heading of a part is somebody's own text.
        if (known && !blocks.any((b) => b.part == key)) part = key;
      }
    }
    close();
    return DescriptionDoc(blocks);
  }

  String bodyOf(DescriptionPart part) =>
      blocks.where((b) => b.part == part).firstOrNull?.body ?? '';

  /// Headings the guided view does not know, in the order of the file.
  List<DescriptionBlock> get others => [
    for (final b in blocks)
      if (b.part == null) b,
  ];

  int get filled =>
      DescriptionPart.values.where((p) => bodyOf(p).trim().isNotEmpty).length;

  /// This document with [body] in [part], under [heading] when the part is
  /// not there yet. An emptied part goes, heading and all.
  DescriptionDoc withPart(
    DescriptionPart part,
    String body, {
    required String heading,
  }) {
    final at = blocks.indexWhere((b) => b.part == part);
    final next = [...blocks];
    if (body.trim().isEmpty) {
      if (at >= 0) next.removeAt(at);
      return DescriptionDoc(next);
    }
    if (at >= 0) {
      next[at] = next[at]._with(body);
      return DescriptionDoc(next);
    }
    // After the last part that comes before it, so the file reads in order.
    var place = 0;
    for (final (i, b) in next.indexed) {
      if (b.part != null && b.part!.index < part.index) place = i + 1;
    }
    next.insert(
      place,
      DescriptionBlock(
        part: part,
        heading: part == DescriptionPart.what ? null : '## $heading',
        body: body,
      ),
    );
    return DescriptionDoc(next);
  }

  /// This document with [body] in the [index]-th of [others].
  DescriptionDoc withOther(int index, String body) {
    var seen = -1;
    return DescriptionDoc([
      for (final b in blocks)
        if (b.part == null && ++seen == index) b._with(body) else b,
    ]);
  }

  String get text => [
    for (final b in blocks)
      [
        if (b.heading != null) b.heading!,
        if (b.body.isNotEmpty) b.body,
      ].join('\n'),
  ].join('\n\n');
}

/// The first paragraph of a README that says something: no headings, badges,
/// pictures, HTML, quotes or code. Null when there is none.
String? readmeSummary(String readme) {
  final paragraph = <String>[];
  var inFence = false;
  for (final raw in readme.split('\n')) {
    final line = raw.trim();
    if (line.startsWith('```')) {
      inFence = !inFence;
      continue;
    }
    if (inFence) continue;
    final decoration =
        line.isEmpty ||
        line.startsWith('#') ||
        line.startsWith('<') ||
        line.startsWith('![') ||
        line.startsWith('[![') ||
        line.startsWith('|') ||
        line.startsWith('>') ||
        RegExp(r'^([-=*_]\s*){3,}$').hasMatch(line);
    if (decoration) {
      if (paragraph.isNotEmpty) break;
      continue;
    }
    paragraph.add(line);
  }
  if (paragraph.isEmpty) return null;
  return paragraph
      .join(' ')
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'\*\*|__|`'), '');
}
