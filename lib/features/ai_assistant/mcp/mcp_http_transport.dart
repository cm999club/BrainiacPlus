import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'mcp_client.dart';
import 'mcp_server_config.dart';

/// What a remote server says when it wants a login: the reason the page
/// shows, and the marker the card reads to offer «Accedi».
const kMcpLoginNeeded = 'Serve l\'accesso al server';

/// The error a remote server's 401 becomes. [resourceMetadata] is the
/// `resource_metadata` of its `WWW-Authenticate` header, when it gives one:
/// where its OAuth discovery starts (MCP authorization, 2025-06-18).
class McpAuthRequired extends McpException {
  McpAuthRequired({this.resourceMetadata})
    : super('$kMcpLoginNeeded: premi «Accedi» sulla sua card.');

  final Uri? resourceMetadata;
}

/// Reads the bearer token for a request; null sends none. Called before
/// every request, so a token refreshed meanwhile is the one that goes.
typedef McpBearer = Future<String?> Function();

/// [McpTransport] over MCP Streamable HTTP (spec 2025-06-18, «Transports»):
/// every message is a POST to the server's one address; the answer comes as
/// JSON or as a stream of server-sent events, and each message in it comes
/// out of [lines] as one line, as a stdio server would write it.
///
/// Sends `Mcp-Session-Id` once the server gave one, and
/// `MCP-Protocol-Version` after the handshake. Never follows a redirect
/// (a 3xx is an error), never sends cookies, reads at most [maxBodyBytes]
/// per message. A 404 with a session means the server forgot it: the
/// transport closes, and the registry connects again. A 401 becomes
/// [McpAuthRequired]. No server-initiated stream (GET): the tools list is
/// read at every connection.
class HttpMcpTransport implements McpTransport {
  HttpMcpTransport({
    required this.url,
    this.headers = const {},
    this.bearer,
    HttpClient? client,
    this.maxBodyBytes = 16 * 1024 * 1024,
  }) : _http = client ?? HttpClient() {
    _http
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'BrainiacPlus';
  }

  /// Opens [config]'s server: its address and headers.
  factory HttpMcpTransport.forConfig(
    McpServerConfig config, {
    McpBearer? bearer,
    HttpClient? client,
  }) => HttpMcpTransport(
    url: Uri.parse(config.url!),
    headers: config.headers,
    bearer: bearer,
    client: client,
  );

  final Uri url;
  final Map<String, String> headers;
  final McpBearer? bearer;
  final int maxBodyBytes;
  final HttpClient _http;

  final _out = StreamController<String>.broadcast();
  final _closed = Completer<void>();
  String? _session;
  String? _protocol;
  bool _disposed = false;

  @override
  Stream<String> get lines => _out.stream;

  @override
  Future<void> get closed => _closed.future;

  @override
  void send(String message) => unawaited(_post(message));

  Future<void> _post(String message) async {
    if (_disposed) return;
    try {
      final request = await _http.postUrl(url);
      request
        ..followRedirects = false
        ..persistentConnection = true;
      request.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.acceptHeader, 'application/json, text/event-stream');
      await _authorize(request);
      request.add(utf8.encode(message));
      final response = await request.close();
      await _read(response, message);
    } on McpException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(McpException('${url.host}: $e'));
    }
  }

  Future<void> _authorize(HttpClientRequest request) async {
    for (final h in headers.entries) {
      request.headers.set(h.key, h.value);
    }
    final token = await bearer?.call();
    if (token != null && token.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    if (_session case final s?) request.headers.set('Mcp-Session-Id', s);
    if (_protocol case final p?) request.headers.set('MCP-Protocol-Version', p);
  }

  Future<void> _read(HttpClientResponse response, String sent) async {
    final status = response.statusCode;
    if (status == 401) {
      await response.drain<void>();
      throw McpAuthRequired(
        resourceMetadata: resourceMetadataOf(
          response.headers.value(HttpHeaders.wwwAuthenticateHeader),
        ),
      );
    }
    if (status == 404 && _session != null) {
      await response.drain<void>();
      // La sessione è scaduta sul server: si chiude, e il registro ricollega.
      _end();
      return;
    }
    if (status == 202 || status == 204) {
      await response.drain<void>();
      return;
    }
    if (status < 200 || status >= 300) {
      final body = await _text(response, 2048).catchError((_) => '');
      throw McpException(
        '${url.host}: HTTP $status${body.trim().isEmpty ? '' : ' — ${body.trim()}'}',
      );
    }
    final session = response.headers.value('mcp-session-id');
    if (session != null && session.isNotEmpty) _session = session;
    final type = response.headers.contentType?.mimeType ?? '';
    if (type == 'text/event-stream') {
      await for (final data in sseData(response, maxEventBytes: maxBodyBytes)) {
        _emit(data);
      }
    } else {
      final body = await _text(response, maxBodyBytes);
      if (body.trim().isNotEmpty) _emit(body);
    }
    _learnProtocol(sent);
  }

  /// After the handshake every request names the protocol revision.
  void _learnProtocol(String sent) {
    if (_protocol != null) return;
    if (sent.contains('"method":"initialize"') ||
        sent.contains('"method": "initialize"')) {
      _protocol = kMcpProtocolVersion;
    }
  }

  /// One body may hold one message or a batch: each goes out as a line.
  void _emit(String json) {
    if (_out.isClosed) return;
    final trimmed = json.trim();
    if (trimmed.startsWith('[')) {
      try {
        for (final m in jsonDecode(trimmed) as List) {
          _out.add(jsonEncode(m));
        }
        return;
      } catch (_) {}
    }
    // Una riga sola: il client legge un messaggio per riga.
    _out.add(trimmed.replaceAll('\n', ' '));
  }

  Future<String> _text(HttpClientResponse response, int cap) async {
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
      if (bytes.length > cap) {
        throw McpException(
          '${url.host}: risposta oltre ${mcpSize(cap)}, non letta',
        );
      }
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  void _fail(McpException e) {
    if (!_out.isClosed) _out.addError(e);
  }

  void _end() {
    if (!_out.isClosed) unawaited(_out.close());
    if (!_closed.isCompleted) _closed.complete();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final session = _session;
    if (session != null) {
      // La chiusura della sessione è una cortesia: un server che non
      // risponde non trattiene l'app.
      try {
        final request = await _http
            .deleteUrl(url)
            .timeout(const Duration(seconds: 2));
        request.followRedirects = false;
        await _authorize(request);
        final response = await request.close().timeout(
          const Duration(seconds: 2),
        );
        await response.drain<void>();
      } catch (_) {}
    }
    _end();
    _http.close(force: true);
  }
}

/// The `resource_metadata` address of a `WWW-Authenticate: Bearer …`
/// header; null when it has none.
Uri? resourceMetadataOf(String? header) {
  if (header == null) return null;
  final m = RegExp(r'resource_metadata="([^"]+)"').firstMatch(header);
  return m == null ? null : Uri.tryParse(m.group(1)!);
}

/// The `data` of each server-sent event in [bytes], the lines of one event
/// joined with `\n`. An event over [maxEventBytes] is an error.
Stream<String> sseData(
  Stream<List<int>> bytes, {
  int maxEventBytes = 16 * 1024 * 1024,
}) async* {
  final data = StringBuffer();
  var size = 0;
  await for (final line
      in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (data.isNotEmpty) yield data.toString();
      data.clear();
      size = 0;
      continue;
    }
    if (line.startsWith(':')) continue;
    if (line.startsWith('data:')) {
      final value = line.substring(5);
      final v = value.startsWith(' ') ? value.substring(1) : value;
      size += v.length;
      if (size > maxEventBytes) {
        throw McpException('evento oltre ${mcpSize(maxEventBytes)}, non letto');
      }
      if (data.isNotEmpty) data.write('\n');
      data.write(v);
    }
  }
  if (data.isNotEmpty) yield data.toString();
}
