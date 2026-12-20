import 'dart:convert';
import 'dart:io';

import 'package:html/parser.dart' as html_parser;

import '../../../core/services/project_manifest.dart' show isLoopbackUrl;
import '../research/web_fetch.dart' show webUserAgent;

/// One web search hit fed back to the agent so it can decide what to `fetch`
/// and read in full.
class SearchResult {
  final String title;
  final String url;
  final String snippet;

  /// Which provider found it ('searxng', 'ddg', 'ddg-instant', 'wikipedia');
  /// empty when unknown.
  final String provider;

  const SearchResult({
    required this.title,
    required this.url,
    this.snippet = '',
    this.provider = '',
  });
}

/// Gives the agent a way to *find* pages, not just fetch known ones — the
/// missing half of "more internet". A chain of providers, best first, that
/// stops at the first one that gives [enoughResults]:
///
/// - the user's SearXNG on loopback (a real metasearch; skipped when no
///   endpoint is configured or when it is not a loopback address),
/// - DuckDuckGo's no-JS HTML page (real web results, no key), and
/// - the keyless instant-answer pair: DuckDuckGo Instant Answer (abstracts)
///   plus Wikipedia opensearch (encyclopedic hits), kept as ONE step.
///
/// The HTTP calls are injectable and the response parsers are pure, so the
/// chain and the parsing — the only real logic — are unit tested against
/// captured payloads without hitting the network. The agent typically
/// searches, then `fetch`es the most promising result URL.
typedef JsonFetcher = Future<String> Function(Uri url);

class WebSearchService {
  final JsonFetcher _fetch;
  final Duration timeout;

  /// The user's SearXNG, e.g. [defaultSearxngEndpoint]. Null, empty or
  /// anything but plain http on the loopback ([isLoopbackUrl]) skips that
  /// step: a query never leaves the machine through this setting.
  final String? searxngEndpoint;

  /// Where the SearXNG container of `~/ai/compose/search.yml` listens.
  static const defaultSearxngEndpoint = 'http://127.0.0.1:8888';

  /// Results at which a provider's answer is good enough to stop the chain.
  static const enoughResults = 3;

  WebSearchService({
    JsonFetcher? fetcher,
    this.timeout = const Duration(seconds: 12),
    this.searxngEndpoint,
  }) : _fetch = fetcher ?? _httpGetJson;

  /// Runs [query] down the provider chain and returns merged results, best
  /// first, capped at [limit]. Never throws: a provider that errors
  /// contributes nothing rather than failing the whole search.
  Future<List<SearchResult>> search(String query, {int limit = 6}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final results = <SearchResult>[];
    for (final step in _chain(q, limit)) {
      try {
        results.addAll(await step());
      } catch (_) {
        // provider unavailable — the next one tries
      }
      if (_dedupeByUrl(results).length >= enoughResults) break;
    }
    return _dedupeByUrl(results).take(limit).toList();
  }

  /// Providers in order of quality: the user's SearXNG on loopback, then
  /// DuckDuckGo's HTML page, then the keyless instant-answer pair. Each step
  /// bounds its own fetches by [timeout]: one outer bound over the pair would
  /// throw away an abstract that arrived while Wikipedia was still hanging.
  List<Future<List<SearchResult>> Function()> _chain(String q, int limit) {
    final encoded = Uri.encodeQueryComponent(q);
    final endpoint = searxngEndpoint?.trim() ?? '';
    return [
      if (isLoopbackUrl(endpoint))
        () async => parseSearxng(
          await _fetch(
            Uri.parse(
              '${_noTrailingSlash(endpoint)}/search?q=$encoded&format=json',
            ),
          ).timeout(timeout),
        ),
      () async => parseDuckDuckGoHtml(
        await _fetch(
          Uri.parse('https://html.duckduckgo.com/html/?q=$encoded'),
        ).timeout(timeout),
      ),
      () => _instantAnswers(encoded, limit),
    ];
  }

  /// Today's pair, kept as one step: an abstract plus encyclopedic hits.
  Future<List<SearchResult>> _instantAnswers(String encoded, int limit) async {
    final out = <SearchResult>[];
    try {
      out.addAll(
        parseDuckDuckGo(
          await _fetch(
            Uri.parse(
              'https://api.duckduckgo.com/?q=$encoded'
              '&format=json&no_html=1&no_redirect=1',
            ),
          ).timeout(timeout),
        ),
      );
    } catch (_) {
      // provider unavailable — Wikipedia still answers
    }
    try {
      out.addAll(
        parseWikipediaOpenSearch(
          await _fetch(
            Uri.parse(
              'https://en.wikipedia.org/w/api.php?action=opensearch'
              '&search=$encoded&limit=$limit&format=json',
            ),
          ).timeout(timeout),
        ),
      );
    } catch (_) {
      // provider unavailable
    }
    return out;
  }

  static String _noTrailingSlash(String s) =>
      s.endsWith('/') ? s.substring(0, s.length - 1) : s;

  /// SearXNG's JSON API: `{"results": [{"url", "title", "content"}]}`.
  static List<SearchResult> parseSearxng(String jsonText) {
    Object? decoded;
    try {
      decoded = jsonDecode(jsonText);
    } catch (_) {
      return const [];
    }
    if (decoded is! Map || decoded['results'] is! List) return const [];
    return [
      for (final r in decoded['results'] as List)
        if (r is Map && (r['url']?.toString() ?? '').startsWith('http'))
          SearchResult(
            title: r['title']?.toString() ?? r['url'].toString(),
            url: r['url'].toString(),
            snippet: r['content']?.toString() ?? '',
            provider: 'searxng',
          ),
    ];
  }

  /// DuckDuckGo's no-JS results page. Result links go through a redirect
  /// whose `uddg` parameter is the real address; ads are skipped.
  static List<SearchResult> parseDuckDuckGoHtml(String htmlText) {
    final out = <SearchResult>[];
    final doc = html_parser.parse(htmlText);
    for (final r in doc.querySelectorAll('.result')) {
      if (r.classes.contains('result--ad')) continue;
      final a = r.querySelector('a.result__a');
      if (a == null) continue;
      final url = _ddgTarget(a.attributes['href'] ?? '');
      if (url == null) continue;
      out.add(
        SearchResult(
          title: a.text.trim(),
          url: url,
          snippet: r.querySelector('.result__snippet')?.text.trim() ?? '',
          provider: 'ddg',
        ),
      );
    }
    return out;
  }

  static String? _ddgTarget(String href) {
    final h = href.startsWith('//') ? 'https:$href' : href;
    final u = Uri.tryParse(h);
    if (u == null) return null;
    final target = u.queryParameters['uddg'] ?? h;
    final t = Uri.tryParse(target);
    if (t == null || (t.scheme != 'http' && t.scheme != 'https')) return null;
    if (t.host.endsWith('duckduckgo.com')) return null;
    return target;
  }

  /// Parses DuckDuckGo's Instant Answer JSON: the top-level Abstract (when the
  /// query has a direct answer) plus any RelatedTopics that carry a URL.
  static List<SearchResult> parseDuckDuckGo(String jsonText) {
    final out = <SearchResult>[];
    Object? decoded;
    try {
      decoded = jsonDecode(jsonText);
    } catch (_) {
      return out;
    }
    if (decoded is! Map) return out;

    final abstractUrl = decoded['AbstractURL']?.toString() ?? '';
    final abstractText = decoded['AbstractText']?.toString() ?? '';
    final heading = decoded['Heading']?.toString() ?? '';
    if (abstractUrl.isNotEmpty && abstractText.isNotEmpty) {
      out.add(
        SearchResult(
          title: heading.isNotEmpty ? heading : abstractUrl,
          url: abstractUrl,
          snippet: abstractText,
          provider: 'ddg-instant',
        ),
      );
    }

    final related = decoded['RelatedTopics'];
    if (related is List) {
      for (final t in related) {
        if (t is! Map) continue;
        final url = t['FirstURL']?.toString() ?? '';
        final text = t['Text']?.toString() ?? '';
        if (url.isNotEmpty && text.isNotEmpty) {
          out.add(
            SearchResult(
              title: text,
              url: url,
              snippet: text,
              provider: 'ddg-instant',
            ),
          );
        }
      }
    }
    return out;
  }

  /// Parses Wikipedia's opensearch response, the shape
  /// `[query, [titles…], [descriptions…], [urls…]]`.
  static List<SearchResult> parseWikipediaOpenSearch(String jsonText) {
    final out = <SearchResult>[];
    Object? decoded;
    try {
      decoded = jsonDecode(jsonText);
    } catch (_) {
      return out;
    }
    if (decoded is! List || decoded.length < 4) return out;
    final titles = decoded[1];
    final descriptions = decoded[2];
    final urls = decoded[3];
    if (titles is! List || urls is! List) return out;
    for (var i = 0; i < titles.length && i < urls.length; i++) {
      final title = titles[i]?.toString() ?? '';
      final url = urls[i]?.toString() ?? '';
      final desc = (descriptions is List && i < descriptions.length)
          ? descriptions[i]?.toString() ?? ''
          : '';
      if (url.isNotEmpty) {
        out.add(
          SearchResult(
            title: title,
            url: url,
            snippet: desc,
            provider: 'wikipedia',
          ),
        );
      }
    }
    return out;
  }

  static List<SearchResult> _dedupeByUrl(List<SearchResult> results) {
    final seen = <String>{};
    final out = <SearchResult>[];
    for (final r in results) {
      if (seen.add(r.url)) out.add(r);
    }
    return out;
  }

  static Future<String> _httpGetJson(Uri url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..userAgent = webUserAgent;
    try {
      final req = await client.getUrl(url);
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode}', uri: url);
      }
      return await resp.transform(utf8.decoder).join();
    } finally {
      client.close(force: true);
    }
  }
}
