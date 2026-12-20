import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../render/room_look.dart';
import 'rooms_provider.dart';

/// Dove si ricorda il tema della stanza (menu «Aspetto»): una comodità di
/// chi guarda, come la qualità, non della stanza (che non lo porta nel suo
/// file).
const kRoomLookPrefsKey = 'workspace3d_look_v1';

class RoomLookController extends StateNotifier<RoomLookId> {
  RoomLookController() : super(RoomLookId.plancia) {
    unawaited(_load());
  }

  /// La persona ha già scelto: una lettura che arriva dopo non la copre.
  bool _chosen = false;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = roomLookIdFrom(prefs.getString(kRoomLookPrefsKey));
      if (mounted && !_chosen) state = saved;
    } catch (_) {
      // Preferenze irraggiungibili: resta «Plancia».
    }
  }

  Future<void> choose(RoomLookId id) async {
    _chosen = true;
    state = id;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kRoomLookPrefsKey, id.name);
    } catch (_) {
      // Vale per questa sessione anche se il disco rifiuta.
    }
  }
}

/// Il tema scelto prima che ci fossero più stanze: vale per una stanza che
/// non ne ha ancora uno suo.
final legacyRoomLookProvider =
    StateNotifierProvider<RoomLookController, RoomLookId>(
      (ref) => RoomLookController(),
    );

/// Il tema della stanza che si guarda: ogni stanza ha il suo.
final roomLookIdProvider = Provider<RoomLookId>(
  (ref) =>
      ref.watch(currentRoomProvider.select((r) => r.look)) ??
      ref.watch(legacyRoomLookProvider),
);

/// Il tema da disegnare: sempre la stessa istanza per lo stesso id, così i
/// pittori lo confrontano per identità.
final roomLookProvider = Provider<RoomLook>(
  (ref) => kRoomLooks[ref.watch(roomLookIdProvider)]!,
);
