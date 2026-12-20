import 'package:dio/dio.dart';

import '../model_params/param_probe.dart';

/// The HTTP of «Prova sul motore», through Dio: the engine's chat completion
/// and the few small reads next to it (`/slots`, `/api/ps`, `/api/show`).
///
/// A 4xx or 5xx is an answer the probe reads, never an exception — the body
/// says what the engine refused. An engine that does not answer is a
/// [ProbeHttpException] in the words the screen shows; «Annulla» is a
/// [ProbeCancelled].
class DioProbeHttp implements ProbeHttp {
  DioProbeHttp({Dio? dio})
    : _dio =
          dio ?? Dio(BaseOptions(connectTimeout: const Duration(seconds: 10)));

  final Dio _dio;

  @override
  Future<ProbeHttpResponse> postJson(
    String url,
    Map<String, Object?> body, {
    required Duration timeout,
    ProbeCancel? cancel,
  }) async {
    final token = CancelToken();
    cancel?.onCancel(token.cancel);
    try {
      final response = await _dio.post<Object?>(
        url,
        data: body,
        cancelToken: token,
        options: Options(
          sendTimeout: timeout,
          receiveTimeout: timeout,
          // A refusal is a reading, not a failure.
          validateStatus: (_) => true,
        ),
      );
      return ProbeHttpResponse(response.statusCode ?? 0, response.data);
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) throw const ProbeCancelled();
      throw ProbeHttpException(
        _reason(e, url, timeout),
        timedOut: _timedOut(e),
      );
    }
  }

  @override
  Future<Object?> getJson(
    String url, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    try {
      final response = await _dio.get<Object?>(
        url,
        options: Options(
          sendTimeout: timeout,
          receiveTimeout: timeout,
          validateStatus: (status) => status == 200,
        ),
      );
      return response.data;
    } catch (_) {
      // Whatever went wrong, there is nothing to read.
      return null;
    }
  }

  static bool _timedOut(DioException e) =>
      e.type == DioExceptionType.receiveTimeout ||
      e.type == DioExceptionType.sendTimeout ||
      e.type == DioExceptionType.connectionTimeout;

  static String _reason(DioException e, String url, Duration timeout) {
    if (_timedOut(e)) {
      return 'Nessuna risposta entro ${timeout.inSeconds} s. Il modello '
          'potrebbe essere occupato da un\'altra richiesta, oppure sta '
          'caricando i pesi da disco.';
    }
    if (e.type == DioExceptionType.connectionError) {
      final uri = Uri.tryParse(url);
      final where = uri == null || !uri.hasAuthority
          ? url
          : '${uri.scheme}://${uri.authority}';
      return 'Non riesco a collegarmi a $where.';
    }
    return e.message ?? e.toString();
  }
}
