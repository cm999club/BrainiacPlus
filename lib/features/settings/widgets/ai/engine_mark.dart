import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/services/local_ai_presets.dart';
import '../../../../core/services/service_logo.dart';
import '../../../../core/widgets/model_logo.dart';
import '../../../../core/widgets/service_mark.dart';
import '../../providers/engines_live_provider.dart';

/// The official logo of the service [engine] runs on ([engineLogo]), for
/// the places that name the engine alone: the user's choice of 2026-11-20
/// (afternoon), which replaces the model's logo chosen that morning.
/// Ollama's llama, DwarfStar's symbol for DS4, Claude, ChatGPT and Google
/// as one mark for Personalizzato ([ServiceMark]). Qwen keeps Qwen's logo,
/// with the badge of its GGUF's maker from 24 px: huihui-ai on abliterated,
/// DavidAU on Turbo. [gap] as in [ModelMark].
///
/// Where a model is named, alone or as «motore · modello», the logo is the
/// model's: use [ModelMark].
class EngineMark extends ConsumerWidget {
  final LocalAiBackend engine;
  final double size;
  final double gap;

  /// How far apart in height Personalizzato's three logos sit
  /// ([ServiceMark.stagger]); nothing for an engine with one logo.
  final double stagger;

  const EngineMark({
    super.key,
    required this.engine,
    this.size = 16,
    this.gap = 0,
    this.stagger = 0,
  });

  /// The stagger of an engine card: its title and its watermark.
  static const double cardStagger = 0.45;

  /// The width of [engine]'s mark at [size], without the gap: one logo is
  /// [size] wide, Personalizzato's three [ServiceMark.widthOf].
  static double widthOf(LocalAiBackend engine, {required double size}) =>
      switch (engineLogo(engine)) {
        ServiceLogos(:final logos) => ServiceMark.widthOf(logos.length, size),
        ModelBrandLogo() => size,
      };

  /// The height of [engine]'s mark at [size], staggered by [stagger].
  static double heightOf(
    LocalAiBackend engine, {
    required double size,
    double stagger = 0,
  }) => switch (engineLogo(engine)) {
    ServiceLogos(:final logos) => ServiceMark.heightOf(
      logos.length,
      size,
      stagger: stagger,
    ),
    ModelBrandLogo() => size,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The GGUF matters only for its maker's badge on Qwen, drawn from
    // 24 px: no other engine, and no smaller mark, reads Qwen's state, so
    // none starts a probe.
    final gguf =
        engine == LocalAiBackend.llamacpp && size >= kModelLogoBadgeMinSize
        ? ref.watch(qwenSpecsModelProvider)
        : null;
    return switch (engineLogo(engine, qwenGguf: gguf)) {
      ServiceLogos(:final logos) => ServiceMark(
        logos: logos,
        size: size,
        gap: gap,
        stagger: stagger,
      ),
      ModelBrandLogo(:final brand) => ModelMark.brand(
        brand: brand,
        size: size,
        gap: gap,
      ),
    };
  }
}
