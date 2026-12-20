import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../core/heretic/heretic_local_models.dart';
import '../../../../../core/heretic/heretic_suggested_models.dart';
import '../../../../../core/theme/app_icons.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings_action.dart';
import '../../settings_text.dart';
import 'heretic_model_picker.dart';
import 'heretic_parts.dart';

/// «Come si usa» (2026-12-19): the five steps of the card, from the first
/// click to the saved model, then a tip and what Heretic does not do.
class HereticGuide extends StatelessWidget {
  const HereticGuide({
    super.key,
    required this.root,
    required this.modelsRoot,
    required this.onStart,
  });

  /// Where it installs, and where it saves: as the person reads them.
  final String root;
  final String modelsRoot;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final steps = [
      (AppIcons.download, t.hrGuide1T, t.hrGuide1B(root), HudTheme.indigo),
      (AppIcons.brain, t.hrGuide2T, t.hrGuide2B, HudTheme.violetSoft),
      (AppIcons.listChecks, t.hrGuide3T, t.hrGuide3B, HudTheme.accent),
      (AppIcons.flaskConical, t.hrGuide4T, t.hrGuide4B, HudTheme.amber),
      (AppIcons.save, t.hrGuide5T, t.hrGuide5B(modelsRoot), HudTheme.ok),
    ];
    return Column(
      key: const ValueKey('heretic.guide'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t.hrGuideLead, style: SettingsText.helper),
        const SizedBox(height: 14),
        for (var i = 0; i < steps.length; i++)
          _GuideStep(
            step: i + 1,
            icon: steps[i].$1,
            title: steps[i].$2,
            body: steps[i].$3,
            tint: steps[i].$4,
            last: i == steps.length - 1,
          ),
        const SizedBox(height: 6),
        _Callout(
          icon: AppIcons.sparkles,
          tint: HudTheme.accent,
          text: t.hrGuideTip,
        ),
        const SizedBox(height: 8),
        _Callout(icon: AppIcons.info, tint: Colors.white54, text: t.hrGuideNot),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: SettingsAction(
            key: const ValueKey('heretic.guide.start'),
            label: t.hrGuideGo,
            icon: AppIcons.arrowRight,
            weight: ActionWeight.primary,
            onPressed: onStart,
          ),
        ),
      ],
    );
  }
}

/// One step of the guide: its numbered badge on a line that joins it to
/// the next.
class _GuideStep extends StatelessWidget {
  const _GuideStep({
    required this.step,
    required this.icon,
    required this.title,
    required this.body,
    required this.tint,
    required this.last,
  });

  final int step;
  final IconData icon;
  final String title;
  final String body;
  final Color tint;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              HereticIconBadge(icon: icon, tint: tint, step: step),
              if (!last)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 4, bottom: last ? 4 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: SettingsText.cardTitle),
                  const SizedBox(height: 4),
                  Text(body, style: SettingsText.helper),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A tinted box with one line of advice.
class _Callout extends StatelessWidget {
  const _Callout({required this.icon, required this.tint, required this.text});

  final IconData icon;
  final Color tint;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tint.withValues(alpha: 0.25)),
      ),
      child: HereticNote(icon: icon, color: tint, text: text),
    );
  }
}

/// «Il progetto» (2026-12-19): what Heretic is, who wrote it, where it
/// stands, its licence and how to use what it makes.
class HereticAbout extends StatelessWidget {
  const HereticAbout({
    super.key,
    required this.version,
    required this.onOpenRepo,
  });

  final String version;
  final VoidCallback onOpenRepo;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    final facts = [
      (AppIcons.flaskConical, t.hrAboutWhatT, t.hrAboutWhatB, HudTheme.accent),
      (AppIcons.identity, t.hrAboutWhoT, t.hrAboutWhoB, HudTheme.indigo),
      (
        AppIcons.history,
        t.hrAboutStateT,
        t.hrAboutStateB(version),
        HudTheme.amber,
      ),
      (
        AppIcons.license,
        t.hrAboutLicenseT,
        t.hrAboutLicenseB,
        HudTheme.violetSoft,
      ),
      (AppIcons.provenance, t.hrAboutModelsT, t.hrAboutModelsB, HudTheme.ok),
      (AppIcons.shieldAlert, t.hrAboutCareT, t.hrAboutCareB, HudTheme.danger),
    ];
    return Column(
      key: const ValueKey('heretic.about'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            // Two columns when there is room, one on a narrow window.
            final two = box.maxWidth >= 620;
            final w = two ? (box.maxWidth - 10) / 2 : box.maxWidth;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final f in facts)
                  SizedBox(
                    width: w,
                    child: _Fact(
                      icon: f.$1,
                      title: f.$2,
                      body: f.$3,
                      tint: f.$4,
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: SettingsAction(
            key: const ValueKey('heretic.about.repo'),
            label: t.hrAboutRepo,
            icon: AppIcons.externalLink,
            weight: ActionWeight.quiet,
            onPressed: onOpenRepo,
          ),
        ),
      ],
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({
    required this.icon,
    required this.title,
    required this.body,
    required this.tint,
  });

  final IconData icon;
  final String title;
  final String body;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HereticIconBadge(icon: icon, tint: tint, size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 3),
                Text(title, style: SettingsText.cardTitle),
                const SizedBox(height: 4),
                Text(body, style: SettingsText.helper),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The models a first search can start from (2026-12-19): free on
/// Hugging Face, each with its weight and whether it fits this GPU. A tap
/// chooses it as the Hugging Face name of step 1.
class HereticSuggestions extends StatelessWidget {
  const HereticSuggestions({
    super.key,
    required this.vramBytes,
    required this.selectedId,
    required this.enabled,
    required this.onPick,
  });

  final int? vramBytes;
  final String? selectedId;
  final bool enabled;
  final ValueChanged<HereticSuggestedModel> onPick;

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    return Column(
      key: const ValueKey('heretic.suggest'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(AppIcons.sparkles, size: 14, color: HudTheme.accent),
            const SizedBox(width: 6),
            Text(t.hrSuggestTitle, style: SettingsText.fieldLabel),
          ],
        ),
        const SizedBox(height: 4),
        Text(t.hrSuggestLead, style: SettingsText.helper),
        const SizedBox(height: 8),
        for (final m in kHereticSuggestedModels) ...[
          _SuggestionTile(
            model: m,
            fit: m.fitOn(vramBytes),
            selected: m.id == selectedId,
            enabled: enabled,
            onTap: () => onPick(m),
          ),
          const SizedBox(height: 6),
        ],
      ],
    );
  }
}

class _SuggestionTile extends StatelessWidget {
  const _SuggestionTile({
    required this.model,
    required this.fit,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final HereticSuggestedModel model;
  final HereticFit fit;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (fitText, fitColor) = hereticFitLabel(context, fit);
    final params = model.params.toStringAsFixed(1).replaceAll('.', ',');
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: ValueKey('heretic.suggest.${model.id}'),
          borderRadius: BorderRadius.circular(12),
          onTap: enabled ? onTap : null,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
            decoration: BoxDecoration(
              color: selected
                  ? HudTheme.violetSoft.withValues(alpha: 0.12)
                  : Colors.white.withValues(alpha: 0.03),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected
                    ? HudTheme.violetSoft.withValues(alpha: 0.7)
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  selected ? AppIcons.radioOn : AppIcons.download,
                  size: 16,
                  color: selected ? HudTheme.violetSoft : Colors.white54,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        model.id,
                        overflow: TextOverflow.ellipsis,
                        style: SettingsText.detail.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        context.l10n.hrSuggestDetails(
                          params,
                          hereticGb(model.loadBytes),
                          model.license,
                        ),
                        overflow: TextOverflow.ellipsis,
                        style: SettingsText.helper,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                HereticBadge(
                  icon: switch (fit) {
                    HereticFit.fits => AppIcons.checkCircle,
                    HereticFit.fourBitOnly => AppIcons.quantization,
                    HereticFit.tooBig => AppIcons.xCircle,
                    HereticFit.unknown => AppIcons.info,
                  },
                  label: fitText,
                  color: fitColor,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
