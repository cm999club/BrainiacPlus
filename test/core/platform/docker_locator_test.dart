import 'package:brainiac_plus/core/platform/docker_locator.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Linux keeps the two system places', () {
    expect(dockerCandidates(os: HostOs.linux, env: const {}), [
      '/usr/bin/docker',
      '/usr/local/bin/docker',
    ]);
  });

  test('macOS: Docker Desktop link, Homebrew, and the app itself', () {
    final c = dockerCandidates(os: HostOs.macos, env: const {});
    expect(c, contains('/usr/local/bin/docker'));
    expect(c, contains('/opt/homebrew/bin/docker'));
    expect(
      c,
      contains('/Applications/Docker.app/Contents/Resources/bin/docker'),
    );
    expect(c, isNot(contains('/usr/bin/docker')));
  });

  test('Windows: Docker Desktop under Program Files, once', () {
    expect(
      dockerCandidates(
        os: HostOs.windows,
        env: const {
          'ProgramFiles': r'C:\Program Files',
          'ProgramW6432': r'C:\Program Files',
        },
      ),
      [r'C:\Program Files\Docker\Docker\resources\bin\docker.exe'],
    );
    expect(dockerCandidates(os: HostOs.windows, env: const {}), isEmpty);
  });

  test('never a folder of the person', () {
    for (final os in HostOs.values) {
      for (final p in dockerCandidates(
        os: os,
        env: const {'HOME': '/home/x', 'USERPROFILE': r'C:\Users\x'},
      )) {
        expect(p, isNot(contains('/home/x')));
        expect(p, isNot(contains(r'C:\Users')));
      }
    }
  });
}
