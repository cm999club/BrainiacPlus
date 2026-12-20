import 'dart:convert';
import 'dart:io';

import 'local_ai_presets.dart';

/// One model installed in Ollama, with what it is, what it can do, and
/// whether it sits in memory right now.
class OllamaInstalledModel {
  final String name;
  final int sizeBytes;
  final String? family;

  /// «32.8B», as Ollama writes it.
  final String? parameterSize;

  /// «Q4_K_M».
  final String? quantization;

  /// The model this one was created from (`FROM` in its Modelfile); empty
  /// for a model pulled as is.
  final String? parentModel;

  /// Ollama's own words: completion, tools, thinking, vision, insert…
  final List<String> capabilities;
  final int? contextLength;

  /// Experts per layer, for a Mixture-of-Experts model; null for a dense one.
  final int? expertCount;

  /// VRAM it holds now (`/api/ps` `size_vram`: the part on the GPU); null
  /// when it is not loaded.
  final int? loadedVramBytes;

  /// What it takes now in all, with its context (`/api/ps` `size`); null
  /// when it is not loaded. More than [loadedVramBytes] when part of it
  /// sits on the CPU: a reader squeezed beside DS4 would look small by its
  /// GPU share alone.
  final int? loadedTotalBytes;

  /// When Ollama will drop it if nobody asks.
  final DateTime? loadedUntil;

  const OllamaInstalledModel({
    required this.name,
    required this.sizeBytes,
    this.family,
    this.parameterSize,
    this.quantization,
    this.parentModel,
    this.capabilities = const [],
    this.contextLength,
    this.expertCount,
    this.loadedVramBytes,
    this.loadedTotalBytes,
    this.loadedUntil,
  });

  /// Created from another model under a new name — as
  /// «claude-3-5-sonnet-latest» on this machine, a renamed Qwen2.5 32B.
  bool get isAlias {
    final parent = parentModel?.trim() ?? '';
    return parent.isNotEmpty && parent != name;
  }

  bool get isLoaded => loadedVramBytes != null;
  bool get usesTools => capabilities.contains('tools');
  bool get thinks => capabilities.contains('thinking');
  bool get seesImages => capabilities.contains('vision');
  bool get isMoE => (expertCount ?? 0) > 0;
}

/// Ollama's own API (`/api/*`), for what the OpenAI one cannot say: the
/// details of each model, what is loaded, and loading, unloading and
/// deleting. Loopback only, like every AI endpoint of the app.
class OllamaAdmin {
  final String baseUrl;
  final Future<Object?> Function(Uri url) _getJson;
  final Future<Object?> Function(Uri url, Map<String, Object?> body) _postJson;
  final Future<bool> Function(Uri url, Map<String, Object?> body) _deleteJson;

  OllamaAdmin({
    this.baseUrl = LocalAiPresets.ollamaBaseUrl,
    Future<Object?> Function(Uri url)? getJson,
    Future<Object?> Function(Uri url, Map<String, Object?> body)? postJson,
    Future<bool> Function(Uri url, Map<String, Object?> body)? deleteJson,
  }) : _getJson = getJson ?? _httpGet,
       _postJson = postJson ?? _httpPost,
       _deleteJson = deleteJson ?? _httpDelete;

  Uri _u(String path) => Uri.parse('$baseUrl$path');

  /// Every installed model with its details, or null when Ollama does not
  /// answer — an empty list would say «nothing installed», which is a
  /// different fact.
  Future<List<OllamaInstalledModel>?> installed() async {
    final tags = await _getJson(_u('/api/tags'));
    final list = tags is Map ? tags['models'] : null;
    if (list is! List) return null;
    final ps = await _getJson(_u('/api/ps'));
    final loaded = <String, Map>{
      if (ps is Map && ps['models'] is List)
        for (final m in ps['models'] as List)
          if (m is Map && m['name'] is String) m['name'] as String: m,
    };
    final out = <OllamaInstalledModel>[];
    for (final entry in list) {
      if (entry is! Map || entry['name'] is! String) continue;
      final name = entry['name'] as String;
      final show = await _postJson(_u('/api/show'), {'model': name});
      final parsed = parse(entry, show, loaded[name]);
      if (parsed != null) out.add(parsed);
    }
    return out;
  }

  /// The version Ollama says it is (`GET /api/version`, «0.40.15»), or null
  /// when it does not answer: a model may need a newer one (qwen3-vl wants
  /// 0.12.7).
  Future<String?> version() async {
    final json = await _getJson(_u('/api/version'));
    final v = json is Map ? json['version'] : null;
    return v is String && v.isNotEmpty ? v : null;
  }

  /// What Ollama says of [model] (`POST /api/show`): its capabilities and
  /// details, as Ollama wrote them; null when it does not answer. After a
  /// pull it says whether the model reads images.
  Future<Object?> show(String model) =>
      _postJson(_u('/api/show'), {'model': model});

  /// Loads [model] now and keeps it 10 minutes: the first message then
  /// does not wait for the weights.
  Future<bool> load(String model) async =>
      await _postJson(_u('/api/generate'), {
        'model': model,
        'keep_alive': '10m',
      }) !=
      null;

  /// Drops [model] from memory now (`ollama stop`).
  Future<bool> unload(String model) async =>
      await _postJson(_u('/api/generate'), {'model': model, 'keep_alive': 0}) !=
      null;

  /// Deletes [model] from disk (`ollama rm`). The caller asks first.
  Future<bool> delete(String model) =>
      _deleteJson(_u('/api/delete'), {'model': model});

  /// One `/api/tags` entry, its `/api/show` and its `/api/ps` entry.
  static OllamaInstalledModel? parse(Object? tag, Object? show, Object? ps) {
    if (tag is! Map || tag['name'] is! String) return null;
    final details = tag['details'] is Map ? tag['details'] as Map : const {};
    final info = show is Map && show['model_info'] is Map
        ? show['model_info'] as Map
        : const {};
    final arch = info['general.architecture'];
    int? archInt(String key) {
      final v = arch is String ? info['$arch.$key'] : null;
      return v is num ? v.toInt() : null;
    }

    String? str(Object? v) => v is String && v.isNotEmpty ? v : null;
    final caps = show is Map && show['capabilities'] is List
        ? [
            for (final c in show['capabilities'] as List)
              if (c is String) c,
          ]
        : const <String>[];
    final vram = ps is Map && ps['size_vram'] is num
        ? (ps['size_vram'] as num).toInt()
        : null;
    final total = ps is Map && ps['size'] is num
        ? (ps['size'] as num).toInt()
        : null;
    return OllamaInstalledModel(
      name: tag['name'] as String,
      sizeBytes: tag['size'] is num ? (tag['size'] as num).toInt() : 0,
      family: str(details['family']),
      parameterSize: str(details['parameter_size']),
      quantization: str(details['quantization_level']),
      parentModel: str(details['parent_model']),
      capabilities: caps,
      contextLength: archInt('context_length'),
      expertCount: archInt('expert_count'),
      loadedVramBytes: ps is Map ? (vram ?? 0) : null,
      loadedTotalBytes: total,
      loadedUntil: ps is Map ? DateTime.tryParse('${ps['expires_at']}') : null,
    );
  }

  static Future<Object?> _httpGet(Uri url) => _send('GET', url, null);
  static Future<Object?> _httpPost(Uri url, Map<String, Object?> body) =>
      _send('POST', url, body);
  static Future<bool> _httpDelete(Uri url, Map<String, Object?> body) async =>
      await _send('DELETE', url, body) != null;

  /// One request; the decoded body (or `{}` for an empty 200), null on any
  /// failure. Loading a model can take a while: 2 minutes.
  static Future<Object?> _send(
    String method,
    Uri url,
    Map<String, Object?>? body,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await client.openUrl(method, url);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(const Duration(minutes: 2));
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) return null;
      if (text.trim().isEmpty) return const {};
      // /api/generate streams one JSON object per line: the last one wins.
      final last = text.trim().split('\n').last;
      return jsonDecode(last);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
