import 'dart:convert';
import 'dart:io';

import '../../features/ai_assistant/mcp/mcp_server_config.dart';
import '../external_tools/external_tools.dart' show launchedPackage;
import '../gateway/gateway_token_file.dart';

/// La suite Google nell'app: Gmail, Calendar, Drive, Docs, Sheets, Slides,
/// Forms, Tasks, Contatti (e, a scelta, Chat e Apps Script), per la persona
/// dalla card «Google» di Connessioni e per l'agente come strumenti MCP.
///
/// Non c'è un client Google scritto qui: gli strumenti sono quelli di
/// `workspace-mcp` (taylorwilsdon/google_workspace_mcp, MIT, nessuna
/// telemetria), lanciato con `uvx` a versione fissata, sul suo trasporto
/// stdio, in modalità a utente singolo. Il client OAuth è della persona
/// (un «ID client OAuth» di tipo *Applicazione desktop* del suo progetto
/// Google Cloud): l'app non ne porta nessuno e non ha un suo server.
///
/// Dove stanno le cose, tutte in `~/.brainiac/google` (cartella segreta come
/// `whatsapp`: tmpfs dentro `run`, rifiutata agli strumenti dei file):
/// - `client_secret.json`: il file del client, nella forma che Google fa
///   scaricare (`installed`), che il server legge da
///   `GOOGLE_CLIENT_SECRET_PATH`: il segreto non va nelle impostazioni né
///   negli argomenti;
/// - `account`: l'indirizzo dell'account (`USER_GOOGLE_EMAIL`);
/// - `portability.json`: solo mentre Google prepara l'elenco degli
///   abbonamenti, il permesso e il lavoro (`data_portability.dart`);
/// - `credentials/`: i token che il server scrive dopo l'accesso
///   (`WORKSPACE_MCP_CREDENTIALS_DIR`, invece di `~/.google_workspace_mcp`).
///
/// L'accesso passa dal server: `start_google_auth` apre il browser, Google
/// rimanda a `http://127.0.0.1:9467/oauth2callback`, dove ascolta il
/// piccolo server del callback di workspace-mcp. Porta e host sono fissati
/// perché i valori di serie sono `0.0.0.0:8000`: aperto alla rete e sulla
/// porta di DwarfStar (DS4).

/// La versione di `workspace-mcp` provata (PyPI, 2026-12-13).
const kWorkspaceMcpVersion = '2.10.2';

/// Il nome del server MCP che la card crea: i suoi strumenti sono
/// `mcp__google__<nome>`.
const kGoogleMcpServerName = 'google';

/// La porta del callback OAuth: sul loopback, lontana da 8000 (DS4), 8080,
/// 8081, 9465 (telefoni) e 9466 (gateway).
const kGoogleOAuthPort = 9467;

/// Dove Google rimanda dopo l'accesso. Un client «Applicazione desktop»
/// accetta qualunque porta del loopback senza registrarla.
const kGoogleRedirectUri = 'http://127.0.0.1:$kGoogleOAuthPort/oauth2callback';

/// Un servizio della suite, come lo chiama `workspace-mcp --tools`, con la
/// sua API da abilitare nel progetto Google Cloud.
enum GoogleService {
  gmail('gmail', 'Gmail', 'gmail.googleapis.com'),
  calendar('calendar', 'Calendar', 'calendar-json.googleapis.com'),
  drive('drive', 'Drive', 'drive.googleapis.com'),
  docs('docs', 'Docs', 'docs.googleapis.com'),
  sheets('sheets', 'Sheets', 'sheets.googleapis.com'),
  slides('slides', 'Slides', 'slides.googleapis.com'),
  forms('forms', 'Forms', 'forms.googleapis.com'),
  tasks('tasks', 'Tasks', 'tasks.googleapis.com'),
  contacts('contacts', 'Contacts', 'people.googleapis.com'),

  /// Solo per gli account Google Workspace (non i Gmail gratuiti), e chiede
  /// in più un'app Chat configurata nella console.
  chat('chat', 'Chat', 'chat.googleapis.com'),

  /// Crea ed esegue script nell'account: potente, spento di serie.
  appscript('appscript', 'Apps Script', 'script.googleapis.com');

  const GoogleService(this.cli, this.label, this.api);

  /// Il nome per `--tools`.
  final String cli;

  /// Il nome del prodotto (non si traduce).
  final String label;

  /// L'API di Google Cloud che deve essere abilitata.
  final String api;

  /// I servizi accesi di serie: la suite di tutti i giorni. La ricerca
  /// (`search`) non c'è: Google chiude la Custom Search JSON API il
  /// 1° gennaio 2027.
  static const defaults = {
    gmail,
    calendar,
    drive,
    docs,
    sheets,
    slides,
    forms,
    tasks,
    contacts,
  };
}

/// Quanti strumenti carica il server (`--tool-tier`).
enum GoogleToolTier {
  core('core'),
  extended('extended'),
  complete('complete');

  const GoogleToolTier(this.cli);
  final String cli;
}

/// Che cosa la persona ha scelto nella card.
class GoogleWorkspaceChoice {
  const GoogleWorkspaceChoice({
    this.services = GoogleService.defaults,
    this.tier = GoogleToolTier.complete,
    this.readOnly = false,
  });

  final Set<GoogleService> services;
  final GoogleToolTier tier;

  /// `--read-only`: chiede a Google solo i permessi di lettura e toglie gli
  /// strumenti che scrivono.
  final bool readOnly;

  GoogleWorkspaceChoice copyWith({
    Set<GoogleService>? services,
    GoogleToolTier? tier,
    bool? readOnly,
  }) => GoogleWorkspaceChoice(
    services: services ?? this.services,
    tier: tier ?? this.tier,
    readOnly: readOnly ?? this.readOnly,
  );

  /// La scelta che un server già salvato porta nei suoi argomenti: così la
  /// card riapre con quello che c'è. Ciò che non si legge resta di serie.
  static GoogleWorkspaceChoice fromServer(McpServerConfig server) {
    final args = server.args;
    var tier = GoogleToolTier.complete;
    final services = <GoogleService>{};
    for (var i = 0; i < args.length; i++) {
      if (args[i] == '--tool-tier' && i + 1 < args.length) {
        tier = GoogleToolTier.values.firstWhere(
          (t) => t.cli == args[i + 1],
          orElse: () => GoogleToolTier.complete,
        );
      }
      if (args[i] == '--tools') {
        for (var j = i + 1; j < args.length && !args[j].startsWith('--'); j++) {
          for (final s in GoogleService.values) {
            if (s.cli == args[j]) services.add(s);
          }
        }
      }
    }
    return GoogleWorkspaceChoice(
      services: services.isEmpty ? GoogleService.defaults : services,
      tier: tier,
      readOnly: args.contains('--read-only'),
    );
  }
}

/// Il link che apre nella console di Google Cloud la pagina per abilitare
/// in un colpo le API di [services] (nel progetto che la persona sceglie).
Uri googleEnableApisUrl(Iterable<GoogleService> services) =>
    Uri.https('console.cloud.google.com', '/flows/enableapi', {
      'apiid': [for (final s in services) s.api].join(','),
    });

/// Dove si crea l'ID client OAuth (Credenziali della console).
final kGoogleCredentialsUrl = Uri.https(
  'console.cloud.google.com',
  '/apis/credentials',
);

/// Dove si prepara la schermata di consenso e si aggiungono gli utenti di
/// prova (un'app in «Test» accetta solo loro).
final kGoogleConsentUrl = Uri.https(
  'console.cloud.google.com',
  '/auth/audience',
);

/// Il server MCP che la card salva per [home] e [choice]. Nessun segreto:
/// solo i percorsi dei file in `~/.brainiac/google`.
///
/// Fuori dalla fiducia di serie come ogni server (`trusted: false`): ogni
/// chiamata dell'agente chiede conferma finché la persona non decide
/// altrimenti nella pagina MCP. A richiesta (`onDemand`), perché con tutti i
/// servizi gli strumenti passano il centinaio: il modello li trova con
/// `mcp_search`.
McpServerConfig googleWorkspaceServer(
  String home,
  GoogleWorkspaceChoice choice, {
  McpServerConfig? previous,
}) {
  final store = GoogleStore(home);
  final services = [
    for (final s in GoogleService.values)
      if (choice.services.contains(s)) s.cli,
  ];
  return McpServerConfig(
    name: kGoogleMcpServerName,
    command: 'uvx',
    args: [
      'workspace-mcp==${_versionOf(previous) ?? kWorkspaceMcpVersion}',
      '--single-user',
      '--tool-tier',
      choice.tier.cli,
      if (services.isNotEmpty) ...['--tools', ...services],
      if (choice.readOnly) '--read-only',
    ],
    env: {
      'GOOGLE_CLIENT_SECRET_PATH': store.clientFile.path,
      'WORKSPACE_MCP_CREDENTIALS_DIR': store.credentialsDir.path,
      'WORKSPACE_MCP_HOST': '127.0.0.1',
      'WORKSPACE_MCP_BASE_URI': 'http://127.0.0.1',
      'WORKSPACE_MCP_PORT': '$kGoogleOAuthPort',
      'GOOGLE_OAUTH_REDIRECT_URI': kGoogleRedirectUri,
      'USER_GOOGLE_EMAIL': ?store.readAccount(),
    },
    enabled: previous?.enabled ?? true,
    trusted: previous?.trusted ?? false,
    allowedTools: previous?.allowedTools,
    timeoutSeconds: previous?.timeoutSeconds ?? 120,
    hint:
        "È l'account Google della persona. Se uno strumento chiede di "
        "accedere, dille di premere «Accedi con Google» in Connessioni → "
        'Google, poi riprova.',
    onDemand: previous?.onDemand ?? true,
  );
}

/// La versione che il server ha già: un'altra scelta dei servizi non riporta
/// indietro chi l'ha cambiata in «Strumenti esterni».
String? _versionOf(McpServerConfig? server) {
  if (server == null) return null;
  final found = launchedPackage(server.command, server.args);
  return found?.source.name == 'workspace-mcp' ? found?.version : null;
}

/// Il client OAuth letto da ciò che la persona incolla: il file JSON che
/// Google fa scaricare (`installed` o `web`) oppure ID e segreto a parte.
class GoogleOAuthClient {
  const GoogleOAuthClient(this.clientId, this.clientSecret);

  final String clientId;
  final String clientSecret;

  /// Da un file JSON di Google; null se non lo è.
  static GoogleOAuthClient? fromJson(String text) {
    try {
      final data = jsonDecode(text.trim());
      if (data is! Map) return null;
      final inner = data['installed'] ?? data['web'];
      if (inner is! Map) return null;
      final id = inner['client_id'], secret = inner['client_secret'];
      if (id is! String || secret is! String) return null;
      return GoogleOAuthClient(id.trim(), secret.trim());
    } on FormatException {
      return null;
    }
  }

  /// Perché il client non va, in italiano; null se va.
  String? get problem {
    if (!RegExp(
      r'^[0-9]+-[a-z0-9]+\.apps\.googleusercontent\.com$',
    ).hasMatch(clientId)) {
      return "L'ID client finisce in .apps.googleusercontent.com: "
          "copialo da Credenziali → ID client OAuth.";
    }
    if (clientSecret.isEmpty || clientSecret.contains(RegExp(r'\s'))) {
      return 'Manca il client secret, o contiene spazi.';
    }
    return null;
  }

  /// Il file come lo legge workspace-mcp, su una riga.
  String toFileJson() => jsonEncode({
    'installed': {
      'client_id': clientId,
      'client_secret': clientSecret,
      'auth_uri': 'https://accounts.google.com/o/oauth2/auth',
      'token_uri': 'https://oauth2.googleapis.com/token',
      'redirect_uris': ['http://127.0.0.1'],
    },
  });
}

/// I file di `~/.brainiac/google`: scritti solo dall'app (il client e
/// l'account) e dal server (i token), letti dallo scrubber per nasconderne
/// i valori al modello.
class GoogleStore {
  GoogleStore(String home) : dir = Directory('$home/.brainiac/google');

  final Directory dir;
  static const clientName = 'client_secret.json';
  static const accountName = 'account';

  File get clientFile => File('${dir.path}/$clientName');
  Directory get credentialsDir => Directory('${dir.path}/credentials');

  GoogleOAuthClient? readClient() {
    final line = readGatewayTokenFile(clientFile.path);
    return line == null ? null : GoogleOAuthClient.fromJson(line);
  }

  bool get hasClient => readClient() != null;

  Future<void> writeClient(GoogleOAuthClient client) {
    final problem = client.problem;
    if (problem != null) throw ArgumentError(problem);
    return writeGatewayTokenFile(
      clientName,
      '${client.toFileJson()}\n',
      root: dir,
    );
  }

  String? readAccount() {
    final a = readGatewayTokenFile('${dir.path}/$accountName')?.trim();
    return a == null || !isGoogleAccount(a) ? null : a;
  }

  Future<void> writeAccount(String email) {
    final e = email.trim();
    if (!isGoogleAccount(e)) {
      throw ArgumentError("Non è l'indirizzo di un account.");
    }
    return writeGatewayTokenFile(accountName, '$e\n', root: dir);
  }

  /// I file dei token che il server ha scritto: uno per account.
  List<File> _tokenFiles() {
    final d = credentialsDir;
    if (FileSystemEntity.typeSync(d.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return const [];
    }
    try {
      return [
        for (final e in d.listSync(followLinks: false))
          if (e is File && e.path.endsWith('.json')) e,
      ];
    } on FileSystemException {
      return const [];
    }
  }

  /// Se il server ha già i token di un accesso.
  bool get signedIn => _tokenFiles().isNotEmpty;

  /// Il token che rinnova l'accesso: quello dell'account scelto, o il primo
  /// che c'è. null se il server non l'ha avuto.
  String? readRefreshToken() {
    final account = readAccount();
    final files = _tokenFiles();
    String nameOf(File f) => f.uri.pathSegments.last;
    final mine = files.where(
      (f) => account != null && nameOf(f) == '$account.json',
    );
    for (final f in [...mine, ...files]) {
      try {
        if (f.lengthSync() > 65536) continue;
        final data = jsonDecode(f.readAsStringSync());
        if (data is Map && data['refresh_token'] is String) {
          final token = data['refresh_token'] as String;
          if (token.isNotEmpty) return token;
        }
      } catch (_) {
        // Un file che non si legge non dà accesso.
      }
    }
    return null;
  }

  /// «Esci dall'account»: toglie i token, il client resta. Solo i file
  /// `.json` della cartella dei token, mai attraverso un link.
  void signOut() {
    for (final f in _tokenFiles()) {
      try {
        f.deleteSync();
      } on FileSystemException {
        // Un file che non si toglie resta: l'accesso resta valido.
      }
    }
  }

  /// Il permesso e il lavoro di un'esportazione degli abbonamenti che Google
  /// sta preparando (`data_portability.dart`): null se non ce n'è.
  static const portabilityName = 'portability.json';

  Map<String, Object?>? readPortability() {
    final line = readGatewayTokenFile('${dir.path}/$portabilityName');
    if (line == null) return null;
    try {
      final data = jsonDecode(line);
      return data is Map<String, Object?> ? data : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> writePortability(Map<String, Object?> data) =>
      writeGatewayTokenFile(
        portabilityName,
        '${jsonEncode(data)}\n',
        root: dir,
      );

  void removePortability() {
    try {
      File('${dir.path}/$portabilityName').deleteSync();
    } on FileSystemException {
      // Non c'era.
    }
  }

  /// I valori da nascondere al modello: il client secret e i token.
  List<String> knownSecrets() {
    final found = <String>[];
    final portability = readPortability();
    for (final k in const ['access', 'refresh']) {
      final v = portability?[k];
      if (v is String && v.length >= 8) found.add(v);
    }
    final secret = readClient()?.clientSecret;
    if (secret != null && secret.length >= 8) found.add(secret);
    for (final f in _tokenFiles()) {
      try {
        if (f.lengthSync() > 65536) continue;
        final data = jsonDecode(f.readAsStringSync());
        if (data is! Map) continue;
        for (final k in const ['token', 'refresh_token', 'client_secret']) {
          final v = data[k];
          if (v is String && v.length >= 8) found.add(v);
        }
      } catch (_) {
        // Un file che non si legge non ha niente da nascondere qui.
      }
    }
    return found;
  }
}

/// Se [text] ha la forma di un indirizzo email (l'account Google).
bool isGoogleAccount(String text) =>
    RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(text);
