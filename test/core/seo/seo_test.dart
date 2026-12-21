import 'dart:io';
import 'dart:math';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/seo/io/seo_machine.dart';
import 'package:brainiac_plus/core/seo/seo_catalog.dart';
import 'package:brainiac_plus/core/seo/seo_local.dart';
import 'package:brainiac_plus/core/seo/seo_services.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Records every call; answers with [answer].
class _FakeRunner implements ProcessRunner {
  _FakeRunner([this.answer]);

  final ProcessRunResult Function(String exe, List<String> args)? answer;
  final calls = <(String, List<String>)>[];

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async {
    calls.add((executable, args));
    if (executable == '/bin/chmod') {
      return Process.runSync(executable, args).exitCode == 0
          ? const ProcessRunResult.ok('')
          : const ProcessRunResult.failed('chmod');
    }
    return answer?.call(executable, args) ?? const ProcessRunResult.ok('');
  }
}

void main() {
  group('catalogue', () {
    test('the seven tools, each with its repo, licence and version', () {
      expect(kSeoTools.map((t) => t.id).toSet(), SeoToolId.values.toSet());
      for (final t in kSeoTools) {
        expect(t.repo, contains('/'));
        expect(t.licence, isNotEmpty);
        expect(t.version, isNot(contains('latest')));
        expect(t.port != null, t.kind == SeoToolKind.service);
      }
    });

    test('services only on the loopback, on ports nobody else uses', () {
      // 8000 DS4, 8080 llamacpp, 8081 qwen, 8017 Rizzo, 8888 SearXNG,
      // 2785/2790 OpenWA, 5678 n8n, 9465/9466 the app, 11434 Ollama.
      const taken = {
        8000,
        8080,
        8081,
        8017,
        8888,
        2785,
        2790,
        5678,
        9465,
        9466,
        11434,
      };
      final ports = kSeoTools.map((t) => t.port).whereType<int>().toList();
      expect(ports.toSet().length, ports.length);
      expect(ports.toSet().intersection(taken), isEmpty);
      for (final t in kSeoTools.where((t) => t.port != null)) {
        expect(t.localUrl!.host, '127.0.0.1');
      }
    });

    test('Crawl4AI carries its attribution sentence', () {
      expect(seoTool(SeoToolId.crawl4ai).attribution, kCrawl4aiAttribution);
      expect(kCrawl4aiAttribution, contains('UncleCode'));
    });
  });

  group('compose files', () {
    for (final id in kSeoServices) {
      test('${id.name}: header, pinned images, ports on 127.0.0.1', () {
        final compose = seoServiceFiles(id)['compose.yml']!;
        expect(compose.split('\n').first, kSeoGeneratedHeader);
        expect(compose, contains('name: ${seoComposeProject(id)}'));
        final images = RegExp(
          r'image: (\S+)',
        ).allMatches(compose).map((m) => m[1]!);
        expect(images, isNotEmpty);
        for (final img in images) {
          expect(img, contains(':'), reason: img);
          expect(img, isNot(endsWith(':latest')), reason: img);
        }
        final published = RegExp(
          r'^\s+- "([^"]+)"$',
          multiLine: true,
        ).allMatches(compose).map((m) => m[1]!).toList();
        expect(published, [
          '127.0.0.1:${seoTool(id).port}:'
              '${published.single.split(':').last}',
        ]);
        // Every secret the file asks for is one the .env gets.
        final asked = RegExp(
          r'(?<!\$)\$\{(\w+)\}',
        ).allMatches(compose).map((m) => m[1]!);
        final given = seoServiceSecrets(id, (n) => 'x' * n).keys;
        expect(given, containsAll(asked.toSet()));
      });
    }

    test('Plausible gets the four ClickHouse files its compose mounts', () {
      final files = seoServiceFiles(SeoToolId.plausible);
      final compose = files['compose.yml']!;
      for (final m in RegExp(
        r'\./(clickhouse/[\w-]+\.xml)',
      ).allMatches(compose)) {
        expect(files, contains(m[1]));
      }
      expect(files.length, 5);
    });

    test('secrets are hex, Plausible\'s at least 64 bytes', () {
      final r = Random(1);
      String hex(int n) => [
        for (var i = 0; i < n; i++)
          r.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ].join();
      for (final id in kSeoServices) {
        for (final v in seoServiceSecrets(id, hex).values) {
          expect(v, matches(RegExp(r'^[0-9a-f]+$')));
        }
      }
      expect(
        seoServiceSecrets(SeoToolId.plausible, hex)['SECRET_KEY_BASE']!.length,
        128,
      );
    });

    test('.env round trip and the login hint', () {
      final env = parseSeoEnv(seoEnvText({'PASSWORD': 'abc', 'SECRET': 'd'}));
      expect(env, {'PASSWORD': 'abc', 'SECRET': 'd'});
      expect(seoLoginHint(SeoToolId.serpbear, env), 'admin / abc');
      expect(seoLoginHint(SeoToolId.seonaut, env), isNull);
    });

    test('docker compose argv: our file, our project, nothing else', () {
      expect(seoUpArgs(SeoToolId.umami, '/h/c.yml'), [
        'compose',
        '-f',
        '/h/c.yml',
        '-p',
        'brainiac-seo-umami',
        'up',
        '-d',
      ]);
      expect(seoPsArgs(SeoToolId.umami, '/h/c.yml').last, 'json');
    });

    test('ps: lines or an array, running counted against expected', () {
      expect(parseSeoPs('', 2), SeoServiceState.absent);
      expect(
        parseSeoPs(
          '{"Name":"a","State":"running"}\n{"Name":"b","State":"running"}',
          2,
        ),
        SeoServiceState.running,
      );
      expect(
        parseSeoPs('{"State":"running"}\n{"State":"exited"}', 2),
        SeoServiceState.partial,
      );
      expect(
        parseSeoPs('[{"State":"exited"},{"State":"exited"}]', 2),
        SeoServiceState.stopped,
      );
    });
  });

  group('local tools', () {
    test('targets: http(s) with a host and no credentials', () {
      expect(seoTargetUrl('https://example.com/a'), isNotNull);
      expect(seoTargetUrl('ftp://example.com'), isNull);
      expect(seoTargetUrl('https://u:p@example.com'), isNull);
      expect(seoTargetUrl('file:///etc/passwd'), isNull);
      expect(seoTargetUrl('example.com'), isNull);
    });

    test('lychee 0.24.2 JSON, as the real binary printed it', () {
      final text = File(
        'test/core/seo/fixtures/lychee_0_24_2.json',
      ).readAsStringSync();
      final r = parseLycheeJson(text)!;
      expect(r.total, 2);
      expect(r.successful, 1);
      expect(r.errors, 1);
      expect(r.broken.single.url, 'https://httpbin.org/status/404');
      expect(r.broken.single.code, 404);
      expect(r.toText(), contains('404 Not Found'));
      expect(parseLycheeJson('not json'), isNull);
    });

    test('lychee argv ends the options before the target', () {
      final args = lycheeArgs('-rf');
      expect(args.indexOf('--'), args.length - 2);
    });

    test('Unlighthouse jsonSimple: scores as percents, worst first', () {
      final r = parseUnlighthouseJson(
        '[{"path":"/","score":0.91,"performance":0.8,"accessibility":1,'
        '"best-practices":0.96,"seo":0.92},{"path":"/blog","score":0.5}]',
      )!;
      expect(r.pages.first.path, '/blog');
      expect(r.pages.last.performance, 80);
      expect(r.pages.last.bestPractices, 96);
      expect(r.toText(), contains('/blog: 50'));
    });

    test('Unlighthouse argv pins the package', () {
      final args = unlighthouseArgs(Uri.parse('https://a.it'), '/tmp/x');
      expect(
        args,
        containsAllInOrder([
          '-y',
          '-p',
          'unlighthouse@0.20.0',
          'unlighthouse-ci',
        ]),
      );
    });

    test('page text is capped and says so', () {
      final long = 'a' * (kSeoPageTextCap + 10);
      expect(capPageText(long), contains('tagliato'));
      expect(capPageText('ciao'), 'ciao');
    });
  });

  group('SeoMachine', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('seo-home-'));
    tearDown(() => home.deleteSync(recursive: true));

    test(
      'installService writes compose + a 0600 .env, keeps secrets',
      () async {
        final m = SeoMachine(
          home: home.path,
          runner: _FakeRunner(),
          exists: (_) => false,
        );
        final r = await m.installService(SeoToolId.serpbear);
        expect(r.ok, isTrue, reason: r.message);
        expect(m.serviceInstalled(SeoToolId.serpbear), isTrue);
        final env = File(m.paths.envFile(SeoToolId.serpbear));
        expect(env.statSync().modeString(), 'rw-------');
        final first = m.serviceEnv(SeoToolId.serpbear)['PASSWORD'];
        expect(first, isNotNull);
        await m.installService(SeoToolId.serpbear);
        expect(m.serviceEnv(SeoToolId.serpbear)['PASSWORD'], first);
      },
    );

    test('a compose file the app did not write is left alone', () async {
      final m = SeoMachine(home: home.path, runner: _FakeRunner());
      final f = File(m.paths.composeFile(SeoToolId.umami))
        ..createSync(recursive: true)
        ..writeAsStringSync('services: {}\n');
      final r = await m.installService(SeoToolId.umami);
      expect(r.ok, isFalse);
      expect(f.readAsStringSync(), 'services: {}\n');
      expect(m.serviceInstalled(SeoToolId.umami), isFalse);
    });

    test('start runs docker compose on our file only', () async {
      final runner = _FakeRunner();
      final m = SeoMachine(
        home: home.path,
        runner: runner,
        exists: (f) => f == '/usr/bin/docker' || File(f).existsSync(),
      );
      expect((await m.startService(SeoToolId.seonaut)).ok, isFalse);
      await m.installService(SeoToolId.seonaut);
      final r = await m.startService(SeoToolId.seonaut);
      expect(r.ok, isTrue);
      final call = runner.calls.last;
      expect(call.$1, '/usr/bin/docker');
      expect(
        call.$2,
        seoUpArgs(SeoToolId.seonaut, m.paths.composeFile(SeoToolId.seonaut)),
      );
    });

    test(
      'lychee runs with fixed argv; exit 2 still gives the report',
      () async {
        final fixture = File(
          'test/core/seo/fixtures/lychee_0_24_2.json',
        ).readAsStringSync();
        final runner = _FakeRunner(
          (exe, args) =>
              ProcessRunResult(exitCode: 2, stdout: fixture, stderr: ''),
        );
        final m = SeoMachine(
          home: home.path,
          runner: runner,
          exists: (f) => f == SeoPaths(home.path).lychee,
        );
        final r = await m.checkLinks('https://example.com');
        expect(r.report?.errors, 1);
        expect(runner.calls.single.$2, lycheeArgs('https://example.com'));
        expect((await m.checkLinks('not a url')).report, isNull);
      },
    );

    test('lychee install refuses an archive with the wrong SHA-256', () async {
      final m = SeoMachine(
        home: home.path,
        runner: _FakeRunner(),
        exists: (f) => f == '/usr/bin/tar',
        download: (url, file) async => file.writeAsString('not lychee'),
      );
      final r = await m.installLychee();
      expect(r.ok, isFalse);
      expect(r.message, contains('SHA-256'));
      expect(File(m.paths.lychee).existsSync(), isFalse);
      expect(Directory(m.paths.downloads).listSync(), isEmpty);
    });

    test('npx is found on PATH; crawl4ai only in its own venv', () {
      final m = SeoMachine(
        home: home.path,
        runner: _FakeRunner(),
        pathEnv: '/x/bin:relative:/y/bin',
        exists: (f) => f == '/y/bin/npx' || f == 'relative/npx',
      );
      expect(m.npxPath, '/y/bin/npx');
      expect(m.localReady(SeoToolId.unlighthouse), isTrue);
      expect(m.localReady(SeoToolId.crawl4ai), isFalse);
      expect(p.isWithin(home.path, m.paths.crwl), isTrue);
    });
  });

  group('SeoMachine off Linux', () {
    test('Windows: npx runs as node.exe with npm\'s npx-cli.js, no shell', () {
      const dir = r'C:\Program Files\nodejs';
      final m = SeoMachine(
        home: r'C:\Users\u',
        runner: _FakeRunner(),
        os: HostOs.windows,
        env: const {},
        pathEnv:
            r'C:\Windows;'
            '$dir',
        exists: (f) =>
            f == '$dir\\node.exe' ||
            f == '$dir\\node_modules\\npm\\bin\\npx-cli.js',
      );
      final l = m.npxLaunch!;
      expect(l.executable, '$dir\\node.exe');
      expect(l.prefix, ['$dir\\node_modules\\npm\\bin\\npx-cli.js']);
      expect(m.localReady(SeoToolId.unlighthouse), isTrue);
    });

    test('Windows: a venv keeps its programs in Scripts, with .exe', () {
      const paths = SeoPaths('/h', windows: true);
      expect(paths.crwl, endsWith(p.join('Scripts', 'crwl.exe')));
      expect(paths.crawl4aiPython, endsWith(p.join('Scripts', 'python.exe')));
      expect(paths.lychee, endsWith('lychee.exe'));
      expect(const SeoPaths('/h').crwl, endsWith(p.join('bin', 'crwl')));
    });

    test('macOS: lychee from Homebrew, Python from Homebrew first', () async {
      final m = SeoMachine(
        home: '/Users/u',
        runner: _FakeRunner(),
        os: HostOs.macos,
        exists: (f) => f == '/opt/homebrew/bin/lychee',
      );
      expect(m.lycheePath, '/opt/homebrew/bin/lychee');
      final r = await m.installLychee();
      expect(r.ok, isFalse);
      expect(r.message, contains('brew install lychee'));
      final c = await m.installCrawl4ai();
      expect(c.message, contains('brew install python'));
    });

    test('Windows: the .env of a service is written without chmod', () async {
      final home = Directory.systemTemp.createTempSync('seo-win-');
      addTearDown(() => home.deleteSync(recursive: true));
      final runner = _FakeRunner();
      final m = SeoMachine(
        home: home.path,
        runner: runner,
        os: HostOs.windows,
        env: const {},
        exists: (_) => false,
      );
      final r = await m.installService(SeoToolId.umami);
      expect(r.ok, isTrue, reason: r.message);
      expect(runner.calls.where((c) => c.$1 == '/bin/chmod'), isEmpty);
    });
  });
}
