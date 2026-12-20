import 'package:brainiac_plus/core/git_history/history_log.dart';
import 'package:flutter_test/flutter_test.dart';

HistoryCommit _c({
  String sha = 'abcdef1234',
  String subject = 'feat: x',
  String name = 'Genna',
  String email = 'g@x.it',
}) => HistoryCommit(
  sha: sha,
  parents: const [],
  authorName: name,
  authorEmail: email,
  when: DateTime(2026, 11, 11),
  subject: subject,
  refs: const [],
);

void main() {
  test('logArgs pages the whole log in date order', () {
    expect(logArgs('/p', skip: 200, count: 50), [
      '-C',
      '/p',
      'log',
      '--branches',
      '--remotes',
      '--tags',
      'HEAD',
      '--date-order',
      '--format=$kLogFormat',
      '--skip=200',
      '-n',
      '50',
    ]);
  });

  test('parses two commits with parents, refs and agent author', () {
    const raw =
        'a1\x00b2 c3\x00Genna\x00g@x.it\x001731300000\x00feat: x\x00'
        'HEAD -> main, origin/main, tag: v1\x1e\n'
        'b2\x00\x00BrainiacPlus (llamacpp · qwen3.8-27b)\x00'
        'brainiacplus@local\x001731200000\x00fix: y\x00\x1e';
    final c = parseLog(raw);
    expect(c, hasLength(2));
    expect(c[0].sha, 'a1');
    expect(c[0].parents, ['b2', 'c3']);
    expect(c[0].isMerge, isTrue);
    expect(c[0].refs, ['HEAD', 'main', 'origin/main', 'tag: v1']);
    expect(c[0].isHead, isTrue);
    expect(c[0].byAgent, isFalse);
    expect(c[1].parents, isEmpty);
    expect(c[1].isMerge, isFalse);
    expect(c[1].isHead, isFalse);
    expect(c[1].byAgent, isTrue);
    expect(c[1].refs, isEmpty);
    expect(c[1].when, DateTime.fromMillisecondsSinceEpoch(1731200000 * 1000));
  });

  test('a subject with quotes and shell characters survives', () {
    const raw =
        'abcdef1234\x00\x00A\x00a@b\x001\x00fix: «ciao» \$(rm) "x"\x00\x1e';
    final c = parseLog(raw).single;
    expect(c.subject, 'fix: «ciao» \$(rm) "x"');
    expect(c.short, 'abcdef1');
  });

  test('garbage records are skipped', () {
    expect(parseLog(''), isEmpty);
    expect(parseLog('nonsense\x1e'), isEmpty);
  });

  test('day buckets', () {
    final now = DateTime(2026, 11, 11, 10);
    expect(dayBucket(DateTime(2026, 11, 11, 0, 5), now), DayBucket.today);
    expect(dayBucket(DateTime(2026, 11, 10, 23), now), DayBucket.yesterday);
    expect(dayBucket(DateTime(2026, 11, 5), now), DayBucket.thisWeek);
    expect(dayBucket(DateTime(2026, 11, 4), now), DayBucket.earlier);
    // The night the clocks go forward is 23 hours long.
    expect(
      dayBucket(DateTime(2026, 3, 29, 12), DateTime(2026, 3, 30, 9)),
      DayBucket.yesterday,
    );
    expect(DayBucket.thisWeek.label, 'Questa settimana');
    expect(DayBucket.earlier.label, 'Prima');
  });

  group('commitMatches', () {
    final mine = _c();
    final agent = _c(
      sha: '1234567890',
      subject: 'fix: login',
      name: 'BrainiacPlus (ds4 · x)',
      email: 'brainiacplus@local',
    );

    bool m(HistoryCommit c, AuthorFilter f, String q, {Set<String>? hits}) =>
        commitMatches(
          c,
          filter: f,
          query: q,
          myEmail: 'g@x.it',
          fileHits: hits ?? const {},
        );

    test('filters', () {
      expect(m(mine, AuthorFilter.all, ''), isTrue);
      expect(m(mine, AuthorFilter.mine, ''), isTrue);
      expect(m(agent, AuthorFilter.mine, ''), isFalse);
      expect(m(agent, AuthorFilter.agent, ''), isTrue);
      expect(m(mine, AuthorFilter.agent, ''), isFalse);
      expect(AuthorFilter.agent.label, "Dell'agente");
    });

    test('query on subject, author, short sha, file hits', () {
      expect(m(agent, AuthorFilter.all, 'LOGIN'), isTrue);
      expect(m(agent, AuthorFilter.all, 'ds4'), isTrue);
      expect(m(agent, AuthorFilter.all, '1234567'), isTrue);
      expect(m(mine, AuthorFilter.all, 'login'), isFalse);
      expect(m(mine, AuthorFilter.all, 'main.dart', hits: {mine.sha}), isTrue);
    });
  });
}
