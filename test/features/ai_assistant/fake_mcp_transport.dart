import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';

/// A scripted MCP server for the tests that need one to exist rather than to
/// misbehave: it answers the handshake, lists [tools] and replies [reply] to
/// every `tools/call`. mcp_client_test drives the protocol itself (hung
/// calls, error replies, stdout noise) with its own fake.
class FakeMcpTransport implements McpTransport {
  FakeMcpTransport({
    this.tools = const [],
    this.reply = 'ok',
    this.replyIsError = false,
    this.prompts,
    this.promptsListUnsupported = false,
    this.promptMessages = const {},
  });

  /// A server offering one plain tool per name, in that order.
  FakeMcpTransport.offering(List<String> names, {String reply = 'ok'})
    : this(
        tools: [
          for (final name in names)
            {
              'name': name,
              'description': 'Tool $name.',
              'inputSchema': {'type': 'object'},
            },
        ],
        reply: reply,
      );

  /// What `tools/list` answers.
  final List<Map<String, dynamic>> tools;

  /// The text of every `tools/call` result.
  final String reply;
  final bool replyIsError;

  /// What `prompts/list` answers; null = the server does not declare the
  /// `prompts` capability at all.
  final List<Map<String, dynamic>>? prompts;

  /// Declares `prompts` but answers `prompts/list` with -32601, the way a
  /// server with the capability and no handler does.
  final bool promptsListUnsupported;

  /// `prompts/get` → the `messages` of that prompt, by name.
  final Map<String, List<Map<String, dynamic>>> promptMessages;

  /// Every request method that reached this server, in order.
  final List<String> methods = [];

  /// The arguments of the last `prompts/get`.
  Map<String, dynamic>? lastPromptArguments;

  /// Server-side names of every `tools/call` that reached this server, so a
  /// test can prove a refused call never left the registry.
  final List<String> called = [];

  final _out = StreamController<String>.broadcast();
  final _closed = Completer<void>();

  @override
  Stream<String> get lines => _out.stream;

  @override
  Future<void> get closed => _closed.future;

  /// Write one line to the client, as the server process would.
  void emit(Map<String, dynamic> message) => _out.add(jsonEncode(message));

  /// The process exited without being asked to.
  void die() {
    if (!_closed.isCompleted) _closed.complete();
  }

  @override
  void send(String message) {
    final decoded = jsonDecode(message) as Map<String, dynamic>;
    final id = decoded['id'];
    if (id is! int) return; // a notification: no reply
    methods.add(decoded['method'] as String);
    scheduleMicrotask(() {
      if (decoded['method'] == 'prompts/list' && promptsListUnsupported) {
        emit({
          'jsonrpc': '2.0',
          'id': id,
          'error': {'code': -32601, 'message': 'Method not found'},
        });
        return;
      }
      final result = switch (decoded['method']) {
        'initialize' => {
          'protocolVersion': kMcpProtocolVersion,
          'capabilities': {
            'tools': <String, dynamic>{},
            if (prompts != null || promptsListUnsupported)
              'prompts': <String, dynamic>{},
          },
        },
        'tools/list' => {'tools': tools},
        'tools/call' => _call(decoded['params'] as Map),
        'prompts/list' => {'prompts': prompts ?? const []},
        'prompts/get' => _getPrompt(decoded['params'] as Map),
        _ => null,
      };
      if (result == null) return;
      emit({'jsonrpc': '2.0', 'id': id, 'result': result});
    });
  }

  Map<String, dynamic> _call(Map params) {
    called.add(params['name'] as String);
    return {
      'content': [
        {'type': 'text', 'text': reply},
      ],
      'isError': replyIsError,
    };
  }

  Map<String, dynamic>? _getPrompt(Map params) {
    final args = params['arguments'];
    lastPromptArguments = args is Map ? args.cast<String, dynamic>() : null;
    final messages = promptMessages[params['name']];
    if (messages == null) return null;
    return {'messages': messages};
  }

  @override
  Future<void> dispose() async {
    die();
    await _out.close();
  }
}
