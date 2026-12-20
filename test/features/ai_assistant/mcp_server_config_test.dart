import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:flutter_test/flutter_test.dart';

/// The allowlist, the timeout and the hint ride on `McpServerConfig`, and
/// the registry reconciles servers by comparing configs: these tests pin the
/// JSON shape (old files must read back unchanged) and the value semantics.
void main() {
  // Built at runtime, not const: two consts with the same fields are the
  // same object, and would prove nothing about ==.
  McpServerConfig suite() => McpServerConfig(
    name: 'gridcraft',
    command: '/usr/bin/flatpak',
    args: ['run', '--die-with-parent', 'ai.storyteller.gridcraft', 'mcp'],
    env: {'LANG': 'it_IT.UTF-8'},
    allowedTools: ['list_commands', 'execute_command'],
    timeoutSeconds: 120,
    hint: 'File: usa percorsi assoluti dentro /home/u/sviluppo.',
  );

  group('defaults', () {
    test('a server without the new fields exposes every tool, uses the '
        'client timeout and adds no hint', () {
      const server = McpServerConfig(name: 'git', command: 'uvx');

      expect(server.allowedTools, isNull);
      expect(server.timeoutSeconds, isNull);
      expect(server.hint, isNull);
    });

    test('timeout: the 30 s default unless the server sets its own', () {
      expect(McpServerConfig.defaultTimeoutSeconds, 30);
      expect(
        const McpServerConfig(name: 'git', command: 'uvx').timeout,
        const Duration(seconds: 30),
      );
      expect(suite().timeout, const Duration(seconds: 120));
    });
  });

  group('JSON', () {
    test('toJson leaves the new keys out when they are not set — the file '
        'keeps the shape it had', () {
      final json = const McpServerConfig(name: 'git', command: 'uvx').toJson();

      expect(json.keys, [
        'name',
        'command',
        'args',
        'env',
        'enabled',
        'trusted',
      ]);
    });

    test('toJson writes the allowlist, the timeout and the hint', () {
      final json = suite().toJson();

      expect(json['allowedTools'], ['list_commands', 'execute_command']);
      expect(json['timeoutSeconds'], 120);
      expect(
        json['hint'],
        'File: usa percorsi assoluti dentro /home/u/sviluppo.',
      );
    });

    test('round-trips through toJson/tryParse', () {
      expect(McpServerConfig.tryParse(suite().toJson()), suite());
    });

    test('a server saved before allowlists existed reads back as before', () {
      final old = McpServerConfig.tryParse(<String, Object?>{
        'name': 'git',
        'command': 'uvx',
        'args': ['mcp-server-git'],
        'env': {'GIT_AUTHOR_NAME': 'agent'},
        'enabled': false,
        'trusted': true,
      });

      expect(
        old,
        const McpServerConfig(
          name: 'git',
          command: 'uvx',
          args: ['mcp-server-git'],
          env: {'GIT_AUTHOR_NAME': 'agent'},
          enabled: false,
          trusted: true,
        ),
      );
      expect(old!.allowedTools, isNull);
      expect(old.timeoutSeconds, isNull);
      expect(old.hint, isNull);
    });

    test('an empty allowlist stays empty — «nothing» is not «everything»', () {
      final parsed = McpServerConfig.tryParse(<String, Object?>{
        'name': 'x',
        'command': 'y',
        'allowedTools': <Object?>[],
      });

      expect(parsed!.allowedTools, isEmpty);
      expect(parsed.allowedTools, isNotNull);
    });

    test('wrong types are dropped, not thrown', () {
      final parsed = McpServerConfig.tryParse(<String, Object?>{
        'name': 'x',
        'command': 'y',
        'timeoutSeconds': '120',
        'hint': 42,
      });

      expect(parsed, isNotNull);
      expect(parsed!.timeoutSeconds, isNull);
      expect(parsed.hint, isNull);
    });

    // A hand edit the app cannot read is not «no allowlist»: for a suite
    // server that would open all 161 tools. Only an absent key (or null)
    // means every tool.
    for (final bad in <Object?>[
      'all',
      'doc_save',
      3,
      true,
      <String, Object?>{},
    ]) {
      test('an allowlist that is not a list ($bad) allows nothing', () {
        final parsed = McpServerConfig.tryParse(<String, Object?>{
          'name': 'x',
          'command': 'y',
          'allowedTools': bad,
        });

        expect(parsed!.allowedTools, isNotNull);
        expect(parsed.allowedTools, isEmpty);
      });
    }

    test('an allowlist set to null is no allowlist, as when absent', () {
      final parsed = McpServerConfig.tryParse(<String, Object?>{
        'name': 'x',
        'command': 'y',
        'allowedTools': null,
      });

      expect(parsed!.allowedTools, isNull);
    });

    test('non-string allowlist items are dropped, the rest kept in order', () {
      final parsed = McpServerConfig.tryParse(<String, Object?>{
        'name': 'x',
        'command': 'y',
        'allowedTools': ['open', 3, null, 'save', <String, Object?>{}],
      });

      expect(parsed!.allowedTools, ['open', 'save']);
    });

    for (final bad in <Object?>[0, -5, 2.5, true]) {
      test('timeoutSeconds $bad falls back to the client default', () {
        final parsed = McpServerConfig.tryParse(<String, Object?>{
          'name': 'x',
          'command': 'y',
          'timeoutSeconds': bad,
        });

        expect(parsed!.timeoutSeconds, isNull);
      });
    }

    test('a blank hint is no hint', () {
      final parsed = McpServerConfig.tryParse(<String, Object?>{
        'name': 'x',
        'command': 'y',
        'hint': '   ',
      });

      expect(parsed!.hint, isNull);
    });

    test('decodeList reads old and new entries side by side', () {
      final servers = McpServerConfig.decodeList([
        {'name': 'git', 'command': 'uvx'},
        suite().toJson(),
      ]);

      expect(servers, [
        const McpServerConfig(name: 'git', command: 'uvx'),
        suite(),
      ]);
    });
  });

  group('copyWith', () {
    test('without arguments is an equal copy', () {
      expect(suite().copyWith(), suite());
    });

    test('changing trust keeps the allowlist, the timeout and the hint', () {
      final trusted = suite().copyWith(trusted: true);

      expect(trusted.trusted, isTrue);
      expect(trusted.allowedTools, suite().allowedTools);
      expect(trusted.timeoutSeconds, 120);
      expect(trusted.hint, suite().hint);
      expect(trusted.args, suite().args);
      expect(trusted.env, suite().env);
    });

    test('replaces every field it is given', () {
      final changed = suite().copyWith(
        name: 'g2',
        command: 'flatpak',
        args: ['run'],
        env: {'A': 'B'},
        enabled: false,
        trusted: true,
        allowedTools: ['execute_command'],
        timeoutSeconds: 30,
        hint: 'altro',
      );

      expect(
        changed,
        const McpServerConfig(
          name: 'g2',
          command: 'flatpak',
          args: ['run'],
          env: {'A': 'B'},
          enabled: false,
          trusted: true,
          allowedTools: ['execute_command'],
          timeoutSeconds: 30,
          hint: 'altro',
        ),
      );
    });
  });

  group('== and hashCode', () {
    test('equal fields make equal configs with equal hashes', () {
      expect(suite(), suite());
      expect(suite().hashCode, suite().hashCode);
    });

    test('env order does not matter', () {
      final a = McpServerConfig(
        name: 'x',
        command: 'y',
        env: {'A': '1', 'B': '2'},
      );
      final b = McpServerConfig(
        name: 'x',
        command: 'y',
        env: {'B': '2', 'A': '1'},
      );

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('every field takes part', () {
      final variants = <String, McpServerConfig>{
        'name': suite().copyWith(name: 'other'),
        'command': suite().copyWith(command: 'other'),
        'args': suite().copyWith(args: ['other']),
        'env': suite().copyWith(env: {}),
        'enabled': suite().copyWith(enabled: false),
        'trusted': suite().copyWith(trusted: true),
        'allowedTools': suite().copyWith(allowedTools: ['other']),
        'timeoutSeconds': suite().copyWith(timeoutSeconds: 30),
        'hint': suite().copyWith(hint: 'other'),
      };

      for (final entry in variants.entries) {
        expect(entry.value, isNot(suite()), reason: entry.key);
      }
    });

    test('no allowlist and an empty allowlist differ, hashes too', () {
      // «Every tool» and «no tool» must never look alike: the settings list
      // is compared to decide whether to save and reconnect.
      final none = McpServerConfig(name: 'x', command: 'y');
      final empty = McpServerConfig(
        name: 'x',
        command: 'y',
        allowedTools: <String>[],
      );

      expect(none, isNot(empty));
      expect(none.hashCode, isNot(empty.hashCode));
      expect(
        McpServerConfig(name: 'x', command: 'y', allowedTools: <String>[]),
        empty,
      );
      expect(
        McpServerConfig(
          name: 'x',
          command: 'y',
          allowedTools: <String>[],
        ).hashCode,
        empty.hashCode,
      );
    });

    test('allowlist order matters, to == and to the hash', () {
      // The registry shows tools in the server's order whatever the list
      // says, but the saved list is what settings compares.
      final ab = suite().copyWith(allowedTools: ['a', 'b']);
      final ba = suite().copyWith(allowedTools: ['b', 'a']);

      expect(ab, isNot(ba));
      expect(ab.hashCode, isNot(ba.hashCode));
      expect(ab.hashCode, suite().copyWith(allowedTools: ['a', 'b']).hashCode);
    });
  });

  group('sameProcess', () {
    test('holds when only metadata changed — trust, switch, allowlist, '
        'timeout, hint, name', () {
      final other = suite().copyWith(
        name: 'renamed',
        enabled: false,
        trusted: true,
        allowedTools: ['execute_command'],
        timeoutSeconds: 30,
        hint: 'altro',
      );

      expect(suite().sameProcess(other), isTrue);
    });

    test('env order does not make a different process', () {
      final a = McpServerConfig(
        name: 'x',
        command: 'y',
        env: {'A': '1', 'B': '2'},
      );
      final b = McpServerConfig(
        name: 'x',
        command: 'y',
        env: {'B': '2', 'A': '1'},
      );

      expect(a.sameProcess(b), isTrue);
    });

    test('a different command, args or env is a different process', () {
      expect(suite().sameProcess(suite().copyWith(command: 'x')), isFalse);
      expect(
        suite().sameProcess(suite().copyWith(args: [...suite().args, 'x'])),
        isFalse,
      );
      expect(
        suite().sameProcess(
          suite().copyWith(args: suite().args.reversed.toList()),
        ),
        isFalse,
        reason: 'argv order is meaning',
      );
      expect(
        suite().sameProcess(suite().copyWith(env: {'LANG': 'C'})),
        isFalse,
      );
    });
  });
}
