import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/features/dashboard/widgets/brand/brand_hub_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

// A thumbnail or a preview of a file the hub replaced or removed must not
// keep showing its old picture: its decoded copy leaves the image cache.

void main() {
  testWidgets(
    'forgetting a brand image takes its decoded copy out of the cache',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('img_cache');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/banner.png')..writeAsBytesSync(const [1]);
      final cache = PaintingBinding.instance.imageCache;

      // The decoded copy the cache would hold for this file.
      final image = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder);
        return recorder.endRecording().toImage(1, 1);
      });
      cache.putIfAbsent(
        FileImage(file),
        () => OneFrameImageStreamCompleter(
          Future.value(ImageInfo(image: image!)),
        ),
      );
      expect(cache.containsKey(FileImage(file)), isTrue);

      forgetBrandImage(file.path);
      expect(cache.containsKey(FileImage(file)), isFalse);
    },
  );
}
