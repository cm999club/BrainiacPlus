import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/model_params/backend_caps.dart';
import '../../../../../core/model_params/model_profile.dart';
import '../../../../../core/services/engine_live.dart';
import '../../../../../core/services/engine_profiles.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/engines_live_provider.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/llm_client_provider.dart';
import '../../../providers/model_params_provider.dart';
import '../../../providers/params_rejected_provider.dart';
import '../../settings_action.dart';
import '../../settings_text.dart';
import '../../settings_warning.dart';
import 'model_params_section.dart';
import 'model_params_text.dart';
import 'param_controls.dart';
import 'profile_figures.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Avanzato per motore» (spec 2026-10-20-model-params, D3): the samplers and
/// the options that only one engine understands. They belong to the model and
/// to its server, not to a use, so they are set once per engine and count for
/// every use that engine answers — five profiles by four engines would be
/// twenty copies nobody checks.
///
/// One tab per engine, opened on the one that answers now. A field the tab's
/// engine ignores is simply not offered there; what one engine takes and
/// another does not is told by the dots of the profile editor, from the same
/// capability table the request is built from. «Personalizzato» speaks a
/// dialect (D13): strict OpenAI, llama.cpp or Ollama, and shows that engine's
/// fields.
///
/// Every change goes through [updateEngineTuning], like any other setting, so
/// it is saved and read by the calls at the moment they are made (R8).
class EngineAdvanced extends ConsumerStatefulWidget {
  const EngineAdvanced({super.key});

  @override
  ConsumerState<EngineAdvanced> createState() => _EngineAdvancedState();
}

class _EngineAdvancedState extends ConsumerState<EngineAdvanced> {
  /// The tab the person chose; null follows the engine that answers.
  LocalAiBackend? _chosen;

  static const _tabs = [
    (LocalAiBackend.llamacpp, 'Qwen (llama.cpp)'),
    (LocalAiBackend.ds4, 'DS4'),
    (LocalAiBackend.ollama, 'Ollama'),
    (LocalAiBackend.custom, 'Personalizzato'),
  ];

  @override
  Widget build(BuildContext context) {
    final active = ref.watch(activeEngineProvider);
    final engine = _chosen ?? active;
    final customDialect = ref.watch(
      modelProfilesProvider.select((p) => p.customDialect),
    );
    final dialect = dialectFor(engine, customDialect);

    return Column(
      key: const Key('params-advanced'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<LocalAiBackend>(
              key: const Key('advanced-engine'),
              segments: [
                for (final (e, label) in _tabs)
                  ButtonSegment(
                    value: e,
                    label: Text(
                      e == LocalAiBackend.custom
                          ? context.l10n.mpCustom
                          : label,
                    ),
                  ),
              ],
              selected: {engine},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _chosen = s.first),
              style: SegmentedButton.styleFrom(
                foregroundColor: Colors.white70,
                selectedForegroundColor: Colors.white,
                selectedBackgroundColor: HudTheme.accent.withValues(alpha: 0.3),
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
          ),
        ),
        if (engine != active) ...[
          const SizedBox(height: 10),
          Text(
            context.l10n.eaNotActive(
              engineShortName(active, context.l10n),
              engineShortName(engine, context.l10n),
            ),
            key: const Key('adv-not-active'),
            style: SettingsText.helper,
          ),
        ],
        const SizedBox(height: 16),
        // One body per tab: a switch of tab never lends its text fields to
        // the next.
        KeyedSubtree(
          key: ValueKey('$engine-${dialect.name}'),
          child: _EngineBody(engine: engine, dialect: dialect),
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
                context.l10n.eaAppliesFrom,
                key: const Key('adv-when'),
                style: SettingsText.helper,
              ),
            ),
          ],
        ),
        _RefusalsBlock(engine: engine),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// The body of one tab.
// ---------------------------------------------------------------------------

/// What the fields of an engine's tab write to: its own tuning.
class _EngineBody extends ConsumerWidget {
  const _EngineBody({required this.engine, required this.dialect});

  final LocalAiBackend engine;
  final Dialect dialect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tuning = ref.watch(
      modelProfilesProvider.select((p) => p.engineFor(engine)),
    );
    void change(EngineTuning Function(EngineTuning t) f) =>
        updateEngineTuning(ref, engine, f);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (engine == LocalAiBackend.custom) ...[
          _dialectChoice(context, ref),
          const SizedBox(height: 14),
        ],
        ..._notes(context, ref),
        ...switch (dialect) {
          Dialect.llamacpp => _llamacppFields(context, tuning, change),
          Dialect.ds4 => _ds4Fields(context, tuning, change),
          Dialect.ollama => _ollamaFields(context, ref, tuning, change),
          Dialect.openai || Dialect.anthropic => const <Widget>[],
        },
        _gap(),
        _contextField(context, ref, tuning, change),
        _gap(),
        ParamField(
          field: 'extraJson',
          label: context.l10n.eaJsonExtra,
          dimmed: false,
          help: context.l10n.eaJsonExtraHelp,
          child: JsonExtraField(
            id: 'adv-extraJson',
            value: tuning.extraJson,
            onChanged: (v) => change((t) => t.copyWith(extraJson: v)),
          ),
        ),
        if (engine == LocalAiBackend.custom) ...[
          const SizedBox(height: 12),
          Text(context.l10n.eaCustomTruncate, style: SettingsText.helper),
        ],
      ],
    );
  }

  Widget _gap() => const SizedBox(height: 14);

  // ── what a person needs to know first ───────────────────────────────────

  List<Widget> _notes(BuildContext context, WidgetRef ref) {
    final note = switch (dialect) {
      Dialect.llamacpp => null,
      Dialect.ds4 => context.l10n.eaDs4Note,
      Dialect.ollama => context.l10n.eaOllamaNote,
      Dialect.openai => context.l10n.eaOpenaiNote,
      // Never a local engine's screen: a cloud engine belongs to a project.
      Dialect.anthropic => null,
    };
    return [
      if (dialect == Dialect.llamacpp)
        _QwenDefaultsNote(live: engine == LocalAiBackend.llamacpp)
      else if (note != null)
        Text(
          note,
          key: const Key('adv-engine-note'),
          style: SettingsText.helper,
        ),
      const SizedBox(height: 14),
    ];
  }

  Widget _dialectChoice(BuildContext context, WidgetRef ref) {
    final current = ref.watch(
      modelProfilesProvider.select((p) => p.customDialect),
    );
    return ParamField(
      field: 'customDialect',
      label: context.l10n.eaServerSpeaks,
      dimmed: false,
      child: Align(
        alignment: Alignment.centerLeft,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: NullableChoice<CustomDialect>(
            id: 'adv-dialect',
            value: current,
            options: [
              (CustomDialect.openai, context.l10n.eaStrictOpenai),
              (CustomDialect.llamacpp, 'llama.cpp'),
              (CustomDialect.ollama, 'Ollama'),
            ],
            onChanged: (v) {
              if (v != null) updateCustomDialect(ref, v);
            },
          ),
        ),
      ),
    );
  }

  // ── llama.cpp (Qwen, or a custom server that speaks it) ─────────────────

  List<Widget> _llamacppFields(
    BuildContext context,
    EngineTuning t,
    void Function(EngineTuning Function(EngineTuning)) change,
  ) => [
    _number(
      'topK',
      'Top-k',
      value: t.topK?.toDouble(),
      range: ParamLimits.topK,
      step: 1,
      decimals: 0,
      help: context.l10n.eaTopKHelp,
      onChanged: (v) => change((t) => t.copyWith(topK: v?.round())),
    ),
    _gap(),
    _number(
      'minP',
      'Min-p',
      value: t.minP,
      range: ParamLimits.minP,
      step: 0.01,
      help: context.l10n.eaMinPHelp,
      onChanged: (v) => change((t) => t.copyWith(minP: v)),
    ),
    _gap(),
    _number(
      'typicalP',
      'Typical-p',
      value: t.typicalP,
      range: ParamLimits.typicalP,
      step: 0.05,
      help: context.l10n.eaTypicalHelp,
      onChanged: (v) => change((t) => t.copyWith(typicalP: v)),
    ),
    ParamExpansion(
      id: 'adv-block-repeat',
      title: context.l10n.eaRepetitionDry,
      children: [
        _gap(),
        _number(
          'repeatPenalty',
          context.l10n.eaRepeatPenalty,
          value: t.repeatPenalty,
          range: ParamLimits.repeatPenalty,
          step: 0.05,
          help: context.l10n.eaRepeatPenaltyHelp,
          onChanged: (v) => change((t) => t.copyWith(repeatPenalty: v)),
        ),
        _gap(),
        _number(
          'repeatLastN',
          context.l10n.eaPenaltyWindow,
          value: t.repeatLastN?.toDouble(),
          range: ParamLimits.repeatLastN,
          step: 1,
          decimals: 0,
          help: context.l10n.eaPenaltyWindowHelp,
          onChanged: (v) => change((t) => t.copyWith(repeatLastN: v?.round())),
        ),
        _gap(),
        _number(
          'dryMultiplier',
          context.l10n.eaDryMultiplier,
          value: t.dryMultiplier,
          range: ParamLimits.dryMultiplier,
          step: 0.05,
          help: context.l10n.eaDryMultiplierHelp,
          onChanged: (v) => change((t) => t.copyWith(dryMultiplier: v)),
        ),
        _gap(),
        _number(
          'dryBase',
          context.l10n.eaDryBase,
          value: t.dryBase,
          range: ParamLimits.dryBase,
          step: 0.05,
          help: context.l10n.eaDryBaseHelp,
          onChanged: (v) => change((t) => t.copyWith(dryBase: v)),
        ),
        _gap(),
        _number(
          'dryAllowedLength',
          context.l10n.eaDryLength,
          value: t.dryAllowedLength?.toDouble(),
          range: ParamLimits.dryAllowedLength,
          step: 1,
          decimals: 0,
          help: context.l10n.eaDryLengthHelp,
          onChanged: (v) =>
              change((t) => t.copyWith(dryAllowedLength: v?.round())),
        ),
        _gap(),
        _number(
          'dryPenaltyLastN',
          context.l10n.eaDryWindow,
          value: t.dryPenaltyLastN?.toDouble(),
          range: ParamLimits.dryPenaltyLastN,
          step: 1,
          decimals: 0,
          help: context.l10n.eaDryWindowHelp,
          onChanged: (v) =>
              change((t) => t.copyWith(dryPenaltyLastN: v?.round())),
        ),
      ],
    ),
    ParamExpansion(
      id: 'adv-block-xtc',
      title: context.l10n.eaXtcBlock,
      children: [
        _gap(),
        _number(
          'xtcProbability',
          context.l10n.eaXtcProb,
          value: t.xtcProbability,
          range: ParamLimits.xtcProbability,
          step: 0.05,
          help: context.l10n.eaXtcProbHelp,
          onChanged: (v) => change((t) => t.copyWith(xtcProbability: v)),
        ),
        _gap(),
        _number(
          'xtcThreshold',
          context.l10n.eaXtcThreshold,
          value: t.xtcThreshold,
          range: ParamLimits.xtcThreshold,
          step: 0.01,
          help: context.l10n.eaXtcThresholdHelp,
          onChanged: (v) => change((t) => t.copyWith(xtcThreshold: v)),
        ),
        _gap(),
        _number(
          'topNSigma',
          'Top-n σ',
          value: t.topNSigma,
          range: ParamLimits.topNSigma,
          step: 0.1,
          decimals: 1,
          help: context.l10n.eaTopNSigmaHelp,
          onChanged: (v) => change((t) => t.copyWith(topNSigma: v)),
        ),
        _gap(),
        _number(
          'dynatempRange',
          context.l10n.eaDynatempRange,
          value: t.dynatempRange,
          range: ParamLimits.dynatempRange,
          step: 0.05,
          help: context.l10n.eaDynatempRangeHelp,
          onChanged: (v) => change((t) => t.copyWith(dynatempRange: v)),
        ),
        _gap(),
        _number(
          'dynatempExponent',
          context.l10n.eaDynatempExp,
          value: t.dynatempExponent,
          range: ParamLimits.dynatempExponent,
          step: 0.1,
          decimals: 1,
          onChanged: (v) => change((t) => t.copyWith(dynatempExponent: v)),
        ),
      ],
    ),
    ParamExpansion(
      id: 'adv-block-mirostat',
      title: 'Mirostat',
      children: [
        _gap(),
        _number(
          'mirostat',
          'Mirostat',
          value: t.mirostat?.toDouble(),
          range: ParamLimits.mirostat,
          step: 1,
          decimals: 0,
          help: context.l10n.eaMirostatHelp,
          onChanged: (v) => change((t) => t.copyWith(mirostat: v?.round())),
        ),
        _gap(),
        _number(
          'mirostatTau',
          'Mirostat tau',
          value: t.mirostatTau,
          range: ParamLimits.mirostatTau,
          step: 0.1,
          decimals: 1,
          help: context.l10n.eaMirostatTauHelp,
          onChanged: (v) => change((t) => t.copyWith(mirostatTau: v)),
        ),
        _gap(),
        _number(
          'mirostatEta',
          'Mirostat eta',
          value: t.mirostatEta,
          range: ParamLimits.mirostatEta,
          step: 0.01,
          help: context.l10n.eaMirostatEtaHelp,
          onChanged: (v) => change((t) => t.copyWith(mirostatEta: v)),
        ),
      ],
    ),
    _gap(),
    ParamField(
      field: 'samplers',
      label: context.l10n.eaSamplerOrder,
      dimmed: false,
      help: context.l10n.eaSamplerOrderHelp,
      child: TextParamField(
        id: 'adv-samplers',
        value: t.samplers,
        hint: context.l10n.mpServerDefault,
        validate: (text) {
          final names = text
              .split(';')
              .where((n) => n.trim().isNotEmpty)
              .length;
          return names > ParamLimits.samplersMaxEntries
              ? context.l10n.eaSamplersMax(ParamLimits.samplersMaxEntries)
              : null;
        },
        onChanged: (v) => change((t) => t.copyWith(samplers: v)),
      ),
    ),
    _gap(),
    ParamField(
      field: 'reasoningBudgetMessage',
      label: context.l10n.eaReasoningEndPhrase,
      dimmed: false,
      help: context.l10n.eaReasoningEndHelp,
      child: TextParamField(
        id: 'adv-reasoningBudgetMessage',
        value: t.reasoningBudgetMessage,
        onChanged: (v) => change((t) => t.copyWith(reasoningBudgetMessage: v)),
      ),
    ),
  ];

  // ── DS4 ─────────────────────────────────────────────────────────────────

  List<Widget> _ds4Fields(
    BuildContext context,
    EngineTuning t,
    void Function(EngineTuning Function(EngineTuning)) change,
  ) => [
    _number(
      'topK',
      'Top-k',
      value: t.topK?.toDouble(),
      range: ParamLimits.topK,
      step: 1,
      decimals: 0,
      badge: context.l10n.eaOnlyThinkingOff,
      help: context.l10n.eaTopKHelp,
      onChanged: (v) => change((t) => t.copyWith(topK: v?.round())),
    ),
    _gap(),
    _number(
      'minP',
      'Min-p',
      value: t.minP,
      range: ParamLimits.minP,
      step: 0.01,
      badge: context.l10n.eaOnlyThinkingOff,
      help: context.l10n.eaMinPHelp,
      onChanged: (v) => change((t) => t.copyWith(minP: v)),
    ),
  ];

  // ── Ollama ──────────────────────────────────────────────────────────────

  List<Widget> _ollamaFields(
    BuildContext context,
    WidgetRef ref,
    EngineTuning t,
    void Function(EngineTuning Function(EngineTuning)) change,
  ) {
    // «5 min» is Ollama's own: the key is left out.
    final keep = t.keepAlive == '5m' ? null : t.keepAlive;
    final warning = keepAliveWarning(t, context.l10n);
    return [
      ParamField(
        field: 'keepAlive',
        label: context.l10n.eaKeepAlive,
        dimmed: false,
        help: context.l10n.eaKeepAliveHelp,
        warnings: [
          if (warning != null)
            SettingsWarning(warning.text, key: const Key('warning-W5')),
        ],
        child: Align(
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: NullableChoice<String>(
              id: 'adv-keepAlive',
              value: keep,
              options: [
                (null, context.l10n.eaKeepDefault),
                ('0', context.l10n.eaUnloadNow),
                ('30m', '30 min'),
                ('1h', '1 h'),
                ('-1', context.l10n.eaAlways),
              ],
              onChanged: (v) => change((t) => t.copyWith(keepAlive: v)),
            ),
          ),
        ),
      ),
      // The context of THE Ollama of this machine: a custom server that only
      // speaks its dialect has its own, which `/api/ps` here knows nothing of.
      if (engine == LocalAiBackend.ollama) ...[_gap(), const _OllamaContext()],
    ];
  }

  // ── what every engine has ───────────────────────────────────────────────

  Widget _contextField(
    BuildContext context,
    WidgetRef ref,
    EngineTuning t,
    void Function(EngineTuning Function(EngineTuning)) change,
  ) {
    final defaultChars = EngineTuning.defaultFor(engine).contextChars;
    final contextTokens = _contextTokensOf(ref);
    final warning = contextBudgetWarning(
      contextChars: t.contextChars,
      contextTokens: contextTokens,
      // Only Ollama lets a prompt that is too long slide in silently.
      refuses: dialect != Dialect.ollama,
      l10n: context.l10n,
    );
    return ParamField(
      key: const Key('adv-contextChars-block'),
      field: 'contextChars',
      label: context.l10n.eaContextPerCall,
      dimmed: false,
      help: context.l10n.eaContextPerCallHelp(
        formatTokens(t.contextChars ~/ 4),
      ),
      warnings: [
        if (warning != null)
          SettingsWarning(warning.text, key: const Key('warning-W6')),
      ],
      child: CharsStepper(
        id: 'adv-contextChars',
        value: t.contextChars,
        min: ParamLimits.contextChars.min.toInt(),
        max: ParamLimits.contextChars.max.toInt(),
        defaultValue: defaultChars,
        onChanged: (v) => change((t) => t.copyWith(contextChars: v)),
      ),
    );
  }

  /// The context in tokens that W6 compares the agent's input with: what the
  /// server says it has — Qwen's `/props`, Ollama's `/api/ps` — else the
  /// engine's own figure; none for a server nobody knows.
  int? _contextTokensOf(WidgetRef ref) {
    switch (engine) {
      case LocalAiBackend.llamacpp:
        return ref.watch(qwenPropsProvider).valueOrNull?.contextTokens ??
            EngineProfile.of(engine).serverContextTokens;
      case LocalAiBackend.ds4:
        return EngineProfile.of(engine).serverContextTokens;
      case LocalAiBackend.ollama:
        final live = ref.watch(enginesLiveProvider).valueOrNull;
        final model = ref.watch(
          extendedSettingsProvider.select(
            (s) => engineTargetOf(s, LocalAiBackend.ollama)?.model,
          ),
        );
        return ollamaContextInUse(live, model);
      case LocalAiBackend.custom:
        return null;
    }
  }

  /// A number on a scale: the slider and its field, «Predefinito del server»
  /// for none.
  Widget _number(
    String field,
    String label, {
    required double? value,
    required NumRange range,
    required double step,
    required ValueChanged<double?> onChanged,
    int decimals = 2,
    String? help,
    String? badge,
  }) => ParamField(
    key: Key('adv-$field-block'),
    field: field,
    label: label,
    dimmed: false,
    help: help,
    badge: badge,
    child: ParamSlider(
      id: 'adv-$field',
      value: value,
      range: range,
      step: step,
      decimals: decimals,
      onChanged: onChanged,
    ),
  );
}

/// The entry of `/api/ps` for [model]: Ollama lists the tagged name, so a
/// model saved as «qwen3» is the entry «qwen3:latest»
/// ([LocalAiPresets.sameOllamaModel]). Null when it is not loaded.
OllamaLoadedModel? _loadedEntry(EngineLive? live, String? model) {
  if (live == null || model == null || model.isEmpty) return null;
  for (final m in live.ollamaLoaded) {
    if (LocalAiPresets.sameOllamaModel(m.name, model)) return m;
  }
  return null;
}

/// Whether Ollama holds [model] in memory right now, per `/api/ps`.
bool ollamaModelLoaded(EngineLive? live, String? model) =>
    _loadedEntry(live, model) != null;

/// The model's loaded context, from `/api/ps`: the entry of [model] in
/// [live], or null when the model is not loaded or Ollama does not say.
int? ollamaContextInUse(EngineLive? live, String? model) =>
    _loadedEntry(live, model)?.contextLength;

// ---------------------------------------------------------------------------
// Qwen: what it generates with when nothing is said.
// ---------------------------------------------------------------------------

/// «Lasciati su «Predefinito del server», valgono quelli…»: the model's own,
/// and for Qwen the real ones when `/props` answers — read once, when the tab
/// is on screen, with no GPU.
class _QwenDefaultsNote extends ConsumerWidget {
  const _QwenDefaultsNote({required this.live});

  /// Whether this is the Qwen of this machine, whose `/props` can be asked.
  /// A custom server that speaks llama.cpp is another address.
  final bool live;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final props = live ? ref.watch(qwenPropsProvider).valueOrNull : null;
    final line = props == null ? '' : qwenDefaultsLine(props, context.l10n);
    final text = line.isNotEmpty
        ? context.l10n.eaQwenDefaultsLive(line)
        : live
        ? context.l10n.eaQwenDefaultsGguf
        : context.l10n.eaQwenDefaultsModel;
    return Text(
      text,
      key: const Key('adv-defaults-note'),
      style: SettingsText.helper,
    );
  }
}

// ---------------------------------------------------------------------------
// Ollama: the context, read and never set.
// ---------------------------------------------------------------------------

/// The context Ollama runs the model with: it is not set from here —
/// Ollama ignores `num_ctx` on its `/v1` route — so this reads it and shows
/// the two ways to change it, to copy. The app never runs them.
class _OllamaContext extends ConsumerWidget {
  const _OllamaContext();

  /// An example, not a recommendation: it covers the agent's default input.
  static const String _example = '32768';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(enginesLiveProvider).valueOrNull;
    final model = ref.watch(
      extendedSettingsProvider.select(
        (s) => engineTargetOf(s, LocalAiBackend.ollama)?.model,
      ),
    );
    final tokens = ollamaContextInUse(live, model);
    final loaded = ollamaModelLoaded(live, model);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              AppIcons.info,
              size: AppIcons.smallSize,
              color: Colors.white.withValues(alpha: 0.6),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                ollamaContextLine(
                  tokens: tokens,
                  loaded: loaded,
                  l10n: context.l10n,
                ),
                key: const Key('adv-ollama-context'),
                style: SettingsText.helper,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(context.l10n.eaChangeModelfile, style: SettingsText.detail),
        const SizedBox(height: 6),
        CopyBlock(
          id: 'adv-copy-modelfile',
          text: 'PARAMETER num_ctx $_example',
          label: context.l10n.eaCopyModelfile,
        ),
        const SizedBox(height: 10),
        Text(context.l10n.eaOrService, style: SettingsText.detail),
        const SizedBox(height: 6),
        CopyBlock(
          id: 'adv-copy-env',
          text: '[Service]\nEnvironment="OLLAMA_CONTEXT_LENGTH=$_example"',
          label: context.l10n.eaCopyServiceVar,
        ),
        const SizedBox(height: 6),
        Text(context.l10n.eaNeverRuns, style: SettingsText.detail),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// What the engine refused.
// ---------------------------------------------------------------------------

/// The refusals of this engine, from `paramsRejectedProvider`, and «Riprova i
/// parametri rifiutati»: the transport leaves out for good what a backend
/// named in a 400, and says so here — never silently (D10).
class _RefusalsBlock extends ConsumerWidget {
  const _RefusalsBlock({required this.engine});

  final LocalAiBackend engine;

  void _retry(BuildContext context, WidgetRef ref) {
    final client = ref.read(llmClientProvider);
    final seen = <(String, String)>{};
    for (final r in ref.read(paramsRejectedForProvider(engine))) {
      // Only what a backend named was remembered; a mute 400 left no memory.
      if (r.remembered && seen.add((r.url, r.model))) {
        client.forgetRefusals(r.url, r.model);
      }
    }
    ref.read(paramsRejectedProvider.notifier).clearFor(engine);
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(context.l10n.eaRetrySoon)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(paramsRejectedForProvider(engine));
    if (list.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        key: const Key('adv-refusals'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ParamBlock(
            title: context.l10n.eaRecentRefusals,
            children: [
              for (final r in list)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(r.describe(), style: SettingsText.helper),
                ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: SettingsAction(
                  key: const Key('adv-refusals-retry'),
                  label: context.l10n.eaRetryRefused,
                  icon: AppIcons.replay,
                  onPressed: () => _retry(context, ref),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
