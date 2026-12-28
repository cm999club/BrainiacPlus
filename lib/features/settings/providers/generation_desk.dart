import 'dart:math' as math;

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/image_engine/comfy_graphs.dart' show trialSpecs;
import '../../../core/image_engine/generation_plan.dart';
import '../../../core/model_catalog/fit.dart';
import '../../../core/model_catalog/image_catalog.dart';
import '../../ai_assistant/services/cancellation_signal.dart';
import '../../ai_assistant/services/generation_tool.dart';
import '../models/extended_settings.dart';
import 'extended_settings_provider.dart';
import 'image_engine_providers.dart';
import 'image_models_providers.dart';
import 'image_trial_controller.dart';
import 'machine_providers.dart';

/// The `generate` tool's way to ComfyUI: a recipe that is ready and fits
/// this card, sized for it, then [ImageTrialController.generate], which
/// pauses the text model for the whole flow.
///
/// [attended]: the chat asks, and already holds the gate a background task
/// has to wait for.
Future<GenerationReply> generateOnThisMachine(
  Ref ref,
  GenerationAsk ask, {
  required bool attended,
  CancellationSignal? signal,
}) async {
  final settings = ref.read(extendedSettingsProvider);
  if (settings.imageBackend != ExtendedAppSettings.imageBackendComfyui) {
    return const GenerationReply(
      error:
          'Local generation is off: the user turns ComfyUI on in '
          'Impostazioni → Motore.',
    );
  }
  final endpoint = settings.imageEndpoint;
  final client = ref.read(comfyClientProvider)(endpoint);
  if (await client.queue() == null) {
    return const GenerationReply(
      error:
          'ComfyUI is not running: the user starts it in '
          'Impostazioni → Motore. Do not start it yourself.',
    );
  }

  // Read again: what was read while ComfyUI was off says nothing now.
  ref.invalidate(comfyLoadersProvider(endpoint));
  ref.invalidate(modelFolderIndexProvider);
  final profile = await ref.read(machineProfileProvider.future);
  // A card the app cannot read on this system: ComfyUI knows it.
  final ownCard = profile.usableGpu == null
      ? comfyCardBytes(await client.systemStats())
      : null;
  final index = await _orNull(ref.read(modelFolderIndexProvider.future));
  final loaders = await _orNull(
    ref.read(comfyLoadersProvider(endpoint).future),
  );
  final nodes = await _orNull(ref.read(comfyNodeFactsProvider.future));
  await ref.read(recipeVramProvider.notifier).loaded;
  final measured = ref.read(recipeVramProvider);
  final ready = <ReadyRecipe>[];
  for (final id in trialSpecs.keys) {
    final entry = catalogEntryById(id);
    if (entry == null) continue;
    final plan = trialPlanOf(
      entry,
      index: index,
      loaderNames: loaders?.names,
      nodes: nodes,
    );
    if (plan.refusal != null) continue;
    ready.add((
      entry: entry,
      // At rest: the text model leaves the card for it. A short trial
      // measures less than a longer video takes.
      verdict: ownCard != null
          ? fitBySize(entry, ownCard)
          : fitOf(
              entry,
              profile,
              null,
              installed: true,
              measuredVramBytes: switch (measured[id]) {
                final m? => math.max(m, entry.peakVramBytes),
                null => null,
              },
            ),
    ));
  }

  final pick = pickRecipe(
    ready,
    kind: ask.kind,
    quality: ask.quality,
    named: ask.recipe,
    fromPicture: ask.startImage != null,
  );
  if (pick == null && ask.startImage != null) {
    final able = [
      for (final MapEntry(key: id, value: spec) in trialSpecs.entries)
        if (spec.kind.takesSource &&
            (spec.frames != null) == (ask.kind == GenerationKind.video))
          '${catalogEntryById(id)?.title ?? id} ($id)',
    ].join(', ');
    return GenerationReply(
      error:
          'No ${ask.kind.name} recipe that starts from a picture '
          '${ask.recipe == null ? '' : 'and is called "${ask.recipe}" '}is '
          'ready for this computer. The ones that do: $able. The user '
          'downloads it in Impostazioni → Motore → Modelli. Without "source" '
          'the picture is made from the text alone, and is not theirs: ask '
          'before doing that.',
    );
  }
  if (pick == null) {
    final usable = [
      for (final r in ready)
        if (r.verdict.suitable) r.entry.id,
    ];
    return GenerationReply(
      error:
          'No ${ask.kind.name} recipe '
          '${ask.recipe == null ? '' : '"${ask.recipe}" '}is ready for this '
          'computer. Ready: ${usable.isEmpty ? 'none' : usable.join(', ')}. '
          'The user downloads the ones that fit in Impostazioni → Motore → '
          'Modelli.',
    );
  }

  final entry = pick.entry;
  final spec = sizedSpec(
    trialSpecs[entry.id]!,
    shape: ask.shape,
    seconds: ask.seconds,
    quality: ask.quality,
    vramBytes: profile.usableGpu?.vramBytes ?? ownCard,
  );
  final start = ask.startImage;
  final keepsShape =
      start != null && ask.kind == GenerationKind.image && !ask.shapeAsked;
  final startName = start == null
      ? null
      : 'brainiac_${sha256.convert(start).toString().substring(0, 12)}.png';
  final random = math.Random();
  final outcome = await ref
      .read(imageGenerationProvider.notifier)
      .generate(
        entry,
        [
          for (final prompt in ask.prompts)
            GenerationRequest(
              prompt: prompt,
              seed: random.nextInt(1 << 32),
              spec: spec,
              startImage: start,
              startImageName: startName,
              sizeOfSource: keepsShape,
            ),
        ],
        waitForChat: !attended,
        signal: signal,
      );
  final frames = spec.frames;
  return GenerationReply(
    files: [
      for (final r in outcome.made)
        (bytes: r.bytes, extension: p.posix.extension(r.savedAs)),
    ],
    note: [
      '${entry.title} (${entry.id})',
      if (keepsShape)
        'same shape as the source'
      else
        '${spec.width}×${spec.height}',
      if (frames != null)
        '${(frames / spec.fps!).toStringAsFixed(1)} s, ${spec.fps} fps',
      if (pick.verdict.tone != FitTone.ok) 'slow on this card',
      if (entry.licence.chip != null)
        'licence ${entry.licence.name} (${entry.licence.use.name}): tell the '
            'user',
    ].join(' · '),
    error: outcome.end.phase == TrialPhase.done
        ? null
        : outcome.end.error ?? 'Stopped by the user.',
  );
}

/// The `generate` tool for a run; null while ComfyUI is not the image
/// engine, and the run is not offered it.
final generateMediaProvider = Provider.family<GenerateMedia?, bool>((
  ref,
  attended,
) {
  final on = ref.watch(
    extendedSettingsProvider.select(
      (s) => s.imageBackend == ExtendedAppSettings.imageBackendComfyui,
    ),
  );
  if (!on) return null;
  return (ask, {signal}) =>
      generateOnThisMachine(ref, ask, attended: attended, signal: signal);
});

Future<T?> _orNull<T>(Future<T> future) async {
  try {
    return await future;
  } catch (_) {
    return null;
  }
}
