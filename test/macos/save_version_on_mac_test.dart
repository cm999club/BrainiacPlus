// «Salva versione» on a real Mac (the macos-build workflow): the dialog,
// the real git that saves and stops following, .gitignore, and where a
// publish goes. The same tests as on Linux.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../core/git_history/ignore_file_test.dart' as ignore;
import '../core/git_history/save_and_update_test.dart' as save;
import '../core/services/github/github_destination_test.dart' as destination;
import '../features/dashboard/history/save_version_dialog_test.dart' as dialog;

void main() => group('saving a version on Mac', () {
  dialog.main();
  save.main();
  ignore.main();
  destination.main();
}, skip: !Platform.isMacOS ? 'only on Mac' : false);
