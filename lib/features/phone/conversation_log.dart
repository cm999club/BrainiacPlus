/// One line of the phone-side conversation with the Core.
class ConversationEntry {
  /// True when the Core said it; false when it is what the Core heard you
  /// say.
  final bool fromCore;
  final String text;

  const ConversationEntry({required this.fromCore, required this.text});
}

/// The conversation as the phone saw it, oldest first.
///
/// Pure and bounded: the screen appends what arrives on the socket and the
/// log keeps at most [cap] entries, dropping the oldest. Un log illimitato
/// su un telefono lasciato in ascolto per ore sarebbe una perdita di memoria
/// travestita da cronologia.
class ConversationLog {
  final int cap;
  final List<ConversationEntry> _entries = [];

  ConversationLog({this.cap = 50});

  List<ConversationEntry> get entries => List.unmodifiable(_entries);

  bool get isEmpty => _entries.isEmpty;

  void heard(String text) =>
      _append(ConversationEntry(fromCore: false, text: text));

  void reply(String text) =>
      _append(ConversationEntry(fromCore: true, text: text));

  void _append(ConversationEntry entry) {
    if (entry.text.trim().isEmpty) return;
    _entries.add(entry);
    while (_entries.length > cap) {
      _entries.removeAt(0);
    }
  }
}
