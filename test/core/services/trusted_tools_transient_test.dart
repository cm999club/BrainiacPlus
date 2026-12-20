import 'dart:io';

import 'package:brainiac_plus/core/services/trusted_tools.dart';
import 'package:flutter_test/flutter_test.dart';

/// Its own file: [trustedTool]'s answers are remembered per process, and
/// this test needs a question nobody asked before.
void main() {
  tearDown(() => debugRootOnlyRunSync = null);

  test('a stat that does not start is not remembered as «not root\'s»', () {
    if (FileSystemEntity.typeSync('/usr/bin/true') ==
        FileSystemEntityType.notFound) {
      return markTestSkipped('no /usr/bin/true here');
    }
    var calls = 0;
    debugRootOnlyRunSync = (exe, args) {
      calls++;
      throw ProcessException(exe, args, 'Resource temporarily unavailable', 11);
    };
    expect(trustedTool('true', dirs: ['/usr/bin']), isNull);
    expect(trustedTool('true', dirs: ['/usr/bin']), isNull);
    expect(calls, 2, reason: 'asked again, not cached');
    debugRootOnlyRunSync = null;
    expect(trustedTool('true', dirs: ['/usr/bin']), '/usr/bin/true');
  });

  test('a real answer is remembered', () {
    var calls = 0;
    debugRootOnlyRunSync = (exe, args) {
      calls++;
      return Process.runSync(exe, args);
    };
    trustedTool('env', dirs: ['/usr/bin']);
    trustedTool('env', dirs: ['/usr/bin']);
    expect(calls, 1);
  });
}
