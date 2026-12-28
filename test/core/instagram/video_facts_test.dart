import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/video_facts.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_instagram.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('bp-ig-video'));
  tearDown(() => folder.deleteSync(recursive: true));

  VideoFile read(Uint8List bytes) =>
      readVideoFileSync(writeFakeVideo(folder, 'v.mp4', bytes: bytes).path);
  VideoFacts? facts(Uint8List bytes) => read(bytes).facts;

  test('an MP4 says how long, how big and how it is made', () async {
    final bytes = fakeVideo(seconds: 12.5, fps: 29.97);
    final file = writeFakeVideo(folder, 'il mio reel.mp4', bytes: bytes);
    final video = await readVideoFile(file.path);
    expect(video.name, 'il mio reel.mp4');
    expect(video.bytes, bytes.length);
    expect(video.sha256, '${crypto.sha256.convert(bytes)}');
    final f = video.facts!;
    expect(f.quickTime, isFalse);
    expect(f.duration, const Duration(milliseconds: 12500));
    expect((f.width, f.height), (1080, 1920));
    expect(f.fps, closeTo(29.97, 0.05));
    expect((f.videoCodecName, f.audioCodecName), ('H.264', 'AAC'));
    expect((f.indexFirst, f.complete), (true, true));
    expect(video.bitRate, closeTo(bytes.length * 8 / 12.5, 1));
  });

  test('a MOV, an index at the end, times written long', () {
    final f = facts(
      fakeVideo(brand: 'qt  ', indexFirst: false, long: true, video: 'hvc1'),
    )!;
    expect(f.quickTime, isTrue);
    expect(f.indexFirst, isFalse);
    expect(f.duration, const Duration(seconds: 12));
    expect(f.videoCodecName, 'HEVC');
    expect((f.width, f.height), (1080, 1920));
  });

  test('a phone video on its side is measured as it is seen', () {
    final f = facts(fakeVideo(width: 1080, height: 1920, turned: true))!;
    expect((f.width, f.height), (1080, 1920));
  });

  test('a file that stops halfway is not whole', () {
    final first = fakeVideo();
    expect(facts(first.sublist(0, first.length - 500))!.complete, isFalse);
    final last = fakeVideo(indexFirst: false);
    expect(facts(last.sublist(0, 2000))!.complete, isFalse);
  });

  test('what is not an MP4 or a MOV has no facts', () {
    for (final bytes in [
      Uint8List(0),
      Uint8List.fromList('hello'.codeUnits),
      Uint8List.fromList(List.filled(400, 0x1A)),
      Uint8List.fromList('RIFF1234AVI LIST....................'.codeUnits),
      fakeVideo(brand: 'heic'),
    ]) {
      expect(facts(bytes), isNull);
    }
  });

  test('a folder is refused, and a file that is not there', () {
    expect(() => readVideoFileSync(folder.path), throwsA(isA<IOException>()));
    expect(
      () => readVideoFileSync('${folder.path}/no.mp4'),
      throwsA(isA<IOException>()),
    );
  });

  // The file is somebody else's: whatever is in it, the reader ends.
  test('damaged files never break the reader', () {
    final good = fakeVideo(weight: 200);
    for (var at = 0; at < good.length; at++) {
      for (final wrong in const [0, 1, 0x7F, 0xFF]) {
        final bad = Uint8List.fromList(good)..[at] = wrong;
        final f = facts(bad);
        if (f != null) videoIssues(read(bad), InstagramPostKind.reel);
      }
    }
    for (var end = 0; end < good.length; end += 7) {
      facts(good.sublist(0, end));
    }
  });

  group('what Instagram wants', () {
    List<String> issues(Uint8List bytes, [InstagramPostKind? kind]) => [
      for (final i in videoIssues(read(bytes), kind ?? InstagramPostKind.reel))
        '${i.kind.stops ? '✗' : '!'} ${i.kind.name} ${i.value}'.trim(),
    ];

    test('a good video has nothing to say', () {
      expect(issues(fakeVideo()), isEmpty);
      expect(issues(fakeVideo(), InstagramPostKind.story), isEmpty);
      expect(issues(fakeVideo(video: 'hvc1', audio: null)), isEmpty);
      // 24000/1001, and an export a frame longer than a minute.
      expect(issues(fakeVideo(fps: 23.976)), isEmpty);
      expect(
        issues(fakeVideo(seconds: 60.04), InstagramPostKind.story),
        isEmpty,
      );
    });

    test('what it refuses for sure stops', () {
      expect(issues(fakeVideo(seconds: 2)), ['✗ tooShort 0:02']);
      expect(issues(fakeVideo(seconds: 1000)), ['✗ tooLong 16:40']);
      expect(issues(fakeVideo(seconds: 92), InstagramPostKind.story), [
        '✗ tooLong 1:32',
      ]);
      // Never «0:03, the minimum is 0:03» nor «1:00, the maximum is 1:00».
      expect(issues(fakeVideo(seconds: 2.9)), ['✗ tooShort 0:02']);
      expect(issues(fakeVideo(seconds: 60.3), InstagramPostKind.story), [
        '✗ tooLong 1:01',
      ]);
      expect(issues(fakeVideo(video: null)), ['✗ noPicture']);
      expect(issues(Uint8List(300)), ['✗ notVideo']);
      expect(issues(fakeVideo().sublist(0, 900)), ['✗ incomplete']);
    });

    test('the rest warns, after what stops', () {
      expect(
        issues(
          fakeVideo(
            seconds: 2,
            width: 3840,
            height: 2160,
            fps: 120,
            video: 'vp09',
            audio: 'Opus',
            indexFirst: false,
          ),
        ),
        [
          '✗ tooShort 0:02',
          '! codec VP9',
          '! audioCodec Opus',
          '! tooWide 3840',
          '! frameRate 120',
          '! shape 3840×2160',
          '! indexLast',
        ],
      );
      expect(issues(fakeVideo(seconds: 0, fps: 0)), ['! noLength']);
    });

    test('weight and bits', () {
      VideoFile heavy(int bytes, int seconds) => VideoFile(
        path: 'v.mp4',
        bytes: bytes,
        sha256: '',
        facts: VideoFacts(
          quickTime: false,
          duration: Duration(seconds: seconds),
          width: 1080,
          height: 1920,
          fps: 30,
          videoCodec: 'avc1',
        ),
      );
      List<VideoIssue> of(VideoFile v, InstagramPostKind kind) =>
          videoIssues(v, kind);
      expect(of(heavy(290000000, 600), InstagramPostKind.reel), isEmpty);
      expect(of(heavy(320000000, 600), InstagramPostKind.reel), [
        (kind: VideoIssueKind.tooBig, value: '320 MB'),
      ]);
      expect(of(heavy(120000000, 59), InstagramPostKind.story), [
        (kind: VideoIssueKind.tooBig, value: '120 MB'),
      ]);
      expect(of(heavy(120000000, 30), InstagramPostKind.reel), [
        (kind: VideoIssueKind.bitRate, value: '32'),
      ]);
    });
  });
}
