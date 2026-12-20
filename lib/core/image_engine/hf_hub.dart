/// The anonymous Hugging Face client of the image engine (spec
/// 2026-11-23-image-engine-deck, §12.5, §13.1 and §16): what a repository
/// is (downloads, likes, licence, `base_model`, gated), which files it has,
/// and a file pinned to a commit with its size and SHA-256 at the click on
/// «Scarica».
///
/// Pure Dart: the transport is given ([HubGet], [HubPostForm]; the
/// `dart:io` one is `io/hf_transport.dart`). The rules are here: only
/// `https://huggingface.co`, redirects followed by hand and only to that
/// same site, at most [HfHubClient.maxRedirects], every request within
/// [HfHubClient.timeout], bodies of at most [HfHubClient.maxBodyBytes]. A
/// request carries only the repository, revision and paths its call names:
/// nothing about the machine or its disk. No method throws: a Hugging Face
/// that does not answer is a null, or a refusal with its reason.
library;

import 'dart:convert';

/// One answer as the transport read it: its status, its body (read only
/// for a 200; empty otherwise) and its `Location` header as sent, which may
/// be relative.
typedef HubReply = ({int status, String body, String? location});

/// One GET of [url] within [timeout]. It never follows a redirect: a 3xx
/// comes back as it is, with its `Location`.
typedef HubGet = Future<HubReply> Function(Uri url, Duration timeout);

/// One POST of [form] to [url] within [timeout], url-encoded, one field per
/// pair in their order. It never follows a redirect either.
typedef HubPostForm =
    Future<HubReply> Function(
      Uri url,
      List<(String, String)> form,
      Duration timeout,
    );

/// A transport throws this for a body over [HfHubClient.maxBodyBytes]: it
/// is not read whole, and the reply does not count.
class HubBodyTooLarge implements Exception {
  const HubBodyTooLarge();

  @override
  String toString() => 'HubBodyTooLarge';
}

/// A repository as Hugging Face lists it, with the expand set of
/// [HfHubClient.expand].
class HfRepoSummary {
  const HfRepoSummary({
    required this.id,
    this.downloads = 0,
    this.likes = 0,
    this.trendingScore = 0,
    this.gated = false,
    this.private = false,
    this.license,
    this.baseModels = const [],
    this.pipelineTag,
    this.lastModified,
    this.tags = const {},
  });

  /// «owner/name», as Hugging Face writes it.
  final String id;

  /// Downloads of the last 30 days, as Hugging Face counts them.
  final int downloads;
  final int likes;
  final double trendingScore;

  /// Downloading needs an account (`gated` «auto» or «manual»).
  final bool gated;
  final bool private;

  /// The `license:` tag: «apache-2.0», «other». Null when there is none.
  final String? license;

  /// The `base_model:` tags as repository ids, relations such as
  /// `quantized:` or `finetune:` stripped, each once, in their order.
  final List<String> baseModels;

  /// «text-to-image»; null when the repository does not say.
  final String? pipelineTag;
  final DateTime? lastModified;

  /// Every tag as it is, `license:` and `base_model:` ones included.
  final Set<String> tags;
}

/// One file of a repository, as `tree` or `paths-info` describe it.
class HfFileInfo {
  const HfFileInfo({required this.path, required this.bytes, this.sha256});

  /// Its path inside the repository: «split_files/vae/ae.safetensors».
  final String path;
  final int bytes;

  /// The `lfs.oid`, when it is 64 lowercase hex digits; null for a file
  /// outside LFS, which Hugging Face gives no SHA-256 of.
  final String? sha256;
}

/// A file pinned to a commit at the click on «Scarica», or why not.
sealed class HfPin {
  const HfPin();
}

/// [file] of [repo] at [revision]: what `HfFileDownloader` needs.
final class HfPinned extends HfPin {
  const HfPinned(this.repo, this.revision, this.file);

  /// The canonical «owner/name»: after a rename, the new one.
  final String repo;

  /// The commit: 40 lowercase hex digits.
  final String revision;

  /// With its size and its SHA-256, never null here.
  final HfFileInfo file;
}

/// Nothing to download; [reason] is Italian and says why.
final class HfPinRefused extends HfPin {
  const HfPinRefused(this.reason);

  final String reason;
}

/// What came of one request: the body of a 200, or why there is none.
typedef _Answer = ({String? body, String? why});

/// The client. Each call asks Hugging Face anew: the caller keeps what it
/// needs (`~/.brainiac/image_engine/suggestions.json`, spec §12.5).
class HfHubClient {
  HfHubClient({
    required HubGet get,
    required HubPostForm post,
    this.timeout = const Duration(seconds: 10),
  }) : _get = get,
       _post = post;

  final HubGet _get;
  final HubPostForm _post;

  /// The longest one request may take, its redirects each on their own.
  final Duration timeout;

  /// The only site the client asks, and the only one it follows a
  /// redirect to.
  static const host = 'huggingface.co';

  static const maxBodyBytes = 4 * 1024 * 1024;
  static const maxRedirects = 3;

  /// The largest file [pin] lets through: 100 GiB.
  static const maxFileBytes = 100 * 1024 * 1024 * 1024;

  /// What `list` and `repo` ask Hugging Face to add to each repository.
  static const expand = [
    'downloads',
    'likes',
    'trendingScore',
    'gated',
    'private',
    'lastModified',
    'tags',
    'pipeline_tag',
  ];

  /// A gated repository, here and among the suggestions «Non adatti».
  static const gatedReason = 'Serve un account Hugging Face: la app non ne usa';

  static const _otherSite =
      'Hugging Face rimanda a un altro sito: non lo seguo';
  static const _tooManyRedirects =
      'Troppi rimandi da Hugging Face: non li seguo';
  static const _noAnswer = 'Hugging Face non risponde';
  static const _hidden = "Il repository non c'è o non è pubblico";
  static const _tooLong =
      'La risposta di Hugging Face supera 4 MB: non la leggo';
  static const _unreadable = 'La risposta di Hugging Face non si legge';
  static const _badAddress =
      'Indirizzo di Hugging Face non valido: non lo scarico';
  static const _private = 'Il repository non è pubblico';
  static const _notPinned = 'Hugging Face non ha dato una revisione fissa';
  static const _missing = "Il file non c'è su Hugging Face";
  static const _noSha = 'Il file non ha un hash SHA-256 su Hugging Face';
  static const _tooBig = 'Il file è più grande di 100 GB: non lo scarico';

  static const _redirects = {301, 302, 303, 307, 308};

  /// The redirects that keep a POST and its form.
  static const _postRedirects = {307, 308};

  static final _repoId = RegExp(r'^\w[\w.-]*/\w[\w.-]*$');
  static final _baseId = RegExp(r'^\w[\w.-]*(?:/\w[\w.-]*)?$');
  static final _hex40 = RegExp(r'^[0-9a-f]{40}$');
  static final _hex64 = RegExp(r'^[0-9a-f]{64}$');

  // ---- Requests --------------------------------------------------------------

  /// `api/models`: the repositories of [author] for [pipelineTag] matching
  /// [search], by [sort] (most first), at most [limit]. Null when Hugging
  /// Face does not answer with a list.
  Future<List<HfRepoSummary>?> list({
    String? author,
    String? pipelineTag,
    String? search,
    String sort = 'downloads',
    int limit = 50,
  }) async {
    final answer = await _ask(
      Uri(
        scheme: 'https',
        host: host,
        path: '/api/models',
        queryParameters: {
          'author': ?author,
          'pipeline_tag': ?pipelineTag,
          'search': ?search,
          'sort': sort,
          'limit': '$limit',
          'expand[]': expand,
        },
      ),
    );
    final body = answer.body;
    return body == null ? null : parseList(body);
  }

  /// The repository [id] («owner/name»), after a rename under its new name.
  /// Null for an id that is no «owner/name», or when Hugging Face does not
  /// answer with it.
  Future<HfRepoSummary?> repo(String id) async {
    if (!_isRepoId(id)) return null;
    final answer = await _ask(_api(id.split('/'), {'expand[]': expand}));
    final body = answer.body;
    return body == null ? null : parseRepo(body);
  }

  /// The files of [id] at [revision], in [folder] when given (not below
  /// it): the first page Hugging Face gives, which holds every file of a
  /// GGUF repository. Folders are not files and are left out.
  Future<List<HfFileInfo>?> tree(
    String id,
    String revision, {
    String? folder,
  }) async {
    if (!_isRepoId(id) ||
        !_isSegment(revision) ||
        (folder != null && !_isRepoPath(folder))) {
      return null;
    }
    final answer = await _ask(
      _api([
        ...id.split('/'),
        'tree',
        revision,
        if (folder != null) ...folder.split('/'),
      ]),
    );
    final body = answer.body;
    return body == null ? null : parseTree(body);
  }

  /// [paths] of [id] at [revision], by path; a path Hugging Face does not
  /// know is missing from the map. No request for no paths.
  Future<Map<String, HfFileInfo>?> pathsInfo(
    String id,
    String revision,
    List<String> paths,
  ) async {
    if (!_isRepoId(id) || !_isSegment(revision) || !paths.every(_isRepoPath)) {
      return null;
    }
    if (paths.isEmpty) return const {};
    final body = (await _askPathsInfo(id, revision, paths)).body;
    return body == null ? null : parsePathsInfo(body);
  }

  /// [path] of [repo] at [revision] (spec §13.1), pinned: the revision
  /// becomes its commit and the repository its canonical name, then
  /// `paths-info` at that commit gives the size and the SHA-256.
  ///
  /// Refused before any download: a gated or private repository, a
  /// revision that is no commit, a file without `lfs`, a file over
  /// [maxFileBytes], and whatever Hugging Face does not answer plainly.
  Future<HfPin> pin(String repo, String revision, String path) async {
    if (!_isRepoId(repo) || !_isSegment(revision) || !_isRepoPath(path)) {
      return const HfPinRefused(_badAddress);
    }
    final asked = await _ask(_api([...repo.split('/'), 'revision', revision]));
    final revisionBody = asked.body;
    if (revisionBody == null) return HfPinRefused(asked.why!);
    final info = parseRevision(revisionBody);
    if (info == null) return const HfPinRefused(_unreadable);
    if (info.gated) return const HfPinRefused(gatedReason);
    if (info.private) return const HfPinRefused(_private);
    if (!_hex40.hasMatch(info.sha)) return const HfPinRefused(_notPinned);

    final listed = await _askPathsInfo(info.id, info.sha, [path]);
    final filesBody = listed.body;
    if (filesBody == null) return HfPinRefused(listed.why!);
    final files = parsePathsInfo(filesBody);
    if (files == null) return const HfPinRefused(_unreadable);
    final file = files[path];
    if (file == null) return const HfPinRefused(_missing);
    if (file.sha256 == null) return const HfPinRefused(_noSha);
    if (file.bytes > maxFileBytes) return const HfPinRefused(_tooBig);
    return HfPinned(info.id, info.sha, file);
  }

  Future<_Answer> _askPathsInfo(
    String id,
    String revision,
    List<String> paths,
  ) => _ask(
    _api([...id.split('/'), 'paths-info', revision]),
    form: [for (final path in paths) ('paths', path)],
  );

  /// One request, following redirects on the same site, at most
  /// [maxRedirects]; a POST only through a 307 or a 308, which keep it.
  Future<_Answer> _ask(Uri url, {List<(String, String)>? form}) async {
    var at = url;
    for (var hops = 0; ; hops++) {
      final HubReply reply;
      try {
        reply =
            await (form == null ? _get(at, timeout) : _post(at, form, timeout))
                .timeout(timeout);
      } on HubBodyTooLarge {
        return (body: null, why: _tooLong);
      } catch (_) {
        return (body: null, why: _noAnswer);
      }
      final status = reply.status;
      if (_redirects.contains(status)) {
        final location = reply.location;
        if (location == null ||
            (form != null && !_postRedirects.contains(status))) {
          return (body: null, why: 'Hugging Face ha risposto $status');
        }
        final next = _sameSite(at, location);
        if (next == null) return (body: null, why: _otherSite);
        if (hops == maxRedirects) return (body: null, why: _tooManyRedirects);
        at = next;
        continue;
      }
      // Hugging Face says 401 to whoever has no account, for a private
      // repository and for one that does not exist alike.
      if (status == 401) return (body: null, why: _hidden);
      if (status != 200) {
        return (body: null, why: 'Hugging Face ha risposto $status');
      }
      if (_overCap(reply.body)) return (body: null, why: _tooLong);
      return (body: reply.body, why: null);
    }
  }

  /// [location] read against [from], when it stays on `https://`[host]
  /// (port 443, no credentials); null otherwise.
  static Uri? _sameSite(Uri from, String location) {
    final parsed = Uri.tryParse(location);
    if (parsed == null) return null;
    final next = from.resolveUri(parsed);
    if (next.scheme != 'https' ||
        next.host != host ||
        next.port != 443 ||
        next.userInfo.isNotEmpty) {
      return null;
    }
    return next;
  }

  /// `https://huggingface.co/api/models/<segments>`, each segment escaped
  /// on its own.
  static Uri _api(List<String> segments, [Map<String, Object>? query]) => Uri(
    scheme: 'https',
    host: host,
    pathSegments: ['api', 'models', ...segments],
    queryParameters: query,
  );

  /// Whether [body] holds more than [maxBodyBytes] bytes of UTF-8. A code
  /// unit takes one byte at least and three at most.
  static bool _overCap(String body) {
    if (body.length > maxBodyBytes) return true;
    if (body.length * 3 <= maxBodyBytes) return false;
    return utf8.encode(body).length > maxBodyBytes;
  }

  /// «owner/name»: each part starts with a letter, a digit or `_`, so
  /// neither is empty or a dot.
  static bool _isRepoId(String id) => _repoId.hasMatch(id);

  /// One part of a path: not empty, not `.` or `..`, no separator and no
  /// control character.
  static bool _isSegment(String s) =>
      s.isNotEmpty &&
      s != '.' &&
      s != '..' &&
      !s.contains('/') &&
      !s.contains(r'\') &&
      !s.codeUnits.any((c) => c < 0x20 || c == 0x7f);

  /// A path inside a repository: segments joined by `/`, none of them
  /// empty or a dot.
  static bool _isRepoPath(String path) => path.split('/').every(_isSegment);

  // ---- Parsing ---------------------------------------------------------------

  /// The repositories of an `api/models` reply; a row without an
  /// «owner/name» id is skipped. Null when the body is no JSON list.
  static List<HfRepoSummary>? parseList(String body) {
    final decoded = _decode(body);
    if (decoded is! List) return null;
    return [for (final item in decoded) ?_summaryOf(item)];
  }

  /// One repository, as `api/models/<id>` gives it. Null when the body is
  /// no repository.
  static HfRepoSummary? parseRepo(String body) => _summaryOf(_decode(body));

  /// What a pin needs of `api/models/<id>/revision/<rev>`: the canonical
  /// id, the commit as given (empty when absent), and whether the
  /// repository is gated or private. Only an explicit `false` is open: a
  /// missing `gated` or `private` counts as true. Null when the body has
  /// no «owner/name» id.
  static ({String id, String sha, bool gated, bool private})? parseRevision(
    String body,
  ) {
    final decoded = _decode(body);
    if (decoded is! Map) return null;
    final id = decoded['id'];
    if (id is! String || !_isRepoId(id)) return null;
    final sha = decoded['sha'];
    return (
      id: id,
      sha: sha is String ? sha : '',
      gated: decoded['gated'] != false,
      private: decoded['private'] != false,
    );
  }

  /// The files of a `tree` reply, folders left out. Null when the body is
  /// no JSON list.
  static List<HfFileInfo>? parseTree(String body) {
    final decoded = _decode(body);
    if (decoded is! List) return null;
    return [for (final item in decoded) ?_fileOf(item)];
  }

  /// The files of a `paths-info` reply by path, folders left out. Null when
  /// the body is no JSON list.
  static Map<String, HfFileInfo>? parsePathsInfo(String body) {
    final files = parseTree(body);
    return files == null ? null : {for (final file in files) file.path: file};
  }

  static Object? _decode(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  static HfRepoSummary? _summaryOf(Object? item) {
    if (item is! Map) return null;
    final id = item['id'];
    if (id is! String || !_isRepoId(id)) return null;
    final tags = <String>{
      for (final tag in item['tags'] is List ? item['tags'] as List : const [])
        if (tag is String) tag,
    };
    final lastModified = item['lastModified'];
    final pipelineTag = item['pipeline_tag'];
    return HfRepoSummary(
      id: id,
      downloads: _int(item['downloads']),
      likes: _int(item['likes']),
      trendingScore: switch (item['trendingScore']) {
        final num n => n.toDouble(),
        _ => 0,
      },
      gated: item['gated'] != false,
      private: item['private'] != false,
      license: _licenseOf(tags),
      baseModels: _baseModelsOf(tags),
      pipelineTag: pipelineTag is String && pipelineTag.isNotEmpty
          ? pipelineTag
          : null,
      lastModified: lastModified is String
          ? DateTime.tryParse(lastModified)
          : null,
      tags: tags,
    );
  }

  static int _int(Object? value) => value is int ? value : 0;

  static String? _licenseOf(Set<String> tags) {
    for (final tag in tags) {
      if (!tag.startsWith('license:')) continue;
      final id = tag.substring('license:'.length);
      if (id.isNotEmpty) return id;
    }
    return null;
  }

  /// `base_model:Org/Name`, `base_model:quantized:Org/Name` and the like,
  /// as «Org/Name»: a repository id has no colon, so whatever comes before
  /// the last one goes.
  static List<String> _baseModelsOf(Set<String> tags) {
    final ids = <String>[];
    for (final tag in tags) {
      if (!tag.startsWith('base_model:')) continue;
      final id = tag.substring(tag.lastIndexOf(':') + 1);
      if (_baseId.hasMatch(id) && !ids.contains(id)) ids.add(id);
    }
    return ids;
  }

  static HfFileInfo? _fileOf(Object? item) {
    if (item is! Map || item['type'] != 'file') return null;
    final path = item['path'];
    final size = item['size'];
    if (path is! String || path.isEmpty || size is! int || size < 0) {
      return null;
    }
    final lfs = item['lfs'];
    final oid = lfs is Map ? lfs['oid'] : null;
    return HfFileInfo(
      path: path,
      bytes: size,
      sha256: oid is String && _hex64.hasMatch(oid) ? oid : null,
    );
  }
}
