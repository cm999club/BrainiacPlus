/// The bridge between the transport and a cloud engine (spec
/// 2026-11-20-cloud-engine-keys, §6.6): a Dio [HttpClientAdapter] under
/// the project's `OllamaService`. The transport keeps building OpenAI
/// requests and reading OpenAI chunks; this adapter speaks Anthropic's
/// native Messages API under it.
///
/// - Requests to another origin pass through untouched: that is the
///   local reserve the same client falls back to.
/// - `GET …/v1/models` is answered from the catalogue, with no network.
/// - `POST …/v1/chat/completions` checks the key and the monthly cap,
///   translates, adds the key on a copy of the request, and translates the
///   stream back. Every exception carries the transport's own options, so
///   no error, log or failover event can hold the key.
/// - A failure that should move to the local engine is raised as a
///   connection error carrying a [CloudUnavailable]: the transport's
///   failover already hands those over.
/// - Every call ends with one line in the spend ledger, a broken stream
///   included (estimated).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'anthropic_request.dart';
import 'anthropic_stream.dart';
import 'cloud_engine_store.dart';
import 'cloud_errors.dart';
import 'cloud_prices.dart';
import 'cloud_provider.dart';
import 'cloud_spend_ledger.dart';
import 'openai_cloud.dart';

/// What the project says when a call is about to leave: where its spend
/// stands, or that the call must not go to the cloud at all.
class CloudGate {
  const CloudGate({
    required this.state,
    required this.capUsd,
    required this.spentUsd,
    this.switchedOff = false,
    this.stopReason,
  });

  final BudgetState state;
  final double capUsd;
  final double spentUsd;

  /// The project no longer uses this service (turned off, exempted for the
  /// month, another service chosen): a run that still holds this client
  /// moves to the local engine.
  final bool switchedOff;

  /// The call stops here, with this text: no cloud, no local.
  final String? stopReason;
}

const Map<String, List<String>> _sseHeaders = {
  Headers.contentTypeHeader: ['text/event-stream'],
};
const Map<String, List<String>> _jsonHeaders = {
  Headers.contentTypeHeader: ['application/json'],
};

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

class CloudBridgeAdapter implements HttpClientAdapter {
  CloudBridgeAdapter({
    required this.provider,
    required this.projectPath,
    required String? Function() keyOf,
    required this.ledger,
    required FutureOr<CloudGate> Function() gate,
    required bool Function(String model) refusalFallback,
    void Function(CloudSpendRecord record)? onRecord,
    HttpClientAdapter? inner,
    DateTime Function()? clock,
  }) : _keyOf = keyOf,
       _gate = gate,
       _refusalFallback = refusalFallback,
       _onRecord = onRecord,
       _inner = inner ?? IOHttpClientAdapter(),
       _clock = clock ?? DateTime.now;

  final CloudProvider provider;
  final String projectPath;
  final CloudSpendLedger ledger;

  final String? Function() _keyOf;
  final FutureOr<CloudGate> Function() _gate;
  final bool Function(String model) _refusalFallback;
  final void Function(CloudSpendRecord record)? _onRecord;
  final HttpClientAdapter _inner;
  final DateTime Function() _clock;

  late final String _origin = Uri.parse(provider.baseUrl).origin;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    if (uri.origin != _origin) {
      return _inner.fetch(options, requestStream, cancelFuture);
    }
    final path = uri.path;
    if (options.method.toUpperCase() == 'GET' && path.endsWith('/v1/models')) {
      return ResponseBody.fromString(
        jsonEncode({
          'object': 'list',
          'data': [
            for (final m in provider.models)
              {'id': m.id, 'object': 'model', 'owned_by': provider.label},
          ],
        }),
        200,
        headers: _jsonHeaders,
      );
    }
    if (options.method.toUpperCase() != 'POST' ||
        !path.endsWith('/v1/chat/completions')) {
      return ResponseBody.fromString(
        jsonEncode({
          'error': {'message': 'not found', 'type': 'not_found_error'},
        }),
        404,
        headers: _jsonHeaders,
      );
    }
    return _chat(options, requestStream, cancelFuture);
  }

  Future<ResponseBody> _chat(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final openAi = await _body(options, requestStream);
    final gate = await _gate();
    if (gate.switchedOff) {
      throw _handOver(
        options,
        const CloudUnavailable('Il progetto è tornato al motore locale'),
      );
    }
    final stop = gate.stopReason;
    if (stop != null) {
      throw DioException(requestOptions: options, error: CloudStopped(stop));
    }
    if (gate.state == BudgetState.capReached) {
      throw DioException(
        requestOptions: options,
        error: CloudCapReached(capUsd: gate.capUsd, spentUsd: gate.spentUsd),
      );
    }
    final key = _keyOf();
    if (key == null || key.isEmpty) {
      throw _handOver(options, CloudUnavailable.missingKey(provider));
    }
    if (!isSendableKey(key)) {
      throw _handOver(
        options,
        CloudUnavailable(
          '${provider.envVar} ha caratteri non validi (uno spazio '
          'invisibile?): ricopiala nel .env del progetto',
        ),
      );
    }
    final model = '${openAi['model'] ?? provider.defaultModel}';
    if (provider.refusesModel(model)) {
      // Never sent, whatever the settings file says: the discount is paid
      // with the project's content.
      final message =
          '$model cede i contenuti del progetto a ${provider.label} per '
          "l'addestramento: BrainiacPlus non lo usa. Scegli un modello "
          'standard nel pannello «Motore AI».';
      throw DioException(
        requestOptions: options,
        error: CloudRejected(
          400,
          jsonEncode({
            'error': {'message': message, 'type': 'invalid_request_error'},
          }),
          message,
        ),
      );
    }
    final streaming = openAi['stream'] == true;
    if (provider.wire == CloudWire.openAiChat) {
      return _chatOpenAi(
        openAi,
        key: key,
        model: model,
        streaming: streaming,
        options: options,
        cancelFuture: cancelFuture,
      );
    }
    final request = toAnthropicRequest(
      openAi,
      refusalFallback: _refusalFallback(model),
    );
    final payload = _bytes(jsonEncode(request.body));
    // A copy of the request with the key: only the upstream ever sees it.
    final upstreamOptions = RequestOptions(
      method: 'POST',
      path: '${provider.baseUrl}/v1/messages',
      headers: {
        'x-api-key': key,
        'anthropic-version': kAnthropicVersion,
        if (request.betas.isNotEmpty) 'anthropic-beta': request.betas.join(','),
        Headers.contentTypeHeader: 'application/json',
        Headers.contentLengthHeader: payload.length,
      },
      responseType: ResponseType.stream,
      // A redirect would carry the key to another address.
      followRedirects: false,
      connectTimeout: options.connectTimeout,
      receiveTimeout: options.receiveTimeout,
      sendTimeout: options.sendTimeout,
    );

    final upstream = await _send(
      upstreamOptions,
      payload,
      options,
      cancelFuture,
    );
    if (upstream.statusCode != 200) {
      return _refused(upstream, options, model);
    }
    return _translated(
      upstream,
      model: model,
      streaming: streaming,
      options: options,
      cancelFuture: cancelFuture,
    );
  }

  /// Sends [payload] upstream. A network failure moves the call to the local
  /// engine; a cancel stays a cancel. Every exception carries [options], the
  /// transport's own, never the copy with the key.
  Future<ResponseBody> _send(
    RequestOptions upstreamOptions,
    Uint8List payload,
    RequestOptions options,
    Future<void>? cancelFuture,
  ) async {
    try {
      return await _inner.fetch(
        upstreamOptions,
        Stream.value(payload),
        cancelFuture,
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) {
        throw DioException.requestCancelled(
          requestOptions: options,
          reason: 'cancelled',
        );
      }
      throw _handOver(options, CloudUnavailable.offline(provider));
    } on SocketException {
      throw _handOver(options, CloudUnavailable.offline(provider));
    } on TimeoutException {
      throw _handOver(options, CloudUnavailable.offline(provider));
    } on HttpException {
      throw _handOver(options, CloudUnavailable.offline(provider));
    } on HandshakeException {
      throw _handOver(options, CloudUnavailable.offline(provider));
    } catch (_) {
      // Anything else the HTTP stack throws may quote the request, key
      // included: its text never travels on.
      throw _handOver(options, CloudUnavailable.offline(provider));
    }
  }

  /// The upstream body of an answer the bridge collects whole before it
  /// returns: Dio's watchdog only times the body it is handed, so the
  /// silence between two chunks is timed here.
  Stream<Uint8List> _watched(ResponseBody upstream, RequestOptions options) =>
      upstream.stream.timeout(
        options.receiveTimeout ?? const Duration(minutes: 20),
        onTimeout: (sink) {
          sink.addError(TimeoutException('no data'));
          sink.close();
        },
      );

  /// A status other than 200: a refused request reaches the transport as
  /// the HTTP error it is, anything else moves to the local engine.
  Future<ResponseBody> _refused(
    ResponseBody upstream,
    RequestOptions options,
    String model,
  ) async {
    final body = await _readCapped(upstream);
    final failure = classifyCloudError(
      provider,
      upstream.statusCode,
      body,
      model: model,
    );
    if (failure is CloudRejected) {
      return ResponseBody.fromString(
        failure.body,
        failure.status,
        headers: _jsonHeaders,
      );
    }
    throw _handOver(options, failure);
  }

  /// The OpenAI wire: the body adjusted for the service, the key as a
  /// Bearer, the service's own path; the answer passes through line by
  /// line while its usage is read.
  Future<ResponseBody> _chatOpenAi(
    Map<String, Object?> openAi, {
    required String key,
    required String model,
    required bool streaming,
    required RequestOptions options,
    required Future<void>? cancelFuture,
  }) async {
    final payload = _bytes(jsonEncode(toOpenAiCloudBody(openAi, provider)));
    // A copy of the request with the key: only the upstream ever sees it.
    final upstreamOptions = RequestOptions(
      method: 'POST',
      path: '${provider.baseUrl}${provider.chatPath}',
      headers: {
        'Authorization': 'Bearer $key',
        Headers.contentTypeHeader: 'application/json',
        Headers.contentLengthHeader: payload.length,
      },
      responseType: ResponseType.stream,
      // A redirect would carry the key to another address.
      followRedirects: false,
      connectTimeout: options.connectTimeout,
      receiveTimeout: options.receiveTimeout,
      sendTimeout: options.sendTimeout,
    );
    final upstream = await _send(
      upstreamOptions,
      payload,
      options,
      cancelFuture,
    );
    if (upstream.statusCode != 200) {
      return _refused(upstream, options, model);
    }

    final tap = OpenAiUsageTap(requestedModel: model);
    // What was sent, for the estimate of an answer without its usage.
    final promptChars = jsonEncode([
      openAi['messages'],
      openAi['tools'],
    ]).length;
    final text = upstream.stream.cast<List<int>>().transform(
      const Utf8Decoder(allowMalformed: true),
    );

    if (!streaming) {
      final whole = _watched(upstream, options)
          .cast<List<int>>()
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      final String answer;
      try {
        answer = await (cancelFuture == null
            ? whole
            : Future.any([
                whole,
                cancelFuture.then<String>(
                  (_) => throw DioException.requestCancelled(
                    requestOptions: options,
                    reason: 'cancelled',
                  ),
                ),
              ]));
      } on DioException {
        _recordOpenAi(tap, promptChars: promptChars);
        rethrow;
      } on TimeoutException {
        _recordOpenAi(tap, promptChars: promptChars);
        throw DioException(
          requestOptions: options,
          error: CloudStreamFailed('${provider.label} non risponde più'),
        );
      } catch (_) {
        _recordOpenAi(tap, promptChars: promptChars);
        throw _handOver(options, CloudUnavailable.offline(provider));
      }
      try {
        final json = jsonDecode(answer);
        if (json is Map) tap.onAnswer(json);
      } catch (_) {}
      _recordOpenAi(tap, promptChars: promptChars);
      return ResponseBody.fromString(answer, 200, headers: _jsonHeaders);
    }

    final controller = StreamController<Uint8List>();
    var finished = false;
    late final StreamSubscription<String> sub;

    void finish({Object? error}) {
      if (finished) return;
      finished = true;
      _recordOpenAi(tap, promptChars: promptChars);
      if (error is DioException) {
        controller.addError(error);
      } else if (error != null) {
        controller.addError(
          DioException(requestOptions: options, error: error),
        );
      }
      controller.close();
    }

    sub = text
        .transform(const LineSplitter())
        .listen(
          (line) {
            if (finished) return;
            if (tap.onLine(line) == TapLine.error) {
              unawaited(sub.cancel());
              finish(
                error: CloudStreamFailed('${provider.label}: ${tap.error}'),
              );
              return;
            }
            controller.add(_bytes('$line\n'));
          },
          onError: (Object _) => finish(
            error: CloudStreamFailed('${provider.label} non raggiungibile'),
          ),
          onDone: () => finish(
            error: tap.done
                ? null
                : CloudStreamFailed(
                    '${provider.label} ha chiuso la risposta a metà',
                  ),
          ),
          cancelOnError: true,
        );

    controller.onCancel = () {
      if (finished) return;
      finished = true;
      unawaited(sub.cancel());
      _recordOpenAi(tap, promptChars: promptChars);
    };
    unawaited(
      cancelFuture?.then((_) {
        if (finished) return;
        unawaited(sub.cancel());
        finish(
          error: DioException.requestCancelled(
            requestOptions: options,
            reason: 'cancelled',
          ),
        );
      }),
    );
    return ResponseBody(controller.stream, 200, headers: _sseHeaders);
  }

  /// The spend of an OpenAI-wire call: its usage, priced by the list or, on
  /// OpenRouter, the cost the service reported. Without a usage (a broken
  /// stream) the tokens are estimated from the characters, and say so.
  void _recordOpenAi(OpenAiUsageTap tap, {required int promptChars}) {
    final seen = tap.usage;
    final usage = seen == null
        ? CloudUsage(
            inputTokens: promptChars ~/ 4,
            outputTokens: tap.streamedChars ~/ 4,
          )
        : cloudUsageOf(seen);
    final reported = seen?['cost'];
    final double usd;
    var estimated = seen == null;
    if (provider.reportsCost && reported is num) {
      usd = reported.toDouble();
    } else {
      final cost = CloudPriceTable.costOf(
        provider.id,
        tap.servedModel,
        usage,
        at: _clock(),
      );
      usd = cost.usd;
      estimated = estimated || cost.estimated;
    }
    _append(
      CloudSpendRecord(
        at: _clock(),
        project: CloudEngineStore.keyFor(projectPath),
        provider: provider.id,
        model: tap.servedModel,
        usage: usage,
        usd: usd,
        estimated: estimated,
      ),
    );
  }

  void _append(CloudSpendRecord record) {
    unawaited(ledger.append(record).catchError((Object _) {}));
    try {
      _onRecord?.call(record);
    } catch (_) {}
  }

  /// A failure that moves the call to the local engine: a connection error,
  /// which is what the transport's failover hands over.
  DioException _handOver(RequestOptions options, CloudFailure failure) =>
      DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
        error: failure,
      );

  Future<Map<String, Object?>> _body(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
  ) async {
    if (requestStream == null) {
      final data = options.data;
      return data is Map ? data.cast<String, Object?>() : <String, Object?>{};
    }
    final bytes = <int>[];
    await for (final chunk in requestStream) {
      bytes.addAll(chunk);
    }
    final json = jsonDecode(utf8.decode(bytes));
    return json is Map ? json.cast<String, Object?>() : <String, Object?>{};
  }

  static Future<String> _readCapped(ResponseBody body) async {
    final out = StringBuffer();
    await for (final piece in body.stream.cast<List<int>>().transform(
      const Utf8Decoder(allowMalformed: true),
    )) {
      out.write(piece);
      if (out.length >= 4096) break;
    }
    final text = out.toString();
    return text.length > 4096 ? text.substring(0, 4096) : text;
  }

  String _streamErrorText(AnthropicStreamError e) =>
      e.type == 'overloaded_error' || e.type == 'api_error'
      ? '${provider.label} è sovraccarico'
      : '${provider.label}: ${e.message}';

  Future<ResponseBody> _translated(
    ResponseBody upstream, {
    required String model,
    required bool streaming,
    required RequestOptions options,
    required Future<void>? cancelFuture,
  }) async {
    final t = AnthropicStreamTranslator(requestedModel: model);
    final controller = StreamController<Uint8List>();
    final acc = streaming ? null : OpenAiChunkAccumulator();
    var finished = false;
    late final StreamSubscription<Map<String, Object?>> sub;

    void emit(Map<String, Object?> chunk) {
      if (acc != null) {
        acc.add(chunk);
      } else {
        controller.add(_bytes('data: ${jsonEncode(chunk)}\n\n'));
      }
    }

    void finish({Object? error, required bool broken}) {
      if (finished) return;
      finished = true;
      _record(t, broken: broken);
      if (error is DioException) {
        controller.addError(error);
      } else if (error is CloudFailure) {
        controller.addError(
          DioException(requestOptions: options, error: error),
        );
      } else if (acc != null) {
        acc.add(t.finalUsageChunk());
        controller.add(
          _bytes(jsonEncode(acc.completion(model: t.servedModel))),
        );
      } else {
        emit(t.finalUsageChunk());
        controller.add(_bytes('data: [DONE]\n\n'));
      }
      controller.close();
    }

    final body = streaming ? upstream.stream : _watched(upstream, options);
    sub =
        anthropicEvents(
          body.cast<List<int>>().transform(
            const Utf8Decoder(allowMalformed: true),
          ),
        ).listen(
          (event) {
            for (final chunk in t.onEvent(event)) {
              emit(chunk);
            }
            final failure = t.failure;
            if (failure is AnthropicStreamError) {
              unawaited(sub.cancel());
              finish(
                error: CloudStreamFailed(_streamErrorText(failure)),
                broken: true,
              );
            }
          },
          onError: (Object e) => finish(
            error: CloudStreamFailed(
              e is TimeoutException
                  ? '${provider.label} non risponde più'
                  : '${provider.label} non raggiungibile',
            ),
            broken: true,
          ),
          onDone: () {
            final failure = t.failure;
            if (failure is AnthropicRefusal) {
              finish(
                error: CloudStreamFailed(refusalMessage(failure.category)),
                broken: false,
              );
            } else if (failure is AnthropicStreamError) {
              finish(
                error: CloudStreamFailed(_streamErrorText(failure)),
                broken: true,
              );
            } else if (t.finishReason == null) {
              finish(
                error: CloudStreamFailed(
                  '${provider.label} ha chiuso la risposta a metà',
                ),
                broken: true,
              );
            } else {
              finish(broken: false);
            }
          },
          cancelOnError: true,
        );

    controller.onCancel = () {
      if (finished) return;
      finished = true;
      unawaited(sub.cancel());
      _record(t, broken: true);
    };
    unawaited(
      cancelFuture?.then((_) {
        if (finished) return;
        unawaited(sub.cancel());
        finish(
          error: DioException.requestCancelled(
            requestOptions: options,
            reason: 'cancelled',
          ),
          broken: true,
        );
      }),
    );

    if (streaming) {
      return ResponseBody(controller.stream, 200, headers: _sseHeaders);
    }
    final bytes = await controller.stream.fold<List<int>>(
      <int>[],
      (all, chunk) => all..addAll(chunk),
    );
    return ResponseBody.fromBytes(bytes, 200, headers: _jsonHeaders);
  }

  void _record(AnthropicStreamTranslator t, {required bool broken}) {
    final List<(String, CloudUsage)> billed;
    if (broken) {
      final u = t.usage;
      final estimatedOut = t.streamedChars ~/ 4;
      billed = [
        (
          t.servedModel,
          CloudUsage(
            inputTokens: u.inputTokens,
            cacheWriteTokens: u.cacheWriteTokens,
            cacheReadTokens: u.cacheReadTokens,
            outputTokens: u.outputTokens > estimatedOut
                ? u.outputTokens
                : estimatedOut,
          ),
        ),
      ];
    } else {
      billed = t.billed;
    }
    var usd = 0.0;
    var estimated = broken;
    var usage = const CloudUsage();
    for (final (m, u) in billed) {
      final cost = CloudPriceTable.costOf(provider.id, m, u, at: _clock());
      usd += cost.usd;
      estimated = estimated || cost.estimated;
      usage = usage + u;
    }
    final record = CloudSpendRecord(
      at: _clock(),
      project: CloudEngineStore.keyFor(projectPath),
      provider: provider.id,
      model: t.servedModel,
      usage: usage,
      usd: usd,
      estimated: estimated,
    );
    _append(record);
  }

  @override
  void close({bool force = false}) => _inner.close(force: force);
}

/// What the service says of [key], asked a free GET (the list of models;
/// OpenRouter's key endpoint): no token spent.
enum KeyCheck { valid, invalid, offline, error }

Future<KeyCheck> verifyCloudKey(
  CloudProvider provider,
  String key, {
  HttpClientAdapter? adapter,
}) async {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
      validateStatus: (_) => true,
    ),
  );
  if (adapter != null) dio.httpClientAdapter = adapter;
  try {
    final response = await dio.get<Object?>(
      '${provider.baseUrl}${provider.keyCheckPath}',
      options: Options(
        followRedirects: false,
        headers: provider.wire == CloudWire.anthropicMessages
            ? {'x-api-key': key, 'anthropic-version': kAnthropicVersion}
            : {'Authorization': 'Bearer $key'},
      ),
    );
    final status = response.statusCode ?? 0;
    if (status == 200) return KeyCheck.valid;
    if (status == 401 || status == 403) return KeyCheck.invalid;
    // Gemini answers a wrong key with a 400.
    if (status == 400 &&
        '${response.data}'.toLowerCase().contains('api key not valid')) {
      return KeyCheck.invalid;
    }
    return KeyCheck.error;
  } on DioException catch (e) {
    final connection =
        e.type == DioExceptionType.connectionError ||
        e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.error is SocketException;
    return connection ? KeyCheck.offline : KeyCheck.error;
  } finally {
    dio.close();
  }
}
