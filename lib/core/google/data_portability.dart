import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:http/http.dart' as http;

import 'google_workspace.dart';

/// Reads the person's own Google Play subscriptions with Google's Data
/// Portability API, the only one that gives them to their owner: Google
/// prepares an export (minutes, sometimes hours), the app downloads it and
/// gives the permission back.
///
/// The OAuth client is the person's own, the one of the «Google» card
/// (`~/.brainiac/google/client_secret.json`). The scope is a separate
/// sign-in because Google refuses it together with others. The permission
/// and the job wait in `~/.brainiac/google/portability.json`, so an export
/// that takes hours survives the app being closed; both are gone when it is
/// read.
///
/// References (read 2026-12-24):
/// https://developers.google.com/data-portability/user-guide/configure-oauth
/// https://dataportability.googleapis.com/$discovery/rest?version=v1

const kPlaySubscriptionsScope =
    'https://www.googleapis.com/auth/dataportability.play.subscriptions';

/// Where the API is turned on, in the person's Google Cloud project. Google
/// asks for a billing account on that project.
final kDataPortabilityEnableUrl = Uri.https(
  'console.cloud.google.com',
  '/apis/library/dataportability.googleapis.com',
);

enum PortabilityProblem {
  /// No OAuth client saved yet.
  noClient,

  /// The person said no, or closed the page.
  refused,

  /// The API is not on in the project.
  apiOff,

  /// The permission is over: sign in again.
  expired,

  /// Google could not prepare the export.
  failed,

  /// No answer from Google.
  network,
}

class PortabilityException implements Exception {
  const PortabilityException(this.problem, [this.detail]);
  final PortabilityProblem problem;

  /// Google's own words, when it has any.
  final String? detail;

  @override
  String toString() => 'PortabilityException(${problem.name})';
}

class DataPortability {
  DataPortability({
    required this.home,
    required this.openUrl,
    http.Client? client,
    this.now = DateTime.now,
    this.signInLimit = const Duration(minutes: 5),
  }) : _http = client ?? http.Client();

  final String home;
  final Future<bool> Function(Uri url) openUrl;
  final DateTime Function() now;
  final Duration signInLimit;
  final http.Client _http;

  GoogleStore get _store => GoogleStore(home);

  void close() => _http.close();

  bool get hasClient => _store.hasClient;

  /// Whether an export is being prepared.
  bool get waiting => _store.readPortability()?['job'] is String;

  /// Signs in and asks for the export. [page] is what the browser shows
  /// when it comes back.
  Future<void> start({required String page}) async {
    final client = _store.readClient();
    if (client == null) {
      throw const PortabilityException(PortabilityProblem.noClient);
    }
    final token = await _signIn(client, page);
    // One-time access: one export for each permission.
    final job = await _api(
      token['access'] as String,
      'POST',
      'portabilityArchive:initiate',
      {
        'resources': ['play.subscriptions'],
      },
    );
    final id = job['archiveJobId'];
    if (id is! String || !RegExp(r'^[\w-]{1,200}$').hasMatch(id)) {
      throw const PortabilityException(PortabilityProblem.failed);
    }
    await _store.writePortability({...token, 'job': id});
  }

  /// The files of the export when it is ready; null while Google prepares
  /// it. Afterwards the permission is given back.
  Future<List<Uint8List>?> check() async {
    final saved = _store.readPortability();
    final job = saved?['job'];
    if (saved == null || job is! String) {
      throw const PortabilityException(PortabilityProblem.expired);
    }
    final access = await _access(saved);
    final state = await _api(
      access,
      'GET',
      'archiveJobs/$job/portabilityArchiveState',
    );
    switch (state['state']) {
      case 'COMPLETE':
        final files = <Uint8List>[];
        for (final url in (state['urls'] as List?) ?? const []) {
          files.add(await _download(Uri.parse('$url')));
        }
        await _giveBack(access);
        return files;
      case 'FAILED' || 'CANCELLED':
        await _giveBack(access);
        throw const PortabilityException(PortabilityProblem.failed);
      default:
        return null;
    }
  }

  /// Stops waiting and gives the permission back.
  Future<void> cancel() async {
    final saved = _store.readPortability();
    if (saved == null) return;
    try {
      await _giveBack(await _access(saved));
    } on PortabilityException {
      _store.removePortability();
    }
  }

  Future<void> _giveBack(String access) async {
    _store.removePortability();
    try {
      await _api(access, 'POST', 'authorization:reset', {});
    } on PortabilityException {
      // The permission ends by itself: nothing for the person to do.
    }
  }

  Future<Map<String, Object?>> _signIn(
    GoogleOAuthClient client,
    String page,
  ) async {
    final random = Random.secure();
    String secret() => base64Url
        .encode(List.generate(48, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    final state = secret();
    final verifier = secret();
    // A «desktop» client may come back on any port of this computer.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    try {
      final back = 'http://127.0.0.1:${server.port}/';
      final code = _wait(server, state, page);
      // Seen by the await below; until then an error has nobody to catch it.
      code.ignore();
      final opened = await openUrl(
        Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
          'client_id': client.clientId,
          'redirect_uri': back,
          'response_type': 'code',
          'scope': kPlaySubscriptionsScope,
          'state': state,
          'code_challenge': base64Url
              .encode(sha256.convert(ascii.encode(verifier)).bytes)
              .replaceAll('=', ''),
          'code_challenge_method': 'S256',
          'access_type': 'offline',
          'prompt': 'consent',
          // Google refuses this scope next to any other.
          'include_granted_scopes': 'false',
          'login_hint': ?_store.readAccount(),
        }),
      );
      if (!opened) throw const PortabilityException(PortabilityProblem.refused);
      return await _token({
        'client_id': client.clientId,
        'client_secret': client.clientSecret,
        'code': await code,
        'code_verifier': verifier,
        'redirect_uri': back,
        'grant_type': 'authorization_code',
      });
    } finally {
      await server.close(force: true);
    }
  }

  /// The code Google sends back to this computer. Only the request with our
  /// [state] counts: any page can call a local port.
  Future<String> _wait(HttpServer server, String state, String page) async {
    try {
      await for (final request in server.timeout(signInLimit)) {
        final query = request.uri.queryParameters;
        final ours = request.uri.path == '/' && query['state'] == state;
        request.response
          ..statusCode = ours ? 200 : 404
          ..headers.contentType = ContentType.html;
        if (ours) {
          request.response.write(
            '<!doctype html><meta charset="utf-8"><title>BrainiacPlus</title>'
            '<body style="font:18px system-ui;background:#0b0817;color:#fff;'
            'display:grid;place-items:center;height:90vh">'
            '<p>${const HtmlEscape().convert(page)}</p>',
          );
        }
        await request.response.close();
        if (!ours) continue;
        final code = query['code'];
        if (code == null) break;
        return code;
      }
    } on TimeoutException {
      // Below.
    }
    throw const PortabilityException(PortabilityProblem.refused);
  }

  Future<String> _access(Map<String, Object?> saved) async {
    final until = DateTime.tryParse('${saved['until']}');
    final access = saved['access'];
    if (access is String && until != null && now().isBefore(until)) {
      return access;
    }
    final client = _store.readClient();
    final refresh = saved['refresh'];
    if (client == null || refresh is! String) {
      _store.removePortability();
      throw const PortabilityException(PortabilityProblem.expired);
    }
    final fresh = await _token({
      'client_id': client.clientId,
      'client_secret': client.clientSecret,
      'refresh_token': refresh,
      'grant_type': 'refresh_token',
    });
    await _store.writePortability({
      ...saved,
      ...fresh,
      // Google sends the refresh token only the first time.
      'refresh': fresh['refresh'] ?? refresh,
    });
    return fresh['access']! as String;
  }

  Future<Map<String, Object?>> _token(Map<String, String> body) async {
    final answer = await _send(
      () =>
          _http.post(Uri.https('oauth2.googleapis.com', '/token'), body: body),
    );
    final json = _json(answer.body);
    final access = json['access_token'];
    if (answer.statusCode != 200 || access is! String) {
      if (json['error'] == 'invalid_grant') _store.removePortability();
      throw PortabilityException(
        json['error'] == 'invalid_grant'
            ? PortabilityProblem.expired
            : PortabilityProblem.refused,
        json['error_description'] as String?,
      );
    }
    final seconds = json['expires_in'];
    return {
      'access': access,
      'refresh': ?json['refresh_token'],
      'until': now()
          .add(Duration(seconds: (seconds is int ? seconds : 3600) - 60))
          .toUtc()
          .toIso8601String(),
    };
  }

  Future<Map<String, Object?>> _api(
    String access,
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    final url = Uri.parse('https://dataportability.googleapis.com/v1/$path');
    final headers = {
      'authorization': 'Bearer $access',
      'content-type': 'application/json',
    };
    final answer = await _send(
      () => method == 'GET'
          ? _http.get(url, headers: headers)
          : _http.post(url, headers: headers, body: jsonEncode(body)),
    );
    final json = _json(answer.body);
    if (answer.statusCode == 200) return json;
    final error = json['error'];
    final message = error is Map ? error['message'] as String? : null;
    throw PortabilityException(switch (answer.statusCode) {
      401 => PortabilityProblem.expired,
      403
          when answer.body.contains('SERVICE_DISABLED') ||
              answer.body.contains('BILLING_DISABLED') ||
              (message?.contains('has not been used') ?? false) =>
        PortabilityProblem.apiOff,
      >= 500 || 429 => PortabilityProblem.network,
      _ => PortabilityProblem.failed,
    }, message);
  }

  /// A signed address of Google's storage; the permission is not sent there.
  Future<Uint8List> _download(Uri url) async {
    if (url.scheme != 'https' ||
        !(url.host == 'storage.googleapis.com' ||
            url.host.endsWith('.storage.googleapis.com') ||
            url.host.endsWith('.googleusercontent.com'))) {
      throw const PortabilityException(PortabilityProblem.failed);
    }
    final answer = await _send(() => _http.get(url));
    if (answer.statusCode != 200) {
      throw const PortabilityException(PortabilityProblem.network);
    }
    return answer.bodyBytes;
  }

  Future<http.Response> _send(Future<http.Response> Function() call) async {
    try {
      return await call().timeout(const Duration(seconds: 60));
    } on TimeoutException {
      throw const PortabilityException(PortabilityProblem.network);
    } on http.ClientException {
      throw const PortabilityException(PortabilityProblem.network);
    } on IOException {
      throw const PortabilityException(PortabilityProblem.network);
    }
  }

  static Map<String, Object?> _json(String text) {
    try {
      final json = jsonDecode(text);
      return json is Map<String, Object?> ? json : const {};
    } on FormatException {
      return const {};
    }
  }
}
