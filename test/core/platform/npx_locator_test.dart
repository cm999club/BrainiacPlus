import 'package:brainiac_plus/core/platform/host_os_kind.dart';
import 'package:brainiac_plus/core/platform/npx_locator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the first npx on the PATH, skipping relative folders', () {
    final found = findNpx(
      os: HostOs.linux,
      pathEnv: 'bin::/a:/b',
      exists: {'bin/npx', '/b/npx'}.contains,
    );
    expect(found?.executable, '/b/npx');
    expect(found?.prefix, isEmpty);
  });

  test('Windows runs node with npx-cli.js, never the .cmd', () {
    const dir = r'C:\Program Files\nodejs';
    const cli = '$dir\\node_modules\\npm\\bin\\npx-cli.js';
    final found = findNpx(
      os: HostOs.windows,
      pathEnv: 'C:\\Windows;$dir',
      exists: {'$dir\\node.exe', '$dir\\npx.cmd', cli}.contains,
    );
    expect(found?.executable, '$dir\\node.exe');
    expect(found?.prefix, [cli]);
  });

  test('no Node, no npx', () {
    for (final os in HostOs.values) {
      expect(findNpx(os: os, pathEnv: '/a', exists: (_) => false), isNull);
    }
  });
}
