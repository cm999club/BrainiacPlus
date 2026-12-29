// The Motore page on a real Windows PC (the windows-build workflow): the engine
// first, then its model, Qwen among Ollama's.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../features/settings/widgets/ai/engine_deck/engine_deck_test.dart'
    as deck;
import '../features/settings/widgets/ai/engine_deck/ollama_family_models_test.dart'
    as models;
import '../features/settings/widgets/ai/engine_install_action_test.dart'
    as install;
import '../features/settings/widgets/ai/windows_engine_section_test.dart'
    as section;

void main() => group('the engines on Windows', () {
  deck.main();
  models.main();
  install.main();
  section.main();
}, skip: !Platform.isWindows ? 'only on Windows' : false);
