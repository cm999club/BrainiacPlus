import 'package:brainiac_plus/features/ai_assistant/research/web_tools.dart';
import 'package:brainiac_plus/features/ai_assistant/services/web_search_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the search tool names the provider that answered', () async {
    final service = WebSearchService(
      searxngEndpoint: 'http://127.0.0.1:8888',
      fetcher: (_) async =>
          '{"results": [{"url": "https://a.dev", "title": "A", "content": "aa"}]}',
    );
    final text = await webSearchText('a', service);
    expect(text, startsWith('Search results for "a" (via searxng):'));
    expect(text, contains('• A\n  https://a.dev\n  aa'));
  });

  test('no results → empty string (the executor says "No results")', () async {
    final service = WebSearchService(
      fetcher: (_) async => throw Exception('x'),
    );
    expect(await webSearchText('a', service), isEmpty);
  });

  group('webSearcherFor reads the endpoint at each search', () {
    // Three hits end the chain at the first provider, so each search asks
    // exactly one host.
    const three =
        '{"results": ['
        '{"url": "https://a.dev", "title": "A", "content": "a"},'
        '{"url": "https://b.dev", "title": "B", "content": "b"},'
        '{"url": "https://c.dev", "title": "C", "content": "c"}]}';

    test('the value the getter yields at call time is the one asked', () async {
      var endpoint = 'http://127.0.0.1:8888';
      final asked = <String>[];
      final search = webSearcherFor(
        () => endpoint,
        fetcher: (uri) async {
          asked.add('${uri.host}:${uri.port}');
          return three;
        },
      );
      expect(await search('a'), contains('(via searxng)'));
      endpoint = 'http://localhost:9999';
      expect(await search('a'), contains('(via searxng)'));
      expect(asked, ['127.0.0.1:8888', 'localhost:9999']);
    });

    test(
      'a getter that yields null or a non-loopback address skips searxng',
      () async {
        final asked = <String>[];
        Future<String> run(String? Function() endpoint) => webSearcherFor(
          endpoint,
          fetcher: (uri) async {
            asked.add(uri.host);
            throw Exception('offline');
          },
        )('a');
        await run(() => null);
        await run(() => 'http://192.168.1.5:8888');
        expect(asked, isNot(contains('192.168.1.5')));
        expect(asked.toSet(), {
          'html.duckduckgo.com',
          'api.duckduckgo.com',
          'en.wikipedia.org',
        });
      },
    );
  });
}
