import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'google_workspace.dart';

/// Se l'accesso a Google vale ancora, chiesto a Google e non dedotto dai
/// file: con la schermata di consenso in «Test» il permesso scade dopo 7
/// giorni e il file dei token resta lì uguale.
enum GoogleAccess {
  ok,

  /// Scaduto o tolto dalla persona: si rifà l'accesso.
  expired,

  /// Il client OAuth non esiste più, o il suo segreto è cambiato.
  clientRejected,

  /// Google non ha risposto: non si sa.
  offline,
}

/// Un servizio della suite provato con una lettura minima.
enum GoogleServiceHealth {
  ok,

  /// L'API non è abilitata nel progetto Google Cloud.
  apiOff,

  /// All'ultimo accesso questo permesso non c'era.
  noPermission,

  /// Google ha risposto altro (troppe richieste, un guasto): non si sa.
  unknown,
}

class GoogleHealth {
  const GoogleHealth(
    this.access, {
    this.services = const {},
    this.endsAt,
    required this.checkedAt,
  });

  final GoogleAccess access;
  final Map<GoogleService, GoogleServiceHealth> services;

  /// Quando scade il permesso, se Google lo dice.
  final DateTime? endsAt;
  final DateTime checkedAt;

  Iterable<GoogleService> _where(GoogleServiceHealth h) =>
      services.entries.where((e) => e.value == h).map((e) => e.key);

  List<GoogleService> get apiOff => _where(GoogleServiceHealth.apiOff).toList();
  List<GoogleService> get noPermission =>
      _where(GoogleServiceHealth.noPermission).toList();

  /// Qualcosa che la persona deve sistemare.
  bool get needsAttention =>
      access == GoogleAccess.expired ||
      access == GoogleAccess.clientRejected ||
      apiOff.isNotEmpty ||
      noPermission.isNotEmpty;
}

/// La lettura più piccola che dice se l'API di [s] è accesa. Docs, Sheets,
/// Slides e Forms non hanno un elenco: si chiede un documento che non c'è, e
/// il 404 vuol dire che l'API risponde. Il corpo delle risposte riuscite non
/// si legge né si tiene.
Uri googleProbeUrl(GoogleService s) => Uri.parse(switch (s) {
  GoogleService.gmail =>
    'https://gmail.googleapis.com/gmail/v1/users/me/profile',
  GoogleService.calendar =>
    'https://www.googleapis.com/calendar/v3/users/me/calendarList?maxResults=1',
  GoogleService.drive =>
    'https://www.googleapis.com/drive/v3/files?pageSize=1&fields=files(id)',
  GoogleService.docs => 'https://docs.googleapis.com/v1/documents/$_nothing',
  GoogleService.sheets =>
    'https://sheets.googleapis.com/v4/spreadsheets/$_nothing',
  GoogleService.slides =>
    'https://slides.googleapis.com/v1/presentations/$_nothing',
  GoogleService.forms => 'https://forms.googleapis.com/v1/forms/$_nothing',
  GoogleService.tasks =>
    'https://tasks.googleapis.com/tasks/v1/users/@me/lists?maxResults=1',
  GoogleService.contacts =>
    'https://people.googleapis.com/v1/people/me/connections'
        '?pageSize=1&personFields=metadata',
  GoogleService.chat => 'https://chat.googleapis.com/v1/spaces?pageSize=1',
  GoogleService.appscript =>
    'https://script.googleapis.com/v1/processes?pageSize=1',
});

const _nothing = 'brainiacplus-check';

/// Prova l'accesso e i servizi. Manda a Google solo il token che la persona
/// ha già dato, solo agli indirizzi qui sopra; non scrive niente.
class GoogleHealthCheck {
  GoogleHealthCheck({
    required this.home,
    http.Client? client,
    this.now = DateTime.now,
    this.limit = const Duration(seconds: 15),
  }) : _http = client ?? http.Client();

  final String home;
  final DateTime Function() now;
  final Duration limit;
  final http.Client _http;

  void close() => _http.close();

  Future<GoogleHealth> run(Set<GoogleService> services) async {
    final entry = await refreshGoogleAccess(_http, home, limit: limit);
    final token = entry.token;
    if (token == null) return GoogleHealth(entry.access, checkedAt: now());
    final left = entry.lasts;
    final found = await Future.wait([
      for (final s in services)
        _probe(s, token).then((health) => MapEntry(s, health)),
    ]);
    return GoogleHealth(
      GoogleAccess.ok,
      services: Map.fromEntries(found),
      endsAt: left == null ? null : now().add(left),
      checkedAt: now(),
    );
  }

  Future<GoogleServiceHealth> _probe(GoogleService s, String token) async {
    final answer = await sendToGoogle(
      () => _http.get(
        googleProbeUrl(s),
        headers: {'authorization': 'Bearer $token'},
      ),
      limit,
    );
    return answer == null
        ? GoogleServiceHealth.unknown
        : googleAnswerHealth(answer);
  }
}

/// Chiede a Google un token d'accesso con quello che la persona ha già dato
/// accedendo. [token] c'è solo con [GoogleAccess.ok]; [lasts] è quanto dura
/// ancora il permesso, se Google lo dice.
Future<({GoogleAccess access, String? token, Duration? lasts})>
refreshGoogleAccess(
  http.Client client,
  String home, {
  Duration limit = const Duration(seconds: 15),
}) async {
  final store = GoogleStore(home);
  final refresh = store.readRefreshToken();
  final app = store.readClient();
  if (refresh == null || app == null) {
    return (access: GoogleAccess.expired, token: null, lasts: null);
  }
  final answer = await sendToGoogle(
    () => client.post(
      Uri.https('oauth2.googleapis.com', '/token'),
      body: {
        'grant_type': 'refresh_token',
        'refresh_token': refresh,
        'client_id': app.clientId,
        'client_secret': app.clientSecret,
      },
    ),
    limit,
  );
  if (answer == null) {
    return (access: GoogleAccess.offline, token: null, lasts: null);
  }
  final json = _json(answer.body);
  final token = json['access_token'];
  if (answer.statusCode != 200 || token is! String) {
    final access = switch (json['error']) {
      'invalid_grant' => GoogleAccess.expired,
      'invalid_client' ||
      'deleted_client' ||
      'unauthorized_client' => GoogleAccess.clientRejected,
      _ => GoogleAccess.offline,
    };
    return (access: access, token: null, lasts: null);
  }
  final left = json['refresh_token_expires_in'];
  return (
    access: GoogleAccess.ok,
    token: token,
    lasts: left is int ? Duration(seconds: left) : null,
  );
}

/// Cosa dice del servizio una risposta di una delle sue API.
GoogleServiceHealth googleAnswerHealth(http.Response answer) {
  final body = answer.body;
  return switch (answer.statusCode) {
    < 300 || 400 || 404 => GoogleServiceHealth.ok,
    403
        when body.contains('SERVICE_DISABLED') ||
            body.contains('accessNotConfigured') ||
            body.contains('has not been used in project') =>
      GoogleServiceHealth.apiOff,
    403
        when body.contains('ACCESS_TOKEN_SCOPE_INSUFFICIENT') ||
            body.contains('insufficientPermissions') ||
            body.contains('insufficient authentication scopes') =>
      GoogleServiceHealth.noPermission,
    _ => GoogleServiceHealth.unknown,
  };
}

/// La risposta, o null se Google non risponde entro [limit].
Future<http.Response?> sendToGoogle(
  Future<http.Response> Function() call,
  Duration limit,
) async {
  try {
    return await call().timeout(limit);
  } on TimeoutException {
    return null;
  } on http.ClientException {
    return null;
  } on IOException {
    return null;
  }
}

Map<String, Object?> _json(String text) {
  try {
    final json = jsonDecode(text);
    return json is Map<String, Object?> ? json : const {};
  } on FormatException {
    return const {};
  }
}
