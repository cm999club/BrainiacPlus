import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/services/logo_raster.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../fixtures/logo/logo_fixtures.dart';

const int _slate = 0xFF336699;
const int _red = 0xFFFF0000;

Future<RasterLogo> logoOf(
  int width,
  int height, {
  ui.Color fill = const ui.Color(_slate),
  ui.Rect? rect,
}) async {
  final png = await drawnPng(width, height, fill: fill, rect: rect);
  return (await LogoRaster.decode(png))!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LogoRaster.decode', () {
    test('reads a PNG: size kept, PNG out', () async {
      final logo = await LogoRaster.decode(await drawnPng(300, 100));
      expect(logo, isNotNull);
      expect(logo!.width, 300);
      expect(logo.height, 100);
      expect(logo.png.take(8), pngSignature);
      final back = await decodedPng(logo.png);
      expect((back.width, back.height), (300, 100));
      expect(pixelAt(back, 150, 50), _slate);
    });

    test('keeps the transparency of the source', () async {
      final png = await drawnPng(
        20,
        20,
        fill: const ui.Color(0xFF00FF00),
        rect: const ui.Rect.fromLTWH(0, 0, 10, 20),
      );
      final back = await decodedPng((await LogoRaster.decode(png))!.png);
      expect(pixelAt(back, 2, 10), 0xFF00FF00);
      expect(pixelAt(back, 17, 10) >>> 24, 0);
    });

    test('a side over the cap is scaled down, aspect kept', () async {
      final logo = await LogoRaster.decode(await drawnPng(3000, 1000));
      expect(logo!.width, 2048);
      expect(logo.height, 683);
      final back = await decodedPng(logo.png);
      expect((back.width, back.height), (2048, 683));
    });

    test('maxSide is the cap, either side counts', () async {
      final wide = await LogoRaster.decode(
        await drawnPng(300, 100),
        maxSide: 150,
      );
      expect((wide!.width, wide.height), (150, 50));
      final tall = await LogoRaster.decode(
        await drawnPng(100, 300),
        maxSide: 150,
      );
      expect((tall!.width, tall.height), (50, 150));
    });

    test('a side exactly at the cap is left alone', () async {
      final logo = await LogoRaster.decode(
        await drawnPng(150, 40),
        maxSide: 150,
      );
      expect((logo!.width, logo.height), (150, 40));
    });

    test(
      'a very thin image keeps at least one pixel on its short side',
      () async {
        final logo = await LogoRaster.decode(
          await drawnPng(1000, 1),
          maxSide: 100,
        );
        expect((logo!.width, logo.height), (100, 1));
      },
    );

    test('reads a JPG', () async {
      final bytes = File('test/fixtures/logo/blue_16x8.jpg').readAsBytesSync();
      final logo = await LogoRaster.decode(bytes);
      expect(logo, isNotNull);
      expect((logo!.width, logo.height), (16, 8));
      expect(logo.png.take(8), pngSignature);
      final px = pixelAt(await decodedPng(logo.png), 8, 4);
      expect(px >>> 24, 0xFF);
      // JPEG is lossy: blue to within a couple of levels.
      expect((px >> 16) & 0xFF, lessThan(8));
      expect((px >> 8) & 0xFF, lessThan(8));
      expect(px & 0xFF, greaterThan(246));
    });

    test('reads a WebP', () async {
      final bytes = File('test/fixtures/logo/blue_16x8.webp').readAsBytesSync();
      final logo = await LogoRaster.decode(bytes);
      expect(logo, isNotNull);
      expect((logo!.width, logo.height), (16, 8));
      expect(pixelAt(await decodedPng(logo.png), 8, 4), 0xFF0000FF);
    });

    test('null for what is not an image', () async {
      expect(await LogoRaster.decode(Uint8List(0)), isNull);
      expect(
        await LogoRaster.decode(Uint8List.fromList([1, 2, 3, 4, 5, 6])),
        isNull,
      );
      expect(
        await LogoRaster.decode(
          Uint8List.fromList(
            '<svg xmlns="http://www.w3.org/2000/svg"/>'.codeUnits,
          ),
        ),
        isNull,
      );
    });

    test('null for a truncated PNG', () async {
      final png = await drawnPng(300, 100);
      expect(await LogoRaster.decode(png.sublist(0, 20)), isNull);
    });

    test(
      'null past the pixel cap, read from the header, not decoded',
      () async {
        final png = await drawnPng(300, 100);
        expect(await LogoRaster.decode(png, maxPixels: 29999), isNull);
        expect(await LogoRaster.decode(png, maxPixels: 30000), isNotNull);
      },
    );

    test(
      'a header that declares 30000x30000 is refused, and quickly',
      () async {
        final crafted = craftedPngHeader(30000, 30000);

        // The engine reads the declared size from the header alone, without
        // touching the (missing) pixels: the cap has what it needs to refuse.
        final buffer = await ui.ImmutableBuffer.fromUint8List(crafted);
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        expect((descriptor.width, descriptor.height), (30000, 30000));
        descriptor.dispose();
        buffer.dispose();

        // 900 million pixels would be 3.6 GB: no decode is attempted.
        final watch = Stopwatch()..start();
        expect(await LogoRaster.decode(crafted), isNull);
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      },
    );

    test('null for a cap that cannot hold a pixel', () async {
      final png = await drawnPng(10, 10);
      expect(await LogoRaster.decode(png, maxSide: 0), isNull);
    });
  });

  group('LogoRaster.resized', () {
    test('is a square PNG of the side asked', () async {
      final logo = await logoOf(300, 100);
      final out = await LogoRaster.resized(logo, 192);
      expect(out.take(8), pngSignature);
      final back = await decodedPng(out);
      expect((back.width, back.height), (192, 192));
    });

    test('letterboxes a wide logo on transparent', () async {
      final logo = await logoOf(300, 100);
      final back = await decodedPng(await LogoRaster.resized(logo, 192));
      // The corner is the margin; the centre is the logo; 300:100 into 192
      // leaves 64 px bands above and below.
      expect(pixelAt(back, 0, 0) >>> 24, 0);
      expect(pixelAt(back, 191, 191) >>> 24, 0);
      expect(pixelAt(back, 96, 20) >>> 24, 0);
      expect(pixelAt(back, 96, 96), _slate);
      expect(pixelAt(back, 5, 96), _slate);
      expect(pixelAt(back, 186, 96), _slate);
    });

    test('letterboxes a tall logo on the sides', () async {
      final logo = await logoOf(100, 300);
      final back = await decodedPng(await LogoRaster.resized(logo, 192));
      expect(pixelAt(back, 10, 96) >>> 24, 0);
      expect(pixelAt(back, 181, 96) >>> 24, 0);
      expect(pixelAt(back, 96, 96), _slate);
      expect(pixelAt(back, 96, 5), _slate);
    });

    test('a square logo fills the whole square', () async {
      final logo = await logoOf(100, 100);
      final back = await decodedPng(await LogoRaster.resized(logo, 64));
      expect(pixelAt(back, 0, 0), _slate);
      expect(pixelAt(back, 63, 63), _slate);
    });

    test('scales up as well as down', () async {
      final logo = await logoOf(16, 16);
      final back = await decodedPng(await LogoRaster.resized(logo, 512));
      expect((back.width, back.height), (512, 512));
      expect(pixelAt(back, 256, 256), _slate);
    });

    test('a side below one pixel is an argument error', () async {
      final logo = await logoOf(10, 10);
      expect(() => LogoRaster.resized(logo, 0), throwsArgumentError);
      expect(() => LogoRaster.resized(logo, -4), throwsArgumentError);
    });
  });

  group('LogoRaster.padded', () {
    test('fills the square with the background', () async {
      final logo = await logoOf(300, 100);
      final out = await LogoRaster.padded(logo, 192, const ui.Color(_red));
      expect(out.take(8), pngSignature);
      final back = await decodedPng(out);
      expect((back.width, back.height), (192, 192));
      expect(pixelAt(back, 0, 0), _red);
      expect(pixelAt(back, 191, 191), _red);
      expect(pixelAt(back, 96, 96), _slate);
    });

    test('puts the logo at 80 percent of the side', () async {
      final logo = await logoOf(100, 100);
      final back = await decodedPng(
        await LogoRaster.padded(logo, 200, const ui.Color(_red)),
      );
      // 160 px of logo from 20 to 180.
      expect(pixelAt(back, 10, 100), _red);
      expect(pixelAt(back, 189, 100), _red);
      expect(pixelAt(back, 100, 10), _red);
      expect(pixelAt(back, 30, 100), _slate);
      expect(pixelAt(back, 169, 100), _slate);
      expect(pixelAt(back, 100, 30), _slate);
    });

    test('a wide logo is fitted inside the 80 percent box', () async {
      final logo = await logoOf(300, 100);
      final back = await decodedPng(
        await LogoRaster.padded(logo, 200, const ui.Color(_red)),
      );
      // 160 × 53 px, centred: bands of red above and below.
      expect(pixelAt(back, 100, 60), _red);
      expect(pixelAt(back, 100, 140), _red);
      expect(pixelAt(back, 100, 100), _slate);
      expect(pixelAt(back, 25, 100), _slate);
      expect(pixelAt(back, 10, 100), _red);
    });

    test('transparent parts of the logo show the background', () async {
      final logo = await logoOf(
        100,
        100,
        fill: const ui.Color(0xFF00FF00),
        rect: const ui.Rect.fromLTWH(0, 0, 50, 100),
      );
      final back = await decodedPng(
        await LogoRaster.padded(logo, 100, const ui.Color(_red)),
      );
      expect(pixelAt(back, 30, 50), 0xFF00FF00);
      expect(pixelAt(back, 70, 50), _red);
    });

    test('a side below one pixel is an argument error', () async {
      final logo = await logoOf(10, 10);
      expect(
        () => LogoRaster.padded(logo, 0, const ui.Color(_red)),
        throwsArgumentError,
      );
    });
  });

  group('LogoRaster: a large logo shrunk to icon size', () {
    // 3-pixel stripes on 2048²: the mean is mid grey, so any pixel far from
    // grey is aliasing (a sample of one stripe instead of their average).
    late RasterLogo striped;
    setUpAll(() async {
      striped = (await LogoRaster.decode(await stripedPng(2048)))!;
    });

    test('48 px stays smooth', () async {
      final back = await decodedPng(await LogoRaster.resized(striped, 48));
      expect(redSpread(back), lessThanOrEqualTo(40));
    });

    test('16 px stays smooth', () async {
      final back = await decodedPng(await LogoRaster.resized(striped, 16));
      expect(redSpread(back), lessThanOrEqualTo(16));
    });

    test('the padded icon is as smooth', () async {
      final back = await decodedPng(
        await LogoRaster.padded(striped, 48, const ui.Color(_red)),
      );
      // Inside the 80 % box only: the margin is the red background.
      final inner = (
        width: 24,
        height: 24,
        rgba: Uint8List.fromList([
          for (var y = 12; y < 36; y++)
            for (var x = 12; x < 36; x++)
              ...back.rgba.sublist((y * 48 + x) * 4, (y * 48 + x) * 4 + 4),
        ]),
      );
      expect(redSpread(inner), lessThanOrEqualTo(40));
    });
  });

  group('LogoRaster.dominant', () {
    test('a solid blue logo answers blue and nothing else', () async {
      final logo = await logoOf(64, 64, fill: const ui.Color(0xFF0000FF));
      final colors = await LogoRaster.dominant(logo);
      expect([for (final c in colors) c.hex], ['#0000FF']);
    });

    test('works on a wide logo, whatever its size', () async {
      final logo = await logoOf(1200, 400, fill: const ui.Color(0xFF0000FF));
      expect(
        [for (final c in await LogoRaster.dominant(logo)) c.hex],
        ['#0000FF'],
      );
      final tiny = await logoOf(5, 3, fill: const ui.Color(0xFF0000FF));
      expect(
        [for (final c in await LogoRaster.dominant(tiny)) c.hex],
        ['#0000FF'],
      );
    });

    test('transparent pixels do not count', () async {
      final logo = await logoOf(
        100,
        100,
        fill: const ui.Color(0xFFFF0000),
        rect: const ui.Rect.fromLTWH(0, 0, 30, 100),
      );
      expect(
        [for (final c in await LogoRaster.dominant(logo)) c.hex],
        ['#FF0000'],
      );
    });

    test('two flat colours give those two, no blend in between', () async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 70, 100),
        ui.Paint()..color = const ui.Color(0xFFFF0000),
      );
      canvas.drawRect(
        const ui.Rect.fromLTWH(70, 0, 30, 100),
        ui.Paint()..color = const ui.Color(0xFF0000FF),
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 100);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      final logo = (await LogoRaster.decode(
        data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      ))!;

      expect(
        [for (final c in await LogoRaster.dominant(logo)) c.hex],
        ['#FF0000', '#0000FF'],
      );
    });
  });
}
