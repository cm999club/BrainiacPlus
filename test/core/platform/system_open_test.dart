import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/platform/system_open.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('macOS uses open', () {
    final (cmd, args) = systemOpenCommand(HostOs.macos, '/tmp/x');
    expect(cmd, 'open');
    expect(args, ['/tmp/x']);
  });

  test('linux uses xdg-open', () {
    final (cmd, args) = systemOpenCommand(
      HostOs.linux,
      'http://localhost:3000',
    );
    expect(cmd, 'xdg-open');
    expect(args, ['http://localhost:3000']);
  });

  test('windows uses explorer.exe, target as one argument', () {
    final (cmd, args) = systemOpenCommand(HostOs.windows, r'C:\Users\g\A & B');
    expect(cmd, 'explorer.exe');
    expect(args, [r'C:\Users\g\A & B']);
  });

  test('target with quote and space stays one argument', () {
    final (_, args) = systemOpenCommand(HostOs.macos, "/Users/g/L'app nuova");
    expect(args, ["/Users/g/L'app nuova"]);
  });
}
