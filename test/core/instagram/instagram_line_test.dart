// The same way of a post, on a real connection: what a test in memory cannot
// say is how the system behaves when the line drops, stops or is cut.
import 'dart:io';

import 'package:brainiac_plus/core/instagram/instagram_api.dart';
import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/instagram_publication.dart';
import 'package:brainiac_plus/core/instagram/video_facts.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_instagram.dart';

void main() {
  late Directory folder;
  late File file;
  late FakeInstagram meta;
  late FakeInstagramServer server;
  InstagramPublication? one;

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('bp-ig-line');
    // More than any system keeps in its own buffers.
    file = writeFakeVideo(folder, 'reel.mp4', megabytes: 16);
    meta = FakeInstagram(key: kFakeInstagramKey);
    server = await FakeInstagramServer.start(meta);
  });
  tearDown(() async {
    await server.close();
    // It also says that nobody keeps the video open: Windows would refuse.
    folder.deleteSync(recursive: true);
  });

  InstagramPublication publication({
    Duration stall = const Duration(seconds: 20),
    void Function(double sent)? onSent,
  }) {
    final api = InstagramApi(
      key: kFakeInstagramKey,
      open: server.open,
      stall: stall,
    );
    addTearDown(api.close);
    return one = InstagramPublication(
      api: api,
      post: InstagramPost(
        account: const InstagramAccount(
          id: '17841400000000001',
          username: 'casa.di.prova',
        ),
        kind: InstagramPostKind.reel,
        video: readVideoFileSync(file.path),
      ),
      onStep: (stage, sent) {
        if (stage == InstagramStage.sending) onSent?.call(sent);
      },
      wait: (_) => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
  }

  test('a whole video, byte by byte', () async {
    await publication().prepare();
    expect(meta.posts.values.single.bytes.toBytes(), file.readAsBytesSync());
    await one!.publish();
    expect(meta.public, hasLength(1));
  });

  test('the line drops twice: it goes on from there', () async {
    meta.dropAfter.addAll([5 << 20, 9 << 20]);
    await publication().prepare();
    expect(meta.posts.values.single.bytes.toBytes(), file.readAsBytesSync());
    expect(meta.calls.where((c) => c.startsWith('SEND')), hasLength(3));
  });

  test('a line that stops moving is dropped and taken up again', () async {
    server.asleep = 1;
    await publication(stall: const Duration(seconds: 1)).prepare();
    expect(meta.posts.values.single.bytes.toBytes(), file.readAsBytesSync());
  });

  test('stopping cuts the connection: the rest never leaves', () async {
    final post = publication(
      onSent: (sent) {
        if (sent > 0.2) one!.stop();
      },
    );
    await expectLater(post.prepare(), throwsA(isA<InstagramStopped>()));
    for (var i = 0; i < 100 && server.cut == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(server.cut, 1);
    final got = meta.posts.values.single.bytes.length;
    expect(got, lessThan(file.lengthSync()));
    if (Platform.isLinux) {
      final open = Directory('/proc/self/fd')
          .listSync(followLinks: false)
          .whereType<Link>()
          .map((l) {
            try {
              return l.targetSync();
            } on FileSystemException {
              return '';
            }
          });
      expect(open, isNot(contains(file.path)));
    }
  });
}
