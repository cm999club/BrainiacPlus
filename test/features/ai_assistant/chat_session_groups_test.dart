import 'package:brainiac_plus/features/ai_assistant/services/chat_session_groups.dart';
import 'package:brainiac_plus/features/ai_assistant/services/chat_sessions_store.dart';
import 'package:flutter_test/flutter_test.dart';

ChatSessionMeta _session(String id, DateTime lastActivity) => ChatSessionMeta(
  id: id,
  title: 'chat $id',
  createdAt: lastActivity.subtract(const Duration(days: 1)),
  updatedAt: lastActivity,
);

void main() {
  // Venerdì 13 novembre 2026, 15:00 locali.
  final now = DateTime(2026, 11, 13, 15);

  group('bucketOf', () {
    test('today, yesterday, the last 7 days, the last 30, then older', () {
      expect(ChatBucket.of(DateTime(2026, 11, 13, 9), now), ChatBucket.today);
      expect(
        ChatBucket.of(DateTime(2026, 11, 12, 23, 59), now),
        ChatBucket.yesterday,
      );
      expect(ChatBucket.of(DateTime(2026, 11, 7), now), ChatBucket.lastWeek);
      expect(ChatBucket.of(DateTime(2026, 10, 20), now), ChatBucket.lastMonth);
      expect(ChatBucket.of(DateTime(2026, 3, 1), now), ChatBucket.older);
    });

    test('a timestamp in the future is today, not a bucket of its own', () {
      expect(ChatBucket.of(DateTime(2026, 11, 20), now), ChatBucket.today);
    });

    test('the labels are Italian and read in the list', () {
      expect(ChatBucket.today.label, 'Oggi');
      expect(ChatBucket.yesterday.label, 'Ieri');
      expect(ChatBucket.lastWeek.label, 'Ultimi 7 giorni');
      expect(ChatBucket.lastMonth.label, 'Ultimi 30 giorni');
      expect(ChatBucket.older.label, 'Più vecchie');
    });
  });

  group('groupRecent', () {
    test('keeps the recency order inside each group, empty groups dropped', () {
      final groups = groupRecent([
        _session('a', DateTime(2026, 11, 13, 14)),
        _session('b', DateTime(2026, 11, 12, 10)),
        _session('c', DateTime(2026, 11, 13, 9)),
        _session('d', DateTime(2026, 3, 1)),
      ], now);
      expect(groups.map((g) => g.bucket), [
        ChatBucket.today,
        ChatBucket.yesterday,
        ChatBucket.older,
      ]);
      expect(groups.first.sessions.map((s) => s.id), ['a', 'c']);
      expect(groups.last.sessions.map((s) => s.id), ['d']);
    });

    test('a pinned conversation sits in «Fissate», first, whatever its '
        'date', () {
      final groups = groupRecent([
        _session('a', DateTime(2026, 11, 13, 14)),
        _session('old', DateTime(2026, 3, 1)).copyWith(pinned: true),
        _session('b', DateTime(2026, 11, 13, 9)),
      ], now);
      expect(groups.map((g) => g.bucket), [
        ChatBucket.pinned,
        ChatBucket.today,
      ]);
      expect(groups.first.sessions.map((s) => s.id), ['old']);
      expect(ChatBucket.pinned.label, 'Fissate');
    });

    test('no conversations, no groups', () {
      expect(groupRecent(const [], now), isEmpty);
    });
  });
}
