import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../../core/platform/primary_shortcut.dart';
import '../../../../core/project_recipes/app_type.dart';
import '../../../../core/project_recipes/catalogue.dart';
import '../../../../core/project_recipes/name_from_idea.dart';
import '../../../../core/project_recipes/plan_recipe.dart';
import '../../../../core/project_recipes/postgres_addon.dart';
import '../../../../core/project_recipes/project_outcome.dart';
import '../../../../core/project_recipes/recipe.dart';
import '../../../../core/project_recipes/slug.dart';
import '../../../../core/services/port_allocator.dart';
import '../../../../core/services/toolchain_probe.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/glass_chips.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../../core/widgets/dialogs/room_dialog.dart';
import '../../../../core/widgets/outcomes/outcome_brief.dart';
import '../../../../core/widgets/outcomes/outcome_choices.dart';
import '../../../../core/widgets/outcomes/outcome_words.dart';
import '../../../ai_assistant/models/project_squad.dart';
import '../../../settings/providers/extended_settings_provider.dart';
import '../../../settings/providers/llm_client_provider.dart';
import '../../controllers/projects_provider.dart';
import '../../providers/last_creation.dart';
import '../../providers/project_creation_controller.dart';
import '../../services/free_project_name.dart';
import '../../services/project_architect.dart';
import '../hud/hud_theme.dart';
import 'assistant_ask.dart';
import 'craft_apps_picker.dart';
import 'materials_field.dart';
import 'outcome_preview.dart';
import 'plan_checks.dart';
import 'plan_draft.dart';
import 'plan_summary.dart';
import 'recipe_l10n.dart';
import 'stack_row.dart';
import 'step_idea.dart';
import 'team_field.dart';

export 'stack_row.dart'
    show
        aptInstallRunningProvider,
        dockerCheckProvider,
        packageInstallerProvider,
        recipeToolsProvider;

/// How «Altra cartella…» asks for a folder: the system dialog; null when
/// the user dismisses it. A seam so tests never open a real one.
final rootPickerProvider = Provider<Future<String?> Function()>(
  (ref) =>
      () => FilePicker.platform.getDirectoryPath(),
);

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

/// The second screen: what the outcome is about, a few choices made with a
/// tap, the material there already is — and straight to «Crea progetto». The
/// name follows the words, and everything a developer may want to decide
/// (folder, type, stack, database, the agent's instructions, what will run)
/// is under «Altre opzioni».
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

  /// The fake assistant of a test.
  final Proposer? proposer;
  final VoidCallback onBack;
  final ValueChanged<CreationRequest> onCreate;

  const StepPlan({
    super.key,
    required this.idea,
    this.draft,
    this.onDraftChanged,
    this.focusName = false,
    this.createFolder,
    this.proposer,
    required this.onBack,
    required this.onCreate,
  });

  @override
  ConsumerState<StepPlan> createState() => _StepPlanState();
}

class _StepPlanState extends ConsumerState<StepPlan>
    with AssistantAsk<StepPlan> {
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  @override
  Proposer? get proposer => widget.proposer;

  /// How many points can be written by hand.
  static const maxFeatures = 6;

  late ProjectOutcome _outcome;
  late AppType _type;
  late Recipe _recipe;
  // True when [_recipe] is only a default — the outcome's or the type's
  // first stack, or the one a proposal fell back on because the model named
  // none it could use — not one the user or the model chose: the opening
  // check may then move it.
  bool _stackByDefault = false;

  /// The stack the opening check settled on for a proposal that only fell
  /// back on one: the first this machine can build (moved there, or already
  /// on it). The banner says so for as long as it is the stack chosen.
  String? _settledRecipeId;
  late final TextEditingController _name;
  late final TextEditingController _description;
  final _features = <TextEditingController>[];
  final _featureFocus = <TextEditingController, FocusNode>{};
  late final TextEditingController _brief;
  final _nameFocus = FocusNode();
  final _descriptionFocus = FocusNode();

  /// The quick choices, choice id → option id.
  Map<String, String> _choices = const {};

  /// The ready points ticked, by their place in the outcome's list.
  Set<int> _points = const {};
  List<String> _materials = const [];

  /// The name is the user's or the assistant's. While false it follows the
  /// words, and is always free under the folder chosen.
  bool _nameFixed = false;
  bool _following = false;
  String _shownName = '';

  /// «Altre opzioni» open.
  bool _options = false;

  /// Every type as a chip: only once asked with «Cambia tipo».
  bool _showTypes = false;

  /// The form as the owner last got it (or as it started).
  late PlanDraft _handed;
  bool? _build;

  /// PostgreSQL asked for; [_dbOn] is whether it will actually be added.
  bool _postgres = false;
  bool _dbOn = false;

  /// ArtCraft apps to link at creation: the outcome's preset, reset when the
  /// stack changes. [_showCraft]: the picker is open (always for a creative
  /// recipe; for the others once asked, or when apps are chosen).
  List<String> _craftApps = const [];
  bool _showCraft = false;

  /// The subagents picked by hand; null while the squad follows what is
  /// being made. [_teamOpen]: its chips are shown («Cambia»).
  List<String>? _team;
  bool _teamOpen = false;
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
  bool _seeded = false;

  ProjectProposal? get _proposal => widget.idea.proposal;

  /// Not in `initState`: the ready points, and the name when there are no
  /// words to take one from, are in the app's language.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_seeded) return;
    _seeded = true;
    final draft = widget.draft;
    if (draft != null) {
      _restore(draft);
    } else {
      _seed(widget.idea);
    }
    _shownName = _name.text;
    _followWords();
    _recompose();
    _checkName();
    if (_stackByDefault) _settleOpeningStack();
    // What the owner already has (or would seed itself): only a change
    // from here on is worth handing over.
    _handed = _snapshot();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.focusName) {
        _nameFocus.requestFocus();
        _name.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _name.text.length,
        );
      } else {
        _descriptionFocus.requestFocus();
        _description.selection = TextSelection.collapsed(
          offset: _description.text.length,
        );
      }
    });
  }

  /// A plan nobody has touched: from the card, the proposal, or the words.
  void _seed(IdeaResult idea) {
    final recipe = _proposal?.recipe ?? idea.recipe;
    _outcome =
        idea.outcome ??
        (recipe == null ? null : outcomeForRecipe(recipe, said: idea.intent)) ??
        (idea.type == null ? null : outcomeForType(idea.type!)) ??
        rankOutcomes(
          idea.intent,
          words: (o) => o.searchWordsIn(_t),
        ).firstOrNull ??
        outcomeById('blank')!;
    _recipe = recipe ?? _outcome.recipe;
    _type = _recipe.type;
    // Files only, for a creative one: there is nothing to look for.
    _stackByDefault =
        idea.recipe == null &&
        (_proposal?.recipeWasDefaulted ?? !_outcome.creative);
    _craftApps = [..._presetOf(_recipe)];
    _showCraft = _craftApps.isNotEmpty;
    _root = idea.root;
    _materials = [...idea.materials];
    _choices = {..._outcome.defaults};
    final said = _proposal?.features ?? const <String>[];
    _points = said.isEmpty ? _startingPoints() : {};
    final name = _proposal?.name ?? idea.name;
    _nameFixed = name != null && name.isNotEmpty;
    _name = TextEditingController(text: name ?? '')..addListener(_onName);
    _description = TextEditingController(
      text: _proposal?.description.isNotEmpty == true
          ? _proposal!.description
          : idea.intent,
    )..addListener(_onDescription);
    said.forEach(_addFeature);
    _brief = TextEditingController();
  }

  /// The plan the user left: every field back, the brief included. It
  /// counts as hand-edited exactly when it is not what the form would
  /// compose, as it did before.
  void _restore(PlanDraft d) {
    // A stack that left the catalogue falls back to its type's default.
    _recipe =
        recipeById(d.recipeId) ??
        defaultRecipeFor(d.type) ??
        defaultRecipeFor(AppType.other)!;
    _type = d.type;
    _outcome =
        (d.outcome == null ? null : outcomeById(d.outcome!)) ??
        outcomeForRecipe(_recipe, said: d.description) ??
        outcomeById('blank')!;
    _root = d.root;
    _postgres = d.postgres;
    _craftApps = [...d.craftApps];
    _team = d.team == null ? null : [...d.team!];
    _showCraft = _craftApps.isNotEmpty;
    _build = d.build;
    _settledRecipeId = d.settledRecipeId;
    _materials = [...d.materials];
    _choices = {..._outcome.defaults, ...d.choices};
    _nameFixed = d.nameFixed;
    _name = TextEditingController(text: d.name)..addListener(_onName);
    _description = TextEditingController(text: d.description)
      ..addListener(_onDescription);
    final ready = _outcome.pointsIn(_t);
    // A plan made again from a request has every point in one list: the
    // ready ones go back to their chips.
    _points =
        d.points ??
        {
          for (final (i, p) in ready.indexed)
            if (d.features.contains(p)) i,
        };
    for (final f in d.features) {
      if (d.points != null || !ready.contains(f)) _addFeature(f);
    }
    _composed = _composeNow();
    _brief = TextEditingController(text: d.brief.isEmpty ? _composed : d.brief);
  }

  @override
  void dispose() {
    dropAsk();
    _debounce?.cancel();
    _nameFocus.dispose();
    _descriptionFocus.dispose();
    _name.dispose();
    _description.dispose();
    _brief.dispose();
    for (final f in _features) {
      f.dispose();
    }
    for (final f in _featureFocus.values) {
      f.dispose();
    }
    super.dispose();
  }

  /// What a file made of this usually has goes in from the start: the user
  /// takes away. What software may do is theirs to pick.
  Set<int> _startingPoints() => _outcome.creative
      ? {for (var i = 0; i < _outcome.pointsIn(_t).length; i++) i}
      : {};

  /// Everything it must have: the points ticked, then the ones written.
  List<String> get _wanted => [
    for (final (i, p) in _outcome.pointsIn(_t).indexed)
      if (_points.contains(i)) p,
    for (final f in _features)
      if (f.text.trim().isNotEmpty) f.text.trim(),
  ];

  bool get _briefEdited => _brief.text != _composed;

  /// The switch as shown: the user's choice, else on for software when there
  /// is something to build and a model to build it.
  bool get _buildOn =>
      _build ??
      (!_outcome.creative &&
          _wanted.isNotEmpty &&
          (ref.read(llmAvailabilityProvider).valueOrNull ?? false));

  String _composeNow() => _outcome.creative
      ? composeDraftBrief(
          made: _outcome.labelIn(_t),
          points: _wanted,
          description: _description.text,
          hasMaterials: _materials.isNotEmpty,
        )
      : composeBuildBrief(
          features: _wanted,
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
    _featureFocus[c] = FocusNode();
  }

  /// The form changed under the brief: recompose it (unless it is the
  /// user's) and tell the owner.
  void _edited() {
    _recompose();
    _emit();
  }

  void _onDescription() {
    _followWords();
    _edited();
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
    outcome: _outcome.id,
    choices: _choices,
    points: _points,
    materials: _materials,
    nameFixed: _nameFixed,
    team: _team,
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

  /// The name the words give («come faccio il pane in casa» → «Pane in
  /// casa»), else the outcome's own («Reel»), always free under the folder.
  String _suggestName() {
    var title =
        titleFromIdea(_description.text) ??
        _outcome
            .labelIn(_t)
            .split(RegExp(r'\s+(?:o|or|ou)\s+|\s*[,(（]|或|与'))
            .first
            .trim();
    // A language whose letters make no folder name (Chinese).
    if (slugifyProjectName(title).isEmpty) {
      title = _outcome.id.replaceAll('-', ' ');
    }
    return freeTitle(_rootPath, title);
  }

  /// Puts the suggested name in the field, until the user writes their own.
  void _followWords() {
    if (_nameFixed) return;
    final next = _suggestName();
    if (_name.text == next) return;
    _following = true;
    _name.text = next;
    _following = false;
  }

  void _onName() {
    final changed = _name.text != _shownName;
    _shownName = _name.text;
    if (_following) {
      _checkName();
      return;
    }
    if (changed) _nameFixed = true;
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

  void _setRoot(String root) {
    setState(() {
      _root = root;
      _rootError = null;
      _pickError = null;
    });
    _followWords();
    _checkName();
    _emit();
  }

  /// The first stack of [type] whose tools are all there, [first] before the
  /// others, then the recommended one; null when none can be built. An
  /// experimental one is the person's to pick, never the wizard's.
  Future<Recipe?> _firstBuildable(AppType type, {Recipe? first}) async {
    for (final r in [
      ?first,
      for (final r in recipesFor(type))
        if (r != first && !r.experimental) r,
    ]) {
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
      await _firstBuildable(type, first: outcomeForType(type)?.recipe) ??
      defaultRecipeFor(type)!;

  /// The opening stack is only a default (the type's first, or the one a
  /// proposal fell back on): when this machine cannot build it, the wizard
  /// does not open on it, it lands on the first stack that can be built, as
  /// a type change does; when none can be, it stays. Until the check ends,
  /// Create waits (the tools are pending). A choice made meanwhile wins.
  Future<void> _settleOpeningStack() async {
    final opening = _recipe;
    final seq = ++_switchSeq;
    final best = await _firstBuildable(_type, first: opening);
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
      final preset = listEquals(_craftApps, _presetOf(opening));
      _recipe = best;
      if (preset) _craftApps = [..._presetOf(best)];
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

  /// The apps [r] starts with: the outcome's when it is its own stack.
  List<String> _presetOf(Recipe r) =>
      r.id == _outcome.recipe.id ? _outcome.craftApps : r.craftApps;

  /// The squad the project will be created with.
  List<String> get _teamIds =>
      _team ?? squadFor(recipe: _recipe.id, outcome: _outcome.id) ?? const [];

  /// The type or the stack was changed by hand: what is being made follows,
  /// with its own choices and points. What the user wrote stays.
  void _landOn(ProjectOutcome outcome) {
    if (outcome == _outcome) return;
    _outcome = outcome;
    _choices = {...outcome.defaults};
    _points = _startingPoints();
  }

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
      final again = await roomConfirm(
        context,
        icon: AppIcons.refresh,
        title: _t.nppRecomposeTitle,
        body: _t.nppRecomposeBody,
        keepKey: const ValueKey('np.keepBrief'),
        keepLabel: _t.nppKeepMine,
        go: RoomAction(
          key: const ValueKey('np.recompose'),
          label: _t.nppRecompose,
          tone: RoomActionTone.primary,
          onPressed: () {},
        ),
      );
      if (!mounted) return;
      if (again) _composed = _brief.text;
    }
    setState(() {
      // Ticked by hand, or still what the old stack came with?
      final preset = listEquals(_craftApps, _presetOf(_recipe));
      if (r.type != _outcome.type) {
        _landOn(outcomeForType(r.type) ?? _outcome);
      } else if (_outcome.creative) {
        _landOn(outcomeForRecipe(r, said: _description.text) ?? _outcome);
      }
      _recipe = r;
      // Another stack, another trade: the squad follows again.
      _team = null;
      if (preset) _craftApps = [..._presetOf(r)];
      if (_craftApps.isNotEmpty) _showCraft = true;
    });
    _followWords();
    _edited();
  }

  /// «Fatti aiutare dall'assistente»: a name and what to put in it, for the
  /// kind already chosen. It adds; what the user wrote stays.
  Future<void> _complete() async {
    final p = await ask(_description.text, pinned: _type);
    if (p == null || !mounted) return;
    final have = _wanted.map((w) => w.toLowerCase()).toSet();
    for (final f in p.features) {
      if (_features.length >= maxFeatures) break;
      if (have.add(f.trim().toLowerCase())) _addFeature(f.trim());
    }
    if (!_nameFixed && slugifyProjectName(p.name).isNotEmpty) {
      _name.text = p.name;
    }
    _edited();
  }

  /// Back to the cards, the plan as it stands kept by the owner.
  void _toCards() {
    dropAsk();
    widget.onDraftChanged?.call(_snapshot());
    widget.onBack();
  }

  /// The `brief.md` of a creative project; empty for the others.
  String _briefFile() => _outcome.creative
      ? composeOutcomeBrief(
          _t,
          _outcome,
          description: _description.text,
          picked: _choices,
          points: _wanted,
          materials: [for (final m in _materials) p.basename(m)],
        )
      : '';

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
        made: _outcome.labelIn(_t),
        brief: _briefFile(),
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
    final unusable = [
      for (final t in tools ?? const <ToolCheck>[])
        if (!t.ok) t,
    ];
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
      unusableTools: unusable,
      nameCheckPending: slug != _checkedSlug,
      folderExists: _exists,
      folder: slug,
      needsPort: _recipe.needsPort,
      port: port,
      l10n: context.l10n,
    );
    final canCreate = blocked == null && !thinking;

    void create() {
      if (!canCreate) return;
      // A folder of projects that is not there yet is made now, with the
      // project: pressing «Crea progetto» is the consent. If the disk says
      // no, the reason shows under its chip and nothing starts.
      if (!Directory(root).existsSync() && !_createRoot(root)) {
        setState(() => _options = true);
        return;
      }
      widget.onCreate(
        CreationRequest(
          recipe: _recipe,
          name: _name.text.trim(),
          root: root,
          description: _description.text.trim(),
          features: _wanted,
          agentBrief: build ? _brief.text.trim() : '',
          postgres: _dbOn,
          craftApps: _craftApps,
          outcome: _outcome.id,
          choices: _choices,
          made: _outcome.labelIn(_t),
          brief: _briefFile(),
          materials: _materials,
          team: _team,
        ),
      );
    }

    final needsTool = !_options && (unusable.isNotEmpty || toolsFailed);
    Widget form({required bool wide}) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _aboutSection(),
        if (_outcome.choices.isNotEmpty) ...[
          OutcomeChoicesField(
            outcome: _outcome,
            picked: _choices,
            onPick: (choice, option) {
              setState(() => _choices = {..._choices, choice: option});
              _edited();
            },
          ),
          const SizedBox(height: 14),
        ],
        _pointsSection(),
        _section(_t.npoMaterials, [
          MaterialsField(
            files: _materials,
            onChanged: (files) {
              setState(() => _materials = files);
              _edited();
            },
          ),
        ]),
        if (!wide) _nameSection(root, slug, create),
        if (needsTool)
          _section(_t.npoNeedsTool, [
            StackRow(
              key: ValueKey('np.row.${_recipe.id}'),
              recipe: _recipe,
              selected: true,
              onTap: () {},
            ),
          ]),
        TeamField(
          recipe: _recipe.id,
          outcome: _outcome.id,
          creative: _outcome.creative,
          team: _teamIds,
          open: _teamOpen,
          onOpen: () => setState(() => _teamOpen = !_teamOpen),
          onChanged: (team) {
            setState(() => _team = team);
            _emit();
          },
        ),
        _startSwitch(build),
        const SizedBox(height: 6),
        _optionsToggle(),
        if (_options) ..._optionsForm(roots, root, port, build, plan),
      ],
    );

    Widget preview(bool compact) => OutcomePreview(
      outcome: _outcome,
      recipe: _recipe,
      title: _name.text.trim(),
      picked: _choices,
      compact: compact,
      name: compact ? null : _nameSection(root, slug, create),
      onChange: _toCards,
    );

    return CallbackShortcuts(
      bindings: {primaryActivator(LogicalKeyboardKey.enter): create},
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) => c.maxWidth >= 760
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 340,
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(24, 8, 12, 16),
                            child: preview(false),
                          ),
                        ),
                        Expanded(
                          child: SingleChildScrollView(
                            key: const ValueKey('np.plan'),
                            padding: const EdgeInsets.fromLTRB(20, 8, 24, 16),
                            child: form(wide: true),
                          ),
                        ),
                      ],
                    )
                  : SingleChildScrollView(
                      key: const ValueKey('np.plan'),
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          preview(true),
                          const SizedBox(height: 18),
                          form(wide: false),
                        ],
                      ),
                    ),
            ),
          ),
          _footer(canCreate, blocked, create),
        ],
      ),
    );
  }

  // ─── The essentials ──────────────────────────────────────────────────

  /// «Di cosa parla?», and the assistant's help with the rest.
  Widget _aboutSection() {
    final status = askStatus();
    final help = Tooltip(
      message: _t.npoCompleteHint,
      child: TextButton.icon(
        key: const ValueKey('np.ask'),
        onPressed: _complete,
        icon: const Icon(AppIcons.sparkles, size: 15),
        label: Text(_t.npoComplete),
      ),
    );
    final canAsk =
        !thinking && !modelDown && _description.text.trim().isNotEmpty;
    return _section(_outcome.creative ? _t.npoAbout : _t.npoAboutApp, [
      TextField(
        key: const ValueKey('np.description'),
        controller: _description,
        focusNode: _descriptionFocus,
        minLines: 2,
        maxLines: 5,
        style: const TextStyle(color: Colors.white, fontSize: 15),
        decoration: _field(hint: _t.npoExample(_outcome.hintIn(_t))),
      ),
      if (status != null)
        Padding(padding: const EdgeInsets.only(top: 8), child: status),
      if (canAsk) Align(alignment: Alignment.centerRight, child: help),
    ]);
  }

  /// What it must have: the ready points as chips, then the ones written by
  /// hand.
  Widget _pointsSection() {
    final ready = _outcome.pointsIn(_t);
    return _section(
      _outcome.creative ? _t.npoPoints : _t.nppWhatItDoes,
      hint: _outcome.creative ? _t.npoPointsHint : _t.npoPointsPick,
      [
        QuietChips(
          children: [
            for (final (i, point) in ready.indexed)
              FilterChip(
                key: ValueKey('np.point.$i'),
                label: Text(point),
                selected: _points.contains(i),
                onSelected: (on) {
                  setState(
                    () => _points = {
                      for (final p in _points)
                        if (p != i) p,
                      if (on) i,
                    },
                  );
                  _edited();
                },
              ),
            if (_features.length < maxFeatures)
              ActionChip(
                key: const ValueKey('np.addFeatures'),
                avatar: const Icon(AppIcons.add, size: 15),
                iconTheme: GlassChips.avatar(),
                label: Text(_t.npoAddPoint),
                onPressed: () {
                  setState(_addFeature);
                  _featureFocus[_features.last]!.requestFocus();
                  _emit();
                },
              ),
          ],
        ),
        for (final (i, f) in _features.indexed)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: ValueKey('np.feature.$i'),
                    controller: f,
                    focusNode: _featureFocus[f],
                    style: const TextStyle(color: Colors.white),
                    decoration: _field(hint: _t.npoPointHint),
                  ),
                ),
                IconButton(
                  tooltip: _t.nppRemove,
                  icon: const Icon(AppIcons.close, size: 16),
                  color: Colors.white70,
                  onPressed: () {
                    setState(() {
                      _features.removeAt(i).dispose();
                      _featureFocus.remove(f)?.dispose();
                    });
                    _edited();
                  },
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// The name, already there, and the folder it makes.
  Widget _nameSection(String root, String slug, VoidCallback create) {
    final free = slug.isEmpty ? '' : freeTitle(root, _name.text.trim());
    return _section(_t.nppName, [
      TextField(
        key: const ValueKey('np.name'),
        controller: _name,
        focusNode: _nameFocus,
        style: const TextStyle(color: Colors.white),
        decoration: _field(),
        onSubmitted: (_) => create(),
      ),
      const SizedBox(height: 6),
      if (_name.text.trim().isNotEmpty && slug.isEmpty)
        Text(
          _t.nppNeedLetter,
          key: const ValueKey('np.nameIssue'),
          style: const TextStyle(color: HudTheme.amber, fontSize: 12),
        )
      else if (slug.isNotEmpty && slug == _checkedSlug && _exists)
        Row(
          children: [
            Flexible(
              child: Text(
                _t.nppExists,
                key: const ValueKey('np.nameIssue'),
                style: const TextStyle(color: HudTheme.amber, fontSize: 12),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              key: const ValueKey('np.nameFix'),
              onPressed: () => _name.text = free,
              child: Text(_t.nppUse(free)),
            ),
          ],
        )
      else if (slug.isNotEmpty)
        Text(
          _t.nppFolder(tildePath(p.join(root, slug))),
          key: const ValueKey('np.path'),
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      if (!_nameFixed)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Row(
            key: const ValueKey('np.nameAuto'),
            children: [
              const Icon(AppIcons.sparkles, size: 13, color: Neon.lilac),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  _t.npoNameAuto,
                  style: const TextStyle(color: Neon.lilac, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
    ]);
  }

  Widget _startSwitch(bool build) => SwitchListTile(
    key: const ValueKey('np.build'),
    contentPadding: EdgeInsets.zero,
    value: build,
    onChanged: (v) {
      setState(() => _build = v);
      _emit();
    },
    title: Text(
      _t.npoStart,
      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
    ),
    subtitle: Text(
      _outcome.creative ? _t.npoStartHint : _t.npoStartAppHint,
      style: const TextStyle(color: Colors.white70, fontSize: 12),
    ),
  );

  Widget _optionsToggle() => Align(
    alignment: Alignment.centerLeft,
    child: Semantics(
      expanded: _options,
      child: TextButton.icon(
        key: const ValueKey('np.options'),
        onPressed: () => setState(() => _options = !_options),
        icon: Icon(
          _options ? AppIcons.chevronDown : AppIcons.chevronRight,
          size: 16,
        ),
        label: Text(_t.npoOptions),
      ),
    ),
  );

  // ─── «Altre opzioni» ─────────────────────────────────────────────────

  List<Widget> _optionsForm(
    List<String> roots,
    String root,
    int? port,
    bool build,
    RecipePlan? plan,
  ) {
    final rootExists = Directory(root).existsSync();
    return [
      const SizedBox(height: 10),
      _small(_t.nppWhere, [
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
                    onSelected: (_) => _setRoot(r),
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
      _small(_t.nppType, [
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
      _small(_t.nppStack, [
        if (_defaultedBanner case final banner?)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              banner,
              key: const ValueKey('np.defaulted'),
              style: const TextStyle(color: HudTheme.amber, fontSize: 12.5),
            ),
          ),
        for (final r in recipesFor(_type))
          StackRow(
            // One state per stack: an install note must not follow the
            // row when another type reuses its place.
            key: ValueKey('np.row.${r.id}'),
            recipe: r,
            selected: r == _recipe,
            onTap: () => _pickRecipe(r),
          ),
      ]),
      if (_recipe.needsPort || supportsPostgres(_recipe))
        _small(_t.nppOptions, [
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
      _craftSection(),
      if (build)
        _small(_t.nppAgentInstructions, [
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
        ]),
      PlanSummary(
        key: const ValueKey('np.summary'),
        recipe: _recipe,
        plan: plan,
        port: port,
        postgres: _dbOn,
        hasFeatures: _wanted.isNotEmpty,
        materials: _materials.length,
        team: _teamIds,
      ),
    ];
  }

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
      }
    });
    if (chosen == null || chosen.isEmpty) return;
    _setRoot(chosen);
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

  /// «App del progetto» for a creative recipe, open; «App ArtCraft» for any
  /// other, behind a button until asked (flatpak is read only then).
  Widget _craftSection() {
    final creative = _recipe.type == AppType.creative;
    if (!creative && !_showCraft) {
      return _small(_t.nppCraftApps, [
        TextButton.icon(
          key: const ValueKey('np.craftOpen'),
          onPressed: () => setState(() => _showCraft = true),
          icon: const Icon(AppIcons.palette, size: 16),
          label: Text(_t.nppLinkCraft),
        ),
      ]);
    }
    return _small(creative ? _t.nppProjectApps : _t.nppCraftApps, [
      Text(
        _t.nppLinkHint,
        style: const TextStyle(color: Colors.white70, fontSize: 12),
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

  // ─── Pieces ──────────────────────────────────────────────────────────

  /// A question of the essentials, in plain words.
  Widget _section(String title, List<Widget> children, {String? hint}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (hint != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  hint,
                  style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                ),
              ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      );

  /// A group of «Altre opzioni».
  Widget _small(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title.toUpperCase(), style: planLabelStyle),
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
    // Opaque: no star of the sky behind the words.
    fillColor: Color.alphaBlend(Neon.lilac.withValues(alpha: 0.11), Neon.night),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(7),
      borderSide: BorderSide.none,
    ),
  );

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
                onPressed: _toCards,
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
