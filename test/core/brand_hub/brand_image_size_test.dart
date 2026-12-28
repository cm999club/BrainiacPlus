import 'dart:convert';
import 'dart:typed_data';

import 'package:brainiac_plus/core/brand_hub/brand_font_catalogue.dart';
import 'package:brainiac_plus/core/brand_hub/brand_font_roles.dart';
import 'package:brainiac_plus/core/brand_hub/brand_image_size.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Uint8List bytes(List<int> b) => Uint8List.fromList(b);

  group('the size an image says it has', () {
    test('PNG', () {
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
        'hgGAWjR9awAAAABJRU5ErkJggg==',
      );
      expect(brandImageSize(png), (width: 1, height: 1));
    });

    test('JPEG, after the segments that come first', () {
      expect(
        brandImageSize(
          bytes([
            0xFF, 0xD8, // start
            0xFF, 0xE0, 0, 4, 0, 0, // an application segment
            0xFF, 0xC0, 0, 11, 8, 0x04, 0x38, 0x07, 0x80, 1, 1, 0x11, 0,
          ]),
        ),
        (width: 1920, height: 1080),
      );
    });

    test('a file cut short, or not an image, has none', () {
      expect(brandImageSize(bytes([0xFF, 0xD8, 0xFF])), isNull);
      expect(brandImageSize(bytes([0x89, 0x50, 0x4E, 0x47])), isNull);
      expect(brandImageSize(bytes('ciao'.codeUnits)), isNull);
      expect(brandImageSize(bytes([])), isNull);
    });

    test('its shape', () {
      expect(BrandImageShape.of(100, 100), BrandImageShape.square);
      expect(BrandImageShape.of(1080, 1920), BrandImageShape.portrait);
      expect(BrandImageShape.of(1920, 1080), BrandImageShape.landscape);
    });
  });

  group('the font suggestions', () {
    test('start with what is typed, and stop once it is a family', () {
      expect(
        BrandFontCatalogue.suggest(FontRole.body, 'int'),
        contains('Inter'),
      );
      expect(BrandFontCatalogue.suggest(FontRole.body, 'inter'), isEmpty);
      expect(BrandFontCatalogue.suggest(FontRole.body, 'zzz'), isEmpty);
    });

    test('for code they are monospaced', () {
      expect(
        BrandFontCatalogue.forRole(FontRole.mono),
        isNot(contains('Playfair Display')),
      );
    });
  });
}
