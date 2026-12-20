/// Un oggetto della stanza: un id stabile, un nome, un componente per tipo.
library;

import 'components.dart';

final _idPattern = RegExp(r'^[a-z0-9][a-z0-9-]{0,39}$');

/// Un id che un oggetto nuovo può avere: minuscole, cifre e trattini, da 1
/// a 40 caratteri, senza trattino in testa.
bool isValidEntityId(String id) => _idPattern.hasMatch(id);

/// Gli id che nessuno tocca: il Core e i pezzi della stanza base. `room.`
/// ha un punto apposta: un id valido ([isValidEntityId]) non ne ha mai.
bool isLockedId(String id) => id == 'core' || id.startsWith('room.');

class SceneEntity {
  final String id;
  final String name;

  /// Un componente per tipo, per `kind`.
  final Map<String, SceneComponent> components;

  SceneEntity({
    required this.id,
    this.name = '',
    Iterable<SceneComponent> components = const [],
  }) : components = Map.unmodifiable({for (final c in components) c.kind: c});

  /// Il componente di tipo [T], se c'è.
  T? get<T extends SceneComponent>() {
    for (final c in components.values) {
      if (c is T) return c;
    }
    return null;
  }

  /// Una copia con [c] al posto del componente dello stesso tipo.
  SceneEntity withComponent(SceneComponent c) => SceneEntity(
    id: id,
    name: name,
    components: [...components.values.where((e) => e.kind != c.kind), c],
  );

  /// Una copia col nome [name] e gli stessi componenti.
  SceneEntity renamed(String name) =>
      SceneEntity(id: id, name: name, components: components.values);

  /// Una copia senza il componente di tipo [kind].
  SceneEntity withoutComponent(String kind) => SceneEntity(
    id: id,
    name: name,
    components: components.values.where((e) => e.kind != kind),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    if (name.isNotEmpty) 'name': name,
    // In ordine di tipo: lo stesso oggetto dà sempre lo stesso JSON, qualunque
    // sia l'ordine in cui i pezzi sono stati messi (impronta, diff dei file).
    'components': [
      for (final k in components.keys.toList()..sort()) components[k]!.toJson(),
    ],
  };

  /// Legge un oggetto. Un id mancante, un componente ripetuto o un campo
  /// del tipo sbagliato è un [FormatException].
  static SceneEntity fromJson(Map<String, Object?> json) {
    final id = json['id'];
    if (id is! String || id.isEmpty) {
      throw sceneFormat('Oggetto senza «id».');
    }
    final name = json['name'] ?? '';
    if (name is! String) throw sceneFormat('«name» deve essere un testo.');
    final raw = json['components'] ?? const [];
    if (raw is! List) {
      throw sceneFormat('«components» deve essere una lista.');
    }
    final parsed = <SceneComponent>[];
    final seen = <String>{};
    for (final c in raw) {
      if (c is! Map) throw sceneFormat('Un componente non è un oggetto JSON.');
      final comp = SceneComponent.fromJson(c.cast<String, Object?>());
      if (!seen.add(comp.kind)) {
        throw sceneFormat('«$id» ha due componenti «${comp.kind}».');
      }
      parsed.add(comp);
    }
    return SceneEntity(id: id, name: name, components: parsed);
  }

  @override
  bool operator ==(Object other) {
    if (other is! SceneEntity || other.id != id || other.name != name) {
      return false;
    }
    if (other.components.length != components.length) return false;
    for (final e in components.entries) {
      if (other.components[e.key] != e.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(id, name, components.length);
}
