import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/dashboard/news/news_cache.dart';
import 'package:brainiac_plus/features/dashboard/news/news_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('news_cache_test_');
    file = File('${dir.path}/news_cache.json');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  NewsItem item(int i, {String topic = 'Linux', String? url}) => NewsItem(
    title: 'Titolo $i',
    url: url ?? 'https://example.com/news/$i',
    source: 'example.com',
    publishedAt: DateTime.utc(2026, 10, 27, 9).subtract(Duration(hours: i)),
    topic: topic,
  );

  List<String> leftovers() => [
    for (final e in dir.listSync())
      if (e.path.endsWith('.tmp')) e.path,
  ];

  test('round trip', () async {
    final feeds = {
      'news-1': NewsFeed(
        fetchedAt: DateTime.utc(2026, 10, 27, 10, 30),
        items: [
          item(1),
          item(2, topic: 'Flutter'),
        ],
        digest: const NewsDigest(
          key: 'https://example.com/news/1\nhttps://example.com/news/2',
          lines: ['Una riga.', 'Un\'altra riga.'],
          titles: {2: 'Il secondo, riscritto'},
        ),
        digestFailedKey: 'https://example.com/news/9',
        seenKeys: const {'https://example.com/news/1'},
        topics: const ['Linux', 'Flutter'],
        language: 'en',
      ),
      'news-2': const NewsFeed(),
    };
    await NewsCache(() async => file).save(feeds);
    final loaded = await NewsCache(() async => file).load();

    expect(loaded.keys, unorderedEquals(['news-1', 'news-2']));
    final full = loaded['news-1']!;
    expect(full.fetchedAt, DateTime.utc(2026, 10, 27, 10, 30));
    expect(full.fetchedAt!.isUtc, isTrue);
    expect(
      [for (final i in full.items) i.toJson()],
      [for (final i in feeds['news-1']!.items) i.toJson()],
    );
    expect(full.digest!.key, feeds['news-1']!.digest!.key);
    expect(full.digest!.lines, ['Una riga.', 'Un\'altra riga.']);
    expect(full.digest!.titles, {2: 'Il secondo, riscritto'});
    expect(full.digestFailedKey, 'https://example.com/news/9');
    expect(full.seenKeys, {'https://example.com/news/1'});
    expect(full.topics, ['Linux', 'Flutter']);
    expect(full.language, 'en');
    expect(jsonEncode(full.toJson()), jsonEncode(feeds['news-1']!.toJson()));

    final bare = loaded['news-2']!;
    expect(bare.fetchedAt, isNull);
    expect(bare.items, isEmpty);
    expect(bare.digest, isNull);
    expect(bare.digestFailedKey, isNull);
    expect(bare.seenKeys, isNull, reason: 'null before the first fetch');
    expect(bare.topics, isEmpty);
    expect(bare.language, 'it');
    expect(leftovers(), isEmpty);
  });

  test('copyWith keeps what it is not given and clears on request', () {
    final feed = NewsFeed(
      fetchedAt: DateTime.utc(2026, 10, 27),
      items: [item(1)],
      digest: const NewsDigest(key: 'k', lines: ['riga'], titles: {}),
      digestFailedKey: 'f',
      seenKeys: const {'s'},
      topics: const ['Linux'],
      language: 'en',
    );
    final seen = feed.copyWith(seenKeys: {'s', 't'});
    expect(seen.seenKeys, {'s', 't'});
    expect(seen.fetchedAt, feed.fetchedAt);
    expect(seen.items, same(feed.items));
    expect(seen.digest, same(feed.digest));
    expect(seen.digestFailedKey, 'f');
    expect(seen.topics, ['Linux']);
    expect(seen.language, 'en');

    final cleared = feed.copyWith(
      clearDigest: true,
      clearDigestFailedKey: true,
    );
    expect(cleared.digest, isNull);
    expect(cleared.digestFailedKey, isNull);
    expect(cleared.seenKeys, {'s'});
  });

  test(
    'a missing file is empty, a junk file is empty, a junk item is skipped',
    () async {
      final cache = NewsCache(() async => file);
      expect(await cache.load(), isEmpty);

      for (final junk in ['', 'not json', '[1, 2]', '{"feeds": 3}', '{}']) {
        await file.writeAsString(junk);
        expect(await cache.load(), isEmpty, reason: junk);
      }

      await file.writeAsString(
        jsonEncode({
          'feeds': {
            'news-1': {
              'fetchedAt': '2026-10-27T10:30:00.000Z',
              'items': [
                item(1).toJson(),
                {'title': 'senza link'},
                'junk',
                item(2, url: 'javascript:alert(1)').toJson(),
                item(3).toJson(),
              ],
              'digest': {'key': 7, 'lines': 'junk'},
              'seenKeys': ['https://example.com/news/1', 4],
              'topics': ['Linux', null],
              'language': 'it',
            },
            'news-2': 'junk feed',
            'news-3': 5,
          },
        }),
      );
      final loaded = await cache.load();
      expect(loaded.keys, ['news-1']);
      final feed = loaded['news-1']!;
      expect([for (final i in feed.items) i.title], ['Titolo 1', 'Titolo 3']);
      expect(feed.digest, isNull);
      expect(feed.seenKeys, {'https://example.com/news/1'});
      expect(feed.topics, ['Linux']);
      expect(feed.fetchedAt, DateTime.utc(2026, 10, 27, 10, 30));
    },
  );

  test(
    'a resolver that throws loads empty and saves nothing, without throwing',
    () async {
      final later = NewsCache(
        () async => throw StateError('no path_provider in unit tests'),
      );
      expect(await later.load(), isEmpty);
      await later.save({
        'news-1': NewsFeed(items: [item(1)]),
      });

      final now = NewsCache(() => throw StateError('thrown at once'));
      expect(await now.load(), isEmpty);
      await now.save({
        'news-1': NewsFeed(items: [item(1)]),
      });

      expect(dir.listSync(), isEmpty);
    },
  );

  test(
    'a write that fails is swallowed and leaves no temporary file',
    () async {
      // The cache's path is a folder: the rename over it fails.
      await Directory(file.path).create();
      final cache = NewsCache(() async => file);
      await cache.save({
        'news-1': NewsFeed(items: [item(1)]),
      });
      expect(leftovers(), isEmpty);
      expect(await cache.load(), isEmpty);
    },
  );

  test("two saves at once leave the second's content as valid JSON", () async {
    final cache = NewsCache(() async => file);
    final first = cache.save({
      'news-1': NewsFeed(items: [item(1)], topics: const ['Linux']),
    });
    final second = cache.save({
      'news-1': NewsFeed(items: [item(2)], topics: const ['Flutter']),
    });
    await Future.wait([first, second]);

    final raw = await file.readAsString();
    expect(() => jsonDecode(raw), returnsNormally);
    final loaded = await cache.load();
    expect(loaded['news-1']!.topics, ['Flutter']);
    expect([for (final i in loaded['news-1']!.items) i.title], ['Titolo 2']);
    expect(leftovers(), isEmpty);
  });

  test('saves asked during a write write only the latest, once', () async {
    final release = Completer<void>();
    var writes = 0;
    final cache = NewsCache(() async {
      writes++;
      if (writes == 1) await release.future;
      return file;
    });
    final inFlight = cache.save({
      'news-1': const NewsFeed(topics: ['uno']),
    });
    // Let the first write start: it now waits on its path.
    await Future<void>.delayed(Duration.zero);
    expect(writes, 1);
    final skipped = cache.save({
      'news-1': const NewsFeed(topics: ['due']),
    });
    final latest = cache.save({
      'news-1': const NewsFeed(topics: ['tre']),
    });
    release.complete();
    await Future.wait([inFlight, skipped, latest]);

    expect(writes, 2, reason: '«due» was replaced before its turn came');
    expect((await cache.load())['news-1']!.topics, ['tre']);
  });

  test('the digest key is the first 15 url keys in order', () {
    final items = [for (var i = 1; i <= 20; i++) item(i)];
    expect(newsDigestKeyOf(items).split('\n'), [
      for (var i = 1; i <= 15; i++) 'https://example.com/news/$i',
    ]);
    expect(newsItemsKey(items).split('\n'), hasLength(20));
    final few = items.take(3).toList();
    expect(newsDigestKeyOf(few), newsItemsKey(few));
    expect(
      newsItemsKey([
        item(1, url: 'https://Example.com/a/?utm_source=x'),
        item(2, url: 'https://example.com/b#top'),
      ]),
      'https://example.com/a\nhttps://example.com/b',
    );
    expect(newsItemsKey(const []), '');
  });
}
