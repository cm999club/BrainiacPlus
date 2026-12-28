import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/contrast.dart';
import '../../../../core/widgets/project_logo.dart';
import '../../../ai_assistant/services/project_identity_service.dart';
import '../hud/hud_theme.dart';

/// What the Kit shows of an identity: the logo, its colours and how well its
/// text reads. Not the name: the page says it already (user's choice of
/// 2026-12-28).
class KitBrandPreview extends StatelessWidget {
  const KitBrandPreview({
    super.key,
    required this.projectPath,
    required this.identity,
  });

  final String projectPath;
  final ProjectIdentity identity;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ProjectLogo(projectPath: projectPath, size: 40, identity: identity),
      const SizedBox(width: 12),
      Expanded(child: _Swatches(identity: identity)),
    ],
  );
}

/// The six colours that say what the project looks like, and how well its
/// text reads on its background — the light pairs, or the dark ones for an
/// identity that ships only the dark scheme (as the Identità panel's palette
/// and contrast do).
class _Swatches extends StatelessWidget {
  final ProjectIdentity identity;

  const _Swatches({required this.identity});

  @override
  Widget build(BuildContext context) {
    final i = identity;
    final dark = i.schemes == ColorSchemes.dark;
    final scheme = dark ? 'dark' : 'light';
    BrandColor pick(SchemePair pair) => dark ? pair.dark : pair.light;
    final roles = <(String, BrandColor?)>[
      ('primary', i.primary),
      ('secondary', i.secondary),
      ('accent', i.accent),
      ('background.$scheme', pick(i.background)),
      ('surface.$scheme', pick(i.surface)),
      ('text.$scheme', pick(i.text)),
    ];
    final ratio = contrastRatio(pick(i.text).color, pick(i.background).color);
    final level = wcagLevel(ratio);
    return Wrap(
      key: const ValueKey('kit-swatches'),
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (role, color) in roles) _Swatch(role: role, color: color),
        const SizedBox(width: 2),
        Tooltip(
          message: context.l10n.kitContrast(ratio.toStringAsFixed(1)),
          child: _Grade(
            label: switch (level) {
              WcagLevel.aaa => 'AAA',
              WcagLevel.aa => 'AA',
              WcagLevel.fail => '✗',
            },
            color: level == WcagLevel.fail ? HudTheme.danger : HudTheme.ok,
          ),
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  final String role;

  /// Null for a colour the identity leaves out: an empty box, so the six
  /// slots keep their places.
  final BrandColor? color;

  const _Swatch({required this.role, required this.color});

  @override
  Widget build(BuildContext context) {
    final c = color;
    return Tooltip(
      message: '$role · ${c?.hex ?? 'non impostato'}',
      child: Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          color: c?.color,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
        ),
      ),
    );
  }
}

/// The grade of a contrast, in its colour.
class _Grade extends StatelessWidget {
  final String label;
  final Color color;

  const _Grade({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
