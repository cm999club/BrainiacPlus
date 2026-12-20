import 'package:brainiac_plus/core/platform/user_home.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('HOME wins when it is set', () {
    expect(
      userHomeFrom({'HOME': '/home/u', 'USERPROFILE': r'C:\Users\u'}),
      '/home/u',
    );
  });

  test('Windows has no HOME: USERPROFILE is the home folder', () {
    expect(userHomeFrom({'USERPROFILE': r'C:\Users\u'}), r'C:\Users\u');
    expect(
      userHomeFrom({'HOME': '', 'USERPROFILE': r'C:\Users\u'}),
      r'C:\Users\u',
    );
  });

  test('neither set: null, never a guess', () {
    expect(userHomeFrom({}), isNull);
  });

  test('PATH is split on ; on Windows and : elsewhere', () {
    expect(splitPathList('/usr/bin::/bin', windows: false), [
      '/usr/bin',
      '/bin',
    ]);
    expect(
      splitPathList(r'C:\Windows;C:\Program Files\nodejs;', windows: true),
      [r'C:\Windows', r'C:\Program Files\nodejs'],
    );
  });

  test('the PATH variable keeps the name it has (Windows: Path)', () {
    expect(pathVariableName({'Path': 'x'}), 'Path');
    expect(pathVariableName({'PATH': 'x'}), 'PATH');
    expect(pathVariableName({}), 'PATH');
  });
}
