import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/model_params/backend_caps.dart';
import '../../../../../core/model_params/model_profile.dart';
import '../../../../../core/model_params/param_probe.dart';
import '../../../../../core/model_params/rejection.dart';
import '../../../../../core/services/engine_family.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../ai_assistant/controllers/chat_scope.dart'
    show chatTaskRunningProvider;
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/model_params_provider.dart';
import '../../../providers/param_probe_provider.dart';
import '../../../settings_paths.dart';
import '../../settings_action.dart';
import '../../settings_text.dart';
import 'model_params_section.dart';
import 'model_params_text.dart';
import 'param_controls.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Prova sul motore» (spec 2026-10-20-model-params, D9): one real call, never
/// automatic, that reads back what the engine did with the parameters of the
/// profile and call selected. A request that was accepted does not say whether
/// a value had any effect; this does, as far as it can be observed — and says
/// «non verificabile» where it cannot (DS4, a strict OpenAI server) instead of
/// guessing.
///
/// It takes the GPU: it waits its turn behind a chat reply ([ProbeGate], with
/// «Annulla»), and the button is off — with the reason — while an agent task
/// holds the GPU, because a task can keep it for an hour. The request, the
/// reading and the verdicts are `ParamProbe`'s; this only lays them out.
class ParamProbePanel extends ConsumerStatefulWidget {
  const ParamProbePanel({super.key});

  @override
  ConsumerState<ParamProbePanel> createState() => _ParamProbePanelState();
}

/// What a probe was run on, kept beside its result so a later change of card
/// or profile does not make the result say something it was not about.
class _Ran {
  const _Ran({
    required this.engine,
    required this.model,
    required this.profile,
    required this.use,
    required this.report,
  });

  final LocalAiBackend engine;
  final String model;
  final ModelProfileId profile;
  final ModelUse use;
  final ProbeReport report;
}

class _ParamProbePanelState extends ConsumerState<ParamProbePanel> {
  /// The card the person chose; null follows the engine that answers.
  LocalAiBackend? _chosen;

  /// Where the running probe is; null when none is.
  ProbePhase? _phase;
  ProbeCancel? _cancel;
  _Ran? _ran;

  static const _cards = [
    (LocalAiBackend.llamacpp, 'Qwen'),
    (LocalAiBackend.ollama, 'Ollama'),
    (LocalAiBackend.ds4, 'DS4'),
    (LocalAiBackend.custom, 'Personalizzato'),
  ];

  @override
  void dispose() {
    // The panel going away must not leave a request holding the GPU.
    _cancel?.cancel();
    super.dispose();
  }

  Future<void> _run(
    LocalAiBackend engine,
    ({String url, String model}) target,
  ) async {
    final use = ref.read(previewUseProvider);
    final profile = ref.read(selectedModelProfileProvider);
    final params = ref.read(modelParamsSourceProvider)(use);
    final dialect = dialectFor(engine, params.customDialect);
    final cancel = ProbeCancel();
    setState(() {
      _cancel = cancel;
      _phase = ProbePhase.running;
      _ran = null;
    });
    final report = await ref
        .read(paramProbeProvider)
        .run(
          params,
          dialect,
          url: target.url,
          model: target.model,
          gate: ref.read(probeGateProvider),
          signal: cancel,
          engine: engine,
          onPhase: (phase) {
            if (mounted) setState(() => _phase = phase);
          },
        );
    if (!mounted) return;
    setState(() {
      _cancel = null;
      _phase = null;
      // A probe the person cancelled has nothing to show.
      _ran = report.cancelled
          ? null
          : _Ran(
              engine: engine,
              model: target.model,
              profile: profile,
              use: use,
              report: report,
            );
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(extendedSettingsProvider);
    final active = ref.watch(activeEngineProvider);
    final id = ref.watch(selectedModelProfileProvider);
    final use = ref.watch(previewUseProvider);
    final taskRunning = ref.watch(chatTaskRunningProvider);
    final engine = _chosen ?? active;
    final profile = ref.watch(modelProfilesProvider).profileFor(id);
    final running = _phase != null;

    final reserveUrl = settings.aiTarget.fallbackBaseUrl;
    final reserve = settings.aiFailoverEnabled && reserveUrl != null
        ? LocalAiPresets.backendForUrl(reserveUrl)
        : null;
    String role(LocalAiBackend e) => e == active
        ? context.l10n.mpRoleActive
        : e == reserve
        ? context.l10n.mpRoleReserve
        : '';

    // Why it can not be pressed, in order of what the person can do about it.
    final target = engineTargetOf(settings, engine);
    final String? reason;
    if (taskRunning) {
      reason = context.l10n.ppTaskRunning;
    } else if (target == null) {
      // La prova sta nella pagina «Parametri del modello»: la card del motore
      // è nella scheda, e il posto si dice per intero.
      reason = context.l10n.ppNoAddress(
        engineShortName(engine, context.l10n),
        kSettingsEngine,
      );
    } else if (target.model.isEmpty) {
      reason = context.l10n.ppNoModel(
        engineShortName(engine, context.l10n),
        kSettingsModels,
      );
    } else {
      reason = null;
    }

    return Column(
      key: const Key('params-probe'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(context.l10n.ppIntro, style: SettingsText.helper),
        const SizedBox(height: 12),
        Text(
          context.l10n.ppHeading(
            profileLabel(id, context.l10n),
            useLabel(use, context.l10n),
            profile.calls.length > 1 ? context.l10n.ppChosenInPreview : '',
          ),
          key: const Key('probe-heading'),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<LocalAiBackend>(
              key: const Key('probe-engine'),
              segments: [
                for (final (e, cardLabel) in _cards)
                  ButtonSegment(
                    value: e,
                    label: Text(
                      '${e == LocalAiBackend.custom ? context.l10n.mpCustom : cardLabel}${role(e)}',
                    ),
                  ),
              ],
              selected: {engine},
              showSelectedIcon: false,
              // A probe in flight is about the engine it was started on.
              onSelectionChanged: running
                  ? null
                  : (s) => setState(() => _chosen = s.first),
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
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SettingsAction(
              key: const Key('probe-run'),
              label: context.l10n.ppTryOn(
                engineShortName(engine, context.l10n),
              ),
              icon: AppIcons.flaskConical,
              busy: running,
              onPressed: reason == null ? () => _run(engine, target!) : null,
            ),
            if (running)
              SettingsAction(
                key: const Key('probe-cancel'),
                label: context.l10n.commonCancel,
                weight: ActionWeight.quiet,
                onPressed: () => _cancel?.cancel(),
              ),
          ],
        ),
        if (_phase == ProbePhase.waiting) ...[
          const SizedBox(height: 8),
          Text(
            context.l10n.ppQueued,
            key: const Key('probe-queue'),
            style: SettingsText.helper,
          ),
        ],
        if (_phase == ProbePhase.running)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              engine == LocalAiBackend.ds4
                  ? context.l10n.ppRunningDs4
                  : context.l10n.ppRunning,
              key: const Key('probe-running'),
              style: SettingsText.helper,
            ),
          ),
        if (reason != null && !running) ...[
          const SizedBox(height: 8),
          Text(
            reason,
            key: const Key('probe-disabled-reason'),
            style: SettingsText.helper,
          ),
        ],
        if (_ran != null) _Result(ran: _ran!),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// The result.
// ---------------------------------------------------------------------------

/// What the probe came to, line by line, and the request it sent.
class _Result extends StatelessWidget {
  const _Result({required this.ran});

  final _Ran ran;

  @override
  Widget build(BuildContext context) {
    final r = ran.report;
    final params = r.params;
    return Padding(
      key: const Key('probe-result'),
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _summary(ran, context.l10n),
            key: const Key('probe-summary'),
            style: SettingsText.fieldLabel,
          ),
          const SizedBox(height: 10),
          if (r.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                r.error!,
                key: const Key('probe-error'),
                style: TextStyle(
                  color: SettingsText.errorColor,
                  fontSize: 12.5,
                ),
              ),
            ),
          _line('probe-length', context.l10n.ppLength, r.length),
          _line('probe-reasoning', context.l10n.mpReasoning, r.reasoning),
          _line(
            'probe-params',
            context.l10n.ppParams,
            r.paramsVerdict,
            // The rows themselves, when there are any: a ✓ or ✗ each.
            text: params?.map((f) => f.text).join(' · '),
          ),
          if (r.context != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                r.context!,
                key: const Key('probe-context'),
                style: SettingsText.helper,
              ),
            ),
          if (r.refusals.isNotEmpty)
            Padding(
              key: const Key('probe-refusals'),
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final refusal in r.refusals)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        _refusalText(refusal, context.l10n),
                        style: const TextStyle(
                          color: HudTheme.amber,
                          fontSize: 12.5,
                          height: 1.4,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ParamExpansion(
            id: 'probe-sent-block',
            title: context.l10n.ppSent,
            children: [
              CopyBlock(
                key: const Key('probe-sent'),
                id: 'probe-sent-copy',
                text: const JsonEncoder.withIndent('  ').convert(r.sent),
                label: context.l10n.mpCopyRequest,
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// «✓», «✗» or an «i»: how the line stands, in the HUD's own colours.
  Widget _line(String key, String label, Verdict v, {String? text}) {
    final (icon, color) = switch (v.kind) {
      VerdictKind.ok => (AppIcons.check, HudTheme.ok),
      VerdictKind.mismatch => (AppIcons.xCircle, HudTheme.danger),
      VerdictKind.unknown => (AppIcons.info, Colors.white54),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2, right: 8),
            child: Icon(icon, size: AppIcons.smallSize - 2, color: color),
          ),
          Expanded(
            child: Text(
              '$label: ${text ?? v.text}',
              key: Key(key),
              style: SettingsText.helper.copyWith(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  /// «Ollama · qwen3.8-27b · Profilo Chat · Risposta» and, on the
  /// next line of thought, the HTTP status, the time, the tokens and why it
  /// stopped.
  static String _summary(_Ran ran, AppLocalizations t) {
    final r = ran.report;
    final what = t.ppWhat(
      EngineFamily.of(ran.engine).label,
      ran.model,
      profileLabel(ran.profile, t),
      useLabel(ran.use, t),
    );
    final facts = [
      if (r.status != null) 'HTTP ${r.status}' else t.ppNoAnswer,
      if (r.status != null)
        '${formatDecimal(r.elapsed.inMilliseconds / 1000, maxDecimals: 1)} s',
      if (r.completionTokens != null) t.ppTokens('${r.completionTokens}'),
      if (r.finishReason != null) t.ppFinish('${r.finishReason}'),
      if (r.waited >= const Duration(seconds: 1))
        t.ppQueuedFor(formatEstimate(r.waited)),
    ];
    return '$what — ${facts.join(' · ')}';
  }

  static String _refusalText(ParamRejection r, AppLocalizations t) =>
      r.remembered ? t.ppRefusedRemembered(r.keys.join(', ')) : t.ppRefused400;
}
