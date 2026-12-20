/// What the local model reads about a commit, and what its answers mean
/// (spec 2026-11-10 §6.4, §6.6). Pure Dart.
library;

import 'diff_model.dart';

/// The ceiling of everything sent to the model about a change: the diff
/// context plus the block or question the explainer adds after it.
const int kAiContextChars = 12000;

/// The part of [kAiContextChars] kept free for what the explainer adds
/// after the context (a block to explain, a question): [buildDiffContext]
/// stops before it, [withAsk] fills it.
const int kAiAskReserve = 2000;

/// Room kept at the end of the context for the «[Tagliato…]» note.
const int _noteRoom = 120;

/// The end of [s] before [cut], moved back one code unit when [cut] would
/// split a surrogate pair (an emoji, for instance).
String _head(String s, int cut) {
  if (cut <= 0) return '';
  if (cut >= s.length) return s;
  final u = s.codeUnitAt(cut - 1);
  return s.substring(0, u >= 0xD800 && u <= 0xDBFF ? cut - 1 : cut);
}

const String _cutMark = ' … [tagliato]';

/// [s] if it fits in [max] characters, otherwise its start and a mark
/// saying it was cut; never longer than [max].
String _clip(String s, int max) {
  if (s.length <= max) return s;
  if (max <= _cutMark.length) return _head(s, max);
  return '${_head(s, max - _cutMark.length)}$_cutMark';
}

/// The context for a question about a change: subject and body, the list
/// of files with their numbers, then the hunks — [prefer]red ones
/// (`(path, hunkIndex)`) first — until [limit]. Everything counts in
/// [limit]: a long body is clipped, a long file list ends with «… e altri
/// N file», and the text returned is never longer than [limit].
///
/// [totalFiles] is how many files the question is about, also when only
/// some of them were read into [diffs] (defaults to `stats.length`): the
/// files not read count as cut, so whenever the ceiling leaves something
/// out the text ends with «[Tagliato: …]» and the model knows it did not
/// see everything (spec 2026-11-10 §6.4). When only the file list was
/// shortened the note is «[Tagliato: elenco file accorciato]».
///
/// [focus] names the one file a question is about (the diff view): a line
/// at the top says the other files are listed only as context, and the
/// caller passes the files it read as [totalFiles].
///
/// [limit] defaults to [kAiContextChars] less [kAiAskReserve], so the
/// explainer can add a block or a question with [withAsk] and stay within
/// [kAiContextChars].
({String text, int cutFiles, int cutHunks}) buildDiffContext({
  required String subject,
  String body = '',
  required List<FileStat> stats,
  required List<FileDiff> diffs,
  int? totalFiles,
  String? focus,
  Set<(String, int)> prefer = const {},
  int limit = kAiContextChars - kAiAskReserve,
}) {
  final budget = limit > _noteRoom ? limit - _noteRoom : 0;
  final total = totalFiles ?? stats.length;

  final out = StringBuffer('Commit: ${_clip(subject, budget ~/ 8)}\n');
  if (focus != null) {
    out.writeln(
      _clip(
        'File in esame: $focus; gli altri sono elencati solo come contesto.',
        budget ~/ 8,
      ),
    );
  }
  final b = body.trim();
  final bodyRoom = budget ~/ 4 - out.length - 1;
  if (b.isNotEmpty && b != subject.trim() && bodyRoom > _cutMark.length) {
    out.writeln(_clip(b, bodyRoom));
  }
  var listCut = false;
  if (stats.isNotEmpty) {
    final listBudget = budget ~/ 2;
    out.writeln('\nFile:');
    for (var k = 0; k < stats.length; k++) {
      final s = stats[k];
      final line = s.binary
          ? '- ${s.path} (binario)\n'
          : '- ${s.path} (+${s.added} −${s.removed})\n';
      // Keeps room for the «… e altri N file» line.
      if (out.length + line.length + 40 > listBudget) {
        out.writeln('- … e altri ${stats.length - k} file');
        listCut = true;
        break;
      }
      out.write(line);
    }
  }

  var cutSkipped = 0;
  final order = <(FileDiff, int, int)>[];
  for (final d in diffs) {
    if (d.binary || d.tooBig) {
      final line = '(${d.path}: binario o troppo grande, non letto)\n';
      if (out.length + line.length > budget) {
        cutSkipped++;
      } else {
        out.write(line);
      }
      continue;
    }
    for (var i = 0; i < d.hunks.length; i++) {
      order.add((d, i, order.length));
    }
  }
  // Preferred first; otherwise the order of the diff (List.sort is not
  // stable, so the position is the second key).
  order.sort((x, y) {
    final px = prefer.contains((x.$1.path, x.$2)) ? 0 : 1;
    final py = prefer.contains((y.$1.path, y.$2)) ? 0 : 1;
    return px != py ? px - py : x.$3 - y.$3;
  });

  var cutHunks = 0;
  final shownFiles = <String>{};
  final allFiles = <String>{for (final (d, _, _) in order) d.path};
  for (final (d, i, _) in order) {
    final text = _hunkText(d, i);
    if (out.length + text.length > budget) {
      cutHunks++;
      continue;
    }
    out.write(text);
    shownFiles.add(d.path);
  }
  final notRead = total > diffs.length ? total - diffs.length : 0;
  final cutFiles =
      allFiles.difference(shownFiles).length + notRead + cutSkipped;
  var text = out.toString();
  final note = cutHunks > 0 || cutFiles > 0
      ? '\n[Tagliato: $cutFiles file, $cutHunks blocchi non inclusi]\n'
      : listCut
      ? '\n[Tagliato: elenco file accorciato]\n'
      : '';
  // The note always survives: with a tiny [limit] the text gives way.
  final room = limit - note.length;
  if (text.length > room) {
    text = _clip(text, room);
    if (note.isEmpty) {
      return (text: text, cutFiles: cutFiles, cutHunks: cutHunks);
    }
  }
  return (
    text: _clip('$text$note', limit),
    cutFiles: cutFiles,
    cutHunks: cutHunks,
  );
}

/// [context], a blank line, [label] and [ask] (a block to explain, a
/// question), with [ask] clipped so the whole stays within [limit]. The
/// context is kept whole when it respects [kAiAskReserve], as
/// [buildDiffContext]'s does.
String withAsk(
  String context,
  String label,
  String ask, {
  int limit = kAiContextChars,
}) {
  final ctx = _clip(context, limit - kAiAskReserve);
  final room = limit - ctx.length - 2 - label.length;
  return '$ctx\n\n$label${_clip(ask, room)}';
}

String _hunkText(FileDiff d, int i) {
  final h = d.hunks[i];
  final s = StringBuffer(
    '\n--- ${d.path} @@ -${h.oldStart},${h.oldCount} '
    '+${h.newStart},${h.newCount} @@ ${h.section}\n',
  );
  for (final l in h.lines) {
    final mark = switch (l.kind) {
      LineKind.added => '+',
      LineKind.removed => '-',
      LineKind.context => ' ',
    };
    s.writeln('$mark${l.text}');
  }
  return s.toString();
}

enum Risk { low, medium, high, unknown }

final RegExp _risk = RegExp(
  r'rischio\W*\s*(basso|medio|alto)',
  caseSensitive: false,
);

/// The risk from the first «Rischio: basso|medio|alto» in [text].
Risk parseRisk(String text) {
  final m = _risk.firstMatch(text);
  return switch (m?.group(1)?.toLowerCase()) {
    'basso' => Risk.low,
    'medio' => Risk.medium,
    'alto' => Risk.high,
    _ => Risk.unknown,
  };
}

final RegExp _semantic = RegExp(
  r'^(feat|fix|docs|chore|style|test|perf|refactor)(\(.+\))?!?: ',
);

const List<String> _italianWords = [' il ', ' la ', ' di ', ' per ', ' che '];

/// How the project writes its commit messages, as an instruction for the
/// model: semantic or free, English or Italian. With no history, the
/// BrainiacPlus convention.
String commitStyleHint(List<String> recentSubjects) {
  if (recentSubjects.isEmpty) {
    return 'Write a semantic commit message in English '
        '(feat:, fix:, docs:, chore:, test:, refactor:), subject under 72 '
        'characters, then a short body saying why.';
  }
  final half = recentSubjects.length / 2;
  final semantic =
      recentSubjects.where((s) => _semantic.hasMatch(s)).length >= half;
  final italian =
      recentSubjects
          .where(
            (s) => _italianWords.any((w) => ' ${s.toLowerCase()} '.contains(w)),
          )
          .length >=
      half;
  final examples = recentSubjects.take(5).map((s) => '- $s').join('\n');
  final language = italian ? 'in italiano' : 'in English';
  final form = semantic
      ? 'semantic (feat:, fix:, docs:, chore:, test:, refactor:)'
      : 'free form, like the examples';
  return 'Write the commit message $language, $form, subject under 72 '
      'characters, then a short body saying why. Recent messages of this '
      'project:\n$examples';
}

/// What «Porta in chat» puts in the project's composer.
String chatPrefill({
  required String question,
  required String sha7,
  String? path,
}) => '$question\n\n(commit $sha7${path == null ? '' : ', file $path'})';
