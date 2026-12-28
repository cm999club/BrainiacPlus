import 'dart:convert';

import 'package:brainiac_plus/core/app_update/app_update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('installKindOf', () {
    test('the .deb lives in /opt/brainiac-plus', () {
      expect(
        installKindOf(
          executable: '/opt/brainiac-plus/brainiac_plus',
          home: '/home/ada',
          linux: true,
        ),
        InstallKind.deb,
      );
    });

    test('install.sh of the .tar.gz puts it in ~/.local/opt', () {
      for (final home in ['/home/ada', '/home/ada/']) {
        expect(
          installKindOf(
            executable: '/home/ada/.local/opt/brainiac_plus/brainiac_plus',
            home: home,
            linux: true,
          ),
          InstallKind.userTarball,
        );
      }
    });

    test('a build from source updates by hand', () {
      expect(
        installKindOf(
          executable:
              '/home/ada/BrainiacPlus/build/linux/x64/release/bundle/'
              'brainiac_plus',
          home: '/home/ada',
          linux: true,
        ),
        InstallKind.manual,
      );
    });

    test('someone else\'s ~/.local/opt is not ours', () {
      expect(
        installKindOf(
          executable: '/home/bob/.local/opt/brainiac_plus/brainiac_plus',
          home: '/home/ada',
          linux: true,
        ),
        InstallKind.manual,
      );
    });

    test('macOS and Windows: by hand, whatever the path', () {
      expect(
        installKindOf(
          executable: '/opt/brainiac-plus/brainiac_plus',
          home: '/Users/ada',
          linux: false,
        ),
        InstallKind.manual,
      );
    });

    test('each self-updating kind names its release file', () {
      expect(InstallKind.deb.assetName, 'brainiac-plus_amd64.deb');
      expect(
        InstallKind.userTarball.assetName,
        'brainiac-plus-linux-x64.tar.gz',
      );
      expect(InstallKind.manual.assetName, isNull);
      expect(InstallKind.manual.selfUpdating, isFalse);
    });
  });

  group('releaseFromLocation', () {
    test('the absolute redirect of releases/latest', () {
      final r = releaseFromLocation(
        'https://github.com/cm999club/BrainiacPlus/releases/tag/v2.2.0-beta',
      );
      expect(r, const AppRelease('v2.2.0-beta'));
      expect(r!.version, '2.2.0-beta');
      expect(
        r.asset('SHA256SUMS').toString(),
        'https://github.com/cm999club/BrainiacPlus/releases/download/'
        'v2.2.0-beta/SHA256SUMS',
      );
      expect(
        r.page.toString(),
        'https://github.com/cm999club/BrainiacPlus/releases/tag/v2.2.0-beta',
      );
    });

    test('a relative one too', () {
      expect(
        releaseFromLocation('/cm999club/BrainiacPlus/releases/tag/2.3.1'),
        const AppRelease('2.3.1'),
      );
    });

    test('no release yet: GitHub sends to the releases list', () {
      expect(
        releaseFromLocation(
          'https://github.com/cm999club/BrainiacPlus/releases',
        ),
        isNull,
      );
    });

    test('another repository, another host, http, a strange tag: none', () {
      for (final l in [
        'https://github.com/someone/BrainiacPlus/releases/tag/v9.9.9',
        'https://evil.example/cm999club/BrainiacPlus/releases/tag/v9.9.9',
        'http://github.com/cm999club/BrainiacPlus/releases/tag/v9.9.9',
        'https://github.com/cm999club/BrainiacPlus/releases/tag/latest',
        'https://github.com/cm999club/BrainiacPlus/releases/tag/v9.9.9%20x',
        null,
        '',
      ]) {
        expect(releaseFromLocation(l), isNull, reason: '$l');
      }
    });
  });

  group('isNewerVersion', () {
    test('only the three numbers count', () {
      expect(isNewerVersion('2.2.0-beta', '2.1.0'), isTrue);
      expect(isNewerVersion('v2.1.1', '2.1.0'), isTrue);
      expect(isNewerVersion('3.0.0', '2.9.9'), isTrue);
      expect(isNewerVersion('2.1.0-beta', '2.1.0'), isFalse);
      expect(isNewerVersion('2.0.9', '2.1.0'), isFalse);
      expect(isNewerVersion('2.10.0', '2.9.0'), isTrue);
      expect(isNewerVersion('nonsense', '2.1.0'), isFalse);
    });
  });

  test('parseSha256Sums reads sha256sum, text and binary mode', () {
    final a = 'a' * 64;
    final b = 'B' * 64;
    expect(
      parseSha256Sums(
        '$a  brainiac-plus_amd64.deb\n$b *brainiac-plus-linux-x64.tar.gz\n'
        'garbage line\n',
      ),
      {
        'brainiac-plus_amd64.deb': a,
        'brainiac-plus-linux-x64.tar.gz': 'b' * 64,
      },
    );
  });

  test('busy phases are the three that work', () {
    expect(UpdatePhase.values.where((p) => p.busy), [
      UpdatePhase.downloading,
      UpdatePhase.verifying,
      UpdatePhase.installing,
    ]);
  });

  group('the beta channel', () {
    test('order: stable < next beta < newer beta < next stable', () {
      const order = [
        '2.2.0',
        '2.2.1-beta.9',
        '2.2.1-beta.57',
        '2.2.1',
        '2.3.0-beta.58',
        '2.3.0',
      ];
      for (var i = 0; i < order.length; i++) {
        for (var j = 0; j < order.length; j++) {
          expect(
            isNewerVersion(order[i], order[j]),
            i > j,
            reason: '${order[i]} > ${order[j]}',
          );
        }
      }
    });

    test('«2.1.0-beta» was a stable release, not a build of the channel', () {
      expect(betaNumber('v2.1.0-beta'), isNull);
      expect(betaNumber('v2.2.1-beta.57'), 57);
      expect(isNewerVersion('2.1.0', '2.1.0-beta'), isFalse);
    });

    String entry(String tag, {bool pre = true, bool draft = false}) =>
        '{"tag_name":"$tag","prerelease":$pre,"draft":$draft,'
        '"assets":[{"name":"a.deb"},{"name":"SHA256SUMS"}]}';

    test('the newest by version, whatever the order of the list', () {
      final json =
          '[${entry('v2.2.1-beta.9')},${entry('v2.2.1-beta.10')},'
          '${entry('v2.2.0', pre: false)}]';
      expect(newestOfReleaseList(json), const AppRelease('v2.2.1-beta.10'));
    });

    test('a newer stable wins over the last beta', () {
      final json = '[${entry('v2.2.1-beta.9')},${entry('v2.2.1', pre: false)}]';
      expect(newestOfReleaseList(json), const AppRelease('v2.2.1'));
    });

    test('drafts, other pre-releases, odd tags and half releases are out', () {
      final json =
          '[${entry('v9.0.0', draft: true)},${entry('v9.0.0-rc.1')},'
          '${entry('v9.0.0/../../x')},7,'
          '{"tag_name":"v9.0.0-beta.1","prerelease":true,"assets":[]},'
          '${entry('v2.2.1-beta.9')}]';
      expect(
        newestOfReleaseList(json, assetName: 'a.deb'),
        const AppRelease('v2.2.1-beta.9'),
      );
      expect(newestOfReleaseList('[]'), isNull);
      expect(() => newestOfReleaseList('{}'), throwsFormatException);
    });

    test('con la versione che gira porta le novità delle beta saltate', () {
      final json = jsonEncode([
        for (final (n, body) in [
          (9, '- vecchia'),
          (11, 'Testo\n\n**Cosa cambia**\n\n- quattro\n- tre'),
          (10, '- due\n- tre'),
        ])
          {
            'tag_name': 'v2.2.1-beta.$n',
            'prerelease': true,
            'body': body,
            'assets': [
              {'name': 'a.apk', 'size': 5},
              {'name': kSha256SumsAsset},
            ],
          },
      ]);
      final r = newestOfReleaseList(
        json,
        assetName: 'a.apk',
        since: '2.2.1-beta.9',
      )!;
      expect(r.tag, 'v2.2.1-beta.11');
      expect(r.changes, ['quattro', 'tre', 'due']);
      expect(r.downloadBytes, 5);
      expect(newestOfReleaseList(json)!.changes, isEmpty);
    });

    test('an unknown saved channel is stable', () {
      expect(UpdateChannel.fromName('beta'), UpdateChannel.beta);
      expect(UpdateChannel.fromName('nightly'), UpdateChannel.stable);
      expect(UpdateChannel.fromName(null), UpdateChannel.stable);
    });
  });
}
