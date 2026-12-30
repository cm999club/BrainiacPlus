import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../core/web_images/image_credits.dart' show kImageCreditsPath;

import '../../terminal/services/command_guard.dart';
import '../services/instagram_tool.dart' show InstagramAsk;

import 'agent_tool_call.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// What kind of work a step is.
///
/// Borrowed from TimmyKB's capability classes. The point is not taxonomy for
/// its own sake: it lets a run declare "read and write files here, and
/// nothing else" — no shell, no network — and have that enforced instead of
/// hoped for. An unattended run on a cron is exactly where that matters.
enum CapabilityClass {
  /// Reads state without changing anything.
  retrieval,

  /// Writes files inside the workspace.
  fileMutation,

  /// Runs commands. The widest capability there is: a shell can do
  /// everything the other classes do, and more.
  shellExecution,

  /// Reaches the network.
  network,

  /// Talks to an MCP server — a third party, with its own trust decision.
  externalTool,

  /// Bookkeeping: status, done, remembering a fact.
  bookkeeping,

  /// Esce dal proprio account: sudo/pkexec/doas nel comando. In una run
  /// presidiata il dialogo di polkit è la conferma; in una non presidiata
  /// nessuno può rispondere, quindi si rifiuta prima di partire.
  privilegedAction,

  /// Esce dalla macchina verso un terzo, a nome dell'utente: `git push`,
  /// la creazione di un repo o di una PR (spec 2026-11-05 §4.4). Diversa da
  /// [network], che legge: il suo effetto è pubblico, resta, e «Annulla»
  /// non lo toglie. Presidiata chiede conferma; non presidiata si rifiuta.
  publication,

  /// Cambia lo stato dell'applicazione stessa — oggi: crea automazioni
  /// pianificate. Classe a sé e non «annotazione», perché il suo effetto
  /// sopravvive alla run e si ripete da solo: è l'unica capacità che
  /// produce lavoro futuro non presidiato.
  appStateMutation;

  String get label => switch (this) {
    CapabilityClass.retrieval => 'lettura',
    CapabilityClass.fileMutation => 'scrittura file',
    CapabilityClass.shellExecution => 'esecuzione comandi',
    CapabilityClass.network => 'rete',
    CapabilityClass.externalTool => 'strumento esterno',
    CapabilityClass.bookkeeping => 'annotazione',
    CapabilityClass.appStateMutation => 'modifica dell\'app',
    CapabilityClass.privilegedAction => 'azione privilegiata',
    CapabilityClass.publication => 'pubblicazione',
  };
}

/// La capacità che UNA chiamata esercita: come [capabilityOf], ma `run`
/// viene classificato dal comando. «pkexec apt install» non è una semplice
/// esecuzione — è l'escalation che CommandGuard, per scelta, non segnala.
CapabilityClass capabilityOfCall(AgentToolCall call) {
  if (call.tool == ToolType.run && escalatesPrivilege(call.command ?? '')) {
    return CapabilityClass.privilegedAction;
  }
  // Un `git push` scritto a mano passa dalla stessa porta del tool github.
  if (call.tool == ToolType.run && publishesOutward(call.command ?? '')) {
    return CapabilityClass.publication;
  }
  // `apps list` guarda soltanto cosa c'è installato; aprire una finestra
  // resta modifica dell'app.
  if (call.tool == ToolType.apps &&
      const {'list', 'tools'}.contains(call.action?.trim().toLowerCase())) {
    return CapabilityClass.retrieval;
  }
  // Info, elenco e lettura del telefono guardano soltanto; scriverci è una
  // modifica di file (sul telefono).
  if (call.tool == ToolType.phone &&
      const {
        'info',
        'list',
        'read',
      }.contains(call.action?.trim().toLowerCase())) {
    return CapabilityClass.retrieval;
  }
  // Guardare finestre e accessibilità non cambia niente.
  if (call.tool == ToolType.computer &&
      call.action?.trim().toLowerCase() == 'look') {
    return CapabilityClass.retrieval;
  }
  // `threads list` guarda soltanto; aprire e scrivere mettono in coda.
  if (call.tool == ToolType.threads &&
      call.action?.trim().toLowerCase() == 'list') {
    return CapabilityClass.retrieval;
  }
  // Le letture di WhatsApp guardano soltanto; una bozza aspetta la persona.
  if (call.tool == ToolType.whatsapp) {
    final a = call.action?.trim().toLowerCase();
    if (const {'chats', 'unread', 'read'}.contains(a)) {
      return CapabilityClass.retrieval;
    }
    if (a == 'draft') return CapabilityClass.bookkeeping;
  }
  // Leggere i propri profili e controllare un video non pubblica niente.
  if (call.tool == ToolType.instagram &&
      InstagramAsk.readActions.contains(call.action?.trim().toLowerCase())) {
    return CapabilityClass.retrieval;
  }
  // Cercare e controllare immagini legge il web; togliere il segno «bozza»
  // cambia solo il registro. Salvarle scrive file, come [capabilityOf].
  if (call.tool == ToolType.images) {
    final a = call.action?.trim().toLowerCase();
    if (kImagesReadActions.contains(a)) return CapabilityClass.network;
    if (a == 'clear') return CapabilityClass.bookkeeping;
  }
  // `github status` guarda soltanto; publish e push pubblicano.
  if (call.tool == ToolType.github &&
      call.action?.trim().toLowerCase() == 'status') {
    return CapabilityClass.retrieval;
  }
  return capabilityOf(call.tool);
}

/// Le azioni di `images` che non scrivono niente.
const kImagesReadActions = {'search', 'page', 'check'};

/// The capability a tool exercises. Total by construction: a new tool must
/// be classified here before the policy layer can reason about it.
CapabilityClass capabilityOf(ToolType tool) => switch (tool) {
  ToolType.readFile ||
  ToolType.grep ||
  ToolType.listDir ||
  ToolType.codeMap => CapabilityClass.retrieval,
  ToolType.search => CapabilityClass.retrieval,
  // Legge un catalogo già in memoria: non parla con nessun server.
  ToolType.mcpSearch => CapabilityClass.retrieval,
  ToolType.writeFile ||
  ToolType.editFile ||
  // Immagini e video finiscono in `path`, un file del progetto.
  ToolType.generate ||
  ToolType.images => CapabilityClass.fileMutation,
  ToolType.run => CapabilityClass.shellExecution,
  ToolType.verify => CapabilityClass.shellExecution,
  ToolType.fetch => CapabilityClass.network,
  // In fase 1 legge pagine come fetch; clic e invii arriveranno con le loro
  // classi (spec 2026-11-18 §4).
  ToolType.browser => CapabilityClass.network,
  // Uno script MCP è un modo di usare MCP: ogni sua chiamata ripassa dal
  // perimetro come `mcp`.
  ToolType.mcp || ToolType.mcpScript => CapabilityClass.externalTool,
  ToolType.remember => CapabilityClass.bookkeeping,
  // Una proposta non cambia niente finché la persona non la accetta.
  ToolType.proposeUpdate => CapabilityClass.bookkeeping,
  ToolType.status => CapabilityClass.bookkeeping,
  ToolType.schedule => CapabilityClass.appStateMutation,
  // list è una lettura, ma open/create cambiano lo stato dell'app: si
  // classifica il tool per la sua azione più ampia.
  ToolType.projects => CapabilityClass.appStateMutation,
  ToolType.package => CapabilityClass.privilegedAction,
  // Apre finestre sullo schermo: solo con qualcuno davanti. `list` è
  // rifinito in lettura da capabilityOfCall.
  ToolType.apps => CapabilityClass.appStateMutation,
  // Chiedere non cambia niente: la risposta torna al modello.
  ToolType.ask => CapabilityClass.bookkeeping,
  // Leggere una skill è una lettura, anche `server:prompt`: prompts/get
  // non esegue nessuno strumento del server.
  ToolType.skill => CapabilityClass.retrieval,
  // Il tool classificato per la sua azione più ampia (write); le letture
  // si rifiniscono in capabilityOfCall.
  ToolType.phone => CapabilityClass.fileMutation,
  // Per l'azione più ampia (publish, push); status si rifinisce sopra.
  ToolType.github => CapabilityClass.publication,
  // Aprire un thread mette in coda un lavoro: stato dell'app, come
  // `schedule`. `list` si rifinisce in lettura sopra.
  ToolType.threads => CapabilityClass.appStateMutation,
  // Legge la stanza o mette da parte una proposta: niente cambia finché
  // la persona non la accetta, come `propose_update`.
  ToolType.room => CapabilityClass.bookkeeping,
  // Per l'azione più ampia (send: un messaggio esce a un'altra persona);
  // le letture e le bozze si rifiniscono in capabilityOfCall.
  ToolType.whatsapp => CapabilityClass.publication,
  // Per l'azione più ampia (publish: un reel o una storia che vedono
  // tutti); le letture si rifiniscono in capabilityOfCall.
  ToolType.instagram => CapabilityClass.publication,
  // Legge siti sul web come `fetch`; niente resta nel progetto.
  ToolType.seo => CapabilityClass.network,
  // Comandi diretti sul sistema, mouse e tastiera: la capacità più ampia.
  // `look` si rifinisce in lettura in capabilityOfCall.
  ToolType.computer => CapabilityClass.shellExecution,
  ToolType.done => CapabilityClass.bookkeeping,
  ToolType.unknown => CapabilityClass.bookkeeping,
};

/// Whether finishing without changing anything is acceptable.
enum NoOpPolicy {
  /// Fine — the task may genuinely have had nothing to do.
  allowed,

  /// Permitted, but the run is marked so it can be looked at.
  allowedWithConditions,

  /// A run that changes nothing has failed at its job.
  blocked,
}

/// The verdict on one attempted tool call.
class PolicyDecision {
  final bool allowed;

  /// Why it was refused, phrased for the model: it is fed straight back as a
  /// failed tool result, so it has to say what to do instead.
  final String? reason;

  const PolicyDecision.allow() : allowed = true, reason = null;
  const PolicyDecision.deny(String this.reason) : allowed = false;
}

/// The declared mandate for one run.
///
/// The idea taken from TimmyKB: an agent's perimeter should be *data*, not a
/// convention in a prompt. Declared, it can be checked before each action —
/// which turns "the agent touched something outside its scope" from a thing
/// you discover afterwards into a thing that cannot happen.
class ExecutionPolicy {
  /// Directories the run may write into. Empty means "nowhere".
  final List<String> allowedPaths;

  /// Carved out of [allowedPaths]. Wins over it: a forbidden subtree stays
  /// forbidden even when its parent is allowed.
  final List<String> forbiddenPaths;

  final Set<CapabilityClass> allowedCapabilities;

  final NoOpPolicy noOp;

  /// Paths that must exist when the run ends, relative to the workspace.
  /// Checked against the disk, not against the agent's account of itself.
  final List<String> expectedDeliverables;

  /// Commands that must have run, and passed, before the run counts as
  /// delivered — the project's QA gate, declared per run.
  final List<String> requiredQa;

  /// Human-readable conditions under which the run must stop rather than
  /// improvise. Carried into the prompt, not enforced mechanically.
  final List<String> stopConditions;

  /// The only tools this run may call, or null for every tool its
  /// [allowedCapabilities] allow. `done` is always allowed: a run must be
  /// able to end. Set by [narrowedTo] for a project subagent.
  final Set<ToolType>? allowedTools;

  const ExecutionPolicy({
    this.allowedPaths = const [],
    this.forbiddenPaths = const [],
    this.allowedCapabilities = const {
      CapabilityClass.retrieval,
      CapabilityClass.fileMutation,
      CapabilityClass.shellExecution,
      CapabilityClass.network,
      CapabilityClass.externalTool,
      CapabilityClass.bookkeeping,
      // Senza questa riga il tool `schedule` era rifiutato dal perimetro in
      // OGNI percorso di produzione: forProject e readOnly ereditano questo
      // set, e capabilityOf(schedule) restituisce appStateMutation. Il
      // catalogo prometteva uno strumento che la run non poteva usare.
      CapabilityClass.appStateMutation,
      // Nel default (run presidiate): c'è un umano davanti al dialogo di
      // polkit. La policy non presidiata lo toglie, esplicitamente.
      CapabilityClass.privilegedAction,
      // Come il privilegio: presidiata, la conferma è la porta.
      CapabilityClass.publication,
    },
    this.noOp = NoOpPolicy.allowedWithConditions,
    this.expectedDeliverables = const [],
    this.requiredQa = const [],
    this.stopConditions = const [],
    this.allowedTools,
  });

  /// This mandate for one project subagent (spec 2026-10-20): it writes
  /// only in those of [writePaths] that lie inside [allowedPaths], and calls
  /// only those of [tools] this mandate allows. Capabilities, forbidden
  /// paths, deliverables and QA stay as they are: narrowing never widens a
  /// run and never drops a duty. Null keeps that part unchanged.
  ///
  /// [writePaths] are absolute (the caller resolves them against the
  /// workspace): a relative one would resolve against the process's working
  /// directory, so it is dropped, like one outside the perimeter. An empty
  /// result means the subagent writes nowhere.
  ExecutionPolicy narrowedTo({
    Iterable<String>? writePaths,
    Set<ToolType>? tools,
  }) {
    final paths = writePaths == null
        ? allowedPaths
        : [
            for (final w in writePaths)
              if (p.isAbsolute(w) &&
                  allowedPaths.any(
                    (a) => isInside(p.normalize(p.absolute(a)), p.normalize(w)),
                  ))
                p.normalize(w),
          ];
    final current = allowedTools;
    final narrowed = tools == null
        ? current
        : current == null
        ? Set<ToolType>.unmodifiable(tools)
        : Set<ToolType>.unmodifiable(tools.intersection(current));
    return ExecutionPolicy(
      allowedPaths: List.unmodifiable(paths),
      forbiddenPaths: forbiddenPaths,
      allowedCapabilities: allowedCapabilities,
      noOp: noOp,
      expectedDeliverables: expectedDeliverables,
      requiredQa: requiredQa,
      stopConditions: stopConditions,
      allowedTools: narrowed,
    );
  }

  /// Subtrees no run may write into, whatever else it is allowed, and that
  /// nothing else (a creative app, the MCP code map) is handed either.
  ///
  /// This is the project's own forbidden-paths rule, which until now lived
  /// only as prose in CLAUDE.md and was enforced by whoever happened to be
  /// reading it. Secrets must not be rewritten by an agent, and build output
  /// is not source. The identity is not here: it is write-banned only, see
  /// [writeForbidden]. Nor is `.env`: agents always see and edit the .env
  /// files (the user's decision of 2026-11-21); the cloud engines' keys
  /// never reach the model, the executor's scrubber hides them.
  static const alwaysForbidden = [
    '.git',
    'secrets',
    'build',
    'dist',
    'out',
    'target',
    'node_modules',
    '.dart_tool',
    // The project's manifest decides what «Avvia» and the QA gate run: an
    // agent rewriting it could change both.
    '.brainiac/project.json',
    agentsPath,
    ..._closedContextPaths,
  ];

  /// The project's subagents (spec 2026-10-20): each file is a mandate — its
  /// folders, its tools, its model. Only the person writes them, from the
  /// Sottoagenti panel: a run that could rewrite one could widen its own
  /// perimeter for the run after.
  static const agentsPath = '.brainiac/agents';

  /// What a run's mandate carves out of [allowedPaths]: [alwaysForbidden]
  /// plus the [identityPaths], which an agent may read — and a creative app
  /// may be handed, the logo being the point — but never write.
  static const writeForbidden = [
    ...alwaysForbidden,
    ...identityPaths,
    craftLinkPath,
    // Da dove viene ogni immagine presa dal web: lo scrive solo lo
    // strumento `images`, o una bozza si potrebbe dire libera da sé.
    kImageCreditsPath,
  ];

  /// Which ArtCraft apps the project uses (spec 2026-11-05, D6): written by
  /// the «App creative» card and the attended `apps link`, never by a run
  /// by hand — a background run must not change what the next run carries.
  static const craftLinkPath = '.brainiac/craft.json';

  /// The plan. It is a context file like the others, with one exception the
  /// build brief needs: an `edit_file` that only ticks finished steps
  /// ([isPlanTick]) is allowed.
  static const planPath = '.brainiac/plan.md';

  /// The project's own words about itself and what hangs off them: rules,
  /// description, plan, skills, identity, the proposals waiting for review
  /// and the source registry. They change only when the person accepts a
  /// proposal; the agent proposes with `propose_update` and never writes
  /// them (but may tick plan steps, see [planPath]). The project's memory
  /// (`.brainiac/memory.md`) is not here: `remember` keeps writing it.
  static const contextPaths = [..._closedContextPaths, ...identityPaths];

  /// The brand identity and its logo files: the Identità panel writes them,
  /// the agent proposes (`propose_update field=identity`). The folder takes
  /// every file under it — the logo, in either format. Write-banned only: the
  /// agent reads the logo, and a creative app can be given it.
  static const identityPaths = [
    '.brainiac/identity.json',
    '.brainiac/identity',
  ];

  /// The context files that are also closed to everything but the app itself
  /// (file forwarding, the MCP code map): [contextPaths] but for the
  /// [identityPaths].
  static const _closedContextPaths = [
    '.brainiac/rules.md',
    '.brainiac/description.md',
    planPath,
    '.brainiac/skills',
    '.brainiac/proposals',
    '.brainiac/sources.json',
    '.brainiac/research.json',
  ];

  /// The default mandate for a run scoped to a project: write inside the
  /// project, nowhere else, minus the subtrees above.
  /// [attended] è OBBLIGATORIO e senza default di proposito: un nuovo
  /// percorso di esecuzione deve DECIDERE se c'è un umano davanti — un
  /// default gentile qui è esattamente il meccanismo con cui una capacità
  /// finisce concessa senza che nessuno l'abbia scelto.
  ///
  /// Non presidiata = niente escalation di privilegio (nessuno può
  /// rispondere al dialogo di polkit), niente pubblicazioni (nessuno può
  /// confermarle) e niente modifiche allo stato
  /// dell'app (già rifiutate dai collaboratori null: qui è la seconda
  /// serratura, con lo stesso messaggio di perimetro).
  ///
  /// [reachable]: nessuno davanti, ma la run ha chi chiama la persona — le
  /// sue conferme sono card sul Core e in chat, e aspettano (spec
  /// 2026-12-30-background-connector-approvals). Allora può pubblicare,
  /// perché ogni pubblicazione passa da una card o dall'ordine scritto della
  /// persona; privilegi e stato dell'app restano fuori.
  factory ExecutionPolicy.forProject(
    String projectPath, {
    required bool attended,
    bool reachable = false,
    List<String> requiredQa = const [],
  }) => ExecutionPolicy(
    requiredQa: requiredQa,
    allowedPaths: [projectPath],
    forbiddenPaths: [
      for (final name in writeForbidden) p.join(projectPath, name),
    ],
    allowedCapabilities: attended
        ? const {
            CapabilityClass.retrieval,
            CapabilityClass.fileMutation,
            CapabilityClass.shellExecution,
            CapabilityClass.network,
            CapabilityClass.externalTool,
            CapabilityClass.bookkeeping,
            CapabilityClass.appStateMutation,
            CapabilityClass.privilegedAction,
            CapabilityClass.publication,
          }
        : {
            CapabilityClass.retrieval,
            CapabilityClass.fileMutation,
            CapabilityClass.shellExecution,
            CapabilityClass.network,
            CapabilityClass.externalTool,
            CapabilityClass.bookkeeping,
            if (reachable) CapabilityClass.publication,
          },
  );

  /// A run with no project: it may read and note things, but not write, run
  /// commands or reach the network. Doing nothing is fine here.
  factory ExecutionPolicy.readOnly() => const ExecutionPolicy(
    allowedCapabilities: {
      CapabilityClass.retrieval,
      CapabilityClass.bookkeeping,
    },
    noOp: NoOpPolicy.allowed,
  );

  /// Checks one call against this mandate.
  ///
  /// [workspaceRoot] resolves relative paths — the model writes
  /// `lib/foo.dart`, and where that lands is not its decision to make.
  /// [sandbox]: the run works in the sandbox, so a refusal for a context
  /// file must not point at `propose_update`, a tool it does not have.
  PolicyDecision check(
    AgentToolCall call, {
    required String workspaceRoot,
    bool sandbox = false,
  }) {
    final tools = allowedTools;
    // Lo script e la ricerca sono modi di usare MCP: un agente che ha `mcp`
    // li ha entrambi, e ogni chiamata dello script ripassa da qui come `mcp`.
    final asked =
        call.tool == ToolType.mcpScript || call.tool == ToolType.mcpSearch
        ? ToolType.mcp
        : call.tool;
    if (tools != null && call.tool != ToolType.done && !tools.contains(asked)) {
      final usable = [
        for (final t in ToolType.values)
          if (tools.contains(t)) AgentToolCall.nameOf(t),
        'done',
      ];
      return PolicyDecision.deny(
        'Questo agente non ha lo strumento «${AgentToolCall.nameOf(call.tool)}». '
        'Usa solo: ${usable.join(', ')}.',
      );
    }

    final capability = capabilityOfCall(call);
    if (!allowedCapabilities.contains(capability)) {
      return PolicyDecision.deny(
        'Questa run non ha il permesso «${capability.label}». '
        'Usa solo: ${allowedCapabilities.map((c) => c.label).join(', ')}.',
      );
    }

    if (capability != CapabilityClass.fileMutation) {
      return const PolicyDecision.allow();
    }

    // The very path the executor writes (it trims too): checking the raw
    // string let «.brainiac/rules.md\n» walk past every forbidden path.
    final writeTarget = writeTargetOf(call);
    final target = writeTarget.path;
    if (target == null) {
      return PolicyDecision.deny(
        writeTarget.refusal ??
            'Scrittura senza percorso: indica il file da scrivere.',
      );
    }

    final resolved = resolveWithin(workspaceRoot, target);

    // La stanza 3D (spec 2026-11-11) vive in ~/.brainiac/workspace3d, fuori
    // dai progetti: oggi nessun perimetro la include, ma un progetto aperto
    // sulla home la includerebbe. Il divieto è sul percorso, ovunque stia:
    // la stanza cambia solo dall'app, dopo una revisione.
    if (isWorkspace3dPath(resolved)) {
      return PolicyDecision.deny(
        'La stanza 3D ($target) la cambia solo l\'app: le modifiche passano '
        'dalla revisione della persona, non da un file.',
      );
    }

    if (appSecretRefusal(resolved) case final why?) {
      return PolicyDecision.deny(why);
    }

    for (final forbidden in forbiddenPaths) {
      final forbiddenAbs = p.normalize(p.absolute(forbidden));
      if (isInside(forbiddenAbs, resolved)) {
        final isPlan = p.normalize(forbidden).endsWith(p.normalize(planPath));
        // Ticking finished steps is how the agent says how far it got.
        if (isPlan &&
            resolved == forbiddenAbs &&
            call.tool == ToolType.editFile &&
            isPlanTick(call.oldText, call.newText)) {
          continue;
        }
        if (p.normalize(forbidden).endsWith(p.normalize(agentsPath))) {
          return PolicyDecision.deny(
            'I sottoagenti del progetto ($target) li scrive solo la persona, '
            'dal pannello «Sottoagenti»: una run non cambia il proprio '
            'perimetro.',
          );
        }
        if (contextPaths.any(
          (c) => p.normalize(forbidden).endsWith(p.normalize(c)),
        )) {
          if (sandbox) {
            return PolicyDecision.deny(
              'Questo file è contesto di un progetto ($target) e la sandbox '
              'non ne ha uno: non si scrive.',
            );
          }
          const tickHint =
              ' Per spuntare un passo finito usa edit_file e cambia '
              'soltanto "[ ]" in "[x]".';
          return PolicyDecision.deny(
            'Questo file è contesto del progetto ($target): non si scrive '
            'direttamente. Proponi la modifica con propose_update.'
            '${isPlan ? tickHint : ''}',
          );
        }
        return PolicyDecision.deny(
          'Percorso vietato: $target sta dentro $forbidden. '
          'Scrivi altrove.',
        );
      }
    }

    if (allowedPaths.isEmpty) {
      return const PolicyDecision.deny(
        'Questa run non può scrivere file da nessuna parte.',
      );
    }

    final permitted = allowedPaths.any(
      (allowed) => isInside(p.normalize(p.absolute(allowed)), resolved),
    );
    if (!permitted) {
      return PolicyDecision.deny(
        'Percorso fuori dal perimetro: $target risolve in $resolved, '
        'fuori da ${allowedPaths.join(', ')}.',
      );
    }

    return const PolicyDecision.allow();
  }
}

/// Whether [resolved] lies in a `.brainiac/workspace3d` folder: the 3D
/// room's store, written only by the app ([ExecutionPolicy.check]).
bool isWorkspace3dPath(String resolved) {
  final parts = p.split(p.normalize(resolved));
  for (var i = 0; i + 1 < parts.length; i++) {
    if (parts[i] == '.brainiac' && parts[i + 1] == 'workspace3d') return true;
  }
  return false;
}

/// Why the gateway's secret folders are off limits to the agent.
const gatewaySecretRefusal =
    "I token del gateway e di GitHub li legge e li scrive solo l'app.";

/// Whether [path] lies in `.brainiac/gateway`, `.brainiac/social`,
/// `.brainiac/github`, `.brainiac/mcp_oauth` or `.brainiac/whatsapp`: the
/// gateway's and the social tokens, the BrainiacPlus GitHub App's user
/// token, the remote MCP logins, the personal OpenWA's API keys, n8n's
/// API key, the Google client and tokens (`.brainiac/google`) the keys of
/// the linked Echos (`.brainiac/echo`), the person's bills and expenses
/// (`.brainiac/expenses`) and the GitLab, Gitea and other Git servers'
/// tokens (`.brainiac/git_hosts`), read and written only by the app and its
/// Google MCP server.
///
/// Both the path as written and its link-resolved form count: a project link
/// `assets -> ../../.brainiac/gateway` is the folder it points to. The
/// resolved form follows every link of the deepest ancestor that exists and
/// appends the rest, so a file that is not there yet is judged by where it
/// would land. [resolveLinks] false takes [path] as already physical (a
/// walk's entry): it is not resolved, but it is still compared with the
/// folders as they are on disk. See [_inSecretFolders].
bool isGatewaySecretPath(
  String path, {
  bool resolveLinks = true,
  String? home,
}) => _inSecretFolders(
  path,
  const [
    'gateway',
    'social',
    'github',
    'mcp_oauth',
    'whatsapp',
    'n8n',
    'google',
    'echo',
    'expenses',
    'git_hosts',
  ],
  resolveLinks: resolveLinks,
  home: home,
);

/// Whether [path], once its links are followed, lies inside the real
/// `~/.brainiac`: the app's own state (`agent_sandbox.json`,
/// `approvals.json`, `cloud_engines.json`, the tokens). The agent's file
/// tools read it but never change it. Judged on the physical path, so a
/// project link into it counts.
bool isAppStatePath(String path, {String? home}) {
  final root = _brainiacRoot(home ?? userHomeDir());
  if (root == null) return false;
  final physical = p.normalize(_resolveLinks(path));
  return p.equals(root, physical) || p.isWithin(root, physical);
}

/// Why the file tools may not write into the app's own state.
const appStateWriteRefusal =
    "Lo stato e le scelte dell'app (~/.brainiac) li cambia solo l'app.";

String? _brainiacRoot(String? home) {
  if (home == null || home.isEmpty || !p.isAbsolute(home)) return null;
  return p.normalize(_resolveLinks('$home/.brainiac'));
}

/// The real token folders of [home], resolved at most every few seconds:
/// the walk is a handful of `lstat`s, but a grep asks for every file.
List<String> _secretFolders(String? home, List<String> names) {
  if (home == null || home.isEmpty || !p.isAbsolute(home)) return const [];
  final now = DateTime.now();
  final key = '$home\u0000${names.join(',')}';
  final hit = _secretFoldersCache[key];
  if (hit != null && now.difference(hit.at) < const Duration(seconds: 3)) {
    return hit.folders;
  }
  final folders = [
    for (final name in names)
      p.normalize(_resolveLinks('$home/.brainiac/$name')),
  ];
  _secretFoldersCache[key] = (at: now, folders: folders);
  return folders;
}

final Map<String, ({DateTime at, List<String> folders})> _secretFoldersCache =
    {};

/// The one check behind the secret folders: whether [path] lies in one of
/// `.brainiac/<name>` for [names], judged three ways. As written (a lexical
/// `.brainiac/<name>` anywhere); after every link, when [resolveLinks]
/// (otherwise [path] is taken as already physical); and against the folders
/// as they are on disk, because with `~/.brainiac` moved and linked back the
/// physical path has no `.brainiac` component at all.
bool _inSecretFolders(
  String path,
  List<String> names, {
  required bool resolveLinks,
  String? home,
}) {
  if (_lexicallyIn(path, names)) return true;
  final physical = resolveLinks ? _resolveLinks(path) : p.absolute(path);
  if (resolveLinks && _lexicallyIn(physical, names)) return true;
  final folders = _secretFolders(home ?? userHomeDir(), names);
  if (folders.isEmpty) return false;
  final normal = p.normalize(physical);
  return folders.any((f) => p.equals(f, normal) || p.isWithin(f, normal));
}

bool _lexicallyIn(String path, List<String> names) {
  final parts = p.split(p.normalize(path));
  for (var i = 0; i + 1 < parts.length; i++) {
    if (parts[i] == '.brainiac' && names.contains(parts[i + 1])) return true;
  }
  return false;
}

/// Links followed at most this many times (a loop ends here, not in a hang).
const _maxLinkHops = 40;

/// The physical form of [path], from the raw text: the way the OS reads it.
/// Component by component, a link is replaced by its target (a dangling one
/// too, so a file written through it is judged where it lands) and a `..`
/// goes up from where the walk physically is. Never `p.normalize` first:
/// with `assets -> ../.brainiac/gateway`, `assets/../gateway/t` is a file
/// of `~/.brainiac/gateway` on disk, and lexically a harmless
/// `proj/gateway/t`. What does not exist yet is appended as written. A loop
/// returns the path unresolved.
String _resolveLinks(String path) {
  final todo = p.split(p.absolute(path)).reversed.toList();
  var cur = todo.removeLast(); // the root
  var hops = 0;
  while (todo.isNotEmpty) {
    final c = todo.removeLast();
    if (c.isEmpty || c == '.') continue;
    if (c == '..') {
      cur = p.dirname(cur);
      continue;
    }
    final next = p.join(cur, c);
    if (FileSystemEntity.typeSync(next, followLinks: false) !=
        FileSystemEntityType.link) {
      cur = next;
      continue;
    }
    if (++hops > _maxLinkHops) return p.normalize(p.absolute(path));
    final String target;
    try {
      target = Link(next).targetSync();
    } on FileSystemException {
      return p.normalize(p.absolute(path));
    }
    final parts = p.split(target);
    if (p.isAbsolute(target)) {
      cur = parts.first;
      todo.addAll(parts.skip(1).toList().reversed);
    } else {
      todo.addAll(parts.reversed);
    }
  }
  return cur;
}

/// Why the folder of the encrypted .env copy's key is off limits to the
/// agent (spec 2026-11-23-env-github, §6.8).
const envVaultRefusal = "La chiave della copia cifrata la legge solo l'app.";

/// Whether [path] lies in `.brainiac/env_vault`: the person's age key,
/// read and written only by the app.
///
/// Judged like [isGatewaySecretPath]: the path as written and its
/// link-resolved form both count, so a project link to the folder, or a
/// `..` after one, is the folder it reaches on disk. [resolveLinks] false
/// takes the path as already physical, for a walk that knows it holds no
/// links: it is still compared with the real folder.
bool isEnvVaultPath(String path, {bool resolveLinks = true, String? home}) =>
    _inSecretFolders(
      path,
      const ['env_vault'],
      resolveLinks: resolveLinks,
      home: home,
    );

/// Why the folder of the phone link's TLS key is off limits to the agent.
const deviceLinkRefusal =
    "La chiave del collegamento col telefono la legge solo l'app.";

/// Whether [path] lies in `.brainiac/device_link`: the TLS key the phones
/// pin. Judged like [isEnvVaultPath].
bool isDeviceLinkPath(String path, {bool resolveLinks = true, String? home}) =>
    _inSecretFolders(
      path,
      const ['device_link'],
      resolveLinks: resolveLinks,
      home: home,
    );

/// Why the agent may not touch [path], one of the app's secret folders
/// (the gateway's tokens, the copy's key, the phone link's key); null for
/// any other path. Links count as in [isGatewaySecretPath]; [resolveLinks]
/// false takes the path as already physical.
String? appSecretRefusal(
  String path, {
  bool resolveLinks = true,
  String? home,
}) {
  if (isGatewaySecretPath(path, resolveLinks: resolveLinks, home: home)) {
    return gatewaySecretRefusal;
  }
  if (isEnvVaultPath(path, resolveLinks: resolveLinks, home: home)) {
    return envVaultRefusal;
  }
  if (isDeviceLinkPath(path, resolveLinks: resolveLinks, home: home)) {
    return deviceLinkRefusal;
  }
  return null;
}

/// Why a path with a control character is refused.
const invalidPathRefusal =
    'Percorso non valido: contiene caratteri di controllo';

/// NUL and the rest of the C0 controls, and DEL. The OS cuts a path at the
/// first NUL (it takes it as a C string), so `rules.md\0x` is another file
/// to a lexical check and `rules.md` to the disk.
final _controlChar = RegExp(r'[\u0000-\u001F\u007F]');

/// What [writeTargetOf] decided: the [path] to use, or none — with a
/// [refusal] when the path is not valid, without one when there is no path.
typedef WriteTarget = ({String? path, String? refusal});

/// The path a write or edit really targets: [AgentToolCall.path] trimmed.
/// No path when nothing is left; a refusal when what is left holds a control
/// character. The ONE place that decides it: the executor writes this path
/// and [ExecutionPolicy.check] judges this path, so a padded `' .env\n'` or
/// a `.env\0x` cannot be one thing to the ban and another to the disk.
WriteTarget writeTargetOf(AgentToolCall call) {
  final target = call.path?.trim();
  if (target == null || target.isEmpty) return (path: null, refusal: null);
  if (_controlChar.hasMatch(target)) {
    return (path: null, refusal: invalidPathRefusal);
  }
  return (path: target, refusal: null);
}

/// An open checklist step: `- [ ] text` or `* [ ] text`, indented or not.
final _openStep = RegExp(r'^\s*[-*]\s+\[ \]\s+');

/// Whether an `edit_file` from [oldText] to [newText] on the plan only ticks
/// steps: same number of lines, every line either identical or an open
/// checklist step whose first `[ ]` became `[x]` (or `[X]`) and nothing else,
/// and at least one line changed. Un-ticking, rewording, adding or dropping
/// a line is not a tick.
bool isPlanTick(String? oldText, String? newText) {
  if (oldText == null || newText == null) return false;
  final before = oldText.split('\n');
  final after = newText.split('\n');
  if (before.length != after.length) return false;
  var ticked = false;
  for (var i = 0; i < before.length; i++) {
    if (before[i] == after[i]) continue;
    if (!_openStep.hasMatch(before[i])) return false;
    final lower = before[i].replaceFirst('[ ]', '[x]');
    final upper = before[i].replaceFirst('[ ]', '[X]');
    if (after[i] != lower && after[i] != upper) return false;
    ticked = true;
  }
  return ticked;
}

/// One command the run actually executed, and whether it succeeded.
typedef ExecutedCommand = ({String command, bool ok});

/// What the run was supposed to leave behind, and what it actually left.
class DeliveryReport {
  /// Declared deliverables that do not exist on disk.
  final List<String> missing;

  /// Required QA that never ran.
  final List<String> qaNotRun;

  /// Required QA that ran and failed.
  final List<String> qaFailed;

  const DeliveryReport({
    this.missing = const [],
    this.qaNotRun = const [],
    this.qaFailed = const [],
  });

  bool get complete => missing.isEmpty && qaNotRun.isEmpty && qaFailed.isEmpty;

  /// One sentence naming what is wrong, or empty when nothing is.
  String get summary {
    final parts = <String>[
      if (missing.isNotEmpty) 'manca ${missing.join(', ')}',
      if (qaFailed.isNotEmpty) 'non passa ${qaFailed.join(', ')}',
      if (qaNotRun.isNotEmpty) 'non ha eseguito ${qaNotRun.join(', ')}',
    ];
    return parts.join('; ');
  }
}

/// Compares what the policy demanded against what the run produced.
///
/// Pure: [exists] is injected, so the rule can be exercised without touching
/// a disk. That matters because this is the check that decides whether a
/// run's own claim of success survives contact with reality.
DeliveryReport checkDeliveryAgainst(
  ExecutionPolicy policy, {
  required String workspaceRoot,
  required Iterable<ExecutedCommand> executed,
  required bool Function(String absolutePath) exists,
}) {
  final missing = [
    for (final deliverable in policy.expectedDeliverables)
      if (!exists(resolveWithin(workspaceRoot, deliverable))) deliverable,
  ];

  final notRun = <String>[];
  final failed = <String>[];
  for (final required in policy.requiredQa) {
    final matches = executed.where((e) => _covers(e.command, required));
    if (matches.isEmpty) {
      notRun.add(required);
    } else if (!matches.any((e) => e.ok)) {
      // Ran and never once passed. A later green run redeems an earlier red
      // one — that is what fixing something looks like.
      failed.add(required);
    }
  }

  return DeliveryReport(missing: missing, qaNotRun: notRun, qaFailed: failed);
}

/// Whether [command] counts as having run [required].
///
/// Substring matching on normalized whitespace: the model writes
/// `cd foo && flutter test --coverage`, and the requirement is
/// `flutter test`. Deliberately loose — a stricter rule would report
/// "non eseguito" for a QA gate that plainly ran, which is worse than
/// occasionally accepting a superset.
bool _covers(String command, String required) {
  String squash(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');
  return squash(command).contains(squash(required));
}

/// Resolves [target] against [root] and normalizes it.
///
/// Normalization is the whole security of this: `../../etc/passwd` is a
/// perfectly ordinary-looking relative path until it is resolved, and a
/// check done before resolving is a check that can be walked around.
String resolveWithin(String root, String target) {
  final base = p.normalize(p.absolute(root));
  final joined = p.isAbsolute(target) ? target : p.join(base, target);
  return p.normalize(joined);
}

/// True when [child] is [parent] or lives underneath it.
///
/// Compares path segments, not strings: `/home/u/progetto-altrui` starts
/// with `/home/u/progetto` as text and must not count as being inside it.
bool isInside(String parent, String child) {
  final a = p.split(p.normalize(parent));
  final b = p.split(p.normalize(child));
  if (b.length < a.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
