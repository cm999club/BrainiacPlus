import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/model_params/model_profile.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../../ai_assistant/mcp/mcp_providers.dart';
import '../../../../ai_assistant/services/agent_tool_schemas.dart';
import '../../../../ai_assistant/services/code_map_features.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/model_params_provider.dart';
import '../../settings_text.dart';
import 'model_params_section.dart';
import 'model_params_text.dart';
import 'param_controls.dart';
import 'preview_figures.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Anteprima della richiesta» (spec 2026-10-20-model-params, D8): what a call
/// of the selected profile would send to each engine — the exact body, in the
/// order the transport builds it — and the two lists that say what the body
/// does not carry: what was set and is not sent («Non inviato»), what is sent
/// and the engine overrides («Senza effetto»). Then what the app itself does
/// for the call, which no key says.
///
/// It is free: nothing is asked of a server and the GPU is never touched; the
/// body is `mapRequestForEngine`'s, so the preview cannot say what the wire
/// does not. For the part that does reach an engine, see «Prova sul motore».
class RequestPreview extends ConsumerStatefulWidget {
  const RequestPreview({super.key});

  @override
  ConsumerState<RequestPreview> createState() => _RequestPreviewState();
}

class _RequestPreviewState extends ConsumerState<RequestPreview> {
  /// The card the person chose; null follows the engine that answers.
  LocalAiBackend? _chosen;

  static const _cards = [
    (LocalAiBackend.llamacpp, 'Qwen'),
    (LocalAiBackend.ollama, 'Ollama'),
    (LocalAiBackend.ds4, 'DS4'),
    (LocalAiBackend.custom, 'Personalizzato'),
  ];

  @override
  Widget build(BuildContext context) {
    final profiles = ref.watch(modelProfilesProvider);
    final settings = ref.watch(extendedSettingsProvider);
    final active = ref.watch(activeEngineProvider);
    final id = ref.watch(selectedModelProfileProvider);
    final use = ref.watch(previewUseProvider);
    final engine = _chosen ?? active;

    // The reserve is the engine the route hands over to while the switch for
    // it is on.
    final reserveUrl = settings.aiTarget.fallbackBaseUrl;
    final reserve = settings.aiFailoverEnabled && reserveUrl != null
        ? LocalAiPresets.backendForUrl(reserveUrl)
        : null;
    String role(LocalAiBackend e) => e == active
        ? context.l10n.mpRoleActive
        : e == reserve
        ? context.l10n.mpRoleReserve
        : '';

    final target = engineTargetOf(settings, engine);
    final params = ref.watch(modelParamsSourceProvider)(use);
    final profile = profiles.profileFor(id);

    // Only the steps of an agent offer the tools; the planner and the
    // synthesis of a team answer in text, and the chat has none.
    final tools = profile.tools;
    int? toolCount;
    if (tools != null &&
        tools.nativeToolCalls &&
        (use == ModelUse.agentStep || use == ModelUse.backgroundStep)) {
      toolCount =
          AgentToolSchemas.forRun(tools.toFeatures(), sandbox: false).length +
          ref.watch(mcpToolCountProvider);
    }

    final data = buildRequestPreview(
      params: params,
      engine: engine,
      model: target?.model ?? '',
      toolCount: toolCount,
      l10n: context.l10n,
    );

    final roleNote = engine == LocalAiBackend.custom && target == null
        ? context.l10n.mpCustomNoAddress
        : engine != active && engine != reserve
        ? context.l10n.mpNotEngineNorReserve(
            engineShortName(engine, context.l10n),
          )
        : null;

    return Column(
      key: const Key('params-preview'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              context.l10n.mpPreviewHeading(
                profileLabel(id, context.l10n),
                useLabel(use, context.l10n),
              ),
              key: const Key('preview-heading'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (profile.calls.length > 1)
              NullableChoice<ModelUse>(
                id: 'preview-call',
                compact: true,
                value: use,
                options: [
                  for (final u in profile.calls.keys)
                    (u, useLabel(u, context.l10n)),
                ],
                onChanged: (u) =>
                    ref.read(selectedModelCallProvider.notifier).state = u,
              ),
          ],
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<LocalAiBackend>(
              key: const Key('preview-engine'),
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
        if (roleNote != null) ...[
          const SizedBox(height: 8),
          Text(
            roleNote,
            key: const Key('preview-role-note'),
            style: SettingsText.helper,
          ),
        ],
        const SizedBox(height: 12),
        CopyBlock(
          key: const Key('preview-json'),
          id: 'preview-copy',
          text: data.json,
          label: context.l10n.mpCopyRequest,
        ),
        if (data.maxTokensNote != null) ...[
          const SizedBox(height: 8),
          Text(
            data.maxTokensNote!,
            key: const Key('preview-max-note'),
            style: SettingsText.helper,
          ),
        ],
        const SizedBox(height: 4),
        Text(context.l10n.mpFoldedNote, style: SettingsText.detail),
        if (data.notSent.isNotEmpty)
          _Lines(
            id: 'preview-not-sent',
            title: context.l10n.mpNotSent,
            help: context.l10n.mpNotSentSub,
            lines: data.notSent,
          ),
        if (data.noEffect.isNotEmpty)
          _Lines(
            id: 'preview-no-effect',
            title: context.l10n.mpNoEffect,
            help: context.l10n.mpNoEffectSub,
            lines: data.noEffect,
          ),
        _Lines(
          id: 'preview-app',
          title: context.l10n.mpAppDoes,
          help: context.l10n.mpNoKeys,
          lines: data.appSide,
        ),
      ],
    );
  }
}

/// A titled list of lines under the body.
class _Lines extends StatelessWidget {
  const _Lines({
    required this.id,
    required this.title,
    required this.help,
    required this.lines,
  });

  final String id;
  final String title;
  final String help;
  final List<String> lines;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      key: Key(id),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(help, style: SettingsText.detail),
          ],
        ),
        const SizedBox(height: 6),
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(line, style: SettingsText.helper),
          ),
      ],
    ),
  );
}
