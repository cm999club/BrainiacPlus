import 'package:brainiac_plus/core/image_engine/comfy_graphs.dart';
import 'package:brainiac_plus/core/image_engine/generation_plan.dart';
import 'package:brainiac_plus/core/model_catalog/figures.dart' show gib;
import 'package:brainiac_plus/core/model_catalog/fit.dart';
import 'package:brainiac_plus/core/model_catalog/image_catalog.dart';
import 'package:brainiac_plus/core/model_catalog/machine_profile.dart';
import 'package:brainiac_plus/core/services/comfyui_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../model_catalog/machine_fixtures.dart';

/// Every recipe on the disk, judged at rest on [profile].
List<ReadyRecipe> _ready(MachineProfile profile) => [
  for (final id in trialSpecs.keys)
    (
      entry: catalogEntryById(id)!,
      verdict: fitOf(catalogEntryById(id)!, profile, null, installed: true),
    ),
];

void main() {
  group('pickRecipe', () {
    test('a 32 GB card gets the heaviest that fits, fast the lightest', () {
      final ready = _ready(r9700);
      final best = pickRecipe(ready, kind: GenerationKind.image)!;
      final fast = pickRecipe(
        ready,
        kind: GenerationKind.image,
        quality: GenerationQuality.fast,
      )!;
      expect(best.verdict.tone, FitTone.ok);
      expect(best.entry.peakVramBytes, greaterThan(fast.entry.peakVramBytes));
    });

    test('a video asks for a video recipe, an image never gets one', () {
      final ready = _ready(r9700);
      final video = pickRecipe(ready, kind: GenerationKind.video)!;
      expect(trialSpecs[video.entry.id]!.frames, isNotNull);
      final image = pickRecipe(ready, kind: GenerationKind.image)!;
      expect(trialSpecs[image.entry.id]!.frames, isNull);
    });

    test('the named recipe, or none: never another in its place', () {
      final ready = _ready(r9700);
      expect(
        pickRecipe(ready, kind: GenerationKind.image, named: 'sd15')!.entry.id,
        'sd15',
      );
      expect(
        pickRecipe(ready, kind: GenerationKind.video, named: 'sd15'),
        isNull,
      );
      expect(pickRecipe(const [], kind: GenerationKind.image), isNull);
    });
  });

  group('a card only ComfyUI knows', () {
    ComfySystemStats on(String type, int gb) => ComfySystemStats(
      devices: [
        ComfyDevice(
          name: type,
          type: type,
          index: 0,
          vramTotal: gb * gib,
          vramFree: gb * gib,
        ),
      ],
    );

    test('its memory, a share of it on a Mac, none on the processor', () {
      expect(comfyCardBytes(on('cuda', 16)), 16 * gib);
      expect(comfyCardBytes(on('privateuseone', 16)), 16 * gib);
      expect(comfyCardBytes(on('mps', 36)), 24 * gib);
      expect(comfyCardBytes(on('cpu', 64)), isNull);
      expect(comfyCardBytes(null), isNull);
    });

    test('a smaller card gets a lighter recipe', () {
      ReadyRecipe best(int gb) => pickRecipe([
        for (final id in trialSpecs.keys)
          (
            entry: catalogEntryById(id)!,
            verdict: fitBySize(catalogEntryById(id)!, gb * gib),
          ),
      ], kind: GenerationKind.image)!;
      expect(best(6).entry.id, 'sd15');
      expect(best(6).verdict.tone, FitTone.ok);
      expect(
        best(32).entry.peakVramBytes,
        greaterThan(best(12).entry.peakVramBytes),
      );
    });
  });

  group('sizedSpec', () {
    final wan = trialSpecs.values.firstWhere((s) => s.frames != null);
    final image = trialSpecs.values.firstWhere((s) => s.width == 1024);

    test('an image keeps its pixels in every shape', () {
      for (final shape in FrameShape.values) {
        final s = sizedSpec(image, shape: shape, vramBytes: 8 * gib);
        expect(s.width % 64, 0);
        expect(s.height % 64, 0);
        expect(s.width * s.height / (1024 * 1024), closeTo(1, 0.1));
        expect(s.frames, isNull);
      }
      final p = sizedSpec(image, shape: FrameShape.portrait, vramBytes: null);
      expect(p.height, greaterThan(p.width));
    });

    test('a video shrinks with the card', () {
      int weight(int? gb) {
        final s = sizedSpec(
          wan,
          shape: FrameShape.landscape,
          vramBytes: gb == null ? null : gb * gib,
          seconds: 5,
        );
        expect(s.width % 32, 0);
        expect(s.height % 32, 0);
        expect((s.frames! - 1) % 4, 0);
        return s.width * s.height * s.frames!;
      }

      expect(weight(32), greaterThan(weight(16)));
      expect(weight(16), greaterThan(weight(12)));
      expect(weight(null), weight(12));
    });

    test('the seconds asked, five at most', () {
      TrialSpec of(int? s) => sizedSpec(
        wan,
        shape: FrameShape.square,
        vramBytes: 32 * gib,
        seconds: s,
      );
      expect(of(2).frames, 2 * of(2).fps! + 1);
      expect(of(60).frames, of(5).frames);
      expect(of(null).frames, of(3).frames);
    });
  });
}
