/// L'elenco delle stanze della persona: quali sono, quale si guarda, e per
/// ognuna il nome, il progetto che rappresenta, l'aspetto e lo sfondo.
///
/// La stanza principale (`main`) c'è sempre e tiene i file di prima, in
/// `~/.brainiac/workspace3d/`; le altre stanno in `rooms/<id>/` con la
/// stessa forma. Modelli (`assets/`), sfondi (`backgrounds/`) e «Il mio
/// catalogo» sono di tutte le stanze.
///
/// Dart puro.
library;

import '../render/room_look.dart';

const int kRoomsSchemaVersion = 1;

/// L'id della stanza principale: non si toglie.
const String kMainRoomId = 'main';

/// Quante stanze al massimo, la principale compresa.
const int kMaxRooms = 24;

/// Quanto è lungo al massimo il nome di una stanza.
const int kMaxRoomName = 60;

/// Quanto è lungo al massimo il percorso del progetto di una stanza.
const int kMaxRoomProjectPath = 512;

final _roomId = RegExp(r'^[a-z0-9][a-z0-9-]{0,39}$');

/// Un id che è anche un nome di cartella sicuro.
bool isRoomId(String id) => _roomId.hasMatch(id);

final _backgroundName = RegExp(r'^[0-9a-f]{64}\.(png|jpg|jpeg|webp)$');

/// Il nome di un file di sfondo scritto dallo store: impronta ed estensione,
/// mai un percorso.
bool isBackgroundName(String name) => _backgroundName.hasMatch(name);

/// Una stanza nell'elenco.
class RoomInfo {
  final String id;

  /// Il nome dato dalla persona; vuoto per la principale mai rinominata
  /// (lo schermo dice «Stanza principale» nella lingua di chi guarda).
  final String name;

  /// Il progetto che la stanza rappresenta, se è la stanza di un progetto.
  final String? projectPath;

  /// L'aspetto scelto per questa stanza; null se non è mai stato scelto.
  final RoomLookId? look;

  /// Lo sfondo scelto dalla persona ([isBackgroundName]); null senza.
  final String? background;

  const RoomInfo({
    required this.id,
    this.name = '',
    this.projectPath,
    this.look,
    this.background,
  });

  static const main = RoomInfo(id: kMainRoomId);

  bool get isMain => id == kMainRoomId;

  RoomInfo copyWith({
    String? name,
    RoomLookId? look,
    String? Function()? background,
  }) => RoomInfo(
    id: id,
    name: name ?? this.name,
    projectPath: projectPath,
    look: look ?? this.look,
    background: background == null ? this.background : background(),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    if (name.isNotEmpty) 'name': name,
    'projectPath': ?projectPath,
    if (look case final l?) 'look': l.name,
    'background': ?background,
  };

  /// Null se la voce non si legge: una stanza scritta male si salta, le
  /// altre restano.
  static RoomInfo? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || !isRoomId(id)) return null;
    final name = json['name'];
    final project = json['projectPath'];
    final look = json['look'];
    final background = json['background'];
    return RoomInfo(
      id: id,
      name: name is String && name.length <= kMaxRoomName ? name : '',
      projectPath:
          project is String &&
              project.isNotEmpty &&
              project.length <= kMaxRoomProjectPath
          ? project
          : null,
      look: look is String && RoomLookId.values.any((l) => l.name == look)
          ? roomLookIdFrom(look)
          : null,
      background: background is String && isBackgroundName(background)
          ? background
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RoomInfo &&
      other.id == id &&
      other.name == name &&
      other.projectPath == projectPath &&
      other.look == look &&
      other.background == background;

  @override
  int get hashCode => Object.hash(id, name, projectPath, look, background);
}

/// L'elenco: la principale per prima, sempre; [current] è una di [rooms].
class RoomsIndex {
  final List<RoomInfo> rooms;
  final String current;

  const RoomsIndex._(this.rooms, this.current);

  static const initial = RoomsIndex._([RoomInfo.main], kMainRoomId);

  /// Rimette l'elenco in ordine: la principale in cima (aggiunta se manca),
  /// niente doppioni, al massimo [kMaxRooms], e una stanza corrente che c'è.
  factory RoomsIndex(List<RoomInfo> rooms, {String current = kMainRoomId}) {
    final seen = <String>{};
    final out = <RoomInfo>[
      rooms.where((r) => r.isMain).firstOrNull ?? RoomInfo.main,
    ];
    seen.add(kMainRoomId);
    for (final r in rooms) {
      if (out.length >= kMaxRooms) break;
      if (seen.add(r.id)) out.add(r);
    }
    return RoomsIndex._(
      List.unmodifiable(out),
      seen.contains(current) ? current : kMainRoomId,
    );
  }

  RoomInfo get currentRoom => rooms.firstWhere((r) => r.id == current);

  RoomInfo? byId(String id) => rooms.where((r) => r.id == id).firstOrNull;

  bool get isFull => rooms.length >= kMaxRooms;

  RoomsIndex withCurrent(String id) => RoomsIndex(rooms, current: id);

  RoomsIndex withRoom(RoomInfo room) => RoomsIndex([
    for (final r in rooms)
      if (r.id == room.id) room else r,
    if (byId(room.id) == null) room,
  ], current: current);

  RoomsIndex without(String id) => id == kMainRoomId
      ? this
      : RoomsIndex([
          for (final r in rooms)
            if (r.id != id) r,
        ], current: current == id ? kMainRoomId : current);

  Map<String, Object?> toJson() => {
    'schemaVersion': kRoomsSchemaVersion,
    'current': current,
    'rooms': [for (final r in rooms) r.toJson()],
  };

  /// Legge l'elenco scritto da [toJson]. Uno schema più nuovo è un
  /// [RoomsNewerSchema]; una forma sbagliata un [FormatException].
  static RoomsIndex fromJson(Object? json) {
    if (json is! Map) throw const FormatException('non è un oggetto JSON');
    final version = json['schemaVersion'];
    if (version is! int) {
      throw const FormatException('manca «schemaVersion»');
    }
    if (version > kRoomsSchemaVersion) throw RoomsNewerSchema(version);
    final rooms = json['rooms'];
    if (rooms is! List) throw const FormatException('«rooms» non è una lista');
    final current = json['current'];
    return RoomsIndex([
      for (final r in rooms.take(4 * kMaxRooms)) ?RoomInfo.fromJson(r),
    ], current: current is String ? current : kMainRoomId);
  }

  @override
  bool operator ==(Object other) =>
      other is RoomsIndex &&
      other.current == current &&
      other.rooms.length == rooms.length &&
      [
        for (var i = 0; i < rooms.length; i++) rooms[i] == other.rooms[i],
      ].every((same) => same);

  @override
  int get hashCode => Object.hash(current, Object.hashAll(rooms));
}

/// L'elenco è stato scritto da una versione più nuova dell'app.
class RoomsNewerSchema implements Exception {
  final int version;
  const RoomsNewerSchema(this.version);
}

/// Un id nuovo per una stanza chiamata [name], diverso da quelli in [taken]:
/// le lettere e le cifre del nome, e un numero in coda se serve.
String newRoomId(String name, Set<String> taken) {
  var slug = name
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.length > 30) slug = slug.substring(0, 30);
  slug = slug.replaceAll(RegExp(r'-+$'), '');
  if (slug.isEmpty || slug == kMainRoomId) slug = 'stanza';
  if (!taken.contains(slug)) return slug;
  for (var n = 2; ; n++) {
    final id = '$slug-$n';
    if (!taken.contains(id)) return id;
  }
}
