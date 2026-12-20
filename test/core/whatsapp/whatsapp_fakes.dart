import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/process_runner.dart';

/// A tiny OpenWA on 127.0.0.1 for the tests: answers what [routes] says
/// (`'GET /api/health'` → status and JSON body) and records every request.
class FakeOpenWa {
  FakeOpenWa._(this._server);

  final HttpServer _server;
  final routes = <String, (int, Object?)>{};

  /// Answers used once each, in order, before [routes] (a start refused,
  /// then accepted).
  final queued = <String, List<(int, Object?)>>{};
  final requests =
      <({String method, String path, String? key, Object? body})>[];

  Uri get base => Uri.parse('http://127.0.0.1:${_server.port}');

  static Future<FakeOpenWa> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeOpenWa._(server);
    server.listen(fake._handle);
    return fake;
  }

  Future<void> _handle(HttpRequest req) async {
    final text = await utf8.decoder.bind(req).join();
    requests.add((
      method: req.method,
      path: req.uri.path,
      key: req.headers.value('X-API-Key'),
      body: text.isEmpty ? null : jsonDecode(text),
    ));
    final route = '${req.method} ${req.uri.path}';
    final waiting = queued[route];
    final hit = (waiting != null && waiting.isNotEmpty)
        ? waiting.removeAt(0)
        : routes[route];
    final (status, body) = hit ?? (404, {'message': 'Not Found'});
    req.response.statusCode = status;
    if (status >= 300 && status < 400) {
      req.response.headers.set('location', '/elsewhere');
    }
    req.response.headers.contentType = ContentType.json;
    if (body is String) {
      req.response.write(body);
    } else if (body != null) {
      req.response.write(jsonEncode(body));
    }
    await req.response.close();
  }

  Future<void> close() => _server.close(force: true);
}

/// A docker whose `inspect` answers [inspect] (null = no such container)
/// and whose other verbs answer ok; every call is recorded.
class FakeDocker implements ProcessRunner {
  FakeDocker({this.inspect});

  Map<String, Object?>? inspect;
  final calls = <List<String>>[];

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add([executable, ...args]);
    if (args.first == 'inspect') {
      final i = inspect;
      return i == null
          ? const ProcessRunResult.failed(
              'Error: No such object: openwa-personale',
            )
          : ProcessRunResult.ok(jsonEncode(i));
    }
    return const ProcessRunResult.ok('openwa-personale');
  }
}

/// What `docker inspect` says of a container born from [composeFile] as
/// [service].
Map<String, Object?> inspectOf({
  required bool running,
  String service = 'openwa-personale',
  String composeFile = '/h/ai/compose/whatsapp.yml',
}) => {
  'State': {'Running': running, 'Status': running ? 'running' : 'exited'},
  'Config': {
    'Image': 'ghcr.io/rmyndharis/openwa:0.36.0',
    'Labels': {
      'com.docker.compose.service': service,
      'com.docker.compose.project.config_files': composeFile,
    },
  },
  'NetworkSettings': {
    'Ports': {
      '2785/tcp': [
        {'HostIp': '127.0.0.1', 'HostPort': '2790'},
      ],
    },
  },
};

/// A 1×1 PNG as OpenWA sends a code.
const onePixelPng =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
