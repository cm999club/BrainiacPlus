import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The personal OpenWA of BrainiacPlus (spec
/// 2026-12-10-whatsapp-personale-design): the container
/// `openwa-personale` of `~/ai/compose/whatsapp.yml`, on the loopback only.
/// another project's OpenWA on 2785 is another one, never this.
final Uri kWhatsappBaseUrl = Uri.parse('http://127.0.0.1:2790');

/// The name of the one WhatsApp session BrainiacPlus keeps in its OpenWA.
const kWhatsappSessionName = 'personale';

/// Where a session is, in OpenWA's own words (`SessionResponseDto.status`).
enum WaSessionStatus {
  created,
  initializing,
  qrReady,
  authenticating,
  ready,
  disconnected,
  actionRequired,
  failed,
  unknown;

  static WaSessionStatus parse(Object? raw) => switch (raw) {
    'created' => created,
    'initializing' => initializing,
    'qr_ready' => qrReady,
    'authenticating' => authenticating,
    'ready' => ready,
    'disconnected' => disconnected,
    'action_required' => actionRequired,
    'failed' => failed,
    _ => unknown,
  };
}

/// The few facts of a session the app reads.
class WaSession {
  const WaSession({
    required this.id,
    required this.name,
    required this.status,
    this.statusRaw = '',
    this.phone,
    this.pushName,
    this.lastError,
  });

  final String id;
  final String name;
  final WaSessionStatus status;

  /// [status] as OpenWA wrote it, for the details under the card.
  final String statusRaw;

  /// The linked number, once the phone scanned the code.
  final String? phone;
  final String? pushName;
  final String? lastError;

  static WaSession? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    String? text(String k) {
      final v = json[k];
      return v is String && v.isNotEmpty ? v : null;
    }

    return WaSession(
      id: id,
      name: text('name') ?? '',
      status: WaSessionStatus.parse(json['status']),
      statusRaw: text('status') ?? '',
      phone: text('phone'),
      pushName: text('pushName'),
      lastError: text('lastError'),
    );
  }
}

/// A chat of the list (`ChatSummaryDto`).
class WaChat {
  const WaChat({
    required this.id,
    required this.name,
    required this.kind,
    this.phone,
    this.unread = 0,
    this.lastMessage,
    this.timestamp,
  });

  final String id;
  final String name;

  /// `individual`, `group`, `channel`, `status`, `broadcast`, `unknown`.
  final String kind;
  final String? phone;
  final int unread;
  final String? lastMessage;

  /// When the last message came, epoch milliseconds or seconds as OpenWA
  /// gives it; see [time].
  final num? timestamp;

  bool get isPerson => kind == 'individual';

  /// By kind, or by how WhatsApp writes the address of a group.
  bool get isGroup =>
      kind == 'group' || (kind == 'unknown' && id.endsWith('@g.us'));

  /// A person or a group: where the app may write. Never a channel, a
  /// status or a broadcast list.
  bool get canReceive => isPerson || isGroup;

  /// The chat a saved line (a draft, a scheduled send) is for: its kind is
  /// in its address.
  factory WaChat.saved({required String id, required String name}) => WaChat(
    id: id,
    name: name,
    kind: id.endsWith('@g.us') ? 'group' : 'individual',
  );

  DateTime? get time => _epoch(timestamp);

  static WaChat? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    final name = json['name'];
    final unread = json['unreadCount'];
    return WaChat(
      id: id,
      name: name is String ? name : '',
      kind: json['kind'] is String ? json['kind'] as String : 'unknown',
      phone: json['phone'] is String ? json['phone'] as String : null,
      unread: unread is num ? unread.toInt() : 0,
      lastMessage: json['lastMessage'] is String
          ? json['lastMessage'] as String
          : null,
      timestamp: json['timestamp'] is num ? json['timestamp'] as num : null,
    );
  }
}

/// A message of a chat (`MessageListItemDto`).
class WaMessage {
  const WaMessage({
    required this.id,
    required this.chatId,
    required this.body,
    required this.type,
    required this.incoming,
    this.author,
    this.timestamp,
  });

  final String id;
  final String chatId;
  final String body;
  final String type;
  final bool incoming;
  final String? author;
  final num? timestamp;

  DateTime? get time => _epoch(timestamp);

  static WaMessage? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final chat = json['chatId'];
    if (id is! String || chat is! String) return null;
    String? text(String k) => json[k] is String ? json[k] as String : null;
    return WaMessage(
      id: id,
      chatId: chat,
      body: text('body') ?? '',
      type: text('type') ?? 'unknown',
      incoming: text('direction') != 'outgoing',
      author: text('author'),
      timestamp: json['timestamp'] is num ? json['timestamp'] as num : null,
    );
  }
}

/// OpenWA writes times in milliseconds; a number that small is seconds.
DateTime? _epoch(num? t) {
  if (t == null || t <= 0) return null;
  final ms = t < 1e11 ? (t * 1000).toInt() : t.toInt();
  return DateTime.fromMillisecondsSinceEpoch(ms);
}

/// The code to scan: a PNG as a data URL, and where the session is.
class WaQr {
  const WaQr({required this.dataUrl, required this.status});

  final String dataUrl;
  final WaSessionStatus status;

  /// The PNG bytes of [dataUrl], or null when it is not a base64 PNG.
  List<int>? get pngBytes {
    const prefix = 'data:image/png;base64,';
    if (!dataUrl.startsWith(prefix)) return null;
    try {
      return base64Decode(dataUrl.substring(prefix.length));
    } on FormatException {
      return null;
    }
  }
}

/// An API key OpenWA just made: [apiKey] is shown once and never again.
class WaNewKey {
  const WaNewKey({required this.id, required this.apiKey});

  final String id;
  final String apiKey;
}

/// A refusal or a failure of OpenWA, or of the way to it.
class OpenWaException implements Exception {
  const OpenWaException(
    this.message, {
    this.statusCode,
    this.code,
    this.method,
    this.path,
    this.raw,
  });

  final String message;

  /// The HTTP status, null when OpenWA did not answer.
  final int? statusCode;

  /// OpenWA's own error code (`ErrorResponse.code`), when it gives one.
  final String? code;

  /// The request that failed (`POST`, `/api/sessions/…/start`), for the
  /// details under the card: never a key, never a body.
  final String? method;
  final String? path;

  /// OpenWA's own words, when [message] says them otherwise (a 401 or 403
  /// gets a sentence of ours).
  final String? raw;

  /// Whether OpenWA refused a start because the session already runs or
  /// is starting (`400 Session is already started|starting`).
  bool get alreadyStarted =>
      statusCode == 400 && (raw ?? message).contains('already start');

  /// One line for the details: what was asked, what came back.
  String get debugLine {
    final what = [?method, ?path].join(' ');
    final answer = [
      if (statusCode != null) 'HTTP $statusCode' else 'nessuna risposta',
      ?code,
    ].join(' · ');
    final words = raw ?? message;
    return [if (what.isNotEmpty) what, answer, words].join(' → ');
  }

  @override
  String toString() => message;
}

/// The door to the personal OpenWA's REST API. Loopback only: any other
/// host is refused when the client is built, redirects are never followed,
/// and an answer over [maxBodyBytes] is dropped. The key goes in
/// `X-API-Key` and never in a URL.
class OpenWaClient {
  OpenWaClient({
    Uri? base,
    required String apiKey,
    HttpClient? http,
    this.timeout = const Duration(seconds: 20),
  }) : base = base ?? kWhatsappBaseUrl,
       _key = apiKey,
       _http = http ?? HttpClient() {
    final why = refusalFor(this.base);
    if (why != null) throw ArgumentError(why);
    _http.connectionTimeout = const Duration(seconds: 5);
  }

  final Uri base;
  final String _key;
  final HttpClient _http;
  final Duration timeout;

  /// Bigger than any answer the app asks for: a QR data URL is ~10 KB.
  static const maxBodyBytes = 2 * 1024 * 1024;

  /// Why [base] is not the personal OpenWA's kind of address; null when it
  /// is: plain http on 127.0.0.1, with a port, and nothing else.
  static String? refusalFor(Uri base) {
    if (base.scheme != 'http') return 'OpenWA si chiama solo in http locale.';
    if (base.host != '127.0.0.1') {
      return 'OpenWA si chiama solo su 127.0.0.1, mai su ${base.host}.';
    }
    if (!base.hasPort) return 'Manca la porta di OpenWA.';
    if (base.userInfo.isNotEmpty) return 'Niente credenziali nell\'indirizzo.';
    return null;
  }

  void close() => _http.close(force: true);

  /// `GET /api/health`: true when OpenWA answers `status: ok`. Needs no key.
  Future<bool> healthy() async {
    try {
      final body = await _send('GET', '/api/health', auth: false);
      return body is Map && body['status'] == 'ok';
    } on OpenWaException {
      return false;
    }
  }

  Future<List<WaSession>> listSessions() async {
    final body = await _send('GET', '/api/sessions');
    if (body is! List) throw const OpenWaException('Risposta illeggibile.');
    return [for (final s in body) ?WaSession.fromJson(s)];
  }

  Future<WaSession> createSession(String name) async =>
      _session(await _send('POST', '/api/sessions', body: {'name': name}));

  Future<WaSession> session(String id) async =>
      _session(await _send('GET', '/api/sessions/${_seg(id)}'));

  /// Starts the session. A session whose engine is still up (also after
  /// the phone dropped it) is refused with `400 Session is already
  /// started`: see [OpenWaException.alreadyStarted] and [stopSession].
  Future<WaSession> startSession(String id) async =>
      _session(await _send('POST', '/api/sessions/${_seg(id)}/start'));

  /// `POST /api/sessions/{id}/stop`: closes the engine and keeps the
  /// login, so a start afterwards reconnects or shows a new code.
  Future<WaSession> stopSession(String id) async =>
      _session(await _send('POST', '/api/sessions/${_seg(id)}/stop'));

  Future<WaQr> qr(String id) async {
    final body = await _send('GET', '/api/sessions/${_seg(id)}/qr');
    if (body is! Map || body['qrCode'] is! String) {
      throw const OpenWaException('Il codice non è arrivato.');
    }
    return WaQr(
      dataUrl: body['qrCode'] as String,
      status: WaSessionStatus.parse(body['status']),
    );
  }

  /// `POST /api/auth/api-keys` (admin only): a key of [role] that reaches
  /// only [allowedSessions].
  Future<WaNewKey> createApiKey({
    required String name,
    required String role,
    required List<String> allowedSessions,
  }) async {
    final body = await _send(
      'POST',
      '/api/auth/api-keys',
      body: {'name': name, 'role': role, 'allowedSessions': allowedSessions},
    );
    if (body is! Map || body['apiKey'] is! String || body['id'] is! String) {
      throw const OpenWaException('La chiave nuova non è arrivata.');
    }
    return WaNewKey(id: body['id'] as String, apiKey: body['apiKey'] as String);
  }

  /// `GET /api/sessions/{id}/chats`: the active chats, newest first as
  /// OpenWA keeps them.
  Future<List<WaChat>> chats(String sessionId, {int limit = 50}) async {
    final body = await _send(
      'GET',
      '/api/sessions/${_seg(sessionId)}/chats',
      query: {'limit': '$limit'},
    );
    if (body is! List) throw const OpenWaException('Risposta illeggibile.');
    return [for (final c in body) ?WaChat.fromJson(c)];
  }

  /// `GET /api/sessions/{id}/messages` of one chat, newest first by message
  /// time, without media payloads.
  Future<List<WaMessage>> messages(
    String sessionId, {
    required String chatId,
    int limit = 20,
  }) async {
    final body = await _send(
      'GET',
      '/api/sessions/${_seg(sessionId)}/messages',
      query: {
        'chatId': chatId,
        'limit': '$limit',
        'orderBy': 'timestamp',
        'inlineMedia': 'false',
      },
    );
    final list = body is Map ? body['messages'] : null;
    if (list is! List) throw const OpenWaException('Risposta illeggibile.');
    return [for (final m in list) ?WaMessage.fromJson(m)];
  }

  /// `POST /api/sessions/{id}/messages/send-text`. [idempotencyKey] makes a
  /// retry of the same send arrive once.
  Future<String> sendText(
    String sessionId, {
    required String chatId,
    required String text,
    required String idempotencyKey,
  }) async {
    final body = await _send(
      'POST',
      '/api/sessions/${_seg(sessionId)}/messages/send-text',
      body: {'chatId': chatId, 'text': text, 'linkPreview': false},
      headers: {'Idempotency-Key': idempotencyKey},
    );
    final id = body is Map ? body['messageId'] : null;
    if (id is! String) throw const OpenWaException('Invio senza conferma.');
    return id;
  }

  WaSession _session(Object? body) =>
      WaSession.fromJson(body) ??
      (throw const OpenWaException('Risposta illeggibile.'));

  static String _seg(String id) => Uri.encodeComponent(id);

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    Map<String, String>? query,
    Map<String, String>? headers,
    bool auth = true,
  }) async {
    final uri = base.replace(path: path, queryParameters: query);
    try {
      final req = await _http.openUrl(method, uri).timeout(timeout);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (auth) req.headers.set('X-API-Key', _key);
      headers?.forEach(req.headers.set);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(timeout);
      final bytes = <int>[];
      await for (final chunk in res.timeout(timeout)) {
        bytes.addAll(chunk);
        if (bytes.length > maxBodyBytes) {
          throw const OpenWaException('Risposta troppo grande.');
        }
      }
      final text = utf8.decode(bytes, allowMalformed: true);
      Object? json;
      if (text.trim().isNotEmpty) {
        try {
          json = jsonDecode(text);
        } on FormatException {
          json = null;
        }
      }
      if (res.statusCode >= 200 && res.statusCode < 300) return json;
      throw _refusal(res.statusCode, json, method: method, path: path);
    } on OpenWaException catch (e) {
      if (e.path != null) rethrow;
      throw OpenWaException(
        e.message,
        statusCode: e.statusCode,
        code: e.code,
        method: method,
        path: path,
        raw: e.raw,
      );
    } on TimeoutException {
      throw OpenWaException(
        'OpenWA non risponde in tempo.',
        method: method,
        path: path,
      );
    } on SocketException catch (e) {
      throw OpenWaException(
        'OpenWA non è acceso.',
        method: method,
        path: path,
        raw: e.osError?.message ?? e.message,
      );
    } on HttpException catch (e) {
      throw OpenWaException(
        'OpenWA non risponde: ${e.message}',
        method: method,
        path: path,
      );
    }
  }

  static OpenWaException _refusal(
    int status,
    Object? json, {
    String? method,
    String? path,
  }) {
    String? message;
    String? code;
    if (json is Map) {
      final m = json['message'];
      message = m is String ? m : (m is List ? m.join('; ') : null);
      code = json['code'] is String ? json['code'] as String : null;
    }
    final text = switch (status) {
      401 => 'La chiave di OpenWA non va.',
      403 => 'Questa chiave di OpenWA non può farlo.',
      _ => message ?? 'OpenWA ha risposto $status.',
    };
    return OpenWaException(
      text,
      statusCode: status,
      code: code,
      method: method,
      path: path,
      raw: message,
    );
  }
}
