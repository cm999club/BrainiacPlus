import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// NotebookLM on a table: the notebooks of one account behind the addresses
/// of Google's API and of its MCP server, with the answers in the shape they
/// have in Google's documentation and in the server's own tool list
/// (developers.google.com/notebook, read on 2026-12-28).
class FakeNotebook {
  static const token = 'access-1';

  /// Notebook id → title.
  final notebooks = <String, String>{};

  /// Notebook id → its sources, as the API says them.
  final sources = <String, List<Map<String, Object?>>>{};

  /// What was asked: «GET /v1/notebooks», «ask nb-1 domanda».
  final calls = <String>[];

  /// The body of every call that had one.
  final bodies = <String>[];

  /// What the next calls answer instead, first to last.
  final refusals = <(int status, Object body, Map<String, String> headers)>[];

  /// The structured result of `ask_notebook`.
  Map<String, Object?> answer = {'answer': 'Risposta.'};

  /// Answers MCP as a stream of events, as the protocol also allows.
  bool events = false;

  /// The state a new source is born in, and the readings it takes to be read.
  int readings = 0;

  /// Notebooks a page of the list holds.
  int pageSize = 100;

  static Map<String, Object?> error(int code, String status, String message) =>
      {
        'error': {'code': code, 'status': status, 'message': message},
      };

  void refuse(
    int status,
    Object body, {
    Map<String, String> headers = const {},
  }) => refusals.add((status, body, headers));

  /// A client whose every request lands here, with no network.
  http.Client client() => MockClient.streaming((request, body) async {
    final r = handle(
      request.method,
      request.url,
      request.headers,
      await body.toBytes(),
    );
    return http.StreamedResponse(
      Stream.value(utf8.encode(r.body)),
      r.status,
      headers: r.headers,
    );
  });

  /// The same account behind a real socket of this computer: what the checks
  /// on a real Mac and a real Windows PC talk to.
  Future<HttpServer> listen() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final bytes = await request.fold(<int>[], (a, b) => a..addAll(b));
      final headers = <String, String>{};
      request.headers.forEach((k, v) => headers[k] = v.join(', '));
      final r = handle(request.method, request.uri, headers, bytes);
      request.response.statusCode = r.status;
      r.headers.forEach(request.response.headers.set);
      request.response.add(utf8.encode(r.body));
      await request.response.close();
    });
    return server;
  }

  ({int status, String body, Map<String, String> headers}) handle(
    String method,
    Uri url,
    Map<String, String> headers,
    List<int> bytes,
  ) {
    const json = {'content-type': 'application/json'};
    final body = utf8.decode(bytes, allowMalformed: true);
    if (bytes.isNotEmpty) bodies.add(body);
    ({int status, String body, Map<String, String> headers}) say(
      Object? value, [
      int status = 200,
      Map<String, String> more = const {},
    ]) => (
      status: status,
      body: value is String ? value : jsonEncode(value),
      headers: {...json, ...more},
    );

    final path = url.path;
    if (path == '/mcp') {
      final call = jsonDecode(body) as Map<String, dynamic>;
      final args = (call['params'] as Map)['arguments'] as Map;
      calls.add('ask ${args['name']} ${args['query']}');
    } else {
      calls.add('$method $path');
    }
    if (refusals.isNotEmpty) {
      final (status, said, more) = refusals.removeAt(0);
      return say(said, status, more);
    }
    if (headers['authorization'] != 'Bearer $token') {
      return say(
        error(401, 'UNAUTHENTICATED', 'Invalid authentication credentials.'),
        401,
      );
    }
    if (path == '/mcp') {
      final result = jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'result': {
          'content': [
            {'type': 'text', 'text': jsonEncode(answer)},
          ],
          'structuredContent': answer,
        },
      });
      return events
          ? (
              status: 200,
              body: 'event: message\ndata: $result\n\n',
              headers: const {'content-type': 'text/event-stream'},
            )
          : say(result);
    }
    if (path == '/v1/notebooks' && method == 'GET') {
      final from = int.parse(url.queryParameters['pageToken'] ?? '0');
      final all = notebooks.entries.toList();
      final to = from + pageSize;
      return say({
        if (all.isNotEmpty)
          'notebooks': [
            for (final n in all.skip(from).take(pageSize))
              {'name': 'notebooks/${n.key}', 'displayName': n.value},
          ],
        if (to < all.length) 'nextPageToken': '$to',
      });
    }
    if (path == '/v1/notebooks') {
      final id = 'nb-new${notebooks.length}';
      final title = (jsonDecode(body) as Map)['displayName'] as String;
      notebooks[id] = title;
      return say({'name': 'notebooks/$id', 'displayName': title});
    }
    final match = RegExp(
      r'^(?:/upload)?/v1/notebooks/([^/]+)/sources(:upload)?$',
    ).firstMatch(path);
    final id = match?[1];
    if (id == null || !notebooks.containsKey(id)) {
      return say(error(404, 'NOT_FOUND', 'Requested entity not found.'), 404);
    }
    final held = sources[id] ??= [];
    if (method == 'GET') {
      if (readings > 0 && --readings == 0) {
        for (final s in held) {
          if (s['state'] == 'PROCESSING') s['state'] = 'ACTIVE';
        }
      }
      return say({if (held.isNotEmpty) 'sources': held});
    }
    final made = <String, Object?>{
      'name': 'notebooks/$id/sources/s${held.length + 1}',
      'state': readings > 0 ? 'PROCESSING' : 'ACTIVE',
      ...switch (match![2]) {
        null => {
          'displayName': 'Pagina ${held.length + 1}',
          'originalUrl':
              ((jsonDecode(body) as Map)['webContent'] as Map)['url'],
        },
        _ => {
          'displayName': RegExp(
            r'"displayName":"([^"]*)"',
          ).firstMatch(body)![1],
        },
      },
    };
    held.add(made);
    return say(made);
  }
}

/// Sends to a server of this computer what was going to Google.
class RedirectedClient extends http.BaseClient {
  RedirectedClient(this.port);

  final int port;
  final _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final to = request.url.replace(
      scheme: 'http',
      host: '127.0.0.1',
      port: port,
    );
    final sent = http.StreamedRequest(request.method, to)
      ..headers.addAll(request.headers)
      ..contentLength = request.contentLength
      ..followRedirects = request.followRedirects;
    request.finalize().pipe(sent.sink);
    return _inner.send(sent);
  }

  @override
  void close() => _inner.close();
}
