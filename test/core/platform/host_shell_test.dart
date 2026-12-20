import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/platform/host_shell.dart';
import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Linux and macOS: bash, as always', () {
    expect(hostShell(os: HostOs.linux).executable, 'bash');
    expect(hostShell(os: HostOs.macos).executable, 'bash');
  });

  test('Windows: the Bash of Git for Windows by its full path', () {
    final shell = hostShell(
      os: HostOs.windows,
      env: {'ProgramFiles': r'C:\Program Files'},
      exists: {r'C:\Program Files\Git\bin\bash.exe'}.contains,
    );
    expect(shell.executable, r'C:\Program Files\Git\bin\bash.exe');
  });

  test('Windows: a per-user Git install is found too', () {
    final shell = hostShell(
      os: HostOs.windows,
      env: {
        'ProgramFiles': r'C:\Program Files',
        'LOCALAPPDATA': r'C:\Users\u\AppData\Local',
      },
      exists: {r'C:\Users\u\AppData\Local\Programs\Git\bin\bash.exe'}.contains,
    );
    expect(
      shell.executable,
      r'C:\Users\u\AppData\Local\Programs\Git\bin\bash.exe',
    );
  });

  test('Windows without Git: no shell, never System32 bash (WSL), and the '
      'reason names the installer', () {
    final shell = hostShell(
      os: HostOs.windows,
      env: {'ProgramFiles': r'C:\Program Files', 'SystemRoot': r'C:\Windows'},
      exists: {r'C:\Windows\System32\bash.exe'}.contains,
    );
    expect(shell.available, isFalse);
    expect(shell.missingReason, contains('winget install --id Git.Git'));
  });

  test('a ShellService without a shell says why instead of failing', () async {
    final service = ShellService(
      shell: const HostShell.missing(kWindowsBashMissing),
    );
    final out = <String>[];
    final sub = service.outputStream.listen(out.add);
    expect(await service.executeCommand('ls'), isNull);
    final result = await service.executeSync('ls');
    expect(result.exitCode, 127);
    expect(result.stderr, contains('Git for Windows'));
    await Future<void>.delayed(Duration.zero);
    expect(out.join(), contains('Git for Windows'));
    await sub.cancel();
  });
}
