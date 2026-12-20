import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/services/web_search_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseDuckDuckGo', () {
    test('extracts the abstract and related topics with URLs', () {
      const json = '''
      {
        "Heading": "Flutter",
        "AbstractText": "Flutter is an open-source UI toolkit.",
        "AbstractURL": "https://en.wikipedia.org/wiki/Flutter_(software)",
        "RelatedTopics": [
          {"FirstURL": "https://dart.dev", "Text": "Dart programming language"},
          {"Result": "no url here"}
        ]
      }
      ''';
      final r = WebSearchService.parseDuckDuckGo(json);
      expect(r.first.title, 'Flutter');
      expect(r.first.url, contains('wikipedia.org'));
      expect(r.first.snippet, contains('UI toolkit'));
      expect(r.any((x) => x.url == 'https://dart.dev'), isTrue);
      // The entry without a FirstURL is skipped.
      expect(r, hasLength(2));
    });

    test('empty instant-answer JSON yields no results, no throw', () {
      final r = WebSearchService.parseDuckDuckGo(
        '{"AbstractText":"","AbstractURL":"","RelatedTopics":[]}',
      );
      expect(r, isEmpty);
    });

    test('malformed JSON is handled gracefully', () {
      expect(WebSearchService.parseDuckDuckGo('not json'), isEmpty);
    });
  });

  group('parseWikipediaOpenSearch', () {
    test('maps the [query, titles, descriptions, urls] shape', () {
      const json =
          '["riverpod",["Riverpod","Riverdale"],["A state lib","A show"],'
          '["https://w/Riverpod","https://w/Riverdale"]]';
      final r = WebSearchService.parseWikipediaOpenSearch(json);
      expect(r, hasLength(2));
      expect(r.first.title, 'Riverpod');
      expect(r.first.url, 'https://w/Riverpod');
      expect(r.first.snippet, 'A state lib');
    });

    test('unexpected shape yields empty, not an exception', () {
      expect(WebSearchService.parseWikipediaOpenSearch('{}'), isEmpty);
      expect(WebSearchService.parseWikipediaOpenSearch('[1,2]'), isEmpty);
    });
  });

  group('search (merged, injected fetcher)', () {
    test('merges providers and dedupes by URL, capped at limit', () async {
      final service = WebSearchService(
        fetcher: (url) async {
          if (url.host.contains('duckduckgo')) {
            return '{"AbstractText":"x","AbstractURL":"https://dup",'
                '"Heading":"Dup","RelatedTopics":[]}';
          }
          // Wikipedia returns the same URL plus a fresh one.
          return '["q",["Dup","New"],["",""],["https://dup","https://new"]]';
        },
      );
      final r = await service.search('anything', limit: 5);
      final urls = r.map((e) => e.url).toList();
      expect(urls, contains('https://dup'));
      expect(urls, contains('https://new'));
      // https://dup appeared from both providers but is present once.
      expect(urls.where((u) => u == 'https://dup'), hasLength(1));
    });

    test('an empty query short-circuits to no results', () async {
      final service = WebSearchService(
        fetcher: (_) async => throw StateError('should not be called'),
      );
      expect(await service.search('   '), isEmpty);
    });

    test('a failing provider does not fail the whole search', () async {
      final service = WebSearchService(
        fetcher: (url) async {
          if (url.host.contains('duckduckgo')) throw Exception('down');
          return '["q",["Only"],[""],["https://only"]]';
        },
      );
      final r = await service.search('q');
      expect(r.single.url, 'https://only');
    });
  });

  group('chain', () {
    const searx =
        '{"results": ['
        '{"url": "https://riverpod.dev/docs", "title": "Riverpod docs", "content": "Getting started"},'
        '{"url": "https://pub.dev/packages/riverpod", "title": "riverpod", "content": "pkg"},'
        '{"url": "https://github.com/rrousselGit/riverpod", "title": "GitHub", "content": "repo"}]}';
    const ddgHtml =
        '<div class="result results_links"><a class="result__a" '
        'href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fdocs.flutter.dev%2Fstate&rut=x">State mgmt</a>'
        '<a class="result__snippet">Options for state</a></div>'
        '<div class="result result--ad"><a class="result__a" href="https://ads.example">Ad</a></div>';

    test('searxng answers first and stops the chain at 3 results', () async {
      final asked = <String>[];
      final service = WebSearchService(
        searxngEndpoint: 'http://127.0.0.1:8888',
        fetcher: (uri) async {
          asked.add(uri.host);
          return searx;
        },
      );
      final results = await service.search('riverpod');
      expect(results.map((r) => r.url), contains('https://riverpod.dev/docs'));
      expect(results.first.provider, 'searxng');
      expect(asked, ['127.0.0.1']);
    });

    test('searxng down → duckduckgo html, ads skipped, uddg decoded', () async {
      final service = WebSearchService(
        searxngEndpoint: 'http://127.0.0.1:8888',
        fetcher: (uri) async {
          if (uri.host == '127.0.0.1') throw const SocketException('refused');
          if (uri.host == 'html.duckduckgo.com') return ddgHtml;
          throw const SocketException('offline');
        },
      );
      final results = await service.search('flutter state');
      expect(results.single.url, 'https://docs.flutter.dev/state');
      expect(results.single.provider, 'ddg');
      expect(results.single.snippet, 'Options for state');
    });

    test('no endpoint configured skips searxng', () async {
      final asked = <String>[];
      final service = WebSearchService(
        fetcher: (uri) async {
          asked.add(uri.host);
          throw const SocketException('offline');
        },
      );
      expect(await service.search('x'), isEmpty);
      expect(asked, isNot(contains('127.0.0.1')));
    });

    test('a non-loopback endpoint is never asked', () async {
      for (final endpoint in [
        'http://192.168.1.5:8888',
        'http://0.0.0.0:8888',
        'https://searx.example.org',
        'http://127.0.0.1@evil.example:8888',
        'http://localhost.evil.example:8888',
      ]) {
        final asked = <String>[];
        final service = WebSearchService(
          searxngEndpoint: endpoint,
          fetcher: (uri) async {
            asked.add(uri.host);
            throw const SocketException('offline');
          },
        );
        expect(await service.search('x'), isEmpty, reason: endpoint);
        expect(
          asked,
          isNot(contains(Uri.parse(endpoint).host)),
          reason: endpoint,
        );
        // The chain starts at duckduckgo html, as if none were configured.
        expect(asked.first, 'html.duckduckgo.com', reason: endpoint);
      }
    });

    test('a loopback endpoint is asked, by address or by name', () async {
      for (final endpoint in [
        'http://127.0.0.1:8888',
        'http://localhost:8888',
      ]) {
        final asked = <String>[];
        final service = WebSearchService(
          searxngEndpoint: endpoint,
          fetcher: (uri) async {
            asked.add(uri.host);
            return searx;
          },
        );
        await service.search('riverpod');
        expect(asked, [Uri.parse(endpoint).host], reason: endpoint);
      }
    });

    test(
      'a searxng that never answers falls through to duckduckgo html',
      () async {
        final service = WebSearchService(
          searxngEndpoint: 'http://127.0.0.1:8888',
          timeout: const Duration(milliseconds: 100),
          fetcher: (uri) {
            if (uri.host == '127.0.0.1') return Completer<String>().future;
            if (uri.host == 'html.duckduckgo.com') return Future.value(ddgHtml);
            return Future.error(const SocketException('offline'));
          },
        );
        final results = await service.search('flutter state');
        expect(results.single.url, 'https://docs.flutter.dev/state');
        expect(results.single.provider, 'ddg');
      },
    );
  });

  group('chain details', () {
    test('a trailing slash on the endpoint does not double up', () async {
      final asked = <Uri>[];
      final service = WebSearchService(
        searxngEndpoint: ' http://127.0.0.1:8888/ ',
        fetcher: (uri) async {
          asked.add(uri);
          return '{"results": []}';
        },
      );
      await service.search('a b');
      expect(
        asked.first.toString(),
        'http://127.0.0.1:8888/search?q=a+b&format=json',
      );
    });

    test('a blank endpoint is the same as none', () async {
      final asked = <String>[];
      final service = WebSearchService(
        searxngEndpoint: '  ',
        fetcher: (uri) async {
          asked.add(uri.host);
          throw const SocketException('offline');
        },
      );
      await service.search('x');
      expect(asked, isNot(contains('127.0.0.1')));
      expect(asked.first, 'html.duckduckgo.com');
    });

    test('ddg html: a direct href is kept, duckduckgo itself is not', () {
      const page =
          '<div class="result"><a class="result__a" href="https://dart.dev/guides">Dart</a></div>'
          '<div class="result"><a class="result__a" href="/l/?kh=-1">Internal</a></div>'
          '<div class="result"><a class="result__a" href="https://duckduckgo.com/about">DDG</a></div>'
          '<div class="result"><span>no link</span></div>';
      final r = WebSearchService.parseDuckDuckGoHtml(page);
      expect(r.map((e) => e.url), ['https://dart.dev/guides']);
      expect(r.single.snippet, isEmpty);
    });

    test('an abstract that arrived is kept when Wikipedia hangs', () async {
      final service = WebSearchService(
        timeout: const Duration(milliseconds: 150),
        fetcher: (uri) {
          if (uri.host == 'api.duckduckgo.com') {
            return Future.value(
              '{"AbstractText":"x","AbstractURL":"https://kept",'
              '"Heading":"Kept","RelatedTopics":[]}',
            );
          }
          if (uri.host == 'en.wikipedia.org') {
            return Completer<String>().future; // never answers
          }
          return Future.error(const SocketException('offline'));
        },
      );
      final r = await service.search('q');
      expect(r.single.url, 'https://kept');
      expect(r.single.provider, 'ddg-instant');
    });

    test('providers are named on the parsers that feed the instant step', () {
      expect(
        WebSearchService.parseWikipediaOpenSearch(
          '["q",["A"],[""],["https://w/A"]]',
        ).single.provider,
        'wikipedia',
      );
      expect(
        WebSearchService.parseDuckDuckGo(
          '{"AbstractText":"x","AbstractURL":"https://u","Heading":"H",'
          '"RelatedTopics":[{"FirstURL":"https://v","Text":"V"}]}',
        ).map((e) => e.provider),
        ['ddg-instant', 'ddg-instant'],
      );
    });
  });

  test('parseSearxng tolerates junk', () {
    expect(WebSearchService.parseSearxng('not json'), isEmpty);
    expect(
      WebSearchService.parseSearxng('{"results": [{"title": "no url"}]}'),
      isEmpty,
    );
  });
}
