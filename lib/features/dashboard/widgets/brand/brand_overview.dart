import 'dart:math' as math;

import '../../../../core/brand_hub/brand_assets.dart';
import '../../../../core/theme/contrast.dart';
import '../../../../core/widgets/glass/glass_kit.dart' show GlassMark;
import '../../../ai_assistant/services/project_identity_service.dart';
import '../../../ai_assistant/widgets/project/identity_logo_section.dart'
    show identityLogoMinSide;

/// The parts of a project's brand, in the order the page shows them.
enum BrandSection { overview, name, logo, colors, fonts, graphics, use }

/// Where the identity stands in the project's files.
enum BrandApplied { never, stale, done, nothing }

/// How each part of the brand is doing, and what to do next. The overview's
/// tiles, the signs on the bar and the big button all read from here.
class BrandOverview {
  const BrandOverview({
    required this.identity,
    required this.assets,
    required this.applied,
  });

  /// Null while the project has none.
  final ProjectIdentity? identity;
  final BrandAssets assets;
  final BrandApplied applied;

  /// [generators]: the ids of the Kit's generators for this project;
  /// [stale]: those it wrote with an identity that has changed since.
  static BrandApplied appliedOf(
    ProjectIdentity? identity, {
    required Set<String> generators,
    required List<String> stale,
  }) {
    if (generators.isEmpty) return BrandApplied.nothing;
    if (identity == null || !identity.applied.keys.any(generators.contains)) {
      return BrandApplied.never;
    }
    return stale.isEmpty ? BrandApplied.done : BrandApplied.stale;
  }

  /// The worst contrast between the text and what it stands on, over the
  /// schemes the identity ships.
  static double worstContrast(ProjectIdentity i) {
    double of(BrandColor text, BrandColor a, BrandColor b) => math.min(
      contrastRatio(text.color, a.color),
      contrastRatio(text.color, b.color),
    );
    final light = of(i.text.light, i.background.light, i.surface.light);
    final dark = of(i.text.dark, i.background.dark, i.surface.dark);
    return switch (i.schemes) {
      ColorSchemes.light => light,
      ColorSchemes.dark => dark,
      ColorSchemes.both => math.min(light, dark),
    };
  }

  WcagLevel? get contrast =>
      identity == null ? null : wcagLevel(worstContrast(identity!));

  /// The logo cannot make good icons: it is only an SVG, or a small PNG.
  bool get logoWeak {
    final logo = identity?.logo;
    if (logo == null) return false;
    final w = logo.width, h = logo.height;
    return logo.png == null ||
        (w != null && h != null && math.max(w, h) < identityLogoMinSide);
  }

  int get fontsChosen {
    final f = identity?.fonts;
    return [f?.display, f?.body, f?.mono].nonNulls.length;
  }

  /// Null for a part with nothing to say.
  GlassMark? markOf(BrandSection section) {
    final i = identity;
    if (i == null) {
      return section == BrandSection.overview ? null : GlassMark.todo;
    }
    return switch (section) {
      BrandSection.overview => null,
      BrandSection.name =>
        i.tagline.trim().isEmpty ? GlassMark.going : GlassMark.done,
      BrandSection.logo =>
        i.logo == null
            ? GlassMark.todo
            : logoWeak
            ? GlassMark.warn
            : GlassMark.done,
      BrandSection.colors =>
        contrast == WcagLevel.fail ? GlassMark.warn : GlassMark.done,
      BrandSection.fonts => switch (fontsChosen) {
        0 => GlassMark.todo,
        3 => GlassMark.done,
        _ => GlassMark.going,
      },
      BrandSection.graphics =>
        assets.graphics.isEmpty ? GlassMark.todo : GlassMark.done,
      BrandSection.use => switch (applied) {
        BrandApplied.never => GlassMark.todo,
        BrandApplied.stale => GlassMark.warn,
        BrandApplied.done => GlassMark.done,
        BrandApplied.nothing => null,
      },
    };
  }

  /// The part worth opening now: what is wrong first, then what is missing;
  /// null when there is nothing left. Graphics never ask for themselves:
  /// many projects have none.
  BrandSection? get next {
    if (identity == null) return BrandSection.name;
    const order = [
      BrandSection.logo,
      BrandSection.colors,
      BrandSection.fonts,
      BrandSection.name,
      BrandSection.use,
    ];
    for (final wanted in const [
      GlassMark.warn,
      GlassMark.todo,
      GlassMark.going,
    ]) {
      for (final s in order) {
        if (markOf(s) == wanted) return s;
      }
    }
    return null;
  }
}
