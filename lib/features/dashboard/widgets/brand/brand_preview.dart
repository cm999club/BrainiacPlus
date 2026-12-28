import 'package:material_ui/material_ui.dart';

import '../../../../core/l10n/l10n.dart';
import '../../../../core/theme/app_icons.dart';
import '../../../../core/theme/contrast.dart';
import '../../../../core/widgets/project_logo.dart';
import '../../../ai_assistant/services/project_identity_service.dart';

/// The brand as it looks: the logo, the name in the titles' font, the line
/// under it and the colours, on the brand's own background.
class BrandHero extends StatelessWidget {
  const BrandHero({
    super.key,
    required this.projectPath,
    required this.identity,
    this.logo,
  });

  final String projectPath;
  final ProjectIdentity identity;

  /// Instead of the logo's file: the phone has only its picture.
  final Widget? logo;

  @override
  Widget build(BuildContext context) {
    final i = identity;
    final dark = i.schemes != ColorSchemes.light;
    final ground = (dark ? i.background.dark : i.background.light).color;
    final ink = (dark ? i.text.dark : i.text.light).color;
    return Semantics(
      container: true,
      label: context.l10n.bpHeroLabel(i.name),
      child: Container(
        key: const ValueKey('brand.hero'),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: ground,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(i.primary.color.withValues(alpha: 0.34), ground),
              ground,
              ground,
            ],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
              child: Row(
                children: [
                  logo ??
                      ProjectLogo(
                        projectPath: projectPath,
                        identity: i,
                        size: 76,
                      ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          i.name.trim().isEmpty ? '…' : i.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: ink,
                            fontFamily: i.fonts.display,
                            fontSize: 27,
                            height: 1.15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (i.tagline.trim().isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Text(
                            i.tagline,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: ink.withValues(alpha: 0.85),
                              fontFamily: i.fonts.body,
                              fontSize: 14,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 12,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (color, share) in [
                    (i.primary, 5),
                    if (i.secondary case final c?) (c, 3),
                    if (i.accent case final c?) (c, 2),
                  ])
                    Expanded(
                      flex: share,
                      child: ColoredBox(color: color.color),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A piece of interface in the brand's colours, one for each scheme it
/// ships: where a text that does not read shows at once.
class BrandSamples extends StatelessWidget {
  const BrandSamples({super.key, required this.identity, this.stacked = false});

  final ProjectIdentity identity;

  /// One under the other, for a narrow column.
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final samples = [
      if (identity.schemes != ColorSchemes.dark)
        _Sample(identity: identity, dark: false),
      if (identity.schemes != ColorSchemes.light)
        _Sample(identity: identity, dark: true),
    ];
    if (stacked || samples.length == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: samples,
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [for (final s in samples) Expanded(child: s)],
    );
  }
}

class _Sample extends StatelessWidget {
  const _Sample({required this.identity, required this.dark});

  final ProjectIdentity identity;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final i = identity;
    Color of(SchemePair p) => (dark ? p.dark : p.light).color;
    final ink = of(i.text), ground = of(i.background);
    final ratio = contrastRatio(ink, ground);
    final level = wcagLevel(ratio);
    final grade = switch (level) {
      WcagLevel.aaa => 'AAA',
      WcagLevel.aa => 'AA',
      WcagLevel.fail => '✗',
    };
    return Container(
      key: ValueKey('brand.sample.${dark ? 'dark' : 'light'}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ground,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                dark ? AppIcons.sunset : AppIcons.sunrise,
                size: 15,
                color: ink,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  dark ? context.l10n.bpDark : context.l10n.bpLight,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: ink,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                grade,
                semanticsLabel: context.l10n.kitContrast(
                  ratio.toStringAsFixed(1),
                ),
                style: TextStyle(
                  color: ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: of(i.surface),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.bpSampleTitle,
                  style: TextStyle(
                    color: ink,
                    fontFamily: i.fonts.display,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  context.l10n.bpSampleBody,
                  style: TextStyle(
                    color: ink,
                    fontFamily: i.fonts.body,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _button(context.l10n.bpSampleButton, i.primary.color),
                    if (i.accent case final accent?)
                      _button(context.l10n.bpSampleTag, accent.color),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _button(String label, Color fill) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: onColor(fill),
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

/// The logo on what it will end up on: white, black and the brand's colour.
class BrandLogoGrounds extends StatelessWidget {
  const BrandLogoGrounds({
    super.key,
    required this.projectPath,
    required this.identity,
    this.logo,
  });

  final String projectPath;
  final ProjectIdentity identity;

  /// Instead of the logo's file: the phone has only its picture.
  final Widget? logo;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 10,
    children: [
      for (final (label, color) in [
        (context.l10n.bpOnWhite, Colors.white),
        (context.l10n.bpOnBlack, const Color(0xFF0B0B12)),
        (context.l10n.bpOnPrimary, identity.primary.color),
      ])
        Expanded(
          child: Column(
            children: [
              Container(
                height: 104,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.3),
                  ),
                ),
                child:
                    logo ??
                    ProjectLogo(
                      projectPath: projectPath,
                      identity: identity,
                      size: 64,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.8),
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
    ],
  );
}
