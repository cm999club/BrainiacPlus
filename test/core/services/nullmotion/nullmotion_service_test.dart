import 'dart:io';

import 'package:brainiac_plus/core/services/nullmotion/nullmotion_service.dart';
import 'package:brainiac_plus/core/services/nullmotion/nullmotion_setup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tools;
  late String repo;

  setUp(() {
    tools = Directory.systemTemp.createTempSync('nullmotion_tools');
    repo = '${tools.path}/NullMotion';
    Directory(repo).createSync();
    File('$repo/package.json').writeAsStringSync('{}');
  });
  tearDown(() => tools.deleteSync(recursive: true));

  Future<String?> probeOk(String exe, List<String> args) async {
    if (exe == 'node') return 'v24.15.0\n';
    if (exe == 'ffmpeg') return 'ffmpeg version 8.0.1';
    return null;
  }

  Future<List<String>> bareNode() async => const ['node'];

  test('ready when node 22+, ffmpeg and the repo are all there', () async {
    final service = NullMotionService(
      repoPath: repo,
      probe: probeOk,
      nodeCandidates: bareNode,
    );
    expect(await service.missing(), isEmpty);
    expect(await service.isReady(), isTrue);
  });

  test('a repo without package.json is not NullMotion', () async {
    File('$repo/package.json').deleteSync();
    final service = NullMotionService(
      repoPath: repo,
      probe: probeOk,
      nodeCandidates: bareNode,
    );
    final gaps = await service.missing();
    expect(gaps.single, contains('NullMotion'));
  });

  test('a missing tool is reported, the probe never throws', () async {
    final service = NullMotionService(
      repoPath: repo,
      probe: (exe, args) async => throw const ProcessException('x', []),
      nodeCandidates: bareNode,
    );
    final gaps = await service.missing();
    expect(gaps, hasLength(2), reason: 'node and ffmpeg; the repo is there');
    expect(gaps.first, contains('Node.js 22'));
    expect(gaps.last, contains('FFmpeg'));
  });

  test('start refuses while something is missing, and runs nothing', () async {
    var started = false;
    final service = NullMotionService(
      repoPath: repo,
      probe: (exe, args) async => exe == 'node' ? 'v18.0.0' : null,
      nodeCandidates: bareNode,
      start: (setup) async {
        started = true;
        throw StateError('must not start');
      },
    );
    final result = await service.start();
    expect(result, isA<NullMotionRefused>());
    expect((result as NullMotionRefused).reasons, isNotEmpty);
    expect(started, isFalse);
  });

  test('start, when ready, runs the loopback command in the repo', () async {
    NullMotionSetup? seen;
    final service = NullMotionService(
      repoPath: repo,
      probe: probeOk,
      nodeCandidates: bareNode,
      start: (setup) async {
        seen = setup;
        return NullMotionRunning(setup.url);
      },
    );
    final result = await service.start();
    expect(result, isA<NullMotionRunning>());
    expect(seen!.repoPath, repo);
    expect(seen!.url.host, '127.0.0.1');
  });

  test('node outside the app PATH is found in a later candidate', () async {
    // Il caso dell'app avviata dal desktop: `node` nudo non c'è, ma nvm sì.
    const nvmNode = '/home/u/.nvm/versions/node/v24.15.0/bin/node';
    final service = NullMotionService(
      repoPath: repo,
      probe: (exe, args) async {
        if (exe == nvmNode) return 'v24.15.0';
        if (exe == 'ffmpeg') return 'ffmpeg version 8.0.1';
        return null;
      },
      nodeCandidates: () async => const ['node', nvmNode],
    );
    expect(await service.missing(), isEmpty);
  });

  test('start runs the node that was found, not the bare name', () async {
    const nvmNode = '/home/u/.nvm/versions/node/v24.15.0/bin/node';
    NullMotionSetup? seen;
    final service = NullMotionService(
      repoPath: repo,
      probe: (exe, args) async {
        if (exe == nvmNode) return 'v24.15.0';
        if (exe == 'ffmpeg') return 'ffmpeg version 8.0.1';
        return null;
      },
      nodeCandidates: () async => const ['node', nvmNode],
      start: (setup) async {
        seen = setup;
        return NullMotionRunning(setup.url);
      },
    );
    await service.start();
    expect(seen!.node, nvmNode);
    expect(seen!.command.first, nvmNode);
  });

  test('an old node is skipped for a newer one further down', () async {
    final service = NullMotionService(
      repoPath: repo,
      probe: (exe, args) async {
        if (exe == '/old/node') return 'v20.11.0';
        if (exe == '/new/node') return 'v22.9.1';
        if (exe == 'ffmpeg') return 'ffmpeg version 8.0.1';
        return null;
      },
      nodeCandidates: () async => const ['/old/node', '/new/node'],
    );
    expect(await service.missing(), isEmpty);
  });

  test('when only an old node exists, the gap names its version', () async {
    final service = NullMotionService(
      repoPath: repo,
      probe: (exe, args) async {
        if (exe == '/old/node') return 'v20.11.0';
        if (exe == 'ffmpeg') return 'ffmpeg version 8.0.1';
        return null;
      },
      nodeCandidates: () async => const ['/old/node'],
    );
    final gaps = await service.missing();
    expect(gaps.single, contains('trovato: v20.11.0'));
  });
}
