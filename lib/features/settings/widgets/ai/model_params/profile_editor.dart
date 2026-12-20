import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/model_params/model_params.dart';
import '../../../../../core/model_params/model_params_resolver.dart';
import '../../../../../core/model_params/model_profile.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../ai_assistant/research/research_pipeline.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/model_params_provider.dart';
import '../../settings_action.dart';
import '../../settings_switch_row.dart';
import '../../settings_text.dart';
import '../../settings_warning.dart';
import 'agent_tools_block.dart';
import 'model_params_section.dart';
import 'model_params_text.dart';
import 'param_controls.dart';
import 'profile_figures.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// From this width the editor puts its calls beside the rest.
const double _twoColumns = 980;

/// The usual reply time limits: what a person picks without typing.
const List<Duration> _replyLimits = [
  Duration(seconds: 90),
  Duration(minutes: 5),
  Duration(minutes: 15),
  Duration(minutes: 30),
  Duration(hours: 1),
  Duration(hours: 2),
];

/// The usual ceilings for the whole research.
const List<Duration> _researchCeilings = [
  Duration(minutes: 10),
  Duration(minutes: 15),
  Duration(minutes: 30),
  Duration(minutes: 60),
];

/// «Profilo: nome del profilo»: every use's reasoning, length, time and
/// protections, with what they cost in minutes on the engine that answers
/// and which engines ignore each field.
///
/// The profile it is open on is [selectedModelProfileProvider], chosen with
/// the rows of «Come risponde, uso per uso» above it (`ProfileSummary`): the
/// editor has no picker of its own. It had a segmented one, a second picker
/// for the same choice, which a large text size clipped mid-word in the
/// page's readable column. Every change goes through [updateModelProfile],
/// so it is a setting like any other: saved, and read by the calls at the
/// moment they are made.
class ProfileEditor extends ConsumerStatefulWidget {
  const ProfileEditor({super.key});

  @override
  ConsumerState<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends ConsumerState<ProfileEditor> {
  /// The profile «Senza limiti» was just applied to with no time limit: the
  /// editor is asking whether to put one.
  ModelProfileId? _askingTimeFor;

  ModelProfileId get _id => ref.read(selectedModelProfileProvider);

  void _edit(ModelProfile Function(ModelProfile p) change) =>
      updateModelProfile(ref, _id, change);

  void _editCall(ModelUse use, CallSettings Function(CallSettings c) change) =>
      _edit((p) => p.withCall(use, change(p.calls[use]!)));

  /// Says what was done, with the way back: the previous profile, put back
  /// as it was.
  void _announce(ModelProfileId id, String message, ModelProfile previous) {
    final messenger = ScaffoldMessenger.of(context);
    // The message outlives this editor (it stays while the person moves to
    // another tab): the way back goes through the container, not through a
    // `ref` that is gone by then.
    final container = ProviderScope.containerOf(context, listen: false);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: SnackBarAction(
            label: context.l10n.commonCancel,
            onPressed: () =>
                updateModelProfileIn(container, id, (_) => previous),
          ),
        ),
      );
  }

  void _reset(ModelProfileId id) {
    final previous = ref.read(modelProfilesProvider).profileFor(id);
    updateModelProfile(ref, id, (p) => p.restoredToDefault(id));
    _announce(
      id,
      context.l10n.mpProfileRestored(profileLabel(id, context.l10n)),
      previous,
    );
  }

  void _applyPreset(ModelProfileId id, SamplingPreset preset) {
    final previous = ref.read(modelProfilesProvider).profileFor(id);
    updateModelProfile(ref, id, (p) => p.withPreset(preset));
    final name = switch (preset) {
      SamplingPreset.precise => context.l10n.mpPrecise,
      SamplingPreset.creative => context.l10n.mpCreative,
    };
    _announce(
      id,
      context.l10n.mpPresetApplied(name, profileLabel(id, context.l10n)),
      previous,
    );
  }

  void _removeLimits(ModelProfileId id) {
    final had = ref.read(modelProfilesProvider).profileFor(id).timeLimit;
    updateModelProfile(ref, id, (p) => p.withoutLimits());
    // Not choosing for the person: asking.
    setState(() => _askingTimeFor = had == null ? id : null);
  }

  void _answerTimeQuestion(ModelProfileId id, {required bool put}) {
    if (put) {
      updateModelProfile(
        ref,
        id,
        (p) => p.copyWith(timeLimit: ModelProfiles.suggestedTimeLimit(id)),
      );
    }
    setState(() => _askingTimeFor = null);
  }

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(selectedModelProfileProvider);
    // The question about the time belongs to the profile it was asked on.
    if (_askingTimeFor != id) _askingTimeFor = null;
    final profiles = ref.watch(modelProfilesProvider);
    final profile = profiles.profileFor(id);
    final primary = ref.watch(activeEngineProvider);
    final speed = ref.watch(engineSpeedProvider);
    final defaults = ModelProfiles.defaults.profileFor(id);

    final reasoning = _reasoningBlock(id, profile, defaults);
    final calls = _callsBlock(id, profile, profiles, defaults, primary, speed);
    final time = _timeBlock(id, profile, profiles, primary, speed);
    final sampling = _samplingBlock(profile);
    // What belongs to one profile only: the chat's history, the tools of an
    // agent.
    final own = [
      if (id == ModelProfileId.chat) _historyBlock(profile),
      if (profile.tools != null) AgentToolsBlock(profile: id),
    ];

    return Column(
      key: const Key('params-editor'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(id),
        if (_askingTimeFor == id && profile.timeLimit == null) ...[
          const SizedBox(height: 12),
          _timeQuestion(id),
        ],
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (context, constraints) {
            // The editor is dense, a row of controls per field. In the wide
            // layout it takes the whole width: the calls stand beside the
            // rest instead of under it.
            if (constraints.maxWidth >= _twoColumns) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: FocusTraversalGroup(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          reasoning,
                          _divider(),
                          time,
                          _divider(),
                          sampling,
                          for (final block in own) ...[_divider(), block],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 28),
                  Expanded(child: FocusTraversalGroup(child: calls)),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                reasoning,
                _divider(),
                calls,
                _divider(),
                time,
                _divider(),
                sampling,
                for (final block in own) ...[_divider(), block],
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 8),
              child: Icon(
                AppIcons.info,
                size: AppIcons.smallSize,
                color: Colors.white.withValues(alpha: 0.6),
              ),
            ),
            Expanded(
              child: Text(
                context.l10n.mpAppliesFrom,
                style: SettingsText.helper,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _divider() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
  );

  // ── header ────────────────────────────────────────────────────────────

  Widget _header(ModelProfileId id) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(profileDescription(id, context.l10n), style: SettingsText.helper),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SettingsAction(
            key: const Key('profile-reset'),
            label: context.l10n.commonRestore,
            icon: AppIcons.replay,
            weight: ActionWeight.quiet,
            onPressed: () => _reset(id),
          ),
          SettingsAction(
            key: const Key('profile-unlimited'),
            label: context.l10n.mpNoLimits,
            onPressed: () => _removeLimits(id),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Text(context.l10n.mpApply, style: SettingsText.fieldLabel),
          ),
          SettingsAction(
            key: const Key('preset-precise'),
            label: context.l10n.mpPrecise,
            onPressed: () => _applyPreset(id, SamplingPreset.precise),
          ),
          SettingsAction(
            key: const Key('preset-creative'),
            label: context.l10n.mpCreative,
            onPressed: () => _applyPreset(id, SamplingPreset.creative),
          ),
        ],
      ),
    ],
  );

  Widget _timeQuestion(ModelProfileId id) {
    final time = formatLimit(ModelProfiles.suggestedTimeLimit(id));
    return Container(
      key: const Key('time-suggest'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: HudTheme.amber.withValues(alpha: 0.08),
        border: Border.all(color: HudTheme.amber.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.l10n.mpTimeQuestion(time),
            style: const TextStyle(
              color: HudTheme.amber,
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SettingsAction(
                key: const Key('time-suggest-yes'),
                label: context.l10n.mpTimeSet(time),
                weight: ActionWeight.primary,
                onPressed: () => _answerTimeQuestion(id, put: true),
              ),
              SettingsAction(
                key: const Key('time-suggest-no'),
                label: context.l10n.mpNoTime,
                onPressed: () => _answerTimeQuestion(id, put: false),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── reasoning ─────────────────────────────────────────────────────────

  Widget _reasoningBlock(
    ModelProfileId id,
    ModelProfile profile,
    ModelProfile defaults,
  ) {
    final reasons =
        profile.thinking != ThinkingMode.off ||
        profile.calls.values.any(
          (c) => c.thinking != null && c.thinking != ThinkingMode.off,
        );
    final help = id == ModelProfileId.research
        // Research has its reasoning off because of a measurement (spec,
        // «Ricerca e thinking»): it stays in view even once turned on.
        ? context.l10n.mpResearchMeasure
        : switch (profile.thinking) {
            ThinkingMode.on => context.l10n.mpThinkOnHelp,
            ThinkingMode.off => context.l10n.mpThinkOffHelp,
            ThinkingMode.engineDefault => context.l10n.mpThinkDefaultHelp,
          };
    return ParamBlock(
      title: context.l10n.mpReasoning,
      children: [
        ParamField(
          field: 'thinking',
          label: context.l10n.mpHowReasons,
          help: help,
          child: Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: NullableChoice<ThinkingMode>(
                id: 'thinking',
                value: profile.thinking,
                options: [
                  (ThinkingMode.engineDefault, context.l10n.mpEngineDefault),
                  (ThinkingMode.on, context.l10n.mpOn),
                  (ThinkingMode.off, context.l10n.mpOff),
                ],
                onChanged: (v) {
                  if (v != null) _edit((p) => p.copyWith(thinking: v));
                },
              ),
            ),
          ),
        ),
        if (reasons) ...[
          const SizedBox(height: 14),
          ParamField(
            field: 'effort',
            label: context.l10n.mpEffort,
            child: Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: NullableChoice<ReasoningEffort>(
                  id: 'effort',
                  value: profile.effort,
                  options: [
                    (null, context.l10n.mpEffortDefault),
                    (ReasoningEffort.low, context.l10n.mpLow),
                    (ReasoningEffort.medium, context.l10n.mpMedium),
                    (ReasoningEffort.high, context.l10n.mpHigh),
                  ],
                  onChanged: (v) => _edit((p) => p.copyWith(effort: v)),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          ParamField(
            field: 'thinkingTokens',
            label: context.l10n.mpThinkBudget,
            help: context.l10n.mpThinkBudgetNote,
            child: TokenStepper(
              id: 'thinking-space',
              value: profile.thinkingTokens,
              min: ParamLimits.thinkingTokensMin,
              restoreTo: defaults.thinkingTokens,
              onChanged: (v) => _edit((p) => p.copyWith(thinkingTokens: v)),
            ),
          ),
        ],
      ],
    );
  }

  // ── the calls of the profile ──────────────────────────────────────────

  Widget _callsBlock(
    ModelProfileId id,
    ModelProfile profile,
    ModelProfiles profiles,
    ModelProfile defaults,
    LocalAiBackend primary,
    TokPerSec speed,
  ) {
    final several = profile.calls.length > 1;
    return ParamBlock(
      title: context.l10n.mpCalls,
      children: [
        for (final e in profile.calls.entries) ...[
          _callRow(
            use: e.key,
            row: e.value,
            several: several,
            fallback: defaults.calls[e.key]!,
            params: resolveModelParams(profiles, e.key),
            primary: primary,
            speed: speed,
          ),
          if (e.key != profile.calls.keys.last) const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _callRow({
    required ModelUse use,
    required CallSettings row,
    required bool several,
    required CallSettings fallback,
    required ModelParams params,
    required LocalAiBackend primary,
    required TokPerSec speed,
  }) {
    final warning = lengthWarning(params, primary, context.l10n);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: Colors.white.withValues(alpha: 0.03),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // A profile of one call has nothing to tell apart: the field says
          // «Risposta» already.
          if (several) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    useLabel(use, context.l10n),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(context.l10n.mpReasoningColon, style: SettingsText.detail),
                NullableChoice<ThinkingMode>(
                  id: 'call-thinking-${use.name}',
                  compact: true,
                  value: row.thinking,
                  options: [
                    (null, context.l10n.mpLikeProfile),
                    (ThinkingMode.on, context.l10n.mpOn),
                    (ThinkingMode.off, context.l10n.mpOff),
                  ],
                  onChanged: (v) =>
                      _editCall(use, (c) => c.copyWith(thinking: v)),
                ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          ParamField(
            field: 'answerTokens',
            label: context.l10n.mpUseReply,
            child: TokenStepper(
              id: 'answer-${use.name}',
              value: row.answerTokens,
              min: ParamLimits.answerTokensMin,
              restoreTo: fallback.answerTokens,
              onChanged: (v) =>
                  _editCall(use, (c) => c.copyWith(answerTokens: v)),
            ),
          ),
          const SizedBox(height: 10),
          ParamField(
            field: 'temperature',
            label: context.l10n.mpTemperatureLabel,
            child: ParamSlider(
              id: 'temp-${use.name}',
              value: row.temperature,
              range: ParamLimits.temperature,
              step: 0.05,
              onChanged: (v) =>
                  _editCall(use, (c) => c.copyWith(temperature: v)),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            totalLine(params, speed, context.l10n),
            key: Key('total-${use.name}'),
            style: SettingsText.detail,
          ),
          if (warning != null) ...[
            const SizedBox(height: 6),
            SettingsWarning(warning.text, key: Key('warning-W4-${use.name}')),
          ],
        ],
      ),
    );
  }

  // ── time and protections ──────────────────────────────────────────────

  Widget _timeBlock(
    ModelProfileId id,
    ModelProfile profile,
    ModelProfiles profiles,
    LocalAiBackend primary,
    TokPerSec speed,
  ) {
    final warnings = profileWarnings(
      profiles: profiles,
      id: id,
      primary: primary,
      primaryDialect: ref.watch(activeDialectProvider),
      ollamaInRoute: ref.watch(ollamaInRouteProvider),
      tokPerSec: speed,
      researchSources: ResearchPipeline.maxSources,
      l10n: context.l10n,
    );
    return ParamBlock(
      title: context.l10n.mpTimeGuards,
      children: [
        ParamField(
          field: 'timeLimit',
          label: context.l10n.mpMaxTimePerReply,
          help: context.l10n.mpMaxTimeNote,
          child: DurationChips(
            id: 'time-limit',
            value: profile.timeLimit,
            options: _replyLimits,
            onChanged: (v) {
              // A time chosen by hand answers the question.
              setState(() => _askingTimeFor = null);
              _edit((p) => p.copyWith(timeLimit: v));
            },
          ),
        ),
        const SizedBox(height: 14),
        SettingsSwitchRow(
          key: const Key('stop-on-repetition'),
          padding: EdgeInsets.zero,
          title: context.l10n.mpStopOnRepeat,
          subtitle: context.l10n.mpStopOnRepeatNote,
          value: profile.stopOnRepetition,
          onChanged: (v) => _edit((p) => p.copyWith(stopOnRepetition: v)),
        ),
        if (id == ModelProfileId.research) ...[
          const SizedBox(height: 14),
          ParamField(
            field: 'researchCeiling',
            label: context.l10n.mpMaxTimeResearch,
            child: DurationChips(
              id: 'research-ceiling',
              value: profile.researchCeiling,
              options: _researchCeilings,
              allowNone: false,
              min: ParamLimits.researchCeilingMin,
              max: ParamLimits.researchCeilingMax,
              onChanged: (v) {
                if (v != null) _edit((p) => p.copyWith(researchCeiling: v));
              },
            ),
          ),
        ],
        for (final w in warnings) ...[
          const SizedBox(height: 10),
          SettingsWarning(w.text, key: Key('warning-${w.id}')),
        ],
      ],
    );
  }

  // ── only the chat ─────────────────────────────────────────────────────

  Widget _historyBlock(ModelProfile profile) => ParamField(
    field: 'historyMessages',
    label: context.l10n.mpRememberedMessages,
    help: context.l10n.mpRememberedNote,
    child: Align(
      alignment: Alignment.centerLeft,
      child: IntStepper(
        id: 'history',
        value: profile.historyMessages ?? 10,
        min: ParamLimits.historyMessages.min.toInt(),
        max: ParamLimits.historyMessages.max.toInt(),
        onChanged: (v) => _edit((p) => p.copyWith(historyMessages: v)),
      ),
    ),
  );

  // ── sampling, closed ──────────────────────────────────────────────────

  Widget _samplingBlock(ModelProfile profile) => ParamExpansion(
    id: 'block-sampling',
    title: context.l10n.mpSampling,
    children: [
      ParamField(
        field: 'topP',
        label: 'Top-p',
        child: ParamSlider(
          id: 'top-p',
          value: profile.topP,
          range: ParamLimits.topP,
          step: 0.05,
          onChanged: (v) => _edit((p) => p.copyWith(topP: v)),
        ),
      ),
      const SizedBox(height: 14),
      ParamField(
        field: 'seed',
        label: context.l10n.mpSeed,
        child: Align(
          alignment: Alignment.centerLeft,
          child: SeedField(
            id: 'seed',
            value: profile.seed,
            onChanged: (v) => _edit((p) => p.copyWith(seed: v)),
          ),
        ),
      ),
      const SizedBox(height: 14),
      ParamField(
        field: 'presencePenalty',
        label: context.l10n.mpPresencePenalty,
        child: ParamSlider(
          id: 'presence',
          value: profile.presencePenalty,
          range: ParamLimits.penalty,
          step: 0.1,
          decimals: 1,
          onChanged: (v) => _edit((p) => p.copyWith(presencePenalty: v)),
        ),
      ),
      const SizedBox(height: 14),
      ParamField(
        field: 'frequencyPenalty',
        label: context.l10n.mpFrequencyPenalty,
        child: ParamSlider(
          id: 'frequency',
          value: profile.frequencyPenalty,
          range: ParamLimits.penalty,
          step: 0.1,
          decimals: 1,
          onChanged: (v) => _edit((p) => p.copyWith(frequencyPenalty: v)),
        ),
      ),
      const SizedBox(height: 14),
      ParamField(
        field: 'stop',
        label: context.l10n.mpStopWords,
        child: StopWordsField(
          id: 'stop',
          words: profile.stop,
          onChanged: (v) => _edit((p) => p.copyWith(stop: v)),
        ),
      ),
    ],
  );
}
