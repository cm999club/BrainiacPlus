import 'dart:convert';
import 'dart:typed_data';

/// The messages of ESPHome's native API that the app sends or reads (the
/// numbers of `api.proto`, as hassmic answers them).
abstract final class EchoMsg {
  static const helloRequest = 1;
  static const helloResponse = 2;
  static const disconnectRequest = 5;
  static const disconnectResponse = 6;
  static const pingRequest = 7;
  static const pingResponse = 8;
  static const deviceInfoRequest = 9;
  static const deviceInfoResponse = 10;
  static const listEntitiesRequest = 11;
  static const listEntitiesSwitch = 17;
  static const listEntitiesDone = 19;
  static const subscribeStates = 20;
  static const switchState = 26;
  static const switchCommand = 33;
  static const getTimeRequest = 36;
  static const getTimeResponse = 37;
  static const listEntitiesButton = 61;
  static const buttonCommand = 62;
  static const listEntitiesMediaPlayer = 63;
  static const mediaPlayerState = 64;
  static const mediaPlayerCommand = 65;
  static const subscribeVoiceAssistant = 89;
  static const voiceRequest = 90;
  static const voiceResponse = 91;
  static const voiceEvent = 92;
  static const voiceAudio = 106;
  static const voiceAnnounce = 119;
  static const voiceAnnounceFinished = 120;
  static const voiceConfigRequest = 121;
  static const voiceConfigResponse = 122;
  static const voiceSetConfig = 123;
  static const setKeyRequest = 124;
  static const setKeyResponse = 125;
}

/// The steps of a spoken request, as the Echo's lights follow them.
abstract final class EchoVoiceStep {
  static const error = 0;
  static const runStart = 1;
  static const runEnd = 2;
  static const sttStart = 3;
  static const sttEnd = 4;
  static const intentStart = 5;
  static const intentEnd = 6;
  static const ttsStart = 7;
  static const ttsEnd = 8;
  static const vadEnd = 12;
}

/// Writes one protobuf message. Zero values are left out, as proto3 does.
class PbWriter {
  final _out = BytesBuilder();

  void _varint(int value) {
    var v = value;
    while (v > 0x7f) {
      _out.addByte((v & 0x7f) | 0x80);
      v >>>= 7;
    }
    _out.addByte(v);
  }

  void number(int field, int value) {
    if (value == 0) return;
    _varint(field << 3);
    _varint(value);
  }

  void flag(int field, bool value) => number(field, value ? 1 : 0);

  void bytes(int field, List<int> value) {
    _varint(field << 3 | 2);
    _varint(value.length);
    _out.add(value);
  }

  void text(int field, String value) {
    if (value.isNotEmpty) bytes(field, utf8.encode(value));
  }

  void fixed32(int field, int value) {
    _varint(field << 3 | 5);
    _out.add(
      (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List(),
    );
  }

  void float(int field, double value) {
    _varint(field << 3 | 5);
    _out.add(
      (ByteData(4)..setFloat32(0, value, Endian.little)).buffer.asUint8List(),
    );
  }

  Uint8List done() => _out.takeBytes();
}

/// One field of a received message.
class PbField {
  const PbField(this.number, this.value, this.data);

  final int number;

  /// The value of a varint or a fixed32 field; 0 for the others.
  final int value;

  /// The bytes of a length-delimited field; null for the others.
  final Uint8List? data;

  bool get flag => value != 0;

  String get text => utf8.decode(data ?? const [], allowMalformed: true);

  double get float => (ByteData(
    4,
  )..setUint32(0, value, Endian.little)).getFloat32(0, Endian.little);
}

/// The fields of [body], in order. A truncated or malformed tail ends the
/// list: the Echo is on the network, and nothing it sends may throw.
List<PbField> readPb(Uint8List body) {
  final fields = <PbField>[];
  var at = 0;
  int? varint() {
    var out = 0;
    for (var shift = 0; shift < 64; shift += 7) {
      if (at >= body.length) return null;
      final b = body[at++];
      out |= (b & 0x7f) << shift;
      if (b < 0x80) return out;
    }
    return null;
  }

  while (at < body.length) {
    final key = varint();
    if (key == null) break;
    final field = key >>> 3;
    if ((key & 7) case 0) {
      final v = varint();
      if (v == null) break;
      fields.add(PbField(field, v, null));
    } else if ((key & 7) case 2) {
      final n = varint();
      if (n == null || n < 0 || n > body.length - at) break;
      fields.add(PbField(field, 0, Uint8List.sublistView(body, at, at + n)));
      at += n;
    } else if ((key & 7) case 5) {
      if (body.length - at < 4) break;
      final v = ByteData.sublistView(body).getUint32(at, Endian.little);
      fields.add(PbField(field, v, null));
      at += 4;
    } else if ((key & 7) case 1) {
      if (body.length - at < 8) break;
      at += 8;
    } else {
      break;
    }
  }
  return fields;
}

extension PbFields on List<PbField> {
  PbField? field(int number) {
    PbField? found;
    for (final f in this) {
      if (f.number == number) found = f;
    }
    return found;
  }

  String textOf(int number) => field(number)?.text ?? '';
  int numberOf(int number) => field(number)?.value ?? 0;
  bool flagOf(int number) => field(number)?.flag ?? false;
  Iterable<PbField> all(int number) => where((f) => f.number == number);
}

/// The Echo closed the conversation about frames: it speaks something else.
class EchoFrameException implements Exception {
  const EchoFrameException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Cuts the byte stream of a socket into encrypted frames:
/// `01 <length, two bytes, big endian> <data>`.
class EchoFrames {
  final _pending = BytesBuilder(copy: false);

  static Uint8List wrap(List<int> data) {
    if (data.length > 0xffff) throw ArgumentError('Frame too long');
    return Uint8List.fromList([
      1,
      data.length >> 8,
      data.length & 0xff,
      ...data,
    ]);
  }

  /// The whole frames that [chunk] completes. Throws [EchoFrameException]
  /// when the first byte is not an encrypted frame's.
  List<Uint8List> add(Uint8List chunk) {
    _pending.add(chunk);
    final all = _pending.takeBytes();
    final out = <Uint8List>[];
    var at = 0;
    while (at < all.length) {
      if (all[at] != 1) {
        throw const EchoFrameException('the device does not speak encrypted');
      }
      if (all.length - at < 3) break;
      final n = all[at + 1] << 8 | all[at + 2];
      if (all.length - at - 3 < n) break;
      out.add(Uint8List.sublistView(all, at + 3, at + 3 + n));
      at += 3 + n;
    }
    if (at < all.length) _pending.add(Uint8List.sublistView(all, at));
    return out;
  }
}
