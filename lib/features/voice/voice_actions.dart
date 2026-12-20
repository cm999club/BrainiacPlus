/// The commands the voice can give in every section (P5 v2, Task 3; spec
/// 2026-11-05, D11): each screen that is on screen registers its own while
/// it lives, the shell registers the sections. A spoken sentence matches
/// one only when the sentence IS the command — «compila», «compila il
/// progetto per favore» — never a question about it or a negation.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/ambient_listening.dart' show normalizeForWake;

/// One thing the voice can do.
class VoiceAction {
  const VoiceAction({
    required this.id,
    required this.label,
    required this.phrases,
    required this.run,
    this.needsClick = false,
    this.blocked,
  });

  final String id;

  /// What a confirmation shows: «Fermare il progetto?».
  final String label;

  /// The sentences that ARE this command, in plain Italian; matched after
  /// [normalizeForWake] (no accents, no punctuation, lower case).
  final List<String> phrases;

  /// Does it; returns the sentence to say (empty: say nothing).
  final Future<String> Function() run;

  /// Destructive: asks for a click before it runs (D11).
  final bool needsClick;

  /// Why it cannot run now, read when spoken (a project already running,
  /// nothing to stop); null: it can. Checked before any click is asked.
  final String? Function()? blocked;
}

class VoiceActionMatch {
  const VoiceActionMatch(this.action, this.phrase);
  final VoiceAction action;
  final String phrase;
  String get id => action.id;
}

const _negations = {'non', 'mai', 'senza', 'evita'};

const _fillers = {
  'per',
  'favore',
  'grazie',
  'adesso',
  'ora',
  'subito',
  'ti',
  'prego',
  'mi',
  'puoi',
  'potresti',
  'dai',
  'ok',
};

/// The action [text] is, or null. Whole words only, at most two filler
/// words around the phrase; a negation anywhere cancels; the longest
/// phrase wins, and among equals the first action (the page on top).
VoiceActionMatch? matchVoiceAction(String text, List<VoiceAction> actions) {
  final words = normalizeForWake(
    text,
  ).split(' ').where((w) => w.isNotEmpty).toList();
  if (words.isEmpty || words.any(_negations.contains)) return null;
  VoiceActionMatch? best;
  var bestLength = -1;
  for (final action in actions) {
    for (final phrase in action.phrases) {
      final p = normalizeForWake(
        phrase,
      ).split(' ').where((w) => w.isNotEmpty).toList();
      if (p.isEmpty || p.length > words.length) continue;
      for (var i = 0; i + p.length <= words.length; i++) {
        var same = true;
        for (var k = 0; k < p.length; k++) {
          if (!_sameWord(words[i + k], p[k])) {
            same = false;
            break;
          }
        }
        if (!same) continue;
        final leftover = [
          ...words.sublist(0, i),
          ...words.sublist(i + p.length),
        ];
        if (leftover.every(_fillers.contains) && leftover.length <= 2) {
          if (p.length > bestLength) {
            best = VoiceActionMatch(action, phrase);
            bestLength = p.length;
          }
        }
        break;
      }
    }
  }
  return best;
}

/// Runs [action]: a blocked one says why; one that [VoiceAction.needsClick]
/// asks [confirm] first, and a no runs nothing and says nothing.
Future<String> runVoiceAction(
  VoiceAction action, {
  required Future<bool> Function(VoiceAction action) confirm,
}) async {
  final why = action.blocked?.call();
  if (why != null) return why;
  if (action.needsClick && !await confirm(action)) return '';
  return action.run();
}

/// Equal, or one edit apart when both words have 8 letters or more:
/// speech-to-text writes «victorcraft» for VectorCraft.
bool _sameWord(String heard, String expected) {
  if (heard == expected) return true;
  if (heard.length < 8 || expected.length < 8) return false;
  return _withinOneEdit(heard, expected);
}

bool _withinOneEdit(String a, String b) {
  if ((a.length - b.length).abs() > 1) return false;
  var i = 0;
  var j = 0;
  var edits = 0;
  while (i < a.length && j < b.length) {
    if (a[i] == b[j]) {
      i++;
      j++;
      continue;
    }
    if (++edits > 1) return false;
    if (a.length > b.length) {
      i++;
    } else if (a.length < b.length) {
      j++;
    } else {
      i++;
      j++;
    }
  }
  return edits + (a.length - i) + (b.length - j) <= 1;
}

/// Who registered which actions, the last registered first.
class VoiceActionRegistry
    extends StateNotifier<List<(Object, List<VoiceAction>)>> {
  VoiceActionRegistry() : super(const []);

  void register(Object owner, List<VoiceAction> actions) {
    if (!mounted) return;
    state = [
      (owner, actions),
      for (final e in state)
        if (!identical(e.$1, owner)) e,
    ];
  }

  /// After the app (or a test's container) is gone, a late page leaving has
  /// nothing to take out.
  void unregister(Object owner) {
    if (!mounted) return;
    state = [
      for (final e in state)
        if (!identical(e.$1, owner)) e,
    ];
  }

  /// Every action, the most recently registered owner (the page on top)
  /// first.
  List<VoiceAction> get all => [for (final e in state) ...e.$2];
}

final voiceActionRegistryProvider =
    StateNotifierProvider<
      VoiceActionRegistry,
      List<(Object, List<VoiceAction>)>
    >((ref) => VoiceActionRegistry());
