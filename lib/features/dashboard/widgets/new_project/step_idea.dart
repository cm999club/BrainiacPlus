import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/platform/primary_shortcut.dart';
import '../../../../core/project_recipes/app_type.dart';
import '../../../../core/project_recipes/project_outcome.dart';
import '../../../../core/project_recipes/recipe.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/glass_chips.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../../../../core/widgets/outcomes/outcome_card.dart';
import '../../../../core/widgets/outcomes/outcome_choices.dart';
import '../../../../core/widgets/outcomes/outcome_words.dart';
import '../../../settings/providers/llm_client_provider.dart';
import '../../providers/last_creation.dart';
import '../../services/buildable_recipes.dart';
import '../../services/project_architect.dart';
import 'assistant_ask.dart';

export 'assistant_ask.dart' show Proposer, modelBusyProvider;

/// What the first screen hands to the second: the words, what to make, and,
/// when the assistant answered, its proposal. [recipe]/[root] come from
/// «Come l'ultima volta»; [name] and [materials] from a plan already begun
/// for something else.
class IdeaResult {
  final String intent;
  final AppType? type;
  final ProjectOutcome? outcome;
  final ProjectProposal? proposal;
  final Recipe? recipe;
  final String? root;
  final String? name;
  final List<String> materials;

  const IdeaResult({
    this.intent = '',
    this.type,
    this.outcome,
    this.proposal,
    this.recipe,
    this.root,
    this.name,
    this.materials = const [],
  });

  /// The same idea with what the user had already put in another plan.
  IdeaResult keeping({
    String? name,
    String? root,
    List<String> materials = const [],
  }) => IdeaResult(
    intent: intent,
    type: type,
    outcome: outcome,
    proposal: proposal,
    recipe: recipe,
    root: this.root ?? root,
    name: name,
    materials: materials,
  );
}

IconData appTypeIcon(AppType type) => switch (type) {
  AppType.mobile => AppIcons.typeMobile,
  AppType.desktop => AppIcons.typeDesktop,
  AppType.web => AppIcons.typeWeb,
  AppType.fullstack => AppIcons.typeFullstack,
  AppType.api => AppIcons.typeApi,
  AppType.site => AppIcons.typeSite,
  AppType.native => AppIcons.typeNative,
  AppType.game => AppIcons.typeGame,
  AppType.bot => AppIcons.typeBot,
  AppType.data => AppIcons.typeData,
  AppType.library => AppIcons.typeLibrary,
  AppType.extension => AppIcons.typeExtension,
  AppType.cli => AppIcons.terminal,
  AppType.creative => AppIcons.palette,
  AppType.other => AppIcons.typeOther,
};

/// `~/sviluppo` instead of `/home/<user>/sviluppo`.
String tildePath(String path, {String? home}) {
  final h = home ?? userHomeDir() ?? '';
  return h.isNotEmpty && (path == h || path.startsWith('$h/'))
      ? '~${path.substring(h.length)}'
      : path;
}

/// The first screen, «Cosa vuoi creare?»: say it in your own words, or pick
/// a card. A card goes straight on, no question asked; the words bring the
/// cards that answer them to the top, and Enter picks the first. The
/// assistant is asked only when no card fits.
class StepIdea extends ConsumerStatefulWidget {
  final IdeaResult initial;

  /// The idea the second screen was already made from, when the user is
  /// coming back. With its words and its card unchanged it is handed back as
  /// it is, and the plan it led to is still there.
  final IdeaResult? draftIdea;
  final Proposer? proposer;

  /// The idea to plan from: [draftIdea] itself when it stands, else a new one.
  final ValueChanged<IdeaResult> onNext;

  const StepIdea({
    super.key,
    this.initial = const IdeaResult(),
    this.draftIdea,
    this.proposer,
    required this.onNext,
  });

  @override
  ConsumerState<StepIdea> createState() => _StepIdeaState();
}

class _StepIdeaState extends ConsumerState<StepIdea>
    with AssistantAsk<StepIdea> {
  late final _intent = TextEditingController(text: widget.initial.intent);
  final _intentFocus = FocusNode();
  String _said = '';

  /// The shelf on show; null = all of them.
  OutcomeGroup? _group;

  /// How many of the cards the words point to stand on top.
  static const _maxMatches = 5;

  @override
  Proposer? get proposer => widget.proposer;

  @override
  void initState() {
    super.initState();
    _said = _intent.text;
    _intent.addListener(() {
      if (_intent.text == _said) return;
      setState(() => _said = _intent.text);
    });
  }

  @override
  void dispose() {
    dropAsk();
    _intent.dispose();
    _intentFocus.dispose();
    super.dispose();
  }

  String get _words => _intent.text.trim();

  /// The cards the words point to, best first. The card of the plan already
  /// begun leads while its words are still the ones on screen.
  List<ProjectOutcome> get _matches {
    if (_words.isEmpty) return const [];
    final ranked = rankOutcomes(
      _words,
      words: (o) => o.searchWordsIn(context.l10n),
    );
    final kept = _sameWords ? widget.draftIdea?.outcome : null;
    return [
      ?kept,
      for (final o in ranked)
        if (o != kept) o,
    ].take(_maxMatches).toList();
  }

  bool get _sameWords => widget.draftIdea?.intent.trim() == _words;

  void _choose(ProjectOutcome o) {
    if (thinking) dropAsk();
    final d = widget.draftIdea;
    widget.onNext(
      d != null && _sameWords && d.outcome == o
          ? d
          : IdeaResult(intent: _words, type: o.type, outcome: o),
    );
  }

  Future<void> _ask() async {
    final intent = _words;
    final p = await ask(intent);
    if (p == null || !mounted) return;
    widget.onNext(
      IdeaResult(
        intent: intent,
        type: p.type,
        outcome: outcomeForRecipe(p.recipe, said: intent),
        proposal: p,
      ),
    );
  }

  /// Enter, or the arrow in the box: the first card the words point to, else
  /// the assistant, else a blank page — words always lead somewhere.
  void _go() {
    if (_words.isEmpty || thinking) return;
    final best = _matches.firstOrNull;
    if (best != null) {
      _choose(best);
    } else if (!modelDown) {
      _ask();
    } else {
      _choose(outcomeById('blank')!);
    }
  }

  void _again(LastCreation last) {
    final d = widget.draftIdea;
    final outcome =
        (last.outcome == null ? null : outcomeById(last.outcome!)) ??
        outcomeForRecipe(last.recipe);
    final same =
        d != null &&
        _sameWords &&
        d.recipe?.id == last.recipe.id &&
        d.root == last.root;
    widget.onNext(
      same
          ? d
          : IdeaResult(
              intent: _words,
              type: last.recipe.type,
              outcome: outcome,
              recipe: last.recipe,
              root: last.root,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final last = ref.watch(lastCreationProvider).valueOrNull;
    // Watched so the probe has run by the time the assistant is asked.
    ref.watch(buildableRecipesProvider);
    ref.watch(llmAvailabilityProvider);
    final matches = _matches;
    final status = askStatus();
    final typed = _words.isNotEmpty;

    return CallbackShortcuts(
      bindings: {primaryActivator(LogicalKeyboardKey.enter): _go},
      child: LayoutBuilder(
        builder: (context, c) {
          final side = c.maxWidth < 600 ? 16.0 : 28.0;
          final grid = _Grid.of(context, c.maxWidth - side * 2);
          Widget padded(Widget child) => SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: side),
            sliver: SliverToBoxAdapter(child: child),
          );
          return CustomScrollView(
            key: const ValueKey('np.idea'),
            slivers: [
              padded(_title(t, big: c.maxWidth >= 600)),
              padded(_box(t)),
              if (last != null && !thinking) padded(_lastChip(t, last)),
              if (status != null)
                padded(
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: status,
                  ),
                ),
              if (typed) ...[
                padded(_matchesTitle(t, matches.isEmpty)),
                if (matches.isNotEmpty)
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: side),
                    sliver: _cards(grid, matches, lit: matches.first),
                  ),
                if (!thinking) padded(_askRow(t, matches.isEmpty)),
              ],
              padded(_shelfBar(t, typed, oneLine: c.maxWidth < 600)),
              for (final group in OutcomeGroup.values)
                if (_group == null || _group == group) ...[
                  if (_group == null)
                    padded(
                      Padding(
                        key: ValueKey('np.shelf.${group.name}'),
                        padding: const EdgeInsets.only(top: 6, bottom: 8),
                        child: NeonEyebrow(group.labelIn(t)),
                      ),
                    ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(side, 0, side, 18),
                    sliver: _cards(grid, [
                      for (final o in projectOutcomes)
                        if (o.group == group && !matches.contains(o)) o,
                    ]),
                  ),
                ],
            ],
          );
        },
      ),
    );
  }

  Widget _title(AppLocalizations t, {required bool big}) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t.npiTitle,
          style: TextStyle(
            color: Colors.white,
            fontSize: big ? 28 : 24,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          t.npiLead,
          key: const ValueKey('np.lead'),
          style: const TextStyle(color: Colors.white70, fontSize: 14),
        ),
      ],
    ),
  );

  /// The box where the idea is written, with its own way on.
  Widget _box(AppLocalizations t) {
    final typed = _words.isNotEmpty;
    return TextField(
      key: const ValueKey('np.intent'),
      controller: _intent,
      focusNode: _intentFocus,
      autofocus: true,
      minLines: 1,
      maxLines: 3,
      // Enter goes on: a longer text belongs to the next screen.
      keyboardType: TextInputType.text,
      textInputAction: TextInputAction.go,
      onSubmitted: (_) {
        _go();
        // The box keeps the cursor while the assistant thinks.
        if (mounted) _intentFocus.requestFocus();
      },
      style: const TextStyle(color: Colors.white, fontSize: 16),
      decoration: InputDecoration(
        hintText: t.npiHint,
        hintMaxLines: 1,
        hintStyle: const TextStyle(color: Colors.white60, fontSize: 15),
        filled: true,
        // Opaque: no star of the sky behind the words.
        fillColor: Color.alphaBlend(
          Neon.lilac.withValues(alpha: 0.13),
          Neon.night,
        ),
        contentPadding: const EdgeInsets.fromLTRB(18, 18, 8, 18),
        suffixIcon: Padding(
          padding: const EdgeInsets.all(8),
          // One node: half scrolled away, the button would be an invisible
          // child of its own tooltip.
          child: MergeSemantics(
            child: Tooltip(
              message: t.npoGo,
              child: IconButton.filled(
                key: const ValueKey('np.primary'),
                onPressed: typed && !thinking ? _go : null,
                style: IconButton.styleFrom(
                  backgroundColor: Neon.orange,
                  foregroundColor: Neon.night,
                  disabledBackgroundColor: Colors.white.withValues(alpha: 0.08),
                  disabledForegroundColor: Colors.white54,
                ),
                icon: const Icon(AppIcons.arrowRight, size: 18),
              ),
            ),
          ),
        ),
        enabledBorder: _edge(Colors.white.withValues(alpha: 0.22)),
        focusedBorder: _edge(Neon.lilac, 1.5),
      ),
    );
  }

  static OutlineInputBorder _edge(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: BorderSide(color: color, width: width),
      );

  Widget _lastChip(AppLocalizations t, LastCreation last) {
    final outcome =
        (last.outcome == null ? null : outcomeById(last.outcome!)) ??
        outcomeForRecipe(last.recipe);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Align(
        alignment: Alignment.centerLeft,
        child: GlassChipTheme(
          child: ActionChip(
            key: const ValueKey('np.last'),
            avatar: const Icon(AppIcons.history, size: 15),
            iconTheme: GlassChips.avatar(),
            label: Text(
              t.npoLast(
                outcome?.labelIn(t) ?? last.recipe.label,
                tildePath(last.root),
              ),
              overflow: TextOverflow.ellipsis,
            ),
            onPressed: () => _again(last),
          ),
        ),
      ),
    );
  }

  Widget _matchesTitle(AppLocalizations t, bool none) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 10),
    child: Text(
      none ? t.npoNoMatch : t.npoMatches,
      key: ValueKey(none ? 'np.noMatch' : 'np.matches'),
      style: const TextStyle(
        color: Colors.white,
        fontSize: 15,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  /// «Lascia scegliere all'assistente», or why it can't.
  Widget _askRow(AppLocalizations t, bool main) {
    if (modelDown) {
      if (!main) return const SizedBox.shrink();
      return Row(
        key: const ValueKey('np.modelDown'),
        children: [
          const Icon(AppIcons.info, size: 16, color: Colors.white70),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              t.npiModelDown(
                LocalAiPresets.labelForUrl(ref.read(llmClientProvider).baseUrl),
              ),
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ),
        ],
      );
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.only(top: main ? 0 : 10),
        child: main
            ? FilledButton.icon(
                key: const ValueKey('np.propose'),
                onPressed: _ask,
                icon: const Icon(AppIcons.sparkles, size: 16),
                label: Text(t.npoAsk),
              )
            : TextButton.icon(
                key: const ValueKey('np.propose'),
                onPressed: _ask,
                icon: const Icon(AppIcons.sparkles, size: 15),
                label: Text('${t.npoNone} ${t.npoAsk}'),
              ),
      ),
    );
  }

  /// The shelves as chips: everything, or one kind of thing.
  Widget _shelfBar(AppLocalizations t, bool typed, {required bool oneLine}) =>
      Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (typed)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  t.npoRest,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            QuietChips(
              oneLine: oneLine,
              children: [
                for (final group in <OutcomeGroup?>[
                  null,
                  ...OutcomeGroup.values,
                ])
                  ChoiceChip(
                    key: ValueKey('np.group.${group?.name ?? 'all'}'),
                    showCheckmark: false,
                    label: Text(group?.labelIn(t) ?? t.npoAll),
                    selected: _group == group,
                    onSelected: (_) => setState(() => _group = group),
                  ),
              ],
            ),
          ],
        ),
      );

  Widget _cards(
    SliverGridDelegate grid,
    List<ProjectOutcome> outcomes, {
    ProjectOutcome? lit,
  }) => SliverGrid(
    gridDelegate: grid,
    delegate: SliverChildListDelegate([
      for (final o in outcomes)
        OutcomeCard(
          key: ValueKey('np.outcome.${o.id}'),
          outcome: o,
          lit: o == lit,
          onTap: () => _choose(o),
        ),
    ]),
  );
}

/// As many columns as cards of a readable width fit, all of one height.
abstract final class _Grid {
  static SliverGridDelegate of(BuildContext context, double width) =>
      SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: (width / 196).floor().clamp(2, 6),
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        mainAxisExtent: OutcomeCard.heightOf(context),
      );
}
