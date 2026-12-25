/// OAuth for remote MCP servers (MCP authorization, revision 2025-06-18;
/// spec 2026-12-08-mcp-catalog-remote): discovery from the server's
/// protected-resource metadata, dynamic client registration, authorization
/// code with PKCE (S256) and a loopback redirect, refresh.
///
/// The tokens live in `~/.brainiac/mcp_oauth/tokens.json` (folder 0700,
/// file 0600, temp + rename like the GitHub App's token): one of the app's
/// secret folders, tmpfs inside `run`, refused by the file tools, and every
/// token is a known value of the scrubbers. Only the person's click starts a
/// login: the browser opens on the server's own page.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart' as crypto;

import '../../../core/services/trusted_tools.dart' show trustedChmodSync;
import 'mcp_client.dart' show kMcpProtocolVersion;
import 'mcp_http_transport.dart' show resourceMetadataOf;
import 'mcp_server_config.dart' show remoteUrlRefusal;

/// The folder of the tokens, inside `~/.brainiac`.
const kMcpOAuthFolder = 'mcp_oauth';

String mcpOAuthTokensPath(String home) =>
    '$home/.brainiac/$kMcpOAuthFolder/tokens.json';

/// One login: what the next refresh needs, and the token.
class McpOAuthGrant {
  const McpOAuthGrant({
    required this.clientId,
    required this.tokenEndpoint,
    required this.accessToken,
    this.clientSecret,
    this.refreshToken,
    this.expiresAt,
    this.resource,
  });

  final String clientId;
  final String? clientSecret;
  final String tokenEndpoint;
  final String accessToken;
  final String? refreshToken;

  /// When [accessToken] stops working; null = the server did not say.
  final DateTime? expiresAt;

  /// The `resource` the token was asked for.
  final String? resource;

  bool expiredAt(DateTime now) =>
      expiresAt != null &&
      now.isAfter(expiresAt!.subtract(const Duration(seconds: 60)));

  McpOAuthGrant renewed({
    required String accessToken,
    String? refreshToken,
    DateTime? expiresAt,
  }) => McpOAuthGrant(
    clientId: clientId,
    clientSecret: clientSecret,
    tokenEndpoint: tokenEndpoint,
    accessToken: accessToken,
    refreshToken: refreshToken ?? this.refreshToken,
    expiresAt: expiresAt,
    resource: resource,
  );

  Map<String, Object?> toJson() => {
    'clientId': clientId,
    if (clientSecret != null) 'clientSecret': clientSecret,
    'tokenEndpoint': tokenEndpoint,
    'accessToken': accessToken,
    if (refreshToken != null) 'refreshToken': refreshToken,
    if (expiresAt != null) 'expiresAt': expiresAt!.millisecondsSinceEpoch,
    if (resource != null) 'resource': resource,
  };

  static McpOAuthGrant? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['clientId'];
    final endpoint = raw['tokenEndpoint'];
    final token = raw['accessToken'];
    if (id is! String || endpoint is! String || token is! String) return null;
    final exp = raw['expiresAt'];
    String? str(String k) => raw[k] is String ? raw[k] as String : null;
    return McpOAuthGrant(
      clientId: id,
      clientSecret: str('clientSecret'),
      tokenEndpoint: endpoint,
      accessToken: token,
      refreshToken: str('refreshToken'),
      expiresAt: exp is int ? DateTime.fromMillisecondsSinceEpoch(exp) : null,
      resource: str('resource'),
    );
  }
}

/// The logins of every remote server, by its address.
class McpOAuthStore {
  McpOAuthStore(this.home);

  final String home;

  File get file => File(mcpOAuthTokensPath(home));

  static const _maxBytes = 256 * 1024;

  /// Every stored grant; empty when the file is missing, damaged, too big or
  /// not a plain file (a link there was not written by the app).
  Map<String, McpOAuthGrant> readAll() {
    RandomAccessFile? f;
    try {
      if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return {};
      }
      f = file.openSync();
      if (f.lengthSync() > _maxBytes) return {};
      final raw = jsonDecode(utf8.decode(f.readSync(_maxBytes)));
      if (raw is! Map) return {};
      return {
        for (final e in raw.entries)
          if (e.key is String)
            e.key as String: ?McpOAuthGrant.tryFromJson(e.value),
      };
    } catch (_) {
      return {};
    } finally {
      f?.closeSync();
    }
  }

  McpOAuthGrant? read(String url) => readAll()[url];

  /// Every token, for the scrubbers.
  List<String> secrets() => [
    for (final g in readAll().values) ...[
      g.accessToken,
      ?g.refreshToken,
      ?g.clientSecret,
    ],
  ].where((s) => s.length >= 8).toList();

  bool put(String url, McpOAuthGrant grant) =>
      _write({...readAll(), url: grant});

  bool remove(String url) {
    final all = readAll();
    if (all.remove(url) == null) return true;
    return _write(all);
  }

  /// Windows has no `chmod`: there the person's profile folder is already
  /// closed to the other accounts, as for the gateway's token files.
  static bool _private(String path, String mode) =>
      Platform.isWindows || trustedChmodSync(path, mode);

  bool _write(Map<String, McpOAuthGrant> all) {
    final dir = file.parent;
    File? tmp;
    try {
      if (FileSystemEntity.typeSync(dir.path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        dir.createSync(recursive: true);
      }
      if (FileSystemEntity.typeSync(dir.path, followLinks: false) !=
          FileSystemEntityType.directory) {
        return false;
      }
      if (!_private(dir.path, '700')) return false;
      final suffix = Random.secure().nextInt(1 << 32).toRadixString(16);
      tmp = File('${file.path}.$suffix.tmp');
      tmp.createSync(exclusive: true);
      if (!_private(tmp.path, '600')) {
        tmp.deleteSync();
        return false;
      }
      tmp.writeAsStringSync(
        jsonEncode({for (final e in all.entries) e.key: e.value.toJson()}),
        flush: true,
      );
      tmp.renameSync(file.path);
      return true;
    } catch (_) {
      try {
        if (tmp != null && tmp.existsSync()) tmp.deleteSync();
      } catch (_) {}
      return false;
    }
  }
}

/// One HTTP answer as the OAuth flow reads it.
typedef OAuthReply = ({int status, String body, Map<String, String> headers});

/// The requests of the flow, injectable for the tests. None follows a
/// redirect.
abstract class OAuthHttp {
  Future<OAuthReply> get(Uri url);
  Future<OAuthReply> postJson(
    Uri url,
    Object body, {
    Map<String, String>? headers,
  });
  Future<OAuthReply> postForm(Uri url, Map<String, String> form);
}

class IoOAuthHttp implements OAuthHttp {
  IoOAuthHttp([HttpClient? client]) : _http = client ?? HttpClient() {
    _http
      ..connectionTimeout = const Duration(seconds: 15)
      ..userAgent = 'BrainiacPlus';
  }

  final HttpClient _http;

  Future<OAuthReply> _send(
    Future<HttpClientRequest> open,
    void Function(HttpClientRequest) fill,
  ) async {
    final request = await open.timeout(const Duration(seconds: 20));
    request.followRedirects = false;
    fill(request);
    final response = await request.close().timeout(const Duration(seconds: 20));
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
      if (bytes.length > 1 << 20) throw const FormatException('too big');
    }
    final headers = <String, String>{};
    response.headers.forEach((k, v) => headers[k.toLowerCase()] = v.join(','));
    return (
      status: response.statusCode,
      body: utf8.decode(bytes, allowMalformed: true),
      headers: headers,
    );
  }

  @override
  Future<OAuthReply> get(Uri url) => _send(
    _http.getUrl(url),
    (r) => r.headers.set(HttpHeaders.acceptHeader, 'application/json'),
  );

  @override
  Future<OAuthReply> postJson(
    Uri url,
    Object body, {
    Map<String, String>? headers,
  }) => _send(_http.postUrl(url), (r) {
    r.headers
      ..set(HttpHeaders.contentTypeHeader, 'application/json')
      ..set(HttpHeaders.acceptHeader, 'application/json, text/event-stream');
    headers?.forEach(r.headers.set);
    r.add(utf8.encode(jsonEncode(body)));
  });

  @override
  Future<OAuthReply> postForm(Uri url, Map<String, String> form) =>
      _send(_http.postUrl(url), (r) {
        r.headers
          ..set(
            HttpHeaders.contentTypeHeader,
            'application/x-www-form-urlencoded',
          )
          ..set(HttpHeaders.acceptHeader, 'application/json');
        r.add(utf8.encode(Uri(queryParameters: form).query));
      });
}

/// A login that did not go through, with a sentence for the person.
class McpOAuthFailure implements Exception {
  const McpOAuthFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Where the server's login lives, read from its metadata.
class McpOAuthPlan {
  const McpOAuthPlan({
    required this.resource,
    required this.authorizationEndpoint,
    required this.tokenEndpoint,
    this.registrationEndpoint,
    this.scopes = const [],
  });

  final String resource;
  final Uri authorizationEndpoint;
  final Uri tokenEndpoint;
  final Uri? registrationEndpoint;
  final List<String> scopes;
}

/// The flow, step by step; every step is a method, so each is tested alone.
class McpOAuth {
  McpOAuth({required this.http, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final OAuthHttp http;
  final DateTime Function() _now;

  /// Every address the flow reaches must pass [remoteUrlRefusal]: https, or
  /// http to this computer.
  static Uri _safe(String raw, String what) {
    if (remoteUrlRefusal(raw) != null) {
      throw McpOAuthFailure('$what non sicuro: $raw');
    }
    return Uri.parse(raw);
  }

  static Map<String, dynamic> _json(OAuthReply r, String what) {
    if (r.status != 200 && r.status != 201) {
      throw McpOAuthFailure('$what: HTTP ${r.status}');
    }
    try {
      final v = jsonDecode(r.body);
      if (v is Map<String, dynamic>) return v;
    } catch (_) {}
    throw McpOAuthFailure('$what: risposta non valida');
  }

  /// The server's own word on where its metadata is: the
  /// `resource_metadata` of the 401 to an unauthenticated `initialize`.
  Future<Uri?> probe(Uri server) async {
    try {
      final r = await http.postJson(server, {
        'jsonrpc': '2.0',
        'id': 0,
        'method': 'initialize',
        'params': {
          'protocolVersion': kMcpProtocolVersion,
          'capabilities': <String, Object?>{},
          'clientInfo': {'name': 'BrainiacPlus', 'version': '1'},
        },
      });
      if (r.status != 401) return null;
      return resourceMetadataOf(r.headers['www-authenticate']);
    } catch (_) {
      return null;
    }
  }

  /// The well-known addresses of [server]'s metadata, path first (RFC 9728
  /// §3.1), then the root.
  static List<Uri> protectedResourceCandidates(Uri server) => [
    if (server.path.isNotEmpty && server.path != '/')
      server.replace(
        path:
            '/.well-known/oauth-protected-resource${server.path.endsWith('/') ? server.path.substring(0, server.path.length - 1) : server.path}',
        query: null,
      ),
    server.replace(path: '/.well-known/oauth-protected-resource', query: null),
  ];

  /// The well-known addresses of an authorization server's metadata (RFC
  /// 8414 and OpenID Connect, with and without the issuer's path).
  static List<Uri> authServerCandidates(Uri issuer) {
    final path = issuer.path.endsWith('/')
        ? issuer.path.substring(0, issuer.path.length - 1)
        : issuer.path;
    return [
      issuer.replace(path: '/.well-known/oauth-authorization-server$path'),
      if (path.isNotEmpty)
        issuer.replace(path: '/.well-known/openid-configuration$path'),
      issuer.replace(path: '$path/.well-known/openid-configuration'),
    ];
  }

  /// Reads where to log in for [server].
  Future<McpOAuthPlan> discover(Uri server) async {
    final hinted = await probe(server);
    Map<String, dynamic>? resource;
    for (final url in [?hinted, ...protectedResourceCandidates(server)]) {
      try {
        final r = await http.get(_safe(url.toString(), 'Indirizzo'));
        if (r.status == 200) {
          resource = _json(r, 'Metadati del server');
          break;
        }
      } on McpOAuthFailure {
        rethrow;
      } catch (_) {}
    }
    final servers = resource?['authorization_servers'];
    // Senza metadati: il server stesso fa da server di autorizzazione (la
    // revisione 2025-03-26, ancora diffusa).
    final issuer =
        servers is List && servers.isNotEmpty && servers.first is String
        ? _safe(servers.first as String, 'Server di autorizzazione')
        : server.replace(path: '', query: null);
    Map<String, dynamic>? meta;
    for (final url in authServerCandidates(issuer)) {
      try {
        final r = await http.get(url);
        if (r.status == 200) {
          meta = _json(r, 'Metadati di accesso');
          break;
        }
      } catch (_) {}
    }
    if (meta == null) {
      throw const McpOAuthFailure(
        'Il server non dice dove si accede (nessun metadato OAuth).',
      );
    }
    final auth = meta['authorization_endpoint'];
    final token = meta['token_endpoint'];
    if (auth is! String || token is! String) {
      throw const McpOAuthFailure('Metadati di accesso incompleti.');
    }
    final methods = meta['code_challenge_methods_supported'];
    if (methods is List && !methods.contains('S256')) {
      throw const McpOAuthFailure('Il server non offre PKCE S256.');
    }
    final reg = meta['registration_endpoint'];
    final scopes = resource?['scopes_supported'];
    return McpOAuthPlan(
      resource: (resource?['resource'] is String)
          ? resource!['resource'] as String
          : server.toString(),
      authorizationEndpoint: _safe(auth, 'Indirizzo di accesso'),
      tokenEndpoint: _safe(token, 'Indirizzo dei token'),
      registrationEndpoint: reg is String
          ? _safe(reg, 'Indirizzo di registrazione')
          : null,
      scopes: [
        if (scopes is List)
          for (final s in scopes)
            if (s is String) s,
      ],
    );
  }

  /// Registers BrainiacPlus as a public client (RFC 7591) for
  /// [redirectUri].
  Future<({String id, String? secret})> register(
    McpOAuthPlan plan,
    String redirectUri,
  ) async {
    final endpoint = plan.registrationEndpoint;
    if (endpoint == null) {
      throw const McpOAuthFailure(
        'Il server non permette di registrare l\'app: serve una chiave nelle '
        'intestazioni.',
      );
    }
    final r = await http.postJson(endpoint, {
      'client_name': 'BrainiacPlus',
      'redirect_uris': [redirectUri],
      'grant_types': ['authorization_code', 'refresh_token'],
      'response_types': ['code'],
      'token_endpoint_auth_method': 'none',
    });
    final body = _json(r, 'Registrazione');
    final id = body['client_id'];
    if (id is! String || id.isEmpty) {
      throw const McpOAuthFailure('Registrazione senza client_id.');
    }
    final secret = body['client_secret'];
    return (id: id, secret: secret is String ? secret : null);
  }

  /// A PKCE verifier (43–128 characters) and its S256 challenge.
  static ({String verifier, String challenge}) pkce([Random? random]) {
    final r = random ?? Random.secure();
    final verifier = base64UrlEncode(
      List<int>.generate(48, (_) => r.nextInt(256)),
    ).replaceAll('=', '');
    final challenge = base64UrlEncode(
      crypto.sha256.convert(ascii.encode(verifier)).bytes,
    ).replaceAll('=', '');
    return (verifier: verifier, challenge: challenge);
  }

  /// The page the browser opens.
  static Uri authorizeUrl(
    McpOAuthPlan plan, {
    required String clientId,
    required String redirectUri,
    required String challenge,
    required String state,
    Map<String, String> extra = const {},
  }) => plan.authorizationEndpoint.replace(
    queryParameters: {
      ...plan.authorizationEndpoint.queryParameters,
      'response_type': 'code',
      'client_id': clientId,
      'redirect_uri': redirectUri,
      'code_challenge': challenge,
      'code_challenge_method': 'S256',
      'state': state,
      'resource': plan.resource,
      if (plan.scopes.isNotEmpty) 'scope': plan.scopes.join(' '),
      ...extra,
    },
  );

  McpOAuthGrant _grant(
    Map<String, dynamic> body, {
    required String clientId,
    String? clientSecret,
    required Uri tokenEndpoint,
    String? resource,
    McpOAuthGrant? previous,
  }) {
    final token = body['access_token'];
    if (token is! String || token.isEmpty) {
      throw const McpOAuthFailure('Il server non ha dato un token.');
    }
    final expires = body['expires_in'];
    final refresh = body['refresh_token'];
    final grant = McpOAuthGrant(
      clientId: clientId,
      clientSecret: clientSecret,
      tokenEndpoint: tokenEndpoint.toString(),
      accessToken: token,
      refreshToken: refresh is String ? refresh : previous?.refreshToken,
      expiresAt: expires is num
          ? _now().add(Duration(seconds: expires.toInt()))
          : null,
      resource: resource,
    );
    return grant;
  }

  /// Trades the code of the redirect for the tokens.
  Future<McpOAuthGrant> exchange(
    McpOAuthPlan plan, {
    required String clientId,
    String? clientSecret,
    required String code,
    required String verifier,
    required String redirectUri,
  }) async {
    final r = await http.postForm(plan.tokenEndpoint, {
      'grant_type': 'authorization_code',
      'code': code,
      'redirect_uri': redirectUri,
      'client_id': clientId,
      'code_verifier': verifier,
      'resource': plan.resource,
      'client_secret': ?clientSecret,
    });
    return _grant(
      _json(r, 'Token'),
      clientId: clientId,
      clientSecret: clientSecret,
      tokenEndpoint: plan.tokenEndpoint,
      resource: plan.resource,
    );
  }

  /// A new access token from [grant]'s refresh token; null when there is
  /// none or the server says no (then the person logs in again).
  Future<McpOAuthGrant?> refresh(McpOAuthGrant grant) async {
    final token = grant.refreshToken;
    if (token == null) return null;
    try {
      final r = await http.postForm(Uri.parse(grant.tokenEndpoint), {
        'grant_type': 'refresh_token',
        'refresh_token': token,
        'client_id': grant.clientId,
        'resource': ?grant.resource,
        'client_secret': ?grant.clientSecret,
      });
      if (r.status != 200) return null;
      return _grant(
        _json(r, 'Rinnovo'),
        clientId: grant.clientId,
        clientSecret: grant.clientSecret,
        tokenEndpoint: Uri.parse(grant.tokenEndpoint),
        resource: grant.resource,
        previous: grant,
      );
    } catch (_) {
      return null;
    }
  }

  /// The whole login for [server]: a loopback listener on a free port,
  /// the browser opened by [openBrowser] on the server's page, the code
  /// back within [wait], the tokens. The listener answers one request only
  /// and closes.
  ///
  /// A service that registers no app (Google) comes with its [plan], the
  /// person's own [client] and what its page wants besides ([extra]): then
  /// nothing is asked of the server.
  Future<McpOAuthGrant> login(
    Uri server, {
    required Future<bool> Function(Uri) openBrowser,
    Duration wait = const Duration(minutes: 5),
    McpOAuthPlan? plan,
    ({String id, String? secret})? client,
    Map<String, String> extra = const {},
  }) async {
    plan ??= await discover(server);
    final listener = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final redirect = 'http://127.0.0.1:${listener.port}/callback';
      client ??= await register(plan, redirect);
      final keys = pkce();
      final state = base64UrlEncode(
        List<int>.generate(24, (_) => Random.secure().nextInt(256)),
      ).replaceAll('=', '');
      // In ascolto prima di aprire il browser: il ritorno può arrivare
      // prima che il browser dica di essersi aperto.
      final code = _awaitCode(listener, state).timeout(
        wait,
        onTimeout: () =>
            throw const McpOAuthFailure('Accesso non completato in tempo.'),
      );
      // Un errore del ritorno mentre il browser si apre non resta orfano.
      code.ignore();
      final opened = await openBrowser(
        authorizeUrl(
          plan,
          clientId: client.id,
          redirectUri: redirect,
          challenge: keys.challenge,
          state: state,
          extra: extra,
        ),
      );
      if (!opened) {
        throw const McpOAuthFailure('Il browser non si è aperto.');
      }
      return await exchange(
        plan,
        clientId: client.id,
        clientSecret: client.secret,
        code: await code,
        verifier: keys.verifier,
        redirectUri: redirect,
      );
    } finally {
      await listener.close(force: true);
    }
  }

  static Future<String> _awaitCode(HttpServer listener, String state) async {
    await for (final request in listener) {
      if (request.uri.path != '/callback') {
        request.response.statusCode = 404;
        await request.response.close();
        continue;
      }
      final q = request.uri.queryParameters;
      final ok = q['state'] == state && (q['code']?.isNotEmpty ?? false);
      request.response
        ..statusCode = 200
        ..headers.contentType = ContentType.html
        ..write(
          '<!doctype html><meta charset="utf-8"><title>BrainiacPlus</title>'
          '<body style="font-family:sans-serif;background:#0b0f1e;color:#fff;'
          'display:grid;place-items:center;height:100vh;margin:0">'
          '<p>${ok ? 'Accesso fatto: puoi tornare a BrainiacPlus.' : 'Accesso non riuscito: riprova da BrainiacPlus.'}</p>',
        );
      await request.response.close();
      if (q['error'] case final e?) {
        throw McpOAuthFailure('Accesso rifiutato dal server: $e');
      }
      if (!ok) throw const McpOAuthFailure('Risposta di accesso non valida.');
      return q['code']!;
    }
    throw const McpOAuthFailure('Accesso interrotto.');
  }
}

/// The bearer of [url] for the transport: the stored token, refreshed when
/// it is about to expire. Null without a login.
Future<String?> mcpBearerFor(
  String url, {
  required McpOAuthStore store,
  required McpOAuth oauth,
  DateTime Function()? now,
}) async {
  final grant = store.read(url);
  if (grant == null) return null;
  if (!grant.expiredAt((now ?? DateTime.now)())) return grant.accessToken;
  final renewed = await oauth.refresh(grant);
  if (renewed == null) return grant.accessToken;
  store.put(url, renewed);
  return renewed.accessToken;
}
