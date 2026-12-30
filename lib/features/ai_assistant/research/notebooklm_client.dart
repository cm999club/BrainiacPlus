import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../../core/google/google_remote_mcp.dart';
import '../../../core/services/bookkeeping_io.dart';
import '../mcp/mcp_oauth.dart';
import '../services/agentic_runner.dart'
    show AgentRunCancelled, CancellationSignal;
import '../services/outgoing_scrub.dart';

final _notebookId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9-]{0,127}$');

/// Whether [id] can be a notebook id: letters, digits and dashes, 1 to 128
/// characters, not starting with a dash. It ends up in the address of a
/// request, and `research.json` or a list can hold anything.
bool isValidNotebookId(String id) => _notebookId.hasMatch(id);

/// Why a call to NotebookLM did not work.
enum NlmFailure {
  /// Nobody signed in to NotebookLM from this app.
  notConnected,

  /// Google no longer takes the sign-in: it has to be made again.
  authExpired,

  /// The API is off in the person's Google Cloud project.
  apiOff,

  /// The account cannot be used: a Workspace one, or one that never opened
  /// NotebookLM.
  account,

  /// The notebook is gone, or is of another account.
  notFound,

  /// Too many requests, also after waiting.
  tooMany,

  /// The notebook's sources do not answer the question.
  noAnswer,

  /// Anything else: a timeout, an error of Google's, an answer not understood.
  failed;

  /// Whether every other call would fail the same way.
  bool get endsEverything => switch (this) {
    notConnected || authExpired || apiOff || account => true,
    notFound || tooMany || noAnswer || failed => false,
  };
}

/// A call to NotebookLM that did not work. [message] is Italian and fit to
/// show.
class NlmException implements Exception {
  final NlmFailure failure;
  final String message;

  const NlmException(this.failure, this.message);

  @override
  String toString() => message;
}

class NlmNotebook {
  final String id;
  final String title;

  const NlmNotebook({required this.id, required this.title});
}

/// A source an answer cites. [url] is null for what has none (text, files).
class NlmReference {
  final String sourceId;
  final String title;
  final String? url;

  const NlmReference({required this.sourceId, this.title = '', this.url});
}

class NlmAnswer {
  /// Markdown, as NotebookLM wrote it.
  final String answer;
  final List<NlmReference> references;

  /// Where the answer leans on which [references]: after the character
  /// [at] of [answer], the ones at the positions [cited].
  final List<({int at, List<int> cited})> marks;

  const NlmAnswer({
    required this.answer,
    this.references = const [],
    this.marks = const [],
  });

  /// [answer] with « [1]» after what each source supports: the number is the
  /// place in [references].
  String get withMarks {
    if (marks.isEmpty) return answer;
    final out = StringBuffer();
    var from = 0;
    for (final m in [...marks]..sort((a, b) => a.at.compareTo(b.at))) {
      out.write(answer.substring(from, m.at));
      out.write(' ${[for (final i in m.cited) '[${i + 1}]'].join()}');
      from = m.at;
    }
    out.write(answer.substring(from));
    return out.toString();
  }
}

/// How far NotebookLM is with a source.
enum NlmSourceState { reading, ready, failed }

/// A source of a notebook. [url] is null for what has none (text, files).
class NlmSource {
  final String id;
  final String title;
  final String? url;
  final NlmSourceState state;

  const NlmSource({
    required this.id,
    required this.title,
    this.url,
    this.state = NlmSourceState.ready,
  });
}

/// What became of the pages handed to a notebook.
class NlmAdded {
  final int added;

  /// Already among its sources: not sent twice.
  final int already;

  /// The ones NotebookLM refused, each with the reason.
  final List<({String url, String reason})> refused;

  const NlmAdded({this.added = 0, this.already = 0, this.refused = const []});
}

/// The files NotebookLM takes, by extension: the types its API documents.
const kNotebookFileTypes = <String, String>{
  'pdf': 'application/pdf',
  'docx':
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'pptx':
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'odt': 'application/vnd.oasis.opendocument.text',
  'epub': 'application/epub+zip',
  'rtf': 'application/rtf',
  'txt': 'text/plain',
  'md': 'text/markdown',
  'csv': 'text/csv',
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'webp': 'image/webp',
  'gif': 'image/gif',
  'heic': 'image/heic',
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'wav': 'audio/wav',
  'ogg': 'audio/ogg',
  'flac': 'audio/flac',
};

/// Gives the access token of the person's sign-in, null without one.
typedef NlmToken = Future<String?> Function();

/// NotebookLM (today «Gemini Notebook») through Google's own API, with the
/// sign-in the person made in their browser: no cookies, no program to
/// install, the same on every system. Google's documentation is at
/// developers.google.com/notebook; the API is a Public Preview.
///
/// Notebooks and sources go through its REST side. The questions go through
/// the MCP server at the same address (`ask_notebook`), the side that says it
/// takes them: on 2026-12-28 the REST reference did not list them yet.
///
/// Every call has its own time limit and takes an optional
/// [CancellationSignal]: a call that is cancelled ends at once with
/// [AgentRunCancelled]. Only [listNotebooks], [query] and [sources] read;
/// [createNotebook], [addUrls] and [addFile] write to the person's Google
/// account and are only called from what they asked for in the UI. Nothing
/// here can delete.
class NotebookLmClient {
  static const readTimeout = Duration(seconds: 30);
  static const queryTimeout = Duration(seconds: 150);
  static const uploadTimeout = Duration(minutes: 10);

  /// Google's own ceiling for one file.
  static const maxFileBytes = 200 * 1024 * 1024;

  /// What the person reads when a call outlives its time.
  static const timedOutMessage = 'Gemini Notebook non ha risposto in tempo';

  static const _host = 'notebook.googleapis.com';
  static const _maxPages = 20;

  /// A request refused for being too many is asked again this many times.
  static const _maxRetries = 4;

  final http.Client Function() _open;
  final NlmToken _token;
  final Future<void> Function(Duration) _pause;

  /// With no [token], the sign-in saved on this computer. [open] and [pause]
  /// are for the tests; with no [open], nothing leaves under `flutter test`.
  NotebookLmClient({
    http.Client Function()? open,
    NlmToken? token,
    Future<void> Function(Duration)? pause,
  }) : _open = open ?? _defaultOpen,
       _token = token ?? _savedToken,
       _pause = pause ?? Future<void>.delayed;

  static http.Client _defaultOpen() {
    _notInTests();
    return http.Client();
  }

  /// A test must never talk to the account of whoever runs it.
  static void _notInTests() {
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      throw const NlmException(
        NlmFailure.failed,
        'Gemini Notebook disabilitato nei test',
      );
    }
  }

  static Future<String?> _savedToken() async {
    _notInTests();
    final home = appHomeDir();
    if (home == null || home.isEmpty) return null;
    return mcpBearerFor(
      GoogleRemoteService.notebook.url,
      store: McpOAuthStore(home),
      oauth: McpOAuth(http: IoOAuthHttp()),
    );
  }

  /// The notebook's page, to open in the browser.
  static String notebookUrl(String id) =>
      'https://notebook.google.com/notebook/$id';

  Future<List<NlmNotebook>> listNotebooks({CancellationSignal? signal}) async {
    final found = await _pages('v1/notebooks', 'notebooks', signal);
    return [for (final e in found) ?_notebookFrom(e)];
  }

  Future<NlmNotebook> createNotebook(String title) async {
    final made = _notebookFrom(
      await _rest(
        'POST',
        'v1/notebooks',
        body: {'displayName': _clip(scrubOutgoing(title), 500)},
      ),
    );
    if (made == null) throw _unreadable;
    return NlmNotebook(
      id: made.id,
      title: made.title.isEmpty ? title : made.title,
    );
  }

  /// Asks [question] to the notebook: the answer comes from its sources only,
  /// and says which.
  Future<NlmAnswer> query(
    String notebookId,
    String question, {
    CancellationSignal? signal,
  }) async {
    _checkId(notebookId);
    final reply = await _send(
      (token) =>
          http.Request('POST', Uri.parse(GoogleRemoteService.notebook.url))
            ..headers.addAll({
              'content-type': 'application/json',
              'accept': 'application/json, text/event-stream',
            })
            ..body = jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'method': 'tools/call',
              'params': {
                'name': 'ask_notebook',
                'arguments': {
                  'name': 'notebooks/$notebookId',
                  // What goes to NotebookLM leaves the machine: no token or
                  // key with it.
                  'query': _clip(scrubOutgoing(question.trim()), 10000),
                },
              },
            }),
      queryTimeout,
      signal,
    );
    final result = _map(_map(_rpcMessage(reply))?['result']);
    if (result == null) throw _unreadable;
    final said = _words(result);
    if (result['isError'] == true) throw _problem(0, said ?? '');
    final body =
        _map(result['structuredContent']) ??
        (said == null ? null : _map(_decode(said)));
    if (body == null) throw _unreadable;
    final answer = body['answer'];
    if (answer is! String || answer.trim().isEmpty) {
      throw NlmException(
        NlmFailure.noAnswer,
        body['noAnswerReason'] == 'SAFETY_BLOCKED'
            ? 'Google ha bloccato la risposta a questa domanda'
            : 'Le fonti del notebook non rispondono a questa domanda',
      );
    }
    return _answerFrom(answer, _map(body['groundingMetadata']) ?? const {});
  }

  /// Hands web pages (and YouTube videos) to the notebook, one by one: a page
  /// NotebookLM refuses does not stop the others. Only public web addresses
  /// go: one of this machine or of the local network ([isPublicWebUrl]) is
  /// left out here too, whoever asked. What the notebook already has is not
  /// sent again.
  Future<NlmAdded> addUrls(
    String notebookId,
    List<String> urls, {
    CancellationSignal? signal,
  }) async {
    _checkId(notebookId);
    final sendable = {
      for (final u in urls)
        if (isPublicWebUrl(u)) u.trim(),
    };
    if (sendable.isEmpty) return const NlmAdded();
    final there = {
      for (final s in await sources(notebookId, signal: signal))
        if (s.state != NlmSourceState.failed) ?s.url,
    };
    final fresh = sendable.difference(there);
    var added = 0;
    String? full;
    final refused = <({String url, String reason})>[];
    for (final url in fresh) {
      if (full != null) {
        refused.add((url: url, reason: full));
        continue;
      }
      try {
        await _rest(
          'POST',
          'v1/notebooks/$notebookId/sources',
          body: {
            'webContent': {'url': url},
          },
          signal: signal,
        );
        added++;
      } on NlmException catch (e) {
        // The access or the notebook itself: the next page would not go
        // either.
        if (e.failure.endsEverything || e.failure == NlmFailure.notFound) {
          rethrow;
        }
        // Google was asked again and still says no: it would to the rest.
        if (e.failure == NlmFailure.tooMany) full = e.message;
        refused.add((url: url, reason: e.message));
      }
    }
    return NlmAdded(
      added: added,
      already: sendable.length - fresh.length,
      refused: refused,
    );
  }

  /// Hands a file the person chose to the notebook. A text file goes without
  /// the keys and tokens it may hold; what lies in the app's own folder, or
  /// is of a type NotebookLM does not read, does not go.
  Future<void> addFile(
    String notebookId,
    String path, {
    CancellationSignal? signal,
  }) async {
    _checkId(notebookId);
    final name = p.basename(path);
    final type =
        kNotebookFileTypes[p
            .extension(path)
            .replaceFirst('.', '')
            .toLowerCase()];
    if (type == null) {
      throw NlmException(
        NlmFailure.failed,
        '$name: Gemini Notebook non legge questo tipo di file',
      );
    }
    if (isOffLimitsToReaders(path)) {
      throw NlmException(
        NlmFailure.failed,
        '$name sta nella cartella privata di BrainiacPlus: non esce',
      );
    }
    final file = File(path);
    final int length;
    List<int>? text;
    try {
      final size = file.lengthSync();
      if (size == 0) {
        throw NlmException(NlmFailure.failed, '$name è vuoto');
      }
      if (size > maxFileBytes) {
        throw NlmException(
          NlmFailure.failed,
          '$name supera i 200 MB che Gemini Notebook accetta',
        );
      }
      if (type.startsWith('text/')) {
        text = utf8.encode(
          scrubOutgoing(
            utf8.decode(await file.readAsBytes(), allowMalformed: true),
          ),
        );
      }
      length = text?.length ?? size;
    } on FileSystemException {
      throw NlmException(NlmFailure.failed, 'Non riesco a leggere $name');
    }
    final edge = 'brainiac${Random.secure().nextInt(1 << 32)}';
    final head = utf8.encode(
      '--$edge\r\ncontent-type: application/json; charset=UTF-8\r\n\r\n'
      '${jsonEncode({
        'source': {'displayName': _clip(scrubOutgoing(name), 500)},
      })}\r\n'
      '--$edge\r\ncontent-type: $type\r\n\r\n',
    );
    final tail = utf8.encode('\r\n--$edge--\r\n');
    await _send(
      (_) => _FileRequest(
        Uri.https(_host, '/upload/v1/notebooks/$notebookId/sources:upload', {
          'uploadType': 'multipart',
        }),
        head: head,
        body: () => text == null ? file.openRead() : Stream.value(text),
        tail: tail,
        length: head.length + length + tail.length,
      )..headers['content-type'] = 'multipart/related; boundary=$edge',
      uploadTimeout,
      signal,
    );
  }

  Future<List<NlmSource>> sources(
    String notebookId, {
    CancellationSignal? signal,
  }) async {
    _checkId(notebookId);
    final found = await _pages(
      'v1/notebooks/$notebookId/sources',
      'sources',
      signal,
    );
    return [for (final e in found) ?_sourceFrom(e)];
  }

  /// Reads the notebook's sources until NotebookLM has gone through all of
  /// them, or [most] has passed; the sources as they were last. [onRead]
  /// hears every reading.
  Future<List<NlmSource>> settle(
    String notebookId, {
    Duration most = const Duration(minutes: 2),
    void Function(List<NlmSource> sources)? onRead,
    CancellationSignal? signal,
  }) async {
    const every = Duration(seconds: 4);
    var waited = Duration.zero;
    while (true) {
      final now = await sources(notebookId, signal: signal);
      onRead?.call(now);
      if (waited >= most ||
          !now.any((s) => s.state == NlmSourceState.reading)) {
        return now;
      }
      await _wait(every, signal);
      waited += every;
    }
  }

  // --- plumbing -------------------------------------------------------------

  static const _unreadable = NlmException(
    NlmFailure.failed,
    'Risposta di Gemini Notebook non leggibile',
  );

  static void _checkId(String id) {
    if (!isValidNotebookId(id)) {
      throw const NlmException(
        NlmFailure.failed,
        'Identificativo del notebook non valido',
      );
    }
  }

  /// Every item of a list Google gives a page at a time.
  Future<List<Object?>> _pages(
    String path,
    String key,
    CancellationSignal? signal,
  ) async {
    final all = <Object?>[];
    String? next;
    for (var i = 0; i < _maxPages; i++) {
      final body = _map(
        await _rest(
          'GET',
          path,
          query: {'pageSize': '100', 'pageToken': ?next},
          signal: signal,
        ),
      );
      if (body == null) throw _unreadable;
      // An empty list is left out of the answer.
      if (body[key] case final List<Object?> items) all.addAll(items);
      final token = body['nextPageToken'];
      if (token is! String || token.isEmpty) break;
      next = token;
    }
    return all;
  }

  Future<Object?> _rest(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    CancellationSignal? signal,
  }) async {
    final reply = await _send(
      (_) {
        final request = http.Request(method, Uri.https(_host, path, query));
        if (body != null) {
          request
            ..headers['content-type'] = 'application/json'
            ..body = jsonEncode(body);
        }
        return request;
      },
      readTimeout,
      signal,
    );
    return _decode(reply) ?? (throw _unreadable);
  }

  /// Sends what [make] builds with the person's token and returns the body of
  /// a good answer. Only a «too many requests» is asked again, after a wait:
  /// anything else could have been done already.
  Future<String> _send(
    http.BaseRequest Function(String token) make,
    Duration limit,
    CancellationSignal? signal,
  ) async {
    for (var tries = 0; ; tries++) {
      if (signal?.isCancelled ?? false) throw const AgentRunCancelled();
      final token = await _token();
      if (token == null || token.isEmpty) {
        throw const NlmException(
          NlmFailure.notConnected,
          'Accedi a Gemini Notebook con il tuo account Google',
        );
      }
      final ({int status, String body, int? after}) reply;
      try {
        reply = await _once(make(token), token, limit, signal);
      } on NlmException {
        rethrow;
      } on AgentRunCancelled {
        rethrow;
      } on TimeoutException {
        throw const NlmException(NlmFailure.failed, timedOutMessage);
      } catch (_) {
        throw const NlmException(
          NlmFailure.failed,
          'Gemini Notebook non è raggiungibile: controlla la connessione',
        );
      }
      if (reply.status == 200) return reply.body;
      if (reply.status == 429 && tries < _maxRetries) {
        // 20 sources a minute for each person: the last wait covers one.
        final seconds = reply.after ?? (5 << tries);
        await _wait(Duration(seconds: min(seconds, 60)), signal);
        continue;
      }
      throw _problem(reply.status, reply.body);
    }
  }

  Future<({int status, String body, int? after})> _once(
    http.BaseRequest request,
    String token,
    Duration limit,
    CancellationSignal? signal,
  ) async {
    // One connection a call: closing it is the only way to stop one halfway.
    final client = _open();
    final stopped = Completer<Never>();
    stopped.future.ignore();
    signal?.onCancel(() {
      if (!stopped.isCompleted) {
        stopped.completeError(const AgentRunCancelled());
      }
    });
    try {
      request
        ..followRedirects = false
        ..headers['authorization'] = 'Bearer $token'
        ..headers['user-agent'] = 'BrainiacPlus';
      final call = client.send(request).then(http.Response.fromStream);
      call.ignore();
      final response = await Future.any<http.Response>([
        call,
        stopped.future,
      ]).timeout(limit);
      return (
        status: response.statusCode,
        // The header does not always say it is UTF-8.
        body: utf8.decode(response.bodyBytes, allowMalformed: true),
        after: int.tryParse(response.headers['retry-after'] ?? ''),
      );
    } finally {
      client.close();
    }
  }

  Future<void> _wait(Duration time, CancellationSignal? signal) async {
    if (signal?.isCancelled ?? false) throw const AgentRunCancelled();
    final stopped = Completer<void>();
    signal?.onCancel(() {
      if (!stopped.isCompleted) stopped.complete();
    });
    await Future.any([_pause(time), stopped.future]);
    if (signal?.isCancelled ?? false) throw const AgentRunCancelled();
  }

  /// The failure an answer of Google's stands for. [status] is 0 when only
  /// its words are known (an error inside an MCP answer).
  static NlmException _problem(int status, String body) {
    final error = _map(_map(_decode(body))?['error']);
    final said = error?['message'];
    final words = said is String ? said : _mcpWords(body) ?? body;
    bool has(String s) => body.toLowerCase().contains(s.toLowerCase());
    if (has('WORKSPACE_ACCOUNT_NOT_SUPPORTED')) {
      return const NlmException(
        NlmFailure.account,
        'Google per ora apre Gemini Notebook solo agli account personali, non a '
        'quelli di lavoro o scuola',
      );
    }
    if (has('Account not found for user')) {
      return const NlmException(
        NlmFailure.account,
        'Apri una volta notebook.google.com con questo account, poi riprova',
      );
    }
    if (has('SERVICE_DISABLED') || has('has not been used in project')) {
      return const NlmException(
        NlmFailure.apiOff,
        "Abilita l'API di Gemini Notebook nel tuo progetto Google Cloud",
      );
    }
    if (status == 401 ||
        has('UNAUTHENTICATED') ||
        has('SCOPE_INSUFFICIENT') ||
        has('authentication credential')) {
      return const NlmException(
        NlmFailure.authExpired,
        'Accesso a Gemini Notebook scaduto: accedi di nuovo',
      );
    }
    if (status == 404 || has('NOT_FOUND')) {
      return const NlmException(
        NlmFailure.notFound,
        'Notebook non trovato: è stato tolto, o è di un altro account',
      );
    }
    if (status == 429 || has('RESOURCE_EXHAUSTED')) {
      return const NlmException(
        NlmFailure.tooMany,
        'Troppe richieste a Gemini Notebook, o limite del tuo piano raggiunto',
      );
    }
    final line = words
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    return NlmException(
      NlmFailure.failed,
      line.isEmpty || line.startsWith('<')
          ? 'Gemini Notebook ha risposto con un errore'
                '${status == 0 ? '' : ' ($status)'}'
          : _clip(line, 200),
    );
  }

  /// The words of an error the MCP side answered with.
  static String? _mcpWords(String body) {
    final result = _map(_map(_rpcMessage(body))?['result']);
    return result == null ? null : _words(result);
  }

  /// The first text of an MCP tool's result.
  static String? _words(Map<String, dynamic> result) {
    final content = result['content'];
    if (content is! List || content.isEmpty) return null;
    final text = _map(content.first)?['text'];
    return text is String ? text : null;
  }

  /// The JSON-RPC answer in [body]: plain JSON, or a stream of events.
  static Object? _rpcMessage(String body) {
    final plain = _decode(body);
    if (plain != null) return plain;
    for (final line in const LineSplitter().convert(body)) {
      if (!line.startsWith('data:')) continue;
      final message = _map(_decode(line.substring(5)));
      if (message != null && message['id'] != null) return message;
    }
    return null;
  }

  static Object? _decode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  static Map<String, dynamic>? _map(Object? v) =>
      v is Map ? Map<String, dynamic>.from(v) : null;

  static String _last(Object? name) =>
      name is String ? name.split('/').last : '';

  static String? _url(Object? v) =>
      v is String && v.trim().isNotEmpty ? v.trim() : null;

  static NlmNotebook? _notebookFrom(Object? e) {
    final m = _map(e);
    final id = _last(m?['name']);
    if (m == null || !isValidNotebookId(id)) return null;
    final title = m['displayName'];
    return NlmNotebook(id: id, title: title is String ? title : '');
  }

  static NlmSource? _sourceFrom(Object? e) {
    final m = _map(e);
    final id = _last(m?['name']);
    if (m == null || id.isEmpty || m['state'] == 'DELETING') return null;
    final title = m['displayName'];
    return NlmSource(
      id: id,
      title: title is String ? title : '',
      url: _url(m['originalUrl']) ?? _url(_map(m['webContent'])?['url']),
      state: switch (m['state']) {
        'PROCESSING' => NlmSourceState.reading,
        'FAILED' => NlmSourceState.failed,
        _ => NlmSourceState.ready,
      },
    );
  }

  /// One reference for each source, in the order the answer first needs
  /// them, and where each is needed. Google counts in UTF-8 bytes.
  static NlmAnswer _answerFrom(String answer, Map<String, dynamic> grounding) {
    final chunks = grounding['groundingChunks'];
    final references = <NlmReference>[];
    final places = <int, int>{}; // chunk → reference
    for (final (i, c) in (chunks is List ? chunks : const []).indexed) {
      final s = _map(_map(c)?['sourceReference']);
      final id = _last(s?['source']);
      if (s == null || id.isEmpty) continue;
      var at = references.indexWhere((r) => r.sourceId == id);
      if (at < 0) {
        final title = s['displayName'];
        references.add(
          NlmReference(
            sourceId: id,
            title: title is String ? title.trim() : '',
            url: _url(s['originalUrl']),
          ),
        );
        at = references.length - 1;
      }
      places[i] = at;
    }
    final bytes = utf8.encode(answer);
    final marks = <int, Set<int>>{};
    final supports = grounding['groundingSupports'];
    for (final e in supports is List ? supports : const []) {
      final m = _map(e);
      final end = _map(m?['segment'])?['endIndex'];
      final cited = m?['groundingChunkIndices'];
      if (end is! int || end <= 0 || end > bytes.length || cited is! List) {
        continue;
      }
      // Not in the middle of a character.
      if (end < bytes.length && (bytes[end] & 0xC0) == 0x80) continue;
      final found = {for (final i in cited) ?places[i]};
      if (found.isEmpty) continue;
      marks
          .putIfAbsent(utf8.decode(bytes.sublist(0, end)).length, () => {})
          .addAll(found);
    }
    return NlmAnswer(
      answer: answer,
      references: references,
      marks: [
        for (final m in marks.entries)
          (at: m.key, cited: m.value.toList()..sort()),
      ],
    );
  }

  static String _clip(String s, int max) =>
      s.length <= max ? s : '${String.fromCharCodes(s.runes.take(max - 1))}…';
}

/// A file between two pieces of text, read from the disk as it goes: 200 MB
/// never sit in memory.
class _FileRequest extends http.BaseRequest {
  _FileRequest(
    Uri url, {
    required this.head,
    required this.body,
    required this.tail,
    required int length,
  }) : super('POST', url) {
    contentLength = length;
  }

  final List<int> head;
  final Stream<List<int>> Function() body;
  final List<int> tail;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_parts());
  }

  Stream<List<int>> _parts() async* {
    yield head;
    yield* body();
    yield tail;
  }
}

/// Name suffixes that never name a page of the public web.
const _localSuffixes = [
  '.localhost',
  '.local',
  '.test',
  '.internal',
  '.lan',
  '.home.arpa',
  '.localdomain',
];

/// Whether [url] is a page of the public web: the only kind of address that
/// may leave this machine for NotebookLM. Not: other schemes, credentials in
/// the address, `localhost` and the names that only mean something locally
/// (`*.localhost`, `*.local`, `*.test`, `*.internal`, `*.lan`, a name with no
/// dot), an address written as a number (`http://2130706433/`), the loopback,
/// the private ranges (10/8, 172.16/12, 192.168/16), link-local (169.254/16,
/// fe80::/10), carrier-grade NAT and the tailnet (100.64/10), unique-local
/// IPv6 (fc00::/7) and multicast.
bool isPublicWebUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return false;
  }
  if (uri.userInfo.isNotEmpty) return false;
  var host = uri.host.toLowerCase();
  if (host.endsWith('.')) host = host.substring(0, host.length - 1);
  if (host.isEmpty) return false;
  final ip = InternetAddress.tryParse(host);
  if (ip != null) return !_isLocalAddress(ip);
  if (!host.contains('.')) return false;
  for (final suffix in _localSuffixes) {
    if (host.endsWith(suffix)) return false;
  }
  // No top-level domain is a number: `127.1` is an address in disguise.
  return !RegExp(r'^[0-9]+$').hasMatch(host.split('.').last);
}

bool _isLocalAddress(InternetAddress ip) {
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv4) return _isLocalV4(b);
  if (b.every((x) => x == 0)) return true; // ::
  if (b.take(15).every((x) => x == 0) && b[15] == 1) return true; // ::1
  // ::ffff:a.b.c.d is the IPv4 address a.b.c.d.
  if (b.take(10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff) {
    return _isLocalV4(b.sublist(12));
  }
  if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7 unique-local
  if (b[0] == 0xfe) return true; // fe80::/10 link-local (and fec0::/10)
  if (b[0] == 0xff) return true; // multicast
  return false;
}

bool _isLocalV4(List<int> b) {
  if (b[0] == 0 || b[0] == 10 || b[0] == 127) return true;
  if (b[0] == 100 && (b[1] & 0xc0) == 64) return true; // 100.64.0.0/10
  if (b[0] == 169 && b[1] == 254) return true;
  if (b[0] == 172 && (b[1] & 0xf0) == 16) return true; // 172.16.0.0/12
  if (b[0] == 192 && b[1] == 168) return true;
  return b[0] >= 224; // multicast, reserved and the broadcast
}
