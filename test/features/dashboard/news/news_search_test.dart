import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:brainiac_plus/features/dashboard/news/news_search.dart';
import 'package:flutter_test/flutter_test.dart';

/// Plain `test()`s on purpose: with a widget binding in the file every
/// HttpClient answers 400 and the `fetchLoopbackJson` test would never reach
/// its server.
void main() {
  String fixture(String name) =>
      File('test/features/dashboard/news/fixtures/$name').readAsStringSync();

  Map<String, Object?> hit(String url, Object? title, Object? date) => {
    'url': url,
    'title': title,
    'content': '',
    'engine': 'duckduckgo news',
    'engines': ['duckduckgo news'],
    'publishedDate': date,
  };

  String searxng(
    List<Map<String, Object?>> results, {
    List<List<Object?>> unresponsive = const [],
  }) => jsonEncode({'results': results, 'unresponsive_engines': unresponsive});

  const endpoint = 'http://127.0.0.1:8888';
  final now = DateTime.utc(2026, 10, 27);

  test('the query asks the dated engines in the chosen language', () {
    final uri = newsSearchUri(endpoint, 'AI locale', 'it');
    expect(uri.path, '/search');
    expect(uri.queryParameters, {
      'q': 'AI locale',
      'format': 'json',
      'engines': 'duckduckgo news,wikinews',
      'language': 'it',
    });
    expect(newsSearchUri(endpoint, 'AI locale', 'de').queryParameters, {
      'q': 'AI locale',
      'format': 'json',
      'engines': 'duckduckgo news,wikinews',
      'language': 'it',
    });
    expect(
      newsSearchUri(endpoint, 'Linux', 'en').queryParameters['language'],
      'en',
    );
    final slash = newsSearchUri('$endpoint/', 'Linux', 'it');
    expect(slash.path, '/search');
    expect(slash.port, 8888);
  });

  test('dates: naive is UTC, an offset is honoured, junk is null', () {
    final instant = DateTime.utc(2026, 10, 23, 9, 26, 40);
    expect(parseSearxngDate('2026-10-23T09:26:40'), instant);
    expect(parseSearxngDate('2026-10-23T09:26:40')!.isUtc, isTrue);
    expect(parseSearxngDate('2026-10-23T11:26:40+02:00'), instant);
    expect(parseSearxngDate('2026-10-23T09:26:40Z'), instant);
    expect(parseSearxngDate(null), isNull);
    expect(parseSearxngDate(''), isNull);
    expect(parseSearxngDate('ieri'), isNull);
    expect(parseSearxngDate(1761211600), isNull);
  });

  test('a naive time is UTC even where the local clock skips it', () {
    // 02:30 does not exist on the local clock on 2026-03-29 in Europe nor on
    // 2026-03-08 in the US: the instant must still be the UTC one, whatever
    // zone the machine is in.
    expect(
      parseSearxngDate('2026-03-29T02:30:00'),
      DateTime.utc(2026, 3, 29, 2, 30),
    );
    expect(
      parseSearxngDate('2026-03-08T02:30:00'),
      DateTime.utc(2026, 3, 8, 2, 30),
    );
    expect(
      parseSearxngDate('2026-03-29 02:30:00'),
      DateTime.utc(2026, 3, 29, 2, 30),
    );
    expect(
      parseSearxngDate('2026-03-29T02:30:00.250'),
      DateTime.utc(2026, 3, 29, 2, 30, 0, 250),
    );
    expect(parseSearxngDate('2026-03-29'), DateTime.utc(2026, 3, 29));
    expect(parseSearxngDate(' 2026-03-29T02:30:00 '), isNotNull);
    final gap = parseSearxngDate('2026-03-29T02:30:00')!;
    expect(gap.isUtc, isTrue);
    expect([gap.hour, gap.minute], [2, 30]);
    // A zone still wins over the rule for a naive time.
    expect(
      parseSearxngDate('2026-03-29T04:30:00+02:00'),
      DateTime.utc(2026, 3, 29, 2, 30),
    );
  });

  test('undated, private, old and empty results are dropped', () {
    final merged = parseNewsResults(
      fixture('searxng_news_merged.json'),
      topic: 'Linux',
      now: now,
    );
    expect(merged.items, isEmpty);
    expect(merged.ddgDown, isNull);

    final dated = parseNewsResults(
      fixture('searxng_news_ddg.json'),
      topic: 'AI locale',
      now: now,
    );
    expect(dated.items.map((i) => i.publishedAt), [
      DateTime.utc(2026, 10, 26, 7, 12),
      DateTime.utc(2026, 10, 25, 18, 40),
      DateTime.utc(2026, 10, 24, 8, 15),
      DateTime.utc(2026, 10, 23, 9, 26, 40),
    ]);
    expect(
      dated.items.map((i) => i.url),
      isNot(contains('https://it.wikinews.org/wiki/Esempio_vecchio')),
    );
    expect(dated.items.map((i) => i.source), [
      'news.example.org',
      'it.wikinews.org',
      'example.com',
      'example.net',
    ]);
    expect(dated.items.map((i) => i.topic).toSet(), {'AI locale'});
    expect(dated.ddgDown, isNull);

    final local = parseNewsResults(
      searxng([
        hit('http://192.168.1.4/x', 'Il router di casa', '2026-10-26T10:00'),
        hit('http://localhost/x', 'Una pagina locale', '2026-10-26T10:00'),
        hit('https://www.example.com/vuota', '  \n ', '2026-10-26T10:00'),
        hit('https://www.example.com/senza', null, '2026-10-26T10:00'),
        hit('ftp://example.com/file', 'Un file', '2026-10-26T10:00'),
        hit(
          'https://www.example.com/ok',
          ' Una  notizia\n vera ',
          '2026-10-26',
        ),
      ]),
      topic: 'Casa',
      now: now,
    );
    expect(local.items.map((i) => i.url), ['https://www.example.com/ok']);
    expect(local.items.single.title, 'Una notizia vera');
  });

  test('seven days old is kept, a second more is not', () {
    final parsed = parseNewsResults(
      searxng([
        hit(
          'https://www.example.com/limite',
          'Al limite',
          '2026-10-20T00:00:00',
        ),
        hit('https://www.example.com/oltre', 'Oltre', '2026-10-19T23:59:59'),
      ]),
      topic: 'Linux',
      now: now,
    );
    expect(parsed.items.map((i) => i.url), ['https://www.example.com/limite']);
  });

  test('a date more than a day ahead is junk, not the top story', () {
    expect(kNewsMaxAhead, const Duration(days: 1));
    final parsed = parseNewsResults(
      searxng([
        hit(
          'https://www.example.com/tra-ore',
          'Tra poche ore',
          '2026-10-27T03:00',
        ),
        hit(
          'https://www.example.com/limite',
          'Al limite',
          '2026-10-28T00:00:00',
        ),
        hit('https://www.example.com/oltre', 'Oltre', '2026-10-28T00:00:01'),
        hit(
          'https://www.example.com/futuro',
          'Dal futuro',
          '2030-01-01T00:00:00',
        ),
        hit('https://www.example.com/ieri', 'Ieri', '2026-10-26T10:00:00'),
      ]),
      topic: 'Linux',
      now: now,
    );
    expect(parsed.items.map((i) => i.url), [
      'https://www.example.com/limite',
      'https://www.example.com/tra-ore',
      'https://www.example.com/ieri',
    ]);
  });

  test('a topic keeps its ten newest, titles and reasons stay short', () {
    final parsed = parseNewsResults(
      searxng(
        [
          for (var i = 0; i < 14; i++)
            hit(
              'https://www.example.com/n$i',
              i == 13 ? 'à' * 300 : 'Notizia $i',
              DateTime.utc(2026, 10, 26, i).toIso8601String(),
            ),
        ],
        unresponsive: [
          ['wikinews', 'timeout'],
          ['duckduckgo news', 'Suspended: ${'x' * 200}'],
        ],
      ),
      topic: 'Linux',
      now: now,
    );
    expect(parsed.items, hasLength(kNewsPerTopic));
    expect(parsed.items.first.url, 'https://www.example.com/n13');
    expect(parsed.items.last.url, 'https://www.example.com/n4');
    expect(parsed.items.first.title.runes.length, lessThanOrEqualTo(200));
    expect(parsed.items.first.title, startsWith('ààà'));
    expect(parsed.ddgDown, startsWith('Suspended: xxx'));
    expect(parsed.ddgDown!.length, lessThanOrEqualTo(80));
  });

  test('merge removes duplicates and keeps the newest first', () {
    NewsItem item(String url, String topic, DateTime at) => NewsItem(
      title: 'Titolo',
      url: url,
      source: 'example.com',
      publishedAt: at,
      topic: topic,
    );
    final merged = mergeNews([
      [
        item(
          'https://www.example.com/storia?utm_source=a#top',
          'Flutter',
          DateTime.utc(2026, 10, 24),
        ),
        item(
          'https://www.example.com/vecchia',
          'Flutter',
          DateTime.utc(2026, 10, 21),
        ),
      ],
      [
        item(
          'https://www.example.com/storia',
          'Linux',
          DateTime.utc(2026, 10, 24),
        ),
        item(
          'https://www.example.com/nuova',
          'Linux',
          DateTime.utc(2026, 10, 26),
        ),
      ],
    ]);
    expect(merged.map((i) => i.url), [
      'https://www.example.com/nuova',
      'https://www.example.com/storia?utm_source=a#top',
      'https://www.example.com/vecchia',
    ]);
    expect(merged[1].topic, 'Flutter');
    expect(
      newsUrlKey(
        'HTTPS://WWW.Example.COM/Storia/?utm_medium=x&id=7&UTM_campaign=y#top',
      ),
      'https://www.example.com/Storia?id=7',
    );
    expect(
      newsUrlKey('https://www.example.com/storia?utm_source=a#top'),
      newsUrlKey('https://www.example.com/storia/'),
    );

    final forty = [
      for (var i = 0; i < 40; i++)
        item(
          'https://www.example.com/n$i',
          'Flutter',
          DateTime.utc(2026, 10, 20).add(Duration(hours: i)),
        ),
    ];
    final capped = mergeNews([forty]);
    expect(capped, hasLength(kNewsCap));
    expect(capped.first.url, 'https://www.example.com/n39');
    expect(capped.last.url, 'https://www.example.com/n10');
  });

  test('a news item survives its JSON, junk does not', () {
    final item = NewsItem(
      title: 'Perché i modelli locali',
      url: 'https://www.example.com/perche',
      source: 'example.com',
      publishedAt: DateTime.utc(2026, 10, 23, 9, 26, 40),
      topic: 'AI locale',
    );
    final back = NewsItem.tryFromJson(jsonDecode(jsonEncode(item.toJson())))!;
    expect(back.title, item.title);
    expect(back.url, item.url);
    expect(back.source, item.source);
    expect(back.topic, item.topic);
    expect(back.publishedAt, item.publishedAt);
    expect(back.publishedAt.isUtc, isTrue);

    final json = item.toJson();
    expect(NewsItem.tryFromJson(null), isNull);
    expect(NewsItem.tryFromJson('notizia'), isNull);
    expect(NewsItem.tryFromJson({...json, 'publishedAt': 'ieri'}), isNull);
    expect(
      NewsItem.tryFromJson({...json, 'url': 'http://localhost/x'}),
      isNull,
    );
    expect(NewsItem.tryFromJson({...json, 'title': 3}), isNull);
    expect(NewsItem.tryFromJson({...json, 'title': ''}), isNull);
    expect(NewsItem.tryFromJson({...json}..remove('topic')), isNull);
  });

  test('SearXNG off: every topic fails', () async {
    final asked = <String?>[];
    var inFlight = 0;
    var maxInFlight = 0;
    final search = NewsSearch(
      fetch: (uri) async {
        asked.add(uri.queryParameters['q']);
        inFlight++;
        maxInFlight = math.max(maxInFlight, inFlight);
        await Future<void>.delayed(Duration.zero);
        inFlight--;
        throw const SocketException('Connection refused');
      },
    );
    final result = await search.search(
      endpoint: endpoint,
      topics: const ['Flutter', 'AI locale', 'Linux'],
      language: 'it',
      now: now,
    );
    expect(result, isA<NewsSearxngOff>());
    expect(asked, ['Flutter', 'AI locale', 'Linux']);
    expect(maxInFlight, 1, reason: 'topics are asked one after the other');
  });

  test('a fetch that hangs past the timeout counts as off', () async {
    final search = NewsSearch(
      fetch: (_) => Completer<String>().future,
      timeout: const Duration(milliseconds: 20),
    );
    final result = await search.search(
      endpoint: endpoint,
      topics: const ['Flutter'],
      language: 'it',
      now: now,
    );
    expect(result, isA<NewsSearxngOff>());
  });

  test(
    'an answer that is not JSON fails its topic; no topic asks nothing',
    () async {
      var calls = 0;
      final search = NewsSearch(
        fetch: (_) async {
          calls++;
          return '<html>Forbidden</html>';
        },
      );
      Future<NewsSearchResult> run(List<String> topics) => search.search(
        endpoint: endpoint,
        topics: topics,
        language: 'it',
        now: now,
      );
      expect(await run(const ['Flutter']), isA<NewsSearxngOff>());
      expect(calls, 1);
      final none = await run(const []);
      expect(none, isA<NewsFound>());
      expect((none as NewsFound).items, isEmpty);
      expect(calls, 1);
    },
  );

  test('one topic failing does not hide the others', () async {
    final search = NewsSearch(
      fetch: (uri) async => switch (uri.queryParameters['q']) {
        'Flutter' => fixture('searxng_news_ddg.json'),
        'AI locale' => throw const HttpException('HTTP 502'),
        _ => searxng([
          hit(
            'https://www.example.org/kernel',
            'Il kernel 6.19 è uscito',
            '2026-10-26T20:00:00',
          ),
        ]),
      },
    );
    final result = await search.search(
      endpoint: endpoint,
      topics: const ['Flutter', 'AI locale', 'Linux'],
      language: 'it',
      now: now,
    );
    expect(result, isA<NewsFound>());
    final items = (result as NewsFound).items;
    expect(items, hasLength(5));
    expect(items.first.url, 'https://www.example.org/kernel');
    expect(items.first.topic, 'Linux');
    expect(items.map((i) => i.topic).toSet(), {'Flutter', 'Linux'});
  });

  test('a suspended DuckDuckGo News is not «nessuna notizia»', () async {
    Future<NewsSearchResult> run(Map<String, String Function()> answers) =>
        NewsSearch(
          fetch: (uri) async => answers[uri.queryParameters['q']]!(),
        ).search(
          endpoint: endpoint,
          topics: answers.keys.toList(),
          language: 'it',
          now: now,
        );
    String suspended() => fixture('searxng_news_suspended.json');
    String nothing() => fixture('searxng_news_merged.json');
    String off() => throw const SocketException('Connection refused');

    final down = await run({'Flutter': suspended, 'Linux': suspended});
    expect(
      down,
      isA<NewsEnginesDown>().having(
        (r) => r.reason,
        'reason',
        'Suspended: CAPTCHA',
      ),
    );
    // A topic that never answered says nothing about the engine.
    expect(
      await run({'Flutter': off, 'Linux': suspended}),
      isA<NewsEnginesDown>(),
    );
    // DuckDuckGo News answered somewhere and found nothing: that is «nessuna
    // notizia», not a suspended engine.
    final empty = await run({'Flutter': suspended, 'Linux': nothing});
    expect(empty, isA<NewsFound>());
    expect((empty as NewsFound).items, isEmpty);
  });

  test('a suspended engine with no reason still says so', () async {
    const noReason = 'motivo non indicato';
    for (final pair in <List<Object?>>[
      ['duckduckgo news'],
      ['duckduckgo news', null],
      ['duckduckgo news', ''],
      ['duckduckgo news', '  \n '],
      ['duckduckgo news', 7],
    ]) {
      final body = searxng(const [], unresponsive: [pair]);
      expect(
        parseNewsResults(body, topic: 'Linux', now: now).ddgDown,
        noReason,
        reason: '$pair',
      );
      expect(
        await NewsSearch(fetch: (_) async => body).search(
          endpoint: endpoint,
          topics: const ['Linux'],
          language: 'it',
          now: now,
        ),
        isA<NewsEnginesDown>().having((r) => r.reason, 'reason', noReason),
        reason: '$pair',
      );
    }
    // Other engines down say nothing about DuckDuckGo News.
    expect(
      parseNewsResults(
        searxng(
          const [],
          unresponsive: [
            ['wikinews'],
          ],
        ),
        topic: 'Linux',
        now: now,
      ).ddgDown,
      isNull,
    );
  });

  test('a non-loopback endpoint is never asked', () async {
    var calls = 0;
    final search = NewsSearch(
      fetch: (_) async {
        calls++;
        return fixture('searxng_news_ddg.json');
      },
    );
    for (final refused in [
      'http://192.168.1.2:8888',
      'https://127.0.0.1:8888',
      'http://user@127.0.0.1:8888',
      '',
    ]) {
      expect(
        await search.search(
          endpoint: refused,
          topics: const ['Flutter'],
          language: 'it',
          now: now,
        ),
        isA<NewsEndpointRefused>(),
        reason: refused,
      );
    }
    expect(calls, 0);
  });

  group('fetchLoopbackJson', () {
    late HttpServer server;
    var status = 200;
    String? redirectTo;

    setUp(() async {
      status = 200;
      redirectTo = null;
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((req) {
        final to = redirectTo;
        if (to != null) {
          req.response.redirect(Uri.parse(to));
          return;
        }
        req.response
          ..statusCode = status
          ..headers.contentType = ContentType.json
          ..write('{"query": "Perché"}');
        req.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    Uri url() =>
        Uri.parse('http://127.0.0.1:${server.port}/search?q=x&format=json');

    test(
      'fetchLoopbackJson: a 200 returns the body, a 503 throws HttpException',
      () async {
        expect(await fetchLoopbackJson(url()), '{"query": "Perché"}');
        status = 503;
        await expectLater(
          fetchLoopbackJson(url()),
          throwsA(isA<HttpException>()),
        );
      },
    );

    test('a redirect is never followed: a 30x is a non-200', () async {
      final witness = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => witness.close(force: true));
      var witnessHits = 0;
      witness.listen((req) {
        witnessHits++;
        req.response
          ..write('{"followed": true}')
          ..close();
      });
      redirectTo = 'http://127.0.0.1:${witness.port}/altrove';
      await expectLater(
        fetchLoopbackJson(url()),
        throwsA(
          isA<HttpException>().having(
            (e) => e.message,
            'message',
            contains('302'),
          ),
        ),
      );
      expect(witnessHits, 0, reason: 'the redirect target was asked');

      // Off this machine: never even a connection attempt (192.0.2.1 is
      // TEST-NET-1, it would only hang).
      redirectTo = 'http://192.0.2.1/';
      final started = DateTime.now();
      await expectLater(
        fetchLoopbackJson(url()),
        throwsA(isA<HttpException>()),
      );
      expect(
        DateTime.now().difference(started),
        lessThan(const Duration(seconds: 5)),
      );
    });

    test(
      'an address off this machine is refused without a connection',
      () async {
        await expectLater(
          fetchLoopbackJson(Uri.parse('http://192.0.2.1:8888/search')),
          throwsArgumentError,
        );
      },
    );
  });

  group('a server that never answers', () {
    late ServerSocket silent;
    late Completer<void> closedByClient;
    var accepted = 0;

    setUp(() async {
      accepted = 0;
      closedByClient = Completer<void>();
      silent = await ServerSocket.bind('127.0.0.1', 0);
      silent.listen((socket) {
        accepted++;
        void gone() {
          if (!closedByClient.isCompleted) closedByClient.complete();
        }

        // Reads the request, never answers; a destroyed client socket shows
        // as an end of stream or as a reset.
        socket.listen((_) {}, onDone: gone, onError: (_) => gone());
      });
    });
    tearDown(() => silent.close());

    String address() => 'http://127.0.0.1:${silent.port}';

    test(
      'the call throws at its own deadline and drops the connection',
      () async {
        final started = DateTime.now();
        await expectLater(
          fetchLoopbackJson(
            Uri.parse('${address()}/search?q=x'),
            deadline: const Duration(milliseconds: 300),
          ),
          throwsA(isA<TimeoutException>()),
        );
        expect(
          DateTime.now().difference(started),
          lessThan(const Duration(seconds: 5)),
          reason: 'one deadline for the whole call',
        );
        expect(accepted, 1);
        await closedByClient.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () => fail('the server still sees the connection open'),
        );
      },
    );

    test('a topic dropped at the search timeout holds no connection', () async {
      final result =
          await NewsSearch(timeout: const Duration(milliseconds: 300)).search(
            endpoint: address(),
            topics: const ['Flutter', 'Linux'],
            language: 'it',
            now: now,
          );
      expect(result, isA<NewsSearxngOff>());
      expect(accepted, 2);
      await closedByClient.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => fail('the server still sees the connection open'),
      );
    });
  });
}
