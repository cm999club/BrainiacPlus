import '../../features/ai_assistant/mcp/mcp_oauth.dart';
import '../../features/ai_assistant/mcp/mcp_server_config.dart';
import 'google_workspace.dart';

/// I servizi di Google oltre la suite di Gmail e Drive: NotebookLM, Colab con la sua
/// GPU, Maps, Analytics, BigQuery, Cloud Run, Cloud Storage e la
/// documentazione per sviluppatori.
///
/// Sono i server MCP che Google tiene online (indirizzi `*.googleapis.com`,
/// elenco in docs.cloud.google.com/mcp/supported-products): qui non si
/// installa né si avvia niente. Google non lascia registrare un'app da sé,
/// quindi l'accesso usa il client OAuth della persona, lo stesso della suite
/// ([GoogleStore]); ogni servizio ha il suo permesso, il più stretto che il
/// server accetta, e il suo token in `~/.brainiac/mcp_oauth`.
///
/// Fuori per scelta: i servizi che chiedono `cloud-platform` (Firestore,
/// Stitch), un permesso su tutto il Google Cloud della persona.
///
/// Letti il 2026-12-25 da ogni server: indirizzo, strumenti, permessi.
enum GoogleRemoteService {
  /// NotebookLM, dal 2026 «Gemini Notebook» (letto dal server il
  /// 2026-12-28). È anche il collegamento delle «Fonti del progetto», che
  /// parla con la stessa API (`notebooklm_client.dart`). Il permesso di sola
  /// lettura non basta: non aggiunge fonti. Nessuno strumento cancella.
  notebook(
    'google-notebook',
    'Gemini Notebook',
    'https://notebook.googleapis.com/mcp',
    api: 'notebook.googleapis.com',
    scope: 'https://www.googleapis.com/auth/notebook',
    // Una domanda su molte fonti può superare il minuto.
    timeoutSeconds: 150,
    hint:
        'È il Gemini Notebook della persona (prima NotebookLM). Il notebook '
        'collegato al progetto, se c\'è, sta in .brainiac/research.json: notebookId «X» qui è '
        '«notebooks/X». Riporta le fonti che la risposta cita.',
  ),

  /// Il server ospitato di Colab (novembre 2026) crea macchine con GPU ed
  /// esegue Python senza un browser aperto. Quello di prima,
  /// `googlecolab/colab-mcp`, chiede un notebook aperto e un client che
  /// segua `tools/list_changed`: questo non ne ha bisogno. Su PyPI il nome
  /// `colab-mcp` è di un altro progetto.
  colab(
    'google-colab',
    'Colab',
    'https://colaboratory.googleapis.com/mcp',
    api: 'colaboratory.googleapis.com',
    scope: 'https://www.googleapis.com/auth/colaboratory',
    // `execute_code` si ferma da sé a 600 s.
    timeoutSeconds: 660,
    hint:
        "È il Google Colab della persona: una macchina accesa consuma le "
        'sue unità di calcolo. Riusa quella di list_runtimes prima di '
        'crearne una, chiedi quale GPU usare, e a lavoro finito proponi di '
        'chiuderla con delete_runtime (cancella i file che ci sono sopra).',
  ),
  maps(
    'google-maps',
    'Maps',
    'https://mapstools.googleapis.com/mcp',
    api: 'mapstools.googleapis.com',
    scope: 'https://www.googleapis.com/auth/maps-platform.mapstools',
    hint:
        'Subito dopo ogni luogo o percorso preso da qui cita Google Maps, '
        'col link che lo strumento dà.',
  ),
  analytics(
    'google-analytics',
    'Analytics',
    'https://analyticsdata.googleapis.com/mcp/v1',
    api: 'analyticsdata.googleapis.com',
    scope: 'https://www.googleapis.com/auth/analytics.readonly',
  ),
  bigquery(
    'google-bigquery',
    'BigQuery',
    'https://bigquery.googleapis.com/mcp',
    api: 'bigquery.googleapis.com',
    scope: 'https://www.googleapis.com/auth/bigquery',
    timeoutSeconds: 180,
  ),
  cloudRun(
    'google-cloud-run',
    'Cloud Run',
    'https://run.googleapis.com/mcp',
    api: 'run.googleapis.com',
    scope: 'https://www.googleapis.com/auth/run',
    timeoutSeconds: 300,
  ),
  cloudStorage(
    'google-cloud-storage',
    'Cloud Storage',
    'https://storage.googleapis.com/storage/mcp',
    api: 'storage.googleapis.com',
    scope: 'https://www.googleapis.com/auth/devstorage.read_write',
  ),

  /// La documentazione di Android, Flutter, Firebase, Cloud e il resto: non
  /// chiede un accesso (con un limite di richieste più basso).
  developerDocs(
    'google-dev-docs',
    'Developer Docs',
    'https://developerknowledge.googleapis.com/mcp',
  );

  const GoogleRemoteService(
    this.server,
    this.label,
    this.url, {
    this.api,
    this.scope,
    this.timeoutSeconds = 60,
    this.hint,
  });

  /// Il nome del server MCP che la card crea.
  final String server;

  /// Il nome del prodotto (non si traduce).
  final String label;
  final String url;

  /// L'API da abilitare nel progetto della persona; null se non serve.
  final String? api;

  /// Il permesso chiesto a Google; null = il servizio non chiede un accesso.
  final String? scope;
  final int timeoutSeconds;

  /// Una riga in più per il modello, sotto ogni strumento.
  final String? hint;

  bool get needsLogin => scope != null;

  /// Il servizio all'indirizzo [url], esatto: solo a questi va il client
  /// OAuth della persona, mai a un altro server che dica di essere Google.
  static GoogleRemoteService? at(String? url) =>
      values.where((s) => s.url == url).firstOrNull;
}

/// La pagina della console che abilita l'API di [service].
Uri? googleEnableRemoteApiUrl(GoogleRemoteService service) =>
    switch (service.api) {
      final api? => Uri.https('console.cloud.google.com', '/flows/enableapi', {
        'apiid': api,
      }),
      null => null,
    };

/// Il server MCP di [service]: non fidato come ogni server nuovo (ogni
/// chiamata chiede conferma) e a richiesta, così i suoi strumenti non
/// pesano su ogni risposta.
McpServerConfig googleRemoteServer(GoogleRemoteService service) =>
    McpServerConfig(
      name: service.server,
      command: '',
      url: service.url,
      timeoutSeconds: service.timeoutSeconds,
      hint: service.hint,
      onDemand: true,
    );

/// Dove si accede per [service], scritto qui e non chiesto al server: il
/// client secret della persona va solo ai due indirizzi di Google.
McpOAuthPlan googleRemotePlan(GoogleRemoteService service) => McpOAuthPlan(
  resource: service.url,
  authorizationEndpoint: Uri.parse(
    'https://accounts.google.com/o/oauth2/v2/auth',
  ),
  tokenEndpoint: Uri.parse('https://oauth2.googleapis.com/token'),
  scopes: [?service.scope],
);

/// Ciò che Google vuole in più sulla pagina di accesso: senza `offline` e
/// `consent` non dà il token che rinnova l'accesso dopo un'ora.
Map<String, String> googleRemoteLoginExtras(String? account) => {
  'access_type': 'offline',
  'prompt': 'consent',
  'login_hint': ?account,
};
