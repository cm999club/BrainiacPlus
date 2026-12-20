import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// Il client di Prometheus per lo storico (F4 spec §7.2): solo loopback, per
// la regola del progetto (gli endpoint sono di questa macchina, di
// proposito), e mai un'eccezione: ogni guasto è un PromDown con il suo
// perché, ogni risposta un PromOk con quando è arrivata. Dart puro.

/// Why a query got no answer.
enum PromFailure {
  /// Nobody on the port, or the connection broke.
  unreachable,

  /// No answer within the time given (or no connection within 1 s).
  timeout,

  /// An HTTP status other than 200, a redirect included.
  httpStatus,

  /// A body that is not JSON.
  notJson,

  /// A body past the bytes allowed.
  tooLarge,

  /// JSON, but not an instant vector (a matrix, a string, no data).
  badShape,

  /// Prometheus said `status` other than `success`.
  promError,
}

/// What a query gives: [PromOk] or [PromDown], never a throw.
sealed class PromResult<T> {
  const PromResult();
}

/// An answer, and when it came (UTC).
final class PromOk<T> extends PromResult<T> {
  const PromOk(this.value, {required this.at});

  final T value;
  final DateTime at;
}

/// No answer: why, and in a few words what was seen (a status code,
/// Prometheus' error), never shown as it is.
final class PromDown<T> extends PromResult<T> {
  const PromDown(this.failure, {this.detail});

  final PromFailure failure;
  final String? detail;

  @override
  String toString() =>
      'PromDown(${failure.name}${detail == null ? '' : ': $detail'})';
}

/// One series of an instant vector: its labels and its value.
class PromSample {
  const PromSample(this.labels, this.value);

  final Map<String, String> labels;
  final double value;

  @override
  bool operator ==(Object other) =>
      other is PromSample &&
      other.value == value &&
      other.labels.length == labels.length &&
      labels.entries.every((e) => other.labels[e.key] == e.value);

  @override
  int get hashCode => Object.hash(
    value,
    Object.hashAllUnordered(labels.entries.map((e) => '${e.key}=${e.value}')),
  );

  @override
  String toString() => 'PromSample($labels, $value)';
}

/// A body that is not what an instant query answers: the [failure] it
/// stands for ([PromFailure.promError] or [PromFailure.badShape]).
class PromFormatException implements Exception {
  const PromFormatException(this.failure, [this.detail]);

  final PromFailure failure;
  final String? detail;

  @override
  String toString() => 'PromFormatException(${failure.name}, $detail)';
}

/// A sample's value as Prometheus writes it (a string, or a number): null
/// for NaN, ±Inf or anything else; 0 for a negative one (a count is never
/// below 0, and `increase()` across a reset can dip there).
double? parsePromValue(Object? raw) {
  final double? value = switch (raw) {
    final num n => n.toDouble(),
    final String s => double.tryParse(s),
    _ => null,
  };
  if (value == null || value.isNaN || value.isInfinite) return null;
  return value < 0 ? 0 : value;
}

/// The samples of an instant query's decoded body (`/api/v1/query`): a
/// sample whose labels are not all strings, or whose value
/// [parsePromValue] refuses, is left out; samples with the same labels
/// add up (two instances of the app after `sum by` should not happen, but
/// a sum is what a count means). A scalar is one sample without labels.
/// Throws [PromFormatException] for a body that is not a success with an
/// instant vector.
List<PromSample> parseInstantQuery(Object? json) {
  if (json is! Map) {
    throw const PromFormatException(PromFailure.badShape, 'not an object');
  }
  if (json['status'] != 'success') {
    final error = json['error'];
    throw PromFormatException(
      PromFailure.promError,
      error is String ? _short(error) : null,
    );
  }
  final data = json['data'];
  if (data is! Map) {
    throw const PromFormatException(PromFailure.badShape, 'no data');
  }
  final type = data['resultType'];
  final result = data['result'];
  if (type == 'scalar') {
    final value = result is List && result.length == 2
        ? parsePromValue(result[1])
        : null;
    return value == null ? const [] : [PromSample(const {}, value)];
  }
  if (type != 'vector' || result is! List) {
    throw PromFormatException(PromFailure.badShape, '$type');
  }
  final sums = <String, (Map<String, String>, double)>{};
  for (final entry in result) {
    if (entry is! Map) continue;
    final metric = entry['metric'];
    final pair = entry['value'];
    if (metric is! Map || pair is! List || pair.length != 2) continue;
    final labels = <String, String>{};
    var strings = true;
    for (final MapEntry(:key, :value) in metric.entries) {
      if (key is! String || value is! String) {
        strings = false;
        break;
      }
      labels[key] = value;
    }
    if (!strings) continue;
    final value = parsePromValue(pair[1]);
    if (value == null) continue;
    final key = (labels.keys.toList()..sort())
        .map((k) => '$k\u0000${labels[k]}')
        .join('\u0001');
    final seen = sums[key];
    sums[key] = seen == null ? (labels, value) : (seen.$1, seen.$2 + value);
  }
  return [
    for (final (labels, value) in sums.values)
      PromSample(Map.unmodifiable(labels), value),
  ];
}

String _short(String text) =>
    text.length <= 200 ? text : '${text.substring(0, 200)}…';

/// Queries a Prometheus on this machine (`127.0.0.1:9090` unless told
/// otherwise), for the history beyond the memory's runs (F4 spec §7).
///
/// Loopback only: a [base] elsewhere is an [ArgumentError] in the
/// constructor, by the project's rule. Every request goes direct (never
/// through `http_proxy`), never follows a redirect, gets 1 s to connect
/// and [timeout] in all, and reads at most [maxBytes]. [instant] never
/// throws.
class PrometheusClient {
  PrometheusClient({
    Uri? base,
    this.timeout = const Duration(seconds: 2),
    this.maxBytes = 256 * 1024,
    HttpClient Function()? httpClient,
  }) : base = base ?? defaultBase,
       _httpClient = httpClient ?? HttpClient.new {
    if (!isLoopback(this.base)) {
      throw ArgumentError.value(
        base.toString(),
        'base',
        'Prometheus must be on loopback (127.0.0.1, ::1, localhost)',
      );
    }
  }

  /// The workstation's Prometheus.
  static final defaultBase = Uri.parse('http://127.0.0.1:9090');

  /// How long a connection may take.
  static const connectTimeout = Duration(seconds: 1);

  /// Whether [uri] is plain HTTP(S) to this machine: 127.0.0.0/8, ::1 or
  /// `localhost`, with no credentials.
  static bool isLoopback(Uri uri) {
    if (uri.scheme != 'http' && uri.scheme != 'https') return false;
    if (uri.userInfo.isNotEmpty) return false;
    final host = uri.host.toLowerCase();
    if (host == 'localhost') return true;
    return InternetAddress.tryParse(host)?.isLoopback ?? false;
  }

  final Uri base;
  final Duration timeout;
  final int maxBytes;
  final HttpClient Function() _httpClient;

  /// The instant query [promql]: its samples, or why there are none.
  Future<PromResult<List<PromSample>>> instant(String promql) async {
    HttpClient? client;
    try {
      client = _httpClient()
        ..connectionTimeout = connectTimeout
        ..findProxy = ((_) => 'DIRECT');
      final uri = base.replace(
        path: '${_trimmed(base.path)}/api/v1/query',
        queryParameters: {'query': promql},
      );
      return await _get(
        client,
        uri,
      ).timeout(timeout, onTimeout: () => const PromDown(PromFailure.timeout));
    } on SocketException catch (e) {
      // Il timeout della connessione arriva come SocketException.
      final timedOut = e.message.toLowerCase().contains('timed out');
      return PromDown(
        timedOut ? PromFailure.timeout : PromFailure.unreachable,
        detail: e.osError?.message ?? e.message,
      );
    } on TimeoutException {
      return const PromDown(PromFailure.timeout);
    } catch (e) {
      return PromDown(PromFailure.unreachable, detail: '${e.runtimeType}');
    } finally {
      // Anche una richiesta ancora in volo dopo il timeout si chiude qui.
      client?.close(force: true);
    }
  }

  Future<PromResult<List<PromSample>>> _get(HttpClient client, Uri uri) async {
    final request = await client.getUrl(uri);
    request
      ..followRedirects = false
      ..headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      unawaited(response.drain<void>().catchError((_) {}));
      return PromDown(PromFailure.httpStatus, detail: '${response.statusCode}');
    }
    if (response.contentLength > maxBytes) {
      unawaited(response.drain<void>().catchError((_) {}));
      return PromDown(
        PromFailure.tooLarge,
        detail: '${response.contentLength}',
      );
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > maxBytes) {
        return PromDown(PromFailure.tooLarge, detail: '> $maxBytes');
      }
      bytes.add(chunk);
    }
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes.takeBytes(), allowMalformed: true));
    } on FormatException {
      return const PromDown(PromFailure.notJson);
    }
    try {
      return PromOk(parseInstantQuery(json), at: DateTime.now().toUtc());
    } on PromFormatException catch (e) {
      return PromDown(e.failure, detail: e.detail);
    }
  }

  static String _trimmed(String path) =>
      path.endsWith('/') ? path.substring(0, path.length - 1) : path;
}
