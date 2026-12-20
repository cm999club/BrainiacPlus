import 'package:brainiac_plus/core/services/service_logo.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_server_brand.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/mcp/mcp_server_templates.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  McpBrand brand(String name, String command, [List<String> args = const []]) =>
      mcpBrandOf(name: name, command: command, args: args);

  test('every ready-made server has its own icon, named after it', () {
    for (final tpl in McpServerTemplate.all) {
      final b = tpl.brand;
      expect(b.known, isTrue, reason: tpl.id);
      expect(b.id, tpl.id, reason: tpl.id);
      expect(b.logo != null || b.icon != null, isTrue, reason: tpl.id);
    }
    // Ognuno il suo: due modelli con la stessa faccia non si distinguono.
    final faces = {
      for (final tpl in McpServerTemplate.all) tpl.brand.logo ?? tpl.brand.icon,
    };
    expect(faces, hasLength(McpServerTemplate.all.length));
  });

  test('the programs with an official logo show it', () {
    expect(McpServerTemplate.playwright.brand.logo, ServiceLogo.playwright);
    expect(McpServerTemplate.git.brand.logo, ServiceLogo.git);
    expect(McpServerTemplate.blender.brand.logo, ServiceLogo.blender);
    expect(
      brand('gh', 'docker', [
        'run',
        '-i',
        'ghcr.io/github/github-mcp-server',
      ]).logo,
      ServiceLogo.github,
    );
  });

  test('the program is the first plain argument of a launcher, unpinned', () {
    expect(
      mcpProgramOf('npx', ['-y', '@playwright/mcp@0.0.83', '--headless']),
      '@playwright/mcp',
    );
    expect(
      mcpProgramOf('uvx', ['mcp-server-git==2026.11.27']),
      'mcp-server-git',
    );
    expect(mcpProgramOf('/usr/local/bin/npx', ['@scope/pkg']), '@scope/pkg');
    expect(
      mcpProgramOf('/home/me/.cargo/bin/blender-mcp-rs', []),
      'blender-mcp-rs',
    );
    expect(mcpProgramOf('npx', ['-y']), 'npx');
  });

  test('the name decides when the program does not', () {
    expect(brand('github', '/opt/srv/run.sh').id, 'github');
    expect(brand('blender', 'python3', ['-m', 'srv']).id, 'blender');
  });

  test('an unknown server gets a monogram in a colour of its own', () {
    final b = brand('my-notes', 'notes-srv');
    expect(b.known, isFalse);
    expect(b.monogram, 'MN');
    expect(b.logo, isNull);
    expect(b.icon, isNull);
    expect(brand('my-notes', 'other').tint, b.tint);
    expect(McpTint.cycle, contains(b.tint));
    expect(mcpMonogramOf('notion'), 'NO');
    expect(mcpMonogramOf('x'), 'X');
    expect(mcpMonogramOf('—'), '?');
  });
}
