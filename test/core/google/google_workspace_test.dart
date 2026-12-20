import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/google/google_workspace.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = '123456789012-abcdefghijklmnop.apps.googleusercontent.com';
const _secret = 'GOCSPX-not-a-real-secret-0000';

void main() {
  late Directory home;

  setUp(() => home = Directory.systemTemp.createTempSync('ggl_home'));
  tearDown(() => home.deleteSync(recursive: true));

  group('googleWorkspaceServer', () {
    test('pins the version, single user, loopback callback off port 8000', () {
      final s = googleWorkspaceServer(home.path, const GoogleWorkspaceChoice());
      expect(s.name, kGoogleMcpServerName);
      expect(s.command, 'uvx');
      expect(s.args.first, 'workspace-mcp==$kWorkspaceMcpVersion');
      expect(s.args, contains('--single-user'));
      expect(s.args, isNot(contains('--read-only')));
      expect(s.env['WORKSPACE_MCP_HOST'], '127.0.0.1');
      expect(s.env['WORKSPACE_MCP_BASE_URI'], 'http://127.0.0.1');
      expect(s.env['WORKSPACE_MCP_PORT'], '$kGoogleOAuthPort');
      expect(kGoogleOAuthPort, isNot(anyOf(8000, 8080, 8081, 9465, 9466)));
      expect(
        s.env['GOOGLE_OAUTH_REDIRECT_URI'],
        'http://127.0.0.1:$kGoogleOAuthPort/oauth2callback',
      );
      // Solo percorsi in ~/.brainiac/google, nessun segreto.
      expect(
        s.env['GOOGLE_CLIENT_SECRET_PATH'],
        '${home.path}/.brainiac/google/client_secret.json',
      );
      expect(
        s.env['WORKSPACE_MCP_CREDENTIALS_DIR'],
        '${home.path}/.brainiac/google/credentials',
      );
      expect(s.env.containsKey('GOOGLE_OAUTH_CLIENT_SECRET'), isFalse);
      expect(s.env.containsKey('USER_GOOGLE_EMAIL'), isFalse);
      expect(s.trusted, isFalse);
      expect(s.onDemand, isTrue);
    });

    test('services, tier and read-only round-trip through the args', () {
      const choice = GoogleWorkspaceChoice(
        services: {GoogleService.gmail, GoogleService.drive},
        tier: GoogleToolTier.extended,
        readOnly: true,
      );
      final s = googleWorkspaceServer(home.path, choice);
      expect(s.args, containsAllInOrder(['--tools', 'gmail', 'drive']));
      expect(s.args, contains('--read-only'));
      final back = GoogleWorkspaceChoice.fromServer(s);
      expect(back.services, choice.services);
      expect(back.tier, GoogleToolTier.extended);
      expect(back.readOnly, isTrue);
    });

    test('keeps the person\'s trust, switch and allowlist on update', () {
      final first = googleWorkspaceServer(
        home.path,
        const GoogleWorkspaceChoice(),
      ).copyWith(trusted: true, enabled: false, allowedTools: ['x']);
      final next = googleWorkspaceServer(
        home.path,
        const GoogleWorkspaceChoice(readOnly: true),
        previous: first,
      );
      expect(next.trusted, isTrue);
      expect(next.enabled, isFalse);
      expect(next.allowedTools, ['x']);
    });

    test('defaults leave out Chat, Apps Script and the closing search', () {
      expect(GoogleService.defaults, isNot(contains(GoogleService.chat)));
      expect(GoogleService.defaults, isNot(contains(GoogleService.appscript)));
      expect(GoogleService.values.map((s) => s.cli), isNot(contains('search')));
    });
  });

  test('the enable-APIs link names every chosen API', () {
    final url = googleEnableApisUrl([
      GoogleService.gmail,
      GoogleService.contacts,
    ]);
    expect(url.host, 'console.cloud.google.com');
    expect(
      url.queryParameters['apiid'],
      'gmail.googleapis.com,people.googleapis.com',
    );
  });

  group('GoogleOAuthClient', () {
    test('reads the downloaded desktop JSON', () {
      final c = GoogleOAuthClient.fromJson(
        jsonEncode({
          'installed': {'client_id': _id, 'client_secret': _secret},
        }),
      );
      expect(c?.clientId, _id);
      expect(c?.clientSecret, _secret);
      expect(c?.problem, isNull);
    });

    test('says what is wrong', () {
      expect(const GoogleOAuthClient('nope', _secret).problem, isNotNull);
      expect(const GoogleOAuthClient(_id, '').problem, isNotNull);
      expect(const GoogleOAuthClient(_id, 'a b').problem, isNotNull);
      expect(GoogleOAuthClient.fromJson('not json'), isNull);
      expect(GoogleOAuthClient.fromJson('{"other": {}}'), isNull);
    });
  });

  group('GoogleStore', () {
    test('writes the client 0600 in a 0700 folder and reads it back', () async {
      final store = GoogleStore(home.path);
      expect(store.hasClient, isFalse);
      await store.writeClient(const GoogleOAuthClient(_id, _secret));
      await store.writeAccount('person@example.com');
      expect(store.readClient()?.clientId, _id);
      expect(store.readAccount(), 'person@example.com');
      expect(store.dir.statSync().mode & 0x1ff, 0x1c0);
      expect(store.clientFile.statSync().mode & 0x1ff, 0x180);
      final file = jsonDecode(store.clientFile.readAsStringSync()) as Map;
      expect((file['installed'] as Map)['client_id'], _id);
      // Il server prende ora l'account.
      expect(
        googleWorkspaceServer(
          home.path,
          const GoogleWorkspaceChoice(),
        ).env['USER_GOOGLE_EMAIL'],
        'person@example.com',
      );
    });

    test('refuses a bad client or account', () async {
      final store = GoogleStore(home.path);
      expect(
        () => store.writeClient(const GoogleOAuthClient('x', _secret)),
        throwsArgumentError,
      );
      expect(() => store.writeAccount('not an email'), throwsArgumentError);
    });

    test('sign-in state, known secrets and sign-out', () async {
      final store = GoogleStore(home.path);
      await store.writeClient(const GoogleOAuthClient(_id, _secret));
      expect(store.signedIn, isFalse);
      store.credentialsDir.createSync(recursive: true);
      File(
        '${store.credentialsDir.path}/person@example.com.json',
      ).writeAsStringSync(
        jsonEncode({
          'token': 'ya29.access-token-value',
          'refresh_token': '1//refresh-token-value',
          'client_secret': _secret,
        }),
      );
      expect(store.signedIn, isTrue);
      expect(
        store.knownSecrets(),
        containsAll([
          _secret,
          'ya29.access-token-value',
          '1//refresh-token-value',
        ]),
      );
      store.signOut();
      expect(store.signedIn, isFalse);
      expect(store.hasClient, isTrue);
    });
  });
}
