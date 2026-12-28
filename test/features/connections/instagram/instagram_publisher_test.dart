import 'dart:io';

import 'package:brainiac_plus/core/instagram/instagram_api.dart';
import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/instagram_publication.dart';
import 'package:brainiac_plus/core/instagram/instagram_store.dart';
import 'package:brainiac_plus/core/instagram/video_facts.dart';
import 'package:brainiac_plus/core/providers/linux_window_lifecycle_provider.dart';
import 'package:brainiac_plus/core/services/close_reminder.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_providers.dart';
import 'package:brainiac_plus/features/connections/instagram/instagram_publisher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/fake_instagram.dart';

const _home = InstagramAccount(
  id: '17841400000000001',
  username: 'casa.di.prova',
);
const _shop = InstagramAccount(
  id: '17841400000000002',
  username: 'bottega_di_prova',
);

void main() {
  late Directory home;
  late File file;
  late FakeInstagram meta;
  late ProviderContainer container;

  /// What happens while the app waits for Instagram.
  void Function()? meanwhile;

  InstagramStore store() => container.read(instagramStoreProvider);
  InstagramPublisher publisher() =>
      container.read(instagramPublisherProvider.notifier);
  InstagramJob? job() => container.read(instagramPublisherProvider);
  InstagramLink link() => container.read(instagramLinkProvider);

  setUp(() async {
    home = Directory.systemTemp.createTempSync('bp-ig-publisher');
    file = writeFakeVideo(home, 'reel.mp4', bytes: fakeVideo(weight: 200000));
    meta = FakeInstagram(key: kFakeInstagramKey);
    meanwhile = null;
    container = ProviderContainer(
      overrides: [
        instagramHomeProvider.overrideWithValue(home.path),
        instagramApiProvider.overrideWithValue(
          (key) => InstagramApi(key: key, open: meta.open),
        ),
        instagramWaitProvider.overrideWithValue((_) async => meanwhile?.call()),
      ],
    );
    await store().connect(kFakeInstagramKey, const [_home, _shop]);
  });
  tearDown(() async {
    // The count of the day is asked again after every post.
    await pumpEventQueue();
    container.dispose();
    home.deleteSync(recursive: true);
  });

  InstagramPost post({
    InstagramAccount account = _home,
    String caption = 'Guarda',
    InstagramPostKind kind = InstagramPostKind.reel,
  }) => InstagramPost(
    account: account,
    kind: kind,
    video: readVideoFileSync(file.path),
    caption: caption,
    madeWithAi: true,
  );

  test('a post goes out once, and is written down', () async {
    final done = await publisher().go(post(), fromChat: true);
    expect(done!.stage, InstagramStage.published);
    expect(done.running, isFalse);
    expect('${done.result!.link}', startsWith('https://www.instagram.com/'));
    expect(meta.public, hasLength(1));
    final line = container.read(instagramLogProvider).single;
    expect(line.username, 'casa.di.prova');
    expect(line.fileName, 'reel.mp4');
    expect(line.madeWithAi, isTrue);
    expect(line.fromChat, isTrue);
    expect(line.sha256, post().video.sha256);
    expect(line.link, done.result!.link);
    await pumpEventQueue();
    expect(link().quotas[_home.id], (used: 3, total: 50));
  });

  test('a post that cannot be written down is out all the same', () async {
    // The folder goes bad while the video travels.
    meanwhile = () {
      if (!store().dir.existsSync()) return;
      store().dir.deleteSync(recursive: true);
      File(store().dir.path).writeAsStringSync('');
    };
    final done = await publisher().go(post());
    expect(meta.public, hasLength(1));
    expect(done!.problem, isNull);
    expect(done.result!.link, isNotNull);
  });

  test('a trial stops where nobody sees it, and the yes adds only the last '
      'step', () async {
    final tried = await publisher().go(post(), trial: true);
    expect(tried!.waiting, isTrue);
    expect(tried.running, isFalse);
    expect(meta.public, isEmpty);
    expect(container.read(instagramLogProvider), isEmpty);
    final sent = meta.calls.where((c) => c.startsWith('SEND')).length;
    final done = await publisher().go(post());
    expect(done!.result, isNotNull);
    expect(meta.posts, hasLength(1));
    expect(meta.calls.where((c) => c.startsWith('SEND')), hasLength(sent));
  });

  test('another post is another upload', () async {
    await publisher().go(post(), trial: true);
    for (final other in [
      post(caption: 'Altro testo'),
      post(caption: 'Altro testo', account: _shop),
    ]) {
      await publisher().go(other, trial: true);
    }
    expect(meta.posts, hasLength(3));
    expect(meta.posts.values.last.owner, _shop.id);
    expect(meta.public, isEmpty);
  });

  test('what was left ready for more than a day starts over by itself, once '
      'the person says yes', () async {
    await publisher().go(post(), trial: true);
    meta.posts.values.single.isExpired = true;
    final done = await publisher().go(post());
    expect(done!.result, isNotNull);
    expect(meta.posts, hasLength(2));
    expect(meta.public.single, meta.posts.values.last);
  });

  test('a lost answer never makes a second post, not even after the card was '
      'put away', () async {
    // The request got through, the line fell, and for a while nothing
    // answers.
    meta.drop('POST ${_home.id}/media_publish', after: true);
    meanwhile = () {
      if (meta.public.isNotEmpty) meta.drop('GET 1788');
    };
    final lost = await publisher().go(post());
    expect(lost!.problem!.problem, InstagramProblem.unclear);
    expect(lost.running, isFalse);
    publisher().dismiss();
    expect(job(), isNull);
    meanwhile = null;
    meta.instead.clear();
    final done = await publisher().go(post());
    expect(done!.result, isNotNull);
    expect(meta.public, hasLength(1));
    expect(meta.posts, hasLength(1));
    expect(container.read(instagramLogProvider), hasLength(1));
  });

  test('after an error the same post goes on, it does not double', () async {
    meta.refuse(
      'POST ${_home.id}/media_publish',
      code: 9,
      subcode: 2207042,
      times: 3,
    );
    final full = await publisher().go(post());
    expect(full!.problem!.problem, InstagramProblem.dailyLimit);
    expect(full.stage, InstagramStage.publishing);
    meta.instead.clear();
    expect((await publisher().go(post()))!.result, isNotNull);
    expect(meta.posts, hasLength(1));
  });

  test('one at a time', () async {
    final first = publisher().go(post());
    expect(publisher().busy, isTrue);
    await expectLater(publisher().go(post(caption: 'b')), throwsStateError);
    publisher().dismiss();
    expect(job(), isNotNull, reason: 'something running stays in view');
    await first;
    expect(meta.public, hasLength(1));
  });

  test('is in the dialog that closes the app while it goes, and is never '
      'built for the asking', () async {
    // Read at each ask, as the dialog does.
    final work = Provider<List<RunningWorkItem> Function()>(
      (ref) =>
          () => collectInstagram(ref),
    );
    expect(container.read(work)(), isEmpty);
    expect(container.exists(instagramPublisherProvider), isFalse);
    final going = publisher().go(post());
    expect(container.read(work)().single.label, 'Un post per Instagram');
    await going;
    expect(container.read(work)(), isEmpty);
  });

  test('stopped in time, nothing is left', () async {
    meta.rounds = 99;
    meanwhile = () => expect(publisher().stop(), isTrue);
    expect(await publisher().go(post()), isNull);
    expect(job(), isNull);
    expect(meta.public, isEmpty);
    // And the next one is not born stopped.
    meanwhile = null;
    meta.rounds = 0;
    expect((await publisher().go(post()))!.result, isNotNull);
  });

  test('a key that is over is said to the page too', () async {
    meta.refuse('GET ${_home.id}/content', code: 190, times: 9);
    final done = await publisher().go(post());
    expect(done!.problem!.problem, InstagramProblem.keyExpired);
    expect(link().keyIsOver, isTrue);
    expect(link().needsAttention, isTrue);
  });

  test('without a key nothing leaves', () async {
    store().disconnect();
    final done = await publisher().go(post());
    expect(done!.problem!.problem, InstagramProblem.keyExpired);
    expect(meta.calls, isEmpty);
  });

  test('another key does not finish what the old one began', () async {
    await publisher().go(post(), trial: true);
    final other = 'EAA${'z7Q2' * 40}';
    await store().connect(other, const [_home]);
    final done = await publisher().go(post());
    expect(done!.problem!.problem, InstagramProblem.keyExpired);
    expect(meta.public, isEmpty);
  });

  group('the profiles', () {
    InstagramLinkNotifier linker() =>
        container.read(instagramLinkProvider.notifier);

    test('come from the disk, and Meta is asked only when told to', () async {
      expect(link().accounts, const [_home, _shop]);
      expect(link().checkedAt, isNull);
      expect(meta.calls, isEmpty);
      await linker().check();
      expect(link().quotas, hasLength(2));
      final asked = meta.calls.length;
      await linker().check(force: false);
      expect(meta.calls, hasLength(asked));
    });

    test('a key is kept only when it may publish somewhere', () async {
      linker().disconnect();
      expect(link().connected, isFalse);
      expect(store().readKey(), isNull);

      meta.accounts = [];
      expect(await linker().connect(kFakeInstagramKey), isEmpty);
      expect(store().readKey(), isNull);

      meta.accounts = [
        {'id': _home.id, 'username': _home.username},
        {'id': _shop.id, 'username': _shop.username},
      ];
      meta.refuse('GET ${_home.id}/content', code: 10);
      meta.refuse('GET ${_shop.id}/content', code: 10);
      await expectLater(
        linker().connect(kFakeInstagramKey),
        throwsA(isA<InstagramException>()),
      );
      expect(store().readKey(), isNull);

      // One of the two is enough, and the other one is told apart.
      meta.refuse('GET ${_shop.id}/content', code: 10);
      expect(await linker().connect(kFakeInstagramKey), hasLength(2));
      expect(link().refused, {_shop.id});
      expect(link().needsAttention, isTrue);
      expect(store().readKey(), kFakeInstagramKey);
    });

    test('a new name on Instagram is taken', () async {
      meta.accounts = [
        {'id': _home.id, 'username': 'casa.nuova'},
      ];
      await linker().check();
      expect(link().accounts.single.username, 'casa.nuova');
      expect(store().accounts().single.username, 'casa.nuova');
    });

    test(
      'a new name that cannot be kept does not leave it asking for ever',
      () async {
        meta.accounts = [
          {'id': _home.id, 'username': 'casa_nuova'},
        ];
        // The key is read before the folder goes bad.
        final asking = container.read(instagramLinkProvider.notifier).check();
        store().dir.deleteSync(recursive: true);
        File(store().dir.path).writeAsStringSync('');
        await asking;
        expect(link().busy, isFalse);
      },
    );

    test('without a line the last answer stays', () async {
      await linker().check();
      meta.drop('GET', times: 9);
      await linker().check();
      expect(link().problem, InstagramProblem.network);
      expect(link().quotas, hasLength(2));
      expect(link().needsAttention, isFalse);
      expect(link().busy, isFalse);
    });
  });

  group('the draft', () {
    InstagramDraftNotifier draft() =>
        container.read(instagramDraftProvider.notifier);
    InstagramDraft now() => container.read(instagramDraftProvider);

    test('becomes a post when there is a video', () async {
      expect(now().on(link().accounts), isNull);
      draft().edit(
        (d) => d.but(
          account: _shop,
          caption: 'Ciao',
          collaborators: '@Casa.di.prova, altro',
        ),
      );
      await draft().choose(file.path);
      final post = now().on(link().accounts)!;
      expect(post.account, _shop);
      expect(post.collaborators, ['casa.di.prova', 'altro']);
      expect(post.canGo, isTrue);
      // A profile that is gone is not a place to publish on.
      expect(now().on(const [_home])!.account, _home);
    });

    test('says which file it could not read', () async {
      await draft().choose('${home.path}/manca.mp4');
      expect(now().video, isNull);
      expect(now().unreadable, '${home.path}/manca.mp4');
      await draft().choose(file.path);
      expect(now().unreadable, isNull);
      expect(now().video, isNotNull);
    });

    test('only the last file chosen counts', () async {
      final other = writeFakeVideo(home, 'altro.mp4', bytes: fakeVideo());
      final slow = draft().choose(file.path);
      await draft().choose(other.path);
      await slow;
      expect(now().video!.name, 'altro.mp4');
      expect(now().reading, isNull);
    });

    test('starts from the habits of the last post', () async {
      await publisher().go(post(account: _shop));
      container.invalidate(instagramDraftProvider);
      expect(now().account, _shop);
      expect(now().madeWithAi, isTrue);
      expect(now().caption, isEmpty);
    });
  });
}
