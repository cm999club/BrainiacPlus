import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/platform/tool_locator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('macOS prefers Homebrew on Apple Silicon', () {
    final found = locateTool(
      'ffmpeg',
      os: HostOs.macos,
      exists: (p) => p == '/opt/homebrew/bin/ffmpeg' || p == '/usr/bin/ffmpeg',
    );
    expect(found, '/opt/homebrew/bin/ffmpeg');
  });

  test('macOS finds Intel Homebrew', () {
    expect(
      locateTool(
        'brew',
        os: HostOs.macos,
        exists: (p) => p == '/usr/local/bin/brew',
      ),
      '/usr/local/bin/brew',
    );
  });

  test('linux keeps /usr/bin first', () {
    expect(toolSearchDirs(HostOs.linux).first, '/usr/bin');
  });

  test('windows finds no tool rather than guessing', () {
    expect(toolSearchDirs(HostOs.windows), isEmpty);
    expect(locateTool('git', os: HostOs.windows, exists: (_) => true), isNull);
  });

  test('missing tool is null, never a guess', () {
    expect(locateTool('bwrap', os: HostOs.macos, exists: (_) => false), isNull);
  });

  test('a name with a slash is refused', () {
    expect(
      locateTool('../evil', os: HostOs.linux, exists: (_) => true),
      isNull,
    );
    expect(locateTool('', os: HostOs.linux, exists: (_) => true), isNull);
  });
}
