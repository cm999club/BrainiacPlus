/// La tinta di stato sul corpo di una postazione: la stanza dice con il
/// colore quello che targhetta e striscia dicono a parole.
///
/// Si tinge solo il corpo (le parti di `kBodyRoles`), mai scrivania e
/// sedia. Il colore non è mai da solo: ogni stato ha le sue parole
/// ([presenceWords]) e il suo segno. Gli esiti usano ok, danger e amber,
/// che i corpi scelti dalla persona non usano mai (`BodySpec`). Dart puro.
library;

import '../scene/components.dart';
import 'presence.dart';

enum StatusTint {
  /// Al lavoro: il corpo si accende verso il viola della mente al lavoro.
  working(HudToken.violetSoft, mix: 0.3, emissive: 0.45),

  /// Aspetta la chat: un velo d'ambra, più tenue di «Serve te».
  waiting(HudToken.amber, mix: 0.2, emissive: 0),

  /// Serve te: ambra piena.
  needsYou(HudToken.amber, mix: 0.55, emissive: 0.3),

  /// Finito, per qualche minuto.
  done(HudToken.ok, mix: 0.45, emissive: 0.15),

  /// Fermo, per qualche minuto.
  failed(HudToken.danger, mix: 0.45, emissive: 0.15),

  /// Illeggibile o orfana: il corpo si spegne, la sedia è come vuota.
  absent(HudToken.panel, mix: 0.7, emissive: 0);

  /// Verso quale colore va il corpo.
  final HudToken token;

  /// Quanto ci va: 0 il colore scelto, 1 tutto la tinta.
  final double mix;

  /// Luce propria in più.
  final double emissive;

  const StatusTint(this.token, {required this.mix, required this.emissive});
}

/// La tinta di [kind]; null per libera e in coda, che lasciano il corpo
/// com'è.
StatusTint? statusTintOf(PresenceKind kind) => switch (kind) {
  PresenceKind.free || PresenceKind.queued => null,
  PresenceKind.working => StatusTint.working,
  PresenceKind.waitingForChat => StatusTint.waiting,
  PresenceKind.needsYou => StatusTint.needsYou,
  PresenceKind.done => StatusTint.done,
  PresenceKind.failed => StatusTint.failed,
  PresenceKind.unreadable || PresenceKind.orphan => StatusTint.absent,
};

/// Le tinte per postazione (id dell'entità → tinta), solo di chi ne ha una.
/// Immutabile: il pittore la confronta con `mapEquals`, e ridisegna solo
/// quando uno stato cambia.
Map<String, StatusTint> statusTints(Map<String, PresenceKind> byEntity) =>
    Map.unmodifiable({
      for (final MapEntry(:key, :value) in byEntity.entries)
        key: ?statusTintOf(value),
    });
