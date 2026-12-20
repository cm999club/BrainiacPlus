import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/model_params/model_profile.dart';
import '../../../../../core/services/local_ai_presets.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../../core/widgets/model_logo.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../../providers/extended_settings_provider.dart';
import '../../../providers/model_params_provider.dart';
import '../../settings_text.dart';
import 'model_params_section.dart';
import 'model_params_text.dart';
import 'profile_figures.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

/// «Come risponde, uso per uso»: a row for each profile with the engine and
/// model that answer it, how it reasons, how long a reply can be with the
/// minutes that costs on the engine in use, and its time limit. Always open:
/// it is the answer to «con cosa gira ogni uso?». A tap on a row chooses that
/// profile ([selectedModelProfileProvider]), then [onOpen] runs. On the
/// Motore tab, where the editor is not, the rows are links (a chevron) and
/// [onOpen] takes the person to the page «Parametri del modello», on the
/// editor. On that page they are its only profile picker ([asChoice]: no
/// chevron, the chosen one marked) and [onOpen] brings the editor under
/// them into view. The editor had a segmented picker of its own, a second
/// one for the same choice, clipped mid-word at a large text size.
///
/// The minutes are `min(tokens ÷ speed, time limit)`; the speed is the
/// average Qwen reports on `/metrics` when it answers, the measured reference
/// otherwise, and Ollama has none (tokens only). A wait of more than half an
/// hour carries a ⚠.
class ProfileSummary extends ConsumerWidget {
  /// Called after a tap has chosen the row's profile, with that profile.
  /// Null: the tap only chooses.
  final ValueChanged<ModelProfileId>? onOpen;

  /// The rows are a choice of profile, not links to a page: no chevron, the
  /// chosen row marked. The page «Parametri del modello» uses them so; on
  /// the Motore tab they open that page.
  final bool asChoice;

  const ProfileSummary({super.key, this.onOpen, this.asChoice = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profiles = ref.watch(modelProfilesProvider);
    final settings = ref.watch(extendedSettingsProvider);
    final engine = ref.watch(activeEngineProvider);
    final dialect = ref.watch(activeDialectProvider);
    final speed = ref.watch(engineSpeedProvider);
    final selected = ref.watch(selectedModelProfileProvider);

    final model = settings.aiTarget.model?.trim() ?? '';
    final answers =
        '${LocalAiPresets.label(engine)} · '
        '${model.isEmpty ? 'nessun modello scelto' : model}';

    return Column(
      key: const Key('params-summary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final id in ModelProfileId.values) ...[
          _SummaryRow(
            id: id,
            selected: id == selected,
            link: !asChoice,
            // The background tasks answer per agent: each persona may have a
            // model of its own («Modelli per agente»), so there is no one
            // engine to name — the estimate is on the one that answers by
            // default.
            engineText: id == ModelProfileId.background
                ? context.l10n.mpPerAgentEstimate(
                    engineShortName(engine, context.l10n),
                  )
                : answers,
            // Per agente there is no one model to show.
            mark: id == ModelProfileId.background
                ? null
                : ModelMark(model: model, size: 14, gap: 6),
            line: summarizeProfile(
              profiles: profiles,
              id: id,
              engine: engine,
              dialect: dialect,
              tokPerSec: speed(engine),
              l10n: context.l10n,
            ),
            // The profile first, then the page: the page opens on the
            // profile the row says, never on the one chosen before.
            onTap: () {
              ref.read(selectedModelProfileProvider.notifier).state = id;
              onOpen?.call(id);
            },
          ),
          if (id != ModelProfileId.values.last) const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.id,
    required this.selected,
    required this.link,
    required this.engineText,
    this.mark,
    required this.line,
    required this.onTap,
  });

  final ModelProfileId id;
  final bool selected;

  /// The row opens a page: it ends with a chevron. A choice does not.
  final bool link;
  final String engineText;

  /// The logo of the model that answers, before [engineText].
  final Widget? mark;
  final ProfileSummaryLine line;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = id.name;
    return Semantics(
      button: true,
      selected: selected,
      // A choice among five, as a screen reader says it.
      inMutuallyExclusiveGroup: !link,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: Key('params-row-$name'),
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: selected
                  ? HudTheme.accent.withValues(alpha: 0.08)
                  : Colors.white.withValues(alpha: 0.03),
              border: Border.all(
                color: selected
                    ? HudTheme.accent.withValues(alpha: 0.5)
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            profileLabel(id, context.l10n),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ?mark,
                              Flexible(
                                child: Text(
                                  engineText,
                                  key: Key('params-row-$name-engine'),
                                  style: SettingsText.detail,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${line.reasoning} · ${line.length} · ${line.limit}',
                        key: Key('params-row-$name-detail'),
                        style: SettingsText.helper,
                      ),
                    ],
                  ),
                ),
                if (line.longWait)
                  Padding(
                    padding: const EdgeInsets.only(left: 8, top: 2),
                    child: Tooltip(
                      message: context.l10n.mpOverHalfHour,
                      child: Icon(
                        AppIcons.warning,
                        key: Key('params-row-$name-warning'),
                        size: 16,
                        color: HudTheme.amber,
                      ),
                    ),
                  ),
                if (link)
                  Padding(
                    padding: const EdgeInsets.only(left: 6, top: 2),
                    child: Icon(
                      AppIcons.chevronRight,
                      size: AppIcons.smallSize,
                      color: Colors.white.withValues(
                        alpha: selected ? 0.9 : 0.4,
                      ),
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
