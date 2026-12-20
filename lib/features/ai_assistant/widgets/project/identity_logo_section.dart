import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';

import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/colors.dart';
import '../../../../core/widgets/project_logo.dart';
import '../../../dashboard/widgets/hud/hud_theme.dart';
import '../../services/project_identity_service.dart';
import 'identity_section.dart';

/// Under this, a PNG is too small to make good app icons from.
const int identityLogoMinSide = 512;

/// The «Logo» block of the Identità panel: what the project's mark looks like
/// now, what is wrong with it for making icons, and the buttons. Draws what
/// it is given; the panel imports, removes and shows [message].
///
/// The drop target around it is the panel's too — it only needs to know
/// whether a file is being dragged over ([dragging]) to say so.
class IdentityLogoSection extends StatelessWidget {
  final String projectPath;
  final ProjectIdentity? identity;

  /// Size of the stored SVG in bytes, for the «SVG · 12 KB» chip; null when
  /// there is none.
  final int? svgBytes;

  /// A file is being dragged over the section.
  final bool dragging;

  /// An import or a removal is under way.
  final bool busy;

  /// What went wrong with the last import («Formato non riconosciuto»).
  final String? message;

  final VoidCallback onPick;

  /// «Rimuovi»: both formats (the panel asks first).
  final VoidCallback onRemove;

  /// The × on the PNG chip, and on the SVG chip: that file alone.
  final VoidCallback onRemovePng;
  final VoidCallback onRemoveSvg;

  /// «Converti in PNG» for an SVG-only logo; null when `rsvg-convert` is not
  /// on the PATH (the warning alone says a PNG is needed).
  final VoidCallback? onConvertSvg;

  const IdentityLogoSection({
    super.key,
    required this.projectPath,
    required this.identity,
    required this.svgBytes,
    required this.dragging,
    required this.busy,
    required this.message,
    required this.onPick,
    required this.onRemove,
    required this.onRemovePng,
    required this.onRemoveSvg,
    this.onConvertSvg,
  });

  @override
  Widget build(BuildContext context) {
    final logo = identity?.logo;
    final hasPng = logo?.png != null;
    final hasSvg = logo?.svg != null;
    final width = logo?.width;
    final height = logo?.height;
    final tooSmall =
        hasPng &&
        width != null &&
        height != null &&
        math.max(width, height) < identityLogoMinSide;

    return IdentitySection(
      title: context.l10n.idLogo,
      icon: AppIcons.fileImage,
      hint: context.l10n.idLogoHint,
      child: AnimatedContainer(
        key: const Key('identity-logo-drop'),
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: dragging ? HudTheme.accent.withValues(alpha: 0.12) : null,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: dragging ? HudTheme.accent : AppColors.glassBorderDark,
            width: dragging ? 2 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ProjectLogo(projectPath: projectPath, identity: identity, size: 72),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (hasPng)
                        _chip(
                          width != null && height != null
                              ? 'PNG · $width×$height'
                              : 'PNG',
                          removeKey: const Key('identity-remove-png'),
                          removeTip: context.l10n.idRemovePng,
                          onRemove: busy ? null : onRemovePng,
                        ),
                      if (hasSvg)
                        _chip(
                          'SVG · ${_size(svgBytes)}',
                          removeKey: const Key('identity-remove-svg'),
                          removeTip: context.l10n.idRemoveSvg,
                          onRemove: busy ? null : onRemoveSvg,
                        ),
                      if (!hasPng && !hasSvg)
                        Text(
                          context.l10n.idNoLogo,
                          style: TextStyle(
                            color: AppColors.textTertiary,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                  if (tooSmall)
                    _warning(context.l10n.idTooSmall('$identityLogoMinSide')),
                  if (hasSvg && !hasPng) _warning(context.l10n.idSvgNeedsPng),
                  if (message != null)
                    _warning(message!, key: const Key('identity-logo-message')),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('identity-pick-logo'),
                        onPressed: busy ? null : onPick,
                        icon: Icon(AppIcons.fileImage, size: 15),
                        label: Text(context.l10n.idChooseFile),
                      ),
                      if (hasSvg && !hasPng && onConvertSvg != null)
                        OutlinedButton.icon(
                          key: const Key('identity-convert-svg'),
                          onPressed: busy ? null : onConvertSvg,
                          icon: Icon(AppIcons.refresh, size: 15),
                          label: Text(context.l10n.idConvertPng),
                        ),
                      if (hasPng || hasSvg)
                        TextButton.icon(
                          key: const Key('identity-remove-logo'),
                          onPressed: busy ? null : onRemove,
                          icon: Icon(AppIcons.delete, size: 15),
                          label: Text(context.l10n.idRemove),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A format of the logo, with the × that takes that file away.
  static Widget _chip(
    String text, {
    required Key removeKey,
    required String removeTip,
    required VoidCallback? onRemove,
  }) => Container(
    padding: const EdgeInsets.fromLTRB(8, 3, 3, 3),
    decoration: BoxDecoration(
      color: AppColors.glassBgDark,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 2),
        Tooltip(
          message: removeTip,
          child: InkResponse(
            key: removeKey,
            onTap: onRemove,
            radius: 10,
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Icon(
                AppIcons.close,
                size: 12,
                color: onRemove == null
                    ? AppColors.textTertiary
                    : AppColors.textSecondaryDark,
              ),
            ),
          ),
        ),
      ],
    ),
  );

  static Widget _warning(String text, {Key? key}) => Padding(
    key: key,
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(
            AppIcons.warning,
            size: 14,
            color: AppColors.systemOrange,
          ),
        ),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(color: AppColors.systemOrange, fontSize: 12),
          ),
        ),
      ],
    ),
  );

  /// `812 B`, `12 KB`.
  static String _size(int? bytes) {
    if (bytes == null) return '—';
    if (bytes < 1024) return '$bytes B';
    return '${(bytes / 1024).round()} KB';
  }
}

/// The question before «Rimuovi» takes the logo away — both formats when
/// [both], else the one there is: the files in `.brainiac/identity/` go,
/// and with them their place in `identity.json`. True when the user chose
/// «Rimuovi»; «Annulla», a tap outside and Esc keep the logo.
///
/// Dressed like the other dialogs of the Kit (the review, «Scartare le
/// modifiche?»): the HUD's background and frame, a Lucide icon, the error
/// colour on the button that destroys.
Future<bool> confirmRemoveLogo(
  BuildContext context, {
  required bool both,
}) async {
  final remove = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => Dialog(
      backgroundColor: HudTheme.background,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: HudTheme.accent.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(AppIcons.delete, size: 18, color: HudTheme.amber),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      context.l10n.idRemoveLogoTitle,
                      style: TextStyle(
                        color: AppColors.textPrimaryDark,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                both ? context.l10n.idRemoveBoth : context.l10n.idRemoveOne,
                style: const TextStyle(
                  color: AppColors.textSecondaryDark,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('logo-remove-cancel'),
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: Text(context.l10n.commonCancel),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('logo-remove-confirm'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.systemRed,
                    ),
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    child: Text(context.l10n.idRemove),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return remove ?? false;
}
