import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// One piece of work that is going on when the window is closed: a background
/// agent (queued or running) or the model answering the chat.
class RunningWorkItem {
  const RunningWorkItem({required this.label, required this.state});

  /// What it is, in the user's words (the first line of the request).
  final String label;

  /// «in corso», «in coda»: what it is doing now.
  final String state;

  /// The longest label shown: a request can be a paragraph.
  static const maxLabel = 60;

  /// First line of [text], trimmed and cut at [maxLabel] with an ellipsis.
  static String shorten(String text) {
    final line = text
        .split('\n')
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => '');
    if (line.isEmpty) return 'Compito senza titolo';
    return line.length <= maxLabel
        ? line
        : '${line.substring(0, maxLabel - 1)}…';
  }
}

/// What «Esci davvero» cut short: kept until the next launch, which says it
/// once. The agents' own records come back as «interrotto» after a restart;
/// this is what tells the user so without opening the panel.
class CloseReminder {
  const CloseReminder({required this.at, required this.labels});

  final DateTime at;
  final List<String> labels;

  Map<String, Object?> toJson() => {
    'at': at.toIso8601String(),
    'labels': labels,
  };

  /// Null for anything that is not a reminder this class wrote.
  static CloseReminder? fromJson(Object? json) {
    if (json is! Map) return null;
    final at = DateTime.tryParse('${json['at']}');
    final labels = json['labels'];
    if (at == null || labels is! List || labels.isEmpty) return null;
    return CloseReminder(at: at, labels: [for (final l in labels) '$l']);
  }

  /// The line the next launch shows: when it was closed, what was cut, where
  /// to go on from. At most three names; the rest is a count.
  String message(DateTime now) {
    final shown = labels.take(3).map((l) => '«$l»').join(', ');
    final more = labels.length > 3 ? ' e altri ${labels.length - 3}' : '';
    final what = labels.length == 1
        ? 'Un lavoro era in corso'
        : '${labels.length} lavori erano in corso';
    return '$what alla chiusura ${_when(now)} e si è interrotto: '
        '$shown$more. Si riprende dal pannello Agenti.';
  }

  String _when(DateTime now) {
    final hh = at.hour.toString().padLeft(2, '0');
    final mm = at.minute.toString().padLeft(2, '0');
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(at.year, at.month, at.day);
    final gap = today.difference(day).inDays;
    if (gap == 0) return 'di oggi (alle $hh:$mm)';
    if (gap == 1) return 'di ieri (alle $hh:$mm)';
    final dd = at.day.toString().padLeft(2, '0');
    final mo = at.month.toString().padLeft(2, '0');
    return 'del $dd/$mo (alle $hh:$mm)';
  }
}

/// Where the reminder waits between two launches.
abstract interface class CloseReminderStore {
  Future<void> save(CloseReminder reminder);

  /// The reminder, removed as it is read: a launch says it once.
  Future<CloseReminder?> take();
}

/// In the app's preferences. A store that cannot be reached (no plugin in a
/// test, a full disk) loses the reminder: it never stops the quit.
class PrefsCloseReminderStore implements CloseReminderStore {
  static const key = 'close_reminder.v1';

  @override
  Future<void> save(CloseReminder reminder) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(reminder.toJson()));
    } catch (_) {}
  }

  @override
  Future<CloseReminder?> take() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null) return null;
      await prefs.remove(key);
      return CloseReminder.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }
}
