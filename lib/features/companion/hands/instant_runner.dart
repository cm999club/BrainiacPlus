import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'hands_client.dart';
import 'instant_commands.dart';

/// Runs what is said to the Core as an instant command when it is one
/// ([matchInstantCommand]): the hands act at once, no model is asked.
class InstantCommandRunner {
  InstantCommandRunner(this.hands, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final Hands hands;
  final DateTime Function() _now;
  LastScroll? _last;

  /// What the Core says it did, or null when [said] is not an instant
  /// command (or a browser key with no browser in front): then the words
  /// go on to the chat as before.
  Future<String?> tryRun(String said) async {
    final now = _now();
    final command = matchInstantCommand(said, last: _last, now: now);
    if (command == null) return null;
    try {
      if (command.browserOnly && !isBrowserApp(await _focusedApp())) {
        return null;
      }
      for (final step in command.steps) {
        await hands.call(step.op, step.args);
      }
    } on HandsError catch (e) {
      return 'Non ci riesco: $e';
    }
    final scroll = command.scroll;
    if (scroll != null) _last = scroll;
    return command.label;
  }

  Future<String?> _focusedApp() async {
    final answer = await hands.call('windows');
    final windows = answer['windows'];
    if (windows is! List) return null;
    for (final w in windows) {
      if (w is Map && w['focused'] == true) return '${w['app'] ?? ''}';
    }
    return null;
  }
}

final instantCommandRunnerProvider = Provider<InstantCommandRunner>(
  (ref) => InstantCommandRunner(ref.watch(handsClientProvider)),
);
