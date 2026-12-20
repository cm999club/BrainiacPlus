/// Il lato server di MCP: BrainiacPlus presta i propri strumenti a un
/// client esterno (Claude Code, Claude Desktop, o qualunque altro parli
/// MCP).
///
/// È la direzione opposta di [McpClient]: là l'app consuma strumenti
/// altrui con un cancello di fiducia per server, qui li offre.
///
/// Il protocollo lo parla `dart_mcp`, la libreria del team di Dart: qui
/// resta solo ciò che è di BrainiacPlus — gli strumenti, le risorse e i
/// loro confini. Prima il JSON-RPC era scritto a mano e rispondeva sempre
/// `2025-06-18`, qualunque versione chiedesse il client; `dart_mcp` la
/// negozia fra le quattro che conosce, dalla 2024-11-05 alla 2025-11-25.
///
/// Ogni accesso al mondo è un seam iniettabile — cartella dati, radici
/// dei progetti, sonda dei backend — così un test non ha bisogno della
/// home dell'utente né della rete.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dart_mcp/server.dart';

import '../../../core/graph/blast_radius.dart';
import '../../../core/graph/source_graph.dart';
import '../../../core/graph/source_graph_scanner.dart';
import '../../../core/utils/relative_time.dart';
import '../knowledge/agent_run_info.dart';
import '../knowledge/knowledge_graph.dart';
import '../knowledge/run_touches.dart';
import '../models/ai_message.dart';
import '../models/execution_policy.dart' show ExecutionPolicy;
import '../services/chat_history_store.dart';
import '../services/chat_sessions_store.dart';
import '../services/code_graph_access.dart';
import '../services/code_map_text.dart'
    show agoText, safeName, unusualName, viewName;
import '../services/code_map_tool.dart';
import '../services/context_audience.dart';
import '../services/project_context.dart';
import '../services/project_memory_service.dart';
import '../../dashboard/services/workspace_scanner.dart';
import 'app_control.dart';
import 'mcp_spool.dart';
import '../services/outgoing_scrub.dart';
import '../services/project_file_io.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Codici d'errore che i confini di questo server producono.
class McpRpcCodes {
  McpRpcCodes._();

  static const int invalidParams = -32602;
}

/// Un rifiuto da restituire al client invece di morire.
///
/// Diventa un risultato `isError: true` — è ciò che la specifica prevede
/// per l'input non valido, e il modello può leggerne il motivo e
/// correggersi — mai un'eccezione che arrivi a `json_rpc_2`, che la
/// impacchetterebbe insieme allo stack trace.
class McpServerError implements Exception {
  final int code;
  final String message;

  const McpServerError(this.code, this.message);

  @override
  String toString() => 'McpServerError($code, $message)';
}

/// Gli id dei modelli serviti da un backend, o null se è spento.
typedef BackendProbe = Future<List<String>?> Function(String baseUrl);

/// Dove può stare la memoria delle run (F7 spec §6, F7-SEC-09).
///
/// L'app la scrive in `<cwd di avvio>/.brainiac/knowledge_graph.json`.
/// Quella installata parte da `$HOME`, e scrive in `~/.brainiac/`; un
/// avvio dal repository (`flutter run`) in `~/BrainiacPlus/.brainiac/`.
/// Il server leggeva soltanto la seconda, anche quando era ferma da giorni.
///
/// `BRAINIAC_GRAPH`, se c'è e non è vuota, è l'unica candidata: chi la
/// imposta sa dove guardare. Altrimenti le due, e ogni lettura prende la
/// più recente ([newestRunMemory]).
List<File> runMemoryCandidates(Map<String, String> environment) {
  final override = environment['BRAINIAC_GRAPH'];
  if (override != null && override.trim().isNotEmpty) return [File(override)];
  final home = userHomeFrom(environment) ?? '';
  return [
    File('$home/.brainiac/knowledge_graph.json'),
    File('$home/BrainiacPlus/.brainiac/knowledge_graph.json'),
  ];
}

/// La più recente di [candidates] che esiste, con la sua data di modifica;
/// null se non ne esiste nessuna. A parità vince la prima.
({File file, DateTime modified})? newestRunMemory(List<File> candidates) {
  ({File file, DateTime modified})? newest;
  for (final file in candidates) {
    final DateTime modified;
    try {
      modified = file.lastModifiedSync();
    } on FileSystemException {
      continue;
    }
    if (newest == null || modified.isAfter(newest.modified)) {
      newest = (file: file, modified: modified);
    }
  }
  return newest;
}

final class BrainiacMcpServer extends MCPServer
    with ToolsSupport, ResourcesSupport {
  /// Dove l'app tiene chat e indici: su Linux
  /// `~/.local/share/<app id>`.
  final Directory appSupportDir;

  /// Le radici che la plancia scandaglia per i progetti.
  final List<String> projectRoots;

  /// La radice della memoria "globale": la sandbox dove l'agente lavora
  /// quando nessun progetto è aperto, cioè lo stesso file che il tool
  /// `remember` dell'app usa.
  final String sandboxRoot;

  /// I backend locali da sondare, nome → base URL.
  final Map<String, String> backends;

  /// Dove può stare il grafo della conoscenza, dove vivono le run degli
  /// agenti ([runMemoryCandidates]). Ogni lettura prende il più recente
  /// che esiste: l'app lo scrive relativo alla cartella da cui è stata
  /// lanciata, e su questa macchina ce ne sono due.
  final List<File> runMemory;

  /// «Adesso», per l'età della memoria nelle intestazioni.
  final DateTime Function() _clock;

  /// La buca dove depositare le richieste di task per l'app.
  final McpSpool spool;

  /// Se l'app è viva adesso. Serve solo a dirlo nella risposta: una
  /// richiesta resta valida comunque, la raccoglie al prossimo avvio.
  final bool Function() _appRunning;

  final BackendProbe _probe;
  final ProjectMemoryService _memory;
  final Future<List<WorkspaceProject>> Function(List<String> roots) _scan;

  /// La scansione del codice di un progetto ([SourceGraphScanner]).
  final Future<SourceGraph> Function(String root)? _codeScan;

  /// Le scansioni del codice, tenute 30 s per radice (F7 spec §6): il
  /// server è un altro processo e non sente le scritture dell'app, quindi
  /// una risposta può essere indietro fino a 30 s, e le descrizioni lo
  /// dicono. Le esecuzioni vengono dalla memoria più recente.
  late final CodeGraphAccess _codeGraph = ScannerCodeGraphAccess(
    scan: _codeScan,
    touches: _runTouches,
    clock: () => _clock().toUtc(),
  );

  BrainiacMcpServer(
    super.channel, {
    required this.appSupportDir,
    required this.projectRoots,
    required this.sandboxRoot,
    required BackendProbe probe,
    required this.runMemory,
    required this.spool,
    bool Function()? appRunning,
    DateTime Function()? clock,
    this.backends = const {
      'llama.cpp': 'http://127.0.0.1:8081',
      'DS4': 'http://127.0.0.1:8000',
      'Ollama': 'http://127.0.0.1:11434',
    },
    ProjectMemoryService memory = const ProjectMemoryService(),
    Future<List<WorkspaceProject>> Function(List<String> roots)? scan,
    Future<SourceGraph> Function(String root)? codeScan,
    this.control,
  }) : _appRunning = appRunning ?? (() => false),
       _codeScan = codeScan,
       _clock = clock ?? DateTime.now,
       _probe = probe,
       _memory = memory,
       _scan = scan ?? ((roots) => WorkspaceScanner.roots(roots).scan()),
       super.fromStreamChannel(
         implementation: Implementation(name: 'brainiacplus', version: '1.0.0'),
         instructions:
             'Quello che BrainiacPlus sa di questa macchina. Ogni '
             'project_path dev\'essere uno dei progetti di list_projects. '
             'enqueue_agent gira sempre in plan mode: indaga e propone, non '
             'esegue. code_map è la mappa del codice di ogni progetto noto '
             '(import, dipendenti, esecuzioni); dove esiste graphify-out/, '
             'graphify resta la fonte per i simboli.'
             '${control == null ? '' : _controlInstructions}',
       ) {
    // Nel costruttore e non in `initialize`: un client che inizializzasse
    // due volte registrerebbe due volte lo stesso nome, e `registerTool`
    // lancia.
    _registerTools();
    final control = this.control;
    if (control != null) _registerControlTools(control);
    _registerResources();
  }

  /// L'app aperta, quando il server vive dentro di lei (gateway): porta gli
  /// strumenti `app_*` e `chat_*`. Null nel wrapper stdio, che non ha
  /// un'app da guidare: lì quegli strumenti non esistono.
  final AppControl? control;

  /// Lo schema degli URI delle risorse. `brainiac://` perché le risorse
  /// sono di questa app: un client che ne vede uno sa da dove viene.
  static const String uriScheme = 'brainiac';

  // ---------------------------------------------------------------------
  // Strumenti

  static final _projectPath = StringSchema(
    description: 'Uno dei progetti di list_projects; assente = globale.',
  );

  static final _codeProjectPath = StringSchema(
    description: 'Uno dei progetti di list_projects.',
  );

  /// Gli strumenti che leggono e basta, detto al client nel modo che la
  /// specifica prevede.
  static ToolAnnotations _readOnly(String title) => ToolAnnotations(
    title: title,
    readOnlyHint: true,
    idempotentHint: true,
    openWorldHint: false,
  );

  /// Il budget di contesto con cui `code_map` risponde: quello di Qwen,
  /// 120.000 caratteri, così ogni vista ha il proprio tetto (F7 spec §3.7).
  static const int codeMapContextChars = 120000;

  /// I path che `code_dependents` elenca al più.
  static const int dependentsListed = 300;

  /// Ciò che `code_map` e `code_dependents` non mostrano mai, anche dove la
  /// scansione lo legge (F7-SEC-03): [ExecutionPolicy.alwaysForbidden], i
  /// sottoalberi chiusi a ogni run e a chiunque altro — `.git`, `.env`,
  /// `secrets/`, le uscite di build (`build/`, `dist/`, `out/`, `target/`),
  /// `node_modules/`, `.dart_tool/`, il manifest, i sottoagenti e i file di
  /// contesto di `.brainiac/`. Vale per quei due strumenti soli: il
  /// contenuto dei file di contesto lo pubblica `project_context`
  /// (strumento e risorsa), composto da [projectAssistantContext] —
  /// descrizione, regole, piano e indice delle skill. Non è tutto ciò che
  /// l'agente non può scrivere ([ExecutionPolicy.writeForbidden]): l'identità,
  /// che l'agente legge e non scrive, qui non c'è.
  ///
  /// `.env` resta nascosto qui anche se gli agenti dell'app lo leggono
  /// (decisione del 2026-11-21): chi chiama via MCP è un programma esterno,
  /// non un agente di BrainiacPlus.
  static final Set<String> hiddenSubtrees = {
    ...ExecutionPolicy.alwaysForbidden,
    '.env',
  };

  void _registerTools() {
    registerTool(
      Tool(
        name: 'list_projects',
        description:
            'I progetti che BrainiacPlus vede nel workspace, col linguaggio '
            'rilevato. Sono gli unici percorsi che gli altri strumenti '
            'accettano.',
        inputSchema: ObjectSchema(),
      ),
      _tool((_) => _listProjects()),
    );
    registerTool(
      Tool(
        name: 'list_chats',
        description:
            'Le conversazioni salvate. Senza project_path sono quelle '
            'globali; con un progetto, quelle di quel progetto.',
        inputSchema: ObjectSchema(properties: {'project_path': _projectPath}),
      ),
      _tool((a) => _listChats(a['project_path'] as String?)),
    );
    registerTool(
      Tool(
        name: 'read_chat',
        description:
            'I messaggi di una conversazione. session_id da list_chats.',
        inputSchema: ObjectSchema(
          properties: {
            'session_id': StringSchema(),
            'project_path': _projectPath,
            'limit': IntegerSchema(minimum: 1),
          },
          required: ['session_id'],
        ),
      ),
      _tool(
        (a) => _readChat(
          _required(a, 'session_id'),
          a['project_path'] as String?,
          (a['limit'] as num?)?.toInt() ?? 50,
        ),
      ),
    );
    registerTool(
      Tool(
        name: 'read_memory',
        description:
            'La memoria durevole di BrainiacPlus: i fatti salvati col tool '
            'remember. Senza project_path legge quella globale.',
        inputSchema: ObjectSchema(properties: {'project_path': _projectPath}),
      ),
      _tool((a) => _readMemory(a['project_path'] as String?)),
    );
    registerTool(
      Tool(
        name: 'remember',
        description:
            'Salva un fatto durevole nella memoria di BrainiacPlus, come fa '
            'il suo stesso tool remember: l\'assistente lo rileggerà nei '
            'prompt successivi. Un fatto per chiamata.',
        inputSchema: ObjectSchema(
          properties: {'fact': StringSchema(), 'project_path': _projectPath},
          required: ['fact'],
        ),
      ),
      _tool(
        (a) => _remember(_required(a, 'fact'), a['project_path'] as String?),
      ),
    );
    registerTool(
      Tool(
        name: 'agent_runs',
        description:
            // Ciò che l'uscita contiene davvero: prometteva i token, che
            // non ha mai riportato, e taceva verdetto e motivo dello stop.
            'Le run degli agenti registrate da BrainiacPlus: esito, quando, '
            'durata, iterazioni, passi falliti, origine, verdetto e motivo '
            'dello stop. Dalla più recente.',
        inputSchema: ObjectSchema(
          properties: {'limit': IntegerSchema(minimum: 1)},
        ),
      ),
      _tool((a) async => _agentRuns((a['limit'] as num?)?.toInt() ?? 10)),
    );
    registerTool(
      Tool(
        name: 'project_context',
        description:
            'Le convenzioni di un progetto come le vede l\'assistente: '
            'descrizione, identità (nome, colori, token), regole, memoria e '
            'indice delle skill, già composte — come BrainiacPlus le mette '
            'nei propri prompt, salvo come si cambia l\'identità: qui la si '
            'chiede all\'utente.',
        inputSchema: ObjectSchema(
          properties: {'project_path': _projectPath},
          required: ['project_path'],
        ),
      ),
      _tool((a) => _projectContext(_required(a, 'project_path'))),
    );
    registerTool(
      Tool(
        name: 'enqueue_agent',
        description:
            'Chiede a BrainiacPlus di indagare qualcosa con il suo agente. '
            'Gira SEMPRE in plan mode: legge, cerca e produce un piano, e '
            'ogni write_file o run che emette viene simulato, non applicato. '
            'Non è un modo per far eseguire comandi su quella macchina. Il '
            'task entra in coda; se l\'app è chiusa parte al suo prossimo '
            'avvio. L\'esito si rilegge con agent_runs.',
        inputSchema: ObjectSchema(
          properties: {
            'prompt': StringSchema(
              description: 'Cosa deve indagare l\'agente.',
            ),
            'project_path': _projectPath,
          },
          required: ['prompt'],
        ),
      ),
      _tool(
        (a) =>
            _enqueueAgent(_required(a, 'prompt'), a['project_path'] as String?),
      ),
    );
    registerTool(
      Tool(
        name: 'code_map',
        description:
            'La mappa del codice di un progetto, dalla scansione di '
            'BrainiacPlus: cartelle, quali file importano quali, quanti file '
            'dipendono da uno, quali file hanno scritto le esecuzioni degli '
            'agenti. Senza path la panoramica intera; con una cartella i suoi '
            'file; con un file chi usa e chi lo usa. Nomi di file e import, '
            'mai il contenuto dei file. Legge solo gli import Dart: ogni '
            'conteggio è un minimo. La scansione può essere indietro fino a '
            '30 s rispetto al disco. Risponde in inglese, con lo stesso testo '
            'dell\'agente di BrainiacPlus.',
        annotations: _readOnly('Mappa del codice'),
        inputSchema: ObjectSchema(
          properties: {
            'project_path': _codeProjectPath,
            'path': StringSchema(
              description:
                  'Una cartella o un file, relativo alla radice del progetto; '
                  'assente = panoramica.',
            ),
          },
          required: ['project_path'],
        ),
      ),
      _tool(
        (a) => _codeMap(_required(a, 'project_path'), a['path'] as String?),
      ),
    );
    registerTool(
      Tool(
        name: 'code_dependents',
        description:
            'Chi dipende da un file di un progetto: i file che lo importano, '
            'direttamente o attraverso altri, entro depth import (da 1 a 3, '
            'default 2), dal più vicino, al più $dependentsListed path. '
            'include_tests aggiunge i test. Legge solo gli import Dart: ogni '
            'numero è un minimo. La scansione può essere indietro fino a '
            '30 s rispetto al disco.',
        annotations: _readOnly('Chi dipende da un file'),
        inputSchema: ObjectSchema(
          properties: {
            'project_path': _codeProjectPath,
            'path': StringSchema(
              description: 'Un file, relativo alla radice del progetto.',
            ),
            'depth': IntegerSchema(minimum: 1, maximum: 3),
            'include_tests': BooleanSchema(),
          },
          required: ['project_path', 'path'],
        ),
      ),
      _tool(
        (a) => _codeDependents(
          _required(a, 'project_path'),
          _required(a, 'path'),
          depth: (a['depth'] as num?)?.toInt() ?? 2,
          tests: a['include_tests'] as bool? ?? false,
        ),
      ),
    );
    registerTool(
      Tool(
        name: 'backend_status',
        description:
            'Quale AI locale risponde adesso. Solo raggiungibilità: non '
            'prova che sappia generare.',
        inputSchema: ObjectSchema(),
      ),
      _tool((_) => _backendStatus()),
    );
  }

  /// Come si guida l'app, detto al client una volta sola.
  static const String _controlInstructions =
      ' L\'app è aperta e si guida: app_state dice cosa mostra, '
      'app_screenshot la fotografa, app_open_page, app_open_project e '
      'app_back la spostano, app_actions elenca i comandi della pagina in cima e '
      'app_run_action li esegue, chat_send scrive nella chat come la persona '
      'e chat_stop la ferma. La risposta si rilegge con read_chat. Le azioni '
      'distruttive e ogni lavoro dell\'agente aspettano il clic della persona '
      'sul PC: se dice no, non insistere.';

  void _registerControlTools(AppControl control) {
    registerTool(
      Tool(
        name: 'app_state',
        description:
            'Cosa mostra BrainiacPlus adesso: la pagina in cima, il progetto '
            'aperto, la chat (sessione, modalità Chat/Piano/Agente, se sta '
            'lavorando) e i compiti in coda. Da chiamare prima di agire.',
        annotations: _readOnly('Stato dell\'app'),
        inputSchema: ObjectSchema(),
      ),
      _tool((_) async => _json(await control.state())),
    );
    registerTool(
      Tool(
        name: 'app_screenshot',
        description:
            'Una fotografia di BrainiacPlus come la vede la persona (solo i '
            'pixel dell\'app, con pagine e dialoghi aperti sopra). width in '
            'pixel, da $kAppShotMinWidth a $kAppShotMaxWidth, default '
            '$kAppShotDefaultWidth. Attenzione: mostra tutto ciò che è a '
            'schermo, anche un file aperto nell\'editor.',
        annotations: _readOnly('Screenshot dell\'app'),
        inputSchema: ObjectSchema(
          properties: {
            'width': IntegerSchema(
              minimum: kAppShotMinWidth,
              maximum: kAppShotMaxWidth,
            ),
          },
        ),
      ),
      (request) => _screenshot(control, request.arguments ?? const {}),
    );
    registerTool(
      Tool(
        name: 'app_open_page',
        description:
            'Apre una pagina dell\'app, come un clic nel menu. Le pagine: '
            '${[for (final p in control.pages) '${p.id} (${p.label})'].join(', ')}. '
            'Una pagina con modifiche non salvate chiede prima alla persona.',
        annotations: ToolAnnotations(
          title: 'Apri una pagina',
          readOnlyHint: false,
          destructiveHint: false,
          idempotentHint: true,
          openWorldHint: false,
        ),
        inputSchema: ObjectSchema(
          properties: {
            'page': UntitledSingleSelectEnumSchema(
              values: [for (final p in control.pages) p.id],
            ),
          },
          required: ['page'],
        ),
      ),
      _tool((a) => _control(() => control.openPage(_required(a, 'page')))),
    );
    registerTool(
      Tool(
        name: 'app_back',
        description:
            'Chiude la pagina in cima e torna a quella sotto, come la freccia '
            'indietro. Una pagina con modifiche non salvate chiede prima alla '
            'persona.',
        annotations: ToolAnnotations(
          title: 'Indietro',
          readOnlyHint: false,
          destructiveHint: false,
          idempotentHint: false,
          openWorldHint: false,
        ),
        inputSchema: ObjectSchema(),
      ),
      _tool((_) => _control(control.back)),
    );
    registerTool(
      Tool(
        name: 'app_open_project',
        description:
            'Apre la pagina di un progetto (codice, pannelli, la sua chat). '
            'project_path da list_projects.',
        annotations: ToolAnnotations(
          title: 'Apri un progetto',
          readOnlyHint: false,
          destructiveHint: false,
          idempotentHint: true,
          openWorldHint: false,
        ),
        inputSchema: ObjectSchema(
          properties: {'project_path': _codeProjectPath},
          required: ['project_path'],
        ),
      ),
      _tool((a) async {
        final project = (await _knownProject(_required(a, 'project_path')))!;
        return _control(() => control.openProject(project));
      }),
    );
    registerTool(
      Tool(
        name: 'app_actions',
        description:
            'I comandi che l\'app offre adesso, quelli della pagina in cima '
            'per primi: gli stessi della voce (Ctrl+M). Per ognuno id, nome, '
            'se chiede il clic della persona e perché adesso non si può.',
        annotations: _readOnly('Comandi disponibili'),
        inputSchema: ObjectSchema(),
      ),
      _tool((_) async => _actionsText(control.actions())),
    );
    registerTool(
      Tool(
        name: 'app_run_action',
        description:
            'Esegue un comando di app_actions (avviare, compilare o testare '
            'il progetto aperto, aprire un suo pannello, lanciare un\'app '
            'creativa…). Quelli segnati «chiede il clic» aspettano la '
            'conferma della persona sul PC.',
        annotations: ToolAnnotations(
          title: 'Esegui un comando',
          readOnlyHint: false,
          destructiveHint: true,
          idempotentHint: false,
          openWorldHint: false,
        ),
        inputSchema: ObjectSchema(
          properties: {'action_id': StringSchema()},
          required: ['action_id'],
        ),
      ),
      _tool(
        (a) => _control(() => control.runAction(_required(a, 'action_id'))),
      ),
    );
    registerTool(
      Tool(
        name: 'chat_send',
        description:
            'Scrive un messaggio nella chat di BrainiacPlus, come se la '
            'persona lo scrivesse nel composer, e torna subito: la risposta '
            'si rilegge con read_chat (session_id e project_path li dà questo '
            'strumento). project_path sposta la chat su quel progetto; '
            'new_chat ne apre una nuova. In modalità Chat il modello risponde '
            'e basta; in Piano o Agente il messaggio fa lavorare l\'agente e '
            'parte solo dopo il clic della persona sul PC. Mai mentre la chat '
            'sta già lavorando.',
        annotations: ToolAnnotations(
          title: 'Scrivi in chat',
          readOnlyHint: false,
          destructiveHint: true,
          idempotentHint: false,
          openWorldHint: false,
        ),
        inputSchema: ObjectSchema(
          properties: {
            'text': StringSchema(description: 'Il messaggio.'),
            'project_path': _projectPath,
            'new_chat': BooleanSchema(),
          },
          required: ['text'],
        ),
      ),
      _tool((a) async {
        final text = _required(a, 'text');
        if (text.length > kAppChatMaxChars) {
          throw const McpServerError(
            McpRpcCodes.invalidParams,
            'Il messaggio è troppo lungo (al più $kAppChatMaxChars '
            'caratteri).',
          );
        }
        final rawProject = a['project_path'] as String?;
        final project = await _knownProject(rawProject);
        return _json(
          await _controlValue(
            () => control.chatSend(
              text,
              projectPath: project,
              newChat: a['new_chat'] as bool? ?? false,
            ),
          ),
        );
      }),
    );
    registerTool(
      Tool(
        name: 'chat_stop',
        description:
            'Ferma la risposta o il compito della chat che l\'app mostra. Il '
            'lavoro già fatto resta.',
        annotations: ToolAnnotations(
          title: 'Ferma la chat',
          readOnlyHint: false,
          destructiveHint: false,
          idempotentHint: true,
          openWorldHint: false,
        ),
        inputSchema: ObjectSchema(),
      ),
      _tool((_) => _control(control.chatStop)),
    );
  }

  /// Un rifiuto dell'app diventa un errore dello strumento col suo messaggio.
  Future<String> _control(Future<String> Function() run) => _controlValue(run);

  Future<T> _controlValue<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on AppControlRefusal catch (e) {
      throw McpServerError(McpRpcCodes.invalidParams, e.message);
    }
  }

  static String _json(Object? value) =>
      const JsonEncoder.withIndent('  ').convert(value);

  static String _actionsText(List<AppControlAction> actions) {
    if (actions.isEmpty) return 'Nessun comando adesso.';
    return [
      for (final a in actions)
        '- ${a.id}: ${a.label}'
            '${a.needsClick ? ' (chiede il clic della persona)' : ''}'
            '${a.blocked == null ? '' : ' — adesso no: ${a.blocked}'}',
    ].join('\n');
  }

  /// Lo screenshot: un'immagine PNG e una riga di testo con la misura. Come
  /// [_tool], nessuna eccezione risale col suo stack.
  Future<CallToolResult> _screenshot(
    AppControl control,
    Map<String, Object?> args,
  ) async {
    try {
      final raw = (args['width'] as num?)?.toInt() ?? kAppShotDefaultWidth;
      final width = raw.clamp(kAppShotMinWidth, kAppShotMaxWidth);
      final shot = await control.screenshot(width: width);
      if (shot == null) {
        return CallToolResult(
          isError: true,
          content: [
            TextContent(
              text:
                  'Niente da fotografare: la finestra di BrainiacPlus non è '
                  'aperta (è nella tray?).',
            ),
          ],
        );
      }
      return CallToolResult(
        content: [
          ImageContent(data: base64Encode(shot.png), mimeType: 'image/png'),
          TextContent(text: 'BrainiacPlus, ${shot.width}×${shot.height} px.'),
        ],
      );
    } catch (e) {
      return CallToolResult(
        isError: true,
        content: [TextContent(text: scrubOutgoing('Errore: $e'))],
      );
    }
  }

  /// L'involucro di ogni strumento: il testo diventa il risultato, e
  /// qualunque errore un `isError` con il solo messaggio.
  ///
  /// Lasciar risalire un'eccezione non è innocuo: `dart_mcp` la mette nel
  /// risultato come `'$e\n$s'`, cioè **con lo stack trace**, e a un'AI
  /// esterna arriverebbero percorsi e struttura interna del programma.
  FutureOr<CallToolResult> Function(CallToolRequest) _tool(
    Future<String> Function(Map<String, Object?> args) body,
  ) => (request) async {
    try {
      // The single exit of every tool: whatever the body composed, no
      // token, age key or cloud key leaves with it.
      final text = scrubOutgoing(await body(request.arguments ?? const {}));
      return CallToolResult(content: [TextContent(text: text)]);
    } on McpServerError catch (e) {
      return CallToolResult(
        isError: true,
        content: [TextContent(text: scrubOutgoing(e.message))],
      );
    } catch (e) {
      return CallToolResult(
        isError: true,
        content: [TextContent(text: scrubOutgoing('Errore: $e'))],
      );
    }
  };

  // ---------------------------------------------------------------------
  // Risorse

  void _registerResources() {
    addResource(
      Resource(
        uri: '$uriScheme://memory/global',
        name: 'Memoria globale',
        description:
            'I fatti durevoli che BrainiacPlus ha salvato fuori da un '
            'progetto.',
        mimeType: 'text/markdown',
      ),
      (request) => _resource(request.uri, () => _readMemory(null)),
    );
    addResource(
      Resource(
        uri: '$uriScheme://runs',
        name: 'Run degli agenti',
        description: 'Le ultime run registrate, con esito e durata.',
        mimeType: 'text/plain',
      ),
      (request) => _resource(request.uri, () async => _agentRuns(20)),
    );

    // Le risorse dinamiche sono template: è il modo con cui la specifica
    // annuncia «una per conversazione» senza elencarle tutte in anticipo.
    // Un handler che non riconosce l'URI torna null, e il prossimo prova.
    addResourceTemplate(
      ResourceTemplate(
        uriTemplate: '$uriScheme://chat/{session_id}',
        name: 'Conversazione',
        description: 'Una conversazione salvata, per id.',
        mimeType: 'text/plain',
      ),
      (request) {
        final rest = _after(request.uri, 'chat');
        if (rest == null) return null;
        return _resource(request.uri, () => _readChat(rest, null, 200));
      },
    );
    addResourceTemplate(
      ResourceTemplate(
        uriTemplate: '$uriScheme://project-context/{project_path}',
        name: 'Contesto di progetto',
        description:
            'Descrizione, identità, regole, memoria e skill di un progetto noto.',
        mimeType: 'text/markdown',
      ),
      (request) {
        final rest = _after(request.uri, 'project-context');
        if (rest == null) return null;
        return _resource(request.uri, () => _projectContext(rest));
      },
    );
  }

  /// Ciò che segue `brainiac://<host>/` nell'URI, decodificato; null se
  /// l'URI non è di quel genere.
  ///
  /// Decodifica `%2F` in `/`: è proprio per questo che i confini stanno
  /// nei punti che toccano il disco e non qui — un controllo sull'URI
  /// grezzo vedrebbe un segmento solo dove poi ce ne sono tre.
  String? _after(String rawUri, String host) {
    final uri = Uri.tryParse(rawUri);
    if (uri == null || uri.scheme != uriScheme || uri.host != host) {
      return null;
    }
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return null;
    return segments.join('/');
  }

  /// Legge una risorsa senza mai lanciare.
  ///
  /// Una risorsa non ha un `isError`: se l'handler lanciasse, l'eccezione
  /// arriverebbe a `json_rpc_2`, che la impacchetta con
  /// `data: {'stack': ...}` — lo stack trace completo, al client. Un
  /// rifiuto torna quindi come testo, e la lettura comunque non avviene.
  Future<ReadResourceResult> _resource(
    String uri,
    Future<String> Function() read,
  ) async {
    String text;
    try {
      text = await read();
    } on McpServerError catch (e) {
      text = 'Rifiutato: ${e.message}';
    } catch (e) {
      text = 'Errore: $e';
    }
    return ReadResourceResult(
      contents: [TextResourceContents(uri: uri, text: scrubOutgoing(text))],
    );
  }

  /// Una risorsa che non esiste è un rifiuto come gli altri.
  ///
  /// `dart_mcp` la segnala lanciando `ArgumentError`, che arriva a
  /// `json_rpc_2` e torna al client con lo stack trace; lo stesso vale per
  /// una richiesta senza `uri`, dove fallisce già il cast del campo.
  @override
  Future<ReadResourceResult> readResource(ReadResourceRequest request) async {
    // Il tipo della richiesta è una vista sulla mappa JSON: leggerla da
    // mappa evita il cast `as String` che lancerebbe su un uri assente.
    final Object? uri = (request as Map<String, Object?>)['uri'];
    if (uri is! String || uri.isEmpty) {
      return _resource('', () async {
        throw const McpServerError(McpRpcCodes.invalidParams, 'serve uri');
      });
    }
    try {
      return await super.readResource(request);
    } on ArgumentError {
      return _resource(uri, () async {
        throw McpServerError(
          McpRpcCodes.invalidParams,
          'nessuna risorsa $uri: quelle vere sono in resources/list',
        );
      });
    }
  }

  /// Le risorse che esistono ADESSO, oltre alle due fisse.
  ///
  /// Le risorse non aggiungono informazione rispetto agli strumenti:
  /// espongono la stessa verità in una forma che il client può agganciare
  /// come contesto. Per questo l'elenco è costruito dallo stato reale —
  /// una conversazione per ogni sessione salvata, un contesto per ogni
  /// progetto che ne ha uno — e non da una lista fissa che prometterebbe
  /// risorse inesistenti.
  @override
  Future<ListResourcesResult> listResources(
    ListResourcesRequest? request,
  ) async {
    final fixed = await super.listResources(request);
    final resources = [...fixed.resources];

    try {
      final index = await JsonFileChatSessionsStore(
        () async => appSupportDir,
        null,
      ).load();
      for (final s in sortedByRecent(index.sessions)) {
        resources.add(
          Resource(
            uri: '$uriScheme://chat/${s.id}',
            // A title is the first words of a message, or what the person
            // typed: it can hold a token or a key.
            name: scrubOutgoing('Chat: ${s.title}'),
            description: 'Conversazione del ${s.createdAt.toIso8601String()}.',
            mimeType: 'text/plain',
          ),
        );
      }
    } catch (_) {
      // Indice illeggibile: si elencano le altre risorse invece di far
      // fallire tutta la lista.
    }

    try {
      for (final p in await _scan(projectRoots)) {
        if (_composedContext(p.path).isEmpty) continue;
        resources.add(
          Resource(
            uri:
                '$uriScheme://project-context/'
                '${Uri.encodeComponent(p.path)}',
            name: 'Contesto: ${p.name}',
            description:
                'Descrizione, identità, regole, memoria e skill di ${p.path}, come le segue '
                'l\'assistente.',
            mimeType: 'text/markdown',
          ),
        );
      }
    } catch (_) {
      // Scansione fallita: come sopra.
    }

    return ListResourcesResult(resources: resources);
  }

  // ---------------------------------------------------------------------
  // Confini e handler

  /// Un id di sessione è un id, non un percorso.
  ///
  /// Finiva grezzo nel nome del file della cronologia, e
  /// `read_chat(session_id: "x/../../fuori/leak")` leggeva un JSON
  /// qualunque fuori dalla cartella dati — provato eseguendolo, prima di
  /// questa guardia. Gli id veri sono `s` + base36 (`newChatSessionId`) o
  /// `default`: niente `/`, niente `.`.
  void _checkSessionId(String id) {
    if (!isSafeChatSessionId(id)) {
      throw McpServerError(
        McpRpcCodes.invalidParams,
        'session_id non valido: $id',
      );
    }
  }

  /// Il percorso solo se è un progetto NOTO, risolto; null resta null
  /// (la sandbox globale).
  ///
  /// Un client MCP è un'altra AI, e i suoi argomenti vanno trattati come
  /// non fidati: una pagina con un'iniezione di prompt può farglieli
  /// scrivere. Prima `remember` scriveva in
  /// `<percorso>/.brainiac/memory.md` per QUALUNQUE percorso — e quella
  /// memoria entra nel
  /// system prompt dell'agente di BrainiacPlus, che esegue comandi.
  /// Un'iniezione diventava così un'istruzione persistente al tuo agente.
  ///
  /// Il confronto è sul percorso **risolto** (link simbolici e `..`
  /// compresi), per uguaglianza con un progetto trovato dalla scansione
  /// o con la sandbox — mai per prefisso, che `progetto/../../altro`
  /// soddisferebbe. Un percorso che non esiste non è un progetto noto.
  Future<String?> _knownProject(String? path) async {
    if (path == null || path.trim().isEmpty) return null;
    final wanted = _canonical(path);
    if (wanted != null) {
      final allowed = <String?>{
        _canonical(sandboxRoot),
        for (final p in await _scan(projectRoots)) _canonical(p.path),
      }..remove(null);
      if (allowed.contains(wanted)) return wanted;
    }
    throw McpServerError(
      McpRpcCodes.invalidParams,
      '$path non è un progetto noto. I progetti sono quelli di '
      'list_projects.',
    );
  }

  String? _canonical(String path) {
    try {
      return Directory(path).resolveSymbolicLinksSync();
    } on FileSystemException {
      return null;
    }
  }

  String _required(Map<String, dynamic> args, String key) {
    final value = args[key];
    if (value is! String || value.trim().isEmpty) {
      throw McpServerError(McpRpcCodes.invalidParams, 'serve $key');
    }
    return value;
  }

  Future<String> _listProjects() async {
    final projects = await _scan(projectRoots);
    if (projects.isEmpty) {
      return 'Nessun progetto in ${projectRoots.join(', ')}.';
    }
    final lines = [
      for (final p in projects)
        '- ${p.name} [${p.kind.name}] ${p.path}'
            '${p.description == null ? '' : ' — ${p.description}'}',
    ];
    return '${projects.length} progetti:\n${lines.join('\n')}';
  }

  Future<String> _listChats(String? rawProject) async {
    final projectPath = await _knownProject(rawProject);
    final index = await JsonFileChatSessionsStore(
      () async => appSupportDir,
      projectPath,
    ).load();
    final scope = projectPath == null ? 'globali' : 'di $projectPath';
    final lines = [
      for (final s in sortedByRecent(index.sessions))
        '- ${s.id}${s.id == index.activeId ? ' (attiva)' : ''} — ${s.title} '
            '[${s.createdAt.toIso8601String()}]',
    ];
    return 'Conversazioni $scope (${index.sessions.length}):\n'
        '${lines.join('\n')}';
  }

  Future<String> _readChat(
    String sessionId,
    String? rawProject,
    int limit,
  ) async {
    _checkSessionId(sessionId);
    final projectPath = await _knownProject(rawProject);
    final store = JsonFileChatHistoryStore(
      () async => File(
        '${appSupportDir.path}/'
        '${chatHistoryFileName(projectPath, sessionId: sessionId)}',
      ),
    );
    final messages = await store.load();
    if (messages.isEmpty) {
      return 'Nessun messaggio salvato per la sessione $sessionId.';
    }
    final tail = messages.length <= limit
        ? messages
        : messages.sublist(messages.length - limit);
    // Each message filtered on its own, before `[role] ` goes in front of
    // it: after that prefix its first line no longer starts a line, and the
    // line rule of the cloud keys missed a key line that opened a message
    // (review of 31e8935a, cks-3). The whole answer is filtered again in
    // [_tool].
    String shown(AiMessage m) =>
        '[${m.role}] ${scrubOutgoing(m.content, projectPath: projectPath)}';
    return 'Ultimi ${tail.length} di ${messages.length} messaggi:\n'
        '${[for (final AiMessage m in tail) shown(m)].join('\n\n')}';
  }

  String _memoryRoot(String? projectPath) =>
      (projectPath == null || projectPath.trim().isEmpty)
      ? sandboxRoot
      : projectPath;

  Future<String> _readMemory(String? rawProject) async {
    final root = _memoryRoot(await _knownProject(rawProject));
    final memory = scrubForModel(_memory.read(root)).trim();
    return memory.isEmpty
        ? 'Nessun fatto salvato in $root/.brainiac/memory.md.'
        : memory;
  }

  Future<String> _remember(String fact, String? rawProject) async {
    final root = _memoryRoot(await _knownProject(rawProject));
    _memory.append(root, fact);
    return 'Salvato in $root/.brainiac/memory.md.';
  }

  /// Le run dal grafo. I nodi task portano l'esito nelle props, scritte
  /// da GraphRecorder: si riportano come sono, senza rigiudicarle.
  ///
  /// Prima le props si rileggevano qui a mano, e verdetto e stop code
  /// restavano fuori; ora passa per [AgentRunInfo.fromNode], lo stesso
  /// parser di Storico esecuzioni e del riepilogo del giorno: un campo
  /// nuovo si aggiunge in un posto solo. Il testo lo leggono i modelli:
  /// i campi di prima restano nell'ordine di prima, il verdetto va in coda.
  String _agentRuns(int limit) {
    final memory = newestRunMemory(runMemory);
    if (memory == null) {
      return 'Nessun grafo in ${runMemory.map((f) => f.path).join(' né in ')}: '
          'BrainiacPlus non ha ancora registrato run, o è stato lanciato da '
          'un\'altra cartella (il file è relativo alla cwd di avvio; '
          'BRAINIAC_GRAPH lo indica).';
    }
    final file = memory.file;
    final KnowledgeGraph graph;
    try {
      graph = KnowledgeGraph.fromJson(
        jsonDecode(file.readAsStringSync()) as Map<String, dynamic>,
      );
    } catch (e) {
      return 'Grafo illeggibile (${file.path}): $e';
    }
    // Quale file e di quando: con due memorie possibili, chi legge deve
    // poter dire se è quella giusta.
    final header =
        'Memoria delle run: ${file.path} (ultima scrittura: '
        '${formatRelativeTime(memory.modified, now: _clock())}).';

    final runs = graph
        .nodesOfType(NodeType.task)
        .map(AgentRunInfo.fromNode)
        .toList();
    if (runs.isEmpty) return '$header\nNessuna run registrata.';

    // Il grafo non è ordinato: startedAt è la sola cronologia vera, e un
    // nodo che ne è privo va in fondo invece di fingere una data.
    runs.sort((a, b) {
      final x = a.startedAt;
      final y = b.startedAt;
      if (x == null) return y == null ? 0 : 1;
      if (y == null) return -1;
      return y.compareTo(x);
    });
    final shown = runs.take(limit);

    final lines = <String>[];
    for (final run in shown) {
      final verdict = run.verdict;
      final stopCode = run.stopCode;
      final bits = [
        if (run.outcome != null) 'esito ${run.outcome}',
        if (run.startedAt != null) run.startedAt!.toIso8601String(),
        if (run.durationMs != null) '${run.durationMs! / 1000}s',
        if (run.iterations != null) '${run.iterations} iterazioni',
        if (run.failedSteps != null && run.failedSteps != 0)
          '${run.failedSteps} passi falliti',
        if (run.source != null) run.source!,
        if (verdict != null)
          'verdetto ${verdict.name}'
              '${stopCode == null ? '' : ' (${stopCode.name})'}',
        // La ricognizione (F7 spec §7), in coda: solo per le run che l'hanno
        // registrata, e la mappa solo quando è stata consultata.
        if (run.orientation case final o?) ...[
          if (o.mapCalls > 0) 'mappa ×${o.mapCalls}',
          'letture ${o.readCalls}',
        ],
      ];
      lines.add('- ${run.prompt}\n  ${bits.join(' · ')}');
    }
    return '$header\n'
        '${runs.length} run registrate, ultime ${lines.length}:\n'
        '${lines.join('\n')}';
  }

  /// Descrizione, identità, regole, memoria e skill di un progetto, composte
  /// dalla stessa funzione che l'app usa per i propri prompt: ciò che il
  /// client legge è ciò che BrainiacPlus segue, salvo come si cambia
  /// l'identità — l'agente dell'app ha `propose_update`, il client no, e
  /// l'intestazione gli dice di chiederlo all'utente.
  Future<String> _projectContext(String rawProject) async {
    final projectPath = (await _knownProject(rawProject))!;
    final context = scrubOutgoing(
      _composedContext(projectPath),
      projectPath: projectPath,
    );
    return context.isEmpty
        ? 'Il progetto $projectPath non ha descrizione, identità, regole, '
              'memoria né skill: l\'assistente vi lavora senza contesto '
              'proprio.'
        : context;
  }

  /// [projectAssistantContext] per un client MCP, senza spazi ai bordi.
  static String _composedContext(String projectPath) => projectAssistantContext(
    projectPath,
    audience: ContextAudience.mcpClient,
  ).trim();

  /// Deposita una richiesta nella buca. **Non esegue niente**: la coda
  /// vive nella memoria dell'app, che è l'unica a poter accodare, e il
  /// drenaggio forza plan mode.
  /// Esistere non basta: controllava solo che la cartella ci fosse, e
  /// un agente partiva a leggere in qualunque cartella esistente.
  Future<String> _enqueueAgent(String prompt, String? rawProject) async {
    final projectPath = await _knownProject(rawProject);
    final file = spool.write(
      McpSpoolRequest(
        prompt: prompt,
        projectPath: projectPath,
        requestedAt: DateTime.now(),
        source: 'mcp',
      ),
    );
    // La differenza fra «parte ora» e «parte al prossimo avvio» cambia
    // cosa il client deve aspettarsi: va detta, non lasciata indovinare.
    final when = _appRunning()
        ? 'BrainiacPlus è aperto: lo raccoglie entro pochi secondi.'
        : 'BrainiacPlus è chiuso: la richiesta resta in attesa e parte al '
              'suo prossimo avvio.';
    return 'Richiesta depositata (${file.uri.pathSegments.last}).\n'
        'Gira in plan mode: indaga e propone, non modifica niente.\n'
        '$when\n'
        'Per l\'esito: agent_runs.';
  }

  // ---------------------------------------------------------------------
  // La struttura del codice (F7 spec §6, PR 7.6)

  /// [raw] quando è uno dei progetti di list_projects, risolto. La sandbox
  /// è nota agli strumenti della memoria, ma non è un progetto: ne
  /// contiene tanti.
  Future<String> _codeProject(String raw) async {
    final wanted = _canonical(raw);
    if (wanted != null) {
      for (final p in await _scan(projectRoots)) {
        if (_canonical(p.path) == wanted) return wanted;
      }
    }
    throw McpServerError(
      McpRpcCodes.invalidParams,
      '$raw non è un progetto di list_projects.',
    );
  }

  /// Lo stesso [CodeMapTool] dell'agente, con i confini del server: mai le
  /// dichiarazioni, mai i sottoalberi vietati (F7-SEC-03, F7-PROC-08).
  CodeMapTool _codeMapTool(String root) => CodeMapTool(
    root: root,
    access: _codeGraph,
    clock: () => _clock().toUtc(),
    // Un client esterno non ha fretta: una scansione grande ha 10 s.
    timeout: const Duration(seconds: 10),
    maxContextChars: codeMapContextChars,
    hiddenSubtrees: hiddenSubtrees,
    includeOutline: false,
  );

  /// I file che le esecuzioni hanno scritto, dalla memoria più recente;
  /// nessuno se non c'è o non si legge (agent_runs lo dice).
  Iterable<RunTouch> _runTouches() {
    final memory = newestRunMemory(runMemory);
    if (memory == null) return const [];
    try {
      return RunTouches.of(
        KnowledgeGraph.fromJson(
          jsonDecode(memory.file.readAsStringSync()) as Map<String, dynamic>,
        ),
      ).all;
    } catch (_) {
      return const [];
    }
  }

  Future<String> _codeMap(String rawProject, String? path) async {
    final root = await _codeProject(rawProject);
    final tool = _codeMapTool(root);
    final session = tool.session();
    final CodeMapAnswer answer;
    try {
      answer = await session.answer(path);
    } finally {
      session.close();
    }
    if (!answer.ok) {
      throw McpServerError(McpRpcCodes.invalidParams, answer.text);
    }
    if (answer.view != CodeMapView.overview) return answer.text;
    // La panoramica: il client non ha la mappa nel contesto, quindi tutto,
    // più ciò che all'agente non si dice (F7 spec §3.3). Il grafo è quello
    // appena letto, tenuto 30 s: nessuna seconda scansione.
    final text = _namingMemory(answer.text);
    final unimported = _notImported(tool.visible(await _codeGraph.read(root)));
    return unimported == null ? text : '$text\n$unimported';
  }

  static const _recentlyWritten = 'Recently written by agent runs:';

  /// L'intestazione di «Recently written» con la memoria letta e la sua
  /// età: con due memorie possibili, chi legge deve poter dire se è quella
  /// giusta (F7 spec §6).
  String _namingMemory(String text) {
    if (!text.contains('\n$_recentlyWritten')) return text;
    final memory = newestRunMemory(runMemory);
    if (memory == null) return text;
    final age = agoText(memory.modified.toUtc(), _clock().toUtc());
    return text.replaceFirst(
      '\n$_recentlyWritten',
      '\nRecently written by agent runs (memory ${memory.file.path}, '
          'written $age):',
    );
  }

  /// I file Dart di codice che nessun file della scansione importa: punti
  /// d'ingresso, file raggiunti in altro modo (generati, riflessione, un
  /// comando) o inutilizzati. Un limite inferiore di ciò che si usa, detto
  /// solo qui: all'agente mai (F7 spec §3.3, F7-Q11). Al più 8 nomi.
  static String? _notImported(SourceGraph graph) {
    if (!graph.readsImports) return null;
    final blast = BlastIndex.of(graph);
    final unimported = [
      for (var f = 0; f < graph.fileCount; f++)
        if (graph.kindOf(f) == SourceKind.code &&
            graph.files[f].endsWith('.dart') &&
            blast.importersOf(f).isEmpty)
          f,
    ];
    if (unimported.isEmpty) return null;
    const shown = 8;
    final items = <String>[];
    var unusual = 0;
    for (final f in unimported.take(shown)) {
      final name = safeName(graph.files[f]);
      if (name == unusualName) {
        unusual++;
      } else {
        items.add(name);
      }
    }
    if (unusual > 0) {
      items.add(unusual == 1 ? unusualName : '‹$unusual unusual names›');
    }
    if (unimported.length > shown) {
      items.add('+${unimported.length - shown} more');
    }
    return 'Not imported by any Dart file the scan read: ${items.join(', ')}';
  }

  /// Chi importa il file [path], entro [depth] import, per distanza e poi
  /// per path, al più [dependentsListed]; in testa diretti, entro [depth],
  /// transitivi e ciclo (F7 spec §6). Lo stesso perimetro di `code_map`.
  Future<String> _codeDependents(
    String rawProject,
    String path, {
    required int depth,
    required bool tests,
  }) async {
    if (depth < 1 || depth > 3) {
      throw const McpServerError(
        McpRpcCodes.invalidParams,
        'depth va da 1 a 3',
      );
    }
    final root = await _codeProject(rawProject);
    final tool = _codeMapTool(root);
    final input = codeMapPathOf(
      path,
      root: root,
      packageName: await tool.packageName(),
    );
    if (input.refusal case final refusal?) {
      throw McpServerError(McpRpcCodes.invalidParams, refusal);
    }
    final relative = input.relative;
    if (relative == null) {
      throw const McpServerError(
        McpRpcCodes.invalidParams,
        'code_dependents takes one file: code_map shows the whole project.',
      );
    }
    final name = viewName(relative);
    if (tool.hides(relative)) {
      throw McpServerError(
        McpRpcCodes.invalidParams,
        'Refused: "$name" is in a folder the code map does not show.',
      );
    }
    final graph = tool.visible(await _codeGraph.read(root));
    final file = graph.indexOf(relative);
    if (file == null) {
      throw McpServerError(McpRpcCodes.invalidParams, switch (await tool.disk
          .kindOf('$root/$relative')) {
        DiskKind.folder =>
          '"$name" is a folder: code_dependents takes one file '
              '(code_map "$name" lists its files).',
        DiskKind.file =>
          '"$name" is not a source file the scan reads: no import '
              'reaches it.',
        DiskKind.none => 'No file "$name" in this project.',
      });
    }

    final echo =
        'code_dependents $name (depth $depth'
        '${tests ? ', tests included' : ''}):';
    if (!relative.endsWith('.dart')) {
      return '$echo\n$name — imports are read only for Dart files: no '
          'dependents to list.';
    }
    final blast = BlastIndex.of(graph);
    final all = blast.dependents(file, depth: graph.fileCount, tests: tests);
    final within = [
      for (final found in all)
        if (found.$2 <= depth) found,
    ];
    final direct = within.where((found) => found.$2 == 1).length;
    final cycle = blast.radiusOf(file).cycleSize;
    String imports(int n) => n == 1 ? '$n import' : '$n imports';
    final lines = [
      echo,
      '$direct direct · ${within.length} within ${imports(depth)} · '
          '${all.length} transitive · '
          '${cycle > 1 ? 'in an import cycle of $cycle files' : 'no import cycle'}. '
          '${tests ? '' : 'Tests left out: include_tests adds them. '}'
          'Counts are lower bounds (only Dart imports are read).',
    ];
    if (within.isEmpty) {
      lines.add('No file imports it within ${imports(depth)}.');
    }
    var listed = 0;
    for (var d = 1; d <= depth && listed < dependentsListed; d++) {
      final level = [
        for (final (f, at) in within)
          if (at == d) f,
      ];
      if (level.isEmpty) continue;
      lines.add('at ${imports(d)} (${level.length}):');
      for (final f in level) {
        if (listed == dependentsListed) break;
        lines.add('  ${viewName(graph.files[f])}');
        listed++;
      }
    }
    if (within.length > listed) lines.add('…+${within.length - listed} more');
    return lines.join('\n');
  }

  Future<String> _backendStatus() async {
    final lines = <String>[];
    for (final entry in backends.entries) {
      final models = await _probe(entry.value);
      lines.add(
        models == null
            ? '- ${entry.key} (${entry.value}): non risponde'
            : '- ${entry.key} (${entry.value}): ${models.join(', ')}',
      );
    }
    return 'Backend AI locali:\n${lines.join('\n')}';
  }
}
