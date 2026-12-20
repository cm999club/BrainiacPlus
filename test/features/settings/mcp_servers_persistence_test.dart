import 'dart:convert';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:flutter_test/flutter_test.dart';

/// Persistence of the configured MCP servers.
///
/// The requirement that matters is backward compatibility: every settings file
/// already on disk predates MCP and must read back as "built-in tools only",
/// never as a crash.
void main() {
  test('defaults to no servers — the agent keeps only its built-in tools', () {
    expect(const ExtendedAppSettings().mcpServers, isEmpty);
  });

  test('round-trips through toJson/fromJson', () {
    const settings = ExtendedAppSettings(
      mcpServers: [
        McpServerConfig(
          name: 'git',
          command: 'uvx',
          args: ['mcp-server-git', '--repository', '.'],
          env: {'GIT_AUTHOR_NAME': 'agent'},
        ),
        McpServerConfig(name: 'off', command: 'x', enabled: false),
      ],
    );

    final back = ExtendedAppSettings.fromJson(settings.toJson());

    expect(back.mcpServers, hasLength(2));
    expect(back.mcpServers.first.name, 'git');
    expect(back.mcpServers.first.args, ['mcp-server-git', '--repository', '.']);
    expect(back.mcpServers.first.env, {'GIT_AUTHOR_NAME': 'agent'});
    expect(back.mcpServers.last.enabled, isFalse);
  });

  // Le impostazioni passano da jsonEncode prima del disco
  // (extended_settings_storage.dart): il giro completo è quello vero.
  test('the allowlist, the timeout and the hint survive the disk', () {
    const settings = ExtendedAppSettings(
      mcpServers: [
        McpServerConfig(
          name: 'gridcraft',
          command: '/usr/bin/flatpak',
          args: ['run', 'ai.storyteller.gridcraft', 'mcp'],
          allowedTools: ['list_commands', 'execute_command'],
          timeoutSeconds: 120,
          hint: 'File: usa percorsi assoluti dentro /home/u/sviluppo.',
        ),
        McpServerConfig(name: 'git', command: 'uvx'),
      ],
    );

    final back = ExtendedAppSettings.fromJson(
      jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>,
    );

    expect(back.mcpServers, settings.mcpServers);
    expect(back.mcpServers.last.allowedTools, isNull);
  });

  test('a server saved before allowlists still exposes every tool', () {
    final settings = ExtendedAppSettings.fromJson(<String, dynamic>{
      'mcpServers': [
        {
          'name': 'git',
          'command': 'uvx',
          'args': ['mcp-server-git'],
          'env': <String, Object?>{},
          'enabled': true,
          'trusted': true,
        },
      ],
    });

    final git = settings.mcpServers.single;
    expect(git.allowedTools, isNull);
    expect(git.timeoutSeconds, isNull);
    expect(git.hint, isNull);
    expect(git.trusted, isTrue);
  });

  test('a settings file written before MCP reads back with no servers', () {
    final legacy = <String, dynamic>{
      'aiBackendPreset': 'ds4',
      'ollamaModelName': 'mistral-24b',
    };

    final settings = ExtendedAppSettings.fromJson(legacy);

    expect(settings.mcpServers, isEmpty);
    expect(settings.aiBackendPreset, 'ds4');
  });

  test('a corrupt server entry does not take the others down', () {
    final settings = ExtendedAppSettings.fromJson(<String, dynamic>{
      'mcpServers': [
        {'name': 'good', 'command': 'x'},
        'garbage',
        {'name': 'no-command'},
      ],
    });

    expect(settings.mcpServers.map((s) => s.name).toList(), ['good']);
  });

  test('copyWith replaces the whole list', () {
    const before = ExtendedAppSettings(
      mcpServers: [McpServerConfig(name: 'a', command: 'x')],
    );

    expect(before.copyWith(mcpServers: const []).mcpServers, isEmpty);
    expect(before.copyWith(theme: 'dark').mcpServers, hasLength(1));
  });
}
