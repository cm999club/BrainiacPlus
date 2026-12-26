import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/system_trash.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const env = {'SystemRoot': r'C:\Windows'};

  test('Linux: gio, the path as one argument', () {
    final way = trashCommands(
      HostOs.linux,
      '/tmp/a b',
      environment: const {},
    ).single;
    expect(way.exe, 'gio');
    expect(way.args, ['trash', '/tmp/a b']);
  });

  test('macOS: the system trash first, then the Finder', () {
    final ways = trashCommands(HostOs.macos, '/tmp/x', environment: const {});
    expect(ways.map((w) => w.exe), ['/usr/bin/trash', '/usr/bin/osascript']);
    expect(ways.first.args, ['/tmp/x']);
  });

  test('where the arguments are a script, the path is never part of it', () {
    const nasty = r'/tmp/"; rm -rf ~; $(x)';
    final windows = trashCommands(
      HostOs.windows,
      nasty,
      environment: env,
    ).single;
    expect(windows.args.join(' '), isNot(contains('rm -rf')));
    expect(windows.env, {'BP_TRASH_PATH': nasty});

    final finder = trashCommands(
      HostOs.macos,
      nasty,
      environment: const {},
    ).last;
    expect(finder.args.last, nasty);
    final script = finder.args.sublist(0, finder.args.length - 1);
    expect(script.join(' '), isNot(contains('rm -rf')));
    // Every other argument is «-e»: what follows the script is the path.
    expect([
      for (var i = 0; i < script.length; i += 2) script[i],
    ], everyElement('-e'));
    expect(script.length.isEven, isTrue);
  });

  test('Windows: PowerShell from the system folder, to the Recycle Bin', () {
    final way = trashCommands(
      HostOs.windows,
      r'C:\p\x',
      environment: env,
    ).single;
    expect(way.exe.toLowerCase(), startsWith(r'c:\windows'));
    expect(way.exe.toLowerCase(), endsWith('powershell.exe'));
    expect(way.args.last, contains('SendToRecycleBin'));
  });

  test('no way on this system: false, and nothing is touched', () async {
    expect(await moveToSystemTrash('/tmp/x', os: HostOs.other), isFalse);
  });
}
