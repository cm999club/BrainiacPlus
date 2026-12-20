import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/image_engine/comfy_templates.dart';
import '../../../../core/image_engine/image_functions.dart';
import '../../../../core/image_engine/image_suggestions.dart';
import '../../../../core/layout/breakpoints.dart';
import '../../../../core/model_catalog/fit.dart';
import '../../../../core/model_catalog/image_catalog.dart';
import '../../../../core/model_catalog/machine_profile.dart';
import '../../../../core/model_catalog/recipe_state.dart';
import '../../../../core/services/comfyui_client.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/glass_chips.dart';
import '../../models/extended_settings.dart';
import '../../providers/extended_settings_provider.dart';
import '../../providers/image_engine_providers.dart';
import '../../providers/image_models_providers.dart';
import '../../providers/image_suggestions_provider.dart';
import '../../providers/machine_providers.dart';
import '../../widgets/ai/image_engine/template_row.dart';
import '../../widgets/ai/model_params/param_controls.dart';
import '../../widgets/ai/recipe_rows.dart';
import '../../widgets/settings_action.dart';
import '../../widgets/settings_card.dart';
import '../../widgets/settings_grid.dart';
import '../../widgets/settings_input.dart';
import '../../widgets/settings_spacing.dart';
import '../../widgets/settings_text.dart';
import 'settings_subpage.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// How many workflows a function shows before «Mostra tutti».
const _shownFirst = 6;

/// Every workflow of ComfyUI that runs here alone (spec
/// 2026-11-23-image-engine-deck, §10.1), as the page «Funzioni» lists it:
/// sized from the suggestions when they sized it, with the licence they
/// read, else the licence of the app's recipe with the same files
/// ([recipeOfTemplate]: a ready workflow is never among the suggestions,
/// and its row must not contradict its recipe's). The suggestions are
/// asked only with ComfyUI as the image engine. Empty until the templates
/// and the models folder are read. One rule for the page and for its small
/// card in the deck: the two never disagree.
final imageFunctionRowsProvider = Provider.autoDispose<List<TemplateFacts>>((
  ref,
) {
  final backend = ref.watch(
    extendedSettingsProvider.select((s) => s.imageBackend),
  );
  final snapshot = ref.watch(comfyTemplatesProvider).valueOrNull;
  final index = ref.watch(modelFolderIndexProvider).valueOrNull;
  if (snapshot == null || index == null) return const [];
  final facts = ref.watch(comfyNodeFactsProvider).valueOrNull;
  final comfy = ref.watch(comfyFactsProvider);
  final profile = ref.watch(machineProfileProvider).valueOrNull;
  final now = ref.watch(gpuNowProvider);
  // The previous snapshot stays while the next is rated (about every 3 s,
  // with the GPU's readings).
  final suggestions = backend == ExtendedAppSettings.imageBackendComfyui
      ? ref.watch(imageSuggestionsProvider).valueOrNull
      : null;
  final sized = <String, ComfyTemplate>{};
  final known = <String, ImageSuggestion>{};
  for (final (s, _)
      in suggestions?.ranked ?? const <(ImageSuggestion, FitVerdict)>[]) {
    final t = s.template;
    if (t == null) continue;
    sized.putIfAbsent(t.name, () => t);
    if (s.kind == SuggestionKind.pipeline || !known.containsKey(t.name)) {
      known[t.name] = s;
    }
  }
  return [
    for (final t in snapshot.templates)
      if (isLocalTemplate(t, facts))
        templateFactsOf(
          t,
          index: index,
          facts: facts,
          comfyVersion: comfy?.version,
          sized: sized[t.name],
          known: known[t.name],
          recipeLicence: recipeOfTemplate(t, recipeEntries)?.licence,
          profile: profile,
          now: now,
          software: SoftwareFacts(comfy: comfy),
        ),
  ];
});

/// What the workflows of [imageFunctionRowsProvider] and the app's recipes
/// can do here ([functionsSummaryOf]): the page's chips («Tutte 12 / 219»,
/// «Da testo a immagine 4 / 31») and its small card («12 pronte», «su 219
/// in ComfyUI»).
final imageFunctionsSummaryProvider = Provider.autoDispose<FunctionsSummary>(
  (ref) => functionsSummaryOf([
    for (final r in ref.watch(imageFunctionRowsProvider)) r.state,
  ], ref.watch(recipeStatesProvider).valueOrNull ?? const <RecipeState>[]),
);

/// «Funzioni di ComfyUI» (spec 2026-11-23-image-engine-deck, §10.4): what
/// the ComfyUI of this machine can do. On top the chips of the functions
/// with how many are ready («Da testo a immagine 4 / 31»), «Solo pronte»,
/// «Ci stanno adesso» and a search; then ComfyUI's own workflows grouped
/// by function ([TemplateRow]); the app's recipes, as their rows are
/// ([RecipeRows]); and the workflows the user saved in ComfyUI.
///
/// With ComfyUI off the page reads the workflows it gave last, and says
/// when. Their sizes come from the suggestions (Hugging Face's
/// `paths-info`), when those sized them.
class ImageFunctionsPage extends ConsumerStatefulWidget {
  const ImageFunctionsPage({super.key, this.only});

  /// The function chosen when the page opens; null: every one.
  final ImageFunction? only;

  static const title = 'Funzioni di ComfyUI';

  /// Pushes the page over the settings, with [only] chosen: Esc and
  /// «Indietro» go back there.
  static Future<void> open(BuildContext context, {ImageFunction? only}) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => ImageFunctionsPage(only: only)),
      );

  @override
  ConsumerState<ImageFunctionsPage> createState() => _ImageFunctionsPageState();
}

class _ImageFunctionsPageState extends ConsumerState<ImageFunctionsPage> {
  late ImageFunction? _only = widget.only;
  var _readyOnly = false;
  var _fitsNow = false;
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (backend, endpoint) = ref.watch(
      extendedSettingsProvider.select((s) => (s.imageBackend, s.imageEndpoint)),
    );
    final comfyIsTheEngine = backend == ExtendedAppSettings.imageBackendComfyui;
    final read = ref.watch(comfyTemplatesProvider);
    final snapshot = read.valueOrNull;
    final rows = ref.watch(imageFunctionRowsProvider);
    final summary = ref.watch(imageFunctionsSummaryProvider);
    final visible = rows.where(_shown).toList()..sort(_order);
    final byFunction = <ImageFunction, List<TemplateFacts>>{};
    for (final r in visible) {
      (byFunction[r.function] ??= []).add(r);
    }
    final live = snapshot != null && !snapshot.fromCache;
    final head = _head(comfyIsTheEngine, read, snapshot);
    final mine = ref.watch(comfyUserWorkflowsProvider).valueOrNull ?? const [];

    Widget gap() => const SizedBox(height: SettingsSpacing.cardGap);
    return SettingsSubpage(
      title: context.l10n.pgFunctionsTitle,
      subtitle: context.l10n.pgFunctionsSub,
      // The workflows in a grid on a desktop (user, 2026-12-15).
      maxContentWidth: Breakpoints.maxContent,
      children: [
        if (head != null) ...[
          SettingsCard(
            key: const ValueKey('image.functions.head'),
            child: Text(head, style: SettingsText.helper),
          ),
          gap(),
        ],
        if (rows.isNotEmpty) ...[_filters(summary), gap()],
        if (rows.isNotEmpty && visible.isEmpty) ...[
          Text(context.l10n.pgNoWorkflow, style: SettingsText.helper),
          gap(),
        ],
        if (byFunction.isNotEmpty) ...[_groups(byFunction, live: live), gap()],
        SettingsCard(
          key: const ValueKey('image.functions.recipes'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingsCardHeader(
                title: context.l10n.pgAppRecipes,
                subtitle: context.l10n.pgAppRecipesSub,
              ),
              SizedBox(height: 12),
              RecipeRows(),
            ],
          ),
        ),
        if (mine.isNotEmpty) ...[gap(), _mine(mine, endpoint)],
      ],
    );
  }

  /// Whether [r] passes the chips and the search.
  bool _shown(TemplateFacts r) {
    final only = _only;
    if (only != null && r.function != only) return false;
    if (_readyOnly && !r.ready) return false;
    final fit = r.fit;
    if (_fitsNow && (fit == null || fitRank(fit.fit) != 0)) return false;
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return true;
    final t = r.template;
    return [
      t.title,
      t.name,
      ...t.models,
    ].any((w) => w.toLowerCase().contains(query));
  }

  /// The ready first, then the worst state last; the most used first.
  static int _order(TemplateFacts a, TemplateFacts b) {
    final state = a.state.readiness.index.compareTo(b.state.readiness.index);
    if (state != 0) return state;
    final used = b.template.usage.compareTo(a.template.usage);
    return used != 0 ? used : a.template.title.compareTo(b.template.title);
  }

  /// What the page says before its rows, when it has something to say.
  String? _head(
    bool comfyIsTheEngine,
    AsyncValue<TemplatesSnapshot?> read,
    TemplatesSnapshot? snapshot,
  ) {
    if (!comfyIsTheEngine) {
      return context.l10n.pgNotComfy;
    }
    if (snapshot == null) {
      if (read.isLoading) return context.l10n.pgReadingWorkflows;
      if (read.hasError) return context.l10n.pgCannotRead;
      return context.l10n.pgNoWorkflowsYet;
    }
    if (snapshot.fromCache) {
      final at = snapshot.readAt;
      final t = context.l10n;
      return t.pgFromCache(t.dayMonth('${at.day}', t.monthName('${at.month}')));
    }
    final skipped = snapshot.skipped;
    if (skipped > 0) {
      return context.l10n.pgSkipped(skipped);
    }
    return null;
  }

  /// The chips of the functions, «Solo pronte», «Ci stanno adesso» and the
  /// search.
  Widget _filters(FunctionsSummary summary) {
    final only = _only;
    final counts = [
      ...summary.functions,
      // A function asked for that has nothing still has its chip.
      if (only != null && !summary.functions.any((c) => c.$1 == only))
        (only, 0, 0),
    ];
    Widget choice(String key, String label, bool selected, VoidCallback tap) =>
        ChoiceChip(
          key: ValueKey('image.functions.chip.$key'),
          label: Text(label),
          selected: selected,
          showCheckmark: false,
          onSelected: (_) => tap(),
        );
    return SettingsCard(
      child: GlassChipTheme(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                choice(
                  'all',
                  context.l10n.pgAllCount(summary.ready, summary.total),
                  only == null,
                  () => setState(() => _only = null),
                ),
                for (final (f, ready, total) in counts)
                  choice(
                    f.name,
                    '${f.label} $ready / $total',
                    only == f,
                    () => setState(() => _only = only == f ? null : f),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilterChip(
                  key: const ValueKey('image.functions.readyOnly'),
                  label: Text(context.l10n.pgOnlyReady),
                  selected: _readyOnly,
                  onSelected: (on) => setState(() => _readyOnly = on),
                ),
                FilterChip(
                  key: const ValueKey('image.functions.fitsNow'),
                  label: Text(context.l10n.pgFitNow),
                  selected: _fitsNow,
                  onSelected: (on) => setState(() => _fitsNow = on),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: SizedBox(
                    height: 38,
                    child: TextField(
                      key: const ValueKey('image.functions.search'),
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      style: settingsInputText,
                      decoration: settingsInputDecoration(
                        hint: context.l10n.pgSearchWorkflow,
                        prefixIcon: Icon(
                          AppIcons.search,
                          size: 16,
                          color: Colors.white70,
                        ),
                      ).copyWith(isDense: true),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// The cards of the functions, side by side when their workflows leave
  /// room ([SettingsSpanFlow]).
  Widget _groups(
    Map<ImageFunction, List<TemplateFacts>> byFunction, {
    required bool live,
  }) {
    final shown = [
      for (final f in ImageFunction.values)
        if (byFunction[f] case final list?) (f, list),
    ];
    return SettingsSpanFlow(
      gap: SettingsSpacing.cardGap,
      spans: [
        for (final (_, list) in shown)
          list.length < _shownFirst ? list.length : _shownFirst,
      ],
      cardOf: (i, columns) =>
          _group(shown[i].$1, shown[i].$2, live: live, columns: columns),
    );
  }

  /// The workflows of [f]: the first [_shownFirst], the rest under «Mostra
  /// tutti». Their previews are asked only while ComfyUI answers ([live]).
  Widget _group(
    ImageFunction f,
    List<TemplateFacts> list, {
    required bool live,
    required int columns,
  }) {
    Widget tile(TemplateFacts r) => TemplateRow(
      key: ValueKey('image.functions.row.${r.template.name}'),
      facts: r,
      preview: live,
      cover: true,
    );
    return SettingsCard(
      key: ValueKey('image.functions.group.${f.name}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsCardHeader(title: f.label),
          const SizedBox(height: 12),
          SettingsGrid(
            columns: columns,
            children: [for (final r in list.take(_shownFirst)) tile(r)],
          ),
          if (list.length > _shownFirst)
            ParamExpansion(
              id: 'image.functions.${f.name}.all',
              title: context.l10n.pgShowAll(list.length),
              children: [
                SettingsGrid(
                  columns: columns,
                  children: [for (final r in list.skip(_shownFirst)) tile(r)],
                ),
              ],
            ),
        ],
      ),
    );
  }

  /// «I tuoi workflow»: what the user saved in ComfyUI, with only «Apri
  /// ComfyUI» (ComfyUI opens a saved workflow by no address of its own).
  Widget _mine(List<String> names, String endpoint) {
    final canOpen = ComfyUiClient.refusalFor(endpoint) == null;
    void openIt() =>
        unawaited(ref.read(comfyPageOpenerProvider)(comfyHomeUrl(endpoint)));
    return SettingsCard(
      key: const ValueKey('image.functions.userWorkflows'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsCardHeader(
            title: context.l10n.pgYourWorkflows,
            subtitle: context.l10n.pgYourWorkflowsSub,
          ),
          const SizedBox(height: 10),
          for (final name in names)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                _bare(name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: SettingsText.fieldLabel,
              ),
            ),
          if (canOpen) ...[
            const SizedBox(height: 6),
            SettingsAction(
              label: context.l10n.ccOpen,
              icon: AppIcons.externalLink,
              onPressed: openIt,
            ),
          ],
        ],
      ),
    );
  }

  /// «ritratto.json» → «ritratto».
  static String _bare(String name) => name.toLowerCase().endsWith('.json')
      ? name.substring(0, name.length - '.json'.length)
      : name;
}
