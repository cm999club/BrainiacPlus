import 'dart:io';

import 'package:brainiac_plus/core/services/port_allocator.dart';
import 'package:brainiac_plus/core/services/project_kind.dart';
import 'package:brainiac_plus/core/services/project_manifest.dart';
import 'package:flutter_test/flutter_test.dart';

ProjectManifest _manifest(int port) => ProjectManifest(
  type: 'api',
  recipe: 'api.test',
  kind: ProjectKind.dart,
  port: port,
);

void main() {
  late Directory root;
  late String projA;
  late String projB;

  setUp(() {
    root = Directory.systemTemp.createTempSync('port_claims_');
    projA = '${root.path}/a';
    projB = '${root.path}/b';
    _manifest(5100).save(projA);
    _manifest(5150).save(projB);
  });

  tearDown(() => root.deleteSync(recursive: true));

  group('portsClaimedByOthers', () {
    test('a project never sees its own port as claimed by another', () {
      expect(portsClaimedByOthers(projectDirs: [projA, projB], ownDir: projB), {
        5100,
      });
      expect(portsClaimedByOthers(projectDirs: [projA, projB], ownDir: projA), {
        5150,
      });
    });

    test('the own database port is taken, the own http port is not', () {
      // Database stopped: its port is only in the manifest. The project may
      // not pick it as its http port, but keeps its own http port.
      ProjectManifest(
        type: 'api',
        recipe: 'api.test',
        kind: ProjectKind.dart,
        port: 5100,
        postgresPort: 5432,
      ).save(projA);
      expect(portsClaimedByOthers(projectDirs: [projA, projB], ownDir: projA), {
        5150,
        5432,
      });
    });

    test('a port saved by another project is seen at once', () {
      expect(portsClaimedByOthers(projectDirs: [projA, projB], ownDir: projB), {
        5100,
      });
      // Project A saves 5100 -> 5160 while the app runs: B must now see 5160
      // as claimed, and 5100 must be free again.
      _manifest(5160).save(projA);
      expect(portsClaimedByOthers(projectDirs: [projA, projB], ownDir: projB), {
        5160,
      });
    });

    group('server project without a manifest', () {
      late String vite;

      setUp(() {
        vite = '${root.path}/vite_app';
        Directory(vite).createSync();
        File('$vite/package.json').writeAsStringSync(
          '{"name":"v","devDependencies":{"vite":"7.0.0"},'
          '"scripts":{"dev":"vite"}}',
        );
      });

      test('its stable port counts as taken, for the others only', () {
        final stable = stablePortFor(vite);
        expect(
          portsClaimedByOthers(projectDirs: [projA, vite], ownDir: projA),
          {stable},
        );
        expect(portsClaimedByOthers(projectDirs: [projA, vite], ownDir: vite), {
          5100,
        });
      });

      test('a manifest takes over: only its declared ports count', () {
        _manifest(5177).save(vite);
        expect(
          portsClaimedByOthers(projectDirs: [projA, vite], ownDir: projA),
          {5177},
        );
      });

      test('a folder that is not a server claims nothing', () {
        final plain = '${root.path}/plain';
        Directory(plain).createSync();
        expect(portsInManifests([plain]), isEmpty);
      });
    });
  });
}
