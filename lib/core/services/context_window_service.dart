import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'engine_profiles.dart';
import 'local_ai_presets.dart';

/// Who said how many tokens the window holds.
enum ContextWindowSource {
  /// `/slots` or `/props` of the server itself.
  server,

  /// `EngineProfile.serverContextTokens`: the `-c` of the start script.
  preset,
}

/// The context window of one server: how many tokens it holds (D13). The
/// card's «12k/65k» divides the run's context by this.
class ContextWindow {
  const ContextWindow({required this.tokens, required this.source});

  final int tokens;
  final ContextWindowSource source;

  bool get fromServer => source == ContextWindowSource.server;

  @override
  String toString() => 'ContextWindow($tokens, ${source.name})';
}

/// The HTTP GET, injectable like `MetricsFetcher`: a test answers each path
/// itself and no test ever reaches a real port.
typedef ContextWindowFetcher = Future<String> Function(Uri url);

/// Asks a local server its context window: `GET /slots` → `[0].n_ctx`,
/// then `GET /props` → `default_generation_settings.n_ctx`, then the
/// preset's `serverContextTokens`, then null (hidden). Loopback only;
/// never throws; one second per request; a server's answer is cached ten
/// minutes per url, and the first failed read drops it — a restarted
/// `qwenctl` may have another `-c`, and a stale window would colour the
/// fill wrong. Ollama is skipped without a fetch: its `/v1` does not say
/// the window, which depends on the model and the VRAM.
class ContextWindowService {
  ContextWindowService({
    ContextWindowFetcher? fetcher,
    this.timeout = const Duration(seconds: 1),
    this.cacheFor = const Duration(minutes: 10),
    DateTime Function()? now,
  }) : _fetch = fetcher ?? ((url) => _httpGet(url, timeout)),
       _now = now ?? DateTime.now;

  final ContextWindowFetcher _fetch;
  final DateTime Function() _now;
  final Duration timeout;
  final Duration cacheFor;
  final Map<String, _Cached> _cache = {};

  static const _loopbackHosts = {'127.0.0.1', 'localhost', '::1'};

  /// The window the start script gives the server at [baseUrl], or null.
  static int? presetTokens(String baseUrl) => EngineProfile.of(
    LocalAiPresets.backendForUrl(baseUrl),
  ).serverContextTokens;

  Future<ContextWindow?> windowFor(String baseUrl) async {
    final root = _serverRoot(baseUrl);
    if (root == null) return null;
    if (LocalAiPresets.backendForUrl(baseUrl) == LocalAiBackend.ollama) {
      return null;
    }
    final key = root.toString();
    final now = _now();
    final cached = _cache[key];
    if (cached != null && now.difference(cached.at) < cacheFor) {
      return cached.window;
    }
    final tokens = await _fromServer(root);
    if (tokens != null) {
      final window = ContextWindow(
        tokens: tokens,
        source: ContextWindowSource.server,
      );
      _cache[key] = _Cached(window, now);
      return window;
    }
    _cache.remove(key);
    final preset = presetTokens(baseUrl);
    return preset == null
        ? null
        : ContextWindow(tokens: preset, source: ContextWindowSource.preset);
  }

  /// `/slots` first; a timeout there means the server hangs, and `/props`
  /// would hang too, so the preset answers at once. The probes hang off the
  /// root's own path: a custom server behind a prefix answers at
  /// `/qwen/slots`, the presets at `/slots`.
  Future<int?> _fromServer(Uri root) async {
    try {
      final body = await _fetch(_probe(root, 'slots')).timeout(timeout);
      final n = parseSlots(body);
      if (n != null) return n;
    } on TimeoutException {
      return null;
    } catch (_) {
      // 404 on Ollama-like servers, a refused connection, a bad body.
    }
    try {
      final body = await _fetch(_probe(root, 'props')).timeout(timeout);
      return parseProps(body);
    } catch (_) {
      return null;
    }
  }

  static Uri _probe(Uri root, String name) =>
      root.replace(path: '${root.path}/$name');

  /// `[{"id": 0, "n_ctx": 65536, …}, …]` → 65536.
  static int? parseSlots(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! List || decoded.isEmpty) return null;
      final first = decoded.first;
      return first is Map ? _positive(first['n_ctx']) : null;
    } catch (_) {
      return null;
    }
  }

  /// `{"default_generation_settings": {"n_ctx": 65536, …}, …}` → 65536.
  static int? parseProps(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final settings = decoded['default_generation_settings'];
      return settings is Map ? _positive(settings['n_ctx']) : null;
    } catch (_) {
      return null;
    }
  }

  static int? _positive(Object? value) {
    final n = value is int ? value : (value is num ? value.toInt() : null);
    return n == null || n <= 0 ? null : n;
  }

  /// `http://127.0.0.1:8081/v1/` → `http://127.0.0.1:8081`, a prefix before
  /// `/v1` kept, query and fragment dropped; null when the url is not
  /// http(s) on a loopback host.
  static Uri? _serverRoot(String baseUrl) {
    final uri = Uri.tryParse(baseUrl.trim());
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    if (!_loopbackHosts.contains(uri.host)) return null;
    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    if (path.endsWith('/v1')) path = path.substring(0, path.length - 3);
    // Rebuilt, not `replace`d: a null query or fragment there keeps the
    // old one, and a probe url must carry neither.
    return Uri(scheme: uri.scheme, host: uri.host, port: uri.port, path: path);
  }

  /// The deadline sits on each step, so the `finally` runs at the deadline
  /// and tears the connection down: a `.timeout()` on the whole future
  /// would leave the request hanging on a server that never answers, and
  /// every card mounted meanwhile would open one more.
  static Future<String> _httpGet(Uri url, Duration timeout) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client.getUrl(url).timeout(timeout);
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) {
        throw HttpException('HTTP ${resp.statusCode}', uri: url);
      }
      return await utf8.decoder.bind(resp).join().timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }
}

class _Cached {
  const _Cached(this.window, this.at);

  final ContextWindow window;
  final DateTime at;
}
