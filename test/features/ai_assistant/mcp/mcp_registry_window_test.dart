import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_client.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_registry.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:flutter_test/flutter_test.dart';

import '../fake_mcp_transport.dart';

const _tool = {
  'name': 'doc_open',
  'description': 'Open a document',
  'inputSchema': {'type': 'object', 'properties': <String, dynamic>{}},
};

void main() {
  final configured = craftMcpServer(craftAppById('photocraft')!, const [
    '/work',
  ]);
  final inWindow = configured.copyWith(args: const ['mcp', '--bridge']);
  late List<McpServerConfig> launched;
  late McpServerConfig place;
  late bool windowFails;
  late McpRegistry registry;

  setUp(() async {
    launched = [];
    place = configured;
    windowFails = false;
    registry = McpRegistry(
      connect: (config) async {
        launched.add(config);
        if (windowFails && config.args.contains('--bridge')) throw 'gone';
        return McpClient(
          config: config,
          transport: FakeMcpTransport(tools: const [_tool], reply: 'ok'),
        );
      },
      place: (config) async => place,
    );
    await registry.connectAll([configured]);
    addTearDown(registry.disposeAll);
  });

  Future<bool> call() async =>
      (await registry.call('mcp__photocraft__doc_open', '{}')).ok;

  test('the first call moves the server to the open window', () async {
    place = inWindow;
    expect(await call(), isTrue);
    expect(await call(), isTrue);
    expect(launched.map((c) => c.args.contains('--bridge')), [false, true]);
    // What the settings say of the server does not change.
    expect(registry.configFor('mcp__photocraft__doc_open'), configured);
  });

  test('work begun out of sight stays there', () async {
    expect(await call(), isTrue);
    place = inWindow;
    expect(await call(), isTrue);
    expect(launched, hasLength(1));
  });

  test('a window closed or restarted is followed', () async {
    place = inWindow;
    await call();
    place = configured;
    expect(await call(), isTrue);
    expect(launched.last, configured);
  });

  test('a window that cannot be joined costs nothing', () async {
    place = inWindow;
    windowFails = true;
    expect(await call(), isTrue);
    expect(launched.last, configured);
    expect(registry.failures, isEmpty);
  });
}
