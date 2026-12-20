/// La stanza base: quella che c'è prima di ogni aggiunta, e che resta.
///
/// Per ora un oggetto solo, il Core al centro. Il guscio (pavimento e
/// pareti) è geometria fissa del disegno (`RoomShell`), non un oggetto.
library;

import '../math/vec3.dart';
import 'components.dart';
import 'entity.dart';
import 'layers.dart';
import 'scene_ops.dart';

/// Dove sta il Core: al centro, sospeso a 1,4 m.
const kCorePosition = Vec3(0, 1.4, 0);

/// Metà larghezza (e metà profondità) della stanza, in metri.
const kRoomHalf = 4.0;

/// Altezza delle pareti, in metri.
const kRoomHeight = 3.2;

/// Il raggio intorno al Core dove nessun oggetto entra, in metri.
const kCoreKeepOut = 1.2;

final kBaseRoom = SceneLayer(
  id: 'room.base',
  origin: const BaseOrigin(),
  ops: [
    AddEntity(
      SceneEntity(
        id: 'core',
        name: 'Core',
        components: const [Placement(pos: kCorePosition)],
      ),
    ),
  ],
);
