import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../gateway/gateway_token_file.dart';

/// The n8n of BrainiacPlus (spec 2026-12-10-whatsapp-personale-design,
/// F5): the container `n8n` of `~/ai/compose/n8n.yml`, on the loopback only.
final Uri kN8nBaseUrl = Uri.parse('http://127.0.0.1:5678');

/// A workflow as the Automazioni page lists it.
class N8nWorkflow {
  const N8nWorkflow({
    required this.id,
    required this.name,
    required this.active,
    this.updatedAt,
  });

  final String id;
  final String name;
  final bool active;
  final DateTime? updatedAt;

  static N8nWorkflow? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    return N8nWorkflow(
      id: j['id'] as String,
      name: j['name'] is String ? j['name'] as String : '',
      active: j['active'] == true,
      updatedAt: DateTime.tryParse('${j['updatedAt']}')?.toLocal(),
    );
  }
}

/// The last run of a workflow.
class N8nExecution {
  const N8nExecution({required this.id, required this.status, this.startedAt});

  final String id;

  /// n8n's words: `success`, `error`, `running`, `waiting`, `canceled`…
  final String status;
  final DateTime? startedAt;

  bool get failed => status == 'error' || status == 'crashed';

  static N8nExecution? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'];
    if (id == null) return null;
    return N8nExecution(
      id: '$id',
      status: j['status'] is String
          ? j['status'] as String
          : (j['finished'] == true ? 'success' : 'unknown'),
      startedAt: DateTime.tryParse('${j['startedAt']}')?.toLocal(),
    );
  }
}

class N8nException implements Exception {
  const N8nException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// The door to n8n's public API (`/api/v1`). Loopback only, no redirects,
/// the key only in `X-N8N-API-KEY`, 2 MiB at most per answer.
class N8nClient {
  N8nClient({Uri? base, required String apiKey, HttpClient? http})
    : base = base ?? kN8nBaseUrl,
      _key = apiKey,
      _http = http ?? HttpClient() {
    final b = this.base;
    if (b.scheme != 'http' || b.host != '127.0.0.1' || !b.hasPort) {
      throw ArgumentError('n8n si chiama solo su http://127.0.0.1:<porta>.');
    }
    _http.connectionTimeout = const Duration(seconds: 5);
  }

  final Uri base;
  final String _key;
  final HttpClient _http;

  static const maxBodyBytes = 2 * 1024 * 1024;
  static const _timeout = Duration(seconds: 20);

  void close() => _http.close(force: true);

  /// `GET /healthz`: true when n8n answers ok. Needs no key.
  Future<bool> healthy() async {
    try {
      final body = await _send('GET', '/healthz', auth: false);
      return body is Map && body['status'] == 'ok';
    } on N8nException {
      return false;
    }
  }

  Future<List<N8nWorkflow>> workflows() async {
    final body = await _send(
      'GET',
      '/api/v1/workflows',
      query: {'limit': '100'},
    );
    final data = body is Map ? body['data'] : null;
    if (data is! List) throw const N8nException('Risposta illeggibile.');
    return [for (final w in data) ?N8nWorkflow.fromJson(w)];
  }

  /// Turns a workflow on or off (`activate` / `deactivate`).
  Future<void> setActive(String id, bool on) async {
    await _send(
      'POST',
      '/api/v1/workflows/${Uri.encodeComponent(id)}/'
          '${on ? 'activate' : 'deactivate'}',
    );
  }

  Future<N8nExecution?> lastExecution(String workflowId) async {
    final body = await _send(
      'GET',
      '/api/v1/executions',
      query: {'workflowId': workflowId, 'limit': '1'},
    );
    final data = body is Map ? body['data'] : null;
    if (data is! List || data.isEmpty) return null;
    return N8nExecution.fromJson(data.first);
  }

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, String>? query,
    bool auth = true,
  }) async {
    try {
      final req = await _http
          .openUrl(method, base.replace(path: path, queryParameters: query))
          .timeout(_timeout);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (auth) req.headers.set('X-N8N-API-KEY', _key);
      final res = await req.close().timeout(_timeout);
      final bytes = <int>[];
      await for (final chunk in res.timeout(_timeout)) {
        bytes.addAll(chunk);
        if (bytes.length > maxBodyBytes) {
          throw const N8nException('Risposta troppo grande.');
        }
      }
      Object? json;
      final text = utf8.decode(bytes, allowMalformed: true);
      if (text.trim().isNotEmpty) {
        try {
          json = jsonDecode(text);
        } on FormatException {
          json = null;
        }
      }
      if (res.statusCode >= 200 && res.statusCode < 300) return json;
      throw N8nException(switch (res.statusCode) {
        401 => 'La chiave API di n8n non va.',
        403 => 'Questa chiave di n8n non può farlo.',
        404 => 'n8n non conosce questa cosa.',
        _ =>
          (json is Map && json['message'] is String)
              ? json['message'] as String
              : 'n8n ha risposto ${res.statusCode}.',
      }, statusCode: res.statusCode);
    } on N8nException {
      rethrow;
    } on TimeoutException {
      throw const N8nException('n8n non risponde in tempo.');
    } on SocketException {
      throw const N8nException('n8n non è acceso.');
    } on HttpException catch (e) {
      throw N8nException('n8n non risponde: ${e.message}');
    }
  }
}

/// n8n's API key in `~/.brainiac/n8n/api.key`: a secret folder like
/// `whatsapp` (tmpfs in `run`, refused to the file tools, hidden by the
/// scrubbers). The person pastes it from n8n (Settings → n8n API).
class N8nStore {
  N8nStore(String home) : dir = Directory('$home/.brainiac/n8n');

  final Directory dir;
  static const keyFile = 'api.key';

  String? readKey() => readGatewayTokenFile('${dir.path}/$keyFile');

  Future<void> writeKey(String key) {
    final k = key.trim();
    if (k.isEmpty || k.contains(RegExp(r'\s'))) {
      throw ArgumentError('Non è una chiave API.');
    }
    return writeGatewayTokenFile(keyFile, '$k\n', root: dir);
  }

  List<String> knownSecrets() => [
    if (readKey() case final k? when k.length >= 8) k,
  ];
}
