// Windows has no HOME: every reader of the home folder goes through
// userHomeDir()/userHomeFrom() (lib/core/platform/user_home.dart), which
// falls back to USERPROFILE. A new `Platform.environment['HOME']` in lib/
// would put ~/.brainiac at the root of the drive on Windows.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test("lib/ reads the home folder only through user_home.dart", () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      if (f.path.endsWith('core/platform/user_home.dart')) continue;
      if (f.readAsStringSync().contains("Platform.environment['HOME']")) {
        offenders.add(f.path);
      }
    }
    expect(offenders, isEmpty);
  });
}
