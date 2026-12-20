/// Il corpo di un agente nell'ufficio, come dati: solo scelte chiuse.
///
/// Archetipo, testa, tre colori del tema (mai un esadecimale, come
/// `Finish`), fino a due accessori e la statura. Lo sceglie la persona;
/// quello di partenza viene da [BodySpec.forAgent], deterministico, così
/// ogni agente nasce già diverso. L'agente non decide mai il proprio
/// aspetto: il corpo sta nella scena, scritto solo dalla persona.
///
/// Dart puro.
library;

import 'dart:convert';

import '../../ai_assistant/models/agent_ref.dart';
import '../scene/components.dart';

enum BodyArchetype { humanoid, robot, drone, abstract }

enum BodyHead { sphere, cube, visor }

enum BodyAccessory { headphones, antenna, glasses, scarf }

/// La scrivania della postazione.
enum DeskStyle { classic, console, floating }

class BodySpec {
  final BodyArchetype archetype;
  final BodyHead head;
  final HudToken primary;
  final HudToken secondary;
  final HudToken accent;

  /// Al massimo [maxAccessories].
  final Set<BodyAccessory> accessories;

  /// Quanto è alto il corpo, fra [minStature] e [maxStature].
  final double stature;

  /// Un modello `.glb` della libreria (la sua impronta) al posto del corpo
  /// disegnato: lo sceglie la persona, sta in piedi alla scrivania. Null:
  /// il corpo a scelte chiuse. Se il modello non si legge si disegna
  /// quello.
  final String? avatar;

  const BodySpec({
    this.archetype = BodyArchetype.humanoid,
    this.head = BodyHead.sphere,
    this.primary = HudToken.indigo,
    this.secondary = HudToken.violet,
    this.accent = HudToken.accent,
    this.accessories = const {},
    this.stature = 1.0,
    this.avatar,
  });

  /// Lo stesso corpo con [avatar] (null lo toglie).
  BodySpec withAvatar(String? avatar) => BodySpec(
    archetype: archetype,
    head: head,
    primary: primary,
    secondary: secondary,
    accent: accent,
    accessories: accessories,
    stature: stature,
    avatar: avatar,
  );

  static final _avatarId = RegExp(r'^[0-9a-f]{64}$');

  static const maxAccessories = 2;
  static const minStature = 0.8;
  static const maxStature = 1.0;

  /// Le stature che [forAgent] sceglie.
  static const statures = [0.8, 0.85, 0.9, 0.95, 1.0];

  /// I colori che [forAgent] usa: niente verde, rosso o ambra, che nella
  /// stanza dicono uno stato (finito, fermo, serve te).
  static const naturalTokens = [
    HudToken.accent,
    HudToken.indigo,
    HudToken.violet,
    HudToken.violetSoft,
  ];

  /// I valori stanno nei limiti (gli enum lo sono già per costruzione).
  bool get isValid =>
      accessories.length <= maxAccessories &&
      stature.isFinite &&
      stature >= minStature &&
      stature <= maxStature &&
      (avatar == null || _avatarId.hasMatch(avatar!));

  /// Gli accessori nell'ordine dell'enum: il JSON e il disegno non
  /// dipendono dall'ordine in cui sono stati scelti.
  List<BodyAccessory> get sortedAccessories =>
      [...accessories]..sort((a, b) => a.index.compareTo(b.index));

  /// Il corpo di partenza di [ref]: sempre lo stesso per lo stesso agente,
  /// da FNV-1a di `recordId|projectPath` (mai `hashCode` di Dart, che
  /// cambia fra un'esecuzione e l'altra).
  static BodySpec forAgent(AgentRef ref) =>
      fromSeed(fnv1a32(utf8.encode('${ref.recordId}|${ref.projectPath}')));

  /// Un corpo dal seme a 32 bit [seed]: lo stesso seme, lo stesso corpo,
  /// sempre valido e coi colori «naturali». È il «Casuale» dell'editor
  /// del corpo, con un seme a caso.
  static BodySpec fromSeed(int seed) {
    final pick = _Picker(seed & 0xffffffff);
    final archetype =
        BodyArchetype.values[pick.next(BodyArchetype.values.length)];
    final head = BodyHead.values[pick.next(BodyHead.values.length)];
    final primary = naturalTokens[pick.next(naturalTokens.length)];
    final others = [...naturalTokens]..remove(primary);
    final secondary = others[pick.next(others.length)];
    final accent = naturalTokens[pick.next(naturalTokens.length)];
    final count = pick.next(maxAccessories + 1);
    final pool = [...BodyAccessory.values];
    final chosen = <BodyAccessory>{};
    for (var i = 0; i < count; i++) {
      chosen.add(pool.removeAt(pick.next(pool.length)));
    }
    return BodySpec(
      archetype: archetype,
      head: head,
      primary: primary,
      secondary: secondary,
      accent: accent,
      accessories: chosen,
      stature: statures[pick.next(statures.length)],
    );
  }

  Map<String, Object?> toJson() => {
    'archetype': archetype.name,
    'head': head.name,
    'primary': primary.name,
    'secondary': secondary.name,
    'accent': accent.name,
    'accessories': [for (final a in sortedAccessories) a.name],
    'stature': stature,
    'avatar': ?avatar,
  };

  /// Legge un corpo scritto da [toJson]; un campo mancante vale quello di
  /// partenza. Qui si controllano solo i tipi: [isValid] dice se i valori
  /// stanno nei limiti.
  static BodySpec fromJson(Object? json) {
    if (json is! Map) {
      throw sceneFormat('«body» deve essere un oggetto.');
    }
    const d = BodySpec();
    final rawAccessories = json['accessories'];
    if (rawAccessories != null && rawAccessories is! List) {
      throw sceneFormat('«body.accessories» deve essere una lista.');
    }
    return BodySpec(
      archetype: enumFromJson(
        json['archetype'],
        'body.archetype',
        BodyArchetype.values,
        d.archetype,
      ),
      head: enumFromJson(json['head'], 'body.head', BodyHead.values, d.head),
      primary: enumFromJson(
        json['primary'],
        'body.primary',
        HudToken.values,
        d.primary,
      ),
      secondary: enumFromJson(
        json['secondary'],
        'body.secondary',
        HudToken.values,
        d.secondary,
      ),
      accent: enumFromJson(
        json['accent'],
        'body.accent',
        HudToken.values,
        d.accent,
      ),
      accessories: {
        for (final a in (rawAccessories as List?) ?? const [])
          enumFromJson(a, 'body.accessories', BodyAccessory.values, null),
      },
      stature: numFromJson(json['stature'], 'body.stature', d.stature),
      avatar: switch (json['avatar']) {
        null => null,
        final String id => id,
        _ => throw sceneFormat('«body.avatar» deve essere un testo.'),
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BodySpec &&
      other.archetype == archetype &&
      other.head == head &&
      other.primary == primary &&
      other.secondary == secondary &&
      other.accent == accent &&
      other.stature == stature &&
      other.avatar == avatar &&
      other.accessories.length == accessories.length &&
      other.accessories.containsAll(accessories);

  @override
  int get hashCode => Object.hash(
    archetype,
    head,
    primary,
    secondary,
    accent,
    stature,
    avatar,
    Object.hashAll(sortedAccessories),
  );

  @override
  String toString() => 'BodySpec(${jsonEncode(toJson())})';
}

/// FNV-1a a 32 bit di [bytes]: lo stesso valore su ogni macchina e in ogni
/// esecuzione.
int fnv1a32(List<int> bytes) {
  var h = 0x811c9dc5;
  for (final b in bytes) {
    h ^= b & 0xff;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h;
}

/// Una sequenza di scelte da un seme a 32 bit (xorshift32): ogni scelta
/// usa bit nuovi, così archetipo e colori non vanno a braccetto.
class _Picker {
  int _state;

  _Picker(int seed) : _state = seed == 0 ? 0x9e3779b9 : seed;

  int next(int n) {
    var x = _state;
    x ^= (x << 13) & 0xffffffff;
    x ^= x >> 17;
    x ^= (x << 5) & 0xffffffff;
    _state = x & 0xffffffff;
    return _state % n;
  }
}
