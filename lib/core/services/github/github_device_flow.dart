/// GitHub's OAuth device flow for the BrainiacPlus GitHub App: a code on
/// the screen, the person approves it on github.com, the app gets a user
/// token. Only the Client ID travels: never a client secret. Pure Dart.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// What `POST /login/device/code` returned: the code to show and how to
/// poll for the token.
class GithubDeviceCode {
  const GithubDeviceCode({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUri,
    required this.expiresIn,
    required this.interval,
  });

  /// Secret to the app: it polls with it. Never shown.
  final String deviceCode;

  /// What the person types on github.com (`ABCD-1234`).
  final String userCode;

  /// Where they type it (`https://github.com/login/device`).
  final String verificationUri;

  final Duration expiresIn;
  final Duration interval;
}

/// How a device-flow login ended.
sealed class DeviceFlowOutcome {
  const DeviceFlowOutcome();
}

/// The person approved: the user token, and when it expires (null when
/// the app has token expiration turned off).
class DeviceFlowGranted extends DeviceFlowOutcome {
  const DeviceFlowGranted(this.token, {this.expiresAt});
  final String token;
  final DateTime? expiresAt;
}

/// The person pressed «Cancel» on github.com.
class DeviceFlowDenied extends DeviceFlowOutcome {
  const DeviceFlowDenied();
}

/// The code expired before anyone approved it.
class DeviceFlowExpired extends DeviceFlowOutcome {
  const DeviceFlowExpired();
}

/// The app stopped waiting (the dialog was closed).
class DeviceFlowCancelled extends DeviceFlowOutcome {
  const DeviceFlowCancelled();
}

/// Anything else: a network error, a misconfigured app (device flow not
/// enabled), an answer GitHub never documented. [message] is for the
/// person, in Italian; it never holds a token.
class DeviceFlowFailed extends DeviceFlowOutcome {
  const DeviceFlowFailed(this.message);
  final String message;
}

/// Thrown by [GithubDeviceFlow.start] when GitHub gives no code.
class DeviceFlowStartFailed implements Exception {
  const DeviceFlowStartFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

const _deviceGrant = 'urn:ietf:params:oauth:grant-type:device_code';

/// GitHub's error codes in Italian, for the ones the person can act on.
String _explain(String? error) => switch (error) {
  'device_flow_disabled' =>
    'Nell\'app GitHub «BrainiacPlus» il Device Flow è spento: '
        'accendilo nelle impostazioni dell\'app.',
  'incorrect_client_credentials' =>
    'GitHub non riconosce il Client ID dell\'app.',
  'unsupported_grant_type' ||
  'incorrect_device_code' => 'GitHub ha rifiutato la richiesta ($error).',
  _ => 'GitHub ha risposto con un errore${error == null ? '' : ' ($error)'}.',
};

/// The device flow against [baseUrl] (github.com; tests hand a fake
/// client). [sleep] and [now] are seams for tests.
class GithubDeviceFlow {
  GithubDeviceFlow({
    required this.clientId,
    http.Client? client,
    Future<void> Function(Duration)? sleep,
    DateTime Function()? now,
    this.baseUrl = 'https://github.com',
    this.apiUrl = 'https://api.github.com',
  }) : _client = client ?? http.Client(),
       _sleep = sleep ?? Future<void>.delayed,
       _now = now ?? DateTime.now;

  final String clientId;
  final String baseUrl;
  final String apiUrl;
  final http.Client _client;
  final Future<void> Function(Duration) _sleep;
  final DateTime Function() _now;

  static const _timeout = Duration(seconds: 20);

  Future<Map<String, Object?>> _post(String path, Map<String, String> body) =>
      _client
          .post(
            Uri.parse('$baseUrl$path'),
            headers: const {'Accept': 'application/json'},
            body: body,
          )
          .timeout(_timeout)
          .then((r) {
            final json = jsonDecode(r.body);
            if (json is! Map<String, Object?>) {
              throw const FormatException('not an object');
            }
            return json;
          });

  /// Asks GitHub for a code. Throws [DeviceFlowStartFailed].
  Future<GithubDeviceCode> start() async {
    final Map<String, Object?> json;
    try {
      json = await _post('/login/device/code', {'client_id': clientId});
    } on FormatException {
      throw const DeviceFlowStartFailed(
        'GitHub ha risposto in un formato inatteso.',
      );
    } catch (_) {
      throw const DeviceFlowStartFailed(
        'GitHub non risponde: controlla la connessione.',
      );
    }
    final device = json['device_code'];
    final user = json['user_code'];
    final uri = json['verification_uri'];
    if (device is! String || user is! String || uri is! String) {
      throw DeviceFlowStartFailed(_explain(json['error'] as String?));
    }
    // Only github.com: a code page anywhere else is not GitHub's.
    final parsed = Uri.tryParse(uri);
    if (parsed == null ||
        parsed.scheme != 'https' ||
        parsed.host != Uri.parse(baseUrl).host) {
      throw const DeviceFlowStartFailed(
        'GitHub ha indicato una pagina che non è sua.',
      );
    }
    final expires = json['expires_in'];
    final interval = json['interval'];
    return GithubDeviceCode(
      deviceCode: device,
      userCode: user,
      verificationUri: uri,
      expiresIn: Duration(seconds: expires is int ? expires : 900),
      interval: Duration(
        seconds: interval is int && interval > 0 ? interval : 5,
      ),
    );
  }

  /// Polls until the person approves, denies, the code expires, or
  /// [cancelled] says stop. `slow_down` adds 5 s to the interval, as
  /// GitHub asks; a network hiccup is retried until the code expires.
  Future<DeviceFlowOutcome> waitForToken(
    GithubDeviceCode code, {
    bool Function()? cancelled,
  }) async {
    final deadline = _now().add(code.expiresIn);
    var interval = code.interval;
    while (true) {
      await _sleep(interval);
      if (cancelled?.call() ?? false) return const DeviceFlowCancelled();
      if (!_now().isBefore(deadline)) return const DeviceFlowExpired();
      final Map<String, Object?> json;
      try {
        json = await _post('/login/oauth/access_token', {
          'client_id': clientId,
          'device_code': code.deviceCode,
          'grant_type': _deviceGrant,
        });
      } catch (_) {
        continue;
      }
      if (cancelled?.call() ?? false) return const DeviceFlowCancelled();
      final token = json['access_token'];
      if (token is String && token.isNotEmpty) {
        final expires = json['expires_in'];
        return DeviceFlowGranted(
          token,
          expiresAt: expires is int
              ? _now().add(Duration(seconds: expires))
              : null,
        );
      }
      switch (json['error']) {
        case 'authorization_pending':
          continue;
        case 'slow_down':
          final next = json['interval'];
          interval = next is int && next > 0
              ? Duration(seconds: next)
              : interval + const Duration(seconds: 5);
          continue;
        case 'expired_token':
          return const DeviceFlowExpired();
        case 'access_denied':
          return const DeviceFlowDenied();
        default:
          return DeviceFlowFailed(_explain(json['error'] as String?));
      }
    }
  }

  /// The login [token] acts as (`GET /user`), or null when GitHub does not
  /// say.
  Future<String?> loginOf(String token) async {
    try {
      final r = await _client
          .get(
            Uri.parse('$apiUrl/user'),
            headers: {
              'Accept': 'application/vnd.github+json',
              'Authorization': 'Bearer $token',
            },
          )
          .timeout(_timeout);
      if (r.statusCode != 200) return null;
      final json = jsonDecode(r.body);
      final login = json is Map ? json['login'] : null;
      return login is String && login.isNotEmpty ? login : null;
    } catch (_) {
      return null;
    }
  }

  void close() => _client.close();
}
