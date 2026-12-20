import 'dart:async';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/services/bookkeeping_io.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every test file runs with an empty temporary app home while its tests
/// run: no test reads the real `~/.brainiac` (gateway tokens, age key)
/// through [appHomeDir].
///
/// The home is set in `setUpAll` and removed in `tearDownAll`, both
/// registered before the file's own tests: [testMain] only declares the
/// tests, the runner executes them afterwards. A test that needs a home of
/// its own sets one in `setUp` and restores the previous value (this
/// config's home) in `tearDown`.
///
/// The system language that [appL10nProvider] follows is Italian too: the
/// test machine says en_US, and the default language is the system's.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  late Directory home;
  late String? Function() previous;
  late List<Locale> Function() previousLocales;
  setUpAll(() {
    previousLocales = readSystemLocales;
    readSystemLocales = () => const [Locale('it', 'IT')];
    home = Directory.systemTemp.createTempSync('brainiac_test_home');
    previous = appHomeDir;
    appHomeDir = () => home.path;
  });
  tearDownAll(() {
    readSystemLocales = previousLocales;
    appHomeDir = previous;
    try {
      home.deleteSync(recursive: true);
    } on FileSystemException {
      // Already gone: nothing to clean.
    }
  });
  await testMain();
}
