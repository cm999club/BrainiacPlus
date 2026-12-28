// The Kit and its lens on a real Mac (the macos-build workflow):
// what it reads from the project, its glass, the tabs taken out,
// and what one does inside its panels.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../features/ai_assistant/kit_panels_gestures_test.dart' as gestures;
import '../features/dashboard/project_kit_card_test.dart' as card;
import '../features/dashboard/project_kit_provider_test.dart' as status;

void main() => group('the Kit on a Mac', () {
  card.main();
  status.main();
  gestures.main();
}, skip: !Platform.isMacOS ? 'only on a Mac' : false);
