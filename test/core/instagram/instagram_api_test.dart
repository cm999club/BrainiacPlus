import 'dart:async';

import 'package:brainiac_plus/core/instagram/instagram_api.dart';
import 'package:brainiac_plus/core/instagram/instagram_post.dart';
import 'package:brainiac_plus/core/instagram/video_facts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../support/fake_instagram.dart';

const _account = InstagramAccount(
  id: '17841400000000001',
  username: 'casa.di.prova',
);
final _post = InstagramPost(
  account: _account,
  kind: InstagramPostKind.reel,
  video: const VideoFile(path: 'v.mp4', bytes: 10, sha256: ''),
);

/// An API that gets [text] for an answer, whatever it asks.
InstagramApi _answering(String text, [int status = 200]) => InstagramApi(
  key: kFakeInstagramKey,
  open: () => MockClient((_) async => http.Response(text, status)),
);

Future<InstagramException> _error(Future<Object?> work) async {
  try {
    await work;
  } on InstagramException catch (e) {
    return e;
  }
  fail('no error');
}

void main() {
  late FakeInstagram meta;
  late InstagramApi api;
  setUp(() {
    meta = FakeInstagram(key: kFakeInstagramKey);
    api = InstagramApi(key: kFakeInstagramKey, open: meta.open);
    addTearDown(api.close);
  });

  test('the profiles of the key', () async {
    expect(await api.accounts(), [
      _account,
      const InstagramAccount(
        id: '17841400000000002',
        username: 'bottega_di_prova',
      ),
    ]);
    // An id that could change an address is dropped.
    meta.accounts = [
      {'id': '1/../me', 'username': 'x'},
      {'id': '12', 'username': 'a b'},
    ];
    expect(await api.accounts(), isEmpty);
  });

  test("the day's count", () async {
    expect(await api.quota(_account), (used: 2, total: 50));
  });

  test('a key Meta no longer takes', () async {
    final old = InstagramApi(key: 'EAA${'old' * 30}', open: meta.open);
    addTearDown(old.close);
    final e = await _error(old.accounts());
    expect(e.problem, InstagramProblem.keyExpired);
    expect(e.code, 190);
  });

  test("Meta's reasons, one by one", () async {
    final reasons = <(int, int?), InstagramProblem>{
      (190, null): InstagramProblem.keyExpired,
      (10, null): InstagramProblem.notAllowed,
      (200, null): InstagramProblem.notAllowed,
      (100, 33): InstagramProblem.notAllowed,
      (4, null): InstagramProblem.tooManyCalls,
      (4, 2207051): InstagramProblem.restricted,
      (25, 2207050): InstagramProblem.restricted,
      (9, 2207042): InstagramProblem.dailyLimit,
      (352, 2207026): InstagramProblem.videoFormat,
      (1, 2207057): InstagramProblem.coverTooLate,
      (36004, 2207010): InstagramProblem.captionTooLong,
      (100, 2207040): InstagramProblem.tooManyMentions,
      (9007, 2207027): InstagramProblem.notReady,
      (24, 2207008): InstagramProblem.notReady,
      (24, 2207006): InstagramProblem.expired,
      (-2, 2207020): InstagramProblem.expired,
      (-1, 2207001): InstagramProblem.temporary,
      (2, null): InstagramProblem.temporary,
      (100, null): InstagramProblem.other,
    };
    for (final MapEntry(key: (code, subcode), value: problem)
        in reasons.entries) {
      meta.refuse('GET', code: code, subcode: subcode);
      final e = await _error(api.accounts());
      expect(e.problem, problem, reason: '$code/$subcode');
    }
  });

  test(
    "Meta's words for people win, on one line and without the key",
    () async {
      meta.refuse(
        'GET',
        code: 100,
        message: 'Invalid parameter',
        forPeople: 'Il nome\n  $kFakeInstagramKey non esiste.',
      );
      final e = await _error(api.accounts());
      expect(e.detail, 'Il nome … non esiste.');
      expect('$e', isNot(contains('EAA')));
    },
  );

  test('an app that wants its secret with every call is told apart', () async {
    meta.refuse(
      'GET',
      code: 100,
      message: 'API calls from the server require an appsecret_proof argument',
    );
    final e = await _error(api.accounts());
    expect(e.problem, InstagramProblem.needsSecret);
  });

  test('answers that are not from Meta', () async {
    final answers = {
      ('<html>', 200): InstagramProblem.other,
      ('<html>', 401): InstagramProblem.keyExpired,
      ('<html>', 403): InstagramProblem.notAllowed,
      ('', 429): InstagramProblem.tooManyCalls,
      ('<html>', 502): InstagramProblem.temporary,
      ('{}', 302): InstagramProblem.other,
      ('[]', 200): InstagramProblem.other,
    };
    for (final MapEntry(key: (text, status), value: problem)
        in answers.entries) {
      final e = await _error(_answering(text, status).accounts());
      expect(e.problem, problem, reason: '$status $text');
    }
    // Too long to be an answer.
    final e = await _error(_answering('{"a":"${'x' * (2 << 20)}"}').accounts());
    expect(e.problem, InstagramProblem.other);
  });

  test('no line, or no answer in time', () async {
    meta.drop('GET');
    expect((await _error(api.accounts())).problem, InstagramProblem.network);
    final slow = InstagramApi(
      key: kFakeInstagramKey,
      open: () => MockClient((_) => Completer<http.Response>().future),
      limit: const Duration(milliseconds: 20),
    );
    expect((await _error(slow.accounts())).problem, InstagramProblem.network);
  });

  test('the bytes, and the key with them, go only to Meta', () async {
    for (final uri in [
      'http://rupload.facebook.com/ig-api-upload/v27.0/1',
      'https://rupload.facebook.com.esempio.it/ig-api-upload/v27.0/1',
      'https://a@rupload.facebook.com/ig-api-upload/v27.0/1',
      'https://rupload.facebook.com:444/ig-api-upload/v27.0/1',
      'https://esempio.it/',
      '::',
    ]) {
      final e = await _error(
        _answering('{"id":"1","uri":"$uri"}').prepare(_post),
      );
      expect(e.detail, 'upload uri', reason: uri);
    }
    // Without one, the address in the documentation.
    final to = (await _answering('{"id":"1"}').prepare(_post)).to;
    expect('$to', 'https://rupload.facebook.com/ig-api-upload/v27.0/1');
    // And a number that is not one goes nowhere.
    for (final id in ['../me', '1?x', '']) {
      await _error(_answering('{"id":"$id"}').prepare(_post));
    }
  });

  test('what came out last', () async {
    final recent = await _answering('''
      {"data":[
        {"id":"9","caption":"ciao","media_type":"VIDEO",
         "media_product_type":"REELS","timestamp":"2026-12-27T18:01:02+0000",
         "permalink":"https://www.instagram.com/reel/abc/",
         "like_count":3,"comments_count":2},
        {"id":"8","media_type":"IMAGE","permalink":"https://esempio.it/x"}
      ]}''').recent(_account);
    expect(recent.first.kind, 'REELS');
    expect(recent.first.at!.toUtc(), DateTime.utc(2026, 12, 27, 18, 1, 2));
    expect('${recent.first.link}', 'https://www.instagram.com/reel/abc/');
    expect((recent.first.likes, recent.first.comments), (3, 2));
    // Another site never becomes a link, and hidden likes are not zero.
    expect(recent.last.link, isNull);
    expect(recent.last.likes, isNull);
  });

  test('why Instagram gave up on a video', () async {
    Future<InstagramContainer> of(String status) => _answering(
      '{"id":"1","status_code":"ERROR","status":"$status"}',
    ).container('1');
    final format = await of('2207026');
    expect(format.state, InstagramContainerState.failed);
    expect(format.error!.problem, InstagramProblem.videoFormat);
    expect(
      (await of('Error: failed with error code 2207053')).error!.problem,
      InstagramProblem.temporary,
    );
    final unknown = (await of('Something new')).error!;
    expect(unknown.problem, InstagramProblem.other);
    expect(unknown.detail, 'Something new');
  });

  test('how the upload host says no', () async {
    Future<InstagramException> of(String text, [int status = 400]) => _error(
      _answering(text, status).send(
        (id: '1', to: Uri.https('rupload.facebook.com', '/ig-api-upload/1')),
        Stream.value(List.filled(10, 1)),
        offset: 0,
        total: 10,
      ),
    );
    final final_ = await of(
      r'{"debug_info":{"retriable":false,"type":"ProcessingFailedError",'
      r'"message":"{\"success\":false,\"error\":{\"message\":'
      r'\"unauthorized user request\"}}"}}',
    );
    expect(final_.problem, InstagramProblem.notAllowed);
    expect(
      (await of('{"debug_info":{"retriable":true,"message":"x"}}')).problem,
      InstagramProblem.temporary,
    );
    expect(
      (await of('{"success":false,"message":"no"}', 200)).problem,
      InstagramProblem.other,
    );
  });
}
