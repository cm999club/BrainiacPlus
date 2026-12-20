import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The handful of emulator gRPC messages BrainiacPlus needs, encoded by
/// hand in protobuf wire format. Field numbers come from the SDK's
/// `emulator/lib/emulator_controller.proto` (package
/// android.emulation.control, emulator 37.2): a few varints and byte
/// strings don't justify protoc and generated code.

// ---- writer ---------------------------------------------------------------

class _Writer {
  final _b = BytesBuilder();

  void _varint(int v) {
    // int32 negatives are sign-extended to 64 bits, as protobuf does.
    var value = v < 0 ? v.toUnsigned(64) : v;
    while (value >= 0x80) {
      _b.addByte((value & 0x7F) | 0x80);
      value >>= 7;
    }
    _b.addByte(value);
  }

  void _tag(int field, int wireType) => _varint((field << 3) | wireType);

  /// Varint field; zero is the default and is left out, like protoc does.
  void uint(int field, int value) {
    if (value == 0) return;
    _tag(field, 0);
    _varint(value);
  }

  void bytes(int field, List<int> value) {
    _tag(field, 2);
    _varint(value.length);
    _b.add(value);
  }

  void string(int field, String? value) {
    if (value == null || value.isEmpty) return;
    bytes(field, utf8.encode(value));
  }

  Uint8List done() => _b.toBytes();
}

/// `ImageFormat { format=1 (RGBA8888), width=3, height=4, display=5 }`.
/// Width alone keeps the aspect ratio: the emulator scales to fit.
Uint8List encodeImageFormat({int width = 0, int height = 0, int display = 0}) {
  final w = _Writer()
    ..uint(1, 1) // RGBA8888
    ..uint(3, width)
    ..uint(4, height)
    ..uint(5, display);
  return w.done();
}

/// `TouchEvent { repeated Touch touches = 1 }` with one
/// `Touch { x=1, y=2, identifier=3, pressure=4 }`. Pressure 0 lifts it.
Uint8List encodeTouchEvent({
  required int x,
  required int y,
  int identifier = 0,
  required int pressure,
}) {
  final touch = _Writer()
    ..uint(1, x)
    ..uint(2, y)
    ..uint(3, identifier)
    ..uint(4, pressure);
  return (_Writer()..bytes(1, touch.done())).done();
}

/// `KeyboardEvent { eventType=2 (keypress), key=4 | text=5 }`: a W3C key
/// name («Enter», «Backspace», «ArrowLeft») or text to type.
Uint8List encodeKeyboardEvent({String? key, String? text}) {
  final w = _Writer()
    ..uint(2, 2) // keypress: down and up
    ..string(4, key)
    ..string(5, text);
  return w.done();
}

/// `google.protobuf.Empty`.
final Uint8List emptyMessage = Uint8List(0);

// ---- reader ---------------------------------------------------------------

/// One frame of the screen stream.
class EmulatorFrame {
  final int width;
  final int height;
  final Uint8List pixels;
  final int seq;

  const EmulatorFrame(this.width, this.height, this.pixels, this.seq);
}

class _Reader {
  final Uint8List _b;
  int _i = 0;

  _Reader(this._b);

  bool get more => _i < _b.length;

  int varint() {
    var result = 0;
    var shift = 0;
    while (true) {
      final byte = _b[_i++];
      result |= (byte & 0x7F) << shift;
      if (byte < 0x80) return result;
      shift += 7;
    }
  }

  Uint8List lengthDelimited() {
    final len = varint();
    final out = Uint8List.sublistView(_b, _i, _i + len);
    _i += len;
    return out;
  }

  void skip(int wireType) {
    switch (wireType) {
      case 0:
        varint();
      case 1:
        _i += 8;
      case 2:
        lengthDelimited();
      case 5:
        _i += 4;
      default:
        throw FormatException('wire type $wireType');
    }
  }
}

/// `Image { ImageFormat format=1; bytes image=4; uint32 seq=5 }`, size read
/// from the nested format (the top-level width/height are deprecated).
/// Null for the 0×0 frame the emulator sends while its display is off.
EmulatorFrame? decodeImage(Uint8List message) {
  var width = 0, height = 0, seq = 0;
  var pixels = Uint8List(0);
  final r = _Reader(message);
  while (r.more) {
    final tag = r.varint();
    final field = tag >> 3, wire = tag & 7;
    if (field == 1 && wire == 2) {
      final f = _Reader(r.lengthDelimited());
      while (f.more) {
        final t = f.varint();
        final ff = t >> 3, fw = t & 7;
        if (ff == 3 && fw == 0) {
          width = f.varint();
        } else if (ff == 4 && fw == 0) {
          height = f.varint();
        } else {
          f.skip(fw);
        }
      }
    } else if (field == 4 && wire == 2) {
      pixels = r.lengthDelimited();
    } else if (field == 5 && wire == 0) {
      seq = r.varint();
    } else {
      r.skip(wire);
    }
  }
  if (width == 0 || height == 0) return null;
  return EmulatorFrame(width, height, pixels, seq);
}

// ---- discovery ------------------------------------------------------------

/// What a running emulator publishes about itself in
/// `<runtime dir>/avd/running/pid_<pid>.ini` (the file Android Studio reads).
class EmulatorDiscovery {
  final int grpcPort;
  final String? token;
  final String? avdId;
  final int consolePort;

  const EmulatorDiscovery({
    required this.grpcPort,
    required this.consolePort,
    this.token,
    this.avdId,
  });
}

/// Where the discovery files live, in Android Studio's order.
List<String> emulatorDiscoveryDirs({Map<String, String>? env}) {
  final e = env ?? Platform.environment;
  final home = e['HOME'] ?? '';
  final runtime = e['XDG_RUNTIME_DIR'];
  return [
    if (runtime != null && runtime.isNotEmpty) '$runtime/avd/running',
    '$home/.android/avd/running',
  ];
}

/// The discovery entry of the emulator on [consolePort], or null.
EmulatorDiscovery? findEmulatorDiscovery({
  required int consolePort,
  List<String>? dirs,
}) {
  for (final path in dirs ?? emulatorDiscoveryDirs()) {
    final dir = Directory(path);
    if (!dir.existsSync()) continue;
    for (final f in dir.listSync().whereType<File>()) {
      if (!RegExp(r'pid_\d+(_info)?\.ini$').hasMatch(f.path)) continue;
      final kv = <String, String>{};
      try {
        for (final line in f.readAsLinesSync()) {
          final i = line.indexOf('=');
          if (i > 0) kv[line.substring(0, i).trim()] = line.substring(i + 1);
        }
      } catch (_) {
        continue;
      }
      if (int.tryParse(kv['port.serial'] ?? '') != consolePort) continue;
      final grpc = int.tryParse(kv['grpc.port'] ?? '');
      if (grpc == null) continue;
      return EmulatorDiscovery(
        grpcPort: grpc,
        consolePort: consolePort,
        token: kv['grpc.token'],
        avdId: kv['avd.id'],
      );
    }
  }
  return null;
}
