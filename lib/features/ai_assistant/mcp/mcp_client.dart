import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../core/config/app_version.dart';
import 'mcp_server_config.dart';
import 'mcp_launch_path.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// MCP protocol revision this client speaks during the handshake.
const String kMcpProtocolVersion = '2025-06-18';

/// One tool an MCP server exposes.
class McpTool {
  /// The server's own name for it (`read_file`), NOT namespaced.
  final String name;
  final String description;

  /// JSON Schema for the tool's arguments, passed through to the model
  /// untouched — the server owns this contract, not us.
  final Map<String, dynamic> inputSchema;

  /// The server's own `annotations.readOnlyHint`: the tool says it does not
  /// change its environment. A hint, not a guarantee — the registry believes
  /// it only for a server the person marked trusted.
  final bool readOnly;

  const McpTool({
    required this.name,
    required this.description,
    required this.inputSchema,
    this.readOnly = false,
  });
}

/// The byte pipe to one MCP server. Abstracted so tests drive the protocol
/// without spawning a process — the protocol logic is what's worth testing,
/// and `Process` in a unit test buys flakiness, not confidence.
abstract class McpTransport {
  /// Newline-delimited messages coming back from the server.
  Stream<String> get lines;

  /// Write one message (no trailing newline; the transport adds it).
  void send(String message);

  /// Completes when the server process ends, for any reason.
  Future<void> get closed;

  Future<void> dispose();
}

/// [McpTransport] backed by a real child process over stdin/stdout.
class StdioMcpTransport implements McpTransport {
  final Process _process;
  final Stream<String> _lines;
  final Completer<void> _closed = Completer<void>();

  StdioMcpTransport._(this._process, this._lines) {
    // Never let the exit go unobserved: `closed` is what unblocks callers
    // waiting on a server that died.
    _process.exitCode.whenComplete(() {
      if (!_closed.isCompleted) _closed.complete();
    });
  }

  /// Starts [config]'s server. A reply line over [maxLineBytes] is dropped
  /// unread ([mcpLines]); null leaves lines unbounded.
  static Future<StdioMcpTransport> spawn(
    McpServerConfig config, {
    int? maxLineBytes,
  }) async {
    final launch = resolveMcpLaunch(config.command);
    final process = await Process.start(
      launch.executable,
      config.args,
      environment: {pathVariableName(): launch.path, ...config.env},
      // Inherit the parent environment plus `env`; an MCP server usually
      // needs PATH to find its own runtime.
      includeParentEnvironment: true,
      // A Windows `.cmd` (npx.cmd) only starts through the shell.
      runInShell: launch.shell,
    );
    // stderr is the server's log channel, not part of the protocol. Drain it
    // so a chatty server can't fill its pipe buffer and wedge itself.
    process.stderr.drain<void>().ignore();
    final lines = mcpLines(
      process.stdout,
      maxLineBytes: maxLineBytes,
    ).asBroadcastStream();
    return StdioMcpTransport._(process, lines);
  }

  @override
  Stream<String> get lines => _lines;

  @override
  void send(String message) => _process.stdin.writeln(message);

  @override
  Future<void> get closed => _closed.future;

  @override
  Future<void> dispose() async {
    // EOF on stdin first: closing it is the stdio shutdown signal, and a
    // server that handles or ignores SIGTERM only ends when it reads EOF.
    // Bounded, because a server that stopped reading would otherwise hold
    // the close, and the kill after it, forever.
    try {
      await _process.stdin.close().timeout(const Duration(seconds: 1));
    } catch (_) {
      // Broken pipe or a stuck flush: the kill below still ends it.
    }
    _process.kill();
    // Bounded too: a child that ignores both EOF and SIGTERM would hold
    // this dispose forever, and the registry's reconcile queue behind it.
    final exited = await _process.exitCode
        .then((_) => true)
        .timeout(_termGrace, onTimeout: () => false);
    if (!exited) {
      _process.kill(ProcessSignal.sigkill);
      await _process.exitCode;
    }
  }

  /// How long a server has to exit on SIGTERM before it gets SIGKILL.
  static const _termGrace = Duration(seconds: 2);
}

/// The lines of an MCP server's output: split on `\n` (a `\r` before it goes
/// too), each decoded as UTF-8 once it is whole. Malformed UTF-8 is a stream
/// error, as with `utf8.decoder`.
///
/// A line over [maxLineBytes] is never joined or decoded: its bytes are
/// dropped as they arrive, so the cost stays per chunk. A reply dropped this
/// way is reported with an [McpReplyTooLarge] error carrying its request id
/// when its framing shows it; a notification or a request from the server is
/// dropped silently (DEV B+, fifteenth round, CONSOLE-FLOOD: a page that
/// logged 200 MB to the console made one line whose joining and decoding
/// held the UI isolate for seconds).
Stream<String> mcpLines(Stream<List<int>> bytes, {int? maxLineBytes}) =>
    Stream<String>.eventTransformed(
      bytes,
      (sink) => _McpLineSink(sink, maxLineBytes),
    );

class _McpLineSink implements EventSink<List<int>> {
  _McpLineSink(this._out, this._max);

  final EventSink<String> _out;
  final int? _max;
  final _line = BytesBuilder();
  var _length = 0;

  // A line over the limit keeps only its first and last bytes: the framing
  // that says whose reply it was, at the head or at the tail by SDK.
  var _tooLong = false;
  List<int> _head = const [];
  List<int> _tail = const [];
  static const _edge = 64;

  @override
  void add(List<int> chunk) {
    var start = 0;
    while (true) {
      final end = chunk.indexOf(0x0A, start);
      _take(chunk, start, end < 0 ? chunk.length : end);
      if (end < 0) return;
      _endLine();
      start = end + 1;
    }
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _out.addError(error, stackTrace);

  @override
  void close() {
    // The last line, even without its newline, as LineSplitter does.
    if (_length > 0) _endLine();
    _out.close();
  }

  void _take(List<int> chunk, int start, int end) {
    if (start >= end) return;
    _length += end - start;
    final max = _max;
    if (!_tooLong && max != null && _length > max) {
      final kept = _line.takeBytes();
      _head = kept.length >= _edge
          ? kept.sublist(0, _edge)
          : [
              ...kept,
              ...chunk.sublist(
                start,
                math.min(end, start + _edge - kept.length),
              ),
            ];
      _tail = kept.length > _edge ? kept.sublist(kept.length - _edge) : kept;
      _tooLong = true;
    }
    if (_tooLong) {
      final from = math.max(start, end - _edge);
      final last = [..._tail, ...chunk.sublist(from, end)];
      _tail = last.length > _edge ? last.sublist(last.length - _edge) : last;
      return;
    }
    _line.add(
      chunk is Uint8List
          ? Uint8List.sublistView(chunk, start, end)
          : chunk.sublist(start, end),
    );
  }

  void _endLine() {
    final length = _length;
    _length = 0;
    if (_tooLong) {
      _tooLong = false;
      final head = String.fromCharCodes(_head);
      final tail = String.fromCharCodes(_tail);
      _head = _tail = const [];
      final dropped = _droppedLine(head, tail);
      if (dropped.reply) {
        _out.addError(
          McpReplyTooLarge(bytes: length, limit: _max!, id: dropped.id),
        );
      }
      return;
    }
    var bytes = _line.takeBytes();
    if (bytes.isNotEmpty && bytes.last == 0x0D) {
      bytes = Uint8List.sublistView(bytes, 0, bytes.length - 1);
    }
    try {
      _out.add(utf8.decode(bytes));
    } on FormatException catch (e) {
      _out.addError(e);
    }
  }
}

/// What a dropped line was, read from its first and last bytes: the reply to
/// request `id`, a reply whose id does not show, or no reply at all (a
/// notification, a request from the server, a log line). What a page writes
/// sits inside JSON strings, with its quotes escaped: it can never be the
/// line's own framing.
({bool reply, int? id}) _droppedLine(String head, String tail) {
  if (_replyHead.firstMatch(head) case final m?) {
    return (reply: true, id: int.tryParse(m.group(1)!));
  }
  if (_resultHead.hasMatch(head)) {
    final m = _idTail.firstMatch(tail);
    return (reply: true, id: m == null ? null : int.tryParse(m.group(1)!));
  }
  if (_messageHead.hasMatch(head) || !head.trimLeft().startsWith('{')) {
    return (reply: false, id: null);
  }
  return (reply: true, id: null);
}

/// `{"jsonrpc":"2.0","id":5,"result":…`: the order of most SDKs, and of the
/// TypeScript SDK's errors.
final _replyHead = RegExp(
  r'^\s*\{\s*"jsonrpc"\s*:\s*"2\.0"\s*,\s*"id"\s*:\s*(\d+)\s*,\s*"(result|error)"',
);

/// `{"result":…,"jsonrpc":"2.0","id":5}`: the TypeScript SDK's replies.
final _resultHead = RegExp(r'^\s*\{\s*"(result|error)"\s*:');
final _idTail = RegExp(
  r'"jsonrpc"\s*:\s*"2\.0"\s*,\s*"id"\s*:\s*(\d+)\s*\}\s*$',
);

/// A notification or a request from the server: never a reply.
final _messageHead = RegExp(
  r'^\s*\{\s*(?:"jsonrpc"\s*:\s*"2\.0"\s*,\s*)?"method"\s*:',
);

/// Above this many characters a reply to [McpClient.callToolRaw] is passed on
/// without being decoded: its id comes from the line's framing (spec
/// 2026-11-23 lettura in isolate, §7.1). About 1 MB for an ASCII reply;
/// below it the line is decoded as always, which is what gives its id.
const kMcpRawLineLength = 1 << 20;

/// The id of a reply line and whether it carries a `result`, read only from
/// its first and last 64 characters, as [_droppedLine] reads a dropped one.
/// Null when the framing does not show it.
({int id, bool result})? _framedReply(String line) {
  final head = line.substring(0, math.min(64, line.length));
  if (_replyHead.firstMatch(head) case final m?) {
    final id = int.tryParse(m.group(1)!);
    return id == null ? null : (id: id, result: m.group(2) == 'result');
  }
  if (_resultHead.firstMatch(head) case final m?) {
    final tail = line.substring(math.max(0, line.length - 64));
    final id = int.tryParse(_idTail.firstMatch(tail)?.group(1) ?? '');
    return id == null ? null : (id: id, result: m.group(1) == 'result');
  }
  return null;
}

/// What a `tools/call` result says: its text content joined, whether the
/// tool failed its own work, and `structuredContent` when the server sends
/// it. One reading for [McpClient.callToolData] and for the raw lines the
/// browser reads off the UI isolate.
({String text, bool isError, Map<String, dynamic>? structured}) mcpToolResult(
  Map<String, dynamic> result,
) {
  final structured = result['structuredContent'];
  return (
    text: _flattenContent(result['content']),
    isError: result['isError'] == true,
    structured: structured is Map ? structured.cast<String, dynamic>() : null,
  );
}

/// [mcpToolResult] of a raw reply line from [McpClient.callToolRaw]. Throws
/// [FormatException] when the line is not a JSON-RPC result.
({String text, bool isError, Map<String, dynamic>? structured})
mcpToolResultFromLine(String line) {
  final decoded = jsonDecode(line);
  if (decoded is! Map) throw const FormatException('not a JSON-RPC reply');
  final result = decoded['result'];
  if (result is! Map) throw const FormatException('not a JSON-RPC result');
  return mcpToolResult(result.cast<String, dynamic>());
}

/// MCP results are a list of typed content blocks. The agent loop feeds the
/// model text, so text blocks are joined and non-text blocks are announced
/// rather than dropped — "[image]" tells the model something arrived even
/// though it can't read it here.
String _flattenContent(Object? raw) {
  if (raw is! List) return '';
  final parts = <String>[];
  for (final block in raw) {
    if (block is! Map) continue;
    switch (block['type']) {
      case 'text':
        parts.add(block['text']?.toString() ?? '');
      case 'resource':
        final resource = block['resource'];
        parts.add(
          resource is Map
              ? (resource['text']?.toString() ?? '[resource]')
              : '[resource]',
        );
      case 'resource_link':
        parts.add('[resource_link ${block['uri'] ?? ''}]');
      case final other:
        parts.add('[$other]');
    }
  }
  return parts.where((p) => p.isNotEmpty).join('\n');
}

/// How far a call is: 0 to 1 when the server knows, and what it says.
typedef McpProgress = void Function(double? value, String? message);

/// The longest base64 picture worth decoding for a card: about 6 MB.
const _maxImageChars = 8 << 20;

/// The first picture among the content blocks, if any the app can draw.
Uint8List? _firstImage(Object? raw) {
  if (raw is! List) return null;
  for (final block in raw) {
    if (block is! Map || block['type'] != 'image') continue;
    final data = block['data'];
    if (data is! String || data.length > _maxImageChars) continue;
    if (!const {
      'image/png',
      'image/jpeg',
      'image/webp',
    }.contains(block['mimeType'])) {
      continue;
    }
    try {
      return base64Decode(data);
    } on FormatException {
      continue;
    }
  }
  return null;
}

/// Thrown when a server call fails — a protocol error, a timeout, or a server
/// that died. Always carries something the model can read and act on.
class McpException implements Exception {
  final String message;
  const McpException(this.message);
  @override
  String toString() => message;
}

/// A reply longer than the transport's limit, dropped without being read
/// ([mcpLines]). [id] is the request it answered, when its framing shows it.
/// The server is still alive: only this reply is lost.
class McpReplyTooLarge extends McpException {
  final int bytes;
  final int limit;
  final int? id;

  McpReplyTooLarge({
    required this.bytes,
    required this.limit,
    this.id,
    String? server,
  }) : super(
         '${server == null ? '' : '$server: '}reply of ${mcpSize(bytes)} '
         'over the ${mcpSize(limit)} limit, not read',
       );
}

/// [bytes] for a person: whole megabytes from one up, bytes below.
String mcpSize(int bytes) =>
    bytes >= 1 << 20 ? '${(bytes / (1 << 20)).round()} MB' : '$bytes bytes';

/// One prompt a server offers through `prompts/list` (an MCP «skill»: a
/// ready-made set of instructions, e.g. VectorCraft's `poster`).
class McpPrompt {
  final String name;
  final String? description;
  final List<({String name, bool required, String? description})> arguments;

  const McpPrompt({
    required this.name,
    this.description,
    this.arguments = const [],
  });

  /// Names of the arguments the server needs before `prompts/get`.
  List<String> get requiredArguments => [
    for (final a in arguments)
      if (a.required) a.name,
  ];
}

/// A JSON-RPC 2.0 client for one MCP server.
///
/// Owns the request/response correlation and the lifecycle: a request is a
/// pending completer keyed by id, and **every** way the conversation can end —
/// response, timeout, dead process — resolves those completers. A pending
/// request that nobody ever completes is how a dead server turns into an agent
/// run that hangs forever, so that path is the one under test.
class McpClient {
  final McpServerConfig config;
  final McpTransport transport;

  /// How long one request waits for its answer. Not final: the registry
  /// gives a running server a new timeout without restarting it; a request
  /// already in flight keeps the one it started with.
  Duration timeout;

  int _nextId = 1;
  final Map<int, Completer<Object>> _pending = {};

  /// The ids of [callToolRaw] requests: their completer gets the line.
  final Set<int> _raw = {};

  /// Who hears the progress of a request, by its id: the token sent with it.
  final Map<int, McpProgress> _progress = {};
  StreamSubscription<String>? _sub;
  bool _disposed = false;
  bool _ended = false;

  /// Whether the server can no longer answer: its process exited, its
  /// output closed, or this client was disposed. The registry starts such a
  /// server again instead of keeping it.
  bool get isClosed => _ended || _disposed;

  List<McpTool> _tools = const [];

  /// Tools this server reported at handshake time. Empty until [connect].
  List<McpTool> get tools => _tools;

  /// Whether `initialize` declared the `prompts` capability.
  bool _declaresPrompts = false;

  List<McpPrompt> _prompts = const [];

  /// Prompts read by the latest [listPrompts]. Empty until then.
  List<McpPrompt> get prompts => _prompts;

  McpClient({
    required this.config,
    required this.transport,
    this.timeout = const Duration(
      seconds: McpServerConfig.defaultTimeoutSeconds,
    ),
  });

  /// Handshake, then read the tool catalogue. Throws [McpException] when the
  /// server cannot be talked to; the caller decides whether that kills the
  /// whole registry (it does not) or just this server (it does).
  Future<void> connect() async {
    _sub = transport.lines.listen(
      _onLine,
      onError: (Object e) => e is McpReplyTooLarge
          ? _failTooLarge(e)
          : _failAllPending('transport error: $e'),
      onDone: () {
        _ended = true;
        _failAllPending('server closed the connection');
      },
    );
    // A process that exits without closing stdout cleanly still has to
    // unblock anyone waiting.
    unawaited(
      transport.closed.then((_) {
        _ended = true;
        _failAllPending('server process exited');
      }),
    );

    final init = await _request('initialize', {
      'protocolVersion': kMcpProtocolVersion,
      'capabilities': <String, dynamic>{},
      'clientInfo': {'name': 'BrainiacPlus', 'version': kAppVersion},
    });
    final caps = init['capabilities'];
    _declaresPrompts = caps is Map && caps['prompts'] is Map;
    // Notification: no id, no response expected.
    _send({'jsonrpc': '2.0', 'method': 'notifications/initialized'});

    final listed = await _request('tools/list', const {});
    _tools = _parseTools(listed['tools']);
  }

  /// Invoke one of this server's tools. [arguments] is the decoded argument
  /// map; the server validates it against its own schema.
  ///
  /// A tool that fails *its own* work reports `isError: true` with the reason
  /// in the content — that is a result, not an exception, and it comes back as
  /// a string the model can read. Only protocol-level failures throw.
  ///
  /// [onProgress] hears how far the server says it is, while it works (0 to 1
  /// when it gives a total, and its own words); [onImage] the first picture
  /// of the result, which the text only announces.
  Future<({String text, bool isError})> callTool(
    String name,
    Map<String, dynamic> arguments, {
    McpProgress? onProgress,
    void Function(Uint8List bytes)? onImage,
  }) async {
    final result =
        await _call('tools/call', {
              'name': name,
              'arguments': arguments,
            }, onProgress: onProgress)
            as Map<String, dynamic>;
    final r = mcpToolResult(result);
    if (onImage != null && !r.isError) {
      if (_firstImage(result['content']) case final bytes?) onImage(bytes);
    }
    return (text: r.text, isError: r.isError);
  }

  /// Come [callTool], con anche lo `structuredContent` del risultato quando
  /// il server lo manda (Chrome DevTools MCP con
  /// `--experimental-structured-content`: l'albero della pagina in JSON).
  Future<({String text, bool isError, Map<String, dynamic>? structured})>
  callToolData(String name, Map<String, dynamic> arguments) async {
    final result = await _request('tools/call', {
      'name': name,
      'arguments': arguments,
    });
    return mcpToolResult(result);
  }

  /// Come [callToolData], ma la risposta resta la riga JSON-RPC intera, da
  /// leggere altrove con [mcpToolResultFromLine] (il browser la legge in un
  /// isolate a parte). Oltre [kMcpRawLineLength] caratteri la riga non si
  /// decodifica qui. Un errore JSON-RPC è una [McpException], come sempre.
  Future<String> callToolRaw(
    String name,
    Map<String, dynamic> arguments,
  ) async {
    final line = await _call('tools/call', {
      'name': name,
      'arguments': arguments,
    }, raw: true);
    return line as String;
  }

  /// The server's prompts. `[]` — and no request at all — when it did not
  /// declare `prompts`; `[]` too when it declared them and then answers
  /// «method not found» or fails: prompts are an extra, never a reason to
  /// lose a server's tools.
  Future<List<McpPrompt>> listPrompts() async {
    if (!_declaresPrompts) return _prompts = const [];
    try {
      final listed = await _request('prompts/list', const {});
      return _prompts = _parsePrompts(listed['prompts']);
    } on McpException {
      return _prompts = const [];
    }
  }

  /// The instructions of prompt [name], filled with [arguments]: the text
  /// content of its messages, joined by blank lines. Non-text content
  /// (images, audio) is skipped — the body goes to the model as text.
  Future<String> getPrompt(String name, Map<String, String> arguments) async {
    final result = await _request('prompts/get', {
      'name': name,
      'arguments': arguments,
    });
    final messages = result['messages'];
    if (messages is! List) return '';
    final parts = <String>[];
    for (final m in messages) {
      if (m is! Map) continue;
      final content = m['content'];
      final blocks = content is List ? content : [content];
      for (final block in blocks) {
        if (block is Map && block['type'] == 'text') {
          final text = block['text']?.toString() ?? '';
          if (text.isNotEmpty) parts.add(text);
        }
      }
    }
    return parts.join('\n\n');
  }

  Future<void> dispose() async {
    _disposed = true;
    _failAllPending('client disposed');
    await _sub?.cancel();
    await transport.dispose();
  }

  // ── internals ────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> _request(
    String method,
    Map<String, dynamic> params,
  ) async => await _call(method, params) as Map<String, dynamic>;

  /// Sends a request; its answer is the decoded `result`, or with [raw] the
  /// reply line as it came.
  Future<Object> _call(
    String method,
    Map<String, dynamic> params, {
    bool raw = false,
    McpProgress? onProgress,
  }) {
    if (_disposed) {
      return Future.error(const McpException('client disposed'));
    }
    final id = _nextId++;
    final completer = Completer<Object>();
    _pending[id] = completer;
    if (raw) _raw.add(id);
    if (onProgress != null) {
      _progress[id] = onProgress;
      params = {
        ...params,
        '_meta': {'progressToken': id},
      };
    }
    _send({'jsonrpc': '2.0', 'id': id, 'method': method, 'params': params});

    final limit = timeout;
    final answer = onProgress == null
        ? completer.future
        : completer.future.whenComplete(() => _progress.remove(id));
    return answer.timeout(
      limit,
      onTimeout: () {
        _pending.remove(id);
        _raw.remove(id);
        _progress.remove(id);
        throw McpException(
          '${config.name}: no response to "$method" within '
          '${limit.inSeconds}s',
        );
      },
    );
  }

  void _send(Map<String, dynamic> message) {
    try {
      transport.send(jsonEncode(message));
    } catch (e) {
      throw McpException('${config.name}: could not write to server — $e');
    }
  }

  void _onLine(String line) {
    if (line.trim().isEmpty) return;
    // A big reply to a raw request goes on as it is: decoding it here held
    // the UI isolate (spec 2026-11-23 lettura in isolate, §7.1). An error
    // reply is decoded, as always.
    if (_raw.isNotEmpty && line.length > kMcpRawLineLength) {
      final framed = _framedReply(line);
      if (framed != null && framed.result && _raw.remove(framed.id)) {
        final completer = _pending.remove(framed.id);
        if (completer != null && !completer.isCompleted) {
          completer.complete(line);
        }
        return;
      }
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } catch (_) {
      // Servers log to stdout more often than they should. A line that isn't
      // JSON is noise, not a protocol violation worth killing the server over.
      return;
    }
    if (decoded is! Map) return;

    final id = decoded['id'];
    if (id is! int) {
      // A notification: only the progress of a call has someone listening.
      if (decoded['method'] == 'notifications/progress') _onProgress(decoded);
      return;
    }
    final completer = _pending.remove(id);
    final raw = _raw.remove(id);
    if (completer == null || completer.isCompleted) return;

    final error = decoded['error'];
    if (error is Map) {
      completer.completeError(
        McpException('${config.name}: ${error['message'] ?? 'unknown error'}'),
      );
      return;
    }
    final result = decoded['result'];
    completer.complete(
      raw
          ? line
          : result is Map
          ? result.cast<String, dynamic>()
          : <String, dynamic>{},
    );
  }

  void _onProgress(Map<dynamic, dynamic> notification) {
    final params = notification['params'];
    if (params is! Map) return;
    final hear = _progress[params['progressToken']];
    if (hear == null) return;
    final done = params['progress'], total = params['total'];
    final message = params['message'];
    hear(
      done is num && total is num && total > 0
          ? (done / total).clamp(0, 1).toDouble()
          : null,
      message is String && message.trim().isNotEmpty ? message.trim() : null,
    );
  }

  /// A reply the transport dropped for its size: the request it answered
  /// fails with [McpReplyTooLarge]. Without its id, every pending request
  /// fails, since any of them may have been it. The server stays.
  void _failTooLarge(McpReplyTooLarge dropped) {
    final error = McpReplyTooLarge(
      bytes: dropped.bytes,
      limit: dropped.limit,
      id: dropped.id,
      server: config.name,
    );
    final id = dropped.id;
    final List<Completer<Object>> hit;
    if (id == null) {
      hit = List.of(_pending.values);
      _pending.clear();
      _raw.clear();
    } else {
      hit = [?_pending.remove(id)];
      _raw.remove(id);
    }
    for (final completer in hit) {
      if (!completer.isCompleted) completer.completeError(error);
    }
  }

  /// Resolve every in-flight request with an error. Called on any terminal
  /// condition — this is what stops a dead server from hanging the run.
  void _failAllPending(String reason) {
    if (_pending.isEmpty) return;
    final pending = List.of(_pending.entries);
    _pending.clear();
    _raw.clear();
    for (final entry in pending) {
      if (!entry.value.isCompleted) {
        entry.value.completeError(McpException('${config.name}: $reason'));
      }
    }
  }

  static List<McpTool> _parseTools(Object? raw) {
    if (raw is! List) return const [];
    final out = <McpTool>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final name = entry['name'];
      if (name is! String || name.isEmpty) continue;
      final schema = entry['inputSchema'];
      final annotations = entry['annotations'];
      out.add(
        McpTool(
          name: name,
          description: entry['description']?.toString() ?? '',
          inputSchema: schema is Map
              ? schema.cast<String, dynamic>()
              : const {'type': 'object', 'properties': <String, dynamic>{}},
          // Only a literal `true` counts: a missing or malformed hint means
          // "may write", as the MCP spec defaults it.
          readOnly: annotations is Map && annotations['readOnlyHint'] == true,
        ),
      );
    }
    return out;
  }

  static List<McpPrompt> _parsePrompts(Object? raw) {
    if (raw is! List) return const [];
    final out = <McpPrompt>[];
    for (final entry in raw) {
      if (entry is! Map) continue;
      final name = entry['name'];
      if (name is! String || name.isEmpty) continue;
      final args = entry['arguments'];
      final description = entry['description']?.toString();
      out.add(
        McpPrompt(
          name: name,
          description: description == null || description.isEmpty
              ? null
              : description,
          arguments: [
            if (args is List)
              for (final a in args)
                if (a is Map && a['name'] is String)
                  (
                    name: a['name'] as String,
                    required: a['required'] == true,
                    description: a['description']?.toString(),
                  ),
          ],
        ),
      );
    }
    return out;
  }
}
