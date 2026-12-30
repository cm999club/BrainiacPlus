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
    final tokens = <Map<String, String>>[];
    setUp(() {
      home = Directory.systemTemp.createTempSync('craft_at_window');
      proc = File(p.join(home.path, 'tcp'))..writeAsStringSync('$_header\n');
      opened.clear();
      tokens.clear();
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

    Future<McpServerConfig> at(
      String id, {
      void Function()? onOpen,
      McpServerConfig? config,
      Set<String> running = const {},
    }) => craftAtWindow(
      config ?? server(id),
      home: home.path,
      running: () async => running,
      procNetTcp: proc.path,
      patience: const Duration(milliseconds: 300),
      open: (command, env) async {
        opened.add(command);
        tokens.add(env);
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
        kFlatpakPath,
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

    test('what to say of the window', () async {
      Future<(String, bool)?> ask(String id) async {
        final a = await craftWindowAccess(server(id), home: home.path);
        return a == null ? null : (a.folder, a.allowed);
      }

      expect(await ask('photocraft'), ('/work/a', false), reason: 'never set');
      allow('photocraft', connect: false);
      expect(await ask('photocraft'), ('/work/a', false));
      allow('photocraft', folder: '/elsewhere');
      expect(await ask('photocraft'), ('/work/a', false));
      allow('photocraft', folder: '/work/b');
      expect(await ask('photocraft'), ('/work/b', true));
      expect(await ask('pdfcraft'), isNull, reason: 'no such window');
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
        (await craftWindowAccess(
          server('designcraft'),
          home: home.path,
        ))!.allowed,
        isTrue,
      );

      write('photocraft', 'preferences.json', {
        'theme': 'dark',
        'integrations': {'controlPort': 7, 'allowAgentControl': false},
      });
      await expectLater(
        let('photocraft', running: {'photocraft'}),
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
        kFlatpakPath,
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
      // It finds it only when told the folders of the window.
      expect(same.args.sublist(same.args.indexOf('mcp')), [
        'mcp',
        '--automation-read-root',
        '/work',
        '--automation-write-root',
        '/work',
      ]);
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

    test('an app with no way into its window is left alone', () async {
      allow('pdfcraft');
      window('pdfcraft');
      expect(await at('pdfcraft'), server('pdfcraft'));
      expect(opened, isEmpty);
    });

    /// An app the Launcher installed as an AppImage.
    McpServerConfig boxed(String id) {
      final folder = p.join(home.path, '.brainiac/craft_cli/$id');
      final image = p.join(home.path, '$id.AppImage');
      File(image).createSync();
      File(p.join(folder, 'from'))
        ..createSync(recursive: true)
        ..writeAsStringSync('$image\n1\n2');
      return craftMcpServer(
        craftAppById(id)!,
        const ['/work/a', '/work/b'],
        launch: CraftLaunch.appImage(
          cli: p.join(folder, '$id-cli'),
          home: home.path,
          agents: '/docs/Agents',
        ),
      );
    }

    // Where each app keeps the permission, as measured on the real ones.
    final kept = <String, (String, bool)>{
      'photocraft': ('preferences.json', false),
      'designcraft': ('agents.json', false),
      'vectorcraft': ('agents.json', false),
      'wordcraft': ('config.toml', false),
      'deckcraft': ('agents.json', false),
      'effectcraft': ('agents.json', false),
      'cadcraft': ('agent-settings.json', false),
      'lightcraft': ('agent-settings.json', false),
      'figcraft': ('.config/FigCraft/state.json', true),
      'texturecraft': ('.local/share/texturecraft/agents.json', true),
      'materialcraft': ('.local/share/materialcraft/agents.json', true),
    };
    for (final MapEntry(key: id, value: (name, image)) in kept.entries) {
      test('$id: permission given, used and taken back', () async {
        final config = image ? boxed(id) : server(id);
        final file = image
            ? p.join(home.path, name)
            : p.join(settingsOf(id), name);
        Future<void> let(String? folder) => letAgentsUseWindow(
          config,
          folder,
          home: home.path,
          running: () async => const {},
        );
        Future<bool> allowed() async =>
            (await craftWindowAccess(config, home: home.path))!.allowed;

        expect(await allowed(), isFalse);
        await let('/work/a');
        expect(File(file).existsSync(), isTrue);
        expect(await allowed(), isTrue);

        void publish() {
          File(
            p.join(p.dirname(file), 'agent-connection.json'),
          ).writeAsStringSync(
            jsonEncode({
              'port': 42931,
              'tokenFile': p.join(p.dirname(file), 'agent-control.token'),
            }),
          );
          proc.writeAsStringSync(
            '$_header\n   0: 0100007F:A7B3 00000000:0000 0A 0:0\n',
          );
        }

        final moved = await at(id, config: config, onOpen: publish);
        expect(opened.single, [
          if (image)
            p.join(home.path, '$id.AppImage')
          else ...[
            kFlatpakPath,
            'run',
            '--filesystem=/work/a',
            'ai.storyteller.$id',
          ],
        ]);
        expect(moved.command, config.command);
        if (id != 'photocraft' && config.args.contains('/')) {
          final roots = moved.args.sublist(moved.args.indexOf('mcp') + 1);
          if (roots.isNotEmpty) expect(roots[1], '/work/a');
        }

        await let(null);
        expect(await allowed(), isFalse);
        opened.clear();
        expect(await at(id, config: config), config);
        expect(opened, isEmpty);
      });
    }

    test('the switch of the suite opens one Flatpak alone', () async {
      await letAgentsUseWindow(
        server('cadcraft'),
        '/work/a',
        home: home.path,
        running: () async => const {},
      );
      final suite = p.join(
        home.path,
        '.var/app/ai.storyteller.cadcraft/config/ArtCraft',
      );
      expect(
        File(p.join(suite, 'flags.toml')).readAsStringSync(),
        contains('AI-MCP = true'),
      );
      final apps = jsonDecode(
        File(p.join(suite, 'mcp/apps.json')).readAsStringSync(),
      );
      expect(((apps as Map)['apps'] as List).single['id'], 'cadcraft');
      expect(Directory(p.join(home.path, '.config')).existsSync(), isFalse);
    });

    test('WordCraft keeps every other line of its settings', () async {
      final file = File(p.join(settingsOf('wordcraft'), 'config.toml'))
        ..createSync(recursive: true);
      Future<void> let(String? folder) => letAgentsUseWindow(
        server('wordcraft'),
        folder,
        home: home.path,
        running: () async => const {},
      );
      file.writeAsStringSync(
        'tab = "Home"\n\n[integrations]\ncontrolPort = 7\n'
        'readRoot = "/old"\nconnectAgents = false\n\n[window]\nwidth = 10\n',
      );
      await let('/work/a "b"');
      expect(
        file.readAsStringSync(),
        'tab = "Home"\n\n[integrations]\nallowAgentControl = true\n'
        'connectAgents = true\nreadRoot = "/work/a \\"b\\""\n'
        'writeRoot = "/work/a \\"b\\""\ncontrolPort = 7\n\n'
        '[window]\nwidth = 10\n',
      );
      const inline = 'integrations = { connectAgents = false }\n';
      file.writeAsStringSync(inline);
      await expectLater(let('/work/a'), throwsFormatException);
      expect(file.readAsStringSync(), inline);
    });

    group('an app that takes agents only in a window opened for them', () {
      void listen(List<String> command) {
        final port = int.parse(command.last);
        final hex = port.toRadixString(16).toUpperCase().padLeft(4, '0');
        proc.writeAsStringSync(
          '$_header\n   0: 0100007F:$hex 00000000:0000 0A 0:0\n',
        );
      }

      Future<void> let(McpServerConfig config, String? folder) =>
          letAgentsUseWindow(
            config,
            folder,
            home: home.path,
            // Our own file: the app may well be open.
            running: () async => {config.name},
          );

      final joins = <String, List<String> Function(String port)>{
        'filmcraft': (port) => ['--bridge', '127.0.0.1:$port', 'mcp'],
        'gridcraft': (port) => ['mcp', '--connect', port],
        'soundcraft': (port) => ['mcp', '--connect', port],
        'solidcraft': (port) => ['mcp', '--connect', '127.0.0.1:$port'],
        'anicraft': (port) => [
          'mcp',
          '--bridge',
          port,
          '--automation-read-root',
          '/work/a',
          '--automation-write-root',
          '/work/a',
        ],
      };
      for (final MapEntry(key: id, value: join) in joins.entries) {
        test('$id: its port and a secret nobody can read', () async {
          final image = id == 'solidcraft' || id == 'anicraft';
          final config = image ? boxed(id) : server(id);
          expect(await at(id, config: config), config);
          expect(opened, isEmpty, reason: 'no permission yet');

          await let(config, '/work/a');
          final moved = await at(
            id,
            config: config,
            onOpen: () => listen(opened.single),
          );
          final port = opened.single.last;
          final name = '${id.toUpperCase()}_CONTROL_TOKEN';
          final token = tokens.single[name]!;
          expect(token, matches(RegExp(r'^[0-9a-f]{64}$')));
          expect(moved.env[name], token);
          expect(moved.args.join(' '), endsWith(join(port).join(' ')));
          expect([...moved.args, ...opened.single], isNot(contains(token)));
          expect(
            await craftWindowInUse(
              craftAppById(id)!,
              home: home.path,
              procNetTcp: proc.path,
            ),
            isFalse,
            reason: 'open, but unused',
          );

          // The same window again, until it is closed.
          expect(await at(id, config: config, running: {id}), moved);
          expect(opened, hasLength(1));
          proc.writeAsStringSync('$_header\n');
          expect(
            await at(id, config: config, running: {id}),
            config,
            reason: 'the person opened it: it has no way in',
          );
          expect(opened, hasLength(1));

          await let(config, null);
          expect(await at(id, config: config), config);
          expect(opened, hasLength(1));
        });
      }
    });
  });
}
