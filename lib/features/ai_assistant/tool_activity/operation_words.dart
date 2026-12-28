/// What one call to a program does, in a few words taken from the call
/// itself: nothing here guesses or embellishes. Pure Dart.
library;

/// The operation of a call: «shape star», and on what.
class OperationWords {
  const OperationWords(this.title, [this.target = '']);

  final String title;
  final String target;

  /// One line for a place with no room (a label inside the program).
  String get line => target.isEmpty ? title : '$title · $target';
}

const _maxTarget = 90;

/// The arguments that name what a call works on, the most telling first.
const _targetKeys = [
  'name',
  'object_name',
  'object',
  'layer',
  'title',
  'text',
  'query',
  'path',
  'file',
  'file_path',
  'url',
  'libraryName',
];

/// The names a server gives to «run one of the program's commands»: the
/// operation is then the command in the arguments, not the tool.
const _runners = {'command_run', 'run_command', 'execute'};

/// An argument whose value stays out of the card.
final _secretKey = RegExp(
  r'pass(word|phrase)|secret|token|api_?key|credential',
  caseSensitive: false,
);

final _blenderOp = RegExp(r'bpy\.ops\.([a-z_]+\.[a-z_0-9]+)');

OperationWords describeOperation(String tool, Map<String, Object?> args) {
  if (_runners.contains(tool)) {
    final id = args['id'] ?? args['command'];
    if (id is String && id.isNotEmpty) {
      final params = args['params'];
      return OperationWords(
        _spaced(id),
        params is Map ? _target(params.cast<String, Object?>()) : '',
      );
    }
  }
  if (args['code'] case final String code when code.trim().isNotEmpty) {
    return OperationWords(_spaced(tool), _codeTarget(code));
  }
  return OperationWords(_spaced(tool), _target(args));
}

/// `shape.createRect`, `create_rect` → «shape create rect», «create rect».
String _spaced(String id) => id
    .replaceAllMapped(
      RegExp(r'([a-z0-9])([A-Z])'),
      (m) => '${m[1]} ${m[2]!.toLowerCase()}',
    )
    .replaceAll(RegExp(r'[._\-/]+'), ' ')
    .trim();

/// What a script does: the operators it calls, else its first comment, else
/// its first line that is not an import.
String _codeTarget(String code) {
  final ops = {for (final m in _blenderOp.allMatches(code)) m.group(1)!};
  if (ops.isNotEmpty) {
    final shown = ops.take(3).join(', ');
    return _clip(ops.length > 3 ? '$shown +${ops.length - 3}' : shown);
  }
  final lines = [
    for (final l in code.split('\n'))
      if (l.trim().isNotEmpty) l.trim(),
  ];
  for (final l in lines) {
    if (l.startsWith('#')) {
      final words = l.replaceFirst(RegExp(r'^#+\s*'), '');
      if (words.isNotEmpty) return _clip(words);
    }
  }
  return _clip(
    lines.firstWhere(
      (l) => !l.startsWith('import ') && !l.startsWith('from '),
      orElse: () => lines.first,
    ),
  );
}

String _target(Map<String, Object?> args) {
  for (final key in _targetKeys) {
    final v = args[key];
    if (v is String && v.trim().isNotEmpty) return _clip(v);
  }
  // No name: the plain values, as they were sent («x 120 · y 80»).
  return _clip(
    [
      for (final e in args.entries)
        if (!_secretKey.hasMatch(e.key) &&
            (e.value is num || e.value is bool || e.value is String))
          '${e.key} ${e.value}',
    ].take(4).join(' · '),
  );
}

String _clip(String s) {
  final one = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return one.length <= _maxTarget
      ? one
      : '${one.substring(0, _maxTarget - 1).trimRight()}…';
}
