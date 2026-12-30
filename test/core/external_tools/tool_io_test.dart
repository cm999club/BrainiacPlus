import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/external_tools/external_tools.dart';
import 'package:brainiac_plus/core/external_tools/io/tool_machine.dart';
import 'package:brainiac_plus/core/external_tools/io/tool_registry.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Runner implements ProcessRunner {
  _Runner({this.exitCode = 0});
  int exitCode;
  final calls = <List<String>>[];

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add([executable, ...args]);
    return ProcessRunResult(
      exitCode: exitCode,
      stdout: 'out',
      stderr: exitCode == 0 ? '' : 'no',
    );
  }
}

/// A `blood` that says it is [version].
class _Blood implements ProcessRunner {
  _Blood(this.version);
  final String version;
  final calls = <List<String>>[];

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add([executable, ...args]);
    return ProcessRunResult(
      exitCode: 0,
      stdout: 'blood $version (#de7e0ab5)\n',
      stderr: '',
    );
  }
}

void main() {
  group('the registries', () {
    test('are asked by package name only', () {
      expect(
        ToolRegistryClient.askUrl(
          const ToolSource(ToolRegistry.npm, '@playwright/mcp'),
        ).toString(),
        'https://registry.npmjs.org/@playwright%2Fmcp/latest',
      );
      expect(
        ToolRegistryClient.askUrl(
          const ToolSource(ToolRegistry.pypi, 'workspace-mcp'),
        ).toString(),
        'https://pypi.org/pypi/workspace-mcp/json',
      );
    });

    test('answers are read, and refused when they are not a version', () {
      expect(
        versionFromRegistry(ToolRegistry.npm, {'version': '1.2.3'}),
        '1.2.3',
      );
      expect(
        versionFromRegistry(ToolRegistry.npm, {
          'version': '1.2.3',
          'deprecated': 'use y',
        }),
        isNull,
      );
      expect(
        versionFromRegistry(ToolRegistry.npm, {'version': '1 --x'}),
        isNull,
      );
      expect(
        versionFromRegistry(ToolRegistry.pypi, {
          'info': {'version': '2.0', 'yanked': true},
        }),
        isNull,
      );
      expect(
        versionFromRegistry(ToolRegistry.crates, {
          'crate': {'max_stable_version': '1.9.0'},
        }),
        '1.9.0',
      );
      expect(versionFromRegistry(ToolRegistry.npm, 'x'), isNull);
    });

    test("GitHub's release tags, each project's way", () {
      String? of(String tag) => versionFromReleaseLocation(
        'o/r',
        'https://github.com/o/r/releases/tag/$tag',
      );
      expect(of('v3.5.1'), '3.5.1');
      expect(of('lychee-v0.24.2'), '0.24.2');
      expect(of('n8n%402.50.17'), '2.50.17');
      expect(of('nightly'), isNull);
      expect(
        versionFromReleaseLocation('o/r', 'https://evil.example/a/b/c/d/1.0'),
        isNull,
      );
      expect(versionFromReleaseLocation('o/r', null), isNull);
    });

    test('over HTTP: an answer, a refusal, a redirect not followed', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final agents = <String?>[];
      server.listen((r) async {
        agents.add(r.headers.value('user-agent'));
        if (r.uri.path.contains('good')) {
          r.response.write(jsonEncode({'version': '4.0.0'}));
        } else if (r.uri.path.contains('moved')) {
          r.response
            ..statusCode = 302
            ..headers.set('location', '/good/latest');
        } else {
          r.response.statusCode = 404;
        }
        await r.response.close();
      });
      await HttpOverrides.runZoned(() async {
        final c = ToolRegistryClient(
          route: (u) =>
              u.replace(scheme: 'http', host: '127.0.0.1', port: server.port),
        );
        Future<String?> ask(String n) =>
            c.latest(ToolSource(ToolRegistry.npm, n));
        expect(await ask('good'), '4.0.0');
        expect(await ask('moved'), isNull);
        expect(await ask('missing'), isNull);
        expect(agents.toSet(), {'BrainiacPlus'});
      }, createHttpClient: (c) => _RealHttp().createHttpClient(c));
    });
  });

  group('the machine', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('ext-tools'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('a venv version, in the layout of each system', () async {
      const m = ToolMachine();
      expect(await m.venvVersion('${dir.path}/none', 'x'), isNull);
      for (final (venv, site) in [
        ('unix', p.join('lib', 'python3.13', 'site-packages')),
        ('win', p.join('Lib', 'site-packages')),
      ]) {
        final v = p.join(dir.path, venv);
        Directory(
          p.join(v, site, 'crawl4ai-0.9.6.dist-info'),
        ).createSync(recursive: true);
        expect(await m.venvVersion(v, 'crawl4ai'), '0.9.6');
      }
    });

    test('pip gets fixed arguments, and never a strange version', () async {
      final r = _Runner();
      final m = ToolMachine(runner: r);
      final ok = await m.pipInstall('/v/python', [
        'lophius==1.1.0',
        'panel==1.9.6',
      ], after: '/v/setup');
      expect(ok.ok, isTrue);
      expect(r.calls.first.sublist(0, 5), [
        '/v/python',
        '-I',
        '-m',
        'pip',
        'install',
      ]);
      expect(r.calls.first.sublist(r.calls.first.length - 2), [
        'lophius==1.1.0',
        'panel==1.9.6',
      ]);
      expect(r.calls.last, ['/v/setup']);
      r.calls.clear();
      final bad = await m.pipInstall('/v/python', ['x==1.0 --evil']);
      expect(bad.ok, isFalse);
      expect(r.calls, isEmpty);
    });

    test('Blood adds the version, then uses it, and is asked', () async {
      final r = _Blood('0.0.29');
      final m = ToolMachine(runner: r);
      expect((await m.moveBlood('/b/blood', '0.0.29')).ok, isTrue);
      expect(r.calls, [
        ['/b/blood', 'toolchain', 'install', '0.0.29'],
        ['/b/blood', 'toolchain', 'default', '0.0.29'],
        ['/b/blood', '--version'],
      ]);
      // One that is not in ~/.blood does not follow.
      final elsewhere = await m.moveBlood('/b/blood', '0.0.30');
      expect(elsewhere.ok, isFalse);
      expect(elsewhere.message, contains('0.0.29'));
      r.calls.clear();
      expect((await m.moveBlood('/b/blood', '1.0 --evil')).ok, isFalse);
      expect(r.calls, isEmpty);
      final refused = _Runner(exitCode: 1);
      await ToolMachine(runner: refused).moveBlood('/b/blood', '0.0.29');
      expect(refused.calls, hasLength(1), reason: 'no switch without it');
    });

    test('an image moves only in a file of the app', () async {
      final f = File(p.join(dir.path, 'n8n.yml'));
      Future<ToolOutcome> move(_Runner r) => ToolMachine(runner: r).moveImage(
        docker: '/usr/bin/docker',
        path: f.path,
        header: '# OURS',
        from: 'n8nio/n8n:1.0@sha256:a',
        image: 'n8nio/n8n:2.0@sha256:b',
      );
      const text = '# OURS\n    image: n8nio/n8n:1.0@sha256:a\n# mia nota\n';

      f.writeAsStringSync('# mio\n    image: n8nio/n8n:1.0@sha256:a\n');
      final theirs = _Runner();
      expect((await move(theirs)).ok, isFalse);
      expect(theirs.calls, isEmpty);

      f.writeAsStringSync(text);
      final ok = _Runner();
      expect((await move(ok)).ok, isTrue);
      expect(f.readAsStringSync(), contains('n8n:2.0@sha256:b'));
      expect(f.readAsStringSync(), contains('# mia nota'));
      expect(ok.calls.single.skip(1), ['compose', '-f', f.path, 'up', '-d']);

      f.writeAsStringSync(text);
      expect((await move(_Runner(exitCode: 1))).ok, isFalse);
      expect(f.readAsStringSync(), text, reason: 'the old file comes back');
      expect(dir.listSync(), hasLength(1), reason: 'no temporary left');
    });
  });
}

class _RealHttp extends HttpOverrides {}
