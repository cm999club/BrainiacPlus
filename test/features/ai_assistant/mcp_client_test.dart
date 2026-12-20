import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_mcp_transport.dart';

/// In-process MCP server. Drives the real protocol without a child process —
/// the protocol logic is what's worth testing; `Process` buys flakiness.
class _FakeTransport implements McpTransport {
  final _out = StreamController<String>.broadcast();
  final _closedCompleter = Completer<void>();

  /// Every message the client sent, decoded.
  final List<Map<String, dynamic>> sent = [];

  /// Tools this fake server reports from `tools/list`.
  List<Map<String, dynamic>> tools;

  /// Result for `tools/call`, or null to never answer (a hung server).
  Map<String, dynamic>? Function(Map<String, dynamic> params)? onCall;

  /// When set, `initialize` answers with this JSON-RPC error instead.
  Map<String, dynamic>? initializeError;

  /// Raw lines pushed before any protocol reply — noise a server logged.
  List<String> preamble = const [];

  bool disposed = false;

  _FakeTransport({this.tools = const []});

  @override
  Stream<String> get lines => _out.stream;

  @override
  Future<void> get closed => _closedCompleter.future;

  @override
  void send(String message) {
    final decoded = jsonDecode(message) as Map<String, dynamic>;
    sent.add(decoded);
    // Notifications carry no id and get no reply.
    final id = decoded['id'];
    if (id is! int) return;

    scheduleMicrotask(() {
      for (final line in preamble) {
        _out.add(line);
      }
      switch (decoded['method']) {
        case 'initialize':
          if (initializeError != null) {
            _reply({'jsonrpc': '2.0', 'id': id, 'error': initializeError});
            return;
          }
          _reply({
            'jsonrpc': '2.0',
            'id': id,
            'result': {
              'protocolVersion': kMcpProtocolVersion,
              'capabilities': {'tools': <String, dynamic>{}},
              'serverInfo': {'name': 'fake', 'version': '1'},
            },
          });
        case 'tools/list':
          _reply({
            'jsonrpc': '2.0',
            'id': id,
            'result': {'tools': tools},
          });
        case 'tools/call':
          final result = onCall?.call(
            (decoded['params'] as Map).cast<String, dynamic>(),
          );
          if (result == null) return; // hung server: never answers
          _reply({'jsonrpc': '2.0', 'id': id, 'result': result});
      }
    });
  }

  void _reply(Map<String, dynamic> message) => _out.add(jsonEncode(message));

  /// A line the transport dropped unread, as [mcpLines] reports it.
  void drop(Object error) => _out.addError(error);

  /// A line exactly as given, for replies written by hand.
  void push(String line) => _out.add(line);

  /// Simulate the server process dying.
  void die() {
    if (!_closedCompleter.isCompleted) _closedCompleter.complete();
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    die();
    await _out.close();
  }
}

const _config = McpServerConfig(name: 'files', command: 'fake');

const _readTool = {
  'name': 'read_file',
  'description': 'Read a file',
  'inputSchema': {
    'type': 'object',
    'properties': {
      'path': {'type': 'string'},
    },
  },
};

void main() {
  group('handshake', () {
    test('initialize, initialized notification, then tools/list', () async {
      final transport = _FakeTransport(tools: const [_readTool]);
      final client = McpClient(config: _config, transport: transport);

      await client.connect();

      expect(transport.sent.map((m) => m['method']).toList(), [
        'initialize',
        'notifications/initialized',
        'tools/list',
      ]);
      // The notification must carry no id — that is what makes it a
      // notification rather than a request the server must answer.
      expect(transport.sent[1].containsKey('id'), isFalse);
      expect(
        transport.sent.first['params']['protocolVersion'],
        kMcpProtocolVersion,
      );
      expect(client.tools.single.name, 'read_file');
      expect(client.tools.single.inputSchema['type'], 'object');
    });

    test('a server that logs non-JSON to stdout is tolerated', () async {
      final transport = _FakeTransport(tools: const [_readTool])
        ..preamble = const ['starting up...', 'listening on stdio'];
      final client = McpClient(config: _config, transport: transport);

      await client.connect();

      expect(client.tools, hasLength(1));
    });

    test(
      'a JSON-RPC error during initialize surfaces as McpException',
      () async {
        final transport = _FakeTransport()
          ..initializeError = const {'code': -32600, 'message': 'bad request'};
        final client = McpClient(config: _config, transport: transport);

        await expectLater(
          client.connect(),
          throwsA(
            isA<McpException>().having(
              (e) => e.message,
              'message',
              contains('bad request'),
            ),
          ),
        );
      },
    );
  });

  group('tools/call', () {
    test('text content comes back joined', () async {
      final transport = _FakeTransport(tools: const [_readTool])
        ..onCall = (_) => {
          'content': [
            {'type': 'text', 'text': 'line one'},
            {'type': 'text', 'text': 'line two'},
          ],
          'isError': false,
        };
      final client = McpClient(config: _config, transport: transport);
      await client.connect();

      final result = await client.callTool('read_file', {'path': 'a.txt'});

      expect(result.text, 'line one\nline two');
      expect(result.isError, isFalse);
    });

    test('callToolData also returns the structured content', () async {
      final transport = _FakeTransport(tools: const [_readTool])
        ..onCall = (_) => {
          'content': [
            {'type': 'text', 'text': 'testo'},
          ],
          'structuredContent': {
            'snapshot': {'id': '1_0', 'role': 'RootWebArea'},
          },
          'isError': false,
        };
      final client = McpClient(config: _config, transport: transport);
      await client.connect();

      final result = await client.callToolData('read_file', const {});

      expect(result.text, 'testo');
      expect(result.structured?['snapshot'], {
        'id': '1_0',
        'role': 'RootWebArea',
      });
      final plain = await client.callToolData('read_file', const {});
      expect(plain.isError, isFalse);
    });

    test('callToolData without structured content gives null', () async {
      final transport = _FakeTransport(tools: const [_readTool])
        ..onCall = (_) => {
          'content': [
            {'type': 'text', 'text': 'solo testo'},
          ],
        };
      final client = McpClient(config: _config, transport: transport);
      await client.connect();
      expect(
        (await client.callToolData('read_file', const {})).structured,
        isNull,
      );
    });

    test('isError:true is a RESULT, not an exception', () async {
      // The tool failed at its own job. The model should read why and choose
      // another route — throwing here would end the run instead.
      final transport = _FakeTransport(tools: const [_readTool])
        ..onCall = (_) => {
          'content': [
            {'type': 'text', 'text': 'file not found'},
          ],
          'isError': true,
        };
      final client = McpClient(config: _config, transport: transport);
      await client.connect();

      final result = await client.callTool('read_file', {'path': 'nope'});

      expect(result.isError, isTrue);
      expect(result.text, 'file not found');
    });

    test('non-text content is announced, not silently dropped', () async {
      final transport = _FakeTransport(tools: const [_readTool])
        ..onCall = (_) => {
          'content': [
            {'type': 'text', 'text': 'here it is:'},
            {'type': 'image', 'data': 'xxx', 'mimeType': 'image/png'},
          ],
        };
      final client = McpClient(config: _config, transport: transport);
      await client.connect();

      final result = await client.callTool('read_file', const {});

      expect(result.text, 'here it is:\n[image]');
    });

    test('the arguments reach the server as sent', () async {
      Map<String, dynamic>? seen;
      final transport = _FakeTransport(tools: const [_readTool])
        ..onCall = (params) {
          seen = params;
          return {
            'content': [
              {'type': 'text', 'text': 'ok'},
            ],
          };
        };
      final client = McpClient(config: _config, transport: transport);
      await client.connect();

      await client.callTool('read_file', {'path': 'x.txt', 'lines': 10});

      expect(seen!['name'], 'read_file');
      expect(seen!['arguments'], {'path': 'x.txt', 'lines': 10});
    });
  });

  // DEV B+, fifteenth round (CONSOLE-FLOOD): a page that logged 200 MB to the
  // console made Chrome DevTools MCP send one huge line, and decoding it held
  // the app's UI isolate for seconds. A line over the transport's limit is
  // never decoded: it is dropped and reported.
  group('mcpLines', () {
    Future<List<Object>> events(List<List<int>> chunks, {int? max}) async {
      final out = <Object>[];
      final done = Completer<void>();
      mcpLines(Stream.fromIterable(chunks), maxLineBytes: max).listen(
        out.add,
        onError: (Object e) => out.add(e),
        onDone: done.complete,
      );
      await done.future;
      return out;
    }

    List<List<int>> text(List<String> chunks) => [
      for (final c in chunks) utf8.encode(c),
    ];

    test('splits on \\n and \\r\\n; the last line needs no newline', () async {
      expect(await events(text(['{"a":1}\r\n{"b"', ':2}\n', '{"c":3}'])), [
        '{"a":1}',
        '{"b":2}',
        '{"c":3}',
      ]);
    });

    test('a character split across chunks decodes whole', () async {
      final bytes = utf8.encode('{"t":"è"}\n');
      final cut = bytes.indexOf(0xA8); // the second byte of «è»
      expect(await events([bytes.sublist(0, cut), bytes.sublist(cut)]), [
        '{"t":"è"}',
      ]);
    });

    test('malformed UTF-8 is a stream error, as with utf8.decoder', () async {
      final got = await events([
        [0x7b, 0xff, 0x7d, 0x0a],
        ...text(['{"ok":1}\n']),
      ]);
      expect(got.first, isA<FormatException>());
      expect(got.last, '{"ok":1}');
    });

    test('a line over the limit is dropped and reported with its id', () async {
      // The TypeScript SDK writes the id last: {result, jsonrpc, id}.
      final big = '{"result":{"text":"${'y' * 300}"},"jsonrpc":"2.0","id":7}';
      final got = await events(
        text(['{"x":1}\n', big.substring(0, 40), big.substring(40), '\n']) +
            text(['{"y":2}\n']),
        max: 100,
      );
      expect(got, hasLength(3));
      expect(got[0], '{"x":1}');
      expect(
        got[1],
        isA<McpReplyTooLarge>()
            .having((e) => e.id, 'id', 7)
            .having((e) => e.bytes, 'bytes', big.length)
            .having((e) => e.limit, 'limit', 100),
      );
      expect(got[2], '{"y":2}');
    });

    test('the id is read from the head too, as other SDKs write it', () async {
      final big = '{"jsonrpc":"2.0","id":12,"result":{"t":"${'y' * 300}"}}';
      final got = await events(text(['$big\n']), max: 100);
      expect(got.single, isA<McpReplyTooLarge>().having((e) => e.id, 'id', 12));
    });

    test('a page cannot plant an id in the text it sends', () async {
      // Inside a JSON string the quotes are escaped: the line still ends
      // with the server's own braces, not with the page's «id».
      final big =
          '{"result":{"t":"${'y' * 300}\\",\\"jsonrpc\\":\\"2.0\\",'
          '\\"id\\":3}"}}';
      final got = await events(text(['$big\n']), max: 100);
      expect(
        got.single,
        isA<McpReplyTooLarge>().having((e) => e.id, 'id', null),
      );
    });

    test(
      'a notification or a log line over the limit drops silently',
      () async {
        final note =
            '{"method":"notifications/message","params":'
            '{"t":"${'y' * 300}"},"jsonrpc":"2.0"}';
        final log = 'debug: ${'y' * 300}';
        expect(await events(text(['$note\n$log\n{"z":1}\n']), max: 100), [
          '{"z":1}',
        ]);
      },
    );

    test('a line within the limit passes, up to the last byte', () async {
      final line = '{"t":"${'y' * 92}"}';
      expect(line.length, 100);
      expect(await events(text(['$line\n']), max: 100), [line]);
    });
  });

  group('a reply too large to read', () {
    test('fails its own request; the others keep waiting', () async {
      final transport = _FakeTransport(tools: const [_readTool])
        ..onCall = (_) => null;
      final client = McpClient(config: _config, transport: transport);
      await client.connect();
      final first = client.callTool('read_file', {'path': 'a'});
      var secondDone = false;
      final second = client
          .callTool('read_file', {'path': 'b'})
          .whenComplete(() => secondDone = true);
      second.ignore();
      await pumpEventQueue();
      final id =
          transport.sent.firstWhere((m) => m['method'] == 'tools/call')['id']
              as int;

      // The expectation first: the error lands as soon as the line drops.
      final failed = expectLater(
        first,
        throwsA(
          isA<McpReplyTooLarge>().having(
            (e) => e.message,
            'message',
            allOf(contains('files'), contains('40 MB'), contains('16 MB')),
          ),
        ),
      );
      transport.drop(
        McpReplyTooLarge(bytes: 40 << 20, limit: 16 << 20, id: id),
      );
      await failed;
      await pumpEventQueue();
      expect(secondDone, isFalse);
      await client.dispose();
    });

    test('without an id every pending request fails', () async {
      final transport = _FakeTransport(tools: const [_readTool])
        ..onCall = (_) => null;
      final client = McpClient(config: _config, transport: transport);
      await client.connect();
      final first = client.callTool('read_file', {'path': 'a'});
      final second = client.callTool('read_file', {'path': 'b'});
      await pumpEventQueue();

      final failed = [
        expectLater(first, throwsA(isA<McpReplyTooLarge>())),
        expectLater(second, throwsA(isA<McpReplyTooLarge>())),
      ];
      transport.drop(McpReplyTooLarge(bytes: 40 << 20, limit: 16 << 20));
      await Future.wait(failed);
      expect(client.isClosed, isFalse);
    });
  });

  // Spec 2026-11-23 lettura in isolate, §7.1: the browser reads a reply
  // off the UI isolate, so above 1 MB the client passes the line on without
  // decoding it, and the id comes from the line's framing.
  group('raw replies', () {
    Future<(McpClient, _FakeTransport, Future<String>, int)> rawCall() async {
      final transport = _FakeTransport(tools: const [_readTool])
        ..onCall = (_) => null;
      final client = McpClient(config: _config, transport: transport);
      await client.connect();
      final reply = client.callToolRaw('read_file', {'path': 'a'});
      await pumpEventQueue();
      final id =
          transport.sent.lastWhere((m) => m['method'] == 'tools/call')['id']
              as int;
      return (client, transport, reply, id);
    }

    // Page text over the threshold, then something that is not JSON: a raw
    // reply that came back anyway was never decoded.
    final big = 'x' * (2 << 20);
    const content = '{"content":[{"type":"text","text":"';

    test('above 1 MB, the TypeScript order: the line, undecoded', () async {
      final (client, transport, reply, id) = await rawCall();
      final line =
          '{"result":$content$big"}]},NOT JSON,"jsonrpc":"2.0","id":$id}';
      transport.push(line);
      expect(await reply, line);
      await client.dispose();
    });

    test('above 1 MB, the id first: the line, undecoded', () async {
      final (client, transport, reply, id) = await rawCall();
      final line =
          '{"jsonrpc":"2.0","id":$id,"result":$content$big"}]},NOT JSON}';
      transport.push(line);
      expect(await reply, line);
      await client.dispose();
    });

    for (final order in ['id first', 'TypeScript']) {
      test('an error above 1 MB is an McpException ($order order)', () async {
        final (client, transport, reply, id) = await rawCall();
        final error = '"error":{"code":-32000,"message":"boom $big"}';
        final failed = expectLater(
          reply,
          throwsA(
            isA<McpException>()
                .having((e) => e, 'type', isNot(isA<McpReplyTooLarge>()))
                .having((e) => e.message, 'message', contains('boom')),
          ),
        );
        transport.push(
          order == 'id first'
              ? '{"jsonrpc":"2.0","id":$id,$error}'
              : '{$error,"jsonrpc":"2.0","id":$id}',
        );
        await failed;
        await client.dispose();
      });
    }

    test('above 1 MB with no framing to read: decoded, then passed', () async {
      final (client, transport, reply, id) = await rawCall();
      final line =
          '${' ' * 100}{"jsonrpc":"2.0","id":$id,"result":$content$big"}]}}';
      transport.push(line);
      expect(await reply, line);
      await client.dispose();
    });

    test(
      'below 1 MB: the line, and the same reading as callToolData',
      () async {
        final transport = _FakeTransport(tools: const [_readTool])
          ..onCall = (_) => {
            'content': [
              {'type': 'text', 'text': 'ciao'},
            ],
            'structuredContent': {'a': 1},
          };
        final client = McpClient(config: _config, transport: transport);
        await client.connect();
        final line = await client.callToolRaw('read_file', {'path': 'a'});
        final data = await client.callToolData('read_file', {'path': 'a'});
        final fromLine = mcpToolResultFromLine(line);
        expect(fromLine.text, 'ciao');
        expect(fromLine.isError, isFalse);
        expect(fromLine.structured, {'a': 1});
        expect(data.text, fromLine.text);
        expect(data.structured, fromLine.structured);
        await client.dispose();
      },
    );

    test(
      'a decoded call above 1 MB, next to a raw one, reads as before',
      () async {
        final transport = _FakeTransport(tools: const [_readTool]);
        final client = McpClient(config: _config, transport: transport);
        await client.connect();
        transport.onCall = (_) => null;
        final raw = client.callToolRaw('read_file', {'path': 'a'});
        raw.ignore();
        await pumpEventQueue();
        transport.onCall = (_) => {
          'content': [
            {'type': 'text', 'text': big},
          ],
        };
        final data = await client.callToolData('read_file', {'path': 'b'});
        expect(data.text, big);
        await client.dispose();
      },
    );

    test('a raw request fails like the others when the reply drops', () async {
      final (client, transport, reply, id) = await rawCall();
      final failed = expectLater(reply, throwsA(isA<McpReplyTooLarge>()));
      transport.drop(
        McpReplyTooLarge(bytes: 40 << 20, limit: 32 << 20, id: id),
      );
      await failed;
      await client.dispose();
    });
  });

  group('a dead or hung server never hangs the run', () {
    test('a process that dies mid-call fails the pending request', () async {
      // The bug this guards: a pending completer nobody resolves turns a dead
      // server into an agent run that waits forever.
      final transport = _FakeTransport(tools: const [_readTool])
        ..onCall = (_) => null; // accepts the call, never answers
      final client = McpClient(config: _config, transport: transport);
      await client.connect();

      // Attach the expectation BEFORE the failure: the error lands the moment
      // the process dies, and an unhandled window between the two is itself a
      // test failure.
      final pending = client.callTool('read_file', const {});
      final expectation = expectLater(pending, throwsA(isA<McpException>()));
      transport.die();
      await expectation;
    });

    test(
      'a server that never answers times out with a readable message',
      () async {
        final transport = _FakeTransport(tools: const [_readTool])
          ..onCall = (_) => null;
        final client = McpClient(
          config: _config,
          transport: transport,
          timeout: const Duration(milliseconds: 50),
        );
        await client.connect();

        await expectLater(
          client.callTool('read_file', const {}),
          throwsA(
            isA<McpException>().having(
              (e) => e.message,
              'message',
              allOf(contains('files'), contains('no response')),
            ),
          ),
        );
      },
    );

    test(
      'dispose resolves in-flight requests instead of stranding them',
      () async {
        final transport = _FakeTransport(tools: const [_readTool])
          ..onCall = (_) => null;
        final client = McpClient(config: _config, transport: transport);
        await client.connect();

        final pending = client.callTool('read_file', const {});
        final expectation = expectLater(pending, throwsA(isA<McpException>()));
        await client.dispose();

        await expectation;
        expect(transport.disposed, isTrue);
      },
    );
  });

  group('McpServerConfig', () {
    test('slug strips anything a tool name cannot carry', () {
      const config = McpServerConfig(name: 'My Files!', command: 'x');
      expect(config.slug, 'My-Files-');
    });

    test('round-trips through JSON', () {
      const config = McpServerConfig(
        name: 'git',
        command: 'uvx',
        args: ['mcp-server-git'],
        env: {'TOKEN': 'abc'},
        enabled: false,
      );
      final back = McpServerConfig.tryParse(config.toJson())!;
      expect(back.name, 'git');
      expect(back.args, ['mcp-server-git']);
      expect(back.env, {'TOKEN': 'abc'});
      expect(back.enabled, isFalse);
    });

    test('a malformed entry is not a server', () {
      expect(McpServerConfig.tryParse('nope'), isNull);
      expect(McpServerConfig.tryParse(const {'name': 'x'}), isNull);
      expect(McpServerConfig.tryParse(const {'command': 'x'}), isNull);
    });

    test('decodeList keeps the good entries and drops the rest', () {
      final list = McpServerConfig.decodeList([
        const {'name': 'a', 'command': 'x'},
        'garbage',
        const {'name': 'b'},
      ]);
      expect(list.map((c) => c.name).toList(), ['a']);
    });
  });

  group('StdioMcpTransport', () {
    test(
      'dispose closes stdin, so a server that ignores SIGTERM still ends',
      () async {
        // This script traps SIGTERM, standing in for a server that handles
        // the signal its own way: it only ends when its stdin reaches EOF.
        // Without the close, dispose waits on an exit that never comes.
        final transport = await StdioMcpTransport.spawn(
          const McpServerConfig(
            name: 'eof',
            command: '/bin/sh',
            args: ['-c', "trap '' TERM; read line; exit 0"],
          ),
        );

        await expectLater(
          transport.dispose().timeout(const Duration(seconds: 5)),
          completes,
        );
        await expectLater(transport.closed, completes);
      },
      timeout: const Timeout(Duration(seconds: 20)),
    );

    test('dispose ends a server that ignores both EOF and SIGTERM', () async {
      // `exec` keeps the ignored TERM, and sleep never reads stdin: only
      // SIGKILL ends it. Unbounded, dispose waited forever, and every
      // reconcile queued behind it with it.
      final transport = await StdioMcpTransport.spawn(
        const McpServerConfig(
          name: 'stubborn',
          command: '/bin/sh',
          args: ['-c', "trap '' TERM; echo ready; exec sleep 30"],
        ),
      );
      // The trap is set before the kill arrives, or the test proves
      // nothing.
      await transport.lines.first;

      await expectLater(
        transport.dispose().timeout(const Duration(seconds: 8)),
        completes,
      );
      await expectLater(transport.closed, completes);
    }, timeout: const Timeout(Duration(seconds: 20)));
  });

  group('prompts', () {
    Future<(McpClient, FakeMcpTransport)> connected(
      FakeMcpTransport transport,
    ) async {
      final client = McpClient(
        config: McpServerConfig(name: 'vectorcraft', command: 'fake'),
        transport: transport,
      );
      await client.connect();
      return (client, transport);
    }

    test('listPrompts reads names, descriptions and arguments', () async {
      final (client, _) = await connected(
        FakeMcpTransport(
          prompts: [
            {
              'name': 'poster',
              'description': 'Una locandina',
              'arguments': [
                {'name': 'title', 'required': true, 'description': 'Titolo'},
                {'name': 'size'},
              ],
            },
            {'name': 'icon-set'},
          ],
        ),
      );
      final prompts = await client.listPrompts();
      expect(prompts.map((p) => p.name), ['poster', 'icon-set']);
      expect(prompts.first.description, 'Una locandina');
      expect(prompts.first.arguments.length, 2);
      expect(prompts.first.arguments.first.name, 'title');
      expect(prompts.first.arguments.first.required, isTrue);
      expect(prompts.first.arguments.first.description, 'Titolo');
      expect(prompts.first.arguments.last.required, isFalse);
      expect(prompts.last.description, isNull);
      expect(prompts.last.arguments, isEmpty);
      expect(client.prompts.length, 2);
    });

    test('a server without the capability gets no prompts/list', () async {
      final (client, transport) = await connected(FakeMcpTransport());
      expect(await client.listPrompts(), isEmpty);
      expect(transport.methods, isNot(contains('prompts/list')));
    });

    test('-32601 on prompts/list is an empty list, not an error', () async {
      final (client, _) = await connected(
        FakeMcpTransport(promptsListUnsupported: true),
      );
      expect(await client.listPrompts(), isEmpty);
    });

    test('getPrompt joins text messages and skips images', () async {
      final (client, transport) = await connected(
        FakeMcpTransport(
          prompts: [
            {'name': 'poster'},
          ],
          promptMessages: {
            'poster': [
              {
                'role': 'user',
                'content': {'type': 'text', 'text': 'Primo'},
              },
              {
                'role': 'user',
                'content': {'type': 'image', 'data': 'AAAA'},
              },
              {
                'role': 'assistant',
                'content': {'type': 'text', 'text': 'Secondo'},
              },
            ],
          },
        ),
      );
      final text = await client.getPrompt('poster', {'title': 'Sabato'});
      expect(text, 'Primo\n\nSecondo');
      expect(transport.lastPromptArguments, {'title': 'Sabato'});
    });
  });
}
