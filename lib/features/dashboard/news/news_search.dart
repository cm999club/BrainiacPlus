/// The news of the board come from the user's SearXNG alone, and only the
/// dated engines are asked. `categories=news` merges a DuckDuckGo News hit
/// into an undated Bing News record (the freshest ones, measured), and
/// `time_range` leaves only Bing: so the query names `duckduckgo news` and
/// `wikinews`, keeps the dated public links and cuts by age here. There is no
/// fallback to the open web: without dates the news can be neither ordered
/// nor told new.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/project_manifest.dart' show isLoopbackUrl;
import '../../ai_assistant/research/notebooklm_client.dart' show isPublicWebUrl;
import '../../ai_assistant/services/web_search_service.dart' show JsonFetcher;

/// The oldest a headline may be and still be news.
const Duration kNewsMaxAge = Duration(days: 7);

/// The furthest ahead of now a date may be and still be believed: a few hours
/// ahead is a clock or a zone slightly off, more is junk that would sit on top
/// of the feed.
const Duration kNewsMaxAhead = Duration(days: 1);

/// At most [kNewsCap] headlines on a tile, at most [kNewsPerTopic] per topic.
const int kNewsCap = 30, kNewsPerTopic = 10;

const _engines = 'duckduckgo news,wikinews';
const _ddgEngine = 'duckduckgo news';
const _maxTitle = 200;
const _maxReason = 80;
const _noReason = 'motivo non indicato';
const _loopbackDeadline = Duration(seconds: 12);

/// One headline: the title, link and date as SearXNG gave them, never as a
/// model wrote them.
class NewsItem {
  const NewsItem({
    required this.title,
    required this.url,
    required this.source,
    required this.publishedAt,
    required this.topic,
  });

  final String title, url, source, topic;

  /// When it was published, in UTC.
  final DateTime publishedAt;

  Map<String, Object?> toJson() => {
    'title': title,
    'url': url,
    'source': source,
    'topic': topic,
    'publishedAt': publishedAt.toUtc().toIso8601String(),
  };

  /// The item [toJson] wrote, or null for anything else: a missing or empty
  /// field, a date that does not parse, a link off the public web.
  static NewsItem? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final title = json['title'];
    final url = json['url'];
    final source = json['source'];
    final topic = json['topic'];
    final publishedAt = parseSearxngDate(json['publishedAt']);
    if (title is! String || title.isEmpty) return null;
    if (url is! String || !isPublicWebUrl(url)) return null;
    if (source is! String || topic is! String || publishedAt == null) {
      return null;
    }
    return NewsItem(
      title: title,
      url: url,
      source: source,
      publishedAt: publishedAt,
      topic: topic,
    );
  }
}

/// What one search of every topic came to.
sealed class NewsSearchResult {}

/// The headlines found, newest first; empty when the engines answered and
/// nothing dated is recent enough.
final class NewsFound extends NewsSearchResult {
  NewsFound(this.items);
  final List<NewsItem> items;
}

/// No topic got an answer: SearXNG is off, slow or broken.
final class NewsSearxngOff extends NewsSearchResult {}

/// The endpoint in the settings is not on the loopback, so it was not asked.
final class NewsEndpointRefused extends NewsSearchResult {}

/// Nothing found, and DuckDuckGo News was down in every topic that answered.
final class NewsEnginesDown extends NewsSearchResult {
  NewsEnginesDown(this.reason);

  /// SearXNG's own words, e.g. `Suspended: CAPTCHA`; at most 80 characters,
  /// `motivo non indicato` when it gave none. Never empty.
  final String reason;
}

/// `<endpoint>/search` for [topic] on the dated engines, in Italian unless
/// [language] is `en`.
Uri newsSearchUri(String endpoint, String topic, String language) {
  var base = endpoint.trim();
  while (base.endsWith('/')) {
    base = base.substring(0, base.length - 1);
  }
  return Uri.parse('$base/search').replace(
    queryParameters: {
      'q': topic.trim(),
      'format': 'json',
      'engines': _engines,
      'language': language.trim().toLowerCase() == 'en' ? 'en' : 'it',
    },
  );
}

/// A `publishedDate` of SearXNG in UTC. A naive time is UTC (the container's
/// zone); one with `Z` or an offset is converted. Anything else is null.
DateTime? parseSearxngDate(Object? raw) {
  if (raw is! String) return null;
  final text = raw.trim();
  final parsed = DateTime.tryParse(text);
  if (parsed == null) return null;
  // Dart reads a time with a zone as UTC already.
  if (parsed.isUtc) return parsed;
  // A naive time is read as local, and a local time the clock skips (the
  // spring-forward hour) comes out an hour off, so it is parsed again with
  // the zone it has: UTC. A bare date takes a midnight to carry the `Z`.
  return DateTime.tryParse('${text}Z') ??
      DateTime.tryParse('${text}T00:00:00Z');
}

/// The headlines of one SearXNG answer for [topic]: a non-empty title, a
/// public web link, a date no older than [kNewsMaxAge] before [now] and no
/// further than [kNewsMaxAhead] after it; a story listed twice counts once, at
/// most [kNewsPerTopic], newest first. [ddgDown] is SearXNG's reason when it
/// lists DuckDuckGo News among the engines that did not answer, never empty
/// (`motivo non indicato` when it gave none).
///
/// Junk entries are skipped; a body that is not a JSON object throws a
/// [FormatException], so a search counts it as a topic that failed.
({List<NewsItem> items, String? ddgDown}) parseNewsResults(
  String json, {
  required String topic,
  required DateTime now,
}) {
  final decoded = jsonDecode(json);
  if (decoded is! Map) {
    throw const FormatException('a SearXNG answer is a JSON object');
  }
  final items = <NewsItem>[];
  final results = decoded['results'];
  if (results is List) {
    for (final entry in results) {
      final item = _newsItem(entry, topic: topic, now: now.toUtc());
      if (item != null) items.add(item);
    }
  }
  return (
    items: mergeNews([items]).take(kNewsPerTopic).toList(),
    ddgDown: _ddgDown(decoded['unresponsive_engines']),
  );
}

NewsItem? _newsItem(
  Object? entry, {
  required String topic,
  required DateTime now,
}) {
  if (entry is! Map) return null;
  final rawTitle = entry['title'];
  final rawUrl = entry['url'];
  if (rawTitle is! String || rawUrl is! String) return null;
  final title = _short(rawTitle, _maxTitle);
  final url = rawUrl.trim();
  if (title.isEmpty || !isPublicWebUrl(url)) return null;
  final publishedAt = parseSearxngDate(entry['publishedDate']);
  if (publishedAt == null ||
      now.difference(publishedAt) > kNewsMaxAge ||
      publishedAt.difference(now) > kNewsMaxAhead) {
    return null;
  }
  var source = Uri.parse(url).host.toLowerCase();
  if (source.startsWith('www.')) source = source.substring(4);
  return NewsItem(
    title: title,
    url: url,
    source: source,
    publishedAt: publishedAt,
    topic: topic,
  );
}

/// The reason SearXNG gives for DuckDuckGo News in `unresponsive_engines`
/// (a list of `[engine, reason]` pairs), or null when it is not listed. A
/// missing, blank or non-text reason reads [_noReason]: an engine that is down
/// is always said with a reason.
String? _ddgDown(Object? unresponsive) {
  if (unresponsive is! List) return null;
  for (final pair in unresponsive) {
    if (pair is List && pair.isNotEmpty && pair.first == _ddgEngine) {
      final reason = pair.length > 1 ? pair[1] : null;
      final text = reason is String ? _short(reason, _maxReason) : '';
      return text.isEmpty ? _noReason : text;
    }
  }
  return null;
}

/// [text] on one line, whitespace collapsed, cut to [max] characters with an
/// ellipsis.
String _short(String text, int max) {
  final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final runes = line.runes;
  if (runes.length <= max) return line;
  return '${String.fromCharCodes(runes.take(max - 1)).trimRight()}…';
}

/// The identity of a link: the same story shared with tracking parameters, a
/// fragment, a trailing slash or a capitalised host is the same key.
String newsUrlKey(String url) {
  final trimmed = url.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasAuthority) return trimmed;
  final query = uri.query
      .split('&')
      .where((p) => p.isNotEmpty && !p.toLowerCase().startsWith('utm_'))
      .join('&');
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  final port = uri.hasPort ? ':${uri.port}' : '';
  return '${uri.scheme.toLowerCase()}://${uri.host.toLowerCase()}$port$path'
      '${query.isEmpty ? '' : '?$query'}';
}

/// The headlines of every topic as one list: a story found twice keeps its
/// first topic, newest first, at most [kNewsCap].
List<NewsItem> mergeNews(Iterable<List<NewsItem>> perTopic) {
  final seen = <String>{};
  final unique = <NewsItem>[
    for (final items in perTopic)
      for (final item in items)
        if (seen.add(newsUrlKey(item.url))) item,
  ];
  // List.sort is not stable: the position breaks ties between equal dates.
  final order = List<int>.generate(unique.length, (i) => i)
    ..sort((a, b) {
      final byDate = unique[b].publishedAt.compareTo(unique[a].publishedAt);
      return byDate != 0 ? byDate : a.compareTo(b);
    });
  return [for (final i in order.take(kNewsCap)) unique[i]];
}

/// `GET` [url] on the loopback and the body, read as UTF-8. No proxy (one of
/// the environment has nothing to do with a local container) and no redirect
/// (a `30x` could lead off this machine, so it is a non-200 like the rest);
/// a status other than 200 throws an [HttpException]. One [deadline] covers
/// the whole call, connection, headers and body: when it passes the client is
/// closed by force, so no socket outlives the call, and a [TimeoutException]
/// is thrown. Any other address is an [ArgumentError], without a connection.
Future<String> fetchLoopbackJson(
  Uri url, {
  Duration deadline = _loopbackDeadline,
}) async {
  if (!isLoopbackUrl(url.toString())) {
    throw ArgumentError.value(url, 'url', 'only the loopback is asked');
  }
  final client = HttpClient()..findProxy = ((_) => 'DIRECT');
  try {
    return await _getBody(client, url).timeout(
      deadline,
      onTimeout: () {
        client.close(force: true);
        throw TimeoutException('the loopback did not answer in time', deadline);
      },
    );
  } finally {
    client.close(force: true);
  }
}

Future<String> _getBody(HttpClient client, Uri url) async {
  final request = await client.getUrl(url);
  request.followRedirects = false;
  final response = await request.close();
  if (response.statusCode != 200) {
    await response.drain<void>();
    throw HttpException('HTTP ${response.statusCode}', uri: url);
  }
  return response.transform(utf8.decoder).join();
}

/// Asks the user's SearXNG for the news of a tile's topics.
class NewsSearch {
  NewsSearch({JsonFetcher? fetch, this.timeout = const Duration(seconds: 12)})
    : _fetch = fetch ?? ((url) => fetchLoopbackJson(url, deadline: timeout));

  final JsonFetcher _fetch;

  /// The longest one topic may take before it counts as failed. The default
  /// fetch has the same deadline and closes its connection when it passes, so
  /// a topic dropped here holds no socket while the next one opens.
  final Duration timeout;

  /// Every topic, one after the other (one SearXNG, no burst). A topic whose
  /// fetch or answer fails is skipped; when every topic fails SearXNG is off.
  /// No topic at all finds nothing. An endpoint off the loopback is never
  /// asked.
  Future<NewsSearchResult> search({
    required String endpoint,
    required List<String> topics,
    required String language,
    required DateTime now,
  }) async {
    if (!isLoopbackUrl(endpoint.trim())) return NewsEndpointRefused();
    final perTopic = <List<NewsItem>>[];
    final ddgDown = <String?>[];
    for (final topic in topics) {
      try {
        final body = await _fetch(
          newsSearchUri(endpoint, topic, language),
        ).timeout(timeout);
        final parsed = parseNewsResults(body, topic: topic, now: now);
        perTopic.add(parsed.items);
        ddgDown.add(parsed.ddgDown);
      } catch (_) {
        // This topic got no answer; the others still count.
      }
    }
    if (topics.isNotEmpty && perTopic.isEmpty) return NewsSearxngOff();
    final items = mergeNews(perTopic);
    if (items.isEmpty &&
        ddgDown.isNotEmpty &&
        ddgDown.every((reason) => reason != null)) {
      return NewsEnginesDown(ddgDown.first!);
    }
    return NewsFound(items);
  }
}

final newsSearchProvider = Provider<NewsSearch>((ref) => NewsSearch());
