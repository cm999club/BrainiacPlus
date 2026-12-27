import 'dart:convert';
import 'dart:typed_data';

import 'package:brainiac_plus/core/web_images/image_prepare.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

img.Image _picture(int w, int h, {int channels = 3}) =>
    img.Image(width: w, height: h, numChannels: channels)
      ..clear(img.ColorRgba8(200, 80, 20, 255));

/// The checksum of a PNG chunk.
int getCrc32(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final b in bytes) {
    crc ^= b;
    for (var k = 0; k < 8; k++) {
      crc = crc.isOdd ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
    }
  }
  return crc ^ 0xFFFFFFFF;
}

void main() {
  test('a photo is shrunk to a page and loses its hidden data', () {
    final photo = _picture(2400, 1200);
    photo.exif.imageIfd['Make'] = 'SecretCamera';
    final before = img.encodeJpg(photo);
    expect(latin1.decode(before), contains('SecretCamera'));
    final r = prepareImageSync(before);
    expect((r.width, r.height, r.extension), (1920, 960, '.jpg'));
    expect(imageKind(r.bytes), 'jpg');
    expect(latin1.decode(r.bytes), isNot(contains('SecretCamera')));
  });

  test('a photo taken on its side is turned the right way up', () {
    final photo = _picture(600, 300);
    photo.exif.imageIfd.orientation = 6;
    final r = prepareImageSync(img.encodeJpg(photo));
    expect((r.width, r.height), (300, 600));
  });

  test('only a picture with transparent parts stays PNG', () {
    final clear = _picture(300, 300, channels: 4);
    expect(prepareImageSync(img.encodePng(clear)).extension, '.jpg');
    clear.setPixelRgba(5, 5, 0, 0, 0, 0);
    expect(prepareImageSync(img.encodePng(clear)).extension, '.png');
  });

  test('what is not a usable picture says why', () {
    String why(List<int> bytes) {
      try {
        prepareImageSync(Uint8List.fromList(bytes));
        return 'accepted';
      } on NotAnImage catch (e) {
        return e.message;
      }
    }

    expect(why(utf8.encode('<!doctype html><p>401')), contains('not an image'));
    expect(why(utf8.encode('<svg onload="x()">')), contains('svg'));
    expect(why(const []), contains('not an image'));
    expect(why(img.encodePng(_picture(64, 64))), contains('icon'));
    final whole = img.encodePng(_picture(500, 500));
    expect(why(whole.sublist(0, 60)), contains('damaged'));
    // A header that declares 20000×10000: refused before any memory is taken.
    final huge = Uint8List.fromList(whole);
    ByteData.sublistView(huge)
      ..setUint32(16, 20000)
      ..setUint32(20, 10000)
      ..setUint32(29, getCrc32(huge.sublist(12, 29)));
    expect(why(huge), contains('too large'));
  });

  test('the real work runs off the UI isolate', () async {
    final r = await prepareImage(img.encodeJpg(_picture(400, 300)));
    expect((r.width, r.height), (400, 300));
  });
}
