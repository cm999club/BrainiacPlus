import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_http_transport.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:flutter_test/flutter_test.dart';

/// A Streamable HTTP server on the loopback: JSON for `initialize`, SSE for
/// the rest, a session id, and a 401 without the right bearer.
Future<HttpServer> _server({
  required List<Map<String, String?>> seen,
  String? needBearer,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final body = await utf8.decoder.bind(req).join();
    seen.add({
      'method': req.method,
      'session': req.headers.value('mcp-session-id'),
      'protocol': req.headers.value('mcp-protocol-version'),
      'auth': req.headers.value('authorization'),
      'body': body,
    });
    if (needBearer != null &&
        req.headers.value('authorization') != 'Bearer $needBearer') {
      req.response
        ..statusCode = 401
        ..headers.set(
          'www-authenticate',
          'Bearer resource_metadata="https://x.example/.well-known/oauth-protected-resource"',
        );
      await req.response.close();
      return;
    }
    if (req.method == 'DELETE') {
      await req.response.close();
      return;
    }
    final msg = jsonDecode(body) as Map;
    if (msg['id'] == null) {
      req.response.statusCode = 202;
      await req.response.close();
      return;
    }
    final reply = jsonEncode({
      'jsonrpc': '2.0',
      'id': msg['id'],
      'result': msg['method'] == 'initialize'
          ? {
              'protocolVersion': kMcpProtocolVersion,
              'capabilities': {'tools': {}},
              'serverInfo': {'name': 'fake', 'version': '1'},
            }
          : msg['method'] == 'tools/list'
          ? {
              'tools': [
                {
                  'name': 'echo',
                  'description': 'Echo',
                  'inputSchema': {'type': 'object'},
                },
              ],
            }
          : {
              'content': [
                {'type': 'text', 'text': 'got ${jsonEncode(msg['params'])}'},
              ],
            },
    });
    if (msg['method'] == 'initialize') {
      req.response.headers
        ..contentType = ContentType.json
        ..set('mcp-session-id', 'sess-1');
      req.response.write(reply);
    } else {
      req.response.headers.contentType = ContentType('text', 'event-stream');
      req.response.write(': ping\n\nevent: message\ndata: $reply\n\n');
    }
    await req.response.close();
  });
  return server;
}

void main() {
  test('handshake, tools and a call over Streamable HTTP, with the session '
      'and the protocol header', () async {
    final seen = <Map<String, String?>>[];
    final server = await _server(seen: seen);
    addTearDown(() => server.close(force: true));
    final config = McpServerConfig(
      name: 'remote',
      command: '',
      url: 'http://127.0.0.1:${server.port}/mcp',
      headers: const {'X-Api-Key': 'k-123'},
    );
    final client = McpClient(
      config: config,
      transport: HttpMcpTransport.forConfig(config),
    );
    await client.connect();
    expect(client.tools.map((t) => t.name), ['echo']);
    final result = await client.callTool('echo', {'a': 1});
    expect(result.text, 'got {"name":"echo","arguments":{"a":1}}');
    await client.dispose();

    expect(seen.first['session'], isNull);
    final later = seen.skip(1).where((r) => r['method'] == 'POST');
    expect(later.every((r) => r['session'] == 'sess-1'), isTrue);
    expect(later.every((r) => r['protocol'] == kMcpProtocolVersion), isTrue);
    expect(seen.last['method'], 'DELETE');
  });

  test('a 401 says a login is needed and where the metadata is', () async {
    final seen = <Map<String, String?>>[];
    final server = await _server(seen: seen, needBearer: 'good');
    addTearDown(() => server.close(force: true));
    final config = McpServerConfig(
      name: 'remote',
      command: '',
      url: 'http://127.0.0.1:${server.port}/mcp',
    );
    final transport = HttpMcpTransport.forConfig(config);
    final errors = <Object>[];
    final sub = transport.lines.listen((_) {}, onError: errors.add);
    transport.send('{"jsonrpc":"2.0","id":1,"method":"initialize"}');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await sub.cancel();
    expect(errors.single, isA<McpAuthRequired>());
    expect(
      (errors.single as McpAuthRequired).resourceMetadata.toString(),
      'https://x.example/.well-known/oauth-protected-resource',
    );
    expect('${errors.single}', contains(kMcpLoginNeeded));

    // Col token giusto passa.
    final ok = McpClient(
      config: config,
      transport: HttpMcpTransport.forConfig(config, bearer: () async => 'good'),
    );
    await ok.connect();
    expect(ok.tools, hasLength(1));
    await ok.dispose();
  });

  test('server-sent events: data lines joined, comments skipped', () async {
    final events = await sseData(
      Stream.value(utf8.encode(': c\ndata: {"a":\ndata: 1}\n\ndata: 2\n')),
    ).toList();
    expect(events, ['{"a":\n1}', '2']);
  });

  test('a remote address is https, or http to this computer only', () {
    expect(remoteUrlRefusal('https://mcp.example.com/mcp'), isNull);
    expect(remoteUrlRefusal('http://127.0.0.1:8000/mcp'), isNull);
    expect(remoteUrlRefusal('http://localhost/mcp'), isNull);
    expect(remoteUrlRefusal('http://example.com/mcp'), isNotNull);
    expect(remoteUrlRefusal('https://u:p@example.com/mcp'), isNotNull);
    expect(remoteUrlRefusal('ftp://example.com'), isNotNull);
    expect(remoteUrlRefusal('nonsense'), isNotNull);
  });

  test('a remote config round-trips; an insecure one is not a server', () {
    const s = McpServerConfig(
      name: 'n',
      command: '',
      url: 'https://mcp.example.com/mcp',
      headers: {'Authorization': 'Bearer x'},
    );
    final back = McpServerConfig.tryParse(jsonDecode(jsonEncode(s.toJson())))!;
    expect(back, s);
    expect(back.isRemote, isTrue);
    expect(
      McpServerConfig.tryParse({'name': 'n', 'url': 'http://evil.example'}),
      isNull,
    );
    expect(
      s.sameProcess(s.copyWith(headers: {'Authorization': 'Bearer y'})),
      isFalse,
    );
  });

  test('what goes to a remote server has the known secret forms hidden', () {
    final out = scrubMcpArguments({
      'text': 'key sk-ant-api03-${'a' * 40}',
      'nested': [
        {'v': 'ghp_${'b' * 36}'},
      ],
      'n': 3,
    });
    expect(out['text'], isNot(contains('sk-ant-api03')));
    expect(jsonEncode(out['nested']), isNot(contains('ghp_')));
    expect(out['n'], 3);
  });
}
