import 'dart:io';

import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/features/dashboard/controllers/storage_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs [cmd] in a real bash from [cwd]. udisksctl and lsblk are shadowed
/// by shell functions: the arguments still expand exactly as they would,
/// but no disk is touched.
Future<ProcessResult> _bash(String cmd, Directory cwd) => Process.run('bash', [
  '-c',
  'udisksctl() { :; }; lsblk() { :; }; $cmd',
], workingDirectory: cwd.path);

void main() {
  test(r'a mount point or device named with $(…) never runs it — proven '
      'through a real bash, on every command of the disk screen', () async {
    final root = Directory.systemTemp.createTempSync('storage_inject');
    addTearDown(() => root.deleteSync(recursive: true));
    final marker = File('${root.path}/PWNED');
    // A USB stick label the person who formatted it chose. No slash in
    // the payload: it writes next to the shell's working directory.
    final mount = Directory('${root.path}/media\$(touch PWNED)')..createSync();
    Directory('${mount.path}/foto').createSync();
    const device = r'/dev/sdb1$(touch PWNED)';

    final du = await _bash(duTopDirsCommand(mount.path), root);
    await _bash(ejectCommand(device), root);
    await _bash(lsblkCommand(device), root);

    expect(marker.existsSync(), isFalse);
    // And du still measured the real folder, odd name and all.
    final dirs = '${du.stdout}'
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .map(DirectoryInfo.fromDuLine)
        .map((d) => d.path);
    expect(dirs, contains('${mount.path}/foto'));
  });

  test('eject powers off only after a clean unmount', () {
    expect(
      ejectCommand('/dev/sdb1'),
      "udisksctl unmount -b '/dev/sdb1' && "
      "udisksctl power-off -b '/dev/sdb1'",
    );
  });

  test('on a Mac the disk screen uses BSD df, du and diskutil', () {
    expect(dfMountsCommand(os: HostOs.macos), isNot(contains('--output')));
    expect(dfMountsCommand(os: HostOs.linux), contains('--output'));
    expect(duTopDirsCommand('/Volumes/X', os: HostOs.macos), contains('-d 1'));
    expect(
      duTopDirsCommand('/Volumes/X', os: HostOs.macos),
      isNot(contains('--max-depth')),
    );
    expect(
      ejectCommand(r'/dev/disk4s1$(x)', os: HostOs.macos),
      r"diskutil eject '/dev/disk4s1$(x)'",
    );
    expect(ejectCommand('/dev/sdb1', os: HostOs.linux), contains('udisksctl'));
  });

  test('a Mac\'s df -Pk lines become the data volume and the external '
      'disks, counted once', () {
    const out = '''
/dev/disk3s1s1 239362496 11200000 120000000     9% /
/dev/disk3s6   239362496    20480 120000000     1% /System/Volumes/VM
/dev/disk3s5   239362496 104857600 120000000   47% /System/Volumes/Data
/dev/disk4s1   1953125000 976562500 976562500  50% /Volumes/Disco di Anna
''';
    final mounts = parseDfMounts(out, os: HostOs.macos);
    expect(mounts.map((m) => m.mountPoint), [
      '/System/Volumes/Data',
      '/Volumes/Disco di Anna',
    ]);
    expect(mounts.first.usedInGB, closeTo(100, 0.1));
    expect(mounts.first.percentage, 47);
    expect(mounts.last.isRemovable, isTrue);
    expect(mounts.first.isRemovable, isFalse);
  });

  test('on Windows only the header of Git Bash\'s df is dropped', () {
    final cmd = dfMountsCommand(os: HostOs.windows);
    expect(cmd, contains('tail -n +2'));
    expect(cmd, isNot(contains('/dev/')));
  });
}
