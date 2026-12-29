@Tags(['live'])
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/platform/tool_download_installer.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_server_templates.dart';
import 'package:flutter_test/flutter_test.dart';

/// Obscura for real on a Linux: the app installs it in a throwaway home and
/// its own MCP client uses it, against a small site of this test.
///
/// `OBSCURA_LIVE=1 flutter test test/live/obscura_live_check_test.dart`
void main() {
  final live = Platform.environment['OBSCURA_LIVE'] == '1';

  test(
    'installs, reads a page made by a script, refuses home and files',
    () async {
      HttpOverrides.global = null;
      final home = await Directory.systemTemp.createTemp('obscura-live-');
      addTearDown(() => home.delete(recursive: true));
      final done = await ToolDownloadInstaller(
        home: home.path,
      ).install(['obscura']);
      expect(done.ok, isTrue, reason: done.message);

      final agents = <String>[];
      final site = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => site.close(force: true));
      site.listen((r) {
        agents.add(r.headers.value('user-agent') ?? '');
        r.response.headers.contentType = ContentType.html;
        r.response.write(
          r.uri.path == '/dato'
              ? '42'
              : '<title>Prova</title><p id="p">vuoto</p><script>'
                    'fetch("/dato").then(r => r.text()).then(t => {'
                    'document.getElementById("p").textContent = "Prezzo " + t'
                    '})</script>',
        );
        r.response.close();
      });
      final url = 'http://127.0.0.1:${site.port}/';

      const template = McpServerTemplate.obscura;
      Future<McpClient> start(List<String> more) async {
        final config = McpServerConfig(
          name: template.name,
          command: '${home.path}/.local/bin/obscura',
          args: [...template.args, ...more],
        );
        final client = McpClient(
          config: config,
          transport: await StdioMcpTransport.spawn(config),
        );
        addTearDown(client.dispose);
        await client.connect();
        return client;
      }

      final closed = await start(const []);
      expect({
        for (final t in closed.tools) t.name,
      }, containsAll(template.allowedTools!));
      for (final address in [url, 'file:///etc/passwd']) {
        final r = await closed.callTool('browser_navigate', {'url': address});
        expect(r.isError, isTrue, reason: r.text);
      }
      expect(agents, isEmpty);

      // The test's own site is a local address: only here it is let in.
      final open = await start(const ['--allow-private-network']);
      expect(
        (await open.callTool('browser_navigate', {'url': url})).isError,
        isFalse,
      );
      await open.callTool('browser_wait_for_text', {'text': '42'});
      final page = await open.callTool('browser_markdown', const {});
      expect(page.text, contains('Prezzo 42'));
      expect(agents, isNotEmpty);
      expect(agents, everyElement(contains('Obscura')));
      stdout.writeln(jsonEncode({'text': page.text, 'agent': agents.first}));
    },
    skip: live ? false : 'OBSCURA_LIVE=1',
  );
}
