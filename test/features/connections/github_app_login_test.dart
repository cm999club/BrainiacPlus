import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/github/gh_client.dart';
import 'package:brainiac_plus/core/services/github/github_app_token.dart';
import 'package:brainiac_plus/core/services/github/github_device_flow.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/features/connections/github_app_login.dart';
import 'package:brainiac_plus/features/connections/github_connection_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _loggedOut =
    'You are not logged into any GitHub hosts. To log in, run: '
    'gh auth login\n';

const _loggedIn =
    'github.com\n'
    '  ✓ Logged in to github.com account cm999club (GH_TOKEN)\n'
    '  - Active account: true\n';

void main() {
  late Directory home;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    home = Directory.systemTemp.createTempSync('ghapp_login');
  });
  tearDown(() => home.deleteSync(recursive: true));

  /// A device flow that hands a code and, on the first poll, [answer].
  GithubDeviceFlow fakeFlow(String clientId, Map<String, Object?> answer) =>
      GithubDeviceFlow(
        clientId: clientId,
        sleep: (_) => Future<void>.delayed(const Duration(milliseconds: 5)),
        client: MockClient((req) async {
          if (req.url.path == '/login/device/code') {
            expect(req.bodyFields, {'client_id': clientId});
            return http.Response(
              jsonEncode({
                'device_code': 'd',
                'user_code': 'WXYZ-9876',
                'verification_uri': 'https://github.com/login/device',
                'expires_in': 900,
                'interval': 5,
              }),
              200,
            );
          }
          if (req.url.path == '/user') {
            return http.Response('{"login":"cm999club"}', 200);
          }
          return http.Response(jsonEncode(answer), 200);
        }),
      );

  Future<List<Uri>> pump(
    WidgetTester tester, {
    String clientId = 'Iv23test',
    Map<String, Object?> answer = const {'error': 'authorization_pending'},
  }) async {
    final opened = <Uri>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ghClientProvider.overrideWithValue(
            // gh runs with the app's token once there is one: logged in.
            GhClient(
              (args) async => ProcessRunResult.ok(
                GithubAppTokenStore(home.path).read() == null
                    ? _loggedOut
                    : _loggedIn,
              ),
            ),
          ),
          githubAppClientIdProvider.overrideWithValue(clientId),
          githubAppHomeProvider.overrideWithValue(home.path),
          githubDeviceFlowProvider.overrideWithValue(
            (id) => fakeFlow(id, answer),
          ),
          githubOpenUrlProvider.overrideWithValue((uri) async {
            opened.add(uri);
            return true;
          }),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: GithubConnectionCard()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('no Client ID, no login button', (tester) async {
    await pump(tester, clientId: '');
    expect(find.byKey(const ValueKey('ghapp.login')), findsNothing);
    expect(find.byKey(const ValueKey('gh.signin')), findsNothing);
    // Without the app, gh's own login is the way in, in plain sight.
    expect(find.text('gh auth login'), findsOneWidget);
  });

  testWidgets('login shows the code, saves the token, offers logout', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await pump(tester, answer: const {'access_token': 'ghu_tok'});
      await tester.tap(find.byKey(const ValueKey('gh.signin')));
      for (var i = 0; i < 20; i++) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ghapp.code')), findsNothing);
    final saved = GithubAppTokenStore(home.path).read()!;
    expect(saved.token, 'ghu_tok');
    expect(saved.login, 'cm999club');
    expect(find.byKey(const ValueKey('ghapp.status')), findsOneWidget);
    expect(find.textContaining('cm999club'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('ghapp.logout')));
    await tester.pumpAndSettle();
    expect(GithubAppTokenStore(home.path).read(), isNull);
    expect(find.byKey(const ValueKey('gh.signin')), findsOneWidget);
  });

  testWidgets('the code is shown and Copia e apri opens github.com', (
    tester,
  ) async {
    late List<Uri> opened;
    await tester.runAsync(() async {
      opened = await pump(tester);
      await tester.tap(find.byKey(const ValueKey('gh.signin')));
      for (var i = 0; i < 10; i++) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(find.text('WXYZ-9876'), findsOneWidget);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    await tester.tap(find.byKey(const ValueKey('ghapp.open')));
    await tester.pump();
    expect(opened, [Uri.parse('https://github.com/login/device')]);

    await tester.tap(find.byKey(const ValueKey('ghapp.cancel')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ghapp.code')), findsNothing);
    expect(GithubAppTokenStore(home.path).read(), isNull);
  });

  testWidgets('a denied login says so', (tester) async {
    await tester.runAsync(() async {
      await pump(tester, answer: const {'error': 'access_denied'});
      await tester.tap(find.byKey(const ValueKey('gh.signin')));
      for (var i = 0; i < 20; i++) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(find.text('Accesso rifiutato su GitHub.'), findsOneWidget);
  });
}
