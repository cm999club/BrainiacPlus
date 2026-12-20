import 'dart:io';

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
}
