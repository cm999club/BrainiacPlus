import 'dart:convert';
import 'dart:io';

import '../../../core/services/device_link/device_link_server.dart';
import '../../../core/services/device_link/linked_device.dart';
import '../../ai_assistant/models/ai_message.dart';
import '../../ai_assistant/services/chat_history_store.dart';
import '../../ai_assistant/services/chat_sessions_store.dart';
import '../../ai_assistant/models/interaction.dart';
import '../../ai_assistant/services/project_identity_model.dart';
import '../../ai_assistant/services/project_identity_store.dart';
import '../../ai_assistant/services/project_skills_service.dart';
import 'phone_boxes.dart';
import 'phone_interactions.dart';
import 'phone_status.dart';
import 'phone_project_engine.dart';
import 'phone_project_hub.dart';
import '../../automation/services/automation_draft.dart';
import '../../automation/services/automation_origin.dart' show hidesCharacters;
import '../../dashboard/machine/machine_part.dart';
import '../../dashboard/machine/machine_snapshot.dart';
import '../../dashboard/services/workspace_scanner.dart';
import '../../../core/services/brand_apply/kit_review_rows.dart' show pngSize;
import '../../../core/services/logo_raster.dart';
import 'phone_brand.dart';

/// Un rifiuto dell'API del telefono. I [code] sono il vocabolario che il
/// telefono legge: `badProject`, `badSession`, `badText`, `unknownMethod`,
/// `busy`.
class PhoneApiError extends SessionRequestError {
  const PhoneApiError(super.code, super.reason);
}

const _defaultReadLimit = 50;
const _maxReadLimit = 200;

/// Un titolo di chat oltre questa lunghezza non è un titolo.
const maxPhoneChatTitle = 80;

/// Se dal telefono [by] si creano attività: un dispositivo ancora collegato
/// (null è uno che non c'è più), col collegamento nuovo (quello di prima non
/// apre sessioni e non ha l'interruttore nel pannello) e con «Può far lavorare
/// l'agente» acceso. Una regola sola per `automations.create` e per il
/// `canCreate` di `automations.list`: il telefono sa prima quello che la
/// creazione farà.
bool phoneMayCreateAutomations(LinkedDevice? by) =>
    by != null && !by.legacy && by.canRunAgent;

/// Chi può **mettere in pausa** un'attività dal telefono: ogni telefono
/// collegato col suo token. Fermare aggiunge cautela, non fa lavorare
/// nessuno: non chiede il permesso dell'agente. Riaccenderla resta del PC.
bool phoneMayPauseAutomations(LinkedDevice? by) => by != null && !by.legacy;

/// Chi può **cambiare il brand** di un progetto dal telefono: ogni telefono
/// collegato col suo token. Una regola sola per `project.brand.set` e il
/// `canEdit` di `project.brand`.
bool phoneMayEditBrand(LinkedDevice? by) => by != null && !by.legacy;

/// Chi può **far partire adesso** un'attività dal telefono: come crearla,
/// fa lavorare l'agente, quindi serve «Può far lavorare l'agente». Solo
/// un'attività già accesa sul PC (confermata, non in pausa): «Esegui ora»
/// anticipa il suo orario, non la accende. Una regola sola per
/// `automations.run` e il `canRun` di `automations.list`.
bool phoneMayRunAutomations(LinkedDevice? by) =>
    by != null && !by.legacy && by.canRunAgent;

/// Quello che il telefono può **leggere** del PC: progetti, chat, messaggi.
/// Pura sopra gli stessi store del PC e del server MCP, senza stato e senza
/// scritture.
///
/// I parametri vengono da fuori e si trattano come non fidati, come quelli
/// di un client MCP: il progetto è sempre uno di [projects] (o `null`, la
/// chat globale) e l'id di sessione è un id, mai un percorso.
class PhoneSessionApi {
  final Future<List<WorkspaceProject>> Function() projects;

  /// L'elenco di progetti per le letture che scorrono tutte le chat (lo stato
  /// della Home, ogni dieci secondi). Può essere un po' più vecchio di
  /// [projects]: un progetto appena creato compare subito in `projects.list`.
  final Future<List<WorkspaceProject>> Function()? recentProjects;
  final Future<Directory> Function() chatsDir;

  /// Lo stato di una parte della macchina (sola lettura): null se il PC non lo
  /// espone, e allora `machine.get` non c'è.
  final Future<MachineSnapshot> Function(MachinePart part)? machine;

  /// Le figure numeriche della parte (barre, dati, serie), dal PC; null se non
  /// le espone.
  final Map<String, Object?> Function(MachinePart part)? machineFigures;

  /// Le attività pianificate del PC (sola lettura); null se il PC non le espone.
  final Future<List<Map<String, Object?>>> Function()? automations;

  /// Salva una bozza creata dal telefono [by] e torna il suo id, o null se
  /// il PC non l'ha salvata. Null = non c'è modo di creare dal telefono.
  final Future<String?> Function(AutomationDraft draft, LinkedDevice by)?
  automationCreate;

  /// Mette in pausa l'attività [id]. `missing` se non c'è; `paused` se era
  /// accesa ed è ferma adesso o era già ferma; `failed` se il PC non l'ha
  /// scritta. Null = il telefono non può mettere in pausa.
  final Future<PhonePauseOutcome> Function(String id)? automationPause;

  /// Fa partire adesso l'attività [id], se è accesa. Null = il telefono non
  /// può farla partire.
  final Future<PhoneRunOutcome> Function(String id)? automationRun;

  /// Un nome o un'istruzione oltre questi limiti non sono una bozza sensata.
  static const _maxNameLength = 80;
  static const _maxInstructionLength = 8000;
  static const _maxScheduleLength = 120;

  /// Le skill di un progetto: `.brainiac/skills/*.md`, sola lettura.
  final ProjectSkillsService skills;

  /// L'identità del progetto (`.brainiac/identity.json`), sola lettura.
  final ProjectIdentityStore identityStore;

  /// Il brand del progetto per la pagina «Brand» del telefono.
  final PhoneBrand brand;

  /// Le domande e le approvazioni in attesa sul PC; null se il PC non le
  /// espone.
  final List<InteractionRequest> Function()? pendingInteractions;

  /// Se la chat sta rispondendo adesso (l'agente o il modello). Il PC lo sa
  /// solo per la chat che mostra: per le altre è sempre false.
  final bool Function(String? project, String sessionId)? isRunning;

  /// Lo stato per la Home: il Core, gli agenti, i servizi, gli errori. Il
  /// chiamante riceve gli errori di chat già letti e compone il resto.
  final Future<PhoneStatusInput> Function(List<PhoneErrorRow> chatErrors)?
  status;

  /// Il motore cloud di un progetto, in sola lettura (vedi
  /// [phoneProjectEngineJson]). Null se il PC non lo espone.
  final Map<String, Object?> Function(String projectPath)? projectEngine;

  /// Riepilogo, file e anteprime dell'Hub del progetto, in sola lettura.
  final PhoneProjectHub hub;

  /// Lo stato git della cartella (file cambiati, commit da mandare), come
  /// la card del progetto sul PC; null se il PC non lo espone.
  final Future<({int? changes, int? ahead})> Function(String projectPath)?
  gitFacts;

  /// Quante chat ricevono l'anteprima (leggerle costa: una lettura per chat).
  static const maxPreviewChats = 50;
  static const maxPreviewChars = 120;

  /// Risponde a una domanda in attesa (mai a un'approvazione: lo decide
  /// [answerFromPhone]).
  final void Function(String id, InteractionAnswer answer)? answerInteraction;

  /// Una descrizione di skill oltre questa lunghezza non è una descrizione.
  static const _maxSkillDescription = 200;

  /// Il corpo di una skill che arriva al telefono: oltre, si tronca e si dice.
  static const maxSkillBody = 8000;

  PhoneSessionApi({
    required this.projects,
    this.recentProjects,
    required this.chatsDir,
    this.machine,
    this.machineFigures,
    this.automations,
    this.automationCreate,
    this.automationPause,
    this.automationRun,
    this.skills = const ProjectSkillsService(),
    this.identityStore = const ProjectIdentityStore(),
    this.brand = const PhoneBrand(),
    this.pendingInteractions,
    this.isRunning,
    this.status,
    this.projectEngine,
    this.hub = const PhoneProjectHub(),
    this.gitFacts,
    this.answerInteraction,
  });

  Future<Map<String, Object?>> handle(
    String method,
    Map<String, Object?> params,
  ) async {
    switch (method) {
      case 'projects.list':
        return _projectsList();
      case 'chats.list':
        return _chatsList(await knownProject(params['project']));
      case 'chat.read':
        final project = await knownProject(params['project']);
        return _chatRead(project, params);
      case 'machine.get':
        return _machineGet(params);
      case 'automations.list':
        return _automationsList();
      // `automations.create` non passa da qui: serve sapere quale telefono
      // chiede ([createAutomation]).
      case 'skills.list':
        return _skillsList(await knownProject(params['project']));
      case 'skills.get':
        return _skillsGet(params);
      case 'status.get':
        return _statusGet();
      case 'project.engine':
        return _projectEngine(await knownProject(params['project']));
      case 'project.identity':
        return _projectIdentity(await knownProject(params['project']));
      case 'project.logo':
        return await _projectLogo(await knownProject(params['project']));
      case 'project.brand':
        return brand.read(await _realProject(params['project']));
      case 'project.brand.image':
        return brand.image(await _realProject(params['project']), params);
      // `project.brand.set` non passa da qui: serve sapere quale telefono
      // chiede ([setBrand]).
      case 'project.overview':
        return _projectOverview(await _realProject(params['project']));
      case 'project.files':
        return hub.list(await _realProject(params['project']), params['dir']);
      case 'project.file':
        return hub.preview(
          await _realProject(params['project']),
          params['path'],
        );
      case 'interactions.list':
        return _interactionsList();
      case 'interaction.answer':
        return _interactionAnswer(params);
      default:
        throw PhoneApiError(
          'unknownMethod',
          'Il computer non conosce «$method».',
        );
    }
  }

  /// `project.brand.set`: cambia il brand dal telefono [by]. È la persona
  /// che scrive, come nella pagina del PC, e nessun agente lavora: basta un
  /// telefono collegato col suo token ([phoneMayEditBrand]).
  Future<Map<String, Object?>> setBrand(
    Map<String, Object?> params, {
    required LinkedDevice? by,
  }) async {
    if (!phoneMayEditBrand(by)) {
      throw const PhoneApiError(
        'refused',
        'Questo telefono non è più collegato al computer.',
      );
    }
    return brand.write(await _realProject(params['project']), params);
  }

  /// `automations.create`: crea un'attività dal telefono [by]. Nasce **in
  /// pausa**: la accende chi è davanti al PC. La bozza passa dalle stesse
  /// regole della creazione sul PC (`AutomationDraft.validate`): un cron che
  /// non scatta mai non si salva. Nome e istruzione senza caratteri che non
  /// si vedono (`hidesCharacters`): il PC la conferma leggendoli.
  ///
  /// Solo da un telefono col permesso di far lavorare l'agente: accesa,
  /// l'attività fa lavorare l'agente da sola, con i suoi strumenti, e a
  /// permesso spento il pannello promette che dal telefono si conversa
  /// soltanto. [by] null è un telefono che non è più collegato. La regola è
  /// [phoneMayCreateAutomations].
  /// `automations.pause`: ferma un'attività dal telefono [by]. Solo la
  /// pausa: riaccenderla si fa sul PC, come confermare una nata dal
  /// telefono. Regola: [phoneMayPauseAutomations].
  Future<Map<String, Object?>> pauseAutomation(
    Map<String, Object?> params, {
    required LinkedDevice? by,
  }) async {
    final pause = automationPause;
    if (pause == null) {
      throw const PhoneApiError(
        'unknownMethod',
        'Il computer non conosce «automations.pause».',
      );
    }
    if (!phoneMayPauseAutomations(by)) {
      throw const PhoneApiError(
        'refused',
        'Questo telefono non è più collegato al computer.',
      );
    }
    final id = params['id'];
    if (id is! String || id.isEmpty || id.length > 200) {
      throw const PhoneApiError('gone', 'Questa attività non c\'è più.');
    }
    switch (await pause(id)) {
      case PhonePauseOutcome.missing:
        throw const PhoneApiError('gone', 'Questa attività non c\'è più.');
      case PhonePauseOutcome.failed:
        throw const PhoneApiError(
          'failed',
          'Il computer non è riuscito a fermare l\'attività.',
        );
      case PhonePauseOutcome.paused:
        return {'id': id, 'paused': true};
    }
  }

  /// `automations.run`: fa partire adesso un'attività accesa, dal telefono
  /// [by]. Una in pausa, o creata dal telefono e non ancora confermata, non
  /// parte: accenderla resta del PC. Regola: [phoneMayRunAutomations].
  Future<Map<String, Object?>> runAutomation(
    Map<String, Object?> params, {
    required LinkedDevice? by,
  }) async {
    final run = automationRun;
    if (run == null) {
      throw const PhoneApiError(
        'unknownMethod',
        'Il computer non conosce «automations.run».',
      );
    }
    if (!phoneMayRunAutomations(by)) {
      throw const PhoneApiError(
        'refused',
        'Da questo telefono le attività non partono: sul computer accendi '
            '«Può far lavorare l\'agente» per questo telefono.',
      );
    }
    final id = params['id'];
    if (id is! String || id.isEmpty || id.length > 200) {
      throw const PhoneApiError('gone', 'Questa attività non c\'è più.');
    }
    switch (await run(id)) {
      case PhoneRunOutcome.missing:
        throw const PhoneApiError('gone', 'Questa attività non c\'è più.');
      case PhoneRunOutcome.paused:
        throw const PhoneApiError(
          'paused',
          'È in pausa: accendila sul computer, poi falla partire.',
        );
      case PhoneRunOutcome.unconfirmed:
        throw const PhoneApiError(
          'unconfirmed',
          'Aspetta la conferma sul computer: prima di partire la deve vedere '
              'chi è davanti al PC.',
        );
      case PhoneRunOutcome.alreadyRunning:
        throw const PhoneApiError(
          'busy',
          'Sta già lavorando: aspetta che finisca.',
        );
      case PhoneRunOutcome.failed:
        throw const PhoneApiError(
          'failed',
          'Non è partita: il motivo è nello storico dell\'attività sul '
              'computer.',
        );
      case PhoneRunOutcome.started:
        return {'id': id, 'started': true};
    }
  }

  Future<Map<String, Object?>> createAutomation(
    Map<String, Object?> params, {
    required LinkedDevice? by,
  }) async {
    final create = automationCreate;
    if (create == null) {
      throw const PhoneApiError(
        'unknownMethod',
        'Il computer non conosce «automations.create».',
      );
    }
    if (by == null || !phoneMayCreateAutomations(by)) {
      throw const PhoneApiError(
        'refused',
        'Da questo telefono non si creano attività: «Può far lavorare '
            'l\'agente» è spento nel pannello del computer.',
      );
    }
    final name = params['name'];
    final instruction = params['instruction'];
    final schedule = params['schedule'];
    final draft = AutomationDraft(
      name: name is String ? name.trim() : '',
      instruction: instruction is String ? instruction.trim() : '',
      schedule: schedule is String ? schedule.trim() : '',
      isActive: false,
    );
    final problems = <String>[
      if (draft.name.isEmpty) 'Serve un nome.',
      if (draft.name.length > _maxNameLength)
        'Il nome è troppo lungo (massimo $_maxNameLength caratteri).',
      // Il PC la conferma leggendo nome e istruzione: un carattere che non
      // si vede, o che gira il testo, gli farebbe confermare un'altra cosa
      // da quella che l'agente riceve.
      if (hidesCharacters(draft.name))
        'Il nome contiene caratteri che non si vedono.',
      if (draft.instruction.isEmpty) 'Scrivi cosa deve fare l\'attività.',
      if (draft.instruction.length > _maxInstructionLength)
        'L\'istruzione è troppo lunga (massimo $_maxInstructionLength caratteri).',
      if (hidesCharacters(draft.instruction))
        'L\'istruzione contiene caratteri che non si vedono.',
      if (draft.schedule.length > _maxScheduleLength)
        'La pianificazione è troppo lunga (massimo $_maxScheduleLength caratteri).',
      // Il testo della pianificazione non torna nell'errore: si dice che non
      // si capisce, non lo si ripete per intero.
      ...draft.validate().map(
        (p) => draft.schedule.isEmpty ? p : p.replaceAll(draft.schedule, '…'),
      ),
    ];
    if (problems.isNotEmpty) {
      throw PhoneApiError('badDraft', problems.join(' '));
    }
    final id = await create(draft, by);
    if (id == null) {
      throw const PhoneApiError(
        'refused',
        'Il computer non ha salvato l\'attività.',
      );
    }
    return {'id': id, 'active': false};
  }

  /// Le attività pianificate: stato, prossima e ultima esecuzione, esiti.
  /// Solo lettura; un'attività senza id non è un'attività.
  Future<Map<String, Object?>> _automationsList() async {
    final read = automations;
    if (read == null) {
      throw const PhoneApiError(
        'unknownMethod',
        'Il computer non conosce «automations.list».',
      );
    }
    final rows = await read();
    return {
      'automations': [
        for (final r in rows)
          if ((r['id']?.toString() ?? '').isNotEmpty) r,
      ],
    };
  }

  /// Una parte della macchina come il pannello la mostra: titolo e sezioni di
  /// righe. Il parametro `part` è uno dei nomi di [MachinePart], non un testo
  /// libero.
  Future<Map<String, Object?>> _machineGet(Map<String, Object?> params) async {
    final read = machine;
    if (read == null) {
      throw const PhoneApiError(
        'unknownMethod',
        'Il computer non conosce «machine.get».',
      );
    }
    final name = params['part'];
    final part = MachinePart.values.where((p) => p.name == name).firstOrNull;
    if (part == null) {
      throw const PhoneApiError(
        'badPart',
        'Di quale parte della macchina? Processore, memoria, scheda grafica '
            'o disco.',
      );
    }
    final snapshot = await read(part);
    final figures = machineFigures?.call(part);
    return {
      'part': part.name,
      'title': snapshot.part.title,
      'takenAt': snapshot.takenAt.toUtc().toIso8601String(),
      'sections': [
        for (final s in snapshot.sections) {'title': s.title, 'lines': s.lines},
      ],
      'figures': ?figures,
    };
  }

  /// Il percorso **come lo conosce il PC** se è uno dei suoi progetti, `null`
  /// per la chat globale. Per uguaglianza con la scansione: mai per
  /// prefisso, mai `..`. Si restituisce il percorso della scansione, non
  /// quello ricevuto, così le chat sono quelle che il PC stesso apre.
  Future<String?> knownProject(Object? raw) async {
    if (raw == null) return null;
    if (raw is! String || raw.trim().isEmpty) {
      throw const PhoneApiError(
        'badProject',
        'Questo non è un progetto del computer.',
      );
    }
    for (final p in await projects()) {
      if (p.path == raw) return p.path;
    }
    throw const PhoneApiError(
      'badProject',
      'Questo non è un progetto del computer.',
    );
  }

  /// Un progetto vero (mai la chat libera), per l'Hub.
  Future<String> _realProject(Object? raw) async {
    final project = await knownProject(raw);
    if (project == null) {
      throw const PhoneApiError(
        'badProject',
        'Questo non è un progetto del computer.',
      );
    }
    return project;
  }

  /// `project.overview`: nome, tipo e descrizione dalla scansione; app
  /// creative collegate, cartelle, file recenti, skill e git dal disco.
  Future<Map<String, Object?>> _projectOverview(String project) async {
    final scanned = (await projects()).firstWhere((p) => p.path == project);
    ({int? changes, int? ahead})? git;
    try {
      git = await gitFacts?.call(project);
    } catch (_) {
      git = null;
    }
    return {
      'name': scanned.title,
      'kind': scanned.kind.name,
      if (scanned.description != null) 'description': scanned.description,
      ...hub.overview(project),
      'skills': skills
          .headsFor(project, readBytes: ProjectSkillsService.phoneReadBytesHead)
          .length,
      if (git != null && (git.changes != null || git.ahead != null))
        'git': {'changes': ?git.changes, 'ahead': ?git.ahead},
    };
  }

  /// L'id di sessione se è un id e non un percorso.
  String checkSessionId(Object? raw) {
    if (raw is! String || !isSafeChatSessionId(raw)) {
      throw const PhoneApiError('badSession', 'Chat non valida.');
    }
    return raw;
  }

  bool _hasLogo(String projectPath) {
    final path = identityStore.assetPath(projectPath, 'logo.png');
    return path != null &&
        FileSystemEntity.typeSync(path, followLinks: false) ==
            FileSystemEntityType.file;
  }

  Future<Map<String, Object?>> _projectsList() async => {
    'projects': [
      for (final p in await projects())
        {
          'path': p.path,
          'name': p.title,
          'kind': p.kind.name,
          // Cosa si sta creando, per un progetto nato dalla galleria.
          if (p.outcome != null) 'outcome': p.outcome!.id,
          if (p.description != null) 'description': p.description,
          // Il logo del progetto c'è? La miniatura si chiede a parte (project.logo).
          'logo': _hasLogo(p.path),
        },
    ],
  };

  Future<Map<String, Object?>> _chatsList(String? project) async {
    final index = await JsonFileChatSessionsStore(chatsDir, project).load();
    final dir = await chatsDir();
    final sorted = sortedByRecent(index.sessions);
    return {
      'activeId': index.activeId,
      'sessions': [
        for (final (i, s) in sorted.indexed)
          {
            ...sessionJson(s),
            if (i < maxPreviewChats)
              ...?(await _headOf(dir, project, s.id)).previewJson,
            'running': isRunning?.call(project, s.id) ?? false,
          },
      ],
    };
  }

  /// Anteprima e ultimo errore di una chat, da un'unica lettura del file di
  /// storia. Il file si rilegge solo se è cambiato (data di modifica e
  /// dimensione): le chiamate ripetute non decodificano le stesse chat.
  Future<_ChatHead> _headOf(
    Directory dir,
    String? project,
    String sessionId,
  ) async {
    final path =
        '${dir.path}/${chatHistoryFileName(project, sessionId: sessionId)}';
    final file = File(path);
    if (!file.existsSync()) return const _ChatHead();
    final stat = file.statSync();
    final cached = _headCache[path];
    if (cached != null &&
        cached.modified == stat.modified.millisecondsSinceEpoch &&
        cached.size == stat.size) {
      return cached.head;
    }
    final messages = await JsonFileChatHistoryStore(() async => file).load();
    final head = _ChatHead(
      preview: _firstLinePreview(messages),
      error: _lastError(messages, project, sessionId),
    );
    if (_headCache.length >= _maxHeadCache) _headCache.clear();
    _headCache[path] = (
      modified: stat.modified.millisecondsSinceEpoch,
      size: stat.size,
      head: head,
    );
    return head;
  }

  /// Le letture già fatte, per file: data di modifica, dimensione e risultato.
  final _headCache = <String, ({int modified, int size, _ChatHead head})>{};
  static const _maxHeadCache = 500;

  /// La prima riga non vuota dell'ultimo messaggio (l'anteprima), tagliata.
  /// Vuota o assente: null.
  static Map<String, Object?>? _firstLinePreview(List<AiMessage> messages) {
    if (messages.isEmpty) return null;
    final line = messages.last.content
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    if (line.isEmpty) return null;
    final cut = line.runes.length > maxPreviewChars
        ? String.fromCharCodes(line.runes.take(maxPreviewChars))
        : line;
    return {'preview': cut};
  }

  /// L'ultimo messaggio d'errore della chat, se c'è.
  static PhoneErrorRow? _lastError(
    List<AiMessage> messages,
    String? project,
    String sessionId,
  ) {
    // Solo se la chat finisce con un errore: un errore seguito da una risposta
    // riuscita è già risolto.
    if (messages.isEmpty || !messages.last.isError) return null;
    final m = messages.last;
    return PhoneErrorRow(
      at: m.timestamp,
      where: 'Chat',
      project: project,
      sessionId: sessionId,
      text: m.content,
    );
  }

  Future<Map<String, Object?>> _chatRead(
    String? project,
    Map<String, Object?> params,
  ) async {
    final sessionId = checkSessionId(params['sessionId']);
    final limit = _limitOf(params['limit']);
    final before = params['before'];

    final dir = await chatsDir();
    final all = await JsonFileChatHistoryStore(
      () async => File(
        '${dir.path}/${chatHistoryFileName(project, sessionId: sessionId)}',
      ),
    ).load();

    var end = all.length;
    if (before is String) {
      final at = all.indexWhere((m) => m.id == before);
      if (at >= 0) end = at;
    }
    final start = end > limit ? end - limit : 0;
    return {
      'messages': [for (final m in all.sublist(start, end)) messageJson(m)],
      'more': start > 0,
    };
  }

  /// Gli ultimi errori delle chat: per ogni progetto e per la chat libera, le
  /// 20 chat più recenti; l'ultimo messaggio d'errore di ciascuna, se c'è.
  Future<List<PhoneErrorRow>> _chatErrors() async {
    final dir = await chatsDir();
    final scopes = <String?>[
      null,
      for (final p in await (recentProjects ?? projects)()) p.path,
    ];
    final rows = <PhoneErrorRow>[];
    for (final project in scopes) {
      final index = await JsonFileChatSessionsStore(chatsDir, project).load();
      for (final s in sortedByRecent(index.sessions).take(maxErrorChats)) {
        final head = await _headOf(dir, project, s.id);
        final error = head.error;
        if (error != null) rows.add(error);
      }
    }
    return rows;
  }

  static const maxErrorChats = 20;

  /// `status.get`: senza il callback il PC non sa dire nulla di sé, e lo dice.
  Future<Map<String, Object?>> _statusGet() async {
    final read = status;
    if (read == null) {
      throw const PhoneApiError(
        'unknownMethod',
        'Il computer non conosce «status.get».',
      );
    }
    final input = await read(await _chatErrors());
    return phoneStatusJson(input);
  }

  /// Le domande e le approvazioni in attesa, di tutte le chat: il telefono
  /// filtra quella che segue.
  Map<String, Object?> _interactionsList() {
    final read = pendingInteractions;
    if (read == null) {
      throw const PhoneApiError(
        'unknownMethod',
        'Il computer non conosce «interactions.list».',
      );
    }
    return {
      'interactions': [for (final r in read()) interactionJson(r)],
    };
  }

  /// Una risposta a una domanda in attesa, validata contro la domanda. Id
  /// sconosciuto o non più in attesa: `gone`.
  Map<String, Object?> _interactionAnswer(Map<String, Object?> params) {
    final pending = pendingInteractions;
    final answer = answerInteraction;
    if (pending == null || answer == null) {
      throw const PhoneApiError(
        'unknownMethod',
        'Il computer non conosce «interaction.answer».',
      );
    }
    final id = params['id'];
    final request = id is String
        ? pending().where((r) => r.id == id).firstOrNull
        : null;
    if (request == null) {
      throw const PhoneApiError(
        'gone',
        'Questa domanda non aspetta più una risposta.',
      );
    }
    answer(
      request.id,
      answerFromPhone(
        request,
        params['choices'],
        params['texts'],
        rawApprove: params['approve'],
        rawSkipped: params['skipped'],
      ),
    );
    return {'id': request.id, 'answered': true};
  }

  /// L'identità del progetto, come la mostra il telefono: nomi, colori, font e
  /// se ci sono i file del logo. I byte del logo non passano. Chat libera e
  /// progetto senza identità: `identity` null.
  Map<String, Object?> _projectIdentity(String? project) {
    final id = project == null ? null : identityStore.load(project);
    return {'identity': id == null ? null : identityJson(id)};
  }

  /// Il motore del progetto. La chat libera non ha un motore di progetto.
  Map<String, Object?> _projectEngine(String? project) {
    final read = projectEngine;
    if (read == null) {
      throw const PhoneApiError(
        'unknownMethod',
        'Il computer non conosce «project.engine».',
      );
    }
    return {'engine': project == null ? null : read(project)};
  }

  /// La miniatura del logo PNG del progetto, in base64, per la vista identità.
  ///
  /// Il file del PC può essere grande (fino a 4 MiB, 2048 px): non si manda com'è.
  /// Si controlla l'intestazione prima di decodificare (firma, IHDR, zero,
  /// pixel dichiarati), poi si ricodifica a [maxLogoSide] di lato con lo stesso
  /// raster del pannello Identità ([LogoRaster]). Il file viene dal percorso
  /// fisso dello store, mai un link. Un fallimento in qualunque passo è
  /// `logo: null`, mai un'eccezione verso il telefono.
  Future<Map<String, Object?>> _projectLogo(String? project) async {
    final path = project == null
        ? null
        : identityStore.assetPath(project, 'logo.png');
    if (path == null ||
        FileSystemEntity.typeSync(path, followLinks: false) !=
            FileSystemEntityType.file) {
      return {'logo': null};
    }
    final file = File(path);
    if (file.lengthSync() > LogoRaster.maxInputBytes) {
      return {'logo': null, 'tooLarge': true};
    }
    final bytes = file.readAsBytesSync();
    final declared = pngSize(bytes);
    if (declared == null) return {'logo': null};
    if (declared.width * declared.height > LogoRaster.defaultMaxPixels) {
      return {'logo': null, 'tooLarge': true};
    }
    final mini = await LogoRaster.decode(bytes, maxSide: maxLogoSide);
    if (mini == null) return {'logo': null};
    if (mini.png.length > maxLogoBytes) {
      return {'logo': null, 'tooLarge': true};
    }
    return {
      'logo': {
        'contentType': 'image/png',
        'width': mini.width,
        'height': mini.height,
        'base64': base64Encode(mini.png),
      },
    };
  }

  /// Il lato più lungo della miniatura che il telefono riceve.
  static const maxLogoSide = 256;

  /// Il tetto della miniatura in byte.
  static const maxLogoBytes = 128 * 1024;

  /// Le skill del progetto: nome e prima riga. Il corpo non sta qui: arriva
  /// solo quando la persona sceglie «Usa» ([_skillsGet]). La chat globale non
  /// ha skill.
  Future<Map<String, Object?>> _skillsList(String? project) async {
    if (project == null) return {'skills': <Object?>[]};
    return {
      'skills': [
        for (final s in skills.headsFor(
          project,
          readBytes: ProjectSkillsService.phoneReadBytesHead,
        ))
          {'name': s.name, 'description': _firstLine(s.head)},
      ],
    };
  }

  /// Il corpo di una skill, per «Usa». Il nome è uno slug: un nome che non
  /// trova il file, o che cerca un percorso, è `unknownSkill`.
  Future<Map<String, Object?>> _skillsGet(Map<String, Object?> params) async {
    final project = await knownProject(params['project']);
    final name = params['name'];
    // Il nome è quello della lista (il file, non uno slug): se la lista lo
    // mostra, «Usa» lo trova. Un nome che non è nella lista non si apre.
    final head = project == null || name is! String
        ? null
        : skills.headNamed(project, name);
    if (head == null) {
      throw const PhoneApiError(
        'unknownSkill',
        'Il computer non ha questa skill.',
      );
    }
    final cut = head.head.length > maxSkillBody;
    return {
      'name': head.name,
      'content': cut ? head.head.substring(0, maxSkillBody) : head.head,
      'truncated': cut || head.truncated,
    };
  }

  /// La prima riga non vuota, senza il cancelletto del titolo Markdown.
  String _firstLine(String text) {
    final line = text
        .split('\n')
        .map((l) => l.trim().replaceFirst(RegExp(r'^#+\s*'), ''))
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    return line.length > _maxSkillDescription
        ? line.substring(0, _maxSkillDescription)
        : line;
  }

  static int _limitOf(Object? raw) {
    final n = switch (raw) {
      int i => i,
      num d => d.toInt(),
      _ => _defaultReadLimit,
    };
    return n.clamp(1, _maxReadLimit);
  }
}

/// Una conversazione come la legge il telefono.
Map<String, Object?> sessionJson(ChatSessionMeta s) => {
  'id': s.id,
  'title': s.title,
  'createdAt': s.createdAt.toUtc().toIso8601String(),
  'updatedAt': s.lastActivity.toUtc().toIso8601String(),
};

/// Un messaggio come lo legge il telefono: solo ciò che si mostra, mai il
/// ragionamento privato del modello né i percorsi dei file. Un passo porta
/// ciò che serve ai suoi box (`phone_boxes.dart`), una domanda la risposta
/// che ha avuto.
Map<String, Object?> messageJson(AiMessage m) => {
  'id': m.id,
  'role': m.role,
  'content': m.content,
  'at': m.timestamp.toUtc().toIso8601String(),
  if (m.isError) 'error': true,
  'run': ?messageRunPart(m),
  'ms': ?m.stats?.totalMs,
  'args': ?messageArgsJson(m),
  'boxes': ?messageBoxesJson(m),
  if (m.interaction case final r?) 'interaction': interactionRecordJson(r),
};

/// Che parte ha un messaggio in una run dell'agente, con le stesse regole
/// della chat del computer (`groupChat`): `step` un passo, `note` una riga
/// fra due passi, `report` il resoconto che la chiude, `question` una domanda
/// con la sua risposta, `added` un messaggio scritto mentre lavorava. Null per
/// un messaggio normale. Così il telefono mostra una run come una risposta
/// sola, coi passaggi chiusi, e non una bolla per ogni comando.
String? messageRunPart(AiMessage m) {
  if (m.isMidRun) return 'added';
  if (m.role != 'assistant') return null;
  if (m.interaction != null) return 'question';
  if (m.task != null) return 'report';
  if (m.isError) return null;
  if (m.agentId == 'action') return 'step';
  if (m.agentId == 'coordinator' && m.intent == 'action') return 'note';
  return null;
}

/// Un'identità come la legge il telefono: testo e colori, mai i file.
Map<String, Object?> identityJson(ProjectIdentity id) => {
  'name': id.name,
  'tagline': id.tagline,
  'primary': id.primary.hex,
  'secondary': ?id.secondary?.hex,
  'accent': ?id.accent?.hex,
  'schemes': id.schemes.name,
  'colors': {
    'background': _pairJson(id.background),
    'surface': _pairJson(id.surface),
    'text': _pairJson(id.text),
  },
  'fonts': {
    'display': ?id.fonts.display,
    'body': ?id.fonts.body,
    'mono': ?id.fonts.mono,
  },
  'logo': {'png': id.logo?.png != null, 'svg': id.logo?.svg != null},
};

Map<String, Object?> _pairJson(SchemePair p) => {
  'light': p.light.hex,
  'dark': p.dark.hex,
};

/// Quello che il telefono legge di una chat senza aprirla: anteprima e ultimo
/// errore. Entrambi possono mancare.
class _ChatHead {
  final Map<String, Object?>? preview;
  final PhoneErrorRow? error;

  const _ChatHead({this.preview, this.error});

  Map<String, Object?>? get previewJson => preview;
}

/// Com'è andata una pausa chiesta dal telefono.
enum PhonePauseOutcome { paused, missing, failed }

/// Com'è andato «Esegui ora» di un'attività dal telefono.
enum PhoneRunOutcome {
  started,
  missing,
  paused,
  unconfirmed,
  alreadyRunning,
  failed,
}
