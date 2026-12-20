import 'dart:convert';

import 'agentic_runner.dart' show AgentChat, AgentTurn, CancellationSignal;

/// What the reviewer is shown when a run calls `done` after changing files.
class DoneReview {
  /// The person's request, as the run received it.
  final String request;

  /// What the agent says it did (`done`'s summary).
  final String? summary;

  /// The files the run wrote, with their contents now (already clipped).
  final Map<String, String> files;

  /// The last verify of the run, in one line, or null.
  final String? lastVerify;

  const DoneReview({
    required this.request,
    required this.files,
    this.summary,
    this.lastVerify,
  });
}

/// A second look at a finished run by a skeptical reviewer that did not do
/// the work: the request on one side, the files on the other.
///
/// Anthropic's «Harness design for long-running application development»
/// (2026-03-24): a separate evaluator tuned to doubt is more reliable than
/// the generator judging itself, and "done" works best as a contract checked
/// point by point. Here the contract is the request; the reviewer answers
/// PASS, or FAIL with at most five gaps, which go back to the agent as the
/// result of its `done`.
///
/// It can only add caution, never block for good: a reply it cannot read, a
/// model that does not answer, or a second `done` after a review all let the
/// run close (the runner asks once per segment).
///
/// The contract is written before the work, too ([goalsFor]): the same
/// article and «Effective harnesses for long-running agents» (2025-11-26)
/// have the harness split the request into checkable goals that the agent
/// cannot edit, only satisfy. Here they ride at the end of the request turn,
/// which the context trim always keeps and a resume carries, so every
/// segment of an autopilot run sees the same list; the review checks them
/// one by one.
class DoneReviewer {
  final AgentChat chat;

  /// How many characters of each file the reviewer sees, and how many files.
  static const fileChars = 2500;
  static const maxFiles = 4;

  const DoneReviewer(this.chat);

  /// The heading of the goals block in the request turn.
  static const goalsHeading =
      'GOALS (a reviewer checks each one before done closes the run; they '
      'are fixed, you cannot change them):';

  /// How many goals a request is split into, at most.
  static const maxGoals = 8;

  static const _goalsSystem =
      'Split the user\'s request below into the checkable goals that '
      'together make it done: each one a result someone can verify in the '
      'files or by running the project, in the request\'s own words. Do '
      'not add anything the request did not ask for. Answer ONLY with a JSON '
      'array of strings, at most 8. A request that is a single small change '
      'is one goal.';

  /// A request long enough to hold several goals: at least [goalsMinChars]
  /// characters or three lines. A one-line ask is one goal, and splitting it
  /// would cost an inference on a GPU that runs one at a time.
  static bool worthGoals(String request) {
    final text = request.trim();
    return text.length >= goalsMinChars ||
        text.split('\n').where((l) => l.trim().isNotEmpty).length >= 3;
  }

  static const goalsMinChars = 200;

  /// The goals of [request], or null when it is one goal or the model gives
  /// nothing readable: then the run goes as before, without a block.
  Future<List<String>?> goalsFor(
    String request, {
    CancellationSignal? signal,
  }) async {
    final String reply;
    try {
      reply = (await chat([
        const AgentTurn('system', _goalsSystem),
        AgentTurn('user', request.trim()),
      ], signal: signal)).text;
    } catch (_) {
      return null;
    }
    final goals = parseGoals(reply);
    return goals.length < 2 ? null : goals;
  }

  /// The JSON array in [reply] (after any thinking aloud), or its `- `
  /// lines when it is not JSON; blank and repeated goals out, at most
  /// [maxGoals], each on one line.
  static List<String> parseGoals(String reply) {
    List<Object?>? list;
    final open = reply.indexOf('[');
    final close = reply.lastIndexOf(']');
    if (open >= 0 && close > open) {
      try {
        final v = jsonDecode(reply.substring(open, close + 1));
        if (v is List) list = v;
      } catch (_) {}
    }
    list ??= [
      for (final l in reply.split('\n'))
        if (l.trim().startsWith('- ')) l.trim().substring(2),
    ];
    final seen = <String>{};
    return [
      for (final g in list)
        if (g is String)
          if (g.replaceAll('\n', ' ').trim() case final one
              when one.isNotEmpty && seen.add(one.toLowerCase()))
            one,
    ].take(maxGoals).toList();
  }

  /// The block that ends the request turn.
  static String goalsBlock(List<String> goals) => [
    goalsHeading,
    for (var i = 0; i < goals.length; i++) '${i + 1}. ${goals[i]}',
  ].join('\n');

  /// [request] with its goals: the turn the run starts from.
  static String withGoals(String request, List<String> goals) =>
      '$request\n\n${goalsBlock(goals)}';

  static const _system =
      'You are a strict reviewer. Another agent did the work below; you did '
      'not. Check ONLY whether the files satisfy the user\'s request, point '
      'by point. Do not suggest style changes or extras that were not '
      'asked for. Do not trust the agent\'s summary: look at the files.\n'
      'Answer with PASS on the first line if every point of the request is '
      'met. Otherwise answer FAIL on the first line, then at most five lines '
      'starting with "- ", each one thing that is missing or wrong, with the '
      'file and what to change. When the request lists GOALS, check every '
      'goal, and begin each gap with the number of the goal it breaks, as '
      '"- #2: ...".';

  /// Null: the work stands. Otherwise the gaps, one per line.
  Future<String?> review(DoneReview input) async {
    final String reply;
    try {
      reply = (await chat([
        const AgentTurn('system', _system),
        AgentTurn('user', prompt(input)),
      ])).text;
    } catch (_) {
      return null;
    }
    return parse(reply);
  }

  /// The user turn the reviewer reads.
  static String prompt(DoneReview input) {
    final b = StringBuffer()
      ..writeln('USER REQUEST:')
      ..writeln(input.request.trim())
      ..writeln()
      ..writeln('AGENT SUMMARY: ${input.summary?.trim() ?? '(none)'}')
      ..writeln('LAST VERIFY: ${input.lastVerify ?? '(not run)'}')
      ..writeln()
      ..writeln('FILES CHANGED:');
    var n = 0;
    for (final e in input.files.entries) {
      if (n++ >= maxFiles) {
        b.writeln('(${input.files.length - maxFiles} more files not shown)');
        break;
      }
      final text = e.value.length <= fileChars
          ? e.value
          : '${e.value.substring(0, fileChars)}\n…[cut]';
      b
        ..writeln('--- ${e.key}')
        ..writeln(text);
    }
    return b.toString();
  }

  /// PASS → null; FAIL → its lines (at most five); anything else → null.
  static String? parse(String reply) {
    final lines = [
      for (final l in reply.split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    // A reasoning model may think aloud first: the verdict is the first
    // line that is one.
    final at = lines.indexWhere(
      (l) => RegExp(r'^\**(PASS|FAIL)\b', caseSensitive: false).hasMatch(l),
    );
    if (at < 0) return null;
    if (lines[at].replaceAll('*', '').toUpperCase().startsWith('PASS')) {
      return null;
    }
    final gaps = [
      for (final l in lines.skip(at + 1))
        if (l.startsWith('- ') || l.startsWith('* ')) '- ${l.substring(2)}',
    ].take(5).toList();
    return gaps.isEmpty ? null : gaps.join('\n');
  }

  /// The goals the [gaps] name (`- #2: …`), in order: the ones that do not
  /// pass yet. Empty when the gaps name none.
  static List<int> openGoals(String gaps) => [
    ...{
      for (final m in RegExp(r'^- #(\d+)', multiLine: true).allMatches(gaps))
        int.parse(m.group(1)!),
    },
  ]..sort();
}
