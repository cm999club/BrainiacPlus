import 'package:brainiac_plus/core/external_tools/external_tools.dart';
import 'package:brainiac_plus/core/local_services/service_kit.dart';
import 'package:flutter_test/flutter_test.dart';

ExternalTool _tool({
  ToolChange change = ToolChange.mcpServer,
  String? ours = '1.2.0',
  String? inUse = '1.2.0',
  bool present = true,
  bool floating = false,
  String? previous,
}) => ExternalTool(
  id: 't',
  name: 't',
  change: change,
  ours: ours,
  inUse: inUse,
  present: present,
  floating: floating,
  previous: previous,
);

void main() {
  group('versions', () {
    test('are ordered number by number, a pre-release before its release', () {
      final sorted = [
        '0.9.9',
        '1.0.0-alpha.2',
        '1.0.0-beta.2',
        '1.0.0-beta.11',
        '1.0.0rc1',
        '1.0.0',
        '1.0.0.post1',
        '1.0.1',
        'v1.10.0',
        '2026.11.27',
      ];
      for (var i = 0; i < sorted.length; i++) {
        for (var j = 0; j < sorted.length; j++) {
          expect(
            compareToolVersions(sorted[i], sorted[j]).sign,
            (i - j).sign,
            reason: '${sorted[i]} / ${sorted[j]}',
          );
        }
      }
      expect(compareToolVersions('v1.2', '1.2.0'), 0);
      expect(compareToolVersions('1.2.0+build7', '1.2.0'), 0);
    });

    test('only a version is a version: it goes into an argument', () {
      for (final v in [
        '1.0.0',
        'v3.2.2',
        '1.0.0-rc.1',
        '2026.12.20-7338ddb46',
      ]) {
        expect(isToolVersion(v), isTrue, reason: v);
      }
      for (final v in [
        '',
        'latest',
        '-1',
        '1.0 --index-url x',
        '1.0/../x',
        '1..0',
        '^1.0.0',
        '1.0;rm',
        '1.0.0\n',
        '1' * 65,
      ]) {
        expect(isToolVersion(v), isFalse, reason: v);
      }
    });

    test('a hostile long string is judged at once', () {
      final watch = Stopwatch()..start();
      expect(isToolVersion('${'1a' * 31}!'), isFalse);
      expect(watch.elapsedMilliseconds, lessThan(200));
    });
  });

  group('the package in the arguments', () {
    LaunchedPackage? of(String c, List<String> a) => launchedPackage(c, a);

    test('npx, scoped, with flags of the server after it', () {
      final args = ['-y', '@playwright/mcp@0.0.83', '--headless'];
      final f = of('npx', args)!;
      expect(f.source, const ToolSource(ToolRegistry.npm, '@playwright/mcp'));
      expect(f.version, '0.0.83');
      expect(f.at('0.0.88', args), [
        '-y',
        '@playwright/mcp@0.0.88',
        '--headless',
      ]);
    });

    test('uvx, with extras, --from and --python', () {
      expect(of('uvx', ['a-b==1.0'])!.version, '1.0');
      expect(of('uvx', ['a-b@1.0'])!.at('2.0', ['a-b@1.0']), ['a-b@2.0']);
      final args = ['--python', '3.12', '--from', 'pkg[x]==1.0', 'run'];
      final f = of('uvx', args)!;
      expect(f.source.name, 'pkg');
      expect(f.at('1.1', args)[3], 'pkg[x]==1.1');
    });

    test('Windows and full paths of the launcher', () {
      expect(of(r'C:\Program Files\nodejs\npx.cmd', ['x@1.0'])!.version, '1.0');
      expect(of('/opt/homebrew/bin/uvx', ['x==1.0'])!.version, '1.0');
    });

    test('no version, or one that moves, is floating', () {
      expect(of('npx', ['-y', 'x'])!.version, isNull);
      expect(of('npx', ['-y', 'x@latest'])!.version, isNull);
      expect(of('npx', ['-y', 'x@^1.0.0'])!.version, isNull);
      expect(of('npx', ['x@latest'])!.at('1.0', ['x@latest']), ['x@1.0']);
      expect(of('uvx', ['x'])!.at('1.0', ['x']), ['x==1.0']);
    });

    test('what the rule cannot read is left alone', () {
      expect(of('node', ['server.js']), isNull);
      expect(of('npx', ['--registry', 'https://x', 'y@1.0']), isNull);
      expect(of('npx', ['github:owner/x']), isNull);
      expect(of('npx', ['./local']), isNull);
      expect(of('uvx', ['--from', 'git+https://h/x@abc', 'x']), isNull);
      expect(of('npx', ['-y']), isNull);
    });
  });

  group('standing and moves', () {
    test('at our version: only a newer one is offered, as untried', () {
      expect(standingOf(_tool()), ToolStanding.ours);
      final m = movesOf(_tool(), '1.3.0');
      expect((m.toOurs, m.toLatest, m.back), (null, '1.3.0', null));
      expect(movesOf(_tool(), '1.2.0').none, isTrue);
      expect(movesOf(_tool(), null).none, isTrue);
      expect(movesOf(_tool(), '1.1.0').none, isTrue);
    });

    test('past our version: the way back is always there', () {
      final t = _tool(inUse: '1.3.0');
      expect(standingOf(t), ToolStanding.ahead);
      expect(movesOf(t, null).toOurs, '1.2.0');
      expect(movesOf(t, '1.4.0').toLatest, '1.4.0');
    });

    test('behind our version: ours first', () {
      final t = _tool(inUse: '1.0.0');
      expect(standingOf(t), ToolStanding.behind);
      expect(movesOf(t, '1.2.0').toOurs, '1.2.0');
      expect(movesOf(t, '1.2.0').toLatest, isNull);
    });

    test('a Docker service only goes up to our version', () {
      final up = movesOf(
        _tool(change: ToolChange.image, inUse: '1.0.0'),
        '9.0.0',
      );
      expect((up.toOurs, up.toLatest), ('1.2.0', null));
      expect(
        movesOf(_tool(change: ToolChange.image, inUse: '2.0.0'), '9.0').none,
        isTrue,
      );
      // An image tagged by commit.
      final commit = _tool(
        change: ToolChange.image,
        ours: 'main-a67387f',
        inUse: 'main-0000000',
      );
      expect(movesOf(commit, null).toOurs, 'main-a67387f');
    });

    test('what the app depends on, and what is outside it, never move', () {
      for (final c in [ToolChange.app, ToolChange.outside]) {
        expect(movesOf(_tool(change: c, inUse: '1.0.0'), '9.0').none, isTrue);
      }
    });

    test("the person's own server: the newest, and back to the last one", () {
      final t = _tool(ours: null, inUse: '2.0.0', previous: '1.0.0');
      expect(standingOf(t), ToolStanding.own);
      final m = movesOf(t, '3.0.0');
      expect((m.back, m.toLatest), ('1.0.0', '3.0.0'));
    });

    test('a server without a version can be fixed', () {
      final t = _tool(inUse: null, floating: true);
      final m = movesOf(t, '1.3.0');
      expect((m.toOurs, m.toLatest), ('1.2.0', '1.3.0'));
    });

    test('absent or unreadable: nothing to press', () {
      expect(movesOf(_tool(present: false, inUse: null), '9.0').none, isTrue);
      expect(movesOf(_tool(inUse: null), '9.0').none, isTrue);
    });

    test('what the registry says must be a version', () {
      expect(movesOf(_tool(), '9.0 --evil').none, isTrue);
    });
  });

  group('reading the machine', () {
    test('pip folders, whatever the case and the dashes', () {
      expect(
        distInfoVersion([
          'crawl4ai',
          'Heretic_LLM-2.1.0.dist-info',
          'crawl4ai-0.9.6.dist-info',
        ], 'heretic-llm'),
        '2.1.0',
      );
      expect(distInfoVersion(['a_b-1.0.dist-info'], 'a'), isNull);
    });

    test("cargo's list", () {
      const text = '''
[v1]
"blender-mcp-rs 1.9.0 (registry+https://github.com/rust-lang/crates.io-index)" = ["blender-mcp-rs"]
''';
      expect(cargoInstalledVersion(text, 'blender-mcp-rs'), '1.9.0');
      expect(cargoInstalledVersion(text, 'mcp-rs'), isNull);
    });

    test('the images of the compose files the app writes', () {
      for (final (service, repository) in [
        (KitService.searxng, 'searxng/searxng'),
        (KitService.n8n, 'n8nio/n8n'),
      ]) {
        final text = kitFiles(service)[kitComposeName(service)]!;
        final found = composeImage(text, repository)!;
        expect(found.line, contains('@sha256:'));
        expect(isToolVersion(found.tag), isTrue);
      }
      expect(composeImage('image: other/n8n:1', 'n8nio/n8n'), isNull);
    });
  });
}
