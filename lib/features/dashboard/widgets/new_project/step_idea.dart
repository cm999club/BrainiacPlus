import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/model_params/model_profile.dart' show ModelUse;
import '../../../../core/project_recipes/app_type.dart';
import '../../../../core/project_recipes/catalogue.dart';
import '../../../../core/project_recipes/recipe.dart';
import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../ai_assistant/controllers/background_agents_provider.dart';
import '../../../settings/providers/llm_client_provider.dart';
import '../../../settings/providers/model_params_provider.dart';
import '../../providers/last_creation.dart';
import '../../services/buildable_recipes.dart';
import '../../services/project_architect.dart';
import '../../../../core/widgets/cosmic/cosmic_backdrop.dart';
import '../hud/hud_theme.dart';
import 'recipe_l10n.dart';
import 'type_families.dart';
import '../../../../core/platform/primary_shortcut.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Asks the local model for a plan. [ProjectArchitect.propose] in the app;
/// a fake in tests.
typedef Proposer =
    Future<ProposeOutcome> Function(
      String intent, {
      List<Recipe>? recipes,
      AppType? pinned,
      CancelToken? cancel,
    });

/// What «Idea» hands to «Piano»: the words, the type, and — when the
/// assistant answered — its proposal. [recipe]/[root] come from «Come
/// l'ultima volta».
class IdeaResult {
  final String intent;
  final AppType? type;
  final ProjectProposal? proposal;
  final Recipe? recipe;
  final String? root;

  const IdeaResult({
    this.intent = '',
    this.type,
    this.proposal,
    this.recipe,
    this.root,
  });
}

/// The background queue is using the model: a proposal waits its turn.
final modelBusyProvider = Provider<bool>(
  (ref) =>
      ref.watch(backgroundAgentQueueProvider.select((s) => s.activeId != null)),
);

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

/// «1 · Idea: Cosa costruiamo?» — a sentence for the assistant, or a type
/// card and straight on, no LLM. The gallery stays usable while the model
/// thinks.
class StepIdea extends ConsumerStatefulWidget {
  final IdeaResult initial;

  /// The idea «Piano» was already made from, when the user is coming back
  /// to this step. With its words and type unchanged «Continua» hands it
  /// back as it is, without asking the model again: the plan it led to is
  /// the user's, and a second answer would only differ from it. To get a
  /// new proposal, change the text or the type.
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

class _StepIdeaState extends ConsumerState<StepIdea> {
  late final _intent = TextEditingController(text: widget.initial.intent);
  late AppType? _pinned = widget.initial.type;
  CancelToken? _cancel;
  Timer? _ticker;
  Duration _elapsed = Duration.zero;
  String? _error;

  bool get _thinking => _cancel != null;

  @override
  void initState() {
    super.initState();
    _intent.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _cancel?.cancel();
    _ticker?.cancel();
    _intent.dispose();
    super.dispose();
  }

  List<AppType> get _types => [
    for (final t in AppType.values)
      if (defaultRecipeFor(t) != null) t,
  ];

  /// What the model may choose from: visible recipes whose every tool is
  /// here (version minimum included, the same probe «Piano» runs) — a
  /// proposal the user can't build is no proposal. Until the probe has
  /// answered there is no filter: [build] watches it, so it is ready long
  /// before anyone has typed an idea, and «Piano» still shows what is
  /// missing for whatever the model picked.
  List<Recipe> _offer() =>
      ref.read(buildableRecipesProvider).valueOrNull ?? offeredRecipes;

  Future<void> _propose() async {
    final intent = _intent.text.trim();
    if (intent.isEmpty || _thinking) return;
    final proposer =
        widget.proposer ??
        ProjectArchitect(
          ollama: ref.read(llmClientProvider),
          // The «Strumenti rapidi» profile's «Proponi un piano», read when
          // the call starts: a length or a time limit changed in Impostazioni
          // counts from the next proposal.
          params: () => ref.read(modelParamsSourceProvider)(ModelUse.architect),
        ).propose;
    final cancel = CancelToken();
    setState(() {
      _cancel = cancel;
      _error = null;
      _elapsed = Duration.zero;
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _elapsed += const Duration(seconds: 1));
    });
    final out = await proposer(
      intent,
      recipes: _offer(),
      pinned: _pinned,
      cancel: cancel,
    );
    _ticker?.cancel();
    if (!mounted) return;
    setState(() => _cancel = null);
    final p = out.proposal;
    if (p != null) {
      widget.onNext(IdeaResult(intent: intent, type: p.type, proposal: p));
      return;
    }
    final client = ref.read(llmClientProvider);
    final where = Uri.tryParse(client.baseUrl);
    setState(
      () => _error = switch (out.failure!) {
        ProposeFailure.noAnswer => context.l10n.npiNoAnswer(
          LocalAiPresets.labelForUrl(client.baseUrl),
          '${where?.host}:${where?.port}',
        ),
        ProposeFailure.unreadable => context.l10n.npiUnreadable,
        ProposeFailure.cancelled => null,
      },
    );
  }

  /// [StepIdea.draftIdea] when the words and the type on screen are still
  /// its own.
  IdeaResult? get _kept {
    final d = widget.draftIdea;
    return d != null &&
            d.intent.trim() == _intent.text.trim() &&
            d.type == _pinned
        ? d
        : null;
  }

  void _skip() => widget.onNext(
    _kept ??
        IdeaResult(
          intent: _intent.text.trim(),
          type: _pinned ?? matchAppType(_intent.text),
        ),
  );

  /// The engine is known not to answer: a proposal could only time out, so
  /// the main button goes on without the assistant. Unknown (still probing)
  /// counts as up: the proposal says why if it fails.
  bool get _modelDown => ref.read(llmAvailabilityProvider).valueOrNull == false;

  void _primary() {
    final hasText = _intent.text.trim().isNotEmpty;
    if (!hasText && _pinned == null) return;
    final kept = _kept;
    if (kept != null) {
      if (!_thinking) widget.onNext(kept);
    } else if (hasText && _modelDown) {
      _skip();
    } else if (hasText) {
      _propose();
    } else {
      widget.onNext(IdeaResult(type: _pinned));
    }
  }

  String _clock(Duration d) =>
      '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final hasText = _intent.text.trim().isNotEmpty;
    // The types the words point to, best first: the first is «Sembra: X»,
    // all of them stay clear in the gallery.
    final ranked = hasText ? rankTypes(_intent.text) : const <AppType>[];
    final match = ranked.firstOrNull;
    final last = ref.watch(lastCreationProvider).valueOrNull;
    final busy = ref.watch(modelBusyProvider);
    // Watched so the probe has run by the time [_offer] reads it.
    ref.watch(buildableRecipesProvider);
    final client = ref.watch(llmClientProvider);
    final modelDown = ref.watch(llmAvailabilityProvider).valueOrNull == false;

    return CallbackShortcuts(
      bindings: {primaryActivator(LogicalKeyboardKey.enter): _primary},
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.npiTitle,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    context.l10n.npiLead,
                    key: const ValueKey('np.lead'),
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    key: const ValueKey('np.intent'),
                    controller: _intent,
                    autofocus: true,
                    minLines: 2,
                    maxLines: 4,
                    style: const TextStyle(color: Colors.white, fontSize: 15),
                    decoration: InputDecoration(
                      hintText: context.l10n.npiHint,
                      hintStyle: const TextStyle(color: Colors.white60),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.05),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (_pinned != null)
                        InputChip(
                          key: const ValueKey('np.pin'),
                          label: Text(
                            context.l10n.npiPinned(
                              _pinned!.labelIn(context.l10n),
                            ),
                          ),
                          avatar: Icon(appTypeIcon(_pinned!), size: 16),
                          onDeleted: () => setState(() => _pinned = null),
                        ),
                      if (last != null && !_thinking)
                        ActionChip(
                          key: const ValueKey('np.last'),
                          avatar: const Icon(AppIcons.history, size: 16),
                          label: Text(
                            context.l10n.npiLast(
                              last.recipe.type.labelIn(context.l10n),
                              last.recipe.labelIn(context.l10n),
                              tildePath(last.root),
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          onPressed: () {
                            final d = widget.draftIdea;
                            final same =
                                d != null &&
                                d.intent.trim() == _intent.text.trim() &&
                                d.type == last.recipe.type &&
                                d.recipe?.id == last.recipe.id &&
                                d.root == last.root;
                            widget.onNext(
                              same
                                  ? d
                                  : IdeaResult(
                                      intent: _intent.text.trim(),
                                      type: last.recipe.type,
                                      recipe: last.recipe,
                                      root: last.root,
                                    ),
                            );
                          },
                        ),
                    ],
                  ),
                  if (!hasText && !_thinking) ...[
                    const SizedBox(height: 10),
                    _examples(),
                  ],
                  if (modelDown && hasText && !_thinking) ...[
                    const SizedBox(height: 12),
                    Row(
                      key: const ValueKey('np.modelDown'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          AppIcons.info,
                          size: 16,
                          color: Colors.white70,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            context.l10n.npiModelDown(
                              LocalAiPresets.labelForUrl(client.baseUrl),
                            ),
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (_thinking) ...[
                    const SizedBox(height: 12),
                    _thinkingRow(client.model, client.baseUrl, busy),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          AppIcons.warning,
                          size: 16,
                          color: HudTheme.amber,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!,
                            key: const ValueKey('np.error'),
                            style: const TextStyle(color: HudTheme.amber),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.l10n.npiOrPick,
                          key: const ValueKey('np.orPick'),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (match != null && match != _pinned)
                        Flexible(
                          child: Text(
                            context.l10n.npiLooks(match.labelIn(context.l10n)),
                            key: const ValueKey('np.match'),
                            textAlign: TextAlign.end,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: HudTheme.accent,
                              fontSize: 13,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _gallery(match, ranked.toSet()),
                ],
              ),
            ),
          ),
          _footer(hasText),
        ],
      ),
    );
  }

  Widget _thinkingRow(String model, String baseUrl, bool busy) => Container(
    key: const ValueKey('np.thinking'),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      children: [
        const SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: HudTheme.accent,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            busy
                ? context.l10n.npiWaiting(_clock(_elapsed))
                : context.l10n.npiThinking(
                    model,
                    LocalAiPresets.labelForUrl(baseUrl),
                    _clock(_elapsed),
                  ),
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ),
        TextButton(
          key: const ValueKey('np.cancel'),
          onPressed: () => _cancel?.cancel(),
          child: Text(context.l10n.commonCancel),
        ),
      ],
    ),
  );

  /// «Prova con»: a tap writes the example in the box, ready to edit or to
  /// send. Only while the box is empty, so they never cover the user's words.
  Widget _examples() => Wrap(
    key: const ValueKey('np.examples'),
    spacing: 8,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(
        context.l10n.npiTryWith,
        style: const TextStyle(color: Colors.white70, fontSize: 12),
      ),
      for (final (i, example) in ideaExamplesIn(context.l10n).indexed)
        _ExampleChip(
          key: ValueKey('np.example.$i'),
          text: example,
          onTap: () {
            _intent.value = TextEditingValue(
              text: example,
              selection: TextSelection.collapsed(offset: example.length),
            );
          },
        ),
    ],
  );

  /// The cards. When the words point to some types, the other cards fade —
  /// they stay where they are and stay tappable, so nothing jumps under the
  /// cursor. The pinned type is the user's own choice and is never faded.
  Widget _gallery(AppType? match, Set<AppType> matching) => LayoutBuilder(
    builder: (context, c) {
      final columns = c.maxWidth < 560
          ? 2
          : c.maxWidth < 840
          ? 3
          : 4;
      const gap = 10.0;
      final width = (c.maxWidth - gap * (columns - 1)) / columns;
      final offered = _types.toSet();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final family in TypeFamily.values)
            if (family.types.any(offered.contains))
              _familyShelf(
                family,
                [
                  for (final t in family.types)
                    if (offered.contains(t)) t,
                ],
                match: match,
                matching: matching,
                // A family of one card takes two columns: a lone narrow
                // card on a wide shelf reads as something missing.
                width: (t, alone) =>
                    alone && columns > 2 ? width * 2 + gap : width,
                gap: gap,
              ),
        ],
      );
    },
  );

  Widget _familyShelf(
    TypeFamily family,
    List<AppType> types, {
    required AppType? match,
    required Set<AppType> matching,
    required double Function(AppType, bool alone) width,
    required double gap,
  }) => Padding(
    key: ValueKey('np.family.${family.name}'),
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            NeonEyebrow(family.labelIn(context.l10n)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                family.blurbIn(context.l10n),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final t in types)
              SizedBox(
                width: width(t, types.length == 1),
                child: _TypeCard(
                  type: t,
                  stack: defaultRecipeFor(t)!,
                  pinned: _pinned == t,
                  suggested: match == t,
                  faded:
                      matching.isNotEmpty &&
                      !matching.contains(t) &&
                      _pinned != t,
                  onTap: () =>
                      setState(() => _pinned = _pinned == t ? null : t),
                ),
              ),
          ],
        ),
      ],
    ),
  );

  /// «Proponi un piano», unless the words and type are those a plan was
  /// already made from: then there is nothing to propose again, only
  /// «Continua».
  bool _proposes(bool hasText) {
    if (_modelDown) return false;
    final goOn = (hasText || _pinned != null) && _kept != null;
    return !goOn && (hasText || _pinned == null);
  }

  Widget _footer(bool hasText) => Container(
    padding: const EdgeInsets.fromLTRB(16, 10, 24, 14),
    decoration: BoxDecoration(
      border: Border(
        top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
      ),
    ),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: TextButton(
            key: const ValueKey('np.skip'),
            onPressed: _thinking ? null : _skip,
            child: Text(context.l10n.npiSkip, overflow: TextOverflow.ellipsis),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Tooltip(
            message: context.l10n.npKeysEnter(
              primaryLabel(key: LogicalKeyboardKey.enter),
            ),
            child: FilledButton.icon(
              key: const ValueKey('np.primary'),
              onPressed: _thinking || (!hasText && _pinned == null)
                  ? null
                  : _primary,
              icon: Icon(
                _proposes(hasText) ? AppIcons.propose : AppIcons.play,
                size: 16,
              ),
              label: Text(
                _proposes(hasText)
                    ? context.l10n.npiPropose
                    : context.l10n.npiContinue,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _TypeCard extends StatelessWidget {
  // How a card the words do not point to is drawn. The attenuation is carried
  // by what is not text: the surface with its border, and the icon. Text is
  // what the user reads to choose, so the title and the stack line stay at
  // full strength, and the blurb keeps enough to hold 4.5:1 on the HUD
  // surfaces (white70 × 0.75 ≥ 4.8:1; the wizard test computes it).
  static const surfaceFade = 0.6;
  static const iconFade = 0.75;
  static const blurbFade = 0.75;

  final AppType type;
  final Recipe stack;
  final bool pinned;
  final bool suggested;
  final bool faded;
  final VoidCallback onTap;

  const _TypeCard({
    required this.type,
    required this.stack,
    required this.pinned,
    required this.suggested,
    required this.faded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accented = pinned || suggested;
    // Three layers, so that the surface fades without the text: the surface,
    // the content, and the tap target above both (the ripple on top of the
    // text, as on any card). One control to a screen reader: a button named
    // after the type, which says what it is about and whether it is chosen;
    // the visible texts only repeat that, so they are left out.
    return MergeSemantics(
      key: ValueKey('np.typeCard.${type.name}'),
      child: Semantics(
        button: true,
        selected: pinned,
        label: type.labelIn(context.l10n),
        hint: type.blurbIn(context.l10n),
        child: _layers(context, accented),
      ),
    );
  }

  Widget _layers(BuildContext context, bool accented) {
    return Stack(
      children: [
        Positioned.fill(
          child: Opacity(
            // Always there, so a card keeps its state as the words change.
            key: ValueKey('np.typeDim.${type.name}'),
            opacity: faded ? surfaceFade : 1.0,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: pinned
                    ? Neon.orange.withValues(alpha: 0.16)
                    : suggested
                    ? Neon.orange.withValues(alpha: 0.08)
                    : Colors.white.withValues(alpha: 0.05),
                shadows: [
                  if (pinned)
                    BoxShadow(
                      color: Neon.orange.withValues(alpha: 0.45),
                      blurRadius: 18,
                    ),
                ],
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: accented
                        ? Neon.orange
                        : Colors.white.withValues(alpha: 0.12),
                    width: accented ? 1.5 : 1,
                  ),
                ),
              ),
            ),
          ),
        ),
        ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Opacity(
                      key: ValueKey('np.typeDimIcon.${type.name}'),
                      opacity: faded ? iconFade : 1.0,
                      child: NeonIconBadge(
                        icon: appTypeIcon(type),
                        color: Neon.accents[type.index % Neon.accents.length],
                        size: 30,
                      ),
                    ),
                    const Spacer(),
                    if (pinned)
                      const Icon(AppIcons.check, size: 16, color: Neon.orange),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  type.labelIn(context.l10n),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Opacity(
                  key: ValueKey('np.typeDimBlurb.${type.name}'),
                  opacity: faded ? blurbFade : 1.0,
                  child: SizedBox(
                    height: 34,
                    child: Text(
                      type.blurbIn(context.l10n),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  stack.labelIn(context.l10n),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontFamily: 'monospace',
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ),
        Positioned.fill(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: ValueKey('np.type.${type.name}'),
              borderRadius: BorderRadius.circular(14),
              onTap: onTap,
            ),
          ),
        ),
      ],
    );
  }
}

/// One «Prova con» idea: a small glass pill, the words in quotes.
class _ExampleChip extends StatelessWidget {
  final String text;
  final VoidCallback onTap;

  const _ExampleChip({super.key, required this.text, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: context.l10n.npiTryWithA11y(text),
    excludeSemantics: true,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: Neon.violet.withValues(alpha: 0.14),
            border: Border.all(color: Neon.lilac.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(AppIcons.sparkles, size: 14, color: Neon.lilac),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '«$text»',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
