import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/rooms_index.dart';
import '../data/workspace_store.dart';
import '../render/room_look.dart';
import 'workspace_scene_provider.dart' show workspaceStoreProvider;

/// Le stanze come le vede lo schermo.
class RoomsView {
  final RoomsIndex index;
  final List<String> notices;

  /// L'elenco non si riscrive: si passa da una stanza all'altra, ma non se
  /// ne creano, rinominano né tolgono.
  final bool readOnly;
  final bool loading;

  const RoomsView(
    this.index, {
    this.notices = const [],
    this.readOnly = false,
    this.loading = false,
  });

  RoomInfo get current => index.currentRoom;
}

/// Crea, rinomina, toglie le stanze e sceglie quella che si guarda. Ogni
/// cambio va subito nell'elenco su disco.
class RoomsController extends StateNotifier<RoomsView> {
  final WorkspaceStore _store;

  RoomsController(this._store)
    : super(const RoomsView(RoomsIndex.initial, loading: true)) {
    unawaited(_load());
  }

  /// La persona ha già cambiato qualcosa: una lettura lenta non lo copre.
  bool _touched = false;

  Future<void> _load() async {
    RoomsLoad load;
    try {
      load = await _store.loadRooms();
    } catch (e) {
      load = RoomsLoad(
        RoomsIndex.initial,
        notices: ['L\'elenco delle stanze non si legge ($e).'],
        readOnly: true,
      );
    }
    if (!mounted || _touched) return;
    state = RoomsView(
      load.index,
      notices: load.notices,
      readOnly: load.readOnly,
    );
  }

  Future<bool> _set(RoomsIndex next) async {
    if (state.readOnly) return false;
    _touched = true;
    final before = state;
    state = RoomsView(next, notices: before.notices);
    try {
      await _store.saveRooms(next);
      return true;
    } catch (e) {
      // Vale per questa sessione; la persona lo sa dagli avvisi.
      if (mounted) {
        state = RoomsView(
          next,
          notices: [
            ...before.notices.where((n) => !n.startsWith(_unsaved)),
            '$_unsaved ($e).',
          ],
        );
      }
      return false;
    }
  }

  static const _unsaved = 'L\'elenco delle stanze non si è salvato';

  /// Passa alla stanza [id].
  Future<void> open(String id) async {
    if (state.index.byId(id) == null || state.index.current == id) return;
    if (state.readOnly) {
      // Guardare un'altra stanza non scrive niente che si possa perdere.
      state = RoomsView(
        state.index.withCurrent(id),
        notices: state.notices,
        readOnly: true,
      );
      return;
    }
    await _set(state.index.withCurrent(id));
  }

  /// Una stanza nuova, che diventa quella che si guarda. Restituisce il
  /// suo id; null se l'elenco è pieno o in sola lettura.
  Future<String?> create(
    String name, {
    String? projectPath,
    RoomLookId look = RoomLookId.neon,
  }) async {
    if (state.readOnly || state.index.isFull) return null;
    final clean = cleanRoomName(name);
    if (clean.isEmpty) return null;
    Set<String> folders;
    try {
      folders = await _store.roomFolders();
    } catch (_) {
      folders = const {};
    }
    final id = newRoomId(clean, {
      ...folders,
      for (final r in state.index.rooms) r.id,
    });
    await _set(
      state.index
          .withRoom(
            RoomInfo(id: id, name: clean, projectPath: projectPath, look: look),
          )
          .withCurrent(id),
    );
    return id;
  }

  Future<void> rename(String id, String name) async {
    final room = state.index.byId(id);
    final clean = cleanRoomName(name);
    if (room == null || clean.isEmpty) return;
    await _set(state.index.withRoom(room.copyWith(name: clean)));
  }

  /// Toglie la stanza dall'elenco (mai la principale). I suoi file restano
  /// in `rooms/<id>/`: niente si cancella dal disco.
  Future<void> remove(String id) async {
    if (id == kMainRoomId || state.index.byId(id) == null) return;
    await _set(state.index.without(id));
  }

  Future<void> setLook(String id, RoomLookId look) async {
    final room = state.index.byId(id);
    if (room == null) return;
    await _set(state.index.withRoom(room.copyWith(look: look)));
  }

  /// Mette l'immagine [bytes] come sfondo della stanza [id]. Un file che
  /// non è un'immagine è un [FormatException] con le parole per la persona.
  Future<void> setBackground(String id, Uint8List bytes) async {
    final room = state.index.byId(id);
    if (room == null || state.readOnly) return;
    final name = await _store.importBackground(bytes);
    await _set(state.index.withRoom(room.copyWith(background: () => name)));
  }

  Future<void> clearBackground(String id) async {
    final room = state.index.byId(id);
    if (room == null || room.background == null) return;
    await _set(state.index.withRoom(room.copyWith(background: () => null)));
  }
}

/// Il nome di una stanza come si salva: senza spazi attorno né a capo, al
/// massimo [kMaxRoomName] caratteri.
String cleanRoomName(String name) {
  final clean = name.replaceAll(RegExp(r'\s+'), ' ').trim();
  return clean.length <= kMaxRoomName
      ? clean
      : clean.substring(0, kMaxRoomName).trim();
}

final roomsProvider = StateNotifierProvider<RoomsController, RoomsView>(
  (ref) => RoomsController(ref.watch(workspaceStoreProvider)),
);

/// La stanza che si guarda.
final currentRoomProvider = Provider<RoomInfo>(
  (ref) => ref.watch(roomsProvider.select((v) => v.current)),
);

/// Lo store della stanza che si guarda: la scena cambia con lei, modelli e
/// catalogo restano gli stessi.
final roomStoreProvider = Provider<WorkspaceStore>((ref) {
  final base = ref.watch(workspaceStoreProvider);
  final id = ref.watch(roomsProvider.select((v) => v.index.current));
  return base.forRoom(id);
});

/// Il lato più lungo a cui si decodifica uno sfondo: oltre non si vede e
/// pesa in memoria.
const int kBackgroundMaxSide = 2560;

/// L'immagine di sfondo della stanza che si guarda, decodificata; null
/// senza sfondo o se il file non c'è più o non si legge.
final roomBackgroundProvider = FutureProvider<ui.Image?>((ref) async {
  final name = ref.watch(currentRoomProvider.select((r) => r.background));
  if (name == null) return null;
  return _roomPicture(ref.watch(workspaceStoreProvider), name);
});

/// Lo sfondo [name] decodificato, per le anteprime di «Tutte le stanze».
final roomPictureProvider = FutureProvider.autoDispose
    .family<ui.Image?, String>(
      (ref, name) => _roomPicture(ref.watch(workspaceStoreProvider), name),
    );

Future<ui.Image?> _roomPicture(WorkspaceStore store, String name) async {
  final bytes = await store.readBackground(name);
  if (bytes == null) return null;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final wide = descriptor.width >= descriptor.height;
    final over =
        (wide ? descriptor.width : descriptor.height) > kBackgroundMaxSide;
    final codec = await descriptor.instantiateCodec(
      targetWidth: over && wide ? kBackgroundMaxSide : null,
      targetHeight: over && !wide ? kBackgroundMaxSide : null,
    );
    final frame = await codec.getNextFrame();
    final image = frame.image;
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    // L'immagine non si libera a mano: cambiando stanza il pittore disegna
    // ancora quella di prima finché la nuova non è pronta, e un'immagine
    // liberata sotto di lui è un errore. Se ne occupa il collettore.
    return image;
  } catch (_) {
    return null;
  }
}
