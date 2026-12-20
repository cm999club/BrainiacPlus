import 'dart:typed_data';

import 'package:brainiac_plus/features/workspace3d/agent/room_proposal.dart';
import 'package:brainiac_plus/features/workspace3d/assets/asset_info.dart';
import 'package:brainiac_plus/features/workspace3d/assets/glb_reader.dart';
import 'package:brainiac_plus/features/workspace3d/data/personal_catalog.dart';
import 'package:brainiac_plus/features/workspace3d/data/rooms_index.dart';
import 'package:brainiac_plus/features/workspace3d/data/share_file.dart';
import 'package:brainiac_plus/features/workspace3d/data/workspace_store.dart';
import 'package:brainiac_plus/features/workspace3d/scene/layers.dart';
import 'package:crypto/crypto.dart';

/// Uno store in memoria: nei test la stanza non tocca mai la home vera.
class FakeWorkspaceStore extends WorkspaceStore {
  WorkspaceLoad next;
  final saved = <WorkspaceState>[];
  final logged = <Map<String, Object?>>[];

  FakeWorkspaceStore([WorkspaceLoad? load])
    : next = load ?? WorkspaceLoad(WorkspaceState.empty),
      super(home: '/nonexistent-home');

  @override
  Future<WorkspaceLoad> load() async => next;

  @override
  Future<void> save(WorkspaceState state) async => saved.add(state);

  @override
  Future<void> log({
    required int seq,
    required String author,
    required String reason,
    required Map<String, Object?> event,
  }) async => logged.add({
    'seq': seq,
    'author': author,
    'reason': reason,
    'event': event,
  });

  /// Le proposte dell'agente in memoria.
  final proposals = <RoomProposal>[];

  @override
  Future<List<RoomProposal>> loadProposals() async => List.of(proposals);

  @override
  Future<void> saveProposal(RoomProposal proposal) async => proposals
    ..removeWhere((p) => p.id == proposal.id)
    ..add(proposal);

  @override
  Future<void> deleteProposal(String id) async =>
      proposals.removeWhere((p) => p.id == id);

  /// Le stanze in memoria: l'elenco che la prossima lettura trova, quelli
  /// salvati, e uno store finto per ogni stanza (con la stessa libreria).
  RoomsLoad nextRooms = const RoomsLoad(RoomsIndex.initial);
  final savedRooms = <RoomsIndex>[];
  final rooms = <String, FakeWorkspaceStore>{};

  @override
  Future<RoomsLoad> loadRooms() async => nextRooms;

  @override
  Future<void> saveRooms(RoomsIndex index) async {
    savedRooms.add(index);
    nextRooms = RoomsLoad(index, exists: true);
  }

  @override
  Future<Set<String>> roomFolders() async => rooms.keys.toSet();

  @override
  WorkspaceStore forRoom(String id) =>
      id == kMainRoomId ? this : rooms[id] ??= _RoomFake(this);

  /// Prepara la stanza [id] con [load] già dentro.
  FakeWorkspaceStore room(String id, WorkspaceLoad load) =>
      rooms[id] = (_RoomFake(this)..next = load);

  /// Gli sfondi in memoria: nome → byte.
  final backgrounds = <String, Uint8List>{};

  @override
  Future<String> importBackground(Uint8List bytes) async {
    final ext = backgroundKindOf(bytes);
    if (ext == null) {
      throw const FormatException('Non è un\'immagine PNG, JPEG o WebP.');
    }
    final name = '${sha256.convert(bytes)}.$ext';
    backgrounds[name] = bytes;
    return name;
  }

  @override
  Future<Uint8List?> readBackground(String name) async => backgrounds[name];

  /// La libreria in memoria: impronta → byte.
  final assets = <String, Uint8List>{};
  final assetInfos = <AssetInfo>[];

  /// Modelli già pronti (con le texture decodificate fuori dal test), per
  /// impronta: vincono sul lettore.
  final prepared = <String, GlbModel>{};

  @override
  Future<({AssetInfo info, GlbModel model})> importAsset(
    Uint8List bytes,
    String fileName,
  ) async {
    final id = sha256.convert(bytes).toString();
    final model = prepared[id] ?? readGlb(bytes);
    assets[id] = bytes;
    var info = assetInfos.where((a) => a.id == id).firstOrNull;
    if (info == null) {
      info = AssetInfo(
        id: id,
        name: assetNameFrom(fileName),
        triangles: model.triangles,
        size: model.size,
      );
      assetInfos.add(info);
    }
    return (info: info, model: model);
  }

  @override
  Future<AssetLoad> loadAssets() async => AssetLoad(List.of(assetInfos));

  /// «Il mio catalogo» in memoria: [nextCatalog] è quello che la prossima
  /// lettura trova, e ogni salvataggio lo sostituisce.
  CatalogLoad nextCatalog = const CatalogLoad([]);
  final savedCatalogs = <List<CatalogItem>>[];
  int loadCatalogCalls = 0;

  @override
  Future<CatalogLoad> loadCatalog() async {
    loadCatalogCalls++;
    return nextCatalog;
  }

  @override
  Future<void> saveCatalog(List<CatalogItem> items) async {
    if (nextCatalog.readOnly) {
      throw StateError('«Il mio catalogo» è in sola lettura.');
    }
    savedCatalogs.add(List.unmodifiable(items));
    nextCatalog = CatalogLoad(List.unmodifiable(items));
  }

  int readModelCalls = 0;

  @override
  Future<GlbModel> readModel(String id) async {
    readModelCalls++;
    final bytes = assets[id];
    if (bytes == null) {
      throw const AssetFormatException('Il modello non è nella libreria.');
    }
    return prepared[id] ?? readGlb(bytes);
  }

  @override
  Future<Uint8List> readModelBytes(String id) async {
    final bytes = assets[id];
    if (bytes == null) {
      throw const AssetFormatException('Il modello non è nella libreria.');
    }
    readGlb(bytes);
    return bytes;
  }

  /// Senza isolate: nei test di widget il tempo è finto, e un isolate vero
  /// non risponderebbe mai.
  @override
  Future<ShareRead> readShare(Uint8List bytes) async => decodeShare(bytes);
}

/// Lo store finto di una stanza che non è la principale: la sua scena è
/// sua, modelli e sfondi sono quelli di [_base].
class _RoomFake extends FakeWorkspaceStore {
  final FakeWorkspaceStore _base;

  _RoomFake(this._base);

  @override
  Future<({AssetInfo info, GlbModel model})> importAsset(
    Uint8List bytes,
    String fileName,
  ) => _base.importAsset(bytes, fileName);

  @override
  Future<AssetLoad> loadAssets() => _base.loadAssets();

  @override
  Future<GlbModel> readModel(String id) => _base.readModel(id);

  @override
  Future<Uint8List> readModelBytes(String id) => _base.readModelBytes(id);

  @override
  Future<Uint8List?> readBackground(String name) => _base.readBackground(name);
}
