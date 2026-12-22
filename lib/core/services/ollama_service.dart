import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../model_params/backend_caps.dart' show Dialect, dialectFor;
import '../model_params/model_params.dart';
import '../model_params/rejection.dart';
import '../model_params/repetition_guard.dart';
import '../model_params/request_mapper.dart'
    show MappedRequest, ParamGroup, mapRequest, mapRequestForEngine;
import 'cloud/cloud_errors.dart';
import 'cloud/cloud_provider.dart';
import '../../features/ai_assistant/services/outgoing_scrub.dart'
    show scrubSecretValues;
import '../../features/ai_assistant/services/project_file_io.dart'
    show gatewayKnownSecrets;
import 'engine_url.dart';
import 'gpu_lease.dart';
import 'inference_activity.dart';
import 'local_ai_presets.dart';

/// Service for interacting with an OpenAI-compatible local LLM server.
///
/// Despite the historical name, this talks the OpenAI Chat Completions API
/// (`/v1/chat/completions`, `/v1/models`), NOT Ollama's native `/api/*`
/// protocol. This one code path works against:
///   - llama.cpp server (`--host ... /v1`) — the default local backend
///   - LiteLLM proxy
///   - Ollama's own OpenAI-compatible endpoint (`/v1`)
///
/// The base URL is configurable (settings / Android LAN IP). Default points at
/// the local Ollama daemon on :11434 (OpenAI-compatible `/v1`).
///
/// When [fallbackBaseUrl] is set, connection-level failures (server down,
/// refused, timeout on connect) are retried once against the fallback
/// backend. [lastBackendUrl] reports which backend actually answered.
class OllamaService {
  final Dio _dio;
  final String baseUrl;
  final String model;
  final String? fallbackBaseUrl;
  final String? fallbackModel;

  /// The meter every call reports to (D1): `begin` before the request,
  /// `servedBy` when an attempt accepts it, `onEvent` per decoded SSE chunk
  /// (or `onResponse` for a body), `end` in the `finally`. The process-wide
  /// instance unless a test injects its own.
  final InferenceActivity _activity;

  /// The one url that is llama-server, whatever its address looks like
  /// (D7): its attempts speak the llama.cpp dialect, and the capability
  /// table makes a streamed one carry `timings_per_token` and
  /// `return_progress`, so the meter counts tokens live — never the reserve
  /// on another url, never Ollama or ds4, although both would ignore them.
  /// Defaults to the llamacpp preset; only tests point it elsewhere.
  final String liveTimingsBaseUrl;
  String _lastBackendUrl = '';
  String _lastModel = '';
  Usage? _lastUsage;
  String? _lastFinishReason;
  List<NativeToolCall> _lastToolCalls = const [];

  /// `(baseUrl, model)` pairs that rejected a request carrying `tools`.
  /// Remembered so a backend without native tool calling costs one failed
  /// round-trip, not one per call — on DS4, where a generation runs for
  /// minutes, that difference is the whole point. Only a 400 whose body
  /// blames the tools counts ([_onRejection]): a context overflow, or a
  /// 400 that says nothing, never turns them off. It is the memory of
  /// [ParamGroup.tools].
  static final Set<String> _noNativeTools = <String>{};

  /// The other parameter groups a backend named in a refusal, by
  /// `'$url|$model'`: the thinking switches, the engine's extensions, the
  /// user's JSON. Remembered like [_noNativeTools]: a strict backend pays one
  /// refused round-trip, then is asked without them — until
  /// [forgetRefusals]. Static, so it survives a rebuilt client.
  static final Map<String, Set<ParamGroup>> _refused =
      <String, Set<ParamGroup>>{};

  /// Fired with the base URL of the backend that just served a real request
  /// (`chat` / `chatCollected` / `chatStream`). Availability checks do NOT
  /// fire it — they answer "who could serve", not "who served". Fire-and-
  /// forget: a throwing listener never fails the request.
  final void Function(String baseUrl)? onServed;

  void _notifyServed(String url) {
    try {
      onServed?.call(url);
    } catch (_) {
      // Fire-and-forget contract: telemetry must never break a request.
    }
  }

  /// Fired once per hand-over to the reserve, after the reserve has served
  /// or failed: the routing view in the settings shows the last one and
  /// why. Same contract as [onServed]: a throwing listener is ignored.
  final void Function(FailoverEvent event)? onFailover;

  void _notifyFailover(
    (String, String) primary,
    (String, String) reserve,
    DioException cause, {
    Object? failure,
  }) {
    try {
      onFailover?.call(
        FailoverEvent(
          at: DateTime.now(),
          fromUrl: primary.$1,
          fromModel: primary.$2,
          toUrl: reserve.$1,
          toModel: reserve.$2,
          cause: FailoverEvent.describeCause(cause),
          outcome: failure == null
              ? FailoverOutcome.served
              : FailoverOutcome.failed,
          failure: failure == null ? null : FailoverEvent.describe(failure),
        ),
      );
    } catch (_) {
      // Fire-and-forget, like onServed.
    }
  }

  /// Fired once for every parameter group the transport gives up because a
  /// backend refused the request — named by the backend (then it is left out
  /// from now on) or after a mute 400 (this request only). Never silent: the
  /// settings show it. Same contract as [onServed]: a throwing listener is
  /// ignored.
  final void Function(ParamRejection rejection)? onParamsRejected;

  void _notifyParamsRejected(ParamRejection rejection) {
    try {
      onParamsRejected?.call(rejection);
    } catch (_) {
      // Fire-and-forget, like onServed.
    }
  }

  /// Base URL of the backend that served the last successful request.
  /// Empty until the first request completes.
  String get lastBackendUrl => _lastBackendUrl;

  /// Model that served the last successful request (after failover and
  /// per-call overrides). Empty until the first request completes.
  String get lastModel => _lastModel;

  /// Token usage the backend reported for the last [chat] call, or null when
  /// the response carried no (parseable) `usage` map. Reset on every call so a
  /// stale count from a previous request can never be attributed to this one.
  Usage? get lastUsage => _lastUsage;

  /// Why the last [chatStream] or [chatCollected] stopped: «stop», «length»
  /// (it hit max_tokens) as the backend said it, or one of the app's own —
  /// «time_limit» (the profile's «Tempo massimo per risposta» ran out; also
  /// what a llama-server `length` becomes when that limit is what stopped
  /// it), «repetition» («Fermati se si ripete») — and «length» again when
  /// Ollama, with nothing else to stop it, reached the model's context.
  /// Null when nobody said. Reset on every call of either, like
  /// [lastUsage]: a chat reply cut at its cap must not mark the agent call
  /// that follows as cut.
  String? get lastFinishReason => _lastFinishReason;

  /// Tool calls the backend reported natively for the last [chatCollected]
  /// call. Empty when the model emitted none, or when the backend has no
  /// native tool calling. Reset on every call, exactly like [lastUsage], so a
  /// stale call from a previous request can never be attributed to this one.
  List<NativeToolCall> get lastToolCalls => _lastToolCalls;

  /// Whether this client already learned that `(baseUrl, model)` rejects
  /// requests carrying `tools`. Exposed for tests and diagnostics.
  bool get supportsNativeTools => !_noNativeTools.contains('$baseUrl|$model');

  /// Clears the learned no-native-tools set. Tests only — the memo is static
  /// so it survives client rebuilds, which would otherwise leak across cases.
  @visibleForTesting
  static void resetNativeToolSupport() => _noNativeTools.clear();

  /// Clears every remembered refusal of a parameter group (the thinking
  /// switches, the extensions, the JSON extra). Tests only, like
  /// [resetNativeToolSupport].
  @visibleForTesting
  static void resetThinkingSwitchSupport() => _refused.clear();

  /// Forgets what [url] with [model] refused, tools included, so the next
  /// request sends everything again: «Riprova i parametri rifiutati». The
  /// memory is shared by every client, so this clears it for all of them.
  void forgetRefusals(String url, String model) {
    final key = '${_normalizeBaseUrl(url)}|$model';
    _refused.remove(key);
    _noNativeTools.remove(key);
  }

  /// How long to wait for response data before aborting.
  ///
  /// Deliberately generous: heavy local backends (DS4 streaming DeepSeek
  /// experts from SSD) legitimately take several minutes of prefill before
  /// the first byte on long agent prompts — a "safe looking" 2-minute cap
  /// aborted real work. Traffic is loopback-only, so a long wait risks no
  /// network flakiness; connection-level failures still fail fast via
  /// [connectTimeout].
  final Duration receiveTimeout;

  /// Who has the card: a call to a local engine waits here while a
  /// generation of images or video has the text model paused.
  final GpuLease _gpu;

  /// The adapter under this client's Dio, when one was given: the cloud
  /// bridge of a project's engine, or a test's wire. A copy keeps it.
  final HttpClientAdapter? adapter;

  OllamaService({
    String? baseUrl,
    String? model,
    String? fallbackBaseUrl,
    this.fallbackModel,
    this.receiveTimeout = const Duration(minutes: 20),
    this.onServed,
    this.onFailover,
    this.onParamsRejected,
    InferenceActivity? activity,
    String? liveTimingsBaseUrl,
    HttpClientAdapter? httpClientAdapter,
    GpuLease? gpuLease,
  }) : adapter = httpClientAdapter,
       baseUrl = _normalizeBaseUrl(baseUrl ?? _defaultBaseUrl),
       model = (model == null || model.trim().isEmpty) ? 'local-model' : model,
       _activity = activity ?? InferenceActivity.instance,
       _gpu = gpuLease ?? GpuLease.instance,
       liveTimingsBaseUrl = _normalizeBaseUrl(
         liveTimingsBaseUrl ?? LocalAiPresets.llamacppBaseUrl,
       ),
       fallbackBaseUrl =
           (fallbackBaseUrl == null || fallbackBaseUrl.trim().isEmpty)
           ? null
           : _normalizeBaseUrl(fallbackBaseUrl),
       _dio = Dio(
         BaseOptions(
           connectTimeout: const Duration(seconds: 30),
           receiveTimeout: receiveTimeout,
         ),
       ) {
    // A test's wire: the engines are told apart by their addresses, and
    // nothing opens a socket.
    if (httpClientAdapter != null) _dio.httpClientAdapter = httpClientAdapter;
  }

  static const String _defaultBaseUrl = 'http://127.0.0.1:11434';

  /// This client asking for [model] instead of its own: the same engine,
  /// reserve, listeners, meter and adapter (a project's cloud bridge stays
  /// under it).
  OllamaService copyWithModel(String model) => OllamaService(
    baseUrl: baseUrl,
    model: model,
    fallbackBaseUrl: fallbackBaseUrl,
    fallbackModel: fallbackModel,
    receiveTimeout: receiveTimeout,
    onServed: onServed,
    onFailover: onFailover,
    onParamsRejected: onParamsRejected,
    activity: _activity,
    liveTimingsBaseUrl: liveTimingsBaseUrl,
    httpClientAdapter: adapter,
    gpuLease: _gpu,
  );

  /// The base this client asks: [engineBaseUrl], the one rule every reader
  /// of an engine's address shares, and the default daemon for an empty one.
  static String _normalizeBaseUrl(String value) {
    final base = engineBaseUrl(value);
    return base.isEmpty ? _defaultBaseUrl : base;
  }

  bool _isNotFound(DioException e) => e.response?.statusCode == 404;

  /// Connection-level failure: the server did not answer at all. These are
  /// the only errors worth a failover retry — HTTP errors (4xx/5xx) mean the
  /// server is alive and switching backend would just mask a real problem.
  bool _isConnectionError(DioException e) =>
      e.error is SocketException ||
      e.type == DioExceptionType.connectionTimeout ||
      e.type == DioExceptionType.connectionError;

  /// Ordered (baseUrl, model) attempts: primary first, then fallback if set.
  /// La catena di tentativi per UNA richiesta. Con un override di
  /// modello (il modello vision di un messaggio con immagini) il modello
  /// da solo non basta: va chiesto al server che lo serve davvero, o col
  /// preset ds4 l'immagine finirebbe a 127.0.0.1:8000, che quel modello
  /// non ce l'ha. Con un override completo il tentativo è uno solo: il
  /// failover su un backend che non ha il modello vision non aiuterebbe.
  List<(String, String)> _attemptsFor(String? model, String? baseUrl) {
    if (model == null && baseUrl == null) return _attempts;
    if (baseUrl != null) {
      return [(_normalizeBaseUrl(baseUrl), model ?? this.model)];
    }
    return [for (final (url, mdl) in _attempts) (url, model ?? mdl)];
  }

  List<(String, String)> get _attempts => [
    (baseUrl, model),
    if (fallbackBaseUrl != null)
      (
        fallbackBaseUrl!,
        (fallbackModel == null || fallbackModel!.trim().isEmpty)
            ? model
            : fallbackModel!,
      ),
  ];

  /// Generate text from a single prompt (non-streaming). How it asks —
  /// length, temperature, reasoning, time limit — is [params]; it used to
  /// default to a flat 2 000 tokens and 0.7, which no profile owned.
  Future<String> generateCode(
    String prompt, {
    ModelParams params = ModelParams.serverDefaults,
  }) async {
    return chat([ChatMessage.user(prompt)], params: params);
  }

  /// The engine an attempt's url belongs to: a preset by its address,
  /// `custom` for any server this build does not know — and llama-server
  /// for [liveTimingsBaseUrl], whatever it looks like.
  LocalAiBackend _engineFor(String url) => url == liveTimingsBaseUrl
      ? LocalAiBackend.llamacpp
      : LocalAiPresets.backendForUrl(url);

  /// The body of one attempt, mapped for the engine that answers it: a
  /// failover turns a Qwen call into an Ollama one, and the chat with an
  /// image always goes to Ollama, so the mapping is per attempt (I8), never
  /// per call. [droppedNow] is what a mute 400 made this request give up.
  _Wire _wireFor(
    ModelParams params,
    String url,
    String model,
    Set<ParamGroup> droppedNow, {
    required bool streaming,
  }) {
    final refused = {...?_refused['$url|$model'], ...droppedNow};
    // A cloud engine speaks its own dialect, never the «custom» one an
    // unknown address would get (spec 2026-11-20-cloud-engine-keys, §6.7).
    final cloud = CloudProviders.forUrl(url);
    final mapped = cloud == null
        ? mapRequestForEngine(params, _engineFor(url), streaming: streaming)
        : mapRequest(
            params,
            cloud.wire == CloudWire.anthropicMessages
                ? Dialect.anthropic
                : Dialect.openai,
            engine: LocalAiBackend.custom,
            streaming: streaming,
          );
    return _Wire(mapped.without(refused));
  }

  /// The messages as they leave: the last filter between the app and any
  /// model. Only text is touched (the content and the text part of a
  /// multi-part content), never the image data. A project's `.env` values
  /// are hidden earlier, where the project is known.
  List<Map<String, dynamic>> _wireMessages(List<ChatMessage> messages) {
    final known = gatewayKnownSecrets();
    return [
      for (final m in messages)
        ChatMessage(
          role: m.role,
          content: scrubSecretValues(m.content, known: known),
          imageDataUris: m.imageDataUris,
        ).toJson(),
    ];
  }

  /// Chat completion (non-streaming) via OpenAI /v1/chat/completions.
  ///
  /// Tries the primary backend; on connection failure retries once on the
  /// fallback backend when configured. What the model is asked — lengths,
  /// sampling, whether it reasons — is [params], mapped for each attempt's
  /// engine; a null in it asks the server's own, and the default
  /// (`ModelParams.serverDefaults`) asks for nothing at all: no temperature,
  /// no length, no switch. The 0.7 that every signature used to default to is
  /// gone — a call that wants a temperature takes it from its profile.
  Future<String> chat(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async {
    final attempts = _attemptsFor(modelOverride, baseUrlOverride);
    // Scrubbed once per request, whatever the attempts.
    final wireMessages = _wireMessages(messages);
    // Measured without live numbers (D11): the speed shows at the end, and
    // only with llama-server's timings. The clock starts here, before the
    // first attempt: the user waits from now.
    final call = _activity.begin(
      url: attempts.first.$1,
      model: attempts.first.$2,
      streaming: false,
    );
    // What can end this call: the caller's cancel, and the profile's time
    // limit, which here is an error — a reply cannot be kept half.
    final guard = _ReplyGuard(cancelToken);
    // The outcome `end` gets: a cancel stays a cancel, anything else that
    // leaves is an error, a returned reply is ok.
    var how = CallEnd.cancelled;
    final turn = _TextTurn(_gpu, guard);
    try {
      // Why the primary was skipped, while the reserve is being tried.
      DioException? handedOver;
      // What a mute 400 made this request give up: this request only.
      final droppedNow = <ParamGroup>{};
      for (var i = 0; i < attempts.length; i++) {
        final (url, mdl) = attempts[i];
        final isLastAttempt = i == attempts.length - 1;
        final wire = _wireFor(params, url, mdl, droppedNow, streaming: false);
        final sent = wire.sent(tools: false);
        if (!await turn.enter(url)) throw _cancelledBy(guard);
        guard.start(wire.mapped.appTimeLimit);
        try {
          final response = await _dio.post(
            '$url/v1/chat/completions',
            cancelToken: guard.token,
            data: {
              'model': mdl,
              'messages': wireMessages,
              'stream': false,
              ...wire.body,
            },
          );
          call.servedBy(url, mdl, reserve: i > 0);

          final content = _extractContent(response.data);
          if (content == null) {
            throw OllamaException(
              'Invalid response format from chat completions API',
            );
          }
          call.onResponse(response.data);
          _lastBackendUrl = url;
          _notifyServed(url);
          _lastUsage = _parseUsage(response.data);
          _noteServed(response.data, url);
          if (handedOver != null) {
            _notifyFailover(attempts.first, attempts[i], handedOver);
          }
          how = CallEnd.ok;
          return content;
        } on DioException catch (e) {
          // A user cancel is not a failure: never retried on the fallback,
          // never wrapped in a troubleshooting message. The time limit is
          // the app's own cancel, and its own error.
          if (e.type == DioExceptionType.cancel) throw _cancelledBy(guard);
          // Alive, but it refused the request: the body says why before
          // anything is blamed ([_onRejection]), and this same attempt is
          // asked again without what it blamed; an overflow is its own error.
          OllamaException? overflow;
          if (_isRejection(e)) {
            final next = await _onRejection(e, url, mdl, sent, droppedNow);
            if (next.retry) {
              i--;
              continue;
            }
            overflow = next.overflow;
          }
          // The engine was stopped for a generation: ask it again once back.
          if (_isConnectionError(e) && turn.pausedUnder(url)) {
            i--;
            continue;
          }
          if (!isLastAttempt && _isConnectionError(e)) {
            handedOver = e;
            continue;
          }
          final error =
              overflow ??
              (_isNotFound(e)
                  ? await _missingModel(url, mdl) ?? _mapDioError(e, 'chat')
                  : _mapDioError(e, 'chat'));
          if (handedOver != null) {
            _notifyFailover(
              attempts.first,
              attempts[i],
              handedOver,
              failure: error,
            );
          }
          throw error;
        } catch (e) {
          final error = e is OllamaException
              ? e
              : OllamaException('Failed to chat: $e');
          if (handedOver != null) {
            _notifyFailover(
              attempts.first,
              attempts[i],
              handedOver,
              failure: error,
            );
          }
          throw error;
        }
      }
      throw OllamaException('No LLM backend configured');
    } on OllamaCancelledException {
      rethrow;
    } catch (_) {
      how = CallEnd.error;
      rethrow;
    } finally {
      guard.dispose();
      turn.end();
      call.end(how);
    }
  }

  /// What a cancelled request means: the profile's time limit, or someone
  /// cancelling — whoever cancelled the caller's own token always wins.
  static OllamaException _cancelledBy(_ReplyGuard guard) =>
      guard.stopped == _Stop.timeLimit
      ? OllamaReplyTimeLimitException()
      : OllamaCancelledException();

  /// What an Ollama reply with nothing else to stop it is cut at when the
  /// model's own context is not known: 256K tokens, the largest context a
  /// model on this machine is configured with.
  static const int ollamaBackstopTokens = 262144;

  /// Where an attempt's reply is cut for want of any other limit, in deltas
  /// (about a token each on Ollama): its model's context
  /// (`ModelParams.backstopTokens`, from `/api/show`), or
  /// [ollamaBackstopTokens]. Only Ollama needs it — its context shift never
  /// ends a loop, where llama.cpp and DS4 stop at their context — and only
  /// when no `max_tokens` is sent and no time limit is set.
  @visibleForTesting
  static int? backstopFor(ModelParams params, Dialect dialect) {
    if (dialect != Dialect.ollama) return null;
    if (params.maxTokens != null || params.timeLimit != null) return null;
    final context = params.backstopTokens ?? ollamaBackstopTokens;
    return context < 1 ? 1 : context;
  }

  /// The dialect of the attempt that answered.
  Dialect _dialectOf(String url, ModelParams params) =>
      dialectFor(_engineFor(url), params.customDialect);

  /// [lastFinishReason] of a stream that closed without `[DONE]` and without
  /// a finish_reason: a server or proxy that closed the response cleanly
  /// before the reply was over. Before, what had arrived read as a finished
  /// reply. A connection torn down mid-chunk (a backend process killed) is
  /// not this: Dio throws, and that stays a transport error.
  static const _interrupted = 'interrupted';

  /// Why a reply ended, as [lastFinishReason] says it: the app's own reason
  /// first ([appFinish]: it ended the reply itself), then what the backend
  /// said — except that llama-server, whose `t_max_predict_ms` is the time
  /// limit, ends a reply it ran out of time for with `length`. If the
  /// deadline has passed and the reply is still under its token cap [cap],
  /// that `length` was the time.
  @visibleForTesting
  static String? finishReasonFor({
    required String? appFinish,
    required String? finish,
    required bool deadlinePassed,
    required Dialect dialect,
    required int? cap,
    required int generated,
  }) {
    if (appFinish != null) return appFinish;
    if (finish == 'length' &&
        dialect == Dialect.llamacpp &&
        deadlinePassed &&
        (cap == null || generated < cap)) {
      return 'time_limit';
    }
    return finish;
  }

  /// Opens the streaming chat-completions request, walking the failover
  /// [_attempts] at connection time exactly like the non-streaming [chat].
  /// Returns the SSE response plus the URL that accepted the connection.
  /// The SSE body as text, decoded across network chunks.
  ///
  /// Decoding each chunk on its own broke any character the network cut in
  /// half: «perché» arrived as «perch��» whenever TCP split the two bytes
  /// of «é». The chunked decoder carries the half character over.
  static Stream<String> _decodedSse(Response<dynamic> response) =>
      const Utf8Decoder(
        allowMalformed: true,
      ).bind((response.data as ResponseBody).stream.cast<List<int>>());

  /// Shared by [chatStream] and [chatCollected]. [call] is told which
  /// attempt accepted the connection — the reserve moves it off the primary.
  Future<(Response<dynamic>, String)> _postStream(
    List<ChatMessage> messages, {
    required ModelParams params,
    required _ReplyGuard guard,
    required _TextTurn turn,
    bool includeUsage = false,
    List<Map<String, dynamic>>? tools,
    String? modelOverride,
    String? baseUrlOverride,
    InferenceCall? call,
  }) async {
    final attempts = _attemptsFor(modelOverride, baseUrlOverride);
    // Scrubbed once per request, whatever the attempts.
    final wireMessages = _wireMessages(messages);
    DioException? lastConnectionError;
    // Why the primary was skipped, while the reserve is being tried.
    DioException? handedOver;
    // What a mute 400 made this request give up: this request only.
    final droppedNow = <ParamGroup>{};
    for (var i = 0; i < attempts.length; i++) {
      final (url, mdl) = attempts[i];
      // A backend that already rejected `tools` for this (url, model) is not
      // asked again — see [_noNativeTools]; nor is one that a mute 400 made
      // this request give them up for.
      final sendTools =
          tools != null &&
          tools.isNotEmpty &&
          !_noNativeTools.contains('$url|$mdl') &&
          !droppedNow.contains(ParamGroup.tools);
      // The body is this attempt's: llama-server's live counters are the
      // table's streamed rows, and only its dialect carries them.
      final wire = _wireFor(params, url, mdl, droppedNow, streaming: true);
      final sent = wire.sent(tools: sendTools);
      // A generation on the card first: the wait is not the reply's time.
      if (!await turn.enter(url)) throw _cancelledBy(guard);
      // The time limit counts from the send, the prompt's reading included:
      // it is what the user waits for.
      guard.start(wire.mapped.appTimeLimit);
      try {
        final response = await _dio.post(
          '$url/v1/chat/completions',
          cancelToken: guard.token,
          data: {
            'model': mdl,
            'messages': wireMessages,
            'stream': true,
            if (includeUsage) 'stream_options': {'include_usage': true},
            if (sendTools) ...{'tools': tools, 'tool_choice': 'auto'},
            ...wire.body,
          },
          options: Options(responseType: ResponseType.stream),
        );
        _lastModel = mdl;
        call?.servedBy(url, mdl, reserve: i > 0);
        if (handedOver != null) {
          _notifyFailover(attempts.first, attempts[i], handedOver);
        }
        return (response, url);
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) throw _cancelledBy(guard);
        // The backend is alive but refused the request: its body is read
        // before anything is blamed ([_onRejection]). A prompt over the
        // context is an overflow, not a refusal — it used to turn the
        // switches and then native tool calling off for the session, before
        // the runner's 6000-char retry. A body that names a group drops it
        // and remembers; a mute 400 drops the groups one at a time for this
        // request only, the user's extras first and `tools` last because
        // blaming them would turn native tool calling off. Either way this
        // same attempt is asked again, so a model without native tool
        // calling degrades to the fenced-block path instead of failing the
        // run.
        OllamaException? overflow;
        if (_isRejection(e)) {
          final next = await _onRejection(e, url, mdl, sent, droppedNow);
          if (next.retry) {
            i--; // retry this attempt without what was dropped
            continue;
          }
          overflow = next.overflow;
        }
        // The engine was stopped for a generation: ask it again once back.
        if (_isConnectionError(e) && turn.pausedUnder(url)) {
          i--;
          continue;
        }
        if (i < attempts.length - 1 && _isConnectionError(e)) {
          lastConnectionError = e;
          handedOver ??= e;
          continue;
        }
        final error =
            overflow ??
            (_isNotFound(e)
                ? await _missingModel(url, mdl) ??
                      _mapDioError(e, 'stream chat')
                : _mapDioError(e, 'stream chat'));
        if (handedOver != null) {
          _notifyFailover(
            attempts.first,
            attempts[i],
            handedOver,
            failure: error,
          );
        }
        throw error;
      }
    }
    throw _mapDioError(lastConnectionError!, 'stream chat');
  }

  /// Dopo un 404: il server elenca i suoi modelli e [model] non c'è?
  ///
  /// Un 404 da solo non dice se il modello sta caricando o se non esiste:
  /// lo dice `/v1/models`. Se risponde e non lo elenca, è un nome sbagliato
  /// o un modello mai scaricato. Se non risponde, o lo elenca, resta il
  /// 404 di sempre («sta caricando»).
  Future<OllamaModelMissingException?> _missingModel(
    String url,
    String model,
  ) async {
    final List<String> ids;
    try {
      final response = await _dio.get(
        '$url/v1/models',
        options: Options(
          sendTimeout: probeTimeout,
          receiveTimeout: probeTimeout,
        ),
      );
      final data = response.data;
      if (response.statusCode != 200 || data is! Map) return null;
      // Ollama senza nessun modello scaricato elenca `"data": null`, non una
      // lista vuota. Prima quel null si leggeva «non risponde» e un Ollama
      // appena installato, il caso più comune di modello mancante, faceva
      // aspettare dieci minuti «sta caricando».
      final raw = data['data'];
      final list = raw == null && data['object'] == 'list' ? const [] : raw;
      if (list is! List) return null;
      ids = [
        for (final m in list)
          if (m is Map && m['id'] is String) m['id'] as String,
      ];
    } catch (_) {
      return null;
    }
    // Ollama accetta «llama3» per «llama3:latest», ed elenca il secondo.
    final listed =
        ids.contains(model) ||
        (!model.contains(':') && ids.contains('$model:latest'));
    return listed
        ? null
        : OllamaModelMissingException(model, baseUrl: url, available: ids);
  }

  /// A 400/422: the server understood the request enough to refuse it.
  /// What it refused is in the body ([_onRejection]). Deliberately narrow —
  /// a 500 is a server problem, not a capability signal, and must not
  /// disable anything for the session.
  static bool _isRejection(DioException e) {
    final code = e.response?.statusCode;
    return code == 400 || code == 422;
  }

  /// What a refused attempt gets, once its body is read and classified.
  ///
  /// A [ContextOverflow] is the prompt's fault, not a parameter's: nothing
  /// is dropped, nothing remembered, nothing reported, the
  /// [OllamaContextOverflowException] goes to the caller (the agent runner
  /// retries trimmed). [NamedParams] drops the blamed groups and remembers
  /// them for `(url, model)`, as a backend that said so once will say so
  /// again. An [Anonymous] 400 drops the first group still present, in
  /// [ParamGroup] order (the user's extras, the thinking switches, the
  /// engine's extensions, the tools), for this request only — a mute refusal
  /// says nothing about the backend. With nothing left to drop, the original
  /// error stands. Every group given up is reported ([onParamsRejected]):
  /// a refusal is never silent.
  Future<({bool retry, OllamaContextOverflowException? overflow})> _onRejection(
    DioException e,
    String url,
    String model,
    Map<ParamGroup, Set<String>> sent,
    Set<ParamGroup> droppedNow,
  ) async {
    final body = await _errorBody(e);
    // Read once: the stream of a streamed body is gone after this, and the
    // reason must still reach the person when nothing else is left to drop.
    final reason = refusalReasonOf(body);
    if (reason != null) _refusalReasons[e] = reason;
    final verdict = classifyRejection(
      status: e.response?.statusCode,
      body: body,
      sent: sent,
    );
    switch (verdict) {
      case ContextOverflow(:final promptTokens, :final contextTokens):
        return (
          retry: false,
          overflow: OllamaContextOverflowException(
            promptTokens: promptTokens,
            contextTokens: contextTokens,
          ),
        );
      case NamedParams(:final groups, :final keys):
        final key = '$url|$model';
        for (final group in groups) {
          if (group == ParamGroup.tools) {
            _noNativeTools.add(key);
          } else {
            (_refused[key] ??= <ParamGroup>{}).add(group);
          }
        }
        _notifyParamsRejected(
          ParamRejection(
            at: DateTime.now(),
            url: url,
            model: model,
            groups: groups,
            keys: keys,
            remembered: true,
          ),
        );
        return (retry: true, overflow: null);
      case Anonymous():
        for (final group in ParamGroup.values) {
          final keys = sent[group];
          if (keys != null && keys.isNotEmpty) {
            droppedNow.add(group);
            _notifyParamsRejected(
              ParamRejection(
                at: DateTime.now(),
                url: url,
                model: model,
                groups: {group},
                keys: keys,
                remembered: false,
              ),
            );
            return (retry: true, overflow: null);
          }
        }
        return (retry: false, overflow: null);
      case null:
        return (retry: false, overflow: null);
    }
  }

  /// What the backend said when it refused a request, by the exception
  /// that carried it ([_onRejection] reads the body once; [_mapDioError]
  /// puts it in the error the person reads).
  static final Expando<String> _refusalReasons = Expando('refusalReason');

  /// How much of a refused request's body is read, and for how long: an
  /// error message fits in 4 KB and is already there; a body that is not
  /// cannot hold up the retry.
  static const int _errorBodyBytes = kRejectionBodyChars;
  static const Duration _errorBodyWait = Duration(seconds: 2);

  /// The body of a refused request, as text. A non-streaming request's is
  /// already decoded by Dio (a map for JSON, a string otherwise); a streamed
  /// request's is a [ResponseBody] whose stream is still unread. Never
  /// throws: a body that cannot be read is an empty one, which classifies
  /// as anonymous.
  static Future<String> _errorBody(DioException e) async {
    final data = e.response?.data;
    try {
      final text = switch (data) {
        null => '',
        String s => s,
        ResponseBody b => await _readCapped(b.stream),
        List<int> bytes => utf8.decode(bytes, allowMalformed: true),
        _ => jsonEncode(data),
      };
      return text.length > _errorBodyBytes
          ? text.substring(0, _errorBodyBytes)
          : text;
    } catch (_) {
      return '';
    }
  }

  /// At most [_errorBodyBytes] of [stream], waited for at most
  /// [_errorBodyWait]: what arrived by then is what there is.
  static Future<String> _readCapped(Stream<List<int>> stream) async {
    final bytes = <int>[];
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    final subscription = stream.listen(
      (chunk) {
        bytes.addAll(chunk);
        if (bytes.length >= _errorBodyBytes) finish();
      },
      onError: (Object _) => finish(),
      onDone: finish,
      cancelOnError: true,
    );
    await done.future.timeout(_errorBodyWait, onTimeout: () {});
    unawaited(subscription.cancel());
    return utf8.decode(
      bytes.length > _errorBodyBytes
          ? bytes.sublist(0, _errorBodyBytes)
          : bytes,
      allowMalformed: true,
    );
  }

  /// Stream a chat completion via OpenAI Server-Sent Events.
  ///
  /// Failover happens only at connection time (before any token arrives):
  /// once a backend starts streaming, a mid-stream error propagates rather
  /// than silently restarting the answer on another model. [params] as in
  /// [chat].
  ///
  /// The profile's time limit ends the stream normally, with what arrived
  /// and [lastFinishReason] `time_limit`: the user did not cancel, and it is
  /// not an error. Their own cancel wins over it, always.
  Stream<String> chatStream(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    String? modelOverride,
    String? baseUrlOverride,
  }) async* {
    // The body of an `async*` runs in the zone where it is listened, so
    // `begin` here is attributed to the scope that `bind`s the stream.
    final attempts = _attemptsFor(modelOverride, baseUrlOverride);
    final call = _activity.begin(
      url: attempts.first.$1,
      model: attempts.first.$2,
    );
    // What can end this reply: the caller's cancel, and the app's own
    // limits.
    final guard = _ReplyGuard(cancelToken);
    // The default is what a consumer that leaves the `await for` («Ferma»)
    // gets: Dart runs the `finally` at the next `yield`, without an
    // exception, and that is a cancellation. The end of the stream is ok;
    // anything else that leaves is an error.
    var how = CallEnd.cancelled;
    _lastFinishReason = null;
    final turn = _TextTurn(_gpu, guard);
    try {
      final (Response<dynamic>, String) opened;
      try {
        opened = await _postStream(
          messages,
          params: params,
          guard: guard,
          turn: turn,
          // The trailing usage chunk is what lets the chat show real token
          // counts and speed under each answer; servers that don't know the
          // option ignore it (the agent loop has always sent it).
          includeUsage: true,
          modelOverride: modelOverride,
          baseUrlOverride: baseUrlOverride,
          call: call,
        );
      } on OllamaReplyTimeLimitException {
        // The limit ran out before the first byte: a stream with nothing to
        // keep, which ends. Not an error either.
        _lastFinishReason = 'time_limit';
        _lastUsage = null;
        how = CallEnd.ok;
        return;
      }
      final (response, streamingUrl) = opened;
      _lastBackendUrl = streamingUrl;
      _notifyServed(streamingUrl);
      _lastUsage = null;
      final dialect = _dialectOf(streamingUrl, params);

      // llama-server (Qwen) and Ollama send a thinking model's reasoning in
      // its own delta field, not as <think> in the content. Ignored, the chat
      // showed nothing for the whole think — minutes on a hard question — and
      // the reasoning panel never appeared. It is folded back into the stream
      // as <think>…</think>, the form splitReasoning already reads.
      var inThought = false;
      // The backend's own word on why it stopped.
      String? finish;
      // Why the app ended the reply, when it did.
      _Stop? stopped;
      // The deltas that arrived, thought or answer: about a token each.
      var deltas = 0;
      // Whether the stream said it was over (`[DONE]`): without it, and
      // without a finish_reason, the connection closed mid-reply.
      var sawDone = false;
      // The app's own guards: a loop of identical text, and on Ollama the
      // model's context.
      final watch = _Watch(params, dialect);
      var buffer = '';
      try {
        read:
        await for (final piece in _decodedSse(response)) {
          buffer += piece;
          // SSE events are line-delimited; process only complete lines and
          // keep any partial trailing line in the buffer for the next chunk.
          int newlineIndex;
          while ((newlineIndex = buffer.indexOf('\n')) >= 0) {
            final line = buffer.substring(0, newlineIndex).trim();
            buffer = buffer.substring(newlineIndex + 1);
            if (line.isEmpty || !line.startsWith('data:')) continue;
            final payload = line.substring(5).trim();
            if (payload == '[DONE]') {
              sawDone = true;
              break read;
            }
            try {
              final json = jsonDecode(payload);
              // The meter reads the chunk itself, before the empty-choices
              // `continue`: the usage chunk and `prompt_progress` have none.
              call.onEvent(json);
              // Merged, not replaced: with per-token timings a chunk of only
              // `timings` after the usage chunk would drop
              // `completion_tokens`.
              final usage = _parseUsage(json);
              if (usage != null) _lastUsage = usage.mergedOver(_lastUsage);
              _noteServed(json, streamingUrl);
              final choices = json['choices'];
              if (choices is List && choices.isEmpty) continue;
              final reason = json['choices']?[0]?['finish_reason'];
              if (reason is String) {
                finish = reason;
                _lastFinishReason = reason;
              }
              final d = json['choices']?[0]?['delta'];
              final thought = d?['reasoning_content'] ?? d?['reasoning'];
              if (thought is String && thought.isNotEmpty) {
                deltas++;
                yield inThought ? thought : '<think>$thought';
                inThought = true;
                stopped = watch.add(thought, deltas);
                if (stopped != null) {
                  guard.stop(stopped);
                  break read;
                }
              }
              final delta = d?['content'];
              if (delta is String && delta.isNotEmpty) {
                deltas++;
                yield inThought ? '</think>$delta' : delta;
                inThought = false;
                stopped = watch.add(delta, deltas);
                if (stopped != null) {
                  guard.stop(stopped);
                  break read;
                }
              }
            } catch (_) {
              // Skip a malformed SSE chunk rather than aborting the stream.
            }
          }
        }
      } on DioException catch (e) {
        if (e.type != DioExceptionType.cancel) rethrow;
        // Cancelled from outside the stream: the user's cancel, or the
        // app's own limit. Only the second ends the reply with what arrived.
        stopped = guard.stopped ?? (throw OllamaCancelledException());
      }
      if (inThought) yield '</think>';
      _lastFinishReason = finishReasonFor(
        appFinish: stopped?.finish,
        finish: finish ?? (sawDone || stopped != null ? null : _interrupted),
        deadlinePassed: guard.deadlinePassed,
        dialect: dialect,
        cap: params.maxTokens,
        generated:
            _lastUsage?.completionTokens ?? _lastUsage?.predicted ?? deltas,
      );
      how = CallEnd.ok;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) throw OllamaCancelledException();
      how = CallEnd.error;
      throw _mapDioError(e, 'stream chat');
    } on OllamaCancelledException {
      rethrow;
    } catch (e) {
      how = CallEnd.error;
      if (e is OllamaException) rethrow;
      throw OllamaException('Failed to stream chat: $e');
    } finally {
      guard.dispose();
      turn.end();
      call.end(how);
    }
  }

  /// Chat completion over the STREAMING endpoint, returned as one string.
  ///
  /// This is the agent-loop transport: because the response is an SSE stream,
  /// Dio applies [receiveTimeout] BETWEEN chunk reads — a slow-but-alive
  /// generation (DS4 taking many minutes overall) survives, while a truly
  /// stalled backend still fails with [OllamaTimeoutException]. Connection-
  /// time failover is identical to [chatStream]. When the backend honors
  /// `stream_options.include_usage`, the trailing usage chunk lands in
  /// [lastUsage]; otherwise [lastUsage] is null (reset per call, matching
  /// [chat]). A zero-delta stream is an invalid response, not an empty reply.
  /// [params] as in [chat].
  ///
  /// The profile's time limit returns what arrived with [lastFinishReason]
  /// `time_limit`; with nothing to return it throws
  /// [OllamaReplyTimeLimitException]. The caller's cancel wins over it.
  Future<String> chatCollected(
    List<ChatMessage> messages, {
    ModelParams params = ModelParams.serverDefaults,
    CancelToken? cancelToken,
    List<Map<String, dynamic>>? tools,
  }) async {
    _lastUsage = null;
    _lastFinishReason = null;
    _lastToolCalls = const [];
    final attempts = _attemptsFor(null, null);
    final call = _activity.begin(
      url: attempts.first.$1,
      model: attempts.first.$2,
    );
    final guard = _ReplyGuard(cancelToken);
    // As in [chatStream]: a cancel stays a cancel, a reply is ok, anything
    // else that leaves — an empty reply included — is an error.
    var how = CallEnd.cancelled;
    final turn = _TextTurn(_gpu, guard);
    try {
      final (response, url) = await _postStream(
        messages,
        params: params,
        guard: guard,
        turn: turn,
        includeUsage: true,
        tools: tools,
        call: call,
      );
      final dialect = _dialectOf(url, params);

      final text = StringBuffer();
      Usage? usage;
      // The backend's own word on why it stopped. A stream that carries no
      // usage chunk (llama.cpp, by configuration) still ends with
      // `finish_reason: length` when it hit max_tokens: it is the only sign
      // the agent loop has that the reply was cut.
      String? finishReason;
      // Why the app ended the reply, when it did.
      _Stop? stopped;
      // The deltas that arrived, thought or answer: about a token each.
      var deltas = 0;
      // The characters of thought that arrived: not kept, but counted, so a
      // reply that was ALL thought can say how much it was.
      var thoughtChars = 0;
      // The app's own guards, as in [chatStream]. The thought is not kept
      // here, but it is watched: a loop in it holds the GPU all the same.
      final watch = _Watch(params, dialect);
      // Native tool calls arrive fragmented across deltas: each carries an
      // `index`, and sparsely an `id`, a `function.name`, and a PIECE of
      // `function.arguments`. Accumulate by index (a map, not a list — indices
      // can arrive out of order or with gaps) and concatenate the fragments.
      final toolCalls = <int, ({String id, String name, StringBuffer args})>{};
      // As in [chatStream]: no `[DONE]` and no finish_reason is a reply the
      // connection cut.
      var sawDone = false;
      try {
        var buffer = '';
        read:
        await for (final piece in _decodedSse(response)) {
          buffer += piece;
          int newlineIndex;
          while ((newlineIndex = buffer.indexOf('\n')) >= 0) {
            final line = buffer.substring(0, newlineIndex).trim();
            buffer = buffer.substring(newlineIndex + 1);
            if (line.isEmpty || !line.startsWith('data:')) continue;
            final payload = line.substring(5).trim();
            if (payload == '[DONE]') {
              sawDone = true;
              break read;
            }
            try {
              final json = jsonDecode(payload);
              // The meter reads the reasoning and the tool deltas this
              // method drops: the thought reaches the card, never the text
              // the runner sends back to the model.
              call.onEvent(json);
              // Usage first: its chunk carries an EMPTY choices list, so the
              // delta lookup below is not reachable for it. Merged, as in
              // [chatStream].
              final parsedUsage = _parseUsage(json);
              if (parsedUsage != null) usage = parsedUsage.mergedOver(usage);
              _noteServed(json, url);
              final choices = json['choices'];
              if (choices is List && choices.isNotEmpty) {
                final finish = choices.first['finish_reason'];
                if (finish is String) finishReason = finish;
                final delta = choices.first['delta'];
                final content = delta?['content'];
                final thought =
                    delta?['reasoning_content'] ?? delta?['reasoning'];
                if (thought is String && thought.isNotEmpty) {
                  deltas++;
                  thoughtChars += thought.length;
                  stopped = watch.add(thought, deltas);
                }
                if (content is String) {
                  text.write(content);
                  if (content.isNotEmpty) {
                    deltas++;
                    stopped ??= watch.add(content, deltas);
                  }
                }
                _accumulateToolCalls(delta?['tool_calls'], toolCalls);
                if (stopped != null) {
                  guard.stop(stopped);
                  break read;
                }
              }
            } catch (_) {
              // Skip a malformed SSE chunk rather than aborting the stream.
            }
          }
        }
      } on DioException catch (e) {
        if (e.type != DioExceptionType.cancel) throw _mapDioError(e, 'chat');
        // The user's cancel, or the app's own limit: only the second ends
        // the reply with what arrived.
        stopped = guard.stopped ?? (throw OllamaCancelledException());
      } catch (e) {
        if (e is OllamaException) rethrow;
        throw OllamaException('Failed to chat: $e');
      }
      if (finishReason == null && !sawDone && stopped == null) {
        finishReason = _interrupted;
      }

      // A tool-call-only reply legitimately has NO text — that is the normal,
      // desirable shape once native tools are on. Only a stream that produced
      // neither text nor a tool call is an invalid response — or, when the
      // time limit ran out first, a reply that never came. And when the
      // reasoning is all there is and the length cap stopped it, it is the
      // budget that was spent, not a reply that was empty: a `<think>` block
      // that never closed (a model that thinks in its content) is the same.
      final collected = _finishToolCalls(toolCalls);
      final thinkOnly = collected.isEmpty
          ? _thinkOnlyChars(text.toString())
          : 0;
      if ((text.isEmpty || thinkOnly > 0) && collected.isEmpty) {
        final reason = finishReasonFor(
          appFinish: stopped?.finish,
          finish: finishReason,
          deadlinePassed: guard.deadlinePassed,
          dialect: dialect,
          cap: params.maxTokens,
          generated: usage?.completionTokens ?? usage?.predicted ?? deltas,
        );
        // A time limit with nothing at all is a reply that never came; a
        // `<think>` block that was all there was is something to return, as
        // it always was.
        if (stopped == _Stop.timeLimit && text.isEmpty) {
          _lastFinishReason = stopped?.finish;
          throw OllamaReplyTimeLimitException();
        }
        if (reason == 'length' && thoughtChars + thinkOnly > 0) {
          _lastFinishReason = reason;
          throw OllamaReasoningExhaustedException(
            reasoningChars: thoughtChars + thinkOnly,
            // With nothing but reasoning, the completion is the reasoning.
            reasoningTokens: usage?.completionTokens ?? usage?.predicted,
          );
        }
        if (text.isEmpty) {
          // Why it ended is still worth reading by whoever catches this.
          _lastFinishReason = stopped?.finish;
          throw OllamaEmptyReplyException(
            stopped == null
                ? 'Invalid response format from chat completions API'
                : 'The reply was stopped (${stopped.finish}) before any '
                      'text arrived',
          );
        }
      }
      _lastBackendUrl = url;
      _lastUsage = usage;
      _lastFinishReason = finishReasonFor(
        appFinish: stopped?.finish,
        finish: finishReason,
        deadlinePassed: guard.deadlinePassed,
        dialect: dialect,
        cap: params.maxTokens,
        generated: usage?.completionTokens ?? usage?.predicted ?? deltas,
      );
      _lastToolCalls = collected;
      _notifyServed(url);
      how = CallEnd.ok;
      return text.toString();
    } on OllamaCancelledException {
      rethrow;
    } catch (_) {
      how = CallEnd.error;
      rethrow;
    } finally {
      guard.dispose();
      turn.end();
      call.end(how);
    }
  }

  /// The characters of reasoning in [text] when [text] is nothing else: a
  /// `<think>` block, closed or not, with nothing but whitespace after it.
  /// 0 when there is an answer, or no block.
  static int _thinkOnlyChars(String text) {
    const open = '<think>';
    const close = '</think>';
    final t = text.trim();
    if (!t.startsWith(open)) return 0;
    final end = t.indexOf(close);
    if (end < 0) return t.length - open.length;
    return t.substring(end + close.length).trim().isEmpty
        ? end - open.length
        : 0;
  }

  /// Merge one delta's `tool_calls` array into the per-index accumulator.
  /// Every field is optional in any given delta, so each is merged only when
  /// present — overwriting a known name with a later absent one would lose it.
  static void _accumulateToolCalls(
    dynamic raw,
    Map<int, ({String id, String name, StringBuffer args})> into,
  ) {
    if (raw is! List) return;
    for (final entry in raw) {
      if (entry is! Map) continue;
      final index = entry['index'];
      if (index is! int) continue;
      final slot = into.putIfAbsent(
        index,
        () => (id: '', name: '', args: StringBuffer()),
      );
      final id = entry['id'];
      final fn = entry['function'];
      final name = fn is Map ? fn['name'] : null;
      final args = fn is Map ? fn['arguments'] : null;
      if (args is String) slot.args.write(args);
      // id/name are immutable in the record, so re-seat the slot when either
      // shows up in a later delta than the one that created it.
      if ((id is String && id.isNotEmpty && slot.id.isEmpty) ||
          (name is String && name.isNotEmpty && slot.name.isEmpty)) {
        into[index] = (
          id: id is String && id.isNotEmpty ? id : slot.id,
          name: name is String && name.isNotEmpty ? name : slot.name,
          args: slot.args,
        );
      }
    }
  }

  /// Freeze the accumulator into the public shape, dropping anything without
  /// a name: a tool call the model never named is not executable, and passing
  /// it on would surface as a bogus "unknown tool" step.
  static List<NativeToolCall> _finishToolCalls(
    Map<int, ({String id, String name, StringBuffer args})> acc,
  ) {
    final indices = acc.keys.toList()..sort();
    return [
      for (final i in indices)
        if (acc[i]!.name.isNotEmpty)
          NativeToolCall(
            id: acc[i]!.id,
            name: acc[i]!.name,
            arguments: acc[i]!.args.toString(),
          ),
    ];
  }

  /// Parse the OpenAI `usage` map from a chat-completions response body.
  /// Absent or malformed → null: token counts are best-effort telemetry and
  /// must never fail a chat call.
  /// A cloud service names the model that answered (a refusal fallback
  /// answers with another one): that is the model of the usage. Local
  /// engines keep the asked name, whatever their chunks call it.
  void _noteServed(dynamic data, String url) {
    if (data is! Map || CloudProviders.forUrl(url) == null) return;
    final model = data['model'];
    if (model is String && model.isNotEmpty) _lastModel = model;
  }

  static Usage? _parseUsage(dynamic data) {
    if (data is! Map) return null;
    final usage = data['usage'];
    final timings = data['timings'];
    if (usage is! Map && timings is! Map) return null;
    final u = usage is Map ? usage : null;
    final t = timings is Map ? timings : null;
    int? count(Map? m, String key) {
      final v = m?[key];
      return v is int ? v : null;
    }

    double? rate(Map? m, String key) {
      final v = m?[key];
      return v is num ? v.toDouble() : null;
    }

    final details = u?['prompt_tokens_details'];
    return Usage(
      promptTokens: count(u, 'prompt_tokens'),
      completionTokens: count(u, 'completion_tokens'),
      tokensPerSecond: rate(t, 'predicted_per_second'),
      promptProcessed: count(t, 'prompt_n'),
      // llama.cpp's cache, or OpenAI's standard field, which the cloud
      // bridge fills with the tokens read from the prompt cache.
      promptCached:
          count(t, 'cache_n') ??
          count(details is Map ? details : null, 'cached_tokens'),
      predicted: count(t, 'predicted_n'),
      promptTokensPerSecond: rate(t, 'prompt_per_second'),
    );
  }

  /// Extract the assistant text from a chat-completions response body.
  String? _extractContent(dynamic data) {
    if (data is! Map) return null;
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty) return null;
    final message = choices.first['message'];
    if (message is! Map) return null;
    final content = message['content'];
    return content is String ? content : null;
  }

  OllamaException _mapDioError(DioException e, String op) {
    // Lo stato HTTP viaggia con l'errore: il ciclo agente distingue un
    // motore che sta ancora caricando (404/503, si aspetta) da uno che ha
    // rifiutato la richiesta (4xx, aspettare non serve). Prima restava solo
    // il testo.
    final status = e.response?.statusCode;
    // A cloud engine's own failures carry their Italian reason: the cap is
    // its own exception (the chat offers to raise it), the rest says why.
    final cloud = e.error;
    if (cloud is CloudCapReached) {
      return CloudCapException(capUsd: cloud.capUsd, spentUsd: cloud.spentUsd);
    }
    if (cloud is CloudFailure) {
      return OllamaException(cloud.message, statusCode: status);
    }
    if (_isNotFound(e)) {
      return OllamaException(
        'LLM endpoint not found at $baseUrl/v1/chat/completions. '
        'Verify the base URL and that the server is running.',
        statusCode: status,
      );
    }
    if (e.error is SocketException) {
      return OllamaUnreachableException(
        'Cannot reach the LLM server at $baseUrl. Is it running?',
      );
    }
    if (_isConnectionError(e)) {
      return OllamaUnreachableException('Failed to $op: $e');
    }
    if (e.type == DioExceptionType.receiveTimeout) {
      final mins = receiveTimeout.inMinutes;
      return OllamaTimeoutException(
        'The local model did not answer within $mins minutes. Heavy '
        'backends (e.g. DeepSeek on DS4) can take minutes on long prompts; '
        'for interactive work switch to the Ollama backend or shorten the '
        'prompt.',
      );
    }
    final reason = _refusalReasons[e];
    if (reason != null) {
      return OllamaException('HTTP $status: $reason', statusCode: status);
    }
    return OllamaException('Failed to $op: $e', statusCode: status);
  }

  /// Reachability of one specific backend URL: `GET <url>/v1/models`, capped
  /// at 5 seconds regardless of [receiveTimeout]. Never throws — a dead or
  /// broken backend is simply `false`. Used by the per-backend status dots.
  Future<bool> probe(String baseUrl) async {
    try {
      final response = await _dio.get(
        '${_normalizeBaseUrl(baseUrl)}/v1/models',
        options: Options(receiveTimeout: const Duration(seconds: 5)),
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Check if the LLM server is reachable.
  Future<bool> isAvailable() async {
    try {
      final response = await _dio.get('$baseUrl/v1/models');
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }

  /// Il backend sa DAVVERO generare, non solo rispondere sulla porta.
  ///
  /// [isAvailable] e [probe] chiedono `GET /v1/models`: provano che il
  /// server è in piedi e che ha un modello in catalogo, niente di più.
  /// Un backend può superarle e fallire ogni singola richiesta — visto
  /// dal vivo il 2026-09-16, con ds4 che rispondeva `/v1/models` mentre
  /// ogni generazione moriva in `ROCm model arena alloc failed … out of
  /// memory`. Questa chiede un token vero e riporta cosa è successo.
  ///
  /// [timeout] è generoso di proposito: la prima generazione a cache
  /// fredda carica pesi da disco, e la GPU serve una richiesta per
  /// volta — se il Core sta già rispondendo, questa aspetta il suo turno.
  Future<GenerationProbe> probeGeneration({
    Duration timeout = const Duration(seconds: 120),
    String? modelOverride,
  }) async {
    final started = DateTime.now();
    final mdl = modelOverride ?? model;
    try {
      final response = await _dio.post(
        '$baseUrl/v1/chat/completions',
        data: {
          'model': mdl,
          'messages': [
            {'role': 'user', 'content': 'ok'},
          ],
          'max_tokens': 1,
          'temperature': 0,
        },
        options: Options(
          receiveTimeout: timeout,
          sendTimeout: timeout,
          // Un 4xx/5xx è una risposta da leggere, non un'eccezione da
          // tradurre in «irraggiungibile»: il corpo dice perché.
          validateStatus: (_) => true,
        ),
      );
      final elapsed = DateTime.now().difference(started);
      final code = response.statusCode ?? 0;
      if (code != 200) {
        return GenerationProbe.failed(
          'Il backend ha rifiutato la richiesta (HTTP $code): '
          '${_shortBody(response.data)}',
          model: mdl,
          elapsed: elapsed,
        );
      }
      final choices = response.data is Map
          ? (response.data as Map)['choices']
          : null;
      if (choices is! List || choices.isEmpty) {
        return GenerationProbe.failed(
          'Risposta senza contenuto: il server ha accettato la richiesta '
          'ma non ha prodotto nessun token.',
          model: mdl,
          elapsed: elapsed,
        );
      }
      return GenerationProbe.ok(model: mdl, elapsed: elapsed);
    } on DioException catch (e) {
      final elapsed = DateTime.now().difference(started);
      final reason = switch (e.type) {
        DioExceptionType.receiveTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.connectionTimeout =>
          'Nessuna risposta entro ${timeout.inSeconds} s. Il modello '
              'potrebbe essere occupato da un\'altra richiesta, oppure '
              'sta caricando i pesi da disco.',
        DioExceptionType.connectionError =>
          'Non riesco a collegarmi a $baseUrl.',
        _ => e.message ?? e.toString(),
      };
      return GenerationProbe.failed(reason, model: mdl, elapsed: elapsed);
    } catch (e) {
      return GenerationProbe.failed(
        e.toString(),
        model: mdl,
        elapsed: DateTime.now().difference(started),
      );
    }
  }

  /// Il corpo dell'errore, accorciato: serve la riga che spiega, non
  /// mille caratteri di JSON.
  static String _shortBody(Object? data) {
    final text = data is String ? data : jsonEncode(data);
    final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return clean.length <= 200 ? clean : '${clean.substring(0, 200)}…';
  }

  /// True when the primary — or, if configured, the fallback — backend
  /// answers. Availability gates must use this instead of [isAvailable]:
  /// gating on the primary alone would block the chat even though the
  /// request-level failover could serve it.
  /// Reachability probe. Short, explicit timeout — NOT the generation
  /// [receiveTimeout] (20 min): this runs on a poll loop, and an unbounded
  /// probe against a hung backend would pile up in-flight requests forever.
  static const Duration probeTimeout = Duration(seconds: 4);

  Future<bool> isAnyBackendAvailable() async {
    for (final (url, _) in _attempts) {
      // Paused for a generation, not off: a call waits and is then answered.
      if (_gpu.textPaused && GpuLease.isLocal(url)) return true;
      try {
        final response = await _dio.get(
          '$url/v1/models',
          options: Options(
            sendTimeout: probeTimeout,
            receiveTimeout: probeTimeout,
          ),
        );
        if (response.statusCode == 200) {
          _lastBackendUrl = url;
          return true;
        }
      } catch (_) {
        // try the next backend
      }
    }
    return false;
  }

  /// List available model ids.
  Future<List<String>> listModels() async {
    try {
      final response = await _dio.get('$baseUrl/v1/models');
      final data = response.data['data'] as List;
      return data.map((m) => m['id'] as String).toList();
    } catch (e) {
      throw OllamaException('Failed to list models: $e');
    }
  }

  /// List available models with detailed info.
  Future<List<OllamaModel>> listModelsDetailed() async {
    try {
      final response = await _dio.get('$baseUrl/v1/models');
      final data = response.data['data'] as List;
      return data
          .map((m) => OllamaModel.fromOpenAiJson(m as Map<String, dynamic>))
          .toList();
    } catch (e) {
      throw OllamaException('Failed to list models: $e');
    }
  }
}

/// Why the app ended a reply before the backend did. Travels as the reason
/// of the call's [CancelToken], so a cancel that is the app's own is told
/// from the user's.
enum _Stop {
  /// The profile's «Tempo massimo per risposta» ran out.
  timeLimit('time_limit'),

  /// «Fermati se si ripete»: the same stretch of text, three times over.
  repetition('repetition'),

  /// Ollama, with nothing else to stop it, reached the model's context in
  /// deltas: a reply that long is a loop. Reads as the token cap it stands
  /// in for.
  backstop('length');

  const _Stop(this.finish);

  /// What [OllamaService.lastFinishReason] says for it.
  final String finish;
}

/// What can end one call: the caller's cancel and the app's own limits, as
/// one [CancelToken] for Dio and a reason that says which.
///
/// The caller's token is bound to an internal one: the app cancels that one
/// for its limits, the caller keeps cancelling theirs, and a cancel of the
/// caller's always wins — [stopped] is null when they cancelled, whatever
/// the app was doing at the same time.
class _ReplyGuard {
  _ReplyGuard(CancelToken? caller) : _caller = caller {
    if (caller == null) return;
    if (caller.isCancelled) {
      token.cancel(caller.cancelError?.error);
    } else {
      caller.whenCancel.then((e) {
        if (!token.isCancelled) token.cancel(e.error);
      });
    }
  }

  final CancelToken? _caller;

  /// What the request is bound to.
  final CancelToken token = CancelToken();

  final Stopwatch _clock = Stopwatch();
  Duration? _limit;
  Timer? _timer;
  bool _started = false;

  /// Starts the clock, once, at the first request sent: the user waits from
  /// then. A reserve attempt does not restart it.
  void start(Duration? limit) {
    if (_started) return;
    _started = true;
    _clock.start();
    if (limit == null) return;
    _limit = limit;
    _timer = Timer(limit, () => stop(_Stop.timeLimit));
  }

  /// Ends the request: the connection is aborted, so the server is freed.
  void stop(_Stop why) {
    if (!token.isCancelled) token.cancel(why);
  }

  bool get callerCancelled => _caller?.isCancelled ?? false;

  /// Why the app ended the call; null when it did not, or when the caller
  /// cancelled (theirs wins).
  _Stop? get stopped {
    if (callerCancelled) return null;
    final reason = token.cancelError?.error;
    return reason is _Stop ? reason : null;
  }

  /// Whether the time limit has run out by the clock, timer fired or not.
  bool get deadlinePassed {
    final limit = _limit;
    return limit != null && _clock.elapsed >= limit;
  }

  void dispose() => _timer?.cancel();
}

/// One request's place at the card's door ([GpuLease.textCall]): taken once,
/// before the first attempt on a local engine, and kept to the end of the
/// reply. A cloud engine takes none; its local reserve does.
class _TextTurn {
  _TextTurn(this._lease, this._guard);

  final GpuLease _lease;
  final _ReplyGuard _guard;
  LocalTextCall? _call;
  int _pausesSeen = 0;

  /// False when the call was cancelled while it waited.
  Future<bool> enter(String url) async {
    if (_call != null || !GpuLease.isLocal(url)) return true;
    _call = await _lease.textCall(url, cancelled: _guard.token.whenCancel);
    _pausesSeen = _lease.textPauses;
    return _call != null;
  }

  /// The engine at [url] went away under this call because a generation took
  /// the card, now or since [enter] (the error can be read after a short
  /// generation has ended): the place is given up, and [enter] waits for the
  /// engine.
  bool pausedUnder(String url) {
    if (!GpuLease.isLocal(url)) return false;
    if (!_lease.textPaused && _lease.textPauses == _pausesSeen) return false;
    end();
    return true;
  }

  void end() {
    _call?.end();
    _call = null;
  }
}

/// The app's own guards on a reply, fed every delta in the order they
/// arrive, thought and answer alike: a loop of identical text («Fermati se
/// si ripete»), and on Ollama the cut at the model's context. Says what, if
/// anything, should end the reply now.
class _Watch {
  _Watch(ModelParams params, Dialect dialect)
    : _repetition = params.stopOnRepetition ? RepetitionGuard() : null,
      _backstop = OllamaService.backstopFor(params, dialect);

  final RepetitionGuard? _repetition;
  final int? _backstop;

  /// [delta] has arrived; [count] deltas have, it included.
  _Stop? add(String delta, int count) {
    if (_repetition != null && _repetition.add(delta)) {
      return _Stop.repetition;
    }
    final backstop = _backstop;
    if (backstop != null && count >= backstop) return _Stop.backstop;
    return null;
  }
}

/// What one attempt adds to the body, and what a 400 can name in it.
class _Wire {
  _Wire(this.mapped);

  /// The table's body for this attempt's engine, without what it refused.
  final MappedRequest mapped;

  Dialect get dialect => mapped.dialect;

  Map<String, Object> get body => mapped.body;

  /// The keys of each group this attempt carries: what a 400 can name
  /// ([classifyRejection]).
  Map<ParamGroup, Set<String>> sent({required bool tools}) {
    final groups = <ParamGroup, Set<String>>{
      for (final e in mapped.groups.entries) e.key: {...e.value},
    };
    if (tools) groups[ParamGroup.tools] = const {'tools', 'tool_choice'};
    return groups;
  }
}

/// Token usage reported by the backend for the last chat call, when present.
/// One tool call the backend reported natively, via the OpenAI `tool_calls`
/// field, rather than as a ```tool fenced block in the reply text.
///
/// [arguments] is the raw JSON string exactly as the model produced it — it is
/// NOT decoded here. Local models get this JSON wrong in the same ways they
/// get fenced-block JSON wrong, so decoding stays in `ToolCallParser`, which
/// already owns the lenient recovery pass.
class NativeToolCall {
  final String id;
  final String name;
  final String arguments;

  const NativeToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });
}

class Usage {
  final int? promptTokens;
  final int? completionTokens;

  /// Decode speed the backend measured itself (llama.cpp `timings`
  /// `predicted_per_second`). Truer than any client-side estimate: it
  /// excludes prompt processing and network.
  final double? tokensPerSecond;

  /// llama.cpp `timings.prompt_n`: the prompt tokens the GPU actually
  /// re-read. With its cache this is less than [promptTokens], the whole
  /// context (D14) — the two are kept apart, never conflated.
  final int? promptProcessed;

  /// llama.cpp `timings.cache_n`: prompt tokens served from the cache.
  final int? promptCached;

  /// llama.cpp `timings.predicted_n`: the output tokens as the server
  /// counted them — cumulative on every chunk with `timings_per_token`.
  final int? predicted;

  /// llama.cpp `timings.prompt_per_second`: prompt-processing speed.
  final double? promptTokensPerSecond;

  const Usage({
    this.promptTokens,
    this.completionTokens,
    this.tokensPerSecond,
    this.promptProcessed,
    this.promptCached,
    this.predicted,
    this.promptTokensPerSecond,
  });

  /// This usage laid over [older]: per field the newer non-null value wins.
  /// A stream merges its usage chunks instead of replacing them — with
  /// per-token timings every chunk carries `timings`, and one of only
  /// `timings` after the usage chunk would otherwise drop
  /// `completion_tokens`.
  Usage mergedOver(Usage? older) => older == null
      ? this
      : Usage(
          promptTokens: promptTokens ?? older.promptTokens,
          completionTokens: completionTokens ?? older.completionTokens,
          tokensPerSecond: tokensPerSecond ?? older.tokensPerSecond,
          promptProcessed: promptProcessed ?? older.promptProcessed,
          promptCached: promptCached ?? older.promptCached,
          predicted: predicted ?? older.predicted,
          promptTokensPerSecond:
              promptTokensPerSecond ?? older.promptTokensPerSecond,
        );
}

/// Model info from an OpenAI-compatible `/v1/models` entry.
class OllamaModel {
  final String name;
  final int? sizeBytes;
  final DateTime modifiedAt;
  final String? digest;

  OllamaModel({
    required this.name,
    this.sizeBytes,
    required this.modifiedAt,
    this.digest,
  });

  /// Get human readable size. `'—'` when the backend reported no size at
  /// all (unknown is not the same fact as zero — see
  /// docs/superpowers/specs/2026-07-24-settings-ai-models-design.md).
  String get sizeFormatted {
    final bytes = sizeBytes;
    if (bytes == null) return '—';

    const kb = 1024;
    const mb = kb * 1024;
    const gb = mb * 1024;

    if (bytes >= gb) {
      return '${(bytes / gb).toStringAsFixed(2)} GB';
    } else if (bytes >= mb) {
      return '${(bytes / mb).toStringAsFixed(2)} MB';
    } else if (bytes >= kb) {
      return '${(bytes / kb).toStringAsFixed(2)} KB';
    } else {
      return '$bytes B';
    }
  }

  /// Get size in MB, or `null` when the size is unknown.
  int? get sizeMB =>
      sizeBytes == null ? null : (sizeBytes! / (1024 * 1024)).round();

  /// Parse an OpenAI `/v1/models` entry (`{id, created, meta:{size}}`).
  factory OllamaModel.fromOpenAiJson(Map<String, dynamic> json) {
    final meta = json['meta'];
    final created = json['created'];
    return OllamaModel(
      name: json['id'] as String? ?? 'unknown',
      sizeBytes: meta is Map ? meta['size'] as int? : null,
      modifiedAt: created is int
          ? DateTime.fromMillisecondsSinceEpoch(created * 1000)
          : DateTime.now(),
      digest: null,
    );
  }
}

/// Chat message model (OpenAI shape: role + content).
class ChatMessage {
  final String role; // 'system', 'user', 'assistant'
  final String content;

  /// Immagini del messaggio come data URI base64 — solo per messaggi
  /// user verso un modello vision. Vuoto = messaggio di solo testo.
  final List<String> imageDataUris;

  ChatMessage({
    required this.role,
    required this.content,
    this.imageDataUris = const [],
  });

  /// Con immagini il content diventa l'array di parti OpenAI
  /// (`text` + `image_url`): è il formato che ollama /v1 accetta per i
  /// modelli vision. Senza immagini, la stringa di sempre.
  Map<String, dynamic> toJson() => imageDataUris.isEmpty
      ? {'role': role, 'content': content}
      : {
          'role': role,
          'content': [
            {'type': 'text', 'text': content},
            for (final uri in imageDataUris)
              {
                'type': 'image_url',
                'image_url': {'url': uri},
              },
          ],
        };

  factory ChatMessage.system(String content) =>
      ChatMessage(role: 'system', content: content);

  factory ChatMessage.user(String content, {List<String> images = const []}) =>
      ChatMessage(role: 'user', content: content, imageDataUris: images);

  factory ChatMessage.assistant(String content) =>
      ChatMessage(role: 'assistant', content: content);
}

/// Custom exception for local LLM errors.
class OllamaException implements Exception {
  final String message;

  /// The HTTP status the backend answered with, when it answered at all.
  final int? statusCode;

  OllamaException(this.message, {this.statusCode});

  @override
  String toString() => 'OllamaException: $message';
}

/// A project's cloud engine reached its monthly cap: the call did not
/// leave, and the project stops and asks (spec 2026-11-20-cloud-engine-keys,
/// §6.9). Never a reason to move to the local engine by itself.
class CloudCapException extends OllamaException {
  CloudCapException({required this.capUsd, required this.spentUsd})
    : super(CloudCapReached(capUsd: capUsd, spentUsd: spentUsd).message);

  final double capUsd;
  final double spentUsd;
}

/// The request was aborted by its [CancelToken] — a user cancel, not a
/// failure. Callers must not retry or surface it as an error.
class OllamaCancelledException extends OllamaException {
  OllamaCancelledException() : super('Request cancelled');
}

/// The backend stopped producing data within [OllamaService.receiveTimeout].
/// Typed so callers can treat "the model is too slow" differently from a
/// generic failure — in particular, an agent loop must never blind-retry it.
class OllamaTimeoutException extends OllamaException {
  OllamaTimeoutException(super.message);
}

/// The backend answered, but with neither text nor a tool call. Typed so an
/// agent loop can tell «the server is broken right now» from a refusal.
class OllamaEmptyReplyException extends OllamaException {
  OllamaEmptyReplyException(super.message);
}

/// The backend answered, but every token it was allowed went on the
/// reasoning: no text, no tool call, and it stopped at the length cap (the
/// backend's `finish_reason: length`, or the app's own cap). Not a broken
/// server and not a refusal: a step that asked the model to think more than
/// the budget could hold. Still an [OllamaEmptyReplyException], so a catch
/// written for the empty reply keeps working; the agent loop reads it apart
/// (`TransportKind.reasoningExhausted`) and retries the step without
/// reasoning instead of waiting for an engine that never went away (rete7
/// M6/M7, 2026-10-22: 13 calls of 16 384 tokens each, read as «backend
/// down»).
class OllamaReasoningExhaustedException extends OllamaEmptyReplyException {
  /// The characters of reasoning that arrived (`reasoning_content`,
  /// `reasoning`, or a `<think>` block in the content).
  final int reasoningChars;

  /// The tokens the backend counted for the reply, when it counted: with
  /// nothing but reasoning, the whole completion is the reasoning. Null when
  /// the stream carried no usage.
  final int? reasoningTokens;

  OllamaReasoningExhaustedException({
    required this.reasoningChars,
    this.reasoningTokens,
  }) : super(
         'The reply was all reasoning: the token limit was reached before '
         'any text or tool call arrived ($reasoningChars characters of '
         'reasoning${reasoningTokens == null ? '' : ', $reasoningTokens tokens'})',
       );
}

/// No backend answered at all (connection refused, host down). Typed so an
/// agent loop can wait for the engine to come back instead of failing.
class OllamaUnreachableException extends OllamaException {
  OllamaUnreachableException(super.message);
}

/// The reply took longer than the profile's «Tempo massimo per risposta»,
/// and the call has nothing to keep: a non-streaming chat can not hand back
/// half a text, and a stream that has not produced anything yet has none.
/// A stream that already has some ends normally with the text it got and
/// `lastFinishReason` `time_limit`; it is not an error, and the user did not
/// cancel anything.
class OllamaReplyTimeLimitException extends OllamaException {
  OllamaReplyTimeLimitException()
    : super('Tempo massimo per risposta raggiunto');
}

/// Il server risponde, ma il modello chiesto non è tra quelli che elenca
/// in `/v1/models`: un nome sbagliato, o un modello mai scaricato.
///
/// Prima era un 404 come un altro, letto come «sta ancora caricando»: con
/// un nome sbagliato su Ollama l'autopilota aspettava dieci minuti un
/// modello che non sarebbe mai arrivato.
class OllamaModelMissingException extends OllamaException {
  /// Il modello chiesto.
  final String model;

  /// Il server che ha risposto.
  final String baseUrl;

  /// I modelli che quel server elenca.
  final List<String> available;

  OllamaModelMissingException(
    this.model, {
    required this.baseUrl,
    this.available = const [],
  }) : super(
         'Model "$model" not found at $baseUrl '
         '(the server lists: ${available.isEmpty ? 'none' : available.join(', ')})',
         statusCode: 404,
       );
}

/// The backend answered 400 because the prompt is larger than its context
/// window: llama-server's `exceed_context_size_error` («request (70112
/// tokens) exceeds the available context size (65536 tokens)»), DS4's
/// «Prompt has N tokens, but the configured context size is M tokens».
///
/// Not a refusal of any parameter: nothing is turned off for the session.
/// It used to read as one, and an agent step over the slot turned the
/// thinking switches and then native tool calling off for `(url, model)`
/// before the runner's 6000-char retry. The runner reads it as
/// `TransportKind.rejected` and retries trimmed, as it always did.
class OllamaContextOverflowException extends OllamaException {
  /// How many tokens the prompt had, when the backend said.
  final int? promptTokens;

  /// How many tokens the context holds, when the backend said.
  final int? contextTokens;

  OllamaContextOverflowException({this.promptTokens, this.contextTokens})
    : super(
        "The prompt exceeds the model's context window"
        '${promptTokens != null && contextTokens != null ? ' ($promptTokens tokens, the context holds $contextTokens)' : ''}',
        statusCode: 400,
      );
}

/// Esito di [OllamaService.probeGeneration]: il backend ha prodotto un
/// token, oppure non l'ha fatto e questo è il motivo.
class GenerationProbe {
  final bool ok;

  /// Da mostrare all'utente così com'è. In italiano, mai un enum grezzo.
  final String message;

  /// Quanto ci ha messo — utile quanto il sì/no: un backend che genera
  /// in 40 secondi è vivo e inutilizzabile.
  final Duration elapsed;

  /// Il modello a cui è stata chiesta la generazione.
  final String model;

  const GenerationProbe({
    required this.ok,
    required this.message,
    required this.elapsed,
    required this.model,
  });

  factory GenerationProbe.ok({
    required String model,
    required Duration elapsed,
  }) => GenerationProbe(
    ok: true,
    message:
        'Generazione riuscita con $model in '
        '${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s.',
    elapsed: elapsed,
    model: model,
  );

  factory GenerationProbe.failed(
    String reason, {
    required String model,
    required Duration elapsed,
  }) => GenerationProbe(
    ok: false,
    message: reason,
    elapsed: elapsed,
    model: model,
  );
}

/// How a hand-over to the reserve ended.
enum FailoverOutcome { served, failed }

/// One hand-over from the primary engine to the reserve: when, why the
/// primary did not answer, and whether the reserve did.
///
/// Phrased for the user at the source ([cause], [failure] are Italian):
/// the routing view shows them as they are.
class FailoverEvent {
  final DateTime at;
  final String fromUrl;
  final String fromModel;
  final String toUrl;
  final String toModel;

  /// Why the primary was skipped («connessione rifiutata: …»).
  final String cause;
  final FailoverOutcome outcome;

  /// Why the reserve failed too; null when it served.
  final String? failure;

  const FailoverEvent({
    required this.at,
    required this.fromUrl,
    required this.fromModel,
    required this.toUrl,
    required this.toModel,
    required this.cause,
    required this.outcome,
    this.failure,
  });

  /// Only connection-level failures hand over (see `_isConnectionError`),
  /// so these are the causes worth naming.
  static String describeCause(DioException e) {
    final err = e.error;
    // A cloud engine says why it was skipped: no key, credit, overload.
    if (err is CloudFailure) return err.message;
    if (err is SocketException) {
      final refused =
          err.osError?.errorCode == 111 ||
          err.message.toLowerCase().contains('refused') ||
          (err.osError?.message.toLowerCase().contains('refused') ?? false);
      return refused
          ? 'connessione rifiutata: il server non era acceso'
          : 'non raggiungibile (${err.osError?.message ?? err.message})';
    }
    if (e.type == DioExceptionType.connectionTimeout) {
      return 'nessuna risposta alla connessione';
    }
    return 'non raggiungibile';
  }

  /// Why the reserve failed, in one line.
  static String describe(Object failure) {
    if (failure is OllamaModelMissingException) {
      return 'non ha il modello ${failure.model}';
    }
    if (failure is OllamaUnreachableException) {
      return 'non risponde neanche lui';
    }
    if (failure is OllamaTimeoutException) {
      return 'non ha risposto in tempo';
    }
    final text = failure is OllamaException ? failure.message : '$failure';
    return text.length <= 160 ? text : '${text.substring(0, 160)}…';
  }

  Map<String, Object?> toJson() => {
    'at': at.toIso8601String(),
    'fromUrl': fromUrl,
    'fromModel': fromModel,
    'toUrl': toUrl,
    'toModel': toModel,
    'cause': cause,
    'outcome': outcome.name,
    'failure': failure,
  };

  /// Lenient: a stored entry from another build that does not parse is no
  /// event, never an exception.
  static FailoverEvent? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final at = DateTime.tryParse('${raw['at']}');
    String? str(String k) => raw[k] is String ? raw[k] as String : null;
    final outcome = FailoverOutcome.values
        .where((o) => o.name == raw['outcome'])
        .firstOrNull;
    final fromUrl = str('fromUrl'), toUrl = str('toUrl');
    if (at == null || outcome == null || fromUrl == null || toUrl == null) {
      return null;
    }
    return FailoverEvent(
      at: at,
      fromUrl: fromUrl,
      fromModel: str('fromModel') ?? '',
      toUrl: toUrl,
      toModel: str('toModel') ?? '',
      cause: str('cause') ?? '',
      outcome: outcome,
      failure: str('failure'),
    );
  }
}

/// The reason a refused request's [body] gives, for the person: `error.message`
/// (OpenAI's shape, the cloud bridge's too), `error` as a string, or
/// `message`; otherwise the text itself. One line, at most
/// [kRefusalReasonChars] characters; null when there is nothing to say.
String? refusalReasonOf(String body) {
  var text = body.trim();
  if (text.isEmpty) return null;
  try {
    final json = jsonDecode(text);
    if (json is Map) {
      final error = json['error'];
      final picked = error is Map
          ? error['message']
          : (error is String ? error : json['message']);
      if (picked is String && picked.trim().isNotEmpty) text = picked.trim();
    }
  } on FormatException {
    // Not JSON: the text as it is.
  }
  text = text.replaceAll(RegExp(r'\s+'), ' ');
  if (text.length > kRefusalReasonChars) {
    text = '${text.substring(0, kRefusalReasonChars)}…';
  }
  return text;
}

/// How long the reason of a refusal shown to the person may be.
const int kRefusalReasonChars = 300;
