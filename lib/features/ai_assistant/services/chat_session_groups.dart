import 'chat_sessions_store.dart';

/// Il gruppo di data di una conversazione nella cronologia della sidebar.
/// Dart puro: il giorno si confronta sul calendario, non sulle 24 ore, così
/// l'ora legale non sposta una chat di un giorno.
enum ChatBucket {
  /// Quelle che la persona ha fissato in cima, a qualunque data.
  pinned('Fissate'),
  today('Oggi'),
  yesterday('Ieri'),
  lastWeek('Ultimi 7 giorni'),
  lastMonth('Ultimi 30 giorni'),
  older('Più vecchie');

  final String label;

  const ChatBucket(this.label);

  /// Dove cade [when], visto da [now]. Un istante nel futuro (orologio
  /// storto) conta come oggi, mai come gruppo a parte.
  static ChatBucket of(DateTime when, DateTime now) {
    final days = _dayOf(now).difference(_dayOf(when)).inDays;
    if (days <= 0) return ChatBucket.today;
    if (days == 1) return ChatBucket.yesterday;
    if (days <= 7) return ChatBucket.lastWeek;
    if (days <= 30) return ChatBucket.lastMonth;
    return ChatBucket.older;
  }

  static DateTime _dayOf(DateTime t) => DateTime.utc(t.year, t.month, t.day);
}

/// Un gruppo della cronologia: il suo titolo e le conversazioni dentro, nello
/// stesso ordine in cui le ha ricevute (la più recente prima).
class ChatGroup {
  final ChatBucket bucket;
  final List<ChatSessionMeta> sessions;

  const ChatGroup(this.bucket, this.sessions);
}

/// Raggruppa [sessions] per data dell'ultimo uso, con le fissate prima di
/// tutte. Gruppi vuoti non compaiono.
List<ChatGroup> groupRecent(List<ChatSessionMeta> sessions, DateTime now) {
  final byBucket = <ChatBucket, List<ChatSessionMeta>>{};
  for (final s in sessions) {
    final bucket = s.pinned
        ? ChatBucket.pinned
        : ChatBucket.of(s.lastActivity, now);
    (byBucket[bucket] ??= []).add(s);
  }
  return [
    for (final bucket in ChatBucket.values)
      if (byBucket[bucket] case final list?) ChatGroup(bucket, list),
  ];
}
