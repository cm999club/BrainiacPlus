import 'dart:convert';

import 'package:brainiac_plus/core/app_update/main_news.dart';
import 'package:flutter_test/flutter_test.dart';

String compare(
  List<String> messages, {
  int? ahead,
  List<String> files = const ['lib/a.dart'],
}) => jsonEncode({
  'ahead_by': ahead ?? messages.length,
  'commits': [
    for (final m in messages)
      {
        'sha': 'x',
        'commit': {'message': m},
      },
  ],
  'files': [
    for (final f in files) {'filename': f},
  ],
});

void main() {
  test('merged pull requests, newest first, without the commit prefix', () {
    final news = parseMainNews(
      compare([
        'feat: a card\n\nlong text',
        "Merge remote-tracking branch 'public/main' into x",
        'Merge pull request #17 from a/b\n\nfeat: a card',
        'Merge pull request #19 from a/c\n\nfix(voice)!: old Echo speakers',
      ]),
      base: 'v2.2.1',
    );
    expect(news.pulls, const [
      MergedPull(19, 'old Echo speakers'),
      MergedPull(17, 'a card'),
    ]);
    expect(news.count, 2);
    expect(
      news.page.toString(),
      'https://github.com/cm999club/BrainiacPlus/compare/v2.2.1...main',
    );
  });

  test('a squashed pull request counts too', () {
    final news = parseMainNews(compare(['feat: x (#21)']), base: 'v2.2.1');
    expect(news.pulls, const [MergedPull(21, 'x')]);
  });

  test('no pull request to read: the commits are counted', () {
    final news = parseMainNews(compare(['a', 'b']), base: 'v2.2.1');
    expect(news.pulls, isEmpty);
    expect(news.count, 2);
  });

  test('nothing ahead, or only documents: nothing new', () {
    expect(parseMainNews(compare([]), base: 'v2.2.1').isEmpty, isTrue);
    final docs = compare(
      ['Merge pull request #20 from a/b\n\ndocs: rules'],
      files: ['docs/a.png', '.claude/rules/b.md', 'README.md'],
    );
    expect(parseMainNews(docs, base: 'v2.2.1').isEmpty, isTrue);
    // A full list may miss a file that counts.
    final full = compare(['x'], files: List.filled(300, 'docs/a.md'));
    expect(parseMainNews(full, base: 'v2.2.1').isEmpty, isFalse);
  });

  test('a title cannot carry control or direction characters', () {
    final news = parseMainNews(
      compare(['Merge pull request #1 from a/b\n\nfeat: a\u202eb\u0007c']),
      base: 'v2.2.1',
    );
    expect(news.pulls.single.title, 'a b c');
  });

  test('a long title is cut', () {
    final news = parseMainNews(
      compare(['Merge pull request #1 from a/b\n\n${'🧠' * 400}']),
      base: 'v2.2.1',
    );
    expect(news.pulls.single.title, '${'🧠' * 160}…');
  });

  test('an answer of another shape is refused', () {
    expect(() => parseMainNews('[]', base: 'v1.0.0'), throwsFormatException);
    expect(() => parseMainNews('{}', base: 'v1.0.0'), throwsFormatException);
  });

  test('only a version tag or a whole commit goes in the address', () {
    expect(mainCompareUrl('v2.2.1'), isNotNull);
    expect(mainCompareUrl('v2.2.2-beta.5'), isNotNull);
    expect(mainCompareUrl('a' * 40), isNotNull);
    for (final bad in ['', 'main', 'v2.2.1/../x', 'v2.2.1?x=1', 'abc123']) {
      expect(mainCompareUrl(bad), isNull, reason: bad);
    }
  });
}
