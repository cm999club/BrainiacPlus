import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_window_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _header =
    '  sl  local_address rem_address   st tx_queue rx_queue tr tm->when';

/// 42931 = A7B3.
String _row(String state) => '   1: 0100007F:C001 0100007F:A7B3 $state 0:0';

void main() {
  final app = craftAppById('vectorcraft')!;

  test('an open or just closed connection to the port counts', () {
    expect(connectedOnLoopback([_header, _row('01')], 42931), isTrue);
    expect(connectedOnLoopback([_header, _row('06')], 42931), isTrue);
  });

  test('a listening port, another port or a broken line does not', () {
    expect(
      connectedOnLoopback([
        _header,
        '   0: 0100007F:A7B3 00000000:0000 0A 0:0',
        _row('0A'),
        '',
      ], 42931),
      isFalse,
    );
    expect(connectedOnLoopback([_header, _row('01')], 42932), isFalse);
  });

  group('craftWindowInUse', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('craft_window'));
    tearDown(() => home.deleteSync(recursive: true));

    Future<bool> ask(String table) {
      final proc = File(p.join(home.path, 'tcp'))..writeAsStringSync(table);
      return craftWindowInUse(app, home: home.path, procNetTcp: proc.path);
    }

    void publish(String dir, String json) =>
        File(p.join(home.path, dir, 'agent-connection.json'))
          ..createSync(recursive: true)
          ..writeAsStringSync(json);

    test('the port written by the app, Flatpak or not', () async {
      final busy = '$_header\n${_row('01')}\n';
      expect(await ask(busy), isFalse, reason: 'no window lets agents in');
      publish(
        '.var/app/ai.storyteller.vectorcraft/config/vectorcraft',
        '{"port": 42931}',
      );
      expect(await ask(busy), isTrue);
      expect(await ask(_header), isFalse, reason: 'open, but unused');
    });

    test('a file half written is a no', () async {
      publish('.config/vectorcraft', '{"port": 42');
      expect(await ask('$_header\n${_row('01')}\n'), isFalse);
      publish('.config/vectorcraft', '{"port": 42931}');
      expect(await ask('$_header\n${_row('01')}\n'), isTrue);
    });

    test('a system without that table is a no', () async {
      publish('.config/vectorcraft', '{"port": 42931}');
      expect(
        await craftWindowInUse(app, home: home.path, procNetTcp: '/no/such'),
        isFalse,
      );
    });
  });

  group('craftAtWindow', () {
    late Directory home;
    late File proc;
    final opened = <List<String>>[];
    setUp(() {
      home = Directory.systemTemp.createTempSync('craft_at_window');
      proc = File(p.join(home.path, 'tcp'))..writeAsStringSync('$_header\n');
      opened.clear();
    });
    tearDown(() => home.deleteSync(recursive: true));

    String settingsOf(String id) =>
        p.join(home.path, '.var/app/ai.storyteller.$id/config/$id');

    void write(String id, String name, Object json) =>
        File(p.join(settingsOf(id), name))
          ..createSync(recursive: true)
          ..writeAsStringSync(jsonEncode(json));

    void allow(String id, {String folder = '/work', bool connect = true}) {
      final agents = {
        'connectAgents': connect,
        'allowAgentControl': true,
        'readRoot': folder,
        'writeRoot': folder,
      };
      id == 'photocraft'
          ? write(id, 'preferences.json', {'integrations': agents})
          : write(id, 'agents.json', agents);
    }

    void window(String id, {String? token}) {
      write(id, 'agent-connection.json', {
        'port': 42931,
        'tokenFile': token ?? p.join(settingsOf(id), 'agent-control.token'),
      });
      proc.writeAsStringSync(
        '$_header\n   0: 0100007F:A7B3 00000000:0000 0A 0:0\n',
      );
    }

    McpServerConfig server(String id) =>
        craftMcpServer(craftAppById(id)!, const ['/work/a', '/work/b']);

    Future<McpServerConfig> at(String id, {void Function()? onOpen}) =>
        craftAtWindow(
          server(id),
          home: home.path,
          procNetTcp: proc.path,
          patience: const Duration(milliseconds: 300),
          open: (args) async {
            opened.add(args);
            onOpen?.call();
          },
        );

    test('PhotoCraft joins the open window by its port and token', () async {
      allow('photocraft');
      window('photocraft');
      final moved = await at('photocraft');
      expect(moved.args.sublist(moved.args.indexOf('mcp')), [
        'mcp',
        '--bridge',
        '127.0.0.1:42931',
        '--control-token-file',
        p.join(settingsOf('photocraft'), 'agent-control.token'),
      ]);
      // The sandbox stays the one of the server.
      expect(moved.args, contains('--filesystem=/work/a'));
      expect(opened, isEmpty);
    });

    test('without the permission nothing opens and nothing changes', () async {
      expect(await at('photocraft'), server('photocraft'));
      allow('photocraft', connect: false);
      window('photocraft');
      expect(await at('photocraft'), server('photocraft'));
      expect(opened, isEmpty);
    });

    test('one project folder is enough, and only that one opens', () async {
      allow('photocraft', folder: '/work/a');
      final moved = await at('photocraft', onOpen: () => window('photocraft'));
      expect(moved.args, contains('--bridge'));
      expect(opened.single, [
        'run',
        '--filesystem=/work/a',
        'ai.storyteller.photocraft',
      ]);
    });

    test('folders that hold no project keep the work out of sight', () async {
      allow('photocraft', folder: '/work/a/inside');
      window('photocraft');
      expect(await at('photocraft'), server('photocraft'));
      allow('designcraft', folder: '/elsewhere');
      await at('designcraft');
      expect(opened, isEmpty);
    });

    test('the folder to allow, only while the window is closed', () async {
      Future<String?> ask(String id) =>
          craftFolderToAllow(server(id), home: home.path);
      expect(await ask('photocraft'), '/work/a', reason: 'never set');
      allow('photocraft', connect: false);
      expect(await ask('photocraft'), '/work/a');
      allow('photocraft', folder: '/elsewhere');
      expect(await ask('photocraft'), '/work/a');
      allow('photocraft', folder: '/work/b');
      expect(await ask('photocraft'), isNull);
      expect(await ask('vectorcraft'), isNull, reason: 'no such window');
    });

    test('the permission touches only the agents\' settings', () async {
      Future<void> let(String id, {Set<String> running = const {}}) =>
          letAgentsUseWindow(
            server(id),
            '/work/a',
            home: home.path,
            running: () async => running,
          );
      Object? read(String id, String name) =>
          jsonDecode(File(p.join(settingsOf(id), name)).readAsStringSync());
      final given = {
        'connectAgents': true,
        'allowAgentControl': true,
        'readRoot': '/work/a',
        'writeRoot': '/work/a',
      };

      await let('designcraft');
      expect(read('designcraft', 'agents.json'), given);
      expect(
        await craftFolderToAllow(server('designcraft'), home: home.path),
        isNull,
      );

      write('photocraft', 'preferences.json', {
        'theme': 'dark',
        'integrations': {'controlPort': 7, 'allowAgentControl': false},
      });
      await expectLater(
        let('photocraft', running: {'ai.storyteller.photocraft'}),
        throwsA(isA<CraftAppOpen>()),
      );
      await let('photocraft');
      expect(read('photocraft', 'preferences.json'), {
        'theme': 'dark',
        'integrations': {'controlPort': 7, ...given},
      });

      final broken = File(p.join(settingsOf('photocraft'), 'preferences.json'))
        ..writeAsStringSync('{"theme": ');
      await expectLater(let('photocraft'), throwsFormatException);
      expect(broken.readAsStringSync(), '{"theme": ');
    });

    test('a closed app opens on the project folders', () async {
      allow('photocraft');
      final moved = await at('photocraft', onOpen: () => window('photocraft'));
      expect(opened.single, [
        'run',
        '--filesystem=/work/a',
        '--filesystem=/work/b',
        'ai.storyteller.photocraft',
      ]);
      expect(moved.args, contains('--bridge'));
    });

    test('DesignCraft opens too, and finds the window by itself', () async {
      allow('designcraft');
      final same = await at('designcraft', onOpen: () => window('designcraft'));
      expect(opened, hasLength(1));
      expect(same, server('designcraft'));
    });

    test('a window that never answers leaves things as they were', () async {
      allow('photocraft');
      expect(await at('photocraft'), server('photocraft'));
      expect(opened, hasLength(1));
    });

    test('a token file outside the app is not used', () async {
      allow('photocraft');
      window('photocraft', token: '/etc/passwd');
      expect(await at('photocraft'), server('photocraft'));
    });

    test('an app never tried in its window is left alone', () async {
      allow('deckcraft');
      window('deckcraft');
      expect(await at('deckcraft'), server('deckcraft'));
      expect(opened, isEmpty);
    });
  });
}
