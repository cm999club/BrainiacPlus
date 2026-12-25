// The login to Google's servers on a real macOS machine (the macos-build
// workflow): the loopback return and the token file. Skipped elsewhere.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/google_login_check.dart';

void main() {
  test('the person logs in to Colab and the login is saved', () async {
    final home = Directory.systemTemp.createTempSync('ggl_mac');
    try {
      await checkGoogleLogin(home);
    } finally {
      home.deleteSync(recursive: true);
    }
  }, skip: !Platform.isMacOS ? 'only on macOS' : false);
}
