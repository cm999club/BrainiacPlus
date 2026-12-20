/// The rules of a project read as a list: groups (`## Titolo`), and one rule
/// per bullet, with how strong it is, where it applies and whether it is on.
///
/// The file stays plain Markdown that a person can read and edit by hand.
/// What a rule carries beyond its text sits in a short comment at the end of
/// its line, in Italian like the rest of the file:
///
/// ```markdown
/// ## Come risponde
/// - Rispondi breve, in italiano. <!-- obbligatoria · chat, agente -->
/// - Niente dipendenze nuove senza chiedere. <!-- spenta -->
/// ```
///
/// No comment means a preference that applies everywhere and is on. Every
/// line the model does not understand (a title, a paragraph, a code block)
/// is kept as it is, in its place: [RulesDoc.serialize] of an untouched
/// document gives back the same text, byte for byte. Pure Dart.
library;

/// How strongly the agent must follow a rule.
enum RuleStrength { must, preference }

/// Where a rule applies. A rule with no scope applies everywhere.
enum RuleScope { chat, agent, background, thread }

extension RuleScopeWord on RuleScope {
  /// The word in the file's comment.
  String get word => switch (this) {
    RuleScope.chat => 'chat',
    RuleScope.agent => 'agente',
    RuleScope.background => 'sfondo',
    RuleScope.thread => 'thread',
  };
}

/// One rule: a bullet of the file.
class RuleItem {
  final String text;
  final RuleStrength strength;

  /// Empty: everywhere.
  final Set<RuleScope> scopes;
  final bool enabled;

  const RuleItem(
    this.text, {
    this.strength = RuleStrength.preference,
    this.scopes = const {},
    this.enabled = true,
  });

  RuleItem copyWith({
    String? text,
    RuleStrength? strength,
    Set<RuleScope>? scopes,
    bool? enabled,
  }) => RuleItem(
    text ?? this.text,
    strength: strength ?? this.strength,
    scopes: scopes ?? this.scopes,
    enabled: enabled ?? this.enabled,
  );

  bool get isMust => strength == RuleStrength.must;

  /// The comment at the end of the line, or '' when the rule is a plain
  /// preference, everywhere, on.
  String get marker {
    final parts = <String>[
      if (!enabled) 'spenta',
      if (isMust) 'obbligatoria',
      if (scopes.isNotEmpty)
        [
          for (final s in RuleScope.values)
            if (scopes.contains(s)) s.word,
        ].join(', '),
    ];
    return parts.isEmpty ? '' : '<!-- ${parts.join(' · ')} -->';
  }

  /// The bullet line as the panel writes it.
  String toLine() {
    final m = marker;
    return m.isEmpty ? '- $text' : '- $text $m';
  }

  /// Same rule text, case and spacing aside: how a pack knows a rule is
  /// already there.
  bool sameTextAs(String other) =>
      normalizeRuleText(text) == normalizeRuleText(other);

  @override
  bool operator ==(Object other) =>
      other is RuleItem &&
      other.text == text &&
      other.strength == strength &&
      other.enabled == enabled &&
      other.scopes.length == scopes.length &&
      other.scopes.containsAll(scopes);

  @override
  int get hashCode =>
      Object.hash(text, strength, enabled, Object.hashAllUnordered(scopes));
}

/// Lower case, no final full stop, single spaces.
String normalizeRuleText(String s) => s
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'[.;!]+$'), '');

final _bullet = RegExp(r'^([-*+])\s+(.*)$');
final _heading = RegExp(r'^(#{1,6})\s+(.*?)\s*#*\s*$');
final _marker = RegExp(r'\s*<!--\s*(.*?)\s*-->\s*$');
final _fence = RegExp(r'^\s*(```|~~~)');

/// Reads the comment of a bullet. Unknown words are ignored, so an older or
/// hand-written comment never breaks the file.
({RuleStrength strength, Set<RuleScope> scopes, bool enabled}) _readMarker(
  String body,
) {
  var strength = RuleStrength.preference;
  var enabled = true;
  final scopes = <RuleScope>{};
  for (final w in body.toLowerCase().split(RegExp(r'[\s,·;|]+'))) {
    switch (w) {
      case 'obbligatoria' || 'must' || 'sempre':
        strength = RuleStrength.must;
      case 'preferenza' || 'pref':
        strength = RuleStrength.preference;
      case 'spenta' || 'off':
        enabled = false;
      case 'chat':
        scopes.add(RuleScope.chat);
      case 'agente' || 'agent':
        scopes.add(RuleScope.agent);
      case 'sfondo' || 'background':
        scopes.add(RuleScope.background);
      case 'thread':
        scopes.add(RuleScope.thread);
    }
  }
  return (strength: strength, scopes: scopes, enabled: enabled);
}

sealed class _Line {}

/// A line kept as written.
class _Text extends _Line {
  final String raw;
  _Text(this.raw);
}

/// A `##`…`######` heading: starts a group.
class _Group extends _Line {
  final String raw;
  final String title;
  _Group(this.raw, this.title);
}

/// A bullet, plus the indented lines that continue it.
class _Rule extends _Line {
  /// The line as read, null once the rule was changed by the panel.
  String? raw;
  RuleItem item;
  final List<String> more;
  _Rule(this.raw, this.item, this.more);
}

/// A group as the list shows it: its title (null for the rules before the
/// first heading) and its rules, by index in [RulesDoc.rules].
class RuleGroup {
  final String? title;
  final List<int> rules;
  const RuleGroup(this.title, this.rules);
}

/// A rules file, parsed. Mutable: the panel edits it, then writes
/// [serialize] back into its text.
class RulesDoc {
  final List<_Line> _lines;
  final bool _endsWithNewline;

  RulesDoc._(this._lines, this._endsWithNewline);

  factory RulesDoc.parse(String text) {
    final lines = <_Line>[];
    if (text.isEmpty) return RulesDoc._(lines, false);
    final split = text.split('\n');
    final endsWithNewline = text.endsWith('\n');
    if (endsWithNewline) split.removeLast();
    var inFence = false;
    _Rule? last;
    for (final raw in split) {
      if (_fence.hasMatch(raw)) {
        inFence = !inFence;
        lines.add(_Text(raw));
        last = null;
        continue;
      }
      if (inFence) {
        lines.add(_Text(raw));
        continue;
      }
      final h = _heading.firstMatch(raw);
      if (h != null && h.group(1)!.length >= 2) {
        lines.add(_Group(raw, h.group(2)!.trim()));
        last = null;
        continue;
      }
      final b = _bullet.firstMatch(raw);
      if (b != null) {
        var body = b.group(2)!;
        final m = _marker.firstMatch(body);
        var strength = RuleStrength.preference;
        var scopes = <RuleScope>{};
        var enabled = true;
        if (m != null) {
          final read = _readMarker(m.group(1)!);
          strength = read.strength;
          scopes = read.scopes;
          enabled = read.enabled;
          body = body.substring(0, m.start);
        }
        // A task list item («- [ ] …») is a rule like any other: its box
        // is part of the text the person wrote.
        final rule = _Rule(
          raw,
          RuleItem(
            body.trim(),
            strength: strength,
            scopes: scopes,
            enabled: enabled,
          ),
          [],
        );
        lines.add(rule);
        last = rule;
        continue;
      }
      if (last != null && raw.startsWith(RegExp(r'\s{2,}\S'))) {
        last.more.add(raw);
        continue;
      }
      lines.add(_Text(raw));
      last = null;
    }
    return RulesDoc._(lines, endsWithNewline);
  }

  String serialize() {
    final out = <String>[];
    for (final l in _lines) {
      switch (l) {
        case _Text(:final raw):
          out.add(raw);
        case _Group(:final raw):
          out.add(raw);
        case _Rule(:final raw, :final item, :final more):
          out.add(raw ?? item.toLine());
          out.addAll(more);
      }
    }
    final s = out.join('\n');
    return (_endsWithNewline || _dirty) && s.isNotEmpty ? '$s\n' : s;
  }

  /// Set once the panel added something, so a file it grew ends with a
  /// newline like the files it writes from scratch.
  bool _dirty = false;

  List<_Rule> get _ruleLines => [
    for (final l in _lines)
      if (l is _Rule) l,
  ];

  /// Every rule, in file order.
  List<RuleItem> get rules => [for (final r in _ruleLines) r.item];

  int get enabledCount => rules.where((r) => r.enabled).length;

  /// The groups in file order. Rules before the first heading form a group
  /// with no title, listed only when it has rules.
  List<RuleGroup> get groups {
    final out = <RuleGroup>[];
    String? title;
    var bucket = <int>[];
    var seenHeading = false;
    var i = 0;
    for (final l in _lines) {
      if (l is _Group) {
        if (seenHeading || bucket.isNotEmpty) out.add(RuleGroup(title, bucket));
        title = l.title;
        bucket = [];
        seenHeading = true;
      } else if (l is _Rule) {
        bucket.add(i++);
      }
    }
    if (seenHeading || bucket.isNotEmpty) out.add(RuleGroup(title, bucket));
    return out;
  }

  /// The group titles, in file order.
  List<String> get groupTitles => [
    for (final l in _lines)
      if (l is _Group) l.title,
  ];

  /// Changes rule [index]. Its line is written anew; the indented lines
  /// under it stay.
  void update(int index, RuleItem item) {
    final r = _ruleLines[index];
    if (r.item == item) return;
    r.item = item;
    r.raw = null;
  }

  /// Takes rule [index] out, with the indented lines under it.
  void remove(int index) {
    final r = _ruleLines[index];
    _lines.remove(r);
  }

  /// Adds [item] at the end of group [group] (null: the rules before the
  /// first heading), making the group at the end of the file if there is
  /// none by that name.
  void add(RuleItem item, {String? group}) {
    _dirty = true;
    final line = _Rule(null, item, []);
    var start = -1;
    if (group == null) {
      start = 0;
    } else {
      for (var i = 0; i < _lines.length; i++) {
        final l = _lines[i];
        if (l is _Group && l.title.toLowerCase() == group.toLowerCase()) {
          start = i + 1;
          break;
        }
      }
    }
    if (start == -1) {
      // A new group at the end, after a blank line.
      while (_lines.isNotEmpty &&
          _lines.last is _Text &&
          (_lines.last as _Text).raw.trim().isEmpty) {
        _lines.removeLast();
      }
      if (_lines.isNotEmpty) _lines.add(_Text(''));
      _lines.add(_Group('## $group', group!));
      _lines.add(line);
      return;
    }
    // After the last rule of the group, or right after its heading.
    var at = start;
    var lastRule = -1;
    for (var i = start; i < _lines.length; i++) {
      final l = _lines[i];
      if (l is _Group) break;
      if (l is _Rule) lastRule = i;
    }
    if (lastRule >= 0) {
      at = lastRule + 1;
    } else if (group == null) {
      // No rule before the first heading yet: after the opening text,
      // before the first heading.
      at = _lines.indexWhere((l) => l is _Group);
      if (at == -1) at = _lines.length;
      while (at > 0 &&
          _lines[at - 1] is _Text &&
          (_lines[at - 1] as _Text).raw.trim().isEmpty) {
        at--;
      }
    }
    _lines.insert(at, line);
  }

  /// Adds the rules of a pack that are not here yet, each in its group.
  /// Answers how many it added.
  int addAll(Iterable<({String group, RuleItem item})> items) {
    var n = 0;
    for (final it in items) {
      if (rules.any((r) => r.sameTextAs(it.item.text))) continue;
      add(it.item, group: it.group);
      n++;
    }
    return n;
  }
}

/// The rules as the agent reads them: rules switched off are left out, and
/// a rule's comment becomes words the model understands. A file with no
/// comments comes out as it went in.
String compileRulesForAgent(String text) {
  final doc = RulesDoc.parse(text);
  final out = <String>[];
  for (final l in doc._lines) {
    switch (l) {
      case _Text(:final raw):
        out.add(raw);
      case _Group(:final raw):
        out.add(raw);
      case _Rule(:final raw, :final item, :final more):
        if (!item.enabled) continue;
        if (raw != null && item.marker.isEmpty && !_marker.hasMatch(raw)) {
          out.add(raw);
        } else {
          final notes = <String>[
            if (item.isMust) 'obbligatoria',
            if (item.scopes.isNotEmpty)
              'solo in: ${[for (final s in RuleScope.values)
                if (item.scopes.contains(s)) s.word].join(', ')}',
          ];
          out.add(
            notes.isEmpty
                ? '- ${item.text}'
                : '- ${item.text} (${notes.join('; ')})',
          );
        }
        out.addAll(more);
    }
  }
  final s = out.join('\n');
  return doc._endsWithNewline && s.isNotEmpty ? '$s\n' : s;
}
