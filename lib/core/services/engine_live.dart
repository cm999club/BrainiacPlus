import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../model_catalog/figures.dart' show vramGb;
import '../model_catalog/machine_profile.dart' show GpuHolder, HolderKind;
import 'engine_url.dart';
import 'engine_vision.dart';
import 'inference_telemetry_service.dart';
import 'local_ai_presets.dart';
import 'qwen_model.dart';

/// One model Ollama holds in memory right now (`GET /api/ps`).
class OllamaLoadedModel {
  final String name;

  /// How much of it sits in VRAM; 0 when Ollama did not say.
  final int vramBytes;

  /// The context Ollama runs it with, in tokens (`context_length` of
  /// `/api/ps`); null when it did not say. The model parameters' «Avanzato»
  /// shows it read-only: nothing here sets it. The field name is the one
  /// Ollama documents; it is proved on this machine at the live check.
  final int? contextLength;

  const OllamaLoadedModel(this.name, this.vramBytes, {this.contextLength});
}

/// What llama-server says it would generate with when a request leaves a
/// field out (`GET /props`, `default_generation_settings`): the «Predefinito
/// del server» of Qwen's Avanzato. Read-only, no GPU.
class QwenProps {
  final double? temperature;
  final int? topK;
  final double? topP;
  final double? minP;

  /// The context of the server's slots, in tokens.
  final int? contextTokens;

  /// The GGUF the server loaded (`model_path`, at the top of the reply):
  /// which one qwenctl started, normal or abliterated.
  final String? modelPath;

  const QwenProps({
    this.temperature,
    this.topK,
    this.topP,
    this.minP,
    this.contextTokens,
    this.modelPath,
  });

  /// Reads a `/props` reply: `default_generation_settings.params` on a
  /// recent llama-server, the settings themselves on an older one, `n_ctx`
  /// in the settings or at the top, and `model_path` at the top. Null when
  /// it says none of it.
  static QwenProps? parse(Object? json) {
    if (json is! Map) return null;
    final path = json['model_path'];
    final modelPath = path is String && path.isNotEmpty ? path : null;
    final settings = json['default_generation_settings'];
    if (settings is! Map) {
      return modelPath == null ? null : QwenProps(modelPath: modelPath);
    }
    final params = settings['params'] is Map
        ? settings['params'] as Map
        : settings;
    double? d(Object? v) => v is num && v.isFinite ? v.toDouble() : null;
    int? i(Object? v) {
      final n = v is num && v.isFinite && v == v.truncateToDouble()
          ? v.toInt()
          : null;
      return n != null && n > 0 ? n : null;
    }

    int? topK(Object? v) => v is num && v.isFinite && v >= 0 ? v.toInt() : null;
    final props = QwenProps(
      temperature: d(params['temperature']),
      topK: topK(params['top_k']),
      topP: d(params['top_p']),
      minP: d(params['min_p']),
      contextTokens: i(settings['n_ctx']) ?? i(json['n_ctx']),
      modelPath: modelPath,
    );
    final empty =
        props.temperature == null &&
        props.topK == null &&
        props.topP == null &&
        props.minP == null &&
        props.contextTokens == null &&
        props.modelPath == null;
    return empty ? null : props;
  }
}

/// What the local engines are doing right now: who answers, what Ollama
/// holds in VRAM, how fast Qwen is going, whether Rizzo is on the GPU.
class EngineLive {
  /// Reachability per engine; custom only when an address is set.
  final Map<LocalAiBackend, bool> up;
  final List<OllamaLoadedModel> ollamaLoaded;

  /// llama.cpp `/metrics` of Qwen; null when it does not answer.
  final InferenceTelemetry? qwen;
  final bool rizzoOnGpu;

  const EngineLive({
    required this.up,
    this.ollamaLoaded = const [],
    this.qwen,
    this.rizzoOnGpu = false,
  });

  bool isUp(LocalAiBackend b) => up[b] ?? false;
}

/// The one action that frees the GPU for an engine.
enum GpuFreeAction { stopQwen, stopDs4, stopRizzo, unloadOllama, freeComfy }

/// Why an engine cannot have the GPU now, and what frees it.
class GpuBlock {
  final String message;
  final GpuFreeAction action;
  final String actionLabel;

  /// The model to unload, for [GpuFreeAction.unloadOllama].
  final String? ollamaModel;

  const GpuBlock({
    required this.message,
    required this.action,
    required this.actionLabel,
    this.ollamaModel,
  });
}

const _gib = 1024 * 1024 * 1024;

/// What an Ollama model may hold in VRAM beside Qwen with [qwenModel].
///
/// Beside the normal GGUF it is 6 GiB, as before the GGUF could be chosen:
/// the card has 34.2 GB, Qwen takes ~26.0 of them with its 64k of context,
/// and 6 GiB (6.4 GB) leave ~1.8 GB of margin. A heavier GGUF takes its
/// extra out of Ollama's room, not out of the margin: beside abliterated
/// (~28.8 GB) 3.4 GiB are left, and a 5 GiB model no longer fits. Beside
/// Turbo (~33.2 GB) the extra (7.2 GB) is more than the 6 GiB: no room at
/// all, so any Ollama model in the GPU keeps Qwen off, and one held on the
/// CPU alone does not.
int _qwenRoomBytes(QwenModel qwenModel) =>
    math.max(0, 6 * _gib - (qwenModel.vramBytes - QwenModel.normale.vramBytes));

/// DS4 wants nearly the whole card: any real model in Ollama is too much.
const _ds4RoomBytes = 1 * _gib;

/// Who keeps [engine] off the GPU right now, or null.
///
/// The GPU holds one big model at a time. `qwenctl` refuses to start next to
/// DS4, the app refuses DS4 next to Qwen or Rizzo-on-GPU, and nobody looked
/// at what Ollama kept in VRAM: Qwen then failed to load with no reason
/// given. An engine already running holds the GPU and is not blocked.
///
/// [qwenModel] is Qwen's GGUF: the one it holds while it is up, the one its
/// next start loads while it is off. How much of the GPU Qwen takes, and
/// the room an Ollama model has beside it, are that GGUF's.
GpuBlock? gpuBlockFor(
  LocalAiBackend engine,
  EngineLive live, {
  required QwenModel qwenModel,
}) {
  // Ollama «up» is the service, not a model in VRAM: it never holds the
  // GPU just by answering.
  if (engine != LocalAiBackend.ollama && live.isUp(engine)) return null;
  GpuBlock? ollamaHolding(int room, String who) {
    for (final m in live.ollamaLoaded) {
      if (m.vramBytes > room) {
        final gb = (m.vramBytes / _gib).toStringAsFixed(0);
        return GpuBlock(
          message:
              'Ollama tiene ${m.name} nella GPU ($gb GB): $who non ci '
              'starebbe.',
          action: GpuFreeAction.unloadOllama,
          // «Togli», not «Scarica»: the same page now downloads models.
          actionLabel: 'Togli ${m.name} da Ollama',
          ollamaModel: m.name,
        );
      }
    }
    return null;
  }

  switch (engine) {
    case LocalAiBackend.ds4:
      if (live.isUp(LocalAiBackend.llamacpp)) {
        return GpuBlock(
          message:
              'Qwen tiene ${qwenModel.vram} della GPU: DS4 non ci starebbe.',
          action: GpuFreeAction.stopQwen,
          actionLabel: 'Ferma Qwen',
        );
      }
      if (live.rizzoOnGpu) {
        return const GpuBlock(
          message: 'Rizzo Flow è sulla GPU: DS4 non ci starebbe.',
          action: GpuFreeAction.stopRizzo,
          actionLabel: 'Ferma Rizzo Flow',
        );
      }
      return ollamaHolding(_ds4RoomBytes, 'DS4');
    case LocalAiBackend.llamacpp:
      if (live.isUp(LocalAiBackend.ds4)) {
        return const GpuBlock(
          message: 'DS4 tiene quasi tutta la GPU: Qwen non ci starebbe.',
          action: GpuFreeAction.stopDs4,
          actionLabel: 'Ferma DS4',
        );
      }
      return ollamaHolding(_qwenRoomBytes(qwenModel), 'Qwen');
    case LocalAiBackend.ollama:
      // Ollama is a service and always «starts»; a big model next to Qwen
      // or DS4 loads partly on the CPU, which is the slowness to warn about.
      if (live.isUp(LocalAiBackend.llamacpp)) {
        return GpuBlock(
          message:
              'Qwen tiene ${qwenModel.vram} della GPU: un modello Ollama '
              'grande non ci sta e girerebbe in parte sulla CPU, molto più '
              'lento.',
          action: GpuFreeAction.stopQwen,
          actionLabel: 'Ferma Qwen',
        );
      }
      if (live.isUp(LocalAiBackend.ds4)) {
        return const GpuBlock(
          message:
              'DS4 tiene quasi tutta la GPU: un modello Ollama girerebbe in '
              'parte sulla CPU, molto più lento.',
          action: GpuFreeAction.stopDs4,
          actionLabel: 'Ferma DS4',
        );
      }
      return null;
    case LocalAiBackend.custom:
      return null;
  }
}

/// What frees the GPU for a model that fits only once [holder] lets go of
/// it: stop DS4 or Qwen, take the model out of Ollama, or ask ComfyUI to
/// unload its models. Null for another program: the app never stops what it
/// does not run.
GpuBlock? freeingBlockFor(GpuHolder holder) {
  final bytes = holder.bytes;
  final message = bytes == null
      ? 'Ci sta, ma non adesso: ${holder.label} tiene la GPU.'
      : 'Ci sta, ma non adesso: ${holder.label} tiene ${vramGb(bytes)} GB '
            'della GPU.';
  switch (holder.kind) {
    case HolderKind.ds4:
      return GpuBlock(
        message: message,
        action: GpuFreeAction.stopDs4,
        actionLabel: 'Ferma DS4',
      );
    case HolderKind.qwen:
      return GpuBlock(
        message: message,
        action: GpuFreeAction.stopQwen,
        actionLabel: 'Ferma Qwen',
      );
    case HolderKind.ollama:
      final model = holder.ollamaModel ?? holder.label;
      return GpuBlock(
        message: message,
        action: GpuFreeAction.unloadOllama,
        actionLabel: 'Togli $model da Ollama',
        ollamaModel: model,
      );
    case HolderKind.comfyui:
      return GpuBlock(
        message: message,
        action: GpuFreeAction.freeComfy,
        actionLabel: 'Libera la VRAM di ComfyUI',
      );
    case HolderKind.other:
      return null;
  }
}

/// Reads [EngineLive] from the loopback servers. Every request is short and
/// never throws: a server that does not answer is simply «down».
class EngineProbe {
  final Future<Object?> Function(Uri url) _getJson;
  final Future<bool> Function(Uri url, Map<String, Object?> body) _postJson;
  final Future<Object?> Function(Uri url, Map<String, Object?> body)
  _postJsonBody;
  final InferenceTelemetryService _telemetry;

  /// [postJson] says only whether the server took the request (unloading);
  /// [postJsonBody] returns the decoded reply, or null.
  EngineProbe({
    Future<Object?> Function(Uri url)? getJson,
    Future<bool> Function(Uri url, Map<String, Object?> body)? postJson,
    Future<Object?> Function(Uri url, Map<String, Object?> body)? postJsonBody,
    InferenceTelemetryService? telemetry,
  }) : _getJson = getJson ?? _httpGetJson,
       _postJson = postJson ?? _httpPostJson,
       _postJsonBody = postJsonBody ?? _httpPostJsonBody,
       _telemetry = telemetry ?? InferenceTelemetryService();

  /// Qwen's defaults and context, from llama-server's `GET /props`; null
  /// when it does not answer. Loopback, short, no generation.
  Future<QwenProps?> readQwenProps() async => QwenProps.parse(
    await _getJson(Uri.parse('${LocalAiPresets.llamacppBaseUrl}/props')),
  );

  /// Whether [engine], at [baseUrl], says [model] reads images: Ollama in
  /// `POST /api/show`, llama-server in `/props` and else in `/v1/models`,
  /// DS4 and a custom server in `/v1/models`. Short reads, no generation;
  /// any failure is [EngineVision.unknown], and it never throws.
  Future<EngineVision> readVision(
    LocalAiBackend engine, {
    required String baseUrl,
    String? model,
  }) async {
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    Future<EngineVision> modelsList() async => EngineVision.fromModelsList(
      await _getJson(Uri.parse('$base/v1/models')),
      model: model,
    );
    try {
      switch (engine) {
        case LocalAiBackend.ollama:
          final name = model?.trim() ?? '';
          if (name.isEmpty) return EngineVision.unknown;
          return EngineVision.fromOllamaShow(
            await _postJsonBody(Uri.parse('$base/api/show'), {'model': name}),
          );
        case LocalAiBackend.llamacpp:
          final props = EngineVision.fromLlamaProps(
            await _getJson(Uri.parse('$base/props')),
          );
          return props.declared != null ? props : await modelsList();
        case LocalAiBackend.ds4:
        case LocalAiBackend.custom:
          return await modelsList();
      }
    } catch (_) {
      return EngineVision.unknown;
    }
  }

  /// Whether a server answers at [baseUrl]: a JSON map on
  /// `<base>/v1/models`, the base read as the chat client reads it
  /// ([engineBaseUrl]), so a Personalizzato saved with `/v1` is asked at
  /// `/v1/models`, not `/v1/v1/models`. Short, never throws.
  Future<bool> answers(String baseUrl) async =>
      await _getJson(Uri.parse('${engineBaseUrl(baseUrl)}/v1/models')) is Map;

  Future<EngineLive> read({String? customUrl}) async {
    final results = await Future.wait<Object?>([
      answers(LocalAiPresets.ollamaBaseUrl),
      answers(LocalAiPresets.ds4BaseUrl),
      answers(LocalAiPresets.llamacppBaseUrl),
      if (customUrl != null && customUrl.trim().isNotEmpty)
        answers(customUrl)
      else
        Future.value(null),
      _getJson(Uri.parse('${LocalAiPresets.ollamaBaseUrl}/api/ps')),
      _telemetry.read(),
      _getJson(Uri.parse('http://127.0.0.1:8017/health')),
    ]);
    final rizzo = results[6];
    final rizzoModel = rizzo is Map ? rizzo['model'] : null;
    return EngineLive(
      up: {
        LocalAiBackend.ollama: results[0] as bool,
        LocalAiBackend.ds4: results[1] as bool,
        LocalAiBackend.llamacpp: results[2] as bool,
        if (results[3] != null) LocalAiBackend.custom: results[3] as bool,
      },
      ollamaLoaded: parseOllamaPs(results[4]),
      qwen: results[5] as InferenceTelemetry?,
      rizzoOnGpu: rizzoModel is Map && rizzoModel['device'] == 'gpu',
    );
  }

  /// Asks Ollama to drop [model] from memory now (`keep_alive: 0`), the
  /// API form of `ollama stop`.
  Future<bool> unloadOllama(String model) => _postJson(
    Uri.parse('${LocalAiPresets.ollamaBaseUrl}/api/generate'),
    {'model': model, 'keep_alive': 0},
  );

  static List<OllamaLoadedModel> parseOllamaPs(Object? json) {
    final models = json is Map ? json['models'] : null;
    if (models is! List) return const [];
    return [
      for (final m in models)
        if (m is Map && m['name'] is String)
          OllamaLoadedModel(
            m['name'] as String,
            m['size_vram'] is int ? m['size_vram'] as int : 0,
            contextLength: _positiveInt(m['context_length']),
          ),
    ];
  }

  static int? _positiveInt(Object? v) {
    final n = v is num && v.isFinite && v == v.truncateToDouble()
        ? v.toInt()
        : null;
    return n != null && n > 0 ? n : null;
  }

  static Future<Object?> _httpGetJson(Uri url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await client.getUrl(url);
      final res = await req.close().timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return null;
      return jsonDecode(await res.transform(utf8.decoder).join());
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> _httpPostJson(Uri url, Map<String, Object?> body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await client.postUrl(url);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
      final res = await req.close().timeout(const Duration(seconds: 15));
      await res.drain<void>();
      return res.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// A POST whose reply is read: 2 s to connect, 3 s for the answer; the
  /// decoded body, or null on any failure.
  static Future<Object?> _httpPostJsonBody(
    Uri url,
    Map<String, Object?> body,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final req = await client.postUrl(url);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
      final res = await req.close().timeout(const Duration(seconds: 3));
      if (res.statusCode != 200) return null;
      final text = await res
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 3));
      return jsonDecode(text);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
