import 'package:brainiac_plus/core/services/nullmotion/nullmotion_setup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('nodeMajor', () {
    test('reads the major version of node --version output', () {
      expect(NullMotionSetup.nodeMajor('v24.15.0\n'), 24);
      expect(NullMotionSetup.nodeMajor('v22.0.0'), 22);
    });

    test('no output, or junk, is unknown', () {
      expect(NullMotionSetup.nodeMajor(null), isNull);
      expect(NullMotionSetup.nodeMajor('node: not found'), isNull);
    });
  });

  group('missing', () {
    test('ready when repo, node 22+ and ffmpeg are there', () {
      expect(
        NullMotionSetup.missing(
          nodeVersion: 'v24.15.0',
          ffmpeg: true,
          repo: true,
        ),
        isEmpty,
      );
    });

    test('says what to install, in Italian, one line each', () {
      final gaps = NullMotionSetup.missing(
        nodeVersion: 'v20.11.0',
        ffmpeg: false,
        repo: false,
      );
      expect(gaps, hasLength(3));
      expect(gaps[0], contains('Node.js 22'));
      expect(gaps[0], contains('v20.11.0'));
      expect(gaps[1], contains('FFmpeg'));
      expect(gaps[2], contains('NullMotion'));
    });

    test('node missing entirely is reported as missing', () {
      final gaps = NullMotionSetup.missing(
        nodeVersion: null,
        ffmpeg: true,
        repo: true,
      );
      expect(gaps.single, contains('Node.js 22'));
    });
  });

  group('nodeCandidates', () {
    test('PATH first, then nvm newest first, then system prefixes', () {
      final candidates = NullMotionSetup.nodeCandidates(
        pathDirs: const ['/usr/bin', '/home/u/bin'],
        nvmVersions: const ['v20.11.0', 'v24.15.0', 'v22.9.1'],
        home: '/home/u',
      );
      expect(candidates, [
        '/usr/bin/node',
        '/home/u/bin/node',
        '/home/u/.nvm/versions/node/v24.15.0/bin/node',
        '/home/u/.nvm/versions/node/v22.9.1/bin/node',
        '/home/u/.nvm/versions/node/v20.11.0/bin/node',
        '/usr/local/bin/node',
      ]);
    });

    test('empty PATH entries are ignored, no nvm means no nvm entries', () {
      final candidates = NullMotionSetup.nodeCandidates(
        pathDirs: const ['', '/opt/node/bin'],
        nvmVersions: const [],
        home: '/home/u',
      );
      expect(candidates.first, '/opt/node/bin/node');
      expect(candidates.where((c) => c.contains('.nvm')), isEmpty);
    });

    test('versions compare by number, so v10 is newer than v9', () {
      final candidates = NullMotionSetup.nodeCandidates(
        pathDirs: const [],
        nvmVersions: const ['v9.11.2', 'v10.1.0'],
        home: '/h',
      );
      expect(candidates.first, '/h/.nvm/versions/node/v10.1.0/bin/node');
    });
  });

  test('the tool runs on loopback only, on its own port', () {
    final tool = NullMotionSetup(repoPath: '/x/NullMotion');
    expect(tool.url.host, '127.0.0.1');
    expect(tool.port, isNot(8080), reason: 'the backend owns 8080');
    expect(tool.environment['HOST'], '127.0.0.1');
    expect(tool.environment['PORT'], '${tool.port}');
    expect(tool.command, ['node', 'server.js']);
  });

  test('the browser note says MP4 export needs Chrome or Edge', () {
    expect(NullMotionSetup.browserNote, contains('Chrome'));
    expect(NullMotionSetup.browserNote, contains('Edge'));
  });
}
