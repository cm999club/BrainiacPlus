import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/google/google_remote_mcp.dart';
import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_oauth.dart';
import 'package:brainiac_plus/features/settings/providers/mcp_login_provider.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = '123456789012-abcdefghijklmnop.apps.googleusercontent.com';

/// Only Google's token address answers; everything asked is recorded.
class GoogleTokenHttp implements OAuthHttp {
  final asked = <String>[];
  Map<String, String>? form;

  @override
  Future<OAuthReply> get(Uri url) async {
    asked.add('$url');
    return (status: 404, body: '', headers: const <String, String>{});
  }

  @override
  Future<OAuthReply> postJson(
    Uri url,
    Object body, {
    Map<String, String>? headers,
  }) => get(url);

  @override
  Future<OAuthReply> postForm(Uri url, Map<String, String> form) async {
    asked.add('$url');
    this.form = form;
    return (
      status: 200,
      body: jsonEncode({
        'access_token': 'at-google',
        'refresh_token': 'rt-google',
        'expires_in': 3599,
      }),
      headers: const <String, String>{},
    );
  }
}

/// The whole login to Colab in [home] with the person's saved client, the
/// browser and Google played by the test: the same check runs on Linux, on a
/// Mac and on Windows, where files are kept private in different ways.
Future<void> checkGoogleLogin(Directory home) async {
  final colab = GoogleRemoteService.colab.url;
  final files = GoogleStore(home.path);
  await files.writeClient(const GoogleOAuthClient(_id, 'GOCSPX-test-0000'));
  await files.writeAccount('person@example.com');
  final http = GoogleTokenHttp();
  final store = McpOAuthStore(home.path);
  late Uri page;
  final logins = McpLogins(
    store: store,
    oauth: McpOAuth(http: http),
    openBrowser: (u) async {
      page = u;
      final q = u.queryParameters;
      final back = Uri.parse(
        q['redirect_uri']!,
      ).replace(queryParameters: {'code': 'c1', 'state': q['state']!});
      final client = HttpClient();
      await (await (await client.getUrl(back)).close()).drain<void>();
      client.close();
      return true;
    },
  );
  await logins.login(colab);

  expect(page.queryParameters['client_id'], _id);
  expect(page.toString(), isNot(contains('GOCSPX')));
  expect(http.asked, ['https://oauth2.googleapis.com/token']);
  expect(http.form!['client_secret'], 'GOCSPX-test-0000');
  final grant = store.read(colab)!;
  expect(grant.refreshToken, 'rt-google');
  expect(grant.tokenEndpoint, 'https://oauth2.googleapis.com/token');
  expect(logins.isLoggedIn(colab), isTrue);
  logins.logout(colab);
  expect(logins.isLoggedIn(colab), isFalse);
}
