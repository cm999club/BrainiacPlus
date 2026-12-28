// The first run's voice kit, really downloaded and really used (about
// 650 MB in a throwaway home; no administrator, nothing of the machine's
// touched):
//
//   SETUP_LIVE=1 flutter test test/live/setup_voice_live_check_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/voice_kit_check.dart';

void main() {
  test(
    'the voice kit installs, speaks and understands',
    () async {
      final home = Directory.systemTemp.createTempSync('setup_live');
      addTearDown(() => home.deleteSync(recursive: true));
      await checkVoiceKit(home, fullModel: true);
    },
    skip: Platform.environment['SETUP_LIVE'] == '1' ? false : 'SETUP_LIVE=1',
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
