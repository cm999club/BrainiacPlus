import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/google/gmail_receipts.dart';
import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _id = '123456789012-abcdefghijklmnop.apps.googleusercontent.com';

String _b64(String s) => base64Url.encode(utf8.encode(s)).replaceAll('=', '');

Map<String, Object?> _mail(
  String text, {
  String from = 'Google Play <googleplay-noreply@google.com>',
  int at = 1000,
  String type = 'text/plain',
}) => {
  'internalDate': '$at',
  'payload': {
    'mimeType': 'multipart/alternative',
    'headers': [
      {'name': 'From', 'value': from},
      {'name': 'Subject', 'value': 'Ricevuta'},
    ],
    'parts': [
      {
        'mimeType': type,
        'body': {'data': _b64(text)},
      },
    ],
  },
};

void main() {
  late Directory home;

  setUp(() {
    home = Directory.systemTemp.createTempSync('gmail_receipts');
    final store = GoogleStore(home.path);
    store.credentialsDir.createSync(recursive: true);
    store.clientFile.writeAsStringSync(
      '${const GoogleOAuthClient(_id, 'GOCSPX-test-0000').toFileJson()}\n',
    );
    File(
      '${store.credentialsDir.path}/person@example.com.json',
    ).writeAsStringSync(jsonEncode({'refresh_token': 'refresh-value'}));
  });
  tearDown(() => home.deleteSync(recursive: true));

  Future<List<PlayMail>> read(
    Future<http.Response> Function(http.Request) gmail, {
    void Function(int, int)? onProgress,
  }) => GmailReceipts(
    home: home.path,
    pause: Duration.zero,
    client: MockClient((r) async {
      if (r.url.host == 'oauth2.googleapis.com') {
        return http.Response('{"access_token":"access-value"}', 200);
      }
      expect(r.url.scheme, 'https');
      expect(r.url.host, 'gmail.googleapis.com');
      expect(r.method, 'GET');
      expect(r.headers['authorization'], 'Bearer access-value');
      return gmail(r);
    }),
  ).read(onProgress: onProgress);

  http.Response json(Object? o) =>
      http.Response.bytes(utf8.encode(jsonEncode(o)), 200);

  test('only the mails of Google Play, page after page', () async {
    final progress = <(int, int)>[];
    final mails = await read((r) async {
      final q = r.url.queryParameters;
      if (r.url.path.endsWith('/messages')) {
        expect(q['q'], startsWith('from:googleplay-noreply@google.com '));
        return q['pageToken'] == null
            ? json({
                'messages': [
                  {'id': 'a1'},
                  {'id': '../../profile'},
                ],
                'nextPageToken': 'p2',
              })
            : json({
                'messages': [
                  {'id': 'b2'},
                  {'id': 'c3'},
                  {'id': 'gone'},
                ],
              });
      }
      return switch (r.url.pathSegments.last) {
        'a1' => json(_mail('Uno €', at: 1000)),
        'b2' => json(
          _mail(
            '<style>p{}</style><p>Due</p><td>€ 2</td>',
            at: 2000,
            type: 'text/html',
          ),
        ),
        // The address is in the name of another sender.
        'c3' => json(
          _mail('no', from: '"googleplay-noreply@google.com" <x@example.com>'),
        ),
        'gone' => http.Response('{}', 404),
        final other => fail(other),
      };
    }, onProgress: (d, t) => progress.add((d, t)));
    expect(mails.map((m) => m.received.millisecondsSinceEpoch), [2000, 1000]);
    expect(mails.first.texts.single.split('\n').where((l) => l.isNotEmpty), [
      'Due',
      '€ 2',
    ]);
    expect(mails.last.texts, ['Uno €']);
    expect(progress, [(0, 4), (4, 4)]);
  });

  test('too many requests: asks again', () async {
    var asked = 0;
    final mails = await read(
      (_) async => ++asked < 3 ? http.Response('busy', 429) : json({}),
    );
    expect((mails.length, asked), (0, 3));
  });

  test('what goes wrong has a name', () async {
    Future<GmailProblem> of(int code, String body) async {
      try {
        await read((_) async => http.Response(body, code));
      } on GmailException catch (e) {
        return e.problem;
      }
      fail('no problem');
    }

    expect(await of(401, '{}'), GmailProblem.expired);
    expect(await of(403, 'SERVICE_DISABLED'), GmailProblem.apiOff);
    expect(
      await of(403, 'ACCESS_TOKEN_SCOPE_INSUFFICIENT'),
      GmailProblem.noPermission,
    );
    expect(await of(500, ''), GmailProblem.offline);
    expect(await of(200, '<html>'), GmailProblem.offline);
    final out = GmailReceipts(
      home: '${home.path}/nobody',
      client: MockClient((_) async => fail('nothing to ask with')),
    );
    await expectLater(
      out.read(),
      throwsA(
        isA<GmailException>().having(
          (e) => e.problem,
          'problem',
          GmailProblem.expired,
        ),
      ),
    );
  });
}
