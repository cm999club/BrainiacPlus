/// What the person themselves wrote to start a run, and when (spec
/// 2026-12-30-background-connector-approvals). Never a prompt a model or a
/// program composed: a run without one has nobody's order to lean on, and
/// every send of it asks.
class PersonOrder {
  const PersonOrder(this.words, this.at);

  final String words;
  final DateTime at;

  Map<String, dynamic> toJson() => {
    'words': words,
    'at': at.toUtc().toIso8601String(),
  };

  static PersonOrder? fromJson(Object? json) {
    if (json is! Map || json['words'] is! String) return null;
    final at = DateTime.tryParse('${json['at']}');
    return at == null
        ? null
        : PersonOrder(json['words'] as String, at.toLocal());
  }
}
