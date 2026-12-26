import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/google/google_client_file.dart';
import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = '123456789012-abcdefghijklmnop.apps.googleusercontent.com';
const _secret = 'GOCSPX-test-0000';

void main() {
  GoogleClientFileProblem? problem(Object json) =>
      checkGoogleClient(jsonEncode(json)).problem;

  test('takes the desktop file Google gives', () {
    final c = checkGoogleClient(
      jsonEncode({
        'installed': {'client_id': _id, 'client_secret': _secret},
      }),
    );
    expect(c.problem, isNull);
    expect(c.client?.clientId, _id);
    expect(c.client?.clientSecret, _secret);
  });

  test('every wrong file has its own name', () {
    expect(
      checkGoogleClient('<html>').problem,
      GoogleClientFileProblem.notJson,
    );
    expect(checkGoogleClient('').problem, GoogleClientFileProblem.notJson);
    expect(problem([1]), GoogleClientFileProblem.otherFile);
    expect(problem({'name': 'x'}), GoogleClientFileProblem.otherFile);
    expect(
      problem({'type': 'service_account', 'private_key': 'x'}),
      GoogleClientFileProblem.serviceAccount,
    );
    expect(
      problem({
        'installed': {'client_id': _id},
      }),
      GoogleClientFileProblem.noSecret,
    );
    expect(
      problem({
        'installed': {'client_id': 'nope', 'client_secret': _secret},
      }),
      GoogleClientFileProblem.badId,
    );
  });

  test('a web client only with our way back on it', () {
    Map<String, Object> web(List<String> back) => {
      'web': {
        'client_id': _id,
        'client_secret': _secret,
        'redirect_uris': back,
      },
    };
    expect(
      problem(web(['https://example.com'])),
      GoogleClientFileProblem.webApp,
    );
    expect(problem(web([kGoogleRedirectUri])), isNull);
  });

  test('from the disk: too big and missing', () {
    final dir = Directory.systemTemp.createTempSync('ggl_file');
    addTearDown(() => dir.deleteSync(recursive: true));
    final big = File('${dir.path}/big.json')
      ..writeAsStringSync(' ' * (kGoogleClientFileMaxBytes + 1));
    expect(
      checkGoogleClientFile(big.path).problem,
      GoogleClientFileProblem.tooBig,
    );
    expect(
      checkGoogleClientFile('${dir.path}/none.json').problem,
      GoogleClientFileProblem.unreadable,
    );
  });
}
