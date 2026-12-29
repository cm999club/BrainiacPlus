import 'dart:convert' show ByteConversionSink, ChunkedConversionSink;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show Digest, sha256;

/// What a video file says of itself in its own index (`moov`), read without
/// any program: the same on every system.
class VideoFacts {
  const VideoFacts({
    required this.quickTime,
    this.duration = Duration.zero,
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.videoCodec,
    this.audioCodec,
    this.indexFirst = true,
    this.complete = true,
  });

  /// A MOV rather than an MP4.
  final bool quickTime;

  /// Zero when the file does not say it.
  final Duration duration;

  /// As it is seen: a phone's video turned on its side is already turned.
  final int width;
  final int height;

  /// The average; zero when the file does not say it.
  final double fps;

  /// The four letters of the codec (`avc1`, `hvc1`…), null without a track.
  final String? videoCodec;
  final String? audioCodec;

  /// Whether the index comes before the pictures, as Instagram wants.
  final bool indexFirst;

  /// False when the file ends before what its index promises: a download or
  /// an export that stopped halfway.
  final bool complete;

  bool get hasPicture => videoCodec != null;

  /// The codec by the name people know.
  String get videoCodecName => _codecNames[videoCodec] ?? videoCodec ?? '';
  String get audioCodecName => _codecNames[audioCodec] ?? audioCodec ?? '';

  static const _codecNames = {
    'avc1': 'H.264',
    'avc3': 'H.264',
    'dva1': 'H.264',
    'dvav': 'H.264',
    'hvc1': 'HEVC',
    'hev1': 'HEVC',
    'dvh1': 'HEVC',
    'dvhe': 'HEVC',
    'av01': 'AV1',
    'vp09': 'VP9',
    'vp08': 'VP8',
    'mp4v': 'MPEG-4',
    'apco': 'ProRes',
    'apcs': 'ProRes',
    'apcn': 'ProRes',
    'apch': 'ProRes',
    'ap4h': 'ProRes',
    'ap4x': 'ProRes',
    'mjpa': 'Motion JPEG',
    'mjpb': 'Motion JPEG',
    'jpeg': 'Motion JPEG',
    'mp4a': 'AAC',
    '.mp3': 'MP3',
    'ac-3': 'AC-3',
    'ec-3': 'E-AC-3',
    'Opus': 'Opus',
    'fLaC': 'FLAC',
    'alac': 'ALAC',
    'sowt': 'PCM',
    'twos': 'PCM',
    'lpcm': 'PCM',
    'ipcm': 'PCM',
    'in24': 'PCM',
  };
}

/// A video the person chose: where it is, how heavy, its fingerprint and its
/// [facts], null when it is not an MP4 or a MOV.
class VideoFile {
  const VideoFile({
    required this.path,
    required this.bytes,
    required this.sha256,
    this.facts,
  });

  final String path;
  final int bytes;

  /// Of the whole file, when it was chosen. What goes to Instagram must have
  /// the same one.
  final String sha256;
  final VideoFacts? facts;

  String get name => path.split(RegExp(r'[/\\]')).last;

  /// Bits per second, pictures and sound together; zero when unknown.
  double get bitRate {
    final s = (facts?.duration ?? Duration.zero).inMilliseconds / 1000;
    return s <= 0 ? 0 : bytes * 8 / s;
  }
}

/// Reads [path] in an isolate of its own (the fingerprint of a big video
/// takes seconds). Throws a [FileSystemException] when it cannot be read or
/// is not a plain file.
Future<VideoFile> readVideoFile(String path) =>
    Isolate.run(() => readVideoFileSync(path));

/// [readVideoFile] without the isolate.
VideoFile readVideoFileSync(String path) {
  final stat = FileStat.statSync(path);
  if (stat.type != FileSystemEntityType.file) {
    throw FileSystemException('Non è un file', path);
  }
  final file = File(path).openSync();
  try {
    final length = file.lengthSync();
    final facts = readVideoFacts(file, length);
    file.setPositionSync(0);
    final fingerprint = Fingerprint();
    final chunk = Uint8List(1 << 20);
    while (true) {
      final n = file.readIntoSync(chunk);
      if (n <= 0) break;
      fingerprint.add(Uint8List.sublistView(chunk, 0, n));
    }
    return VideoFile(
      path: path,
      bytes: length,
      sha256: fingerprint.close(),
      facts: facts,
    );
  } finally {
    file.closeSync();
  }
}

/// The SHA-256 of bytes that come a piece at a time.
class Fingerprint {
  late final String _value;
  late final ByteConversionSink _bytes = sha256.startChunkedConversion(
    ChunkedConversionSink<Digest>.withCallback((all) => _value = '${all.last}'),
  );

  void add(List<int> piece) => _bytes.add(piece);

  String close() {
    _bytes.close();
    return _value;
  }
}

/// The largest index read. A quarter of an hour of video has one of a few
/// megabytes; a file that claims more is broken or hostile.
const _maxIndex = 64 << 20;

/// The most pieces read at the top of a file.
const _maxPieces = 4096;

/// The first piece of an MP4 or of a MOV: anything else is another file.
const _firstPieces = {'ftyp', 'moov', 'mdat', 'wide', 'free', 'skip', 'pnot'};
const _photoBrands = {'heic', 'heix', 'mif1', 'avif'};

/// The facts of the MP4 or MOV open in [file], or null when it is neither.
VideoFacts? readVideoFacts(RandomAccessFile file, int length) {
  // Too short to say what it is.
  if (length < 16) return null;
  var at = 0;
  var quickTime = false;
  var picturesAt = -1;
  var indexAt = -1;
  var complete = true;
  Uint8List? index;
  for (var i = 0; i < _maxPieces && at + 8 <= length; i++) {
    file.setPositionSync(at);
    final head = file.readSync(16);
    if (head.length < 8) break; // it got shorter while it was read
    final data = ByteData.sublistView(head);
    var size = data.getUint32(0);
    final type = String.fromCharCodes(head, 4, 8);
    var header = 8;
    if (size == 1) {
      if (head.length < 16) break;
      size = data.getUint64(8);
      header = 16;
    } else if (size == 0) {
      size = length - at;
    }
    if (i == 0) {
      if (!_firstPieces.contains(type)) return null;
      // Only old MOVs start without saying what they are.
      quickTime = type != 'ftyp';
    }
    if (size < header) break;
    final end = at + size;
    // A huge size overflows and comes out negative.
    final whole = end <= length && end > at;
    if (!whole) complete = false;
    switch (type) {
      case 'ftyp':
        file.setPositionSync(at + header);
        final brand = String.fromCharCodes(file.readSync(4));
        // A photo in the same wrapping (HEIC, AVIF).
        if (_photoBrands.contains(brand)) return null;
        quickTime = brand == 'qt  ';
      case 'mdat':
        if (picturesAt < 0) picturesAt = at;
      case 'moov':
        indexAt = at;
        if (whole) {
          if (size > _maxIndex) return null;
          file.setPositionSync(at + header);
          index = file.readSync(size - header);
        }
    }
    if (!whole) break;
    at = end;
  }
  if (index == null) {
    // The index is written last: without one, the file stopped before it.
    return VideoFacts(quickTime: quickTime, complete: false);
  }
  return _Index(index).facts(
    quickTime: quickTime,
    indexFirst: picturesAt < 0 || indexAt < picturesAt,
    complete: complete,
  );
}

typedef _Box = ({String type, int from, int to});

/// The `moov`, already in memory. Every read is checked against the bounds of
/// its own box: a file is not trusted.
class _Index {
  _Index(this.bytes) : data = ByteData.sublistView(bytes);

  final Uint8List bytes;
  final ByteData data;

  Iterable<_Box> _boxes(int from, int to) sync* {
    var at = from;
    while (at + 8 <= to) {
      var size = data.getUint32(at);
      var header = 8;
      if (size == 1) {
        if (at + 16 > to) return;
        size = data.getUint64(at + 8);
        header = 16;
      } else if (size == 0) {
        size = to - at;
      }
      if (size < header || size > to - at) return;
      yield (
        type: String.fromCharCodes(bytes, at + 4, at + 8),
        from: at + header,
        to: at + size,
      );
      at += size;
    }
  }

  _Box? _find(_Box? parent, String type) {
    if (parent == null) return null;
    for (final b in _boxes(parent.from, parent.to)) {
      if (b.type == type) return b;
    }
    return null;
  }

  /// The duration in an `mvhd` or `mdhd`, in seconds.
  double _seconds(_Box? b) {
    if (b == null || b.from + 4 > b.to) return 0;
    final long = bytes[b.from] == 1;
    final scaleAt = b.from + (long ? 20 : 12);
    final end = scaleAt + (long ? 12 : 8);
    if (end > b.to) return 0;
    final scale = data.getUint32(scaleAt);
    if (scale == 0) return 0;
    final units = long
        ? data.getUint64(scaleAt + 4)
        : data.getUint32(scaleAt + 4);
    // All ones means «not known».
    if (units <= 0 || (!long && units == 0xFFFFFFFF)) return 0;
    return units / scale;
  }

  VideoFacts facts({
    required bool quickTime,
    required bool indexFirst,
    required bool complete,
  }) {
    final all = (type: 'moov', from: 0, to: bytes.length);
    var seconds = _seconds(_find(all, 'mvhd'));
    var width = 0, height = 0;
    var fps = 0.0;
    String? video, audio;
    for (final track in _boxes(all.from, all.to)) {
      if (track.type != 'trak') continue;
      final media = _find(track, 'mdia');
      final handler = _find(media, 'hdlr');
      if (handler == null || handler.from + 12 > handler.to) continue;
      final kind = String.fromCharCodes(
        bytes,
        handler.from + 8,
        handler.from + 12,
      );
      final table = _find(_find(media, 'minf'), 'stbl');
      final entry = _firstEntry(_find(table, 'stsd'));
      if (entry == null) continue;
      if (kind == 'soun') audio ??= entry.type;
      if (kind != 'vide' || video != null) continue;
      video = entry.type;
      final length = _seconds(_find(media, 'mdhd'));
      if (seconds == 0) seconds = length;
      final frames = _frames(_find(table, 'stts'));
      if (length > 0) fps = frames / length;
      (width, height) = _size(_find(track, 'tkhd'), entry);
    }
    return VideoFacts(
      quickTime: quickTime,
      // Capped: a broken file can claim centuries.
      duration: Duration(milliseconds: (seconds * 1000).clamp(0, 1e12).round()),
      width: width,
      height: height,
      fps: fps,
      videoCodec: video,
      audioCodec: audio,
      indexFirst: indexFirst,
      complete: complete,
    );
  }

  /// The first sample description: its type is the codec.
  _Box? _firstEntry(_Box? b) {
    if (b == null || b.from + 8 > b.to) return null;
    final entry = _boxes(b.from + 8, b.to).firstOrNull;
    if (entry == null) return null;
    // Only letters go on the screen.
    final printable = entry.type.codeUnits.every((c) => c > 31 && c < 127);
    return printable ? entry : null;
  }

  int _frames(_Box? b) {
    if (b == null || b.from + 8 > b.to) return 0;
    final count = data.getUint32(b.from + 4);
    var total = 0;
    for (var i = 0, at = b.from + 8; i < count && at + 8 <= b.to; i++) {
      total += data.getUint32(at);
      at += 8;
    }
    return total;
  }

  /// Width and height as they are seen: the track's own, turned when its
  /// matrix turns it by a quarter.
  (int, int) _size(_Box? track, _Box entry) {
    var w = 0, h = 0;
    var turned = false;
    if (track != null && track.from + 4 <= track.to) {
      final matrix = track.from + (bytes[track.from] == 1 ? 52 : 40);
      if (matrix + 44 <= track.to) {
        w = data.getUint32(matrix + 36) >> 16;
        h = data.getUint32(matrix + 40) >> 16;
        turned =
            data.getInt32(matrix) == 0 &&
            data.getInt32(matrix + 16) == 0 &&
            data.getInt32(matrix + 4) != 0;
      }
    }
    // Some files leave the track's size at zero: the picture has its own.
    if ((w == 0 || h == 0) && entry.from + 28 <= entry.to) {
      w = data.getUint16(entry.from + 24);
      h = data.getUint16(entry.from + 26);
    }
    return turned ? (h, w) : (w, h);
  }
}
