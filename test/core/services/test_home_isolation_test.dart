import 'dart:io';

import 'package:brainiac_plus/core/services/bookkeeping_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'while a test runs, the app home is a temp folder, not the real HOME',
    () {
      final home = appHomeDir();
      expect(home, isNotNull);
      expect(home, isNot(Platform.environment['HOME']));
      expect(
        home!,
        startsWith(Directory.systemTemp.resolveSymbolicLinksSync()),
      );
      expect(Directory(home).existsSync(), isTrue);
    },
  );
}
