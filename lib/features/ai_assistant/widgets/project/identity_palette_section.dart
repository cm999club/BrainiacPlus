import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/theme/contrast.dart';
import '../../services/project_identity_service.dart';
import 'hex_swatch_field.dart';
import 'identity_section.dart';

/// The «Palette» and «Contrasto» blocks of the Identità panel: the colours
/// of the identity as [HexSwatchField]s, the two buttons that fill them in,
/// and the measured contrast of the pairs that carry text.
///
/// Stateless: [draft] is the panel's, every edit goes out through
/// [onChanged] as a new draft. The panel keys this widget with a counter, so
/// a suggestion or a reload makes every field start again from the draft.
class IdentityPaletteSection extends StatelessWidget {
  final ProjectIdentity draft;
  final ValueChanged<ProjectIdentity> onChanged;

  /// A field's text became (or stopped being) a colour; the id is the one in
  /// its key (`primary`, `background-light`, …).
  final void Function(String id, bool valid) onValidChanged;

  final VoidCallback onSuggest;

  /// «Annulla» beside «Suggerisci dal primario»: puts back the palette the
  /// last suggestion replaced. Null — and no button — when there is none to
  /// put back.
  final VoidCallback? onUndoSuggest;

  /// «Estrai dal logo»; null when there is no PNG to read it from.
  final VoidCallback? onExtract;

  /// Something to say about the last extraction.
  final String? message;

  const IdentityPaletteSection({
    super.key,
    required this.draft,
    required this.onChanged,
    required this.onValidChanged,
    required this.onSuggest,
    this.onUndoSuggest,
    required this.onExtract,
    this.message,
  });

  @override
  Widget build(BuildContext context) {
    final light = draft.schemes != ColorSchemes.dark;
    final dark = draft.schemes != ColorSchemes.light;

    Widget field(
      String id,
      String label,
      BrandColor? value,
      ValueChanged<BrandColor?> change, {
      bool nullable = false,
    }) => HexSwatchField(
      key: Key('palette-$id'),
      label: label,
      value: value,
      nullable: nullable,
      onChanged: change,
      onValidChanged: (valid) => onValidChanged(id, valid),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IdentitySection(
          title: context.l10n.idPalette,
          icon: AppIcons.palette,
          hint: context.l10n.idPaletteHint,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _SwatchGrid(
                children: [
                  field(
                    'primary',
                    context.l10n.idPrimary,
                    draft.primary,
                    (c) => onChanged(draft.copyWith(primary: c)),
                  ),
                  field(
                    'secondary',
                    context.l10n.idSecondary,
                    draft.secondary,
                    (c) => onChanged(draft.copyWith(secondary: c)),
                    nullable: true,
                  ),
                  field(
                    'accent',
                    context.l10n.idAccent,
                    draft.accent,
                    (c) => onChanged(draft.copyWith(accent: c)),
                    nullable: true,
                  ),
                  if (light)
                    field(
                      'background-light',
                      context.l10n.idBgLight,
                      draft.background.light,
                      (c) => onChanged(
                        draft.copyWith(
                          background: SchemePair(
                            light: c!,
                            dark: draft.background.dark,
                          ),
                        ),
                      ),
                    ),
                  if (light)
                    field(
                      'surface-light',
                      context.l10n.idSurfaceLight,
                      draft.surface.light,
                      (c) => onChanged(
                        draft.copyWith(
                          surface: SchemePair(
                            light: c!,
                            dark: draft.surface.dark,
                          ),
                        ),
                      ),
                    ),
                  if (light)
                    field(
                      'text-light',
                      context.l10n.idTextLight,
                      draft.text.light,
                      (c) => onChanged(
                        draft.copyWith(
                          text: SchemePair(light: c!, dark: draft.text.dark),
                        ),
                      ),
                    ),
                  if (dark)
                    field(
                      'background-dark',
                      context.l10n.idBgDark,
                      draft.background.dark,
                      (c) => onChanged(
                        draft.copyWith(
                          background: SchemePair(
                            light: draft.background.light,
                            dark: c!,
                          ),
                        ),
                      ),
                    ),
                  if (dark)
                    field(
                      'surface-dark',
                      context.l10n.idSurfaceDark,
                      draft.surface.dark,
                      (c) => onChanged(
                        draft.copyWith(
                          surface: SchemePair(
                            light: draft.surface.light,
                            dark: c!,
                          ),
                        ),
                      ),
                    ),
                  if (dark)
                    field(
                      'text-dark',
                      context.l10n.idTextDark,
                      draft.text.dark,
                      (c) => onChanged(
                        draft.copyWith(
                          text: SchemePair(light: draft.text.light, dark: c!),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    key: const Key('identity-suggest'),
                    onPressed: onSuggest,
                    icon: Icon(AppIcons.propose, size: 15),
                    label: Text(context.l10n.idSuggest),
                  ),
                  if (onUndoSuggest != null)
                    Tooltip(
                      message: context.l10n.idUndoSuggest,
                      child: TextButton.icon(
                        key: const Key('identity-suggest-undo'),
                        onPressed: onUndoSuggest,
                        icon: Icon(AppIcons.undo, size: 15),
                        label: Text(context.l10n.commonCancel),
                      ),
                    ),
                  Tooltip(
                    message: onExtract == null ? context.l10n.idNeedsPng : '',
                    child: OutlinedButton.icon(
                      key: const Key('identity-extract'),
                      onPressed: onExtract,
                      icon: Icon(AppIcons.pipette, size: 15),
                      label: Text(context.l10n.idExtract),
                    ),
                  ),
                ],
              ),
              if (message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    message!,
                    key: const Key('identity-palette-message'),
                    style: const TextStyle(
                      color: AppColors.systemOrange,
                      fontSize: 12,
                    ),
                  ),
                ),
            ],
          ),
        ),
        IdentitySection(
          title: context.l10n.idContrast,
          icon: AppIcons.visibilityOn,
          hint: context.l10n.idContrastHint,
          child: ContrastBadges(identity: draft),
        ),
      ],
    );
  }
}

/// The colours three by three — the brand's own, the light scheme's, the dark
/// one's — or two by two where there is little room.
class _SwatchGrid extends StatelessWidget {
  final List<Widget> children;

  const _SwatchGrid({required this.children});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 12.0;
      final columns = box.maxWidth < 330 ? 2 : 3;
      final width = (box.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: 14,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

/// The measured contrast of the pairs that carry text — text on background
/// and on surface, in each scheme the identity ships, and the white or black
/// that goes on the primary — each with its ratio and AAA / AA / ✗.
///
/// The ratio is shown rounded to two decimals, the level is judged on the
/// exact value, and the two never contradict each other: a 4.4996 that
/// would round up to «4.50» is shown «4.49», so no badge says «4.50:1 ✗».
class ContrastBadges extends StatelessWidget {
  final ProjectIdentity identity;

  const ContrastBadges({super.key, required this.identity});

  @override
  Widget build(BuildContext context) {
    final onPrimary = onColor(identity.primary.color);
    final white = onPrimary.toARGB32() == 0xFFFFFFFF;
    final light = identity.schemes != ColorSchemes.dark;
    final dark = identity.schemes != ColorSchemes.light;
    return Column(
      children: [
        if (light) ...[
          _row(
            'light-background',
            context.l10n.idLightOnBg,
            identity.text.light,
            identity.background.light,
          ),
          _row(
            'light-surface',
            context.l10n.idLightOnSurface,
            identity.text.light,
            identity.surface.light,
          ),
        ],
        if (dark) ...[
          _row(
            'dark-background',
            context.l10n.idDarkOnBg,
            identity.text.dark,
            identity.background.dark,
          ),
          _row(
            'dark-surface',
            context.l10n.idDarkOnSurface,
            identity.text.dark,
            identity.surface.dark,
          ),
        ],
        _badgeRow(
          'primary',
          white ? context.l10n.idOnPrimaryWhite : context.l10n.idOnPrimaryBlack,
          contrastRatio(onPrimary, identity.primary.color),
        ),
      ],
    );
  }

  Widget _row(String id, String label, BrandColor fg, BrandColor bg) =>
      _badgeRow(id, label, contrastRatio(fg.color, bg.color));

  Widget _badgeRow(String id, String label, double ratio) {
    final level = wcagLevel(ratio);
    final tone = level == WcagLevel.fail
        ? AppColors.systemOrange
        : AppColors.systemGreen;
    final mark = switch (level) {
      WcagLevel.aaa => 'AAA',
      WcagLevel.aa => 'AA',
      WcagLevel.fail => '✗',
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 12))),
          Container(
            key: Key('contrast-$id'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: tone.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '${formatRatio(ratio)}:1 $mark',
              style: TextStyle(
                color: tone,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// [ratio] with two decimals, as the badge shows it (see the class).
  @visibleForTesting
  static String formatRatio(double ratio) {
    final level = wcagLevel(ratio);
    final rounded = (ratio * 100).round() / 100;
    final contradicts =
        (level == WcagLevel.fail && rounded >= wcagAaRatio) ||
        (level == WcagLevel.aa && rounded >= wcagAaaRatio);
    return (contradicts ? (ratio * 100).floor() / 100 : rounded)
        .toStringAsFixed(2);
  }
}
