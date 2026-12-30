// The stdio binary is judged by the marker `brainiac-mcp scrub=N` in its own
// bytes, never by running it and never by a file next to it: a sidecar says
// what the running app knows, not what the compiled source does, and running
// a file of build/ would run what an agent may have put there. Review fixes
// round 3 (mcp-binary-stamp-not-bound-to-binary, regress-6,
// test-gap-mcp-version-flag, R3-15).
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_scrub_level.dart';
import 'package:brainiac_plus/features/connections/mcp_binary_stamp.dart';
import 'package:brainiac_plus/features/connections/mcp_client_recipe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('mcp_stamp'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// A stand-in binary: [before] bytes of junk, [marker], the junk after.
  String fake(String name, {String? marker, int before = 100}) {
    final f = File('${dir.path}/$name')
      ..writeAsBytesSync([
        ...List.filled(before, 0x07),
        if (marker != null) ...marker.codeUnits,
        ...List.filled(50, 0x00),
      ]);
    return f.path;
  }

  group('mcpBinaryIsCurrent: judged by the bytes, never by running it', () {
    test('the marker of the current level is current, with no file next to '
        'it', () async {
      final bin = fake('b', marker: 'brainiac-mcp scrub=$kMcpScrubLevel');
      expect(File('$bin.json').existsSync(), isFalse);
      expect(await mcpBinaryIsCurrent(bin), isTrue);
      expect(mcpScrubMarker, 'brainiac-mcp scrub=$kMcpScrubLevel');
    });

    // The scrubber round of 2026-11-24 changed what scrubOutgoing hides
    // (grep lines, NOME: valore, stray quotes, doubled names): a binary of
    // level 4, built before it, is stale. So did cks-2, cks-3 and cks-4
    // (2026-11-29): a level-6 binary is stale too.
    test('the level is 10, and 6 is stale', () async {
      expect(kMcpScrubLevel, 10);
      final bin = fake('six', marker: 'brainiac-mcp scrub=6');
      expect(await mcpBinaryIsCurrent(bin), isFalse);
    });

    test('a higher level is current, a lower one is stale', () async {
      expect(
        await mcpBinaryIsCurrent(
          fake('hi', marker: 'brainiac-mcp scrub=${kMcpScrubLevel + 1}'),
        ),
        isTrue,
      );
      expect(
        await mcpBinaryIsCurrent(
          fake('lo', marker: 'brainiac-mcp scrub=${kMcpScrubLevel - 1}'),
        ),
        isFalse,
      );
    });

    test('no marker is stale, whatever the file next to it says', () async {
      final bin = fake('old');
      File('$bin.json').writeAsStringSync('{"scrub": $kMcpScrubLevel}');
      expect(await readMcpBinaryScrubLevel(bin), isNull);
      expect(await mcpBinaryIsCurrent(bin), isFalse);
    });

    test('a missing file, a marker with no digits and a directory are '
        'stale', () async {
      expect(await mcpBinaryIsCurrent('${dir.path}/nope'), isFalse);
      expect(
        await mcpBinaryIsCurrent(fake('nan', marker: 'brainiac-mcp scrub=x')),
        isFalse,
      );
      expect(await mcpBinaryIsCurrent(dir.path), isFalse);
    });

    test('a marker that straddles the read chunks is found; the highest of '
        'several wins', () async {
      const chunk = 1 << 20;
      final marker = 'brainiac-mcp scrub=$kMcpScrubLevel';
      for (final shift in [-1, 0, 5, 12]) {
        final bin = fake(
          'edge$shift',
          marker: marker,
          before: chunk + shift - 8,
        );
        expect(scanMcpBinaryScrubLevel(bin), kMcpScrubLevel, reason: '$shift');
      }
      final f = File('${dir.path}/many')
        ..writeAsStringSync('brainiac-mcp scrub=2 ..brainiac-mcp scrub=12 x');
      expect(scanMcpBinaryScrubLevel(f.path), 12);
    });

    test('the file is never executed: a script that would leave a canary '
        'is only read', () async {
      final canary = File('${dir.path}/canary');
      final f = File('${dir.path}/script')
        ..writeAsStringSync(
          '#!/bin/sh\n# brainiac-mcp scrub=$kMcpScrubLevel\n'
          'touch ${canary.path}\n',
        );
      Process.runSync('chmod', ['755', f.path]);
      expect(await mcpBinaryIsCurrent(f.path), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(canary.existsSync(), isFalse);
    });

    test('a real compiled binary, when one is already built, is only '
        'scanned: its bytes are read, it is never run', () async {
      final real = File('build/brainiac-mcp');
      if (!real.existsSync()) {
        markTestSkipped('no build/brainiac-mcp: no slow build in the suite');
        return;
      }
      // The file is agent-writable: the gate must not execute it.
      final level = await readMcpBinaryScrubLevel(real.path);
      expect(level == null || level >= 1, isTrue);
    });

    test('a link to /dev/zero, a FIFO and a socket are stale, fast, and no '
        'isolate is left spinning', () async {
      final t = Stopwatch()..start();
      final zero = Link('${dir.path}/zero')..createSync('/dev/zero');
      expect(await mcpBinaryIsCurrent(zero.path), isFalse);
      final fifo = '${dir.path}/fifo';
      expect(Process.runSync('mkfifo', [fifo]).exitCode, 0);
      expect(await mcpBinaryIsCurrent(fifo), isFalse);
      final link = Link('${dir.path}/tofifo')..createSync(fifo);
      expect(await mcpBinaryIsCurrent(link.path), isFalse);
      expect(await mcpBinaryIsCurrent(dir.path), isFalse);
      expect(t.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('a file past the cap is stale even with the marker', () async {
      final bin = fake('big', marker: mcpScrubMarker);
      expect(await mcpBinaryIsCurrent(bin), isTrue);
      expect(await mcpBinaryIsCurrent(bin, maxBytes: 50), isFalse);
    });
  });

  test('the compile command is the plain one: no side file to trust', () {
    final cmd = mcpBinaryCompileCommand('/p');
    expect(
      cmd,
      'cd /p && dart compile exe tool/brainiac_mcp_server.dart '
      '-o build/brainiac-mcp',
    );
    expect(cmd, isNot(contains('.json')));
  });

  group('a stale binary is never put in a command', () {
    const bin = '/home/tizio/BrainiacPlus/build/brainiac-mcp';
    const gw = '/opt/bp/libexec/brainiac-gateway';

    List<McpClientRecipe> recipes({required bool current}) => mcpClientRecipes(
      binaryPath: bin,
      gatewayBinaryPath: gw,
      home: '/home/tizio',
      binaryCurrent: current,
      exists: (p) => p == gw || p == bin,
      onPath: (_) => true,
    );

    test('current: Claude Code takes it as fallback, Codex and Cursor as '
        'command', () {
      final all = recipes(current: true);
      expect(
        all.firstWhere((r) => r.name == 'Claude Code').snippet,
        contains("--fallback '$bin'"),
      );
      for (final n in ['Codex CLI', 'Cursor']) {
        expect(all.firstWhere((r) => r.name == n).snippet, contains(bin));
      }
    });

    test('stale: none of the three carries the binary', () {
      final all = recipes(current: false);
      expect(
        all.firstWhere((r) => r.name == 'Claude Code').snippet,
        isNot(contains('--fallback')),
      );
      for (final n in ['Codex CLI', 'Cursor']) {
        final r = all.firstWhere((r) => r.name == n);
        expect(r.snippet, isEmpty, reason: n);
        expect(r.snippet, isNot(contains(bin)), reason: n);
      }
    });
  });

  test('tool/brainiac_mcp_server.dart --version answers '
      '`brainiac-mcp scrub=<level>` on stdout', () async {
    final r = await Process.run('dart', [
      'tool/brainiac_mcp_server.dart',
      '--version',
    ]).timeout(const Duration(minutes: 3));
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect((r.stdout as String).trim(), mcpScrubMarker);
  }, timeout: const Timeout(Duration(minutes: 4)));
}
