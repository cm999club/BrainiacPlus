import 'package:brainiac_plus/core/instagram/instagram_key.dart';
import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/video_facts.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_instagram.dart';

const _account = InstagramAccount(id: '1784', username: 'casa.di.prova');
const _video = VideoFile(
  path: '/video/reel.mp4',
  bytes: 9000000,
  sha256: 'abc',
  facts: VideoFacts(
    quickTime: false,
    duration: Duration(seconds: 20),
    width: 1080,
    height: 1920,
    fps: 30,
    videoCodec: 'avc1',
    audioCodec: 'mp4a',
  ),
);

InstagramPost _reel({
  String caption = '',
  List<String> collaborators = const [],
  Duration cover = Duration.zero,
}) => InstagramPost(
  account: _account,
  kind: InstagramPostKind.reel,
  video: _video,
  caption: caption,
  collaborators: collaborators,
  cover: cover,
);

void main() {
  group('the pasted key', () {
    InstagramKeyKind kind(String? text) => readInstagramKey(text).kind;

    test('the right one is taken whole, without what is around it', () {
      for (final pasted in [
        kFakeInstagramKey,
        '  $kFakeInstagramKey\n',
        '"$kFakeInstagramKey"',
        "' $kFakeInstagramKey '",
      ]) {
        final read = readInstagramKey(pasted);
        expect(read.kind, InstagramKeyKind.unified);
        expect(read.key, kFakeInstagramKey);
      }
    });

    test('the wrong ones are named, and never handed over', () {
      final others = {
        null: InstagramKeyKind.empty,
        '  \n': InstagramKeyKind.empty,
        'IGAA${'x9Z' * 40}': InstagramKeyKind.instagramLogin,
        '0123456789abcdef0123456789abcdef': InstagramKeyKind.appSecret,
        '1234567890123456': InstagramKeyKind.number,
        'EAAshort': InstagramKeyKind.other,
        '$kFakeInstagramKey $kFakeInstagramKey': InstagramKeyKind.other,
        '${kFakeInstagramKey.substring(0, 80)}\n'
                '${kFakeInstagramKey.substring(80)}':
            InstagramKeyKind.other,
        'https://developers.facebook.com': InstagramKeyKind.other,
      };
      for (final MapEntry(key: text, value: expected) in others.entries) {
        expect(kind(text), expected, reason: '$text');
        expect(readInstagramKey(text).key, isEmpty);
      }
    });
  });

  test('a reel says exactly what goes to Instagram', () {
    expect(_reel().toContainer(), {
      'media_type': 'REELS',
      'upload_type': 'resumable',
      'share_to_feed': true,
    });
    expect(
      InstagramPost(
        account: _account,
        kind: InstagramPostKind.reel,
        video: _video,
        caption: '  Guarda! 🧠\n#brain  ',
        collaborators: const ['bottega_di_prova'],
        madeWithAi: true,
        cover: const Duration(milliseconds: 2500),
      ).toContainer(),
      {
        'media_type': 'REELS',
        'upload_type': 'resumable',
        'share_to_feed': true,
        'caption': 'Guarda! 🧠\n#brain',
        'collaborators': ['bottega_di_prova'],
        'thumb_offset': 2500,
        'is_ai_generated': true,
      },
    );
  });

  test('a story drops what a story cannot have', () {
    final story = InstagramPost(
      account: _account,
      kind: InstagramPostKind.story,
      video: _video,
      caption: 'ciao',
      collaborators: const ['bottega_di_prova'],
      madeWithAi: true,
      cover: const Duration(seconds: 3),
    );
    expect(story.caption, isEmpty);
    expect(story.collaborators, isEmpty);
    expect(story.cover, Duration.zero);
    expect(story.toContainer(), {
      'media_type': 'STORIES',
      'upload_type': 'resumable',
      'is_ai_generated': true,
    });
  });

  test('the same post is the same content on the same profile', () {
    final one = _reel(caption: 'Guarda');
    expect(one.sameAs(_reel(caption: 'Guarda ')), isTrue);
    expect(one.sameAs(_reel(caption: 'Altro')), isFalse);
    expect(
      one.sameAs(_reel(caption: 'Guarda', cover: const Duration(seconds: 2))),
      isFalse,
    );
    InstagramPost with_({InstagramAccount? account, String sha256 = 'abc'}) =>
        InstagramPost(
          account: account ?? _account,
          kind: InstagramPostKind.reel,
          video: VideoFile(
            // Moved elsewhere, it is the same video.
            path: '/altrove/reel.mp4',
            bytes: _video.bytes,
            sha256: sha256,
            facts: _video.facts,
          ),
          caption: 'Guarda',
        );
    expect(one.sameAs(with_()), isTrue);
    expect(one.sameAs(with_(sha256: 'abd')), isFalse);
    expect(
      one.sameAs(
        with_(
          account: const InstagramAccount(id: '1785', username: 'bottega'),
        ),
      ),
      isFalse,
    );
  });

  test('what stops a post, one thing at a time', () {
    expect(_reel(caption: '🧠' * 2200).issues, isEmpty);
    expect(_reel(caption: 'a' * 2201).issues, [PostIssue.captionTooLong]);
    final tags = List.generate(31, (i) => '#tag$i').join(' ');
    expect(_reel(caption: tags).issues, [PostIssue.tooManyHashtags]);
    final names = List.generate(21, (i) => '@nome$i').join(' ');
    expect(_reel(caption: names).issues, [PostIssue.tooManyMentions]);
    expect(_reel(collaborators: ['a', 'b', 'c', 'd']).issues, [
      PostIssue.tooManyCollaborators,
    ]);
    expect(_reel(collaborators: ['un nome']).issues, [
      PostIssue.badCollaborator,
    ]);
    expect(_reel(cover: const Duration(seconds: 20)).issues, [
      PostIssue.coverTooLate,
    ]);
    expect(_reel(cover: const Duration(seconds: 19)).canGo, isTrue);
    expect(_reel(caption: 'a' * 2201).canGo, isFalse);
  });

  test('hashtags and mentions are counted as Instagram reads them', () {
    expect(hashtagsIn('#uno #due,#tré e#no &#39; # vuoto #città_2'), 4);
    expect(mentionsIn('@uno, @due.tre e mail@esempio.it @'), 2);
  });

  test('collaborators as people type them', () {
    expect(collaboratorsIn('@Casa.di.prova, bottega ;  @bottega\n'), [
      'casa.di.prova',
      'bottega',
    ]);
    expect(collaboratorsIn('  '), isEmpty);
  });
}
