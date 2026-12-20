/// Una proposta dell'agente per la stanza: modifiche messe da parte, che
/// non cambiano niente finché la persona non le accetta. Dart puro.
library;

import '../scene/scene_ops.dart';

/// Quante proposte possono aspettare in una stanza.
const int kMaxPendingProposals = 5;

final _proposalId = RegExp(r'^p[0-9a-z]{6,24}$');

/// [id] è un id di proposta, quindi anche un nome di file sicuro.
bool isProposalId(String id) => _proposalId.hasMatch(id);

class RoomProposal {
  final String id;

  /// Perché, con le parole dell'agente.
  final String rationale;

  /// Il motore e il modello che l'hanno scritta («llamacpp · qwen3.8-27b»).
  final String model;
  final DateTime createdAt;
  final List<SceneOp> ops;

  RoomProposal({
    required this.id,
    required this.rationale,
    required this.model,
    required this.createdAt,
    required Iterable<SceneOp> ops,
  }) : ops = List.unmodifiable(ops);

  Map<String, Object?> toJson() => {
    'schemaVersion': 1,
    'id': id,
    'rationale': rationale,
    'model': model,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'ops': [for (final o in ops) o.toJson()],
  };

  /// Legge una proposta; un campo sbagliato è un [FormatException].
  static RoomProposal fromJson(Map<String, Object?> json) {
    final id = json['id'];
    if (id is! String || !isProposalId(id)) {
      throw const FormatException('«id» non è un id di proposta.');
    }
    final ops = json['ops'];
    if (ops is! List || ops.isEmpty || ops.length > 64) {
      throw const FormatException('«ops» deve essere una lista non vuota.');
    }
    final rationale = json['rationale'] ?? '';
    final model = json['model'] ?? '';
    final at = json['createdAt'];
    if (rationale is! String || model is! String || at is! String) {
      throw const FormatException('Un campo della proposta non è testo.');
    }
    return RoomProposal(
      id: id,
      rationale: rationale,
      model: model,
      createdAt:
          DateTime.tryParse(at) ??
          (throw const FormatException('«createdAt» non è una data.')),
      ops: [
        for (final o in ops)
          if (o is Map)
            SceneOp.fromJson(o.cast<String, Object?>())
          else
            throw const FormatException('Una modifica non è un oggetto.'),
      ],
    );
  }
}
