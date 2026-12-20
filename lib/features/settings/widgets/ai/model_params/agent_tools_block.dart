import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/model_params/model_profile.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../providers/model_params_provider.dart';
import '../../settings_switch_row.dart';
import '../../settings_text.dart';
import 'model_params_section.dart';
import 'param_controls.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Strumenti» of Agente and Sfondo e team: native tool calls and the three
/// features of the code map, each a switch with what was measured about it.
///
/// This reverses F7 D11 («nessun interruttore in Impostazioni») on purpose:
/// the cost is measured now, and the person asked for the advanced tools. The
/// figures are those of F7 §15.9 — five samples a side, Qwen3.8-27B on
/// llama.cpp, 13 October — and only those: the three-sample ones of §15.7 are
/// superseded and are not quoted.
///
/// They are read when a runner is built, not per call: a catalogue of tools
/// does not change under an agent that is working (D18), which the foot of the
/// editor says. The server's own tools (`--tools`, `--agent`) are not here:
/// they would run commands outside the command guard.
class AgentToolsBlock extends ConsumerWidget {
  const AgentToolsBlock({super.key, required this.profile});

  /// [ModelProfileId.agent] or [ModelProfileId.background].
  final ModelProfileId profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tools = ref.watch(
      modelProfilesProvider.select((p) => p.profileFor(profile).tools),
    );
    if (tools == null) return const SizedBox.shrink();

    void change(AgentTools Function(AgentTools t) f) => updateModelProfile(
      ref,
      profile,
      (p) => p.copyWith(tools: f(p.tools ?? tools)),
    );

    final brief = tools.codeMapBrief;
    // What is true of the switch now: on is the person's own request (the
    // advanced tools), off is how to get them.
    final briefNote = brief ? context.l10n.mpBriefOn : context.l10n.mpBriefOff;
    return Column(
      key: const Key('agent-tools'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ParamBlock(
          title: context.l10n.mpTools,
          children: [
            SettingsSwitchRow(
              key: const Key('tools-native'),
              padding: EdgeInsets.zero,
              title: context.l10n.mpNativeTools,
              subtitle: context.l10n.mpNativeToolsSub,
              value: tools.nativeToolCalls,
              onChanged: (v) => change((t) => t.copyWith(nativeToolCalls: v)),
            ),
            const SizedBox(height: 14),
            SettingsSwitchRow(
              key: const Key('tools-brief'),
              padding: EdgeInsets.zero,
              title: context.l10n.mpCodeMapBrief,
              subtitle: context.l10n.mpCodeMapBriefSub(briefNote),
              value: brief,
              onChanged: (v) => change((t) => t.copyWith(codeMapBrief: v)),
            ),
            const SizedBox(height: 14),
            SettingsSwitchRow(
              key: const Key('tools-tool'),
              padding: EdgeInsets.zero,
              title: context.l10n.mpCodeMapTool,
              subtitle: context.l10n.mpCodeMapToolSub(
                brief ? '' : context.l10n.mpNeedsMap,
              ),
              // The tool without the map is not a thing: the switch waits for
              // the map, like the assert of CodeMapFeatures.
              value: tools.codeMapTool && brief,
              onChanged: brief
                  ? (v) => change((t) => t.copyWith(codeMapTool: v))
                  : null,
            ),
            const SizedBox(height: 14),
            SettingsSwitchRow(
              key: const Key('tools-api'),
              padding: EdgeInsets.zero,
              title: context.l10n.mpAutoApiNotes,
              subtitle: context.l10n.mpAutoApiNotesSub,
              value: tools.codeMapApi,
              onChanged: (v) => change((t) => t.copyWith(codeMapApi: v)),
            ),
            const SizedBox(height: 14),
            SettingsSwitchRow(
              key: const Key('tools-mcp-script'),
              padding: EdgeInsets.zero,
              title: context.l10n.mpMcpScripts,
              subtitle: context.l10n.mpMcpScriptsSub,
              value: tools.mcpScript,
              onChanged: (v) => change((t) => t.copyWith(mcpScript: v)),
            ),
            if (profile == ModelProfileId.background) ...[
              const SizedBox(height: 14),
              SettingsSwitchRow(
                key: const Key('tools-planner'),
                padding: EdgeInsets.zero,
                title: context.l10n.mpPlannerMap,
                subtitle: context.l10n.mpPlannerMapSub,
                value: tools.plannerMap,
                onChanged: (v) => change((t) => t.copyWith(plannerMap: v)),
              ),
            ],
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2, right: 8),
                  child: Icon(
                    AppIcons.shieldAlert,
                    size: AppIcons.smallSize,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
                Expanded(
                  child: Text(
                    context.l10n.mpLlamaToolsNote,
                    style: SettingsText.helper,
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
