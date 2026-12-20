/// What each news tile last fetched, kept across restarts in
/// `news_cache.json` in the app's data folder: the headlines are on screen at
/// once, a feed fetched an hour ago is not fetched again, and a digest that
/// cost a GPU call is not asked twice.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/services/atomic_file.dart';
import 'news_search.dart';

/// The model's reading of a feed: up to three lines, and some headlines
/// rewritten. It holds no link, source or date: those come from the items it
/// was made from, which [key] names.
class NewsDigest {
  const NewsDigest({
    required this.key,
    required this.lines,
    required this.titles,
  });

  /// [newsDigestKeyOf] the items the model saw: the digest is shown only
  /// over the same items.
  final String key;

  /// The summary, at most three lines.
  final List<String> lines;

  /// 1-based index into the digested items → the rewritten title.
  final Map<int, String> titles;

  Map<String, Object?> toJson() => {
    'key': key,
    'lines': lines,
    'titles': {for (final e in titles.entries) '${e.key}': e.value},
  };

  /// The digest [toJson] wrote, or null when it is not one; a line or a
  /// title that is not text, or an index that is not a positive number, is
  /// skipped.
  static NewsDigest? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final key = json['key'];
    final lines = json['lines'];
    final titles = json['titles'];
    if (key is! String || lines is! List || titles is! Map) return null;
    final byIndex = <int, String>{};
    for (final e in titles.entries) {
      final index = e.key is String ? int.tryParse(e.key as String) : null;
      if (index != null && index >= 1 && e.value is String) {
        byIndex[index] = e.value as String;
      }
    }
    return NewsDigest(
      key: key,
      lines: [
        for (final line in lines)
          if (line is String) line,
      ],
      titles: byIndex,
    );
  }
}

/// One tile's news as last fetched.
class NewsFeed {
  const NewsFeed({
    this.fetchedAt,
    this.items = const [],
    this.digest,
    this.digestFailedKey,
    this.seenKeys,
    this.topics = const [],
    this.language = 'it',
  });

  /// When the search last answered, in UTC; null before the first fetch.
  final DateTime? fetchedAt;

  /// The headlines, newest first.
  final List<NewsItem> items;

  /// The last digest, of whatever items it names in its key.
  final NewsDigest? digest;

  /// The items key whose digest answered nothing usable: it is not asked
  /// again for those items.
  final String? digestFailedKey;

  /// The [newsUrlKey]s on the tile at the last look; null before the first
  /// fetch.
  final Set<String>? seenKeys;

  /// The topics and the language the items were fetched for.
  final List<String> topics;
  final String language;

  NewsFeed copyWith({
    DateTime? fetchedAt,
    List<NewsItem>? items,
    NewsDigest? digest,
    bool clearDigest = false,
    String? digestFailedKey,
    bool clearDigestFailedKey = false,
    Set<String>? seenKeys,
    List<String>? topics,
    String? language,
  }) => NewsFeed(
    fetchedAt: fetchedAt ?? this.fetchedAt,
    items: items ?? this.items,
    digest: clearDigest ? null : (digest ?? this.digest),
    digestFailedKey: clearDigestFailedKey
        ? null
        : (digestFailedKey ?? this.digestFailedKey),
    seenKeys: seenKeys ?? this.seenKeys,
    topics: topics ?? this.topics,
    language: language ?? this.language,
  );

  Map<String, Object?> toJson() => {
    'fetchedAt': fetchedAt?.toUtc().toIso8601String(),
    'items': [for (final item in items) item.toJson()],
    'digest': digest?.toJson(),
    'digestFailedKey': digestFailedKey,
    'seenKeys': seenKeys?.toList(),
    'topics': topics,
    'language': language,
  };

  /// The feed [toJson] wrote, or null when it is not an object. Inside it,
  /// what is junk is left out: an item that does not read, a digest that
  /// does not, a key or a topic that is not text.
  static NewsFeed? tryFromJson(Object? json) {
    if (json is! Map) return null;
    final fetchedAt = json['fetchedAt'];
    final items = json['items'];
    final failed = json['digestFailedKey'];
    final seen = json['seenKeys'];
    final topics = json['topics'];
    final language = json['language'];
    return NewsFeed(
      fetchedAt: fetchedAt is String
          ? DateTime.tryParse(fetchedAt)?.toUtc()
          : null,
      items: [
        if (items is List)
          for (final raw in items) ?NewsItem.tryFromJson(raw),
      ],
      digest: NewsDigest.tryFromJson(json['digest']),
      digestFailedKey: failed is String ? failed : null,
      seenKeys: seen is List ? {...seen.whereType<String>()} : null,
      topics: topics is List ? [...topics.whereType<String>()] : const [],
      language: language is String ? language : 'it',
    );
  }
}

/// The identity of a list of headlines: their [newsUrlKey]s, in order, one
/// per line.
String newsItemsKey(List<NewsItem> items) =>
    items.map((item) => newsUrlKey(item.url)).join('\n');

/// The newest headlines the digest model reads, at most.
const int kNewsDigestItems = 15;

/// The key of exactly what the model sees of [items]: the first
/// [kNewsDigestItems].
String newsDigestKeyOf(List<NewsItem> items) =>
    newsItemsKey(items.take(kNewsDigestItems).toList());

/// Reads and writes the feeds of every news tile, by tile id.
///
/// Every error is swallowed: a cache that cannot be read is empty, one that
/// cannot be written keeps the feeds for the session. The file is asked of
/// [_file] at each read and write, so a resolver that fails (no
/// path_provider in a unit test) costs nothing.
class NewsCache {
  NewsCache(this._file);

  final Future<File> Function() _file;

  /// The save chain: every write waits for the one before it.
  Future<void> _saving = Future<void>.value();

  /// The newest feeds not yet handed to a write; null when none is queued.
  Map<String, NewsFeed>? _unsaved;

  /// The feeds saved last, by tile id; empty when there is no cache or it
  /// does not read. A feed or an item that does not read is skipped.
  Future<Map<String, NewsFeed>> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return {};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return {};
      final feeds = decoded['feeds'];
      if (feeds is! Map) return {};
      return {
        for (final e in feeds.entries)
          if (e.key is String) e.key as String: ?NewsFeed.tryFromJson(e.value),
      };
    } catch (_) {
      return {};
    }
  }

  /// Writes [feeds] through [writeStringAtomic], one save at a time. A save
  /// asked while another waits for its turn merges into it: only the latest
  /// feeds are written. Completes once they have reached the disk or failed.
  Future<void> save(Map<String, NewsFeed> feeds) {
    final queued = _unsaved != null;
    _unsaved = Map.of(feeds);
    if (queued) return _saving;
    return _saving = _saving.then((_) {
      final next = _unsaved!;
      _unsaved = null;
      return _write(next);
    });
  }

  Future<void> _write(Map<String, NewsFeed> feeds) async {
    try {
      final json = jsonEncode({
        'feeds': {for (final e in feeds.entries) e.key: e.value.toJson()},
      });
      await writeStringAtomic(await _file(), json);
    } catch (_) {
      // The feeds stay in memory for the session; the next save tries again.
    }
  }
}

final newsCacheProvider = Provider<NewsCache>(
  (ref) => NewsCache(
    () async => File(
      '${(await getApplicationSupportDirectory()).path}/news_cache.json',
    ),
  ),
);
