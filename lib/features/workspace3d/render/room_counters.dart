/// Quanto lavora la stanza 3D: contatori per i test e, a richiesta, un
/// registro per chi misura. Dart puro.
///
/// I contatori crescono dentro `assert`, quindi solo in debug e nei test:
/// in release non costano niente. Con
/// `--dart-define=WORKSPACE3D_PROFILE=true` ogni 120 fotogrammi dipinti esce
/// una riga su `dart:developer` `log` (nome `workspace3d`): triangoli
/// entrati, scartati, tagliati, emessi e µs medi per paint. Niente `print`.
library;

import 'dart:developer' as developer;

import 'room_frame.dart' show FrameStats;

/// Il registro del profilo è acceso.
const kRoomProfile = bool.fromEnvironment('WORKSPACE3D_PROFILE');

/// Ogni quanti fotogrammi dipinti esce una riga del profilo.
const kRoomProfileEvery = 120;

abstract final class RoomCounters {
  /// Ricostruzioni dello schermo della stanza.
  static int screenBuilds = 0;

  /// Paint della stanza (pavimento, pareti, griglia).
  static int roomPaints = 0;

  /// Paint degli oggetti (i due `ScenePainter`, lontano e vicino).
  static int scenePaints = 0;

  /// Ricostruzioni delle targhette.
  static int tagBuilds = 0;

  /// Triangoli di una forma calcolati da capo (`shapeTris`): un oggetto
  /// già in cache non li rifà.
  static int shapeTris = 0;

  /// Controlli del validatore chiesti dall'anteprima
  /// (`WorkspaceSceneController.check`).
  static int checks = 0;

  /// Fotogrammi costruiti da capo (`buildRoomFrame`): una cache che li
  /// riusa non li conta.
  static int frameBuilds = 0;

  /// I numeri dell'ultimo fotogramma costruito.
  static FrameStats? last;

  /// Ricostruzioni del chip della presenza dell'ufficio nella testata della
  /// plancia: cambiano coi passaggi, mai con le fasi o i passi.
  static int officeChipBuilds = 0;

  static void reset() {
    screenBuilds = 0;
    roomPaints = 0;
    scenePaints = 0;
    shapeTris = 0;
    checks = 0;
    tagBuilds = 0;
    frameBuilds = 0;
    last = null;
    officeChipBuilds = 0;
  }

  static int _painted = 0;
  static int _paintMicros = 0;
  static int _entered = 0;
  static int _culled = 0;
  static int _backfaced = 0;
  static int _clipped = 0;
  static int _emitted = 0;

  /// Un paint di [micros] µs sul fotogramma [stats]: con [kRoomProfile]
  /// si accumula, e ogni [kRoomProfileEvery] paint esce la media.
  static void profilePaint(FrameStats stats, int micros) {
    if (!kRoomProfile) return;
    _painted++;
    _paintMicros += micros;
    _entered += stats.entered;
    _culled += stats.culled;
    _backfaced += stats.backfaced;
    _clipped += stats.clipped;
    _emitted += stats.emitted;
    if (_painted < kRoomProfileEvery) return;
    final n = _painted;
    developer.log(
      'paint ${n}x: µs/paint ${(_paintMicros / n).toStringAsFixed(0)}, '
      'triangoli/paint entrati ${_entered ~/ n}, '
      'oggetti scartati ${_culled ~/ n}, girati ${_backfaced ~/ n}, '
      'tagliati ${_clipped ~/ n}, emessi ${_emitted ~/ n}',
      name: 'workspace3d',
    );
    _painted = 0;
    _paintMicros = 0;
    _entered = 0;
    _culled = 0;
    _backfaced = 0;
    _clipped = 0;
    _emitted = 0;
  }
}
