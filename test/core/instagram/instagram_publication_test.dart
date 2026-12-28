import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/instagram/instagram_api.dart';
import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/instagram_publication.dart';
import 'package:brainiac_plus/core/instagram/video_facts.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_instagram.dart';

const _account = InstagramAccount(
  id: '17841400000000001',
  username: 'casa.di.prova',
);

void main() {
  late Directory folder;
  late FakeInstagram meta;
  late File file;
  late List<int> waits;
  late List<InstagramStage> stages;
  late List<double> sent;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('bp-ig-post');
    file = writeFakeVideo(folder, 'reel.mp4', bytes: fakeVideo(weight: 300000));
    meta = FakeInstagram(key: kFakeInstagramKey);
    waits = [];
    stages = [];
    sent = [];
  });
  tearDown(() => deleteWhenFree(folder));

  InstagramPublication publication({
    InstagramPostKind kind = InstagramPostKind.reel,
    String caption = 'Guarda',
    void Function(int seconds)? whileWaiting,
  }) {
    final api = InstagramApi(key: kFakeInstagramKey, open: meta.open);
    addTearDown(api.close);
    return InstagramPublication(
      api: api,
      post: InstagramPost(
        account: _account,
        kind: kind,
        video: readVideoFileSync(file.path),
        caption: caption,
      ),
      onStep: (stage, done) {
        if (stages.lastOrNull != stage) stages.add(stage);
        if (stage == InstagramStage.sending) sent.add(done);
      },
      wait: (time) async {
        waits.add(time.inSeconds);
        whileWaiting?.call(time.inSeconds);
      },
    );
  }

  Future<InstagramProblem> problem(Future<Object?> work) async {
    try {
      await work;
    } on InstagramException catch (e) {
      return e.problem;
    }
    fail('no error');
  }

  Uint8List received() => meta.posts.values.last.bytes.toBytes();

  test('from the file to the post, and nobody sees it before', () async {
    final one = publication();
    await one.prepare();
    expect(one.isReady, isTrue);
    expect(meta.public, isEmpty);
    expect(received(), file.readAsBytesSync());
    expect(sent.first, 0);
    expect(sent.last, 1);
    expect(sent, orderedEquals([...sent]..sort()));

    final done = await one.publish();
    expect(meta.public.single.body['caption'], 'Guarda');
    expect(done.id, meta.public.single.mediaId);
    expect('${done.link}', startsWith('https://www.instagram.com/reel/'));
    expect(done.captionLost, isFalse);
    expect(stages, InstagramStage.values);
    expect(meta.calls.where((c) => c.startsWith('POST')), hasLength(2));
  });

  test('a story goes out as a story', () async {
    final one = publication(kind: InstagramPostKind.story);
    await one.prepare();
    await one.publish();
    expect(meta.public.single.body, {
      'media_type': 'STORIES',
      'upload_type': 'resumable',
    });
  });

  test('a used up day stops before anything is sent', () async {
    meta.used = 50;
    expect(await problem(publication().prepare()), InstagramProblem.dailyLimit);
    expect(meta.prepared, isEmpty);
  });

  test('a key that may not publish stops before anything is sent', () async {
    meta.refuse('GET 17841400000000001/content', code: 10, times: 9);
    expect(await problem(publication().prepare()), InstagramProblem.notAllowed);
    expect(meta.prepared, isEmpty);
    expect(waits, isEmpty);
  });

  group('the line drops', () {
    test('the file goes on from where it got to', () async {
      meta.dropAfter.addAll([70000, 0, 131072]);
      final one = publication();
      await one.prepare();
      expect(received(), file.readAsBytesSync());
      expect(meta.prepared, hasLength(1));
      expect(meta.calls.where((c) => c.startsWith('SEND')), hasLength(4));
      await one.publish();
      expect(meta.public, hasLength(1));
    });

    test('everything had arrived, only the answer was lost', () async {
      final size = file.lengthSync();
      final whole = publication();
      // The last piece gets there, then the line drops.
      meta.dropAfter.add(size - 1);
      await whole.prepare();
      expect(received(), file.readAsBytesSync());

      meta = FakeInstagram(key: kFakeInstagramKey);
      final other = publication(
        whileWaiting: (seconds) {
          final post = meta.posts.values.single;
          if (post.bytes.length == 70000) {
            post.bytes.add(file.readAsBytesSync().sublist(70000));
          }
        },
      );
      meta.dropAfter.add(70000);
      await other.prepare();
      expect(meta.calls.where((c) => c.startsWith('SEND')), hasLength(1));
      expect(other.isReady, isTrue);
    });

    test('for good: it gives up, and nothing is public', () async {
      meta.dropAfter.addAll([10, 10, 10, 10, 10, 10]);
      expect(await problem(publication().prepare()), InstagramProblem.network);
      expect(meta.public, isEmpty);
      expect(waits, [3, 10, 30, 60]);
    });

    test('while asking: it asks again', () async {
      meta.drop('GET', times: 2);
      meta.drop('POST 17841400000000001/media', after: true);
      final one = publication();
      await one.prepare();
      // Two prepared, one filled: the other goes away by itself.
      expect(meta.prepared, hasLength(2));
      await one.publish();
      expect(meta.public, hasLength(1));
    });
  });

  group('the file is no longer the approved one', () {
    test('another size: nothing is even prepared', () async {
      final one = publication();
      file.writeAsBytesSync([1], mode: FileMode.append);
      expect(await problem(one.prepare()), InstagramProblem.fileChanged);
      expect(meta.prepared, isEmpty);
    });

    test('the same size, one byte different: never published', () async {
      final one = publication();
      file.writeAsBytesSync(file.readAsBytesSync()..[200000] ^= 1);
      expect(await problem(one.prepare()), InstagramProblem.fileChanged);
      expect(one.isReady, isFalse);
      expect(one.publish, throwsStateError);
      expect(meta.public, isEmpty);
    });

    test('changed where it had already been sent', () async {
      meta.dropAfter.add(150000);
      final one = publication(
        whileWaiting: (_) {
          if (meta.posts.values.singleOrNull?.bytes.length == 150000) {
            file.writeAsBytesSync(file.readAsBytesSync()..[1000] ^= 1);
          }
        },
      );
      expect(await problem(one.prepare()), InstagramProblem.fileChanged);
      expect(one.isReady, isFalse);
    });

    test('gone', () async {
      final one = publication();
      file.deleteSync();
      expect(await problem(one.prepare()), InstagramProblem.fileUnreadable);
      file.createSync(); // for the tearDown on every system
    });
  });

  group('Instagram works on the video', () {
    test('for a while', () async {
      meta.rounds = 6;
      await publication().prepare();
      expect(waits, [5, 10, 15, 30, 60, 60, 60]);
    });

    test('too long', () async {
      meta.rounds = 99;
      final one = publication();
      expect(await problem(one.prepare()), InstagramProblem.tooSlow);
      expect(waits.fold(0, (a, b) => a + b), 600);
      expect(one.isReady, isFalse);
    });

    test('and says no', () async {
      final one = publication(
        whileWaiting: (_) => meta.posts.values.single.failsWith = 2207026,
      );
      expect(await problem(one.prepare()), InstagramProblem.videoFormat);
    });
  });

  group('two equal posts never go out', () {
    test('the answer is lost, the post is out', () async {
      final one = publication();
      await one.prepare();
      meta.drop('POST 17841400000000001/media_publish', after: true);
      final done = await one.publish();
      expect(meta.public, hasLength(1));
      // Found among the last ones by its text.
      expect(done.id, meta.public.single.mediaId);
      expect(done.link, isNotNull);
      expect(
        meta.calls.where((c) => c.endsWith('media_publish')),
        hasLength(1),
      );
    });

    test('the answer is lost, the post is not out: it says so, and the '
        'same one can go', () async {
      final one = publication();
      await one.prepare();
      meta.drop('POST 17841400000000001/media_publish');
      expect(await problem(one.publish()), InstagramProblem.network);
      expect(meta.public, isEmpty);
      await one.publish();
      expect(meta.public, hasLength(1));
      expect(meta.prepared, hasLength(1));
    });

    test('nobody knows: it says so, and looks before trying again', () async {
      final one = publication();
      await one.prepare();
      meta.drop('POST 17841400000000001/media_publish', after: true);
      meta.drop('GET', times: 5);
      expect(await problem(one.publish()), InstagramProblem.unclear);
      final done = await one.publish();
      expect(done.id, isNotNull);
      expect(meta.public, hasLength(1));
      expect(
        meta.calls.where((c) => c.endsWith('media_publish')),
        hasLength(1),
      );
    });

    test('«not now»: the same one, a little later', () async {
      final one = publication();
      await one.prepare();
      meta.refuse(
        'POST 17841400000000001/media_publish',
        code: 9007,
        subcode: 2207027,
        times: 2,
      );
      await one.publish();
      expect(meta.public, hasLength(1));
      expect(meta.prepared, hasLength(1));
    });

    for (final (what, status, body) in const <(String, int, Object)>[
      ('an answer without the number', 200, {'success': true}),
      ('a page instead of an answer', 200, '<html>Accedi alla rete</html>'),
      ('an address to go to instead', 302, ''),
    ]) {
      test('$what: it looks, and finds it out', () async {
        final one = publication();
        await one.prepare();
        meta.garble('POST 17841400000000001/media_publish', status, body);
        final done = await one.publish();
        expect(done.id, meta.public.single.mediaId);
        expect(
          meta.calls.where((c) => c.endsWith('media_publish')),
          hasLength(1),
        );
      });
    }

    test('Meta breaks down three times, and the last one was done', () async {
      final one = publication();
      await one.prepare();
      const call = 'POST 17841400000000001/media_publish';
      meta.refuse(call, code: 2, status: 500, times: 2);
      meta.garble(call, 500, const {
        'error': {'message': 'An unexpected error has occurred.', 'code': 2},
      });
      final done = await one.publish();
      expect(done.id, meta.public.single.mediaId);
    });

    test(
      'Meta breaks down three times, and nothing was done: it says so',
      () async {
        final one = publication();
        await one.prepare();
        const call = 'POST 17841400000000001/media_publish';
        meta.refuse(call, code: 2, status: 500, times: 3);
        expect(await problem(one.publish()), InstagramProblem.temporary);
        expect(meta.public, isEmpty);
      },
    );

    test('a «no» from Meta itself is taken at its word', () async {
      final one = publication();
      await one.prepare();
      meta.refuse(
        'POST 17841400000000001/media_publish',
        code: 4,
        subcode: 2207051,
      );
      meta.calls.clear();
      expect(await problem(one.publish()), InstagramProblem.restricted);
      expect(meta.calls, ['POST 17841400000000001/media_publish']);
    });

    test('still not ready the third time: not out, and it says so', () async {
      final one = publication();
      await one.prepare();
      meta.refuse(
        'POST 17841400000000001/media_publish',
        code: 9007,
        subcode: 2207027,
        times: 3,
      );
      expect(await problem(one.publish()), InstagramProblem.notReady);
      expect(meta.public, isEmpty);
    });

    test('a story whose answer is lost is out, without a link', () async {
      final one = publication(kind: InstagramPostKind.story);
      await one.prepare();
      meta.drop('POST 17841400000000001/media_publish', after: true);
      final done = await one.publish();
      expect((done.id, done.link), (null, null));
      expect(meta.public, hasLength(1));
    });
  });

  test('out without its text: said, not hidden', () async {
    final one = publication();
    await one.prepare();
    meta.posts.values.single.issue = 'CAPTION_NOT_ATTACHED';
    expect((await one.publish()).captionLost, isTrue);
  });

  test('a link that cannot be read is not a failed post', () async {
    final one = publication();
    await one.prepare();
    meta.drop('GET 1799', times: 9);
    final done = await one.publish();
    expect(done.id, isNotNull);
    expect(done.link, isNull);
  });

  test('nor is one that comes in a shape nobody expected', () async {
    final one = publication();
    await one.prepare();
    meta.instead['GET 1799'] = [
      FakeAnswer(200, const {'id': '17990000000', 'like_count': 'tanti'}),
    ];
    final done = await one.publish();
    expect(done.id, isNotNull);
    expect(done.link, isNull);
  });

  group('the person stops it', () {
    test('while it travels: the rest is never sent', () async {
      late final InstagramPublication one;
      final api = InstagramApi(key: kFakeInstagramKey, open: meta.open);
      addTearDown(api.close);
      one = InstagramPublication(
        api: api,
        post: InstagramPost(
          account: _account,
          kind: InstagramPostKind.reel,
          video: readVideoFileSync(file.path),
        ),
        onStep: (_, done) {
          if (done > 0.3) one.stop();
        },
        wait: (_) async {},
      );
      await expectLater(one.prepare(), throwsA(isA<InstagramStopped>()));
      expect(one.isReady, isFalse);
      expect(meta.public, isEmpty);
      await meta.quiet;
      expect(received().length, lessThan(file.lengthSync()));
    });

    test('while Instagram works on it', () async {
      meta.rounds = 99;
      late final InstagramPublication one;
      one = publication(
        whileWaiting: (s) {
          if (s == 60) one.stop();
        },
      );
      await expectLater(one.prepare(), throwsA(isA<InstagramStopped>()));
    });

    test('when it is ready: it cannot be published any more', () async {
      final one = publication();
      await one.prepare();
      expect(one.stop(), isTrue);
      await expectLater(one.publish(), throwsA(isA<InstagramStopped>()));
      expect(meta.public, isEmpty);
    });

    test('too late', () async {
      final one = publication();
      await one.prepare();
      final out = one.publish();
      expect(one.stop(), isFalse);
      await out;
      expect(meta.public, hasLength(1));
    });
  });
}
