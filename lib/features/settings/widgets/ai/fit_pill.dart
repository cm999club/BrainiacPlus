import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/model_catalog/figures.dart';
import '../../../../core/model_catalog/fit.dart';
import '../../providers/reader_vram_provider.dart';
import 'model_rating_colors.dart' show ratingBadgeColors;

/// How a catalog model fits this machine, in the words of its row («Ci sta
/// adesso accanto a DS4», «Adesso lento: in parte sulla CPU»): fit words
/// only, never «Ideale» or «il migliore».
///
/// Green for a fit, amber for slow or at rest, grey for what does not
/// suit, lightened toward white by [ratingBadgeColors] so the words read at
/// 4,5:1. The tooltip says the memory it weighed: the catalog's estimate,
/// or what this machine measured, with the part left on the CPU.
class FitPill extends StatelessWidget {
  const FitPill(this.verdict, {super.key, this.measured, this.gpuShortName});

  final FitVerdict verdict;

  /// What this machine measured of the model, when it did.
  final ReaderMeasure? measured;

  /// The card it was measured on, by the profile's name («R9700»).
  final String? gpuShortName;

  static const _ok = Color(0xFF10B981);
  static const _slow = Color(0xFFF59E0B);
  static const _off = Color(0xFF6B7280);

  /// The memory it weighed, in words; null for a verdict that is not about
  /// the GPU (on the CPU only, not for this machine).
  String? get tooltip => tooltipIn(italianL10n);

  /// [tooltip] in the language of [t].
  String? tooltipIn(AppLocalizations t) {
    switch (verdict.fit) {
      case Fit.cpuOnly || Fit.needsGpu || Fit.notFor:
        return null;
      default:
        final m = measured;
        if (m == null) {
          return t.fpEstimate(vramGb(verdict.needBytes));
        }
        final where = t.fpMeasuredOn(gpuShortName ?? t.fpMachine);
        return m.gpuBytes < m.totalBytes
            ? t.fpPartial(vramGb(m.gpuBytes), vramGb(m.totalBytes), where)
            : t.fpFull(vramGb(m.totalBytes), where);
    }
  }

  @override
  Widget build(BuildContext context) {
    final off = verdict.tone == FitTone.off;
    final badge = ratingBadgeColors(switch (verdict.tone) {
      FitTone.ok => _ok,
      FitTone.slow => _slow,
      FitTone.off => _off,
    });
    // The grey half way to white read 4,2:1 on its own fill in the light
    // theme (measured, settings_light_theme_contrast_test): a step lighter.
    final ink = off ? Color.lerp(_off, Colors.white, 0.6)! : badge.text;
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: badge.fill,
        border: Border.all(color: badge.border),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        verdict.label,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.3,
          fontWeight: FontWeight.w600,
          color: ink,
        ),
      ),
    );
    final tip = tooltipIn(context.l10n);
    return tip == null ? pill : Tooltip(message: tip, child: pill);
  }
}
