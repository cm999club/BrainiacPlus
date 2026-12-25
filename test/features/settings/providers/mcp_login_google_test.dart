import 'dart:io';

import 'package:brainiac_plus/core/google/google_remote_mcp.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_oauth.dart';
import 'package:brainiac_plus/features/settings/providers/mcp_login_provider.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/google_login_check.dart';

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('ggl_login'));
  tearDown(() => home.deleteSync(recursive: true));

  test('without a saved client nothing opens and nothing is asked', () async {
    final http = GoogleTokenHttp();
    final logins = McpLogins(
      store: McpOAuthStore(home.path),
      oauth: McpOAuth(http: http),
      openBrowser: (_) => fail('no browser'),
    );
    await expectLater(
      logins.login(GoogleRemoteService.colab.url),
      throwsA(isA<McpOAuthFailure>()),
    );
    expect(http.asked, isEmpty);
  });

  test('the saved client logs in to Colab, through Google only', () async {
    await checkGoogleLogin(home);
  });
}
