// The Kit and its lens on a real Windows (the windows-build workflow):
// what it reads from the project, its glass, the tabs taken out.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../features/dashboard/project_kit_card_test.dart' as card;
import '../features/dashboard/project_kit_provider_test.dart' as status;

void main() => group('the Kit on Windows', () {
  card.main();
  status.main();
}, skip: !Platform.isWindows ? 'only on Windows' : false);
