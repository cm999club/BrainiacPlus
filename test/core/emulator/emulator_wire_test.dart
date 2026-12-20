import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/emulator/emulator_wire.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('protobuf by hand (emulator_controller.proto field numbers)', () {
    test('ImageFormat: RGBA8888 at 540 px wide', () {
      // format=1 (field 1, varint) · width=540 (field 3, varint 0x9C 0x04)
      expect(encodeImageFormat(width: 540), [0x08, 0x01, 0x18, 0x9C, 0x04]);
    });

    test('Image: size from its format, pixels, sequence number', () {
      final bytes = BytesBuilder()
        // field 1: ImageFormat {format=1, width=2, height=1}
        ..add([0x0A, 0x06, 0x08, 0x01, 0x18, 0x02, 0x20, 0x01])
        // field 4: 8 bytes of pixels
        ..add([0x22, 0x08, 1, 2, 3, 4, 5, 6, 7, 8])
        // field 5: seq=300 (0xAC 0x02); field 6: timestampUs (varint)
        ..add([0x28, 0xAC, 0x02, 0x30, 0x07]);
      final frame = decodeImage(bytes.toBytes())!;
      expect(frame.width, 2);
      expect(frame.height, 1);
      expect(frame.pixels, [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(frame.seq, 300);
    });

    test('an inactive display (0×0) is no frame', () {
      expect(decodeImage(Uint8List.fromList([0x0A, 0x02, 0x08, 0x01])), isNull);
    });

    test('TouchEvent: one touch, x/y/id/pressure', () {
      expect(encodeTouchEvent(x: 10, y: 300, pressure: 1), [
        0x0A, 0x07, // touches (field 1), 7 bytes
        0x08, 10, // x
        0x10, 0xAC, 0x02, // y=300
        0x20, 0x01, // pressure=1 (identifier 0 omitted)
      ]);
    });

    test('KeyboardEvent: a named key, or typed text', () {
      expect(encodeKeyboardEvent(key: 'Enter'), [
        0x10, 0x02, // eventType = keypress
        0x22, 0x05, ...'Enter'.codeUnits,
      ]);
      expect(encodeKeyboardEvent(text: 'ciao'), [
        0x10,
        0x02,
        0x2A,
        0x04,
        ...'ciao'.codeUnits,
      ]);
    });

    test('unknown fields are skipped, not fatal', () {
      final bytes = Uint8List.fromList([
        0x0A, 0x06, 0x08, 0x01, 0x18, 0x01, 0x20, 0x01, // format 1×1
        0x3D, 1, 2, 3, 4, // field 7, fixed32 (unknown)
        0x22, 0x04, 9, 9, 9, 9, // pixels
      ]);
      expect(decodeImage(bytes)!.pixels, [9, 9, 9, 9]);
    });
  });

  group('discovery file', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('avdrun'));
    tearDown(() => dir.delete(recursive: true));

    test('finds the running emulator by its console port', () {
      File('${dir.path}/pid_42.ini').writeAsStringSync(
        'grpc.port=44685\ngrpc.token=s3cret\nport.serial=5554\n'
        'avd.id=Pixel_8\navd.name=Pixel 8\n',
      );
      File('${dir.path}/pid_43.ini').writeAsStringSync(
        'grpc.port=1\ngrpc.token=other\nport.serial=5556\navd.id=X\n',
      );
      final info = findEmulatorDiscovery(consolePort: 5554, dirs: [dir.path])!;
      expect(info.grpcPort, 44685);
      expect(info.token, 's3cret');
      expect(info.avdId, 'Pixel_8');
    });

    test('nothing running, nothing found', () {
      expect(
        findEmulatorDiscovery(consolePort: 5554, dirs: [dir.path]),
        isNull,
      );
    });
  });
}
