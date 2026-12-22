import 'package:material_ui/material_ui.dart';

import '../../../../../core/theme/app_icons.dart';
import '../../../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings_text.dart';

/// The pieces Heretic's card is drawn with: a section with its icon, a
/// row of stages, the rows of the installation and the tile of a trial.
/// They only draw; words and numbers arrive decided by the card.

/// A tinted square with an icon, the sign of a section; [step] puts its
/// number in a corner.
class HereticIconBadge extends StatelessWidget {
  const HereticIconBadge({
    super.key,
    required this.icon,
    this.tint = HudTheme.accent,
    this.size = 36,
    this.step,
  });

  final IconData icon;
  final Color tint;
  final double size;
  final int? step;

  @override
  Widget build(BuildContext context) {
    final badge = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.3),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tint.withValues(alpha: 0.28), tint.withValues(alpha: 0.08)],
        ),
        border: Border.all(color: tint.withValues(alpha: 0.5)),
        boxShadow: [
          BoxShadow(color: tint.withValues(alpha: 0.18), blurRadius: 12),
        ],
      ),
      child: Icon(icon, size: size * 0.5, color: tint),
    );
    final n = step;
    if (n == null) return badge;
    return SizedBox(
      width: size + 6,
      height: size + 6,
      child: Stack(
        children: [
          Positioned(left: 0, bottom: 0, child: badge),
          Positioned(
            right: 0,
            top: 0,
            child: Container(
              width: 17,
              height: 17,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: tint,
                border: Border.all(color: HudTheme.background, width: 2),
              ),
              child: Text(
                '$n',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  height: 1,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One section of the card: icon, title, one line on what it is for, and
/// its content, on a glass panel a shade lighter than the card.
class HereticSection extends StatelessWidget {
  const HereticSection({
    super.key,
    required this.icon,
    required this.title,
    required this.child,
    this.description,
    this.step,
    this.tint = HudTheme.accent,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String? description;
  final int? step;
  final Color tint;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              HereticIconBadge(icon: icon, tint: tint, step: step),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 4),
                    Text(title, style: SettingsText.cardTitle),
                    if (description != null) ...[
                      const SizedBox(height: 3),
                      Text(description!, style: SettingsText.helper),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

/// Where a stage or a piece stands.
enum HereticMark { done, current, pending }

/// A stage of the track: its icon and its short name.
typedef HereticStep = ({IconData icon, String label});

/// The stages of a search in a row, joined by a line: the ones done in
/// green, the current one lit, the ones to come dim. [current] equal to
/// the number of stages means all done.
class HereticStageTrack extends StatelessWidget {
  const HereticStageTrack({
    super.key,
    required this.steps,
    required this.current,
  });

  final List<HereticStep> steps;
  final int current;

  HereticMark _markOf(int i) => i < current
      ? HereticMark.done
      : i == current
      ? HereticMark.current
      : HereticMark.pending;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var i = 0; i < steps.length; i++) {
      if (i > 0) {
        final lit = i <= current;
        children.add(
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 15),
              child: Container(
                height: 2,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(1),
                  gradient: LinearGradient(
                    colors: lit
                        ? [
                            HudTheme.ok.withValues(alpha: 0.7),
                            (i == current ? HudTheme.accent : HudTheme.ok)
                                .withValues(alpha: 0.7),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.12),
                            Colors.white.withValues(alpha: 0.12),
                          ],
                  ),
                ),
              ),
            ),
          ),
        );
      }
      children.add(_StageDot(step: steps[i], mark: _markOf(i)));
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}

class _StageDot extends StatelessWidget {
  const _StageDot({required this.step, required this.mark});

  final HereticStep step;
  final HereticMark mark;

  @override
  Widget build(BuildContext context) {
    final color = switch (mark) {
      HereticMark.done => HudTheme.ok,
      HereticMark.current => HudTheme.accent,
      HereticMark.pending => Colors.white38,
    };
    return SizedBox(
      width: 58,
      child: Column(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: mark == HereticMark.pending
                  ? Colors.white.withValues(alpha: 0.03)
                  : color.withValues(alpha: 0.16),
              border: Border.all(
                color: mark == HereticMark.pending
                    ? Colors.white.withValues(alpha: 0.14)
                    : color.withValues(alpha: 0.7),
                width: mark == HereticMark.current ? 1.6 : 1,
              ),
              boxShadow: mark == HereticMark.current
                  ? [
                      BoxShadow(
                        color: HudTheme.accent.withValues(alpha: 0.45),
                        blurRadius: 14,
                      ),
                    ]
                  : null,
            ),
            child: Icon(
              mark == HereticMark.done ? AppIcons.check : step.icon,
              size: 15,
              color: color,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            step.label,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: mark == HereticMark.pending ? Colors.white60 : color,
              fontWeight: mark == HereticMark.current
                  ? FontWeight.w600
                  : FontWeight.w400,
            ),
          ),
        ],
      ),
    );
  }
}

/// One piece of the installation: icon, name, a word under it, and a mark
/// on the right (done, under way, still to do).
class HereticPieceRow extends StatelessWidget {
  const HereticPieceRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.mark,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  /// Null before the installation starts: no mark.
  final HereticMark? mark;

  @override
  Widget build(BuildContext context) {
    final m = mark;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          HereticIconBadge(
            icon: icon,
            size: 28,
            tint: m == HereticMark.done ? HudTheme.ok : HudTheme.violetSoft,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: SettingsText.detail.copyWith(color: Colors.white),
                ),
                if (subtitle != null)
                  Text(subtitle!, style: SettingsText.helper),
              ],
            ),
          ),
          if (m == HereticMark.done)
            const Icon(AppIcons.checkCircle, size: 16, color: HudTheme.ok)
          else if (m == HereticMark.current)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: HudTheme.accent,
              ),
            )
          else if (m == HereticMark.pending)
            const Icon(AppIcons.circle, size: 14, color: Colors.white24),
        ],
      ),
    );
  }
}

/// A score of a trial as a bar: how much of it there is ([fraction], 0-1),
/// and where the unmodified model stood ([baseline]), when known.
class HereticScoreBar extends StatelessWidget {
  const HereticScoreBar({
    super.key,
    required this.icon,
    required this.name,
    required this.value,
    required this.fraction,
    required this.color,
    this.baseline,
    this.baselineLabel,
  });

  final IconData icon;
  final String name;
  final String value;
  final double fraction;
  final Color color;
  final double? baseline;
  final String? baselineLabel;

  @override
  Widget build(BuildContext context) {
    final f = fraction.clamp(0.0, 1.0);
    final b = baseline?.clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 6),
          SizedBox(
            width: 96,
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: SettingsText.helper,
            ),
          ),
          Expanded(
            child: SizedBox(
              height: 10,
              child: LayoutBuilder(
                builder: (context, box) {
                  final w = box.maxWidth;
                  return Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.centerLeft,
                    children: [
                      Container(
                        height: 6,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      Container(
                        height: 6,
                        width: (w * f).clamp(4.0, w),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(3),
                          gradient: LinearGradient(
                            colors: [color.withValues(alpha: 0.55), color],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: color.withValues(alpha: 0.35),
                              blurRadius: 6,
                            ),
                          ],
                        ),
                      ),
                      if (b != null)
                        Positioned(
                          left: (w * b - 1).clamp(0.0, w - 2),
                          top: 0,
                          bottom: 0,
                          child: Container(width: 2, color: Colors.white54),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 168,
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: value,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (baselineLabel != null)
                    TextSpan(
                      text: '  $baselineLabel',
                      style: const TextStyle(color: Colors.white60),
                    ),
                ],
              ),
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}

/// A small coloured label with an icon («Meno rifiuti»).
class HereticBadge extends StatelessWidget {
  const HereticBadge({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// A line of fine print with its icon in front.
class HereticNote extends StatelessWidget {
  const HereticNote({
    super.key,
    required this.icon,
    required this.text,
    this.color = Colors.white54,
  });

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 14, color: color),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: SettingsText.helper)),
      ],
    );
  }
}
