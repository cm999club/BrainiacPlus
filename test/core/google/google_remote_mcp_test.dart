import 'package:brainiac_plus/core/google/google_remote_mcp.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_library.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_oauth.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every service is a Google server, untrusted and on demand', () {
    for (final s in GoogleRemoteService.values) {
      final uri = Uri.parse(s.url);
      expect(uri.scheme, 'https', reason: s.name);
      expect(uri.host, endsWith('.googleapis.com'), reason: s.name);
      final server = googleRemoteServer(s);
      expect(server.isRemote, isTrue);
      expect(server.trusted, isFalse);
      expect(server.onDemand, isTrue);
      expect(server.headers, isEmpty);
      // Resta sé stesso dopo un salvataggio.
      expect(McpServerConfig.tryParse(server.toJson()), server);
      // Un permesso solo, mai quello su tutto il Google Cloud.
      expect(s.scope, isNot(contains('cloud-platform')));
      expect(s.scope ?? '', isNot(contains(' ')));
      expect(googleEnableRemoteApiUrl(s) != null, s.needsLogin);
    }
    final names = {for (final s in GoogleRemoteService.values) s.server};
    expect(names, hasLength(GoogleRemoteService.values.length));
  });

  test('only the exact address takes the OAuth client of the person', () {
    expect(
      GoogleRemoteService.at('https://colaboratory.googleapis.com/mcp'),
      GoogleRemoteService.colab,
    );
    for (final url in [
      null,
      'https://colaboratory.googleapis.com/mcp/',
      'https://colaboratory.googleapis.com.example.com/mcp',
      'https://storage.googleapis.com/someone/mcp',
      'http://colaboratory.googleapis.com/mcp',
    ]) {
      expect(GoogleRemoteService.at(url), isNull, reason: '$url');
    }
  });

  test('the login page asks one permission and a token that renews', () {
    final page = McpOAuth.authorizeUrl(
      googleRemotePlan(GoogleRemoteService.colab),
      clientId: 'cid',
      redirectUri: 'http://127.0.0.1:5555/callback',
      challenge: 'ch',
      state: 'st',
      extra: googleRemoteLoginExtras('person@example.com'),
    );
    expect(page.host, 'accounts.google.com');
    final q = page.queryParameters;
    expect(q['scope'], 'https://www.googleapis.com/auth/colaboratory');
    expect(q['access_type'], 'offline');
    expect(q['prompt'], 'consent');
    expect(q['login_hint'], 'person@example.com');
    expect(googleRemoteLoginExtras(null).containsKey('login_hint'), isFalse);
  });

  test('a Colab run may take its ten minutes', () {
    expect(
      googleRemoteServer(GoogleRemoteService.colab).timeout,
      greaterThan(const Duration(seconds: 600)),
    );
  });

  test('the library opens the same Colab server as the card', () {
    final entry = kMcpLibrary.singleWhere((e) => e.id == 'colab');
    expect(GoogleRemoteService.at(entry.url), GoogleRemoteService.colab);
    expect(entry.name, GoogleRemoteService.colab.server);
    expect(
      mcpLibraryAdded(entry, [googleRemoteServer(GoogleRemoteService.colab)]),
      isTrue,
    );
  });

  test('the library opens the notebook server the sources panel uses', () {
    const notebook = GoogleRemoteService.notebook;
    final entry = kMcpLibrary.singleWhere((e) => e.id == 'notebooklm');
    expect(GoogleRemoteService.at(entry.url), notebook);
    expect(entry.name, notebook.server);
    expect(notebook.scope, 'https://www.googleapis.com/auth/notebook');
    expect(notebook.api, 'notebook.googleapis.com');
    expect(googleRemoteServer(notebook).trusted, isFalse);
  });
}
