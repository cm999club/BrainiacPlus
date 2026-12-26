import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_launch_path.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const home = '/home/u';

  McpLaunch resolve(
    String command, {
    String path = '/usr/bin:/bin',
    Set<String> files = const {},
    Map<String, List<String>> dirs = const {},
  }) => resolveMcpLaunch(
    command,
    env: {'PATH': path, 'HOME': home},
    isExecutable: files.contains,
    listDirs: (dir) => dirs[dir] ?? const [],
    os: HostOs.linux,
  );

  test('a command already on PATH is left alone', () {
    final l = resolve('uvx', files: {'/usr/bin/uvx'});
    expect(l.executable, 'uvx');
    expect(l.path, '/usr/bin:/bin');
  });

  test('an absolute command is left alone', () {
    final l = resolve('/opt/x/server');
    expect(l.executable, '/opt/x/server');
    expect(l.path, '/usr/bin:/bin');
  });

  test('npx from nvm, missing from a launcher PATH, is found — and its '
      'folder joins PATH so `#!/usr/bin/env node` finds node', () {
    final l = resolve(
      'npx',
      files: {
        '$home/.nvm/versions/node/v20.1.0/bin/npx',
        '$home/.nvm/versions/node/v24.15.0/bin/npx',
      },
      dirs: {
        '$home/.nvm/versions/node': [
          '$home/.nvm/versions/node/v20.1.0',
          '$home/.nvm/versions/node/v24.15.0',
        ],
      },
    );
    expect(l.executable, '$home/.nvm/versions/node/v24.15.0/bin/npx');
    expect(l.path, startsWith('$home/.nvm/versions/node/v24.15.0/bin:'));
    expect(l.path, endsWith('/usr/bin:/bin'));
  });

  test('versions sort numerically: v9 is older than v10', () {
    final l = resolve(
      'npx',
      files: {
        '$home/.nvm/versions/node/v9.0.0/bin/npx',
        '$home/.nvm/versions/node/v10.0.0/bin/npx',
      },
      dirs: {
        '$home/.nvm/versions/node': [
          '$home/.nvm/versions/node/v9.0.0',
          '$home/.nvm/versions/node/v10.0.0',
        ],
      },
    );
    expect(l.executable, contains('v10.0.0'));
  });

  test('~/.local/bin is searched (uv, pipx)', () {
    final l = resolve('uvx', files: {'$home/.local/bin/uvx'});
    expect(l.executable, '$home/.local/bin/uvx');
  });

  test('not found anywhere: unchanged, the spawn error says so', () {
    final l = resolve('nope');
    expect(l.executable, 'nope');
    expect(l.path, '/usr/bin:/bin');
  });

  test('macOS from the Finder: npx from Homebrew is found', () {
    final l = resolveMcpLaunch(
      'npx',
      env: {'PATH': '/usr/bin:/bin:/usr/sbin:/sbin', 'HOME': '/Users/u'},
      isExecutable: {'/opt/homebrew/bin/npx'}.contains,
      listDirs: (_) => const [],
      os: HostOs.macos,
    );
    expect(l.executable, '/opt/homebrew/bin/npx');
    expect(l.path, startsWith('/opt/homebrew/bin:'));
    expect(l.shell, isFalse);
  });

  test('Windows: npx is npx.cmd on Path, run through the shell', () {
    final l = resolveMcpLaunch(
      'npx',
      env: {
        'Path': r'C:\Windows\system32;C:\Program Files\nodejs',
        'USERPROFILE': r'C:\Users\u',
      },
      isExecutable: {r'C:\Program Files\nodejs\npx.cmd'}.contains,
      listDirs: (_) => const [],
      os: HostOs.windows,
    );
    expect(l.executable, r'C:\Program Files\nodejs\npx.cmd');
    expect(l.shell, isTrue);
    expect(l.path, r'C:\Windows\system32;C:\Program Files\nodejs');
  });

  test('Windows: uvx.exe starts by itself', () {
    final l = resolveMcpLaunch(
      'uvx',
      env: {'PATH': r'C:\Users\u\.local\bin', 'USERPROFILE': r'C:\Users\u'},
      isExecutable: {r'C:\Users\u\.local\bin\uvx.exe'}.contains,
      listDirs: (_) => const [],
      os: HostOs.windows,
    );
    expect(l.executable, r'C:\Users\u\.local\bin\uvx.exe');
    expect(l.shell, isFalse);
  });

  test('Windows: npm global folder off Path is searched, joined with ;', () {
    final l = resolveMcpLaunch(
      'npx',
      env: {
        'PATH': r'C:\Windows',
        'USERPROFILE': r'C:\Users\u',
        'APPDATA': r'C:\Users\u\AppData\Roaming',
      },
      isExecutable: {r'C:\Users\u\AppData\Roaming\npm\npx.cmd'}.contains,
      listDirs: (_) => const [],
      os: HostOs.windows,
    );
    expect(l.executable, r'C:\Users\u\AppData\Roaming\npm\npx.cmd');
    expect(l.path, r'C:\Users\u\AppData\Roaming\npm;C:\Windows');
    expect(l.shell, isTrue);
  });

  group('findMcpCommand: can uvx start here', () {
    bool find(HostOs os, Map<String, String> env, Set<String> files) =>
        findMcpCommand(
          'uvx',
          env: env,
          isExecutable: files.contains,
          listDirs: (_) => const [],
          os: os,
        );

    test('Linux and macOS: on PATH, or in the folders of uv', () {
      for (final (os, home) in [
        (HostOs.linux, '/home/u'),
        (HostOs.macos, '/Users/u'),
      ]) {
        final env = {'PATH': '/usr/bin:/bin', 'HOME': home};
        expect(find(os, env, {'/usr/bin/uvx'}), isTrue, reason: '$os');
        expect(find(os, env, {'$home/.local/bin/uvx'}), isTrue, reason: '$os');
        expect(find(os, env, {'/altrove/uvx'}), isFalse, reason: '$os');
      }
      expect(
        find(
          HostOs.macos,
          {'PATH': '/usr/bin:/bin', 'HOME': '/Users/u'},
          {'/opt/homebrew/bin/uvx'},
        ),
        isTrue,
        reason: 'Homebrew',
      );
    });

    test('Windows: with its extension, on Path or under the profile', () {
      const env = {'Path': r'C:\Windows', 'USERPROFILE': r'C:\Users\u'};
      expect(find(HostOs.windows, env, {r'C:\Windows\uvx.exe'}), isTrue);
      expect(
        find(HostOs.windows, env, {r'C:\Users\u\.local\bin\uvx.exe'}),
        isTrue,
      );
      expect(find(HostOs.windows, env, {r'C:\Windows\uvx'}), isFalse);
      expect(find(HostOs.windows, env, const {}), isFalse);
    });
  });
}
