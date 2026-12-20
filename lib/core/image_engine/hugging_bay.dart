/// The Hugging Bay client of the image engine (spec
/// 2026-11-23-image-engine-deck, §16): an index of open models with an
/// anonymous API, read only to discover and rank them by downloads. Never
/// its mirror, never `/api/fit/batch`, never a key.
///
/// Pure Dart: the transport is given ([HubGet], the one of `hf_hub.dart`).
/// One GET of [HuggingBayClient.base] per search, never a redirect followed,
/// a body of at most [HfHubClient.maxBodyBytes]. Nothing about the machine
/// goes out. No method throws: a Hugging Bay that does not answer is a null.
library;

import 'dart:convert';

import 'hf_hub.dart';

/// The tasks of Hugging Bay the engine asks about.
const hbTasks = [
  'text-to-image',
  'image-to-image',
  'text-to-video',
  'image-to-video',
  'text-to-audio',
  'image-to-3d',
];

/// One model of a search reply.
class HbArtifact {
  const HbArtifact({
    required this.repo,
    this.task,
    this.license,
    this.downloads = 0,
    this.stars = 0,
    this.gated = false,
    this.repoBytes,
  });

  /// «owner/name» of the Hugging Face repository.
  final String repo;
  final String? task;
  final String? license;
  final int downloads;

  /// Missing in most rows: 0.
  final int stars;

  /// `upstreamAccess == 'gated'`.
  final bool gated;
  final int? repoBytes;
}

class HuggingBayClient {
  HuggingBayClient({
    required HubGet get,
    this.timeout = const Duration(seconds: 10),
  }) : _get = get;

  final HubGet _get;
  final Duration timeout;

  static final base = Uri.https('huggingbay.xyz', '/api/v1/search');

  static final _repoId = RegExp(r'^\w[\w.-]*/\w[\w.-]*$');

  /// The models of [task] by downloads, at most [limit]. Null when Hugging
  /// Bay does not answer with a search reply.
  Future<List<HbArtifact>?> search({
    required String task,
    int limit = 20,
  }) async {
    final url = base.replace(
      queryParameters: {
        'q': task,
        'task': task,
        'sort': 'downloads',
        'limit': '$limit',
      },
    );
    final HubReply reply;
    try {
      reply = await _get(url, timeout).timeout(timeout);
    } catch (_) {
      return null;
    }
    if (reply.status != 200 || _overCap(reply.body)) return null;
    final decoded = _decode(reply.body);
    if (decoded is! Map || decoded['rows'] is! List) return null;
    return parseSearch(reply.body);
  }

  /// The rows of a search reply; a row without an «owner/name» `repo` is
  /// skipped. Empty when the body is no search reply.
  static List<HbArtifact> parseSearch(String body) {
    final decoded = _decode(body);
    if (decoded is! Map) return const [];
    final rows = decoded['rows'];
    if (rows is! List) return const [];
    return [for (final row in rows) ?_artifactOf(row)];
  }

  static Object? _decode(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  static bool _overCap(String body) {
    const max = HfHubClient.maxBodyBytes;
    if (body.length > max) return true;
    if (body.length * 3 <= max) return false;
    return utf8.encode(body).length > max;
  }

  static HbArtifact? _artifactOf(Object? row) {
    if (row is! Map) return null;
    final repo = row['repo'];
    if (repo is! String || !_repoId.hasMatch(repo)) return null;
    final task = row['task'];
    final license = row['license'];
    final bytes = row['repoBytes'];
    return HbArtifact(
      repo: repo,
      task: task is String && task.isNotEmpty ? task : null,
      license: license is String && license.isNotEmpty ? license : null,
      downloads: _int(row['downloadCount']),
      stars: _int(row['stars']),
      gated: row['upstreamAccess'] == 'gated',
      repoBytes: bytes is int && bytes >= 0 ? bytes : null,
    );
  }

  static int _int(Object? v) => v is int ? v : 0;
}
