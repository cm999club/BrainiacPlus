import '../../../core/image_engine/generation_plan.dart';
import '../models/agent_tool_call.dart';
import 'cancellation_signal.dart';

/// What the `generate` tool asks for, read from the model's call.
class GenerationAsk {
  const GenerationAsk({
    required this.kind,
    required this.prompts,
    this.shape = FrameShape.square,
    this.shapeAsked = false,
    this.seconds,
    this.quality = GenerationQuality.best,
    this.recipe,
    this.startImage,
  });

  final GenerationKind kind;

  /// One piece each, made one after the other in one pause of the text
  /// model.
  final List<String> prompts;
  final FrameShape shape;

  /// The call named the [shape]: else a picture made from another keeps
  /// the shape of that one.
  final bool shapeAsked;
  final int? seconds;
  final GenerationQuality quality;

  /// A recipe by its id, when the person wants that one.
  final String? recipe;

  /// The picture to start from: the one an image is made from, or the first
  /// frame of a video.
  final List<int>? startImage;

  /// The most pieces of one call.
  static const maxPieces = 12;

  /// [call] read, or why not, in words for the model. The start image is
  /// the executor's to load.
  static ({GenerationAsk? ask, String? error}) parse(AgentToolCall call) {
    ({GenerationAsk? ask, String? error}) no(String why) =>
        (ask: null, error: why);
    final kind = switch (call.action?.trim().toLowerCase()) {
      'image' => GenerationKind.image,
      'video' => GenerationKind.video,
      _ => null,
    };
    if (kind == null) return no('"action" must be "image" or "video".');
    final prompts = [
      for (final p in (call.text ?? '').split(
        RegExp(r'^\s*---\s*$', multiLine: true),
      ))
        if (p.trim().isNotEmpty) p.trim(),
    ];
    if (prompts.isEmpty) return no('Missing "text": the prompt.');
    if (prompts.length > maxPieces) {
      return no('At most $maxPieces prompts in one call: split them.');
    }
    final shape = switch (call.shape?.trim().toLowerCase()) {
      'landscape' => FrameShape.landscape,
      'portrait' => FrameShape.portrait,
      'square' => FrameShape.square,
      _ => null,
    };
    final wanted = call.recipe?.trim() ?? '';
    final quality = wanted.toLowerCase() == 'fast'
        ? GenerationQuality.fast
        : GenerationQuality.best;
    return (
      ask: GenerationAsk(
        kind: kind,
        prompts: prompts,
        shape:
            shape ??
            (kind == GenerationKind.video
                ? FrameShape.landscape
                : FrameShape.square),
        shapeAsked: shape != null,
        seconds: call.seconds,
        quality: quality,
        recipe: const {'', 'best', 'fast'}.contains(wanted.toLowerCase())
            ? null
            : wanted,
      ),
      error: null,
    );
  }

  GenerationAsk withStart(List<int> image) => GenerationAsk(
    kind: kind,
    prompts: prompts,
    shape: shape,
    shapeAsked: shapeAsked,
    seconds: seconds,
    quality: quality,
    recipe: recipe,
    startImage: image,
  );
}

/// What a generation made: the pieces that ended well, in the order asked.
class GenerationReply {
  const GenerationReply({this.files = const [], this.note = '', this.error});

  final List<({List<int> bytes, String extension})> files;

  /// How they were made: the recipe, the size, its licence.
  final String note;

  /// Why it stopped before the end; null when every piece is there.
  final String? error;
}

/// The local image engine, as the `generate` tool sees it.
typedef GenerateMedia =
    Future<GenerationReply> Function(
      GenerationAsk ask, {
      CancellationSignal? signal,
    });
