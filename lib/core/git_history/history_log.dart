/// The project history's log: how it is asked of git, how it is read back,
/// grouped by day and filtered (spec 2026-11-10 §2.1, §6.2).
library;

import '../services/github/gh_publisher.dart' show kAgentCommitEmail;

/// sha, parents, author name, author email, author time, subject, refs:
/// NUL between fields, RS after each commit. No field can hold either.
const String kLogFormat = '%H%x00%P%x00%an%x00%ae%x00%at%x00%s%x00%D%x1e';

/// Branches, remotes, tags and HEAD (detached during a trial): `--all`
/// would add `refs/stash`, shared with other worktrees and sessions, and
/// list stash commits as versions.
const List<String> kLogRefs = ['--branches', '--remotes', '--tags', 'HEAD'];

/// One page of the log of every branch, newest first.
List<String> logArgs(String root, {int skip = 0, int count = 200}) => [
  '-C',
  root,
  'log',
  ...kLogRefs,
  '--date-order',
  '--format=$kLogFormat',
  '--skip=$skip',
  '-n',
  '$count',
];

/// The commits that touched a file whose name contains [query].
List<String> fileSearchArgs(String root, String query) => [
  '-C',
  root,
  'log',
  ...kLogRefs,
  '--format=%H',
  '-n',
  '500',
  '--',
  ':(glob,icase)**/*$query*',
];

class HistoryCommit {
  const HistoryCommit({
    required this.sha,
    required this.parents,
    required this.authorName,
    required this.authorEmail,
    required this.when,
    required this.subject,
    required this.refs,
  });

  final String sha;
  final List<String> parents;
  final String authorName;
  final String authorEmail;
  final DateTime when;
  final String subject;

  /// Branch, remote and tag names pointing here; `HEAD` on its own entry.
  final List<String> refs;

  /// Written by BrainiacPlus's agent (spec 2026-11-05: its email).
  bool get byAgent => authorEmail == kAgentCommitEmail;

  bool get isMerge => parents.length > 1;

  bool get isHead => refs.contains('HEAD');

  String get short => sha.length > 7 ? sha.substring(0, 7) : sha;
}

/// The commits in git's output for [kLogFormat]; a malformed record is
/// skipped, never guessed.
List<HistoryCommit> parseLog(String raw) {
  final out = <HistoryCommit>[];
  for (final record in raw.split('\x1e')) {
    final r = record.replaceFirst(RegExp(r'^\s+'), '');
    if (r.isEmpty) continue;
    final f = r.split('\x00');
    if (f.length < 7) continue;
    final seconds = int.tryParse(f[4].trim());
    if (f[0].isEmpty || seconds == null) continue;
    out.add(
      HistoryCommit(
        sha: f[0],
        parents: f[1].split(' ').where((s) => s.isNotEmpty).toList(),
        authorName: f[2],
        authorEmail: f[3],
        when: DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
        subject: f[5],
        refs: _refs(f[6].trim()),
      ),
    );
  }
  return out;
}

List<String> _refs(String decoration) {
  if (decoration.isEmpty) return const [];
  final out = <String>[];
  for (final part in decoration.split(', ')) {
    if (part.startsWith('HEAD -> ')) {
      out
        ..add('HEAD')
        ..add(part.substring('HEAD -> '.length));
    } else {
      out.add(part);
    }
  }
  return out;
}

enum DayBucket {
  today('Oggi'),
  yesterday('Ieri'),
  thisWeek('Questa settimana'),
  earlier('Prima');

  const DayBucket(this.label);
  final String label;
}

/// Which group a commit made at [when] falls in, seen from [now]; local
/// calendar days.
DayBucket dayBucket(DateTime when, DateTime now) {
  final a = DateTime(when.year, when.month, when.day);
  final b = DateTime(now.year, now.month, now.day);
  // Rounded: a day the clocks change on is 23 or 25 hours long.
  final days = (b.difference(a).inHours / 24).round();
  if (days <= 0) return DayBucket.today;
  if (days == 1) return DayBucket.yesterday;
  if (days <= 6) return DayBucket.thisWeek;
  return DayBucket.earlier;
}

enum AuthorFilter {
  all('Tutti'),
  mine('Miei'),
  agent("Dell'agente");

  const AuthorFilter(this.label);
  final String label;
}

/// Whether [c] stays in the list under [filter] and [query]. The query
/// looks in the subject, the author's name and the short sha; [fileHits]
/// are the commits git found for a file name.
bool commitMatches(
  HistoryCommit c, {
  required AuthorFilter filter,
  required String query,
  required String myEmail,
  Set<String> fileHits = const {},
}) {
  switch (filter) {
    case AuthorFilter.all:
      break;
    case AuthorFilter.mine:
      if (c.byAgent || c.authorEmail != myEmail) return false;
    case AuthorFilter.agent:
      if (!c.byAgent) return false;
  }
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  return c.subject.toLowerCase().contains(q) ||
      c.authorName.toLowerCase().contains(q) ||
      c.sha.toLowerCase().startsWith(q) ||
      fileHits.contains(c.sha);
}
