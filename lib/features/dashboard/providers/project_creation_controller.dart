import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/services/bookkeeping_io.dart';
import '../../../core/platform/shell_service.dart';
import '../../../core/platform/system_trash.dart';
import '../../../core/project_recipes/plan_recipe.dart';
import '../../../core/project_recipes/recipe.dart';
import '../../../core/services/device_link/phone_inbox.dart';
import '../../../core/services/git/safe_git.dart';
import '../../../core/services/github/project_repo.dart' show GitRunner;
import '../../../core/services/port_allocator.dart';
import '../../../core/services/process_runner.dart';
import '../../../core/services/project_kind.dart';
import '../../../core/services/project_manifest.dart';
import '../../../core/services/scaffold_runner.dart';
import '../../../core/services/toolchain_probe.dart';
import '../../ai_assistant/controllers/background_agents_provider.dart';
import '../../ai_assistant/models/background_task.dart';
import '../../ai_assistant/models/project_agent.dart';
import '../../ai_assistant/models/project_squad.dart';
import '../../ai_assistant/services/agent_git_identity.dart'
    show kAgentAuthorEmail;
import '../../ai_assistant/services/project_agents_service.dart';
import '../../ai_assistant/services/project_description_service.dart';
import '../../ai_assistant/services/project_plan_service.dart';
import '../../ai_assistant/services/skill_library.dart'
    show installBloodSkill, installCinematicScroll;
import '../../craft_apps/project_craft_link.dart';
import '../../terminal/services/command_guard.dart';
import '../controllers/projects_provider.dart';
import 'last_creation.dart';
import '../../../core/project_recipes/blood_files.dart' show bloodSkillName;
import '../../../core/project_recipes/cinematic_scroll.dart';
import '../../../core/project_recipes/postgres_addon.dart';
import '../../../core/project_recipes/slug.dart';

/// What the user asked to create.
class CreationRequest {
  final Recipe recipe;
  final String name;
  final String root;
  final String description;

  /// What the project should do, one line each: become .brainiac/plan.md.
  final List<String> features;

  /// Queued for the background agent once the project exists. Empty = none.
  final String agentBrief;

  /// Adds PostgreSQL in Docker ([supportsPostgres] recipes only).
  final bool postgres;

  /// ArtCraft apps to link in `.brainiac/craft.json` (ids of the suite;
  /// any other id is dropped). Empty = no file.
  final List<String> craftApps;

  /// What is being made: a `ProjectOutcome` id, kept in the manifest.
  final String? outcome;

  /// The quick choices it was made with (format, length, tone), choice id →
  /// option id: they are in [brief] as words, and here so that «Cambia nome
  /// e riprova» finds them.
  final Map<String, String> choices;

  /// The outcome's name in the app's language («Reel o storia»), for the
  /// README and the rules. Null = the recipe's own words.
  final String? made;

  /// The `brief.md` of a creative project, composed by the wizard. Empty =
  /// the recipe writes one from [description].
  final String brief;

  /// Files to copy in the project's `inbox/`, absolute paths on this
  /// computer.
  final List<String> materials;

  /// The subagents it starts with, by id (`project_squad.dart`), written in
  /// `.brainiac/agents/`. Null = the squad that fits [outcome] and [recipe];
  /// empty = none, the person took them all away.
  final List<String>? team;

  const CreationRequest({
    required this.recipe,
    required this.name,
    required this.root,
    this.description = '',
    this.features = const [],
    this.agentBrief = '',
    this.postgres = false,
    this.craftApps = const [],
    this.outcome,
    this.choices = const {},
    this.made,
    this.brief = '',
    this.materials = const [],
    this.team,
  });

  /// [team], or the squad this project gets when nobody chose one.
  List<ProjectAgent> get squad => [
    for (final id
        in team ??
            squadForProject(
              recipe: recipe.id,
              outcome: outcome,
              kind: recipe.kind,
            ))
      ?readyAgentFor(id),
  ];
}

/// [ids] as a link: only apps of the suite, each once, in order.
ProjectCraftLink craftLinkFor(List<String> ids) {
  var link = ProjectCraftLink.empty;
  for (final id in ids) {
    try {
      link = link.withApp(id);
    } on ArgumentError {
      // Not an app of the suite: nothing to link.
    }
  }
  return link;
}

/// Copies [files] in `<project>/inbox/` (the folder the phone's files land
/// in, kept out of git), each under a safe name that takes no one's place.
/// Answers the names of those that could not be copied.
Future<List<String>> copyMaterials(List<String> files, String project) async {
  final missed = <String>[];
  String? inbox;
  for (final path in files) {
    try {
      inbox ??= resolveProjectInbox(project);
      final name = freeNameIn(inbox, safeUploadName(p.basename(path)));
      await File(path).copy(p.join(inbox, name));
    } on Exception {
      missed.add(p.basename(path));
    }
  }
  return missed;
}

enum StageState { pending, running, done, failed, skipped }

class CreationStage {
  final String label;
  final StageState state;
  final Duration? took;

  const CreationStage(this.label, [this.state = StageState.pending, this.took]);

  CreationStage to(StageState s, [Duration? took]) =>
      CreationStage(label, s, took ?? this.took);
}

enum CreationPhase { idle, running, done, failed, cancelled }

class CreationState {
  final CreationPhase phase;
  final String? projectName;
  final List<CreationStage> stages;

  /// The last lines the tools printed (bounded).
  final List<String> log;
  final String? projectPath;
  final String? message;

  /// The fresh project's own check: true/false, null when it has none or
  /// it didn't run.
  final bool? verifyOk;

  /// What happened to the agent brief: queued, refused (and why), or none.
  final String? agentNote;
  final RecipePlan? plan;

  /// When the environment check failed: the ids of the tools that aren't on
  /// the machine at all (a tool that is only too old isn't listed — installing
  /// it again wouldn't help). Empty otherwise.
  final List<String> missingTools;

  /// What the running (or last) creation was asked for. Survives
  /// [ProjectCreationController.reset]: a wizard reopened on a failure
  /// offers the same plan again instead of an empty one.
  final CreationRequest? request;

  /// When [ProjectCreationController.start] began this creation. The wizard
  /// counts its clock from here, so closing and reopening it doesn't send
  /// the clock back to zero. Null until a creation starts.
  final DateTime? startedAt;

  /// The ArtCraft apps written to `.brainiac/craft.json`: empty when none
  /// were asked or the write failed ([craftLinkFailed]).
  final List<String> craftLinked;

  /// Apps were asked for and `.brainiac/craft.json` could not be written:
  /// the chat says so instead of claiming them linked.
  final bool craftLinkFailed;

  /// The names of the subagents written in `.brainiac/agents/`.
  final List<String> team;

  /// The names of the materials that could not be copied in `inbox/`: the
  /// project is fine without them, and the end says which to add by hand.
  final List<String> materialsMissed;

  const CreationState({
    this.phase = CreationPhase.idle,
    this.projectName,
    this.stages = const [],
    this.log = const [],
    this.projectPath,
    this.message,
    this.verifyOk,
    this.agentNote,
    this.plan,
    this.missingTools = const [],
    this.request,
    this.startedAt,
    this.craftLinked = const [],
    this.craftLinkFailed = false,
    this.materialsMissed = const [],
    this.team = const [],
  });

  bool get isRunning => phase == CreationPhase.running;

  CreationState copyWith({
    CreationPhase? phase,
    List<CreationStage>? stages,
    List<String>? log,
    String? projectPath,
    String? message,
    bool? verifyOk,
    String? agentNote,
    RecipePlan? plan,
    List<String>? missingTools,
    List<String>? craftLinked,
    bool? craftLinkFailed,
    List<String>? materialsMissed,
    List<String>? team,
  }) => CreationState(
    phase: phase ?? this.phase,
    projectName: projectName,
    stages: stages ?? this.stages,
    log: log ?? this.log,
    projectPath: projectPath ?? this.projectPath,
    message: message ?? this.message,
    verifyOk: verifyOk ?? this.verifyOk,
    agentNote: agentNote ?? this.agentNote,
    plan: plan ?? this.plan,
    missingTools: missingTools ?? this.missingTools,
    request: request,
    startedAt: startedAt,
    craftLinked: craftLinked ?? this.craftLinked,
    craftLinkFailed: craftLinkFailed ?? this.craftLinkFailed,
    materialsMissed: materialsMissed ?? this.materialsMissed,
    team: team ?? this.team,
  );
}

/// Queues a brief for a project, holding the run to [requiredQa] (the
/// project's own check); returns the task id.
typedef EnqueueAgent =
    String Function(String brief, String projectPath, List<String> requiredQa);

/// The queue's verdict on a task just enqueued: null when queued, the
/// reason when a guard refused it.
typedef TaskRefusal = String? Function(String taskId);

/// Owns one project creation from preflight to the agent in queue. It lives
/// outside the wizard (keepAlive provider): closing the dialog never loses
/// a project half-way, and the dashboard can show its progress.
///
/// Stages: environment → folder → each recipe step → files → .brainiac
/// (rules, manifest, plan) → «Tipo di progetto» (the folder is the kind the
/// recipe promised) → git → the project's own check → agent. A red check
/// still means «created, with a warning».
class ProjectCreationController extends StateNotifier<CreationState> {
  final ToolchainProbe _probe;
  final ScaffoldRunner Function() _runner;
  final PortAllocator _ports;
  final Set<int> Function() _usedPorts;
  final Future<ProcessRunResult> Function(String command) _shell;

  /// git for the first commit, as an argument list (SafeGit in the app).
  final GitRunner _git;
  final EnqueueAgent? _enqueue;
  final TaskRefusal? _refusal;
  final DateTime Function() _now;

  /// After a successful creation (red verify included): remember the
  /// stack and folder, refresh the project list.
  final Future<void> Function(CreationRequest request, String path)? _onDone;

  ScaffoldCancel? _cancel;

  /// What the running (or last) creation was asked for.
  CreationRequest? get request => state.request;

  /// The state, for a caller that owns this controller outside Riverpod
  /// (the chat's `projects create`).
  CreationState get snapshot => state;
  static const maxLogLines = 200;

  ProjectCreationController({
    required ToolchainProbe probe,
    ScaffoldRunner Function()? runner,
    PortAllocator ports = const PortAllocator(),
    Set<int> Function()? usedPorts,
    Future<ProcessRunResult> Function(String command)? shell,
    GitRunner? git,
    EnqueueAgent? enqueue,
    TaskRefusal? refusal,
    DateTime Function()? now,
    Future<void> Function(CreationRequest request, String path)? onDone,
  }) : _probe = probe,
       _onDone = onDone,
       _runner = runner ?? (() => ScaffoldRunner(guard: _guard)),
       _ports = ports,
       _usedPorts = usedPorts ?? (() => const {}),
       _shell = shell ?? ShellService().executeSync,
       _git = git ?? _defaultGit,
       _enqueue = enqueue,
       _refusal = refusal,
       _now = now ?? DateTime.now,
       super(const CreationState());

  /// The app's git (SafeGit) for the first commit; under `flutter test` it
  /// answers «disabled» and runs nothing (a widget test's fake clock would
  /// never see a real process end): tests that want git hand their own.
  static Future<ProcessRunResult> _defaultGit(List<String> args) =>
      Platform.environment['FLUTTER_TEST'] == 'true'
      ? Future.value(const ProcessRunResult.failed('git disabilitato nei test'))
      : runSafeGit(args, timeout: const Duration(minutes: 5));

  /// `git init`, `add -A` and the first commit in [dir], through [_git]:
  /// the first that fails is the answer.
  Future<ProcessRunResult> _firstCommit(String dir, String recipeId) async {
    for (final args in [
      ['init', '-q'],
      ['add', '-A'],
      ['commit', '-q', '-m', 'Progetto creato da BrainiacPlus ($recipeId)'],
    ]) {
      try {
        var r = await _git(['-C', dir, ...args]);
        if (!r.ok && args.first == 'commit' && await _noGitIdentity(dir)) {
          // Someone who never used git has no name there. The project still
          // gets its first version, signed by the app; the next ones are
          // theirs as soon as they set a name.
          r = await _git([
            '-C',
            dir,
            '-c',
            'user.name=BrainiacPlus',
            '-c',
            'user.email=$kAgentAuthorEmail',
            ...args,
          ]);
        }
        if (!r.ok) return r;
      } catch (e) {
        return ProcessRunResult.failed('$e');
      }
    }
    return const ProcessRunResult.ok('');
  }

  /// Whether git does not know who is committing. Asked, never read from
  /// what the commit said: git speaks the language of the system.
  Future<bool> _noGitIdentity(String dir) async =>
      !(await _git(['-C', dir, 'var', 'GIT_AUTHOR_IDENT'])).ok;

  static String? _guard(String command) {
    final check = CommandGuard().assess(command);
    return check.isDangerous ? check.reason : null;
  }

  void cancel() {
    _cancel?.cancel();
  }

  /// Back to idle for a new project. The last request stays: it is not
  /// progress, it is what a retry starts from.
  void reset() {
    if (!state.isRunning) state = CreationState(request: state.request);
  }

  void _log(String line) {
    final next = [...state.log, line];
    state = state.copyWith(
      log: next.length > maxLogLines
          ? next.sublist(next.length - maxLogLines)
          : next,
    );
  }

  final _started = <int, DateTime>{};

  void _stage(int i, StageState s) {
    final stages = [...state.stages];
    if (s == StageState.running) _started[i] = _now();
    final began = _started[i];
    stages[i] = stages[i].to(
      s,
      s == StageState.running || began == null
          ? null
          : _now().difference(began),
    );
    state = state.copyWith(stages: stages);
  }

  void _fail(int i, String message, {List<String>? missingTools}) {
    if (i >= 0) _stage(i, StageState.failed);
    state = state.copyWith(
      phase: CreationPhase.failed,
      message: message,
      missingTools: missingTools,
    );
  }

  Future<void> start(CreationRequest req) async {
    if (state.isRunning) return;
    final recipe = req.recipe;
    final slug = slugifyProjectName(req.name);
    final postgres = req.postgres && supportsPostgres(recipe);
    final labels = <String>[
      'Controllo l\'ambiente',
      'Preparo la cartella',
      for (final s in recipe.steps) stepLabel(s.argv),
      postgres
          ? 'Scrivo i file del progetto e PostgreSQL (compose, .env)'
          : req.materials.isEmpty
          ? 'Scrivo i file del progetto'
          : 'Scrivo i file del progetto e copio il materiale',
      'Scrivo .brainiac (regole, manifest, piano, squadra)',
      'Tipo di progetto',
      'Git e primo commit',
      'Verifico il progetto appena nato',
      'Metto in coda l\'agente',
    ];
    state = CreationState(
      phase: CreationPhase.running,
      projectName: slug.isEmpty ? req.name : slug,
      stages: [for (final l in labels) CreationStage(l)],
      request: req,
      startedAt: _now(),
    );
    // The controller outlives a creation: a step the next one skips would
    // count from the last time it ran.
    _started.clear();
    final cancel = _cancel = ScaffoldCancel();
    final firstStep = 2;
    final filesStage = firstStep + recipe.steps.length;
    final brainiacStage = filesStage + 1;
    final kindStage = brainiacStage + 1;
    final gitStage = kindStage + 1;
    final verifyStage = gitStage + 1;
    final agentStage = verifyStage + 1;

    // 1 · Environment.
    _stage(0, StageState.running);
    // All of them, not the first: whoever reads this (the wizard, or the
    // assistant that can install packages) fixes everything in one go.
    final problems = <String>[];
    final missingTools = <String>[];
    for (final need in [
      ...recipe.requires,
      if (postgres) const ToolReq('docker'),
    ]) {
      final c = await _probe.check(need.tool, min: need.min);
      if (c.state == ToolState.missing) {
        problems.add('Manca ${need.tool}. ${c.installHint}');
        missingTools.add(need.tool);
      } else if (c.state == ToolState.tooOld) {
        problems.add(
          '${need.tool} ${c.found} è troppo vecchio: serve almeno ${c.need}. '
          '${c.installHint}',
        );
      }
    }
    if (problems.isNotEmpty) {
      return _fail(0, problems.join('\n'), missingTools: missingTools);
    }
    _stage(0, StageState.done);

    // 2 · Folder and port.
    _stage(1, StageState.running);
    if (slug.isEmpty) {
      return _fail(1, 'Il nome deve contenere almeno una lettera.');
    }
    if (!Directory(req.root).existsSync()) {
      return _fail(1, 'La cartella ${req.root} non esiste.');
    }
    if (Directory(p.join(req.root, slug)).existsSync()) {
      return _fail(
        1,
        'Esiste già ${p.join(req.root, slug)}: non la sovrascrivo.',
      );
    }
    int? port;
    if (recipe.needsPort) {
      port = await _ports.pick(used: _usedPorts());
      if (port == null) {
        return _fail(1, 'Nessuna porta libera tra 5100 e 5199.');
      }
    }
    int? dbPort;
    if (postgres) {
      dbPort = await _ports.pick(used: {..._usedPorts(), ?port});
      if (dbPort == null) {
        return _fail(1, 'Nessuna porta libera per PostgreSQL tra 5100 e 5199.');
      }
    }
    final RecipePlan plan;
    try {
      plan = planRecipe(
        recipe,
        slug: slug,
        root: req.root,
        name: req.name,
        description: req.description,
        port: port,
        craftApps: craftLinkFor(req.craftApps).apps,
        made: req.made,
        brief: req.brief,
      );
    } on RecipePlanError catch (e) {
      return _fail(1, e.message);
    }
    state = state.copyWith(plan: plan, projectPath: plan.targetPath);
    _stage(1, StageState.done);

    // 3 · Steps and files.
    final outcome = await _runner().run(
      plan,
      cancel: cancel,
      onStepStart: (i) {
        if (i > 0) _stage(firstStep + i - 1, StageState.done);
        _stage(firstStep + i, StageState.running);
      },
      onOutput: (_, line) => _log(line),
    );
    if (!outcome.ok) {
      final at = outcome.failedStep >= 0
          ? firstStep + outcome.failedStep
          : filesStage;
      if (outcome.cancelled) {
        _stage(at, StageState.failed);
        state = state.copyWith(
          phase: CreationPhase.cancelled,
          message: 'Interrotto. La cartella parziale è in ${plan.targetPath}.',
        );
        return;
      }
      return _fail(at, outcome.message);
    }
    if (recipe.steps.isNotEmpty) _stage(filesStage - 1, StageState.done);
    if (dbPort != null) {
      _stage(filesStage, StageState.running);
      try {
        final files = postgresFiles(port: dbPort, password: devPassword());
        for (final e in files.entries) {
          File('${plan.targetPath}/${e.key}').writeAsStringSync(e.value);
        }
        ignoreDotEnv(plan.targetPath);
      } on FileSystemException catch (e) {
        return _fail(
          filesStage,
          'Non riesco a scrivere i file di PostgreSQL: $e',
        );
      }
    }
    if (req.materials.isNotEmpty) {
      _stage(filesStage, StageState.running);
      final missed = await copyMaterials(req.materials, plan.targetPath);
      if (missed.isNotEmpty) {
        state = state.copyWith(materialsMissed: List.unmodifiable(missed));
        _log('Non riesco a copiare in inbox/: ${missed.join(', ')}.');
      }
    }
    _stage(filesStage, StageState.done);

    final q = shellQuote(plan.targetPath);

    // 4 · .brainiac: rules, description, manifest, plan.
    _stage(brainiacStage, StageState.running);
    try {
      final rules = File('${plan.targetPath}/.brainiac/rules.md');
      final date = _now().toIso8601String().split('T').first;
      writeBookkeepingFile(
        rules.path,
        '# ${req.name.trim().isEmpty ? slug : req.name.trim()}\n\n'
        '${req.description.trim().isEmpty ? '' : '${req.description.trim()}\n\n'}'
        '${req.made == null ? '' : '- Cosa: ${req.made}\n'}'
        '- Tipo: ${recipe.type.label}\n'
        '- Stack: ${recipe.label}\n'
        '- Creato da BrainiacPlus il $date\n'
        '${recipe.agentNotes.isEmpty ? '' : '\n${recipe.agentNotes}\n'}'
        '${dbPort == null ? '' : '\n$postgresAgentNotes\n'}',
      );
      // The assistant's own description (the first block of every chat and
      // agent run), not only a paragraph inside rules.md. Cut to what the
      // assistant reads and the panel's counter allows; rules.md keeps the
      // text whole. A refused write is a warning: the project is fine, and
      // the panel lets the user write the description by hand.
      final description = req.description.trim();
      if (description.isNotEmpty) {
        final saved = const ProjectDescriptionService().save(
          plan.targetPath,
          description.length > ProjectDescriptionService.maxChars
              ? description.substring(0, ProjectDescriptionService.maxChars)
              : description,
        );
        if (!saved) {
          _log(
            'Non riesco a scrivere .brainiac/description.md: puoi scrivere '
            'la «Descrizione del progetto» a mano.',
          );
        }
      }
      final manifest = ProjectManifest.fromPlan(
        plan,
        outcome: req.outcome,
        title: req.name,
      );
      final run = manifest.run;
      (dbPort == null || run == null
              ? manifest
              : manifest.copyWith(
                  run: runWithDatabase(run),
                  postgresPort: dbPort,
                ))
          .save(plan.targetPath);
      final features = [
        for (final f in req.features)
          if (f.trim().isNotEmpty) f.trim(),
      ];
      if (features.isNotEmpty) {
        const ProjectPlanService().save(
          plan.targetPath,
          PlanChecklist(
            goal: req.description.trim().isEmpty
                ? null
                : req.description.trim(),
            steps: [for (final f in features) PlanStep(f)],
          ),
        );
      }
      // The Craft apps, as the card would link them. A refused write is a
      // warning: the card links them again by hand.
      final craft = craftLinkFor(req.craftApps);
      if (!craft.isEmpty) {
        if (const ProjectCraftLinkStore().write(plan.targetPath, craft)) {
          state = state.copyWith(craftLinked: List.unmodifiable(craft.apps));
        } else {
          state = state.copyWith(craftLinkFailed: true);
          _log(
            'Non riesco a scrivere .brainiac/craft.json: collega le app dalla '
            'card «App creative».',
          );
        }
      }
      // How a page tells its story scrolling, ready for every site and web
      // app. A refused write is a warning: «Skill → Dalla libreria» adds it.
      if (hasCinematicScroll(recipe.type) &&
          !installCinematicScroll(plan.targetPath)) {
        _log(
          'Non riesco a scrivere la skill «$cinematicScrollSkillName»: '
          'aggiungila dal pannello «Skill», «Dalla libreria».',
        );
      }
      // Blood's guide: no model knows the language from its training.
      if (recipe.kind == ProjectKind.blood &&
          !installBloodSkill(plan.targetPath)) {
        _log(
          'Non riesco a scrivere la skill «$bloodSkillName»: senza, gli '
          'agenti scrivono Blood a memoria e sbagliano.',
        );
      }
      // The team, before the first commit and before the first task: the
      // planner finds it already there. A refused write is a warning: the
      // Sottoagenti panel adds it with one click.
      final squad = req.squad;
      if (squad.isNotEmpty) {
        const agents = ProjectAgentsService();
        final failed = agents.addAll(plan.targetPath, squad);
        state = state.copyWith(
          team: [for (final a in agents.list(plan.targetPath)) a.name],
        );
        if (failed.isNotEmpty) {
          _log(
            'Non riesco a scrivere ${failed.join(', ')}: aggiungi la squadra '
            'dal pannello «Sottoagenti».',
          );
        }
      }
    } catch (e) {
      return _fail(brainiacStage, 'Non riesco a scrivere .brainiac: $e');
    }
    _stage(brainiacStage, StageState.done);

    // The folder must BE what was promised before anything is checked.
    _stage(kindStage, StageState.running);
    final detected = detectProjectKind(plan.targetPath);
    if (detected != recipe.kind) {
      return _fail(
        kindStage,
        'Mi aspettavo un progetto ${recipe.kind.displayName}, '
        'ho trovato ${detected.displayName}',
      );
    }
    _stage(kindStage, StageState.done);

    // 5 · Git, after .brainiac so the first commit is the whole project.
    // Useful, never blocking.
    _stage(gitStage, StageState.running);
    final git = await _firstCommit(plan.targetPath, recipe.id);
    _stage(gitStage, git.ok ? StageState.done : StageState.skipped);
    if (!git.ok) _log('git: ${git.combined.trim()}');

    // 6 · The project's own check. Red = created, with a warning.
    _stage(verifyStage, StageState.running);
    final verify = recipe.verify != null
        ? 'cd $q && ${plan.command(recipe.verify)}'
        : verifyCommandForKind(recipe.kind, plan.targetPath);
    bool? verifyOk;
    if (verify == null) {
      _stage(verifyStage, StageState.skipped);
    } else {
      final v = await _shell(verify);
      verifyOk = v.ok;
      if (!v.ok) {
        for (final l
            in v.combined
                .trim()
                .split('\n')
                .reversed
                .take(20)
                .toList()
                .reversed) {
          _log(l);
        }
      }
      _stage(verifyStage, v.ok ? StageState.done : StageState.failed);
    }

    // 7 · Agent.
    String? agentNote;
    final brief = req.agentBrief.trim();
    if (brief.isEmpty || _enqueue == null) {
      _stage(agentStage, StageState.skipped);
    } else {
      _stage(agentStage, StageState.running);
      final declared = plan.command(recipe.verify);
      final id = _enqueue(brief, plan.targetPath, [?declared]);
      final refused = _refusal?.call(id);
      agentNote = refused == null ? 'In coda' : 'Non partito: $refused';
      _stage(agentStage, refused == null ? StageState.done : StageState.failed);
    }

    state = state.copyWith(
      phase: CreationPhase.done,
      verifyOk: verifyOk,
      agentNote: agentNote,
      message: verifyOk == false
          ? 'Creato, ma la verifica iniziale non passa.'
          : 'Creato.',
    );
    await _onDone?.call(req, plan.targetPath);
  }
}

/// The wizard is on screen: the dashboard then leaves the end of a
/// creation to it instead of raising a toast.
final newProjectWizardOpenProvider = StateProvider<bool>((ref) => false);

/// Moves a folder to the desktop trash (never a permanent delete). False
/// when the trash refused it.
final moveToTrashProvider = Provider<Future<bool> Function(String path)>(
  (ref) => moveToSystemTrash,
);

/// Ports the projects already on disk claim in their manifests.
final usedProjectPortsProvider = Provider<Set<int>>(
  (ref) => portsInManifests([
    for (final p in ref.watch(workspaceProjectsProvider).valueOrNull ?? [])
      p.path,
  ]),
);

/// The ports the workspace's OTHER projects claim, as seen from [ownDir]: a
/// project never counts as "another project" to itself (adoption keeps the
/// port a manifest-less server already ran on).
final portsClaimedByOthersProvider = Provider.family<Set<int>, String>(
  (ref, ownDir) => portsClaimedByOthers(
    projectDirs: [
      for (final p in ref.watch(workspaceProjectsProvider).valueOrNull ?? [])
        p.path,
    ],
    ownDir: ownDir,
  ),
);

/// Queues the agent of a creation in the app's one background queue.
EnqueueAgent agentEnqueuer(Ref ref) =>
    (brief, path, qa) => ref
        .read(backgroundAgentQueueProvider.notifier)
        .enqueue(brief, projectPath: path, requiredQa: qa);

/// What that queue says of a task just queued: see [TaskRefusal].
TaskRefusal agentRefusal(Ref ref) => (id) {
  final task = ref
      .read(backgroundAgentQueueProvider)
      .tasks
      .where((t) => t.id == id)
      .firstOrNull;
  return task != null && task.status == TaskStatus.failed
      ? (task.error ?? 'rifiutato')
      : null;
};

/// One creation at a time, app-wide, surviving the wizard's dialog.
final projectCreationProvider =
    StateNotifierProvider<ProjectCreationController, CreationState>((ref) {
      return ProjectCreationController(
        probe: ref.watch(toolchainProbeProvider),
        usedPorts: () => ref.read(usedProjectPortsProvider),
        onDone: (req, path) async {
          ref.invalidate(workspaceProjectsProvider);
          await LastCreation(req.recipe, req.root, outcome: req.outcome).save();
          ref.invalidate(lastCreationProvider);
        },
        enqueue: agentEnqueuer(ref),
        refusal: agentRefusal(ref),
      );
    });
