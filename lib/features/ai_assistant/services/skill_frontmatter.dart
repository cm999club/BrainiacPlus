/// Optional frontmatter of a project skill (`.brainiac/skills/<slug>.md`).
///
/// The format is deliberately small and hand-read (no YAML dependency): the
/// first line is `---`, then `key: value` lines, then a closing `---`. Known
/// keys are `description`, `when`, `apps` (comma list of Craft ids) and
/// `user_only` (`true`/`false`); anything else is ignored. A file without a
/// closed fence is all body — the parser never guesses where it ends.
class SkillMeta {
  /// What the skill is for, shown in the index and in the `/` menu.
  final String? description;

  /// When the model should reach for it («serata o concerto»).
  final String? when;

  /// Craft apps the skill drives (ids from the catalogue).
  final List<String> apps;

  /// True when only the person may invoke it (`/name`), never the model.
  final bool userOnly;

  static const int maxDescriptionChars = 300;
  static const int maxWhenChars = 200;

  const SkillMeta({
    this.description,
    this.when,
    this.apps = const [],
    this.userOnly = false,
  });

  /// No frontmatter (or one that never closes).
  static const SkillMeta none = SkillMeta();
}

/// Splits [text] into its frontmatter and the body the model reads.
({SkillMeta meta, String body}) parseSkillFile(String text) {
  final lines = text.split('\n');
  if (lines.isEmpty || lines.first.trimRight() != '---') {
    return (meta: SkillMeta.none, body: text);
  }
  var close = -1;
  for (var i = 1; i < lines.length; i++) {
    if (lines[i].trimRight() == '---') {
      close = i;
      break;
    }
  }
  if (close < 0) return (meta: SkillMeta.none, body: text);

  String? description;
  String? when;
  var apps = const <String>[];
  var userOnly = false;
  for (final raw in lines.sublist(1, close)) {
    final colon = raw.indexOf(':');
    if (colon <= 0) continue;
    final key = raw.substring(0, colon).trim().toLowerCase();
    final value = raw.substring(colon + 1).trim();
    switch (key) {
      case 'description':
        description = _cap(value, SkillMeta.maxDescriptionChars);
      case 'when':
        when = _cap(value, SkillMeta.maxWhenChars);
      case 'apps':
        apps = [
          for (final a in value.split(','))
            if (a.trim().isNotEmpty) a.trim().toLowerCase(),
        ];
      case 'user_only':
        userOnly = value.toLowerCase() == 'true';
    }
  }
  return (
    meta: SkillMeta(
      description: description,
      when: when,
      apps: apps,
      userOnly: userOnly,
    ),
    body: lines.sublist(close + 1).join('\n'),
  );
}

/// [text] with the frontmatter line [key] set to [value]; an empty value
/// takes the line away, and the fences with it when nothing else is left.
/// Every other line stays as it is.
String withSkillMeta(String text, String key, String value) {
  final said = value.replaceAll('\n', ' ').trim();
  final lines = text.split('\n');
  final close = lines.first.trimRight() == '---'
      ? lines.indexWhere((l) => l.trimRight() == '---', 1)
      : -1;
  if (close < 0) return said.isEmpty ? text : '---\n$key: $said\n---\n$text';
  final head = lines.sublist(1, close);
  final at = head.indexWhere(
    (l) => l.split(':').first.trim().toLowerCase() == key,
  );
  if (said.isEmpty) {
    if (at >= 0) head.removeAt(at);
  } else if (at >= 0) {
    head[at] = '$key: $said';
  } else {
    head.add('$key: $said');
  }
  final body = lines.sublist(close + 1);
  return [
    if (head.any((l) => l.trim().isNotEmpty)) ...['---', ...head, '---'],
    ...body,
  ].join('\n');
}

/// The description of a skill without one in its frontmatter: its first
/// non-empty line, skipping an opening fence that never closed.
String fallbackDescription(String text) {
  final lines = text.split('\n').map((l) => l.trim()).toList();
  var start = 0;
  if (lines.isNotEmpty && lines.first == '---') start = 1;
  for (var i = start; i < lines.length; i++) {
    if (lines[i].isNotEmpty) return lines[i];
  }
  return '';
}

String? _cap(String value, int max) {
  if (value.isEmpty) return null;
  return value.length <= max ? value : value.substring(0, max);
}
