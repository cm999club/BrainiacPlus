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
}
