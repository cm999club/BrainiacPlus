import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/platform/host_os.dart';
import '../../../../core/platform/package_service.dart';
import '../../../../core/platform/system_install.dart';
import '../../../../core/widgets/install/system_install_flow.dart';
import '../../../../core/project_recipes/app_type.dart';
import '../../../../core/project_recipes/catalogue.dart';
import '../../../../core/project_recipes/name_from_idea.dart';
import '../../../../core/project_recipes/plan_recipe.dart';
import '../../../../core/project_recipes/postgres_addon.dart';
import '../../../../core/project_recipes/recipe.dart';
import '../../../../core/services/port_allocator.dart';
import '../../../../core/services/toolchain_probe.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/glass_chips.dart';
import '../../../settings/providers/extended_settings_provider.dart';
import '../../../settings/providers/llm_client_provider.dart';
import '../../controllers/projects_provider.dart';
import '../../providers/last_creation.dart';
import '../../providers/project_creation_controller.dart';
import '../../services/buildable_recipes.dart';
import '../../services/project_architect.dart';
import '../../../../core/project_recipes/slug.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../hud/hud_theme.dart';
import 'recipe_l10n.dart';
import 'craft_apps_picker.dart';
import 'plan_checks.dart';
import 'plan_draft.dart';
import 'step_idea.dart';
import '../../../../core/platform/primary_shortcut.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// The tools a recipe needs, probed (with the version when it asks a
/// minimum). Invalidated by «Ricontrolla».
final recipeToolsProvider = FutureProvider.family<List<ToolCheck>, String>((
  ref,
  recipeId,
) async {
  final recipe = recipeById(recipeId);
  if (recipe == null) return const [];
  final probe = ref.watch(toolchainProbeProvider);
  return [
    for (final r in recipe.requires) await probe.check(r.tool, min: r.min),
  ];
});

/// Whether Docker is here, for the PostgreSQL option.
final dockerCheckProvider = FutureProvider<ToolCheck>(
  (ref) => ref.watch(toolchainProbeProvider).check('docker'),
);

/// How the wizard installs a missing toolchain: one `apt install` for the
/// whole list, through polkit's own dialog. A seam so tests never reach apt.
final packageInstallerProvider =
    Provider<Future<PackageActionResult> Function(List<String>)>(
      (ref) => PackageService().installPackages,
    );

/// How «Altra cartella…» asks for a folder: the system dialog; null when
/// the user dismisses it. A seam so tests never open a real one.
final rootPickerProvider = Provider<Future<String?> Function()>(
  (ref) =>
      () => FilePicker.platform.getDirectoryPath(),
);

/// An apt install is running from some stack row. Rows that share a missing
/// tool must not start a second one beside it: apt takes one lock, and the
/// second polkit dialog would only confuse.
final aptInstallRunningProvider = StateProvider<bool>((ref) => false);

/// Where new projects go: ~/sviluppo first, then the last folder used,
/// then the other roots the app scans, then the folder last picked with
/// «Altra cartella…» (when it is none of those).
final creationRootsProvider = Provider<List<String>>((ref) {
  final home = userHomeDir() ?? '';
  final roots = effectiveProjectRoots(
    home: home,
    extra: ref.watch(extendedSettingsProvider.select((s) => s.projectRoots)),
  );
  final last = ref.watch(lastCreationProvider).valueOrNull?.root;
  final picked = ref.watch(lastPickedRootProvider).valueOrNull;
  final first = '$home/sviluppo';
  final all = [
    first,
    if (last != null && last != first) last,
    for (final r in roots)
      if (r != first && r != last) r,
  ];
  return [...all, if (picked != null && !all.contains(picked)) picked];
});

/// A free port in 5100–5199 for a server recipe; null until probed.
final suggestedPortProvider = FutureProvider<int?>(
  (ref) =>
      const PortAllocator().pick(used: ref.watch(usedProjectPortsProvider)),
);

/// The folder name [slug] would get under [root] without colliding:
/// `slug`, else `slug_2`, `slug_3`…
String freeSlug(String root, String slug) {
  if (!Directory('$root/$slug').existsSync()) return slug;
  for (var i = 2; i < 100; i++) {
    if (!Directory('$root/${slug}_$i').existsSync()) return '${slug}_$i';
  }
  return slug;
}

/// «2 · Piano»: stack, name, folder, what it should do, the agent's
/// instructions — and, on the right, exactly what will run and be written.
class StepPlan extends ConsumerStatefulWidget {
  final IdeaResult idea;

  /// The plan as the user left it, if they already worked on it: it wins
  /// over [idea], which only seeds a plan nobody has touched yet.
  final PlanDraft? draft;

  /// Called after every edit with the form as it stands (not for the plan
  /// as first seeded). The owner keeps the last one for [draft].
  final ValueChanged<PlanDraft>? onDraftChanged;

  /// Puts the cursor on the name when the step opens («Cambia nome e
  /// riprova»), the old name selected.
  final bool focusName;

  /// Makes the missing folder when «Creala» is pressed; may throw a
  /// [FileSystemException]. The real disk unless a test says otherwise.
  final void Function(String path)? createFolder;
  final VoidCallback onBack;
  final ValueChanged<CreationRequest> onCreate;

  const StepPlan({
    super.key,
    required this.idea,
    this.draft,
    this.onDraftChanged,
    this.focusName = false,
    this.createFolder,
    required this.onBack,
    required this.onCreate,
  });

  @override
  ConsumerState<StepPlan> createState() => _StepPlanState();
}

class _StepPlanState extends ConsumerState<StepPlan> {
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  static const maxFeatures = 6;

  late AppType _type;
  late Recipe _recipe;
  // True when [_recipe] is only a default — the type's first stack, or the
  // one a proposal fell back on because the model named none it could use —
  // not one the user, the model or the card chose: the opening check may
  // then move it.
  bool _stackByDefault = false;

  /// The stack the opening check settled on for a proposal that only fell
  /// back on one: the first this machine can build (moved there, or already
  /// on it). The banner says so for as long as it is the stack chosen.
  String? _settledRecipeId;
  late final TextEditingController _name;
  late final TextEditingController _description;
  final _features = <TextEditingController>[];
  late final TextEditingController _brief;
  final _nameFocus = FocusNode();
  late bool _showFeatures;

  /// The name was taken from the words of the idea ([nameFromIdea]), not
  /// written by the user nor by the assistant: a line under it says so
  /// until the user edits it.
  String? _nameFromIdea;

  /// Every type as a chip: only once asked with «Cambia tipo». Until then
  /// the chosen type alone, so the name sits near the top and fifteen
  /// chips don't stand between the user and «Crea progetto».
  bool _showTypes = false;

  /// The form as the owner last got it (or as it started).
  late PlanDraft _handed;
  bool? _build;

  /// PostgreSQL asked for; [_dbOn] is whether it will actually be added.
  bool _postgres = false;
  bool _dbOn = false;

  /// ArtCraft apps to link at creation: the recipe's preset, reset when the
  /// recipe changes. [_showCraft]: the picker is open (always for a
  /// creative recipe; for the others once asked, or when apps are chosen).
  List<String> _craftApps = const [];
  bool _showCraft = false;
  String? _root;

  /// Why the last «Creala» didn't make the folder; gone once another folder
  /// is picked or the next try works.
  String? _rootError;

  /// Folders chosen with «Altra cartella…» that were not among the roots,
  /// in the order they were chosen: chips after the others for as long as
  /// the step is open.
  final _picked = <String>[];
  bool _picking = false;

  /// Why the folder dialog didn't open; gone once a folder is chosen.
  String? _pickError;

  /// The brief as last composed: if the field differs, the user edited it.
  String _composed = '';
  Timer? _debounce;
  String _checkedSlug = '';
  bool _exists = false;

  /// A type change is looking for the stack to land on (its tools are
  /// being asked): no plan to create from until it has, since [_recipe] is
  /// still the old type's. [_switchSeq] tells a late answer it was overtaken.
  bool _switching = false;
  int _switchSeq = 0;

  ProjectProposal? get _proposal => widget.idea.proposal;

  @override
  void initState() {
    super.initState();
    final draft = widget.draft;
    if (draft != null) {
      _restore(draft);
    } else {
      _seed(widget.idea);
    }
    _recompose();
    _checkName();
    if (_stackByDefault) _settleOpeningStack();
    // What the owner already has (or would seed itself): only a change
    // from here on is worth handing over.
    _handed = _snapshot();
    // The name is what the plan still needs from the user: the cursor goes
    // there when it is empty or only a guess from the idea (selected, so
    // typing replaces it). A name the assistant wrote stays as it is.
    if (widget.focusName ||
        _name.text.trim().isEmpty ||
        _nameFromIdea != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _nameFocus.requestFocus();
        _name.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _name.text.length,
        );
      });
    }
  }

  /// A plan nobody has touched: from the proposal, or the card.
  void _seed(IdeaResult idea) {
    _type =
        _proposal?.type ??
        idea.recipe?.type ??
        idea.type ??
        matchAppType(idea.intent) ??
        AppType.other;
    _recipe = _proposal?.recipe ?? idea.recipe ?? defaultRecipeFor(_type)!;
    _stackByDefault =
        (_proposal?.recipeWasDefaulted ?? true) && idea.recipe == null;
    _craftApps = [..._recipe.craftApps];
    _showCraft = _craftApps.isNotEmpty;
    _root = idea.root;
    final guess = _proposal == null && idea.recipe == null
        ? nameFromIdea(idea.intent)
        : null;
    _nameFromIdea = guess;
    _name = TextEditingController(text: _proposal?.name ?? guess ?? '')
      ..addListener(_onName);
    _description = TextEditingController(
      text: _proposal?.description.isNotEmpty == true
          ? _proposal!.description
          : idea.intent,
    )..addListener(_edited);
    for (final f in _proposal?.features ?? const <String>[]) {
      _addFeature(f);
    }
    _showFeatures = _features.isNotEmpty;
    _brief = TextEditingController();
  }

  /// The plan the user left: every field back, the brief included. It
  /// counts as hand-edited exactly when it is not what the form would
  /// compose, as it did before.
  void _restore(PlanDraft d) {
    // A stack that left the catalogue falls back to its type's default.
    final known = recipeById(d.recipeId);
    _type = d.type;
    _recipe =
        known ?? defaultRecipeFor(d.type) ?? defaultRecipeFor(AppType.other)!;
    _root = d.root;
    _postgres = d.postgres;
    _craftApps = [...d.craftApps];
    _showCraft = _craftApps.isNotEmpty;
    _build = d.build;
    _settledRecipeId = d.settledRecipeId;
    _name = TextEditingController(text: d.name)..addListener(_onName);
    _description = TextEditingController(text: d.description)
      ..addListener(_edited);
    for (final f in d.features) {
      _addFeature(f);
    }
    _showFeatures = _features.isNotEmpty;
    _composed = _composeNow();
    _brief = TextEditingController(text: d.brief.isEmpty ? _composed : d.brief);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _nameFocus.dispose();
    _name.dispose();
    _description.dispose();
    _brief.dispose();
    for (final f in _features) {
      f.dispose();
    }
    super.dispose();
  }

  bool get _briefEdited => _brief.text != _composed;

  /// The switch as shown: the user's choice, else on when there is
  /// something to build and a model to build it.
  bool get _buildOn =>
      _build ??
      (_features.any((f) => f.text.trim().isNotEmpty) &&
          (ref.read(llmAvailabilityProvider).valueOrNull ?? false));

  String _composeNow() => composeBuildBrief(
    features: [for (final f in _features) f.text],
    recipe: _recipe,
    description: _description.text,
  );

  /// Rebuilds the brief from the form, unless the user wrote their own.
  void _recompose() {
    if (_briefEdited) return;
    final next = _composeNow();
    _composed = next;
    if (_brief.text != next) _brief.text = next;
    if (mounted) setState(() {});
  }

  void _addFeature([String text = '']) {
    final c = TextEditingController(text: text)..addListener(_edited);
    _features.add(c);
  }

  /// The form changed under the brief: recompose it (unless it is the
  /// user's) and tell the owner.
  void _edited() {
    _recompose();
    _emit();
  }

  PlanDraft _snapshot() => PlanDraft(
    type: _type,
    recipeId: _recipe.id,
    name: _name.text,
    root: _rootPath,
    description: _description.text,
    features: [for (final f in _features) f.text],
    brief: _brief.text,
    build: _build,
    postgres: _postgres,
    craftApps: _craftApps,
    settledRecipeId: _settledRecipeId,
  );

  /// Hands the owner the form as it stands, to keep across «Indietro»,
  /// a retry or a reopened wizard. A cursor moving or a field gaining
  /// focus changes nothing, and says nothing.
  void _emit() {
    final now = _snapshot();
    if (now == _handed) return;
    _handed = now;
    widget.onDraftChanged?.call(now);
  }

  void _onName() {
    if (_nameFromIdea != null && _name.text != _nameFromIdea) {
      _nameFromIdea = null;
    }
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), _checkName);
    setState(() {});
    _emit();
  }

  String get _rootPath => _root ?? ref.read(creationRootsProvider).first;

  void _checkName() {
    final slug = slugifyProjectName(_name.text);
    final exists =
        slug.isNotEmpty && Directory('$_rootPath/$slug').existsSync();
    if (mounted) {
      setState(() {
        _checkedSlug = slug;
        _exists = exists;
      });
    }
  }

  /// The first stack of [type] (recommended first) whose tools are all
  /// there; null when none can be built.
  Future<Recipe?> _firstBuildable(AppType type) async {
    for (final r in recipesFor(type)) {
      if (!mounted) break;
      try {
        final tools = await ref.read(recipeToolsProvider(r.id).future);
        if (tools.every((t) => t.ok)) return r;
      } catch (_) {
        // A probe that fails says nothing about this stack: look at the next.
      }
    }
    return null;
  }

  /// The stack to land on when the user changes the type: the first one
  /// this machine can build — never one it cannot. When none can be, the
  /// recommended one, and its row says how to get the tools.
  Future<Recipe> _bestRecipeFor(AppType type) async =>
      await _firstBuildable(type) ?? defaultRecipeFor(type)!;

  /// The opening stack is only a default (the type's first, or the one a
  /// proposal fell back on): when this machine cannot build it, the wizard
  /// does not open on it, it lands on the first stack that can be built, as
  /// a type change does; when none can be, it stays. Until the check ends,
  /// Create waits (the tools are pending). A choice made meanwhile wins.
  Future<void> _settleOpeningStack() async {
    final opening = _recipe;
    final seq = ++_switchSeq;
    final best = await _firstBuildable(_type);
    if (!mounted || seq != _switchSeq || _recipe != opening) return;
    if (best == null) return;
    // Already on the first stack that can be built: nothing moves. A
    // proposal's fallback that is not the recommended one is still settled,
    // so its banner says why this stack (and keeps saying it after
    // «Indietro») instead of «consigliato».
    if (best == opening &&
        (opening.recommended || _proposal?.recipeWasDefaulted != true)) {
      return;
    }
    setState(() {
      _craftApps = _presetAfter(opening, best);
      _recipe = best;
      _settledRecipeId = best.id;
    });
    _edited();
  }

  /// What the banner of a proposal that only fell back on its stack says,
  /// or null for none: only while the stack chosen is still the one the
  /// wizard chose, and never «consigliato» for one that is not. The settled
  /// case speaks of the opening: an install or a recheck can later make a
  /// stack above it buildable, and nothing recomputes the banner.
  String? get _defaultedBanner {
    final p = _proposal;
    if (p == null || !p.recipeWasDefaulted) return null;
    // Picked by hand, or a type change landed elsewhere: the user's choice,
    // nothing to claim about it.
    if (_recipe.id != (_settledRecipeId ?? p.recipe.id)) return null;
    if (_settledRecipeId != null) {
      return _t.nppPickedFirst;
    }
    if (p.recipe.recommended) return _t.nppPickedRecommended;
    return _t.nppPicked;
  }

  /// The apps once the stack moves from [from] to [to]: [to]'s preset while
  /// the user left [from]'s alone, else what they ticked.
  List<String> _presetAfter(Recipe from, Recipe to) =>
      listEquals(_craftApps, from.craftApps) ? [...to.craftApps] : _craftApps;

  Future<void> _changeType(AppType type) async {
    if (type == _type) return;
    final seq = ++_switchSeq;
    setState(() {
      _type = type;
      _switching = true;
    });
    try {
      final best = await _bestRecipeFor(type);
      // Overtaken by a later change, or the step is gone.
      if (!mounted || seq != _switchSeq) return;
      await _pickRecipe(best);
    } finally {
      if (mounted && seq == _switchSeq) {
        setState(() => _switching = false);
        // The type changed even when the stack did not.
        _emit();
      }
    }
  }

  Future<void> _pickRecipe(Recipe r) async {
    if (r == _recipe) return;
    if (_briefEdited && _buildOn) {
      final again = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          backgroundColor: HudTheme.background,
          title: Text(_t.nppRecomposeTitle),
          content: Text(_t.nppRecomposeBody),
          actions: [
            TextButton(
              key: const ValueKey('np.keepBrief'),
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(_t.nppKeepMine),
            ),
            FilledButton(
              key: const ValueKey('np.recompose'),
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(_t.nppRecompose),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (again == true) _composed = _brief.text;
    }
    setState(() {
      _craftApps = _presetAfter(_recipe, r);
      _recipe = r;
      if (_craftApps.isNotEmpty) _showCraft = true;
    });
    _edited();
  }

  RecipePlan? _plan(int? port) {
    final slug = slugifyProjectName(_name.text);
    if (slug.isEmpty) return null;
    try {
      return planRecipe(
        _recipe,
        slug: slug,
        root: _rootPath,
        name: _name.text.trim(),
        description: _description.text.trim(),
        port: port,
        craftApps: _craftApps,
      );
    } on RecipePlanError {
      return null;
    }
  }

  /// The [base] roots, then the folders picked here and, last, a chosen
  /// folder none of those knows (a restored draft's): a folder that is the
  /// choice must be a chip, or the choice would be invisible. The picked
  /// ones keep their place when the memory later lists them in [base] too,
  /// so a chip never moves under the cursor.
  List<String> _rootsWith(List<String> base) => [
    for (final r in base)
      if (!_picked.contains(r)) r,
    ..._picked,
    if (_root != null && !base.contains(_root) && !_picked.contains(_root))
      _root!,
  ];

  @override
  Widget build(BuildContext context) {
    final roots = _rootsWith(ref.watch(creationRootsProvider));
    final root = _root ?? roots.first;
    final toolsAsync = ref.watch(recipeToolsProvider(_recipe.id));
    final toolsPending = toolsAsync.isLoading;
    final toolsFailed = toolsAsync.hasError && !toolsPending;
    final tools = toolsFailed ? null : toolsAsync.valueOrNull;
    final port = _recipe.needsPort
        ? ref.watch(suggestedPortProvider).valueOrNull
        : null;
    ref.watch(llmAvailabilityProvider);
    final build = _buildOn;
    final docker = supportsPostgres(_recipe)
        ? ref.watch(dockerCheckProvider).valueOrNull
        : null;
    _dbOn = _postgres && docker != null && docker.ok;
    final plan = _plan(port);
    final rootExists = Directory(root).existsSync();
    final slug = slugifyProjectName(_name.text);
    // A server stack has no plan without a port, but that is its own
    // reason below, not a plan still being prepared.
    final planBuilt =
        !_switching &&
        (plan != null ||
            (slug.isNotEmpty && _recipe.needsPort && port == null));
    final blocked = createBlockedReason(
      hasName: slug.isNotEmpty,
      planBuilt: planBuilt,
      toolsPending: toolsPending,
      toolsFailed: toolsFailed,
      unusableTools: [
        for (final t in tools ?? const <ToolCheck>[])
          if (!t.ok) t,
      ],
      nameCheckPending: slug != _checkedSlug,
      folderExists: _exists,
      folder: slug,
      needsPort: _recipe.needsPort,
      port: port,
      l10n: context.l10n,
    );
    final canCreate = blocked == null;

    void create() {
      if (!canCreate) return;
      // A folder of projects that is not there yet is made now, with the
      // project: pressing «Crea progetto» is the consent. If the disk says
      // no, the reason shows under the chip and nothing starts.
      if (!Directory(root).existsSync() && !_createRoot(root)) return;
      widget.onCreate(
        CreationRequest(
          recipe: _recipe,
          name: _name.text.trim(),
          root: root,
          description: _description.text.trim(),
          features: [
            for (final f in _features)
              if (f.text.trim().isNotEmpty) f.text.trim(),
          ],
          agentBrief: build ? _brief.text.trim() : '',
          postgres: _dbOn,
          craftApps: _craftApps,
        ),
      );
    }

    final form = _form(roots, root, rootExists, tools, port, build, create);
    final summary = _summary(plan, port);

    return CallbackShortcuts(
      bindings: {primaryActivator(LogicalKeyboardKey.enter): create},
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) => c.maxWidth >= 720
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 3,
                          child: SingleChildScrollView(
                            key: const ValueKey('np.plan'),
                            padding: const EdgeInsets.fromLTRB(24, 8, 16, 16),
                            child: form,
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(0, 8, 24, 16),
                            child: summary,
                          ),
                        ),
                      ],
                    )
                  : SingleChildScrollView(
                      key: const ValueKey('np.plan'),
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [form, const SizedBox(height: 20), summary],
                      ),
                    ),
            ),
          ),
          _footer(canCreate, blocked, create),
        ],
      ),
    );
  }

  // ─── Form ────────────────────────────────────────────────────────────

  /// «Creala»: the disk may say no (permissions, a file in the way, a full
  /// disk) — then the reason is shown under the chip instead of thrown.
  bool _createRoot(String root) {
    String? error;
    try {
      (widget.createFolder ?? _makeFolder)(root);
    } on FileSystemException catch (e) {
      final os = e.osError?.message.trim() ?? '';
      final why = os.isNotEmpty
          ? os
          : e.message.trim().isEmpty
          ? _t.nppUnknownReason
          : e.message.trim();
      error = _t.nppCannotCreate(tildePath(root), why);
    }
    if (mounted) setState(() => _rootError = error);
    return error == null;
  }

  static void _makeFolder(String path) =>
      Directory(path).createSync(recursive: true);

  /// «Altra cartella…»: the system's folder dialog. A folder becomes a chip,
  /// the chosen one, and is kept for next time; dismissing the dialog
  /// changes nothing. The dialog can fail to open (no zenity, no portal):
  /// then the reason is shown, not thrown.
  Future<void> _pickRoot() async {
    if (_picking) return;
    setState(() => _picking = true);
    final known = ref.read(creationRootsProvider);
    String? picked;
    try {
      picked = await ref.read(rootPickerProvider)();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _picking = false;
        _pickError = _pickFailure(e, _t);
      });
      return;
    }
    if (!mounted) return;
    final chosen = picked;
    setState(() {
      _picking = false;
      if (chosen != null && chosen.isNotEmpty) {
        // A root that was already a chip stays where it is.
        if (!known.contains(chosen) && !_picked.contains(chosen)) {
          _picked.add(chosen);
        }
        _root = chosen;
        _rootError = null;
        _pickError = null;
      }
    });
    if (chosen == null || chosen.isEmpty) return;
    _checkName();
    _emit();
    unawaited(_rememberPick(chosen, ProviderScope.containerOf(context)));
  }

  /// The dialog's failure in plain words: the thrown value's reason without
  /// its type («Exception: niente zenity» → «niente zenity»).
  static String _pickFailure(Object e, AppLocalizations t) {
    final raw = e is PlatformException ? (e.message ?? '') : '$e';
    final reason = raw
        .replaceFirst(RegExp(r'^\w*(Exception|Error): '), '')
        .trim();
    return reason.isEmpty ? t.nppPickerFailed : t.nppPickerFailedWhy(reason);
  }

  /// Keeps [root] as the folder last picked, in its own preference — not as
  /// a creation: «Come l'ultima volta» is written only by one. Offered as a
  /// chip the next time the plan opens. The [container] is taken before the
  /// wait: a wizard closed meanwhile must still refresh the memory. A
  /// convenience, so a store that fails must not undo the choice.
  Future<void> _rememberPick(String root, ProviderContainer container) async {
    try {
      await LastPickedRoot.save(root);
      container.invalidate(lastPickedRootProvider);
    } catch (_) {
      // Remembered next time, or not.
    }
  }

  static const _label = TextStyle(
    color: Colors.white70,
    fontSize: 12,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.4,
  );

  /// «App del progetto» for a creative recipe, open; «App ArtCraft» for any
  /// other, behind a button until asked (flatpak is read only then).
  Widget _craftSection() {
    final creative = _recipe.type == AppType.creative;
    if (!creative && !_showCraft) {
      return _section(_t.nppCraftApps, [
        TextButton.icon(
          key: const ValueKey('np.craftOpen'),
          onPressed: () => setState(() => _showCraft = true),
          icon: const Icon(AppIcons.palette, size: 16),
          label: Text(_t.nppLinkCraft),
        ),
      ]);
    }
    return _section(creative ? _t.nppProjectApps : _t.nppCraftApps, [
      Text(
        _t.nppLinkHint,
        style: TextStyle(color: Colors.white70, fontSize: 12),
      ),
      const SizedBox(height: 8),
      CraftAppsPicker(
        selected: _craftApps,
        onChanged: (apps) {
          setState(() => _craftApps = apps);
          _emit();
        },
      ),
    ]);
  }

  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title.toUpperCase(), style: _label),
        const SizedBox(height: 8),
        ...children,
      ],
    ),
  );

  InputDecoration _field({String? hint, String? helper}) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: Colors.white60),
    helperText: helper,
    helperStyle: const TextStyle(color: Colors.white70),
    isDense: true,
    filled: true,
    fillColor: Colors.white.withValues(alpha: 0.05),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide.none,
    ),
  );

  Widget _form(
    List<String> roots,
    String root,
    bool rootExists,
    List<ToolCheck>? tools,
    int? port,
    bool build,
    VoidCallback create,
  ) {
    final slug = slugifyProjectName(_name.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _t.nppPlan,
          style: TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.w700,
          ),
        ),
        if (_defaultedBanner case final banner?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              banner,
              key: const ValueKey('np.defaulted'),
              style: const TextStyle(color: HudTheme.amber),
            ),
          ),
        const SizedBox(height: 14),
        _section(_t.nppName, [
          TextField(
            key: const ValueKey('np.name'),
            controller: _name,
            focusNode: _nameFocus,
            style: const TextStyle(color: Colors.white),
            decoration: _field(hint: 'bollette_bot'),
            onSubmitted: (_) => create(),
          ),
          const SizedBox(height: 6),
          if (_nameFromIdea != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Row(
                key: const ValueKey('np.nameFromIdea'),
                children: [
                  const Icon(AppIcons.sparkles, size: 13, color: Neon.lilac),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _t.nppNameFromIdea,
                      style: const TextStyle(color: Neon.lilac, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          if (_name.text.trim().isNotEmpty && slug.isEmpty)
            Text(
              _t.nppNeedLetter,
              key: ValueKey('np.nameIssue'),
              style: TextStyle(color: HudTheme.amber, fontSize: 12),
            )
          else if (slug.isNotEmpty && slug == _checkedSlug && _exists)
            Row(
              children: [
                Flexible(
                  child: Text(
                    _t.nppExists,
                    key: ValueKey('np.nameIssue'),
                    style: TextStyle(color: HudTheme.amber, fontSize: 12),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  key: const ValueKey('np.nameFix'),
                  onPressed: () => _name.text = freeSlug(root, slug),
                  child: Text(_t.nppUse(freeSlug(root, slug))),
                ),
              ],
            )
          else if (slug.isNotEmpty)
            Text(
              _t.nppFolder(tildePath('$root/$slug')),
              key: const ValueKey('np.path'),
              style: const TextStyle(
                color: Colors.white70,
                fontFamily: 'monospace',
                fontSize: 12,
              ),
            ),
        ]),
        _section(_t.nppWhere, [
          GlassChipTheme(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (i, r) in roots.indexed)
                  Tooltip(
                    message: r,
                    child: ChoiceChip(
                      key: ValueKey('np.root.$i'),
                      label: Text(tildePath(r)),
                      selected: r == root,
                      onSelected: (_) {
                        setState(() {
                          _root = r;
                          _rootError = null;
                          _pickError = null;
                        });
                        _checkName();
                        _emit();
                      },
                    ),
                  ),
                // On while the dialog is open too: _pickRoot opens one at a
                // time, and a chip that is off is painted at 38 %, where no
                // label reads on the glass.
                ActionChip(
                  key: const ValueKey('np.rootPick'),
                  avatar: const Icon(AppIcons.folderOpen, size: 15),
                  iconTheme: GlassChips.avatar(),
                  label: Text(_t.nppOtherFolder),
                  onPressed: _pickRoot,
                ),
              ],
            ),
          ),
          if (_pickError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _pickError!,
                key: const ValueKey('np.rootPickError'),
                style: const TextStyle(color: HudTheme.danger, fontSize: 12),
              ),
            ),
          if (!rootExists) ...[
            Row(
              children: [
                Flexible(
                  child: Text(
                    _t.nppNoFolder,
                    key: ValueKey('np.rootMissing'),
                    style: TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ),
                TextButton(
                  key: const ValueKey('np.rootCreate'),
                  onPressed: () => _createRoot(root),
                  child: Text(_t.nppCreateIt),
                ),
              ],
            ),
            if (_rootError != null)
              Text(
                _rootError!,
                key: const ValueKey('np.rootCreateError'),
                style: const TextStyle(color: HudTheme.danger, fontSize: 12),
              ),
          ],
        ]),
        // The chips of Tipo and Dove sit on the glass in the light theme
        // too: there they were white pills on the night, and the chosen one
        // black on violet, 3.7:1.
        _section(_t.nppType, [
          GlassChipTheme(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in AppType.values)
                  if (defaultRecipeFor(t) != null && (_showTypes || t == _type))
                    ChoiceChip(
                      key: ValueKey('np.planType.${t.name}'),
                      avatar: Icon(appTypeIcon(t), size: 15),
                      iconTheme: GlassChips.avatar(selected: t == _type),
                      label: Text(t.labelIn(_t)),
                      selected: t == _type,
                      onSelected: (_) => _changeType(t),
                    ),
                if (!_showTypes)
                  ActionChip(
                    key: const ValueKey('np.typeChange'),
                    avatar: const Icon(AppIcons.edit, size: 15),
                    iconTheme: GlassChips.avatar(),
                    label: Text(_t.nppChangeType),
                    onPressed: () => setState(() => _showTypes = true),
                  ),
              ],
            ),
          ),
        ]),
        _section(_t.nppStack, [
          for (final r in recipesFor(_type))
            _StackRow(
              // One state per stack: an install note must not follow the
              // row when another type reuses its place.
              key: ValueKey('np.row.${r.id}'),
              recipe: r,
              selected: r == _recipe,
              onTap: () => _pickRecipe(r),
            ),
        ]),
        _section(_t.nppDescription, [
          TextField(
            key: const ValueKey('np.description'),
            controller: _description,
            minLines: 1,
            maxLines: 3,
            style: const TextStyle(color: Colors.white),
            decoration: _field(hint: _t.nppDescriptionHint),
          ),
        ]),
        if (_recipe.needsPort || supportsPostgres(_recipe))
          _section(_t.nppOptions, [
            if (_recipe.needsPort)
              Text(
                port == null ? _t.nppFindingPort : _t.nppPortFree('$port'),
                key: const ValueKey('np.port'),
                style: const TextStyle(
                  color: Colors.white70,
                  fontFamily: 'monospace',
                  fontSize: 12,
                ),
              ),
            if (supportsPostgres(_recipe)) _postgresSwitch(),
          ]),
        _section(_t.nppWhatItDoes, [
          if (!_showFeatures)
            TextButton.icon(
              key: const ValueKey('np.addFeatures'),
              onPressed: () {
                setState(() {
                  _showFeatures = true;
                  if (_features.isEmpty) _addFeature();
                });
                _emit();
              },
              icon: const Icon(AppIcons.add, size: 16),
              label: Text(_t.nppAddFeatures),
            )
          else ...[
            for (final (i, f) in _features.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: ValueKey('np.feature.$i'),
                        controller: f,
                        style: const TextStyle(color: Colors.white),
                        decoration: _field(hint: _t.nppFeatureHint),
                      ),
                    ),
                    IconButton(
                      tooltip: _t.nppRemove,
                      icon: const Icon(AppIcons.close, size: 16),
                      color: Colors.white70,
                      onPressed: () {
                        setState(() => _features.removeAt(i).dispose());
                        _edited();
                      },
                    ),
                  ],
                ),
              ),
            if (_features.length < maxFeatures)
              TextButton.icon(
                key: const ValueKey('np.moreFeatures'),
                onPressed: () {
                  setState(_addFeature);
                  _emit();
                },
                icon: const Icon(AppIcons.add, size: 16),
                label: Text(_t.nppAnother),
              ),
          ],
        ]),
        _craftSection(),
        _section(_t.nppBuild, [
          SwitchListTile(
            key: const ValueKey('np.build'),
            contentPadding: EdgeInsets.zero,
            value: build,
            onChanged: (v) {
              setState(() => _build = v);
              _emit();
            },
            title: Text(
              _t.nppAgentBuilds,
              style: TextStyle(color: Colors.white),
            ),
            subtitle: Text(
              _t.nppAgentBuildsHint,
              style: TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
          if (build) ...[
            const SizedBox(height: 6),
            Text(_t.nppAgentInstructions, style: _label),
            const SizedBox(height: 6),
            TextField(
              key: const ValueKey('np.brief'),
              controller: _brief,
              minLines: 4,
              maxLines: 12,
              onChanged: (_) {
                setState(() {});
                _emit();
              },
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: _field(
                hint: _t.nppAddOneFeature,
                helper: _briefEdited ? _t.nppEditedByYou : _t.nppExactly,
              ),
            ),
          ],
        ]),
      ],
    );
  }

  Widget _postgresSwitch() {
    final docker = ref.watch(dockerCheckProvider).valueOrNull;
    final missing = docker != null && !docker.ok;
    return SwitchListTile(
      key: const ValueKey('np.postgres'),
      contentPadding: EdgeInsets.zero,
      value: _dbOn,
      onChanged: missing
          ? null
          : (v) {
              setState(() => _postgres = v);
              _emit();
            },
      title: const Text(
        'PostgreSQL in Docker',
        style: TextStyle(color: Colors.white),
      ),
      subtitle: Text(
        missing ? _t.nppNeedDocker(docker.installHint) : _t.nppPgHint,
        style: TextStyle(
          color: missing ? HudTheme.amber : Colors.white70,
          fontSize: 12,
        ),
      ),
    );
  }

  // ─── Riepilogo ───────────────────────────────────────────────────────

  Widget _summary(RecipePlan? plan, int? port) {
    const mono = TextStyle(
      color: Colors.white,
      fontFamily: 'monospace',
      fontSize: 12,
    );
    final files = <String>[
      if (plan != null) ...plan.files.keys,
      '.brainiac/rules.md',
      '.brainiac/project.json',
      if (_features.any((f) => f.text.trim().isNotEmpty)) '.brainiac/plan.md',
      if (_dbOn) ...['compose.yaml', _t.nppEnvNever, '.env.example'],
    ];
    return Container(
      key: const ValueKey('np.summary'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_t.nppSummary, style: _label),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text(_t.nppWillRun, style: _label)),
              if (plan != null && plan.steps.isNotEmpty)
                TextButton.icon(
                  key: const ValueKey('np.copyCommands'),
                  onPressed: () => Clipboard.setData(
                    ClipboardData(
                      text: [
                        for (final s in plan.steps)
                          'cd ${s.cwd} && ${s.display}',
                      ].join('\n'),
                    ),
                  ),
                  icon: const Icon(AppIcons.copy, size: 14),
                  label: Text(_t.nppCopyCommands),
                ),
            ],
          ),
          if (plan == null)
            Text(
              _t.nppNameForCommands,
              style: TextStyle(color: Colors.white70, fontSize: 12),
            )
          else if (plan.steps.isEmpty)
            Text(
              _t.nppNoCommands,
              style: TextStyle(color: Colors.white70, fontSize: 12),
            )
          else
            for (final s in plan.steps)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 20,
                      child: s.network
                          ? Tooltip(
                              message: _t.nppDownloads,
                              child: Icon(
                                AppIcons.network,
                                size: 13,
                                color: HudTheme.accent,
                              ),
                            )
                          : null,
                    ),
                    Expanded(child: SelectableText(s.display, style: mono)),
                  ],
                ),
              ),
          const SizedBox(height: 12),
          Text(_t.nppWillWrite, style: _label),
          const SizedBox(height: 4),
          for (final f in files) Text(f, style: mono),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              if (_recipe.telemetryOff) _Tag(_t.nppNoTelemetry),
              if (port != null) _Tag(_t.nppPortLocal('$port')),
              if (_dbOn) _Tag(_t.nppPgLocal),
              const _Tag('Git'),
            ],
          ),
        ],
      ),
    );
  }

  /// «Indietro» and «Crea progetto»; when the button is off, the reason
  /// under it. The line keeps its height when there is nothing to say, so
  /// the form above does not jump while the name is being checked.
  Widget _footer(
    bool canCreate,
    String? blocked,
    VoidCallback create,
  ) => Container(
    padding: const EdgeInsets.fromLTRB(16, 10, 24, 6),
    decoration: BoxDecoration(
      border: Border(
        top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: TextButton(
                key: const ValueKey('np.back'),
                onPressed: widget.onBack,
                child: Text(_t.commonBack, overflow: TextOverflow.ellipsis),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Tooltip(
                message: context.l10n.npKeysEnter(
                  primaryLabel(key: LogicalKeyboardKey.enter),
                ),
                child: FilledButton.icon(
                  key: const ValueKey('np.create'),
                  onPressed: canCreate ? create : null,
                  icon: const Icon(AppIcons.play, size: 16),
                  label: Text(_t.nppCreate, overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
          ],
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 22),
          child: Align(
            alignment: Alignment.centerRight,
            child: blocked == null
                ? null
                : Text(
                    blocked,
                    key: const ValueKey('np.create-blocked'),
                    textAlign: TextAlign.right,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
          ),
        ),
      ],
    ),
  );
}

class _Tag extends StatelessWidget {
  final String text;
  const _Tag(this.text);

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(
      text,
      style: const TextStyle(color: Colors.white70, fontSize: 11),
    ),
  );
}

/// One stack: radio, label, blurb, badges, and its tools as probed. A
/// stack whose tools are missing is greyed out and says how to get them: a
/// command to copy and, when apt has every missing tool, «Installa (apt)».
class _StackRow extends ConsumerStatefulWidget {
  final Recipe recipe;
  final bool selected;
  final VoidCallback onTap;

  const _StackRow({
    super.key,
    required this.recipe,
    required this.selected,
    required this.onTap,
  });

  @override
  ConsumerState<_StackRow> createState() => _StackRowState();
}

class _StackRowState extends ConsumerState<_StackRow> {
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  bool _installing = false;

  /// What the last install attempt ended with, until the tools or a new
  /// «Ricontrolla» say otherwise.
  String? _note;

  Recipe get _recipe => widget.recipe;

  void _recheck() {
    ref.read(toolchainProbeProvider).clear();
    ref.invalidate(recipeToolsProvider);
    ref.invalidate(missingKindsProvider);
    ref.invalidate(buildableRecipesProvider);
  }

  /// The packages one install would bring, or null when apt can't cover
  /// everything that is wrong (a half install helps nobody, and a tool
  /// that is only too old isn't fixed by installing it again).
  List<String>? _packagesFor(List<ToolCheck> missing) {
    if (missing.isEmpty || missing.any((t) => t.state != ToolState.missing)) {
      return null;
    }
    final ids = [for (final t in missing) t.tool];
    if (_os == HostOs.linux) return aptPackagesFor(ids);
    // Off Linux: Homebrew or winget, when one recipe covers them all and
    // its package manager is there.
    final recipe = _recipeOffLinux(ids);
    if (recipe == null) return null;
    final installer = ref.read(systemInstallerProvider);
    return installer.unavailableReason(recipe) == null ? recipe.packages : null;
  }

  HostOs get _os => ref.read(hostOsProvider);

  InstallRecipe? _recipeOffLinux(List<String> ids) =>
      _os == HostOs.linux ? null : combinedRecipe(ids, _os);

  /// How to get a missing tool here: on Linux the hint of its spec, on a
  /// Mac or on Windows the command of this system, never an apt line.
  String _hint(ToolCheck t) {
    if (_os == HostOs.linux) return t.installHint;
    final r = installRecipeFor(t.tool, _os);
    return r?.command ?? r?.url ?? t.installHint;
  }

  /// The package manager one click goes through here.
  String get _manager => switch (_os) {
    HostOs.macos => 'Homebrew',
    HostOs.windows => 'winget',
    _ => 'apt',
  };

  Future<bool> _confirm(List<String> packages) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('np.install-dialog'),
        backgroundColor: HudTheme.background,
        title: Text(
          _os == HostOs.linux
              ? _t.nppAptTitle
              : _t.sysInstallTitle(packages.join(', ')),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_os == HostOs.linux ? _t.nppAptBody : _t.sysInstallBody),
            const SizedBox(height: 10),
            for (final p in packages) Text('• $p'),
          ],
        ),
        actions: [
          TextButton(
            key: const ValueKey('np.install-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(_t.commonCancel),
          ),
          FilledButton(
            key: const ValueKey('np.install-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(_t.commonInstall),
          ),
        ],
      ),
    );
    return yes == true;
  }

  /// Asks, installs through polkit, then looks again: the stack becomes
  /// selectable only if the probe finds the tools, never on the install's
  /// word alone.
  Future<void> _install(List<String> packages, List<String> toolIds) async {
    if (!await _confirm(packages) || !mounted) return;
    final running = ref.read(aptInstallRunningProvider.notifier);
    if (running.state) return;
    running.state = true;
    setState(() {
      _installing = true;
      _note = null;
    });
    PackageActionResult result;
    try {
      final recipe = _recipeOffLinux(toolIds);
      result = recipe == null
          ? await ref.read(packageInstallerProvider)(packages)
          : await ref.read(systemInstallerProvider).run(recipe);
    } catch (e) {
      result = PackageActionResult(
        ok: false,
        message: _t.nppInstallFailed('$e'),
      );
    } finally {
      running.state = false;
    }
    if (!mounted) return;
    if (!result.ok) {
      setState(() {
        _installing = false;
        _note = result.cancelled ? _t.nppInstallCancelled : result.message;
      });
      return;
    }
    _recheck();
    List<ToolCheck> after;
    try {
      after = await ref.read(recipeToolsProvider(_recipe.id).future);
    } catch (_) {
      after = const [];
    }
    if (!mounted) return;
    setState(() {
      _installing = false;
      _note = _afterInstall(after);
    });
  }

  /// What to tell when the install went through: null if the tools are
  /// there now.
  String? _afterInstall(List<ToolCheck> after) {
    final gone = [
      for (final t in after)
        if (t.state == ToolState.missing) t.tool,
    ];
    if (gone.isNotEmpty) {
      return gone.length == 1
          ? _t.nppInstalledMissing1(gone.first)
          : _t.nppInstalledMissingN(gone.join(', '));
    }
    for (final t in after) {
      if (t.state == ToolState.tooOld) {
        return _t.nppInstalledTooOld(
          '${t.tool}${t.found == null ? '' : ' ${t.found}'}',
          '${t.need}',
        );
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final recipe = _recipe;
    final selected = widget.selected;
    final probe = ref.watch(recipeToolsProvider(recipe.id));
    // Looking (again, after «Ricontrolla», too): not a row to pick yet.
    final probing = probe.isLoading;
    final failed = probe.hasError && !probing;
    final tools = failed ? null : probe.valueOrNull;
    final missing = [
      for (final t in tools ?? const <ToolCheck>[])
        if (!t.ok) t,
    ];
    final usable = tools != null && missing.isEmpty && !probing;
    final network = recipe.steps.any((s) => s.network);
    final packages = _packagesFor(missing);
    final busy = ref.watch(aptInstallRunningProvider);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected
            ? HudTheme.accent.withValues(alpha: 0.12)
            : Colors.white.withValues(alpha: 0.03),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: selected
                ? HudTheme.accent
                : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: InkWell(
          key: ValueKey('np.stack.${recipe.id}'),
          borderRadius: BorderRadius.circular(10),
          onTap: usable ? widget.onTap : null,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  selected ? AppIcons.check : AppIcons.toggleOff,
                  size: 16,
                  color: selected ? HudTheme.accent : Colors.white70,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        recipe.labelIn(_t),
                        style: TextStyle(
                          color: usable ? Colors.white : Colors.white70,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        recipe.blurbIn(_t),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (recipe.recommended) _Tag(_t.nppRecommended),
                          if (recipe.experimental || !recipe.verified)
                            _Tag(_t.nppExperimental),
                          if (network) _Tag(_t.nppDownloads),
                          for (final t in tools ?? const <ToolCheck>[])
                            _Tag(
                              '${t.tool}${t.found == null ? '' : ' ${t.found}'} '
                              '${t.ok ? '✓' : '✕'}',
                            ),
                          if (probing)
                            const SizedBox(
                              key: ValueKey('np.stack-probing'),
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                        ],
                      ),
                      if (failed) ...[
                        const SizedBox(height: 6),
                        Text(
                          _t.npbToolsFailed,
                          key: ValueKey('np.probe-error.${recipe.id}'),
                          style: const TextStyle(
                            color: HudTheme.amber,
                            fontSize: 12,
                          ),
                        ),
                        TextButton(
                          key: ValueKey('np.recheck.${recipe.id}'),
                          onPressed: _recheck,
                          child: Text(_t.wzRecheck),
                        ),
                      ],
                      if (missing.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        for (final t in missing)
                          Text(
                            t.state == ToolState.tooOld
                                ? _t.nppTooOld(
                                    t.tool,
                                    '${t.found}',
                                    '${t.need}',
                                    _hint(t),
                                  )
                                : _t.nppMissing(t.tool, _hint(t)),
                            key: ValueKey('np.missing.${recipe.id}.${t.tool}'),
                            style: const TextStyle(
                              color: HudTheme.amber,
                              fontSize: 12,
                            ),
                          ),
                        if (_note != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              _note!,
                              key: ValueKey('np.install-note.${recipe.id}'),
                              maxLines: 6,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: HudTheme.amber,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        Wrap(
                          spacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (packages != null)
                              TextButton.icon(
                                key: const ValueKey('np.install-apt'),
                                onPressed: busy
                                    ? null
                                    : () => _install(packages, [
                                        for (final t in missing) t.tool,
                                      ]),
                                icon: _installing
                                    ? const SizedBox(
                                        key: ValueKey('np.installing'),
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(AppIcons.download, size: 14),
                                label: Text(
                                  _os == HostOs.linux
                                      ? _t.nppInstallApt
                                      : _t.sysInstallVia(_manager),
                                ),
                              ),
                            TextButton(
                              onPressed: () => Clipboard.setData(
                                ClipboardData(
                                  text: missing.map(_hint).join('\n'),
                                ),
                              ),
                              child: Text(_t.nppCopyCommand),
                            ),
                            TextButton(
                              key: ValueKey('np.recheck.${recipe.id}'),
                              onPressed: () {
                                setState(() => _note = null);
                                _recheck();
                              },
                              child: Text(_t.wzRecheck),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
