import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../mcp/mcp_launch_path.dart';
import '../services/outgoing_scrub.dart';
import '../services/agentic_runner.dart'
    show AgentRunCancelled, CancellationSignal;
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Runs `nlm` with [args] and gives up after the timeout. Injected in tests.
typedef NlmRun =
    Future<ProcessResult> Function(List<String> args, Duration timeout);

final _notebookId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9-]{0,127}$');

/// Whether [id] can be a NotebookLM notebook id: letters, digits and dashes,
/// 1 to 128 characters, not starting with a dash. It ends up on a command
/// line and in a URL, and `research.json` or a list can hold anything.
bool isValidNotebookId(String id) => _notebookId.hasMatch(id);

/// Why a call to NotebookLM did not work.
enum NlmFailure {
  /// The `nlm` binary is not on this machine.
  missing,

  /// The Google login of `nlm` has to be renewed (`nlm login`).
  authExpired,

  /// Anything else: a timeout, an error of NotebookLM, output not understood.
  failed,
}

/// A call to `nlm` that did not work. [message] is Italian and fit to show.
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
  final int sourceCount;

  const NlmNotebook({
    required this.id,
    required this.title,
    required this.sourceCount,
  });
}

/// One citation of an answer: the source it comes from, its number in the
/// answer text and the passage quoted.
class NlmReference {
  final String sourceId;
  final int number;
  final String citedText;

  const NlmReference({
    required this.sourceId,
    required this.number,
    required this.citedText,
  });
}

class NlmAnswer {
  final String answer;
  final List<NlmReference> references;

  const NlmAnswer({required this.answer, this.references = const []});
}

/// A source of a notebook. [url] is null for what has none (YouTube, pasted
/// text, files).
class NlmSource {
  final String id;
  final String title;
  final String? url;

  const NlmSource({required this.id, required this.title, this.url});
}

/// Drives the `nlm` CLI (notebooklm-mcp-cli) with `--json`. It does not go
/// through the app's MCP client: that one gives up after 30 s and a deep
/// research takes minutes. Every call is bounded by its own timeout and takes
/// an optional [CancellationSignal]: a call that is cancelled ends at once with
/// [AgentRunCancelled], and with the default runner the `nlm` process it
/// started is killed. (A runner injected in tests cannot be told to stop; its
/// call is just no longer waited for.)
///
/// Only `listNotebooks`, `query` and `sources` read; `createNotebook`,
/// `research` and `addUrls` write to the user's Google account and are only
/// called from what the user asked for in the UI.
class NotebookLmClient {
  static const listTimeout = Duration(seconds: 45);

  /// `nlm` caps a query at 120 s itself; the process gets a little more.
  static const queryTimeout = Duration(seconds: 150);
  static const createTimeout = Duration(seconds: 60);
  static const addTimeout = Duration(minutes: 3);
  static const fastResearchTimeout = Duration(minutes: 3);
  static const deepResearchTimeout = Duration(minutes: 8);

  /// What the user reads when a call outlives its timeout.
  static const timedOutMessage = 'NotebookLM non ha risposto in tempo';

  final NlmRun? _injected;

  /// With no [run], the real `nlm` (never under `flutter test`, where it would
  /// talk to the developer's Google account).
  NotebookLmClient({NlmRun? run}) : _injected = run;

  /// The notebook's page, to open in the browser.
  static String notebookUrl(String id) =>
      'https://notebooklm.google.com/notebook/$id';

  /// `nlm` found like the MCP servers are (`~/.local/bin` and friends): the
  /// app started from the desktop menu does not have the shell's PATH.
  static Future<ProcessResult> _defaultRun(
    List<String> args,
    Duration timeout,
    CancellationSignal? signal,
  ) {
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      throw const NlmException(NlmFailure.failed, 'nlm disabilitato nei test');
    }
    final launch = resolveMcpLaunch('nlm');
    return runBounded(
      launch.executable,
      args,
      timeout,
      environment: {pathVariableName(): launch.path},
      signal: signal,
    );
  }

  Future<ProcessResult> _call(
    List<String> args,
    Duration timeout,
    CancellationSignal? signal,
  ) {
    final injected = _injected;
    if (injected == null) return _defaultRun(args, timeout, signal);
    final call = injected(args, timeout);
    if (signal == null) return call;
    // The injected runner cannot be told to stop: stop waiting for it.
    final stopped = Completer<ProcessResult>();
    signal.onCancel(() {
      if (!stopped.isCompleted) {
        stopped.completeError(const AgentRunCancelled());
      }
    });
    return Future.any([call, stopped.future]);
  }

  Future<List<NlmNotebook>> listNotebooks({CancellationSignal? signal}) async {
    final decoded = _json(
      await _exec(
        const ['notebook', 'list', '--json'],
        listTimeout,
        signal: signal,
      ),
    );
    final list = decoded is Map ? decoded['notebooks'] : decoded;
    if (list is! List) throw _unreadable;
    return [for (final e in list) ?_notebookFrom(e)];
  }

  Future<NlmNotebook> createNotebook(String title) async {
    final out = await _exec([
      'notebook',
      'create',
      _positional(title),
      '--json',
    ], createTimeout);
    Object? decoded;
    try {
      decoded = _json(out);
    } on NlmException catch (e) {
      // Plain text: the id is looked for below. A real error is not swallowed.
      if (!identical(e, _unreadable)) rethrow;
    }
    final found =
        _notebookFrom(decoded) ?? _notebookFrom(_map(decoded)?['notebook']);
    if (found != null) {
      return NlmNotebook(
        id: found.id,
        title: found.title.isEmpty ? title : found.title,
        sourceCount: found.sourceCount,
      );
    }
    final id = _uuid.firstMatch(out)?.group(0);
    if (id == null) {
      throw const NlmException(
        NlmFailure.failed,
        'NotebookLM non ha restituito il notebook creato',
      );
    }
    return NlmNotebook(id: id, title: title, sourceCount: 0);
  }

  Future<NlmAnswer> query(
    String notebookId,
    String question, {
    CancellationSignal? signal,
  }) async {
    _checkId(notebookId);
    final decoded = _json(
      await _exec(
        [
          'notebook',
          'query',
          notebookId,
          _positional(question),
          '--json',
          '--timeout',
          '120',
        ],
        queryTimeout,
        signal: signal,
      ),
    );
    var body = _map(decoded);
    // Some versions wrap the answer: {"value": {...}}.
    if (body != null && body['answer'] == null) {
      body = _map(body['value']) ?? _map(body['result']) ?? body;
    }
    final answer = body?['answer'];
    if (answer is! String || answer.trim().isEmpty) {
      throw const NlmException(
        NlmFailure.failed,
        'NotebookLM non ha dato una risposta',
      );
    }
    final refs = body?['references'];
    return NlmAnswer(
      answer: answer.trim(),
      references: [
        if (refs is List)
          for (final r in refs) ?_referenceFrom(r),
      ],
    );
  }

  /// Lets NotebookLM search the web for [query] and import what it finds into
  /// the notebook. Deep takes minutes. Returns when the sources are in.
  Future<void> research(
    String notebookId,
    String query, {
    required bool deep,
    CancellationSignal? signal,
  }) async {
    _checkId(notebookId);
    await _exec(
      [
        'research',
        'start',
        _positional(query),
        '--notebook-id',
        notebookId,
        '--mode',
        deep ? 'deep' : 'fast',
        '--auto-import',
      ],
      deep ? deepResearchTimeout : fastResearchTimeout,
      signal: signal,
    );
  }

  /// Adds pages to the notebook. Only public web addresses go: one of this
  /// machine or of the local network ([isPublicWebUrl]) is left out here too,
  /// whoever asked, because it would hand Google an address that means nothing
  /// to it and says what runs here.
  Future<void> addUrls(String notebookId, List<String> urls) async {
    _checkId(notebookId);
    final sendable = [
      for (final u in urls)
        if (isPublicWebUrl(u)) u,
    ];
    if (sendable.isEmpty) return;
    await _exec([
      'source',
      'add',
      notebookId,
      for (final u in sendable) ...['--url', u],
    ], addTimeout);
  }

  Future<List<NlmSource>> sources(
    String notebookId, {
    CancellationSignal? signal,
  }) async {
    _checkId(notebookId);
    final decoded = _json(
      await _exec(
        ['source', 'list', notebookId, '--json'],
        listTimeout,
        signal: signal,
      ),
    );
    final list = decoded is Map ? decoded['sources'] : decoded;
    if (list is! List) throw _unreadable;
    return [for (final e in list) ?_sourceFrom(e)];
  }

  // --- plumbing -------------------------------------------------------------

  static const _unreadable = NlmException(
    NlmFailure.failed,
    'Risposta di NotebookLM non leggibile',
  );

  static final _uuid = RegExp(
    r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
    caseSensitive: false,
  );

  /// What nlm says when the Google login is gone. `401` and `auth` stand on
  /// word boundaries: a notebook id with 401 in it is not a login problem.
  static final _authWords = RegExp(
    r'login|\bauth|expired|\b401\b|unauthenticated|unauthori[sz]ed',
    caseSensitive: false,
  );

  static void _checkId(String id) {
    if (!isValidNotebookId(id)) {
      throw const NlmException(
        NlmFailure.failed,
        'Identificativo del notebook non valido',
      );
    }
  }

  /// Runs one call and returns its stdout; throws an [NlmException] when it
  /// did not work, [AgentRunCancelled] when [signal] was cancelled.
  Future<String> _exec(
    List<String> args,
    Duration timeout, {
    CancellationSignal? signal,
  }) async {
    if (signal?.isCancelled ?? false) throw const AgentRunCancelled();
    final ProcessResult result;
    try {
      result = await _call(args, timeout, signal);
    } on NlmException {
      rethrow;
    } on AgentRunCancelled {
      rethrow;
    } on ProcessException {
      throw const NlmException(NlmFailure.missing, 'nlm non trovato');
    } on TimeoutException {
      throw const NlmException(NlmFailure.failed, timedOutMessage);
    } catch (e) {
      throw NlmException(NlmFailure.failed, 'NotebookLM non risponde: $e');
    }
    final out = '${result.stdout}';
    if (result.exitCode != 0) {
      throw _problem('$out\n${result.stderr}', exitCode: result.exitCode);
    }
    return out;
  }

  /// The failure a piece of CLI output stands for: a login that has to be
  /// renewed when it says so, else the last line it printed.
  static NlmException _problem(String text, {int? exitCode}) {
    if (_authWords.hasMatch(text)) {
      return const NlmException(
        NlmFailure.authExpired,
        'Accesso scaduto: esegui `nlm login` nel terminale',
      );
    }
    final lines = text
        .split('\n')
        .map((l) => l.trim().replaceFirst(RegExp(r'^Error:\s*'), ''))
        .where((l) => l.isNotEmpty)
        .toList();
    final last = lines.isEmpty
        ? 'nlm è uscito con codice ${exitCode ?? 1}'
        : lines.last;
    return NlmException(
      NlmFailure.failed,
      last.length <= 200 ? last : '${last.substring(0, 200)}…',
    );
  }

  /// The JSON in [out], also when `nlm` printed a notice line before it. An
  /// error object (`{"status": "error", "error": "…"}`) is thrown.
  static Object? _json(String out) {
    final text = out.trim();
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      final start = text.indexOf(RegExp(r'[\[{]'));
      if (start < 0) throw _unreadable;
      try {
        decoded = jsonDecode(text.substring(start));
      } on FormatException {
        throw _unreadable;
      }
    }
    final body = _map(decoded);
    final error = body?['error'];
    if (body != null &&
        (body['status'] == 'error' ||
            (error is String &&
                body['answer'] == null &&
                body['id'] == null))) {
      throw _problem(
        error is String ? error : 'NotebookLM ha risposto con un errore',
      );
    }
    return decoded;
  }

  static Map<String, dynamic>? _map(Object? v) =>
      v is Map ? Map<String, dynamic>.from(v) : null;

  static NlmNotebook? _notebookFrom(Object? e) {
    final m = _map(e);
    final id = m?['id'] ?? m?['notebook_id'];
    if (m == null || id is! String || !isValidNotebookId(id)) return null;
    final title = m['title'];
    final count = m['source_count'];
    return NlmNotebook(
      id: id,
      title: title is String ? title : '',
      sourceCount: count is num ? count.toInt() : 0,
    );
  }

  static NlmSource? _sourceFrom(Object? e) {
    final m = _map(e);
    final id = m?['id'];
    if (m == null || id is! String || id.isEmpty) return null;
    final title = m['title'];
    final url = m['url'];
    return NlmSource(
      id: id,
      title: title is String ? title : '',
      url: url is String && url.trim().isNotEmpty ? url.trim() : null,
    );
  }

  static NlmReference? _referenceFrom(Object? e) {
    final m = _map(e);
    final id = m?['source_id'];
    if (m == null || id is! String || id.isEmpty) return null;
    final number = m['citation_number'];
    final text = m['cited_text'];
    return NlmReference(
      sourceId: id,
      number: number is num ? number.toInt() : 0,
      citedText: text is String ? text : '',
    );
  }

  /// A positional argument the CLI could take for an option (a question or a
  /// title that starts with a dash), or choke on (a NUL byte).
  static String _positional(String s) {
    // What goes to NotebookLM leaves the machine: no token or key with it.
    final clean = scrubOutgoing(s.replaceAll('\u0000', ''));
    return clean.startsWith('-') ? ' $clean' : clean;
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

/// Runs [executable] with [args] and no shell, and kills it when it is still
/// going after [timeout] (a [TimeoutException] is thrown) or when [signal] is
/// cancelled ([AgentRunCancelled]); either way the process is gone when the
/// call ends. `Process.run` with a `.timeout()` on top leaves the child alive:
/// a deep research would go on for minutes after the app had stopped waiting
/// for it.
Future<ProcessResult> runBounded(
  String executable,
  List<String> args,
  Duration timeout, {
  Map<String, String>? environment,
  CancellationSignal? signal,
}) async {
  if (signal?.isCancelled ?? false) throw const AgentRunCancelled();
  final process = await Process.start(
    executable,
    args,
    environment: environment,
  );
  // Nothing is ever written to it; closing it keeps a CLI that waits for
  // input from waiting for ever.
  unawaited(process.stdin.close().then((_) {}, onError: (_) {}));
  // A byte that is not UTF-8 must not lose the whole answer.
  const decoder = Utf8Decoder(allowMalformed: true);
  final out = process.stdout.transform(decoder).join();
  final err = process.stderr.transform(decoder).join();
  var cancelled = false;
  var finished = false;
  signal?.onCancel(() {
    if (finished) return;
    cancelled = true;
    process.kill(ProcessSignal.sigkill);
  });
  try {
    final code = await process.exitCode.timeout(timeout);
    finished = true;
    if (cancelled) {
      unawaited(out.then((_) {}, onError: (_) {}));
      unawaited(err.then((_) {}, onError: (_) {}));
      throw const AgentRunCancelled();
    }
    return ProcessResult(process.pid, code, await out, await err);
  } on TimeoutException {
    finished = true;
    process.kill(ProcessSignal.sigkill);
    unawaited(out.then((_) {}, onError: (_) {}));
    unawaited(err.then((_) {}, onError: (_) {}));
    // The child is reaped before the call ends: nothing outlives it.
    await process.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () => -1,
    );
    rethrow;
  }
}
