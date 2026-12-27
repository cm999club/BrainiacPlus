import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/features/dashboard/console/project_packages.dart';
import 'package:brainiac_plus/features/dashboard/console/project_sdks.dart';
import 'package:brainiac_plus/features/dashboard/console/project_toolbox.dart';
import 'package:brainiac_plus/features/dashboard/console/version_range.dart';
import 'package:brainiac_plus/features/dashboard/services/project_runner.dart';
import 'package:brainiac_plus/features/terminal/services/command_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('version ranges', () {
    final cases = {
      ('22.4.0', '>=20'): true,
      ('18.0.0', '>=20'): false,
      ('20.19.1', '^20.19.0 || >=22.12.0'): true,
      ('21.0.0', '^20.19.0 || >=22.12.0'): false,
      ('3.14.0', '^3.14.0'): true,
      ('3.13.9', '>=3.14.0 <4.0.0'): false,
      ('0.3.1', '^0.2.0'): false,
      ('1.2.9', '~1.2.3'): true,
    };
    cases.forEach(
      (c, want) => expect(satisfies(c.$1, c.$2), want, reason: '$c'),
    );
    expect(satisfies('1.0.0', 'workspace:*'), isNull);
    expect(isNewer('10.0.0', '9.9.9'), isTrue);
    expect(isBigStep('2.0.0', '1.9.0'), isTrue);
    expect(isBigStep('1.9.1', '1.9.0'), isFalse);
  });

  group('commands of packages', () {
    // Only built and compared here: nothing in this group is ever run.
    test('nothing odd reaches the shell', () {
      for (final pm in PackageManager.values) {
        for (final bad in [
          'a; id',
          r'$(id)',
          '--global',
          'a b',
          '../x',
          '',
          '`id`',
        ]) {
          expect(
            PackageCommands(pm).change(PackageChange.add, bad),
            isNull,
            reason: '${pm.name}: $bad',
          );
        }
        expect(
          PackageCommands(pm).change(
            PackageChange.add,
            pm == PackageManager.go ? 'github.com/a/b' : 'abc',
            version: '1 && id',
          ),
          isNull,
        );
      }
    });

    test('none of ours is stopped by the guard', () {
      final all = <String>[
        for (final pm in PackageManager.values) ...[
          PackageCommands(pm).installAll,
          for (final c in PackageChange.values)
            PackageCommands(pm).change(
              c,
              pm == PackageManager.go ? 'github.com/a/b' : 'abc',
              version: c == PackageChange.update ? '2.0.0' : null,
            )!,
        ],
        for (final kind in ProjectKind.values)
          for (final q in quickCommands(kind, null, {
            'compose.yml',
            'manage.py',
          }, (_) => null))
            q.command,
        for (final os in HostOs.values)
          for (final id in ['node', 'flutter', 'cargo', 'uv', 'go', 'git'])
            for (final way in [
              installWay(id, os),
              updateWay(
                SdkStatus(SdkNeed(id, id), path: '/usr/bin/$id', version: '1'),
                os,
                home: '/home/x',
              ),
            ])
              if (way case SdkCommand(:final command)) command,
      ];
      for (final c in all) {
        expect(CommandGuard().assess(c).isDangerous, isFalse, reason: c);
      }
    });

    test('what a person types', () {
      expect(parsePackageInput(PackageManager.npm, ' @types/node@22 '), (
        name: '@types/node',
        version: '22',
      ));
      expect(parsePackageInput(PackageManager.npm, 'react'), (
        name: 'react',
        version: null,
      ));
      expect(parsePackageInput(PackageManager.npm, 'a b'), isNull);
    });

    test('requirements.txt keeps what is not ours', () {
      const text = '# web\nFastAPI==0.110.0  # pinned\nuvicorn>=0.2\n';
      expect(
        requirementsAfter(
          text,
          PackageChange.update,
          'fastapi',
          version: '0.120.0',
        ),
        '# web\nFastAPI==0.120.0  # pinned\nuvicorn>=0.2\n',
      );
      expect(
        requirementsAfter(text, PackageChange.remove, 'uvicorn'),
        '# web\nFastAPI==0.110.0  # pinned\n',
      );
      expect(
        requirementsAfter(text, PackageChange.add, 'httpx'),
        '${text}httpx\n',
      );
    });
  });

  group('a project on disk', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('console_inv'));
    tearDown(() => dir.deleteSync(recursive: true));
    void write(String path, String text) => File('${dir.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);

    test('npm: there, missing, and what it asks of Node', () async {
      write(
        'package.json',
        '{"engines":{"node":">=99"},"scripts":{"dev":"vite","lint":"eslint"},'
            '"dependencies":{"react":"^19.0.0","left":"1.0.0"},'
            '"devDependencies":{"vite":"^7.0.0"}}',
      );
      write('package-lock.json', '{}');
      write('node_modules/react/package.json', '{"version":"19.1.0"}');
      final box = ProjectToolbox();
      final r = await box.readPackages(dir.path);
      expect(r.manager, PackageManager.npm);
      final by = {for (final p in r.packages) p.name: p};
      expect(by['react']!.installed, '19.1.0');
      expect(by['left']!.missing, isTrue);
      expect(by['vite']!.dev, isTrue);
      expect(r.missing, 2);

      final node = (await box.readSdks(
        dir.path,
      )).firstWhere((s) => s.need.id == 'node');
      expect(node.need.range, '>=99');
      expect(node.missing || node.outOfRange, isTrue);

      final ready = quickCommands(
        ProjectKind.node,
        r.manager,
        ProjectToolbox.namesIn(dir.path),
        (f) => ProjectToolbox.readIn(dir.path, f),
      );
      expect([for (final q in ready) q.label], ['dev', 'lint', 'npm audit']);
    });

    test('pip without an environment makes one first', () async {
      write('requirements.txt', 'httpx==0.27.0\n');
      write('main.py', '');
      final r = await ProjectToolbox().readPackages(dir.path);
      expect(r.manager, PackageManager.pip);
      expect(r.needsVenv, isTrue);
      expect(r.installAll, contains('-m venv .venv && '));
    });

    test('«Avvia» uses the project\'s own Python', () {
      const run = 'cd /x && exec python3 main.py';
      expect(
        ProjectRunner.withProjectTools(dir.path, run, os: HostOs.linux),
        run,
      );
      write('.venv/bin/python', '');
      expect(
        ProjectRunner.withProjectTools(dir.path, run, os: HostOs.linux),
        "export PATH='${dir.path}/.venv/bin':\"\$PATH\" && $run",
      );
      // Asked again of its own answer («Installa e riavvia»): once is enough.
      final once = ProjectRunner.withProjectTools(
        dir.path,
        run,
        os: HostOs.linux,
      );
      expect(
        ProjectRunner.withProjectTools(dir.path, once, os: HostOs.linux),
        once,
      );
    });

    test('Windows: python, and folders Git Bash can read in PATH', () {
      expect(
        ProjectRunner.withProjectTools(
          dir.path,
          'exec python3 -m http.server; ./python3.sh',
          os: HostOs.windows,
        ),
        'exec python -m http.server; ./python3.sh',
      );
      expect(
        ProjectRunner.shellPath(r'C:\flutter\bin', HostOs.windows),
        '/c/flutter/bin',
      );
      expect(ProjectRunner.shellPath('/opt/x', HostOs.macos), '/opt/x');
    });
  });
}
