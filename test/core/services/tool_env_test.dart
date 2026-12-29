import 'package:brainiac_plus/core/platform/host_os.dart';
import 'dart:io';

import 'package:brainiac_plus/core/services/tool_env.dart';
import 'package:brainiac_plus/core/services/toolchain_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('toolenv'));
  tearDown(() => home.deleteSync(recursive: true));

  File bin(String path) {
    final f = File('${home.path}/$path')..createSync(recursive: true);
    Process.runSync('chmod', ['+x', f.path]);
    return f;
  }

  group('toolDirs', () {
    test('finds the per-user installs a GUI session PATH lacks', () {
      bin('.nvm/versions/node/v20.11.0/bin/node');
      bin('.nvm/versions/node/v24.15.0/bin/node');
      bin('go/bin/go');
      bin('flutter/bin/flutter');
      bin('.bun/bin/bun');
      final dirs = toolDirs(env: {'HOME': home.path, 'PATH': '/usr/bin'});
      expect(dirs, contains('${home.path}/.nvm/versions/node/v24.15.0/bin'));
      expect(
        dirs,
        isNot(contains('${home.path}/.nvm/versions/node/v20.11.0/bin')),
      );
      expect(dirs, contains('${home.path}/go/bin'));
      expect(dirs, contains('${home.path}/flutter/bin'));
      expect(dirs, contains('${home.path}/.bun/bin'));
    });

    test('an nvm default pinned to a version wins over the newest', () {
      bin('.nvm/versions/node/v20.11.0/bin/node');
      bin('.nvm/versions/node/v24.15.0/bin/node');
      File('${home.path}/.nvm/alias/default')
        ..createSync(recursive: true)
        ..writeAsStringSync('v20.11.0\n');
      final dirs = toolDirs(env: {'HOME': home.path, 'PATH': '/usr/bin'});
      expect(dirs, contains('${home.path}/.nvm/versions/node/v20.11.0/bin'));
      expect(
        dirs,
        isNot(contains('${home.path}/.nvm/versions/node/v24.15.0/bin')),
      );
    });

    test('folders that do not exist are not added', () {
      expect(toolDirs(env: {'HOME': home.path, 'PATH': '/usr/bin'}), isEmpty);
    });
  });

  test('toolEnv appends what PATH lacks, keeping the user order first', () {
    bin('go/bin/go');
    final env = toolEnv(
      jdkCandidates: const [],
      base: {'HOME': home.path, 'PATH': '/usr/bin:${home.path}/go/bin'},
    );
    expect(env['PATH'], '/usr/bin:${home.path}/go/bin');
    bin('.bun/bin/bun');
    final env2 = toolEnv(
      jdkCandidates: const [],
      base: {'HOME': home.path, 'PATH': '/usr/bin'},
    );
    expect(env2['PATH'], startsWith('/usr/bin:'));
    expect(env2['PATH'], contains('${home.path}/.bun/bin'));
  });

  test('toolPathPrefix exports the extra folders for a shell command', () {
    bin('go/bin/go');
    final prefix = toolPathPrefix(
      jdkCandidates: const [],
      env: {'HOME': home.path, 'PATH': '/usr/bin'},
    );
    expect(prefix, 'export PATH="\$PATH:${home.path}/go/bin" && ');
    expect(
      toolPathPrefix(
        jdkCandidates: const [],
        env: {'HOME': home.path, 'PATH': '/usr/bin'},
      ),
      isNotEmpty,
    );
  });

  group('ToolchainProbe', () {
    ToolchainProbe probe({Map<String, String>? versions}) => ToolchainProbe(
      jdkCandidates: const [],
      env: {'HOME': home.path, 'PATH': '${home.path}/bin'},
      runVersion: (exe, args) async => versions?[exe.split('/').last],
    );

    test('found, missing', () async {
      bin('bin/go');
      final p = probe();
      expect((await p.check('go')).state, ToolState.ok);
      final rust = await p.check('cargo');
      expect(rust.state, ToolState.missing);
      expect(rust.installHint, contains('rustup.rs'));
    });

    test('a minimum version is checked only when asked', () async {
      bin('bin/node');
      final p = probe(versions: {'node': 'v18.19.0'});
      expect((await p.check('node')).state, ToolState.ok);
      final old = await p.check('node', min: '22.12');
      expect(old.state, ToolState.tooOld);
      expect(old.found, '18.19.0');
      final ok = await probe(
        versions: {'node': 'v24.15.0'},
      ).check('node', min: '22.12');
      expect(ok.state, ToolState.ok);
    });

    test('an unreadable version is not «too old»', () async {
      bin('bin/node');
      final r = await probe(
        versions: {'node': 'garbage'},
      ).check('node', min: '22');
      expect(r.state, ToolState.ok);
    });

    test('versions compare numerically', () {
      expect(compareVersions('1.10.0', '1.9.9'), greaterThan(0));
      expect(compareVersions('22.12', '22.12.0'), 0);
      expect(compareVersions('3.12', '3.13'), lessThan(0));
    });
  });

  group('Java', () {
    // Not /usr/bin: a machine with a JDK has a java there.
    late String noJava;
    setUp(() => noJava = '${home.path}/no-java');

    test('without java on PATH, Android Studio\'s JDK becomes JAVA_HOME and '
        'its bin joins PATH — «Avvia» on a Spring project said «java: '
        'command not found»', () {
      final jbr = '${home.path}/android-studio/jbr';
      bin('android-studio/jbr/bin/java');

      final env = toolEnv(
        base: {'HOME': home.path, 'PATH': noJava},
        jdkCandidates: [jbr],
      );

      expect(env['JAVA_HOME'], jbr);
      expect(env['PATH'], endsWith(':$jbr/bin'));
      expect(
        toolPathPrefix(
          env: {'HOME': home.path, 'PATH': noJava},
          jdkCandidates: [jbr],
        ),
        contains('export JAVA_HOME="$jbr"'),
      );
    });

    test('a JAVA_HOME the user set is never replaced', () {
      bin('android-studio/jbr/bin/java');
      final env = toolEnv(
        base: {'HOME': home.path, 'PATH': '/usr/bin', 'JAVA_HOME': '/opt/jdk'},
        jdkCandidates: ['${home.path}/android-studio/jbr'],
      );
      expect(env['JAVA_HOME'], '/opt/jdk');
    });

    test('a java already on PATH is left alone', () {
      bin('jdk/bin/java');
      bin('android-studio/jbr/bin/java');
      final env = toolEnv(
        base: {'HOME': home.path, 'PATH': '/usr/bin:${home.path}/jdk/bin'},
        jdkCandidates: ['${home.path}/android-studio/jbr'],
      );
      expect(env.containsKey('JAVA_HOME'), isFalse);
      expect(env['PATH'], '/usr/bin:${home.path}/jdk/bin');
    });

    test('the probe then finds java', () {
      bin('android-studio/jbr/bin/java');
      final probe = ToolchainProbe(
        env: {'HOME': home.path, 'PATH': noJava},
        jdkCandidates: ['${home.path}/android-studio/jbr'],
      );
      expect(probe.which('java'), '${home.path}/android-studio/jbr/bin/java');
    });
  });

  test('macOS: Homebrew folders join the tool folders (Finder PATH)', () {
    final dirs = toolDirs(
      env: {'HOME': '/nonexistent-home', 'PATH': '/usr/bin:/bin'},
      os: HostOs.macos,
    );
    // /usr/local/bin exists on the machine that runs the tests;
    // /opt/homebrew/bin only on an Apple Silicon Mac.
    expect(dirs, contains('/usr/local/bin'));
  });

  group('Windows', () {
    const env = {
      'USERPROFILE': r'C:\Users\u',
      'LocalAppData': r'C:\Users\u\AppData\Local',
      'ProgramFiles': r'C:\Program Files',
      'Path': r'C:\Windows;C:\PROGRAM FILES\nodejs',
    };

    test('no folder that is not there, and no unix one', () {
      expect(toolDirs(env: env, os: HostOs.windows), isEmpty);
    });

    test('what winget installed after the app opened is found', () {
      final there = {
        r'C:\Users\u\AppData\Local\Microsoft\WinGet\Links',
        r'C:\Program Files\nodejs',
        r'C:\Program Files\Go\bin',
      };
      final result = toolEnv(
        base: env,
        jdkCandidates: const [],
        os: HostOs.windows,
        isDirectory: there.contains,
      );
      // Same name of the variable, `;` between folders, none twice.
      expect(result.containsKey('PATH'), isFalse);
      expect(
        result['Path'],
        r'C:\Windows;C:\PROGRAM FILES\nodejs;'
        r'C:\Users\u\AppData\Local\Microsoft\WinGet\Links;'
        r'C:\Program Files\Go\bin',
      );
    });
  });
}
