import 'dart:io';

import 'package:brainiac_plus/core/google/google_remote_mcp.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_http_transport.dart';
import 'package:flutter_test/flutter_test.dart';

/// The servers Google hosts, for real and with no account: each answers the
/// handshake and its tool list, and the ones that want a login say so on the
/// first call. `GOOGLE_REMOTE_LIVE=1 flutter test
/// test/live/google_remote_live_check_test.dart`.
void main() {
  final live = Platform.environment['GOOGLE_REMOTE_LIVE'] == '1';

  for (final s in GoogleRemoteService.values) {
    test('${s.label} answers', () async {
      // `flutter test` risponde 400 a ogni richiesta: qui serve la rete vera.
      await HttpOverrides.runWithHttpOverrides(() async {
        final config = googleRemoteServer(s);
        final client = McpClient(
          config: config,
          transport: HttpMcpTransport.forConfig(config),
        );
        addTearDown(client.dispose);
        await client.connect();
        expect(client.tools, isNotEmpty);
        final names = [for (final t in client.tools) t.name];
        if (s == GoogleRemoteService.colab) {
          expect(
            names,
            containsAll(['create_runtime', 'execute_code', 'delete_runtime']),
          );
          await expectLater(
            client.callTool('list_runtimes', const {}),
            throwsA(
              isA<McpException>().having(
                (e) => e.message,
                'message',
                contains(kMcpLoginNeeded),
              ),
            ),
          );
        }
        if (s == GoogleRemoteService.notebook) {
          expect(
            names,
            containsAll(['ask_notebook', 'create_source', 'list_notebooks']),
          );
        }
        if (s == GoogleRemoteService.developerDocs) {
          final r = await client.callTool('search_documents', {
            'query': 'Flutter desktop',
          });
          expect(r.isError, isFalse);
          expect(r.text, contains('flutter'));
        }
      }, _RealHttp());
    }, skip: live ? false : 'GOOGLE_REMOTE_LIVE=1');
  }
}

class _RealHttp extends HttpOverrides {}
