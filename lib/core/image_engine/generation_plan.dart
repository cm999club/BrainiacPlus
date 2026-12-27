/// Which recipe makes an image or a video on this machine, and at which size
/// (spec 2026-12-21-generation-priority): the request fitted to the card,
/// never the card to the request.
///
/// Pure Dart: the machine is handed in.
library;

import 'dart:math' as math;

import '../model_catalog/figures.dart' show gib;
import '../model_catalog/fit.dart';
import '../model_catalog/model_catalog_entry.dart';
import '../services/comfyui_client.dart' show ComfySystemStats;
import 'comfy_graphs.dart';

enum GenerationKind { image, video }

enum FrameShape { square, landscape, portrait }

/// How the machine's best recipe is chosen.
enum GenerationQuality { best, fast }

/// A recipe ready on this machine (its files on the disk, its nodes in
/// ComfyUI), and how it fits with the text model off the card.
typedef ReadyRecipe = ({ModelCatalogEntry entry, FitVerdict verdict});

/// The memory of the card ComfyUI itself works on, for a machine whose card
/// the app cannot read (Windows with AMD or Intel, a Mac): the first device
/// that is not the processor. A Mac shares its memory with everything else,
/// so only two thirds of it count. Null when ComfyUI has no card.
int? comfyCardBytes(ComfySystemStats? stats) {
  final card = stats?.devices.where((d) => d.type != 'cpu').firstOrNull;
  if (card == null || card.vramTotal <= 0) return null;
  return card.type == 'mps' ? card.vramTotal * 2 ~/ 3 : card.vramTotal;
}

/// How [entry] fits a card known by its [vramBytes] alone.
FitVerdict fitBySize(ModelCatalogEntry entry, int vramBytes) {
  final need = entry.peakVramBytes;
  final fit = need <= gpuFitShare * vramBytes
      ? Fit.fitsGpu
      : need <= 1.5 * vramBytes
      ? Fit.slow
      : Fit.tooBig;
  return FitVerdict(fit: fit, label: fit.name, needBytes: need);
}

/// The recipe [id] can start from a picture of the person.
bool startsFromPicture(String id) => trialSpecs[id]?.kind.takesSource ?? false;

bool _makes(ModelCatalogEntry e, GenerationKind kind) =>
    (e.purpose == ModelPurpose.textToVideo) == (kind == GenerationKind.video);

/// The recipe for [kind] among the [ready] ones: with [named], that one;
/// else, of those that fit the card whole, the heaviest ([ModelTier], then
/// memory) or the lightest when [quality] is fast. One that spills on the
/// processor only when nothing fits, and then the lightest. With
/// [fromPicture], only those that start from one. Null when none suits this
/// machine.
ReadyRecipe? pickRecipe(
  List<ReadyRecipe> ready, {
  required GenerationKind kind,
  GenerationQuality quality = GenerationQuality.best,
  String? named,
  bool fromPicture = false,
}) {
  final able = [
    for (final r in ready)
      if (_makes(r.entry, kind) &&
          r.verdict.suitable &&
          (!fromPicture || startsFromPicture(r.entry.id)))
        r,
  ];
  if (named != null) {
    return able.where((r) => r.entry.id == named).firstOrNull;
  }
  int byWeight(ReadyRecipe a, ReadyRecipe b) {
    final tier = a.entry.tier.index.compareTo(b.entry.tier.index);
    return tier != 0
        ? tier
        : a.verdict.needBytes.compareTo(b.verdict.needBytes);
  }

  final whole = [
    for (final r in able)
      if (r.verdict.tone == FitTone.ok) r,
  ]..sort(byWeight);
  if (whole.isNotEmpty) {
    return quality == GenerationQuality.fast ? whole.first : whole.last;
  }
  able.sort((a, b) => a.verdict.needBytes.compareTo(b.verdict.needBytes));
  return able.firstOrNull;
}

/// The longest video asked for, in seconds, and the length when none is.
const maxVideoSeconds = 5;
const _defaultVideoSeconds = 3;

/// Wan 2.2 5B draws its movement at 24 frames a second.
const _videoFps = 24;

/// [base] at the [shape] and, for a video, the [seconds] asked, within what
/// a card of [vramBytes] holds (null: unknown, the smallest).
///
/// An image keeps the pixels its recipe was made for. A video grows with
/// the card: its memory follows pixels times frames.
TrialSpec sizedSpec(
  TrialSpec base, {
  required FrameShape shape,
  required int? vramBytes,
  int? seconds,
  GenerationQuality quality = GenerationQuality.best,
}) {
  if (base.frames == null) {
    final (w, h) = _frame(base.width * base.height, shape, 64);
    return base.copyWith(width: w, height: h);
  }
  // The card's own size reads a little under its name: 24 GB is 23.9.
  final gb = ((vramBytes ?? 0) / gib).ceil();
  final (pixels, maxFrames) = switch (gb) {
    >= 24 when quality == GenerationQuality.best => (960 * 544, 121),
    >= 24 => (640 * 352, 121),
    >= 16 when quality == GenerationQuality.best => (832 * 480, 81),
    >= 16 => (640 * 352, 81),
    _ => (640 * 352, 49),
  };
  final (w, h) = _frame(pixels, shape, 32);
  final asked = (seconds ?? _defaultVideoSeconds).clamp(1, maxVideoSeconds);
  // Wan's frames come in fours, plus the first.
  final frames = math.min(asked * _videoFps + 1, maxFrames);
  return base.copyWith(width: w, height: h, frames: frames, fps: _videoFps);
}

/// About [pixels] in [shape], both sides multiples of [step].
(int, int) _frame(int pixels, FrameShape shape, int step) {
  int snap(double v) => math.max(step, (v / step).round() * step);
  if (shape == FrameShape.square) {
    final side = snap(math.sqrt(pixels));
    return (side, side);
  }
  final long = snap(math.sqrt(pixels * 16 / 9));
  final short = snap(pixels / long);
  return shape == FrameShape.landscape ? (long, short) : (short, long);
}
