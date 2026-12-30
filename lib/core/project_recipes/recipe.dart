import '../services/project_kind.dart';
import 'app_type.dart';

/// A tool a recipe needs, optionally at a minimum version.
class ToolReq {
  final String tool;
  final String? min;

  const ToolReq(this.tool, {this.min});
}

enum StepCwd {
  /// The folder the project is created in (its parent).
  root,

  /// The project folder itself — created by the runner before the step.
  dir,
}

/// One scaffold command, as an argv list: no shell, nothing interpreted.
/// Placeholders `{slug}`, `{dir}`, `{name}`, `{port}` must be a WHOLE
/// element, so a value can never splice into a flag.
class RecipeStep {
  final List<String> argv;
  final StepCwd cwd;
  final Duration timeout;

  /// Downloads from the network (npm, PyPI, pub): said in the summary.
  final bool network;

  const RecipeStep(
    this.argv, {
    this.cwd = StepCwd.root,
    this.timeout = const Duration(minutes: 5),
    this.network = false,
  });
}

/// How a project is seen running: decides what «Avvia» shows.
enum RunShape {
  /// A server on a loopback port: wait for it, then «Apri nel browser».
  server,

  /// A desktop window.
  window,

  /// A device target (phone, emulator, desktop) through `flutter run`.
  device,

  /// Runs once in the console.
  oneShot,

  /// Nothing to run.
  none,
}

/// What a recipe's files are rendered from.
class RecipeContext {
  final String slug;
  final String name;
  final String description;

  /// The project folder, absolute.
  final String dir;
  final int? port;

  /// The ArtCraft apps the project is created with (ids of the suite,
  /// already checked). Null = the recipe's own [Recipe.craftApps].
  final List<String>? craftApps;

  /// What the person set out to make, in their words («Reel o storia»):
  /// the README says this instead of the recipe's label. Null = the label.
  final String? made;

  /// The whole `brief.md` of a creative project, already composed. Null =
  /// the recipe writes one from [description].
  final String? brief;

  const RecipeContext({
    required this.slug,
    required this.name,
    required this.description,
    required this.dir,
    this.port,
    this.craftApps,
    this.made,
    this.brief,
  });
}

/// One deterministic way to make one [AppType] with one stack: the argv
/// steps, the files, and the commands the project is run, built, tested
/// and verified with. Compiled code, not data: the catalogue is tested as
/// a whole (see catalogue_invariants_test.dart).
class Recipe {
  final String id;
  final AppType type;

  /// What [detectProjectKind] must say about the folder once created.
  final ProjectKind kind;
  final String label;
  final String blurb;
  final bool recommended;

  /// Its scaffolder may turn interactive or change flags: shown with a
  /// «Sperimentale» badge until the smoke tool has passed it. A language
  /// still changing is one too. The app never picks it by itself, not even
  /// when it is the only one this computer can build: the person does.
  final bool experimental;

  /// Built on something still in its alpha channel, before a first beta and
  /// a 1.0: the wizard says so, with what not to use it for.
  final bool alpha;

  /// Passed `tool/recipe_smoke.dart` (scaffold + its own verify).
  final bool verified;

  /// Not offered in the gallery: the old per-toolchain kinds, kept for the
  /// chat tool's `toolchain=` and for parity with the old scaffolder.
  final bool hidden;

  final List<ToolReq> requires;
  final List<RecipeStep> steps;
  final Map<String, String> Function(RecipeContext ctx) files;

  /// Paths inside the project the steps leave behind and the project
  /// should not keep — the archive a generator was downloaded as, once
  /// unpacked. Removed after the steps, before [files] are written.
  final List<String> removeAfter;

  /// [files] are written BEFORE the steps, not after: for a step that reads
  /// what the recipe writes (`cargo fetch` wants the Cargo.toml). The
  /// default is after, so a generator can fill an empty folder first.
  final bool filesFirst;

  final RunShape shape;
  final bool needsPort;

  /// Path the browser opens on a server («/docs»).
  final String? openPath;

  /// The tool whose version, as it is on this computer, is written in the
  /// files in place of [kToolVersionMark]: for a language that changes from
  /// one version to the next, so the project stays with the one it was made
  /// with. A tool of [requires]; null for the others.
  final String? pinsTool;

  /// `flutter run` device targets this recipe supports.
  final List<String> targets;

  /// Shell command templates, run inside the project folder; `{port}` is
  /// filled with the project's port. Null = the kind's default (or none).
  final String? run;
  final String? build;
  final String? test;
  final String? verify;
  final String? clean;

  /// Told to the agent building on this stack: conventions, where things go.
  final String agentNotes;

  /// The scaffold runs with the generator's own telemetry switched off:
  /// `scaffoldQuietEnv` sets a variable that a tool this recipe's steps run
  /// really reads. False for a stack whose tools have no such switch, or that
  /// runs no tool at all. The wizard's summary says «Telemetria spenta in
  /// creazione» only when this is true.
  final bool telemetryOff;

  /// First things to ask the project's chat.
  final List<String> suggestions;

  /// ArtCraft apps (ids of `craftSuite`) linked to the project at creation,
  /// in `.brainiac/craft.json`: the wizard's preset, which the person can
  /// change. Plain ids, not `CraftApp`s: the catalogue stays pure Dart.
  final List<String> craftApps;

  const Recipe({
    required this.id,
    required this.type,
    required this.kind,
    required this.label,
    required this.blurb,
    required this.files,
    this.recommended = false,
    this.experimental = false,
    this.alpha = false,
    this.verified = false,
    this.hidden = false,
    this.requires = const [],
    this.steps = const [],
    this.removeAfter = const [],
    this.filesFirst = false,
    this.shape = RunShape.none,
    this.needsPort = false,
    this.openPath,
    this.pinsTool,
    this.targets = const [],
    this.run,
    this.build,
    this.test,
    this.verify,
    this.clean,
    this.agentNotes = '',
    this.suggestions = const [],
    this.craftApps = const [],
    this.telemetryOff = false,
  });

  bool get usesNetwork => steps.any((s) => s.network);
}

/// Where a recipe's files want the version of [Recipe.pinsTool].
const kToolVersionMark = '__TOOL_VERSION__';

/// Binary → the tool that provides it. A step's argv[0] must map to a tool
/// the recipe declares in [Recipe.requires] (git is the wizard's own).
const stepBinaries = <String, String>{
  'flutter': 'flutter',
  'dart': 'dart',
  'npm': 'node',
  'npx': 'node',
  'node': 'node',
  'bun': 'bun',
  'bunx': 'bun',
  'uv': 'uv',
  'go': 'go',
  'cmake': 'cmake',
  'cargo': 'cargo',
  'blood': 'blood',
  'curl': 'curl',
  'unzip': 'unzip',
  'git': 'git',
};

Map<String, String> noFiles(RecipeContext _) => const {};
