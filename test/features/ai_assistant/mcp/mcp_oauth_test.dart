import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_oauth.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

/// Answers by address; records every request.
class _FakeHttp implements OAuthHttp {
  _FakeHttp(this.routes);

  final Map<String, OAuthReply> routes;
  final calls = <(String, String, Object?)>[];

  OAuthReply _at(Uri url) =>
      routes[url.toString()] ?? (status: 404, body: '', headers: const {});

  @override
  Future<OAuthReply> get(Uri url) async {
    calls.add(('GET', '$url', null));
    return _at(url);
  }

  @override
  Future<OAuthReply> postJson(
    Uri url,
    Object body, {
    Map<String, String>? headers,
  }) async {
    calls.add(('POST', '$url', body));
    return _at(url);
  }

  @override
  Future<OAuthReply> postForm(Uri url, Map<String, String> form) async {
    calls.add(('FORM', '$url', form));
    return _at(url);
  }
}

OAuthReply _ok(Object body) =>
    (status: 200, body: jsonEncode(body), headers: const {});

void main() {
  final server = Uri.parse('https://mcp.example.com/mcp');

  Map<String, OAuthReply> routes() => {
    'https://mcp.example.com/mcp': (
      status: 401,
      body: '',
      headers: {
        'www-authenticate':
            'Bearer resource_metadata="https://mcp.example.com/.well-known/oauth-protected-resource/mcp"',
      },
    ),
    'https://mcp.example.com/.well-known/oauth-protected-resource/mcp': _ok({
      'resource': 'https://mcp.example.com/mcp',
      'authorization_servers': ['https://auth.example.com'],
      'scopes_supported': ['read'],
    }),
    'https://auth.example.com/.well-known/oauth-authorization-server': _ok({
      'authorization_endpoint': 'https://auth.example.com/authorize',
      'token_endpoint': 'https://auth.example.com/token',
      'registration_endpoint': 'https://auth.example.com/register',
      'code_challenge_methods_supported': ['S256'],
    }),
    'https://auth.example.com/register': (
      status: 201,
      body: jsonEncode({'client_id': 'cid'}),
      headers: const {},
    ),
    'https://auth.example.com/token': _ok({
      'access_token': 'at-1',
      'refresh_token': 'rt-1',
      'expires_in': 3600,
    }),
  };

  test(
    'discovery follows the 401 to the resource and its auth server',
    () async {
      final oauth = McpOAuth(http: _FakeHttp(routes()));
      final plan = await oauth.discover(server);
      expect(plan.resource, 'https://mcp.example.com/mcp');
      expect(
        '${plan.authorizationEndpoint}',
        'https://auth.example.com/authorize',
      );
      expect('${plan.tokenEndpoint}', 'https://auth.example.com/token');
      expect(plan.scopes, ['read']);
    },
  );

  test('an auth server on plain http is refused', () async {
    final r = routes()
      ..['https://mcp.example.com/.well-known/oauth-protected-resource/mcp'] =
          _ok({
            'authorization_servers': ['http://auth.example.com'],
          });
    final oauth = McpOAuth(http: _FakeHttp(r));
    expect(oauth.discover(server), throwsA(isA<McpOAuthFailure>()));
  });

  test('PKCE: the challenge is the S256 of the verifier', () {
    final k = McpOAuth.pkce();
    expect(k.verifier.length, inInclusiveRange(43, 128));
    expect(
      k.challenge,
      base64UrlEncode(
        crypto.sha256.convert(ascii.encode(k.verifier)).bytes,
      ).replaceAll('=', ''),
    );
  });

  test('registration, the authorize page and the code exchange', () async {
    final http = _FakeHttp(routes());
    final oauth = McpOAuth(
      http: http,
      now: () => DateTime.utc(2026, 12, 8, 12),
    );
    final plan = await oauth.discover(server);
    final client = await oauth.register(plan, 'http://127.0.0.1:5555/callback');
    expect(client.id, 'cid');
    final reg = http.calls.last.$3! as Map;
    expect(reg['token_endpoint_auth_method'], 'none');
    expect(reg['redirect_uris'], ['http://127.0.0.1:5555/callback']);

    final page = McpOAuth.authorizeUrl(
      plan,
      clientId: 'cid',
      redirectUri: 'http://127.0.0.1:5555/callback',
      challenge: 'ch',
      state: 'st',
    );
    expect(page.queryParameters, {
      'response_type': 'code',
      'client_id': 'cid',
      'redirect_uri': 'http://127.0.0.1:5555/callback',
      'code_challenge': 'ch',
      'code_challenge_method': 'S256',
      'state': 'st',
      'resource': 'https://mcp.example.com/mcp',
      'scope': 'read',
    });

    final grant = await oauth.exchange(
      plan,
      clientId: 'cid',
      code: 'the-code',
      verifier: 'v' * 43,
      redirectUri: 'http://127.0.0.1:5555/callback',
    );
    final form = http.calls.last.$3! as Map;
    expect(form['grant_type'], 'authorization_code');
    expect(form['code_verifier'], 'v' * 43);
    expect(form['resource'], 'https://mcp.example.com/mcp');
    expect(grant.accessToken, 'at-1');
    expect(grant.refreshToken, 'rt-1');
    expect(grant.expiresAt, DateTime.utc(2026, 12, 8, 13));
  });

  test('the whole login through the loopback redirect', () async {
    final oauth = McpOAuth(http: _FakeHttp(routes()));
    final grant = await oauth.login(
      server,
      openBrowser: (page) async {
        // Il «browser»: torna all'indirizzo di ritorno con il codice.
        final q = page.queryParameters;
        final back = Uri.parse(
          q['redirect_uri']!,
        ).replace(queryParameters: {'code': 'c1', 'state': q['state']!});
        final http = HttpClient();
        final r = await (await http.getUrl(back)).close();
        expect(await utf8.decoder.bind(r).join(), contains('Accesso fatto'));
        http.close();
        return true;
      },
    );
    expect(grant.accessToken, 'at-1');
  });

  group('the store', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('mcp_oauth'));
    tearDown(() => home.deleteSync(recursive: true));

    test('writes 0600 in a 0700 folder, reads back, removes', () {
      final store = McpOAuthStore(home.path);
      const grant = McpOAuthGrant(
        clientId: 'cid',
        tokenEndpoint: 'https://auth.example.com/token',
        accessToken: 'access-token-1',
        refreshToken: 'refresh-token-1',
      );
      expect(store.put('https://a.example/mcp', grant), isTrue);
      expect(store.file.statSync().mode & 0x1ff, 0x180);
      expect(store.file.parent.statSync().mode & 0x1ff, 0x1c0);
      expect(
        store.read('https://a.example/mcp')!.accessToken,
        'access-token-1',
      );
      expect(
        store.secrets(),
        containsAll(['access-token-1', 'refresh-token-1']),
      );
      expect(store.remove('https://a.example/mcp'), isTrue);
      expect(store.read('https://a.example/mcp'), isNull);
    });

    test('a link in place of the file is not read', () {
      final store = McpOAuthStore(home.path);
      store.file.parent.createSync(recursive: true);
      final real = File('${home.path}/elsewhere.json')..writeAsStringSync('{}');
      Link(store.file.path).createSync(real.path);
      expect(store.readAll(), isEmpty);
    });

    test('an expired token is refreshed and saved', () async {
      final store = McpOAuthStore(home.path);
      store.put(
        'https://a.example/mcp',
        McpOAuthGrant(
          clientId: 'cid',
          tokenEndpoint: 'https://auth.example.com/token',
          accessToken: 'old-token',
          refreshToken: 'rt-0',
          expiresAt: DateTime.utc(2026, 1, 1),
        ),
      );
      final now = DateTime.utc(2026, 12, 8);
      final token = await mcpBearerFor(
        'https://a.example/mcp',
        store: store,
        oauth: McpOAuth(http: _FakeHttp(routes()), now: () => now),
        now: () => now,
      );
      expect(token, 'at-1');
      expect(store.read('https://a.example/mcp')!.refreshToken, 'rt-1');
    });
  });
}
