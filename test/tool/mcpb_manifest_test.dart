/// Il pacchetto .mcpb lancia il ponte del gateway con la riserva Dart, e lo
/// script che lo costruisce mette nel pacchetto tutti e due i binari.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  late Map<String, dynamic> manifest;
  late List<String> build;

  setUpAll(() {
    manifest =
        jsonDecode(File('tool/mcpb/manifest.json').readAsStringSync())
            as Map<String, dynamic>;
    // Via i commenti: una guardia che un commento soddisfa non può fallire.
    build = File(
      'tool/mcpb/build.sh',
    ).readAsLinesSync().where((l) => !l.trimLeft().startsWith('#')).toList();
  });

  test('il manifest lancia il ponte, con la riserva Dart e HOME', () {
    final server = manifest['server'] as Map<String, dynamic>;
    final config = server['mcp_config'] as Map<String, dynamic>;

    expect(manifest['version'], '1.5.0');
    expect(server['entry_point'], 'server/brainiac-gateway');
    expect(config['command'], r'${__dirname}/server/brainiac-gateway');
    expect(config['args'], [
      'bridge',
      '--fallback',
      r'${__dirname}/server/brainiac-mcp',
    ]);
    expect((config['env'] as Map)['HOME'], r'${HOME}');
  });

  test('gli strumenti dichiarati: gli undici di sempre, poi i nove che '
      'guidano l\'app aperta (solo attraverso il gateway)', () {
    final names = [
      for (final t in manifest['tools'] as List) (t as Map)['name'],
    ];
    expect(names, [
      'list_projects',
      'list_chats',
      'read_chat',
      'read_memory',
      'remember',
      'agent_runs',
      'project_context',
      'enqueue_agent',
      'code_map',
      'code_dependents',
      'backend_status',
      'app_state',
      'app_screenshot',
      'app_open_page',
      'app_open_project',
      'app_back',
      'app_actions',
      'app_run_action',
      'chat_send',
      'chat_stop',
    ]);
  });

  test('build.sh compila il gateway col toolchain locale nel pacchetto', () {
    final script = build.join('\n');

    expect(script, contains('GOTOOLCHAIN=local'));
    expect(script, contains('./cmd/brainiac-gateway'));
    expect(script, contains(r'-o "$stage/server/brainiac-gateway"'));
  });

  test('build.sh compila ancora il server Dart accanto al gateway', () {
    final script = build.join('\n');

    expect(script, contains('tool/brainiac_mcp_server.dart'));
    expect(script, contains(r'-o "$stage/server/brainiac-mcp"'));
  });
}
