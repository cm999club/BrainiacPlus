/// Quanto costa la stanza 3D: una tabella sola per i tre livelli
/// («Piena · Bilanciata · Essenziale») e il governatore di «Automatico».
/// Dart puro (lo compila il banco della CPU).
///
/// La tabella è l'**unica** con questi numeri, come `ModelProfiles.defaults`
/// per il modello: la tassellazione delle forme (`shape_mesh.dart`), il
/// fotogramma (`room_frame.dart`), lo strato vivo e il Core li leggono da
/// qui. La fissano `room_quality_test.dart` (parità) e
/// `room_quality_guard_test.dart` (niente numeri scritti altrove).
///
/// Il livello più basso non cambia mai l'ingombro validato: le forme con
/// meno spicchi stanno dentro la stessa scatola (`aabbOf`).
library;

/// I tre livelli di dettaglio della stanza, dal più ricco.
enum RoomTier { full, balanced, essential }

/// Cosa sceglie la persona nel menu «Qualità»: «Automatico» (predefinito)
/// lascia decidere al [RoomQualityGovernor].
enum RoomQualityChoice { auto, full, balanced, essential }

/// Un livello: fotogrammi al secondo dello strato vivo e del Core (0 =
/// fermi), spicchi del cilindro, spicchi e anelli della sfera, giri del
/// toro, sotto quanti pixel una testa diventa piccola (8×6, senza
/// accessori) e sotto quanti pixel di diagonale un oggetto non si disegna
/// (mai una postazione).
typedef RoomTierSpec = ({
  int liveFps,
  int coreFps,
  int cylinder,
  int sphereLon,
  int sphereLat,
  int torusMajor,
  int torusMinor,
  double headMinPx,
  double itemMinPx,
});

/// «Piena»: com'era la stanza prima dei livelli.
const RoomTierSpec kFullDetail = (
  liveFps: 30,
  coreFps: 30,
  cylinder: 24,
  sphereLon: 16,
  sphereLat: 10,
  torusMajor: 20,
  torusMinor: 10,
  headMinPx: 16,
  itemMinPx: 2,
);

/// «Bilanciata»: metà fotogrammi, metà spicchi.
const RoomTierSpec kBalancedDetail = (
  liveFps: 15,
  coreFps: 15,
  cylinder: 12,
  sphereLon: 12,
  sphereLat: 8,
  torusMajor: 12,
  torusMinor: 8,
  headMinPx: 16,
  itemMinPx: 6,
);

/// «Essenziale»: niente animazioni, le forme più semplici che restano
/// riconoscibili. Anche la testa piccola usa la sua sfera.
const RoomTierSpec kEssentialDetail = (
  liveFps: 0,
  coreFps: 0,
  cylinder: 8,
  sphereLon: 8,
  sphereLat: 6,
  torusMajor: 8,
  torusMinor: 6,
  headMinPx: 16,
  itemMinPx: 10,
);

/// L'unica tabella dei numeri della qualità.
const Map<RoomTier, RoomTierSpec> kRoomTiers = {
  RoomTier.full: kFullDetail,
  RoomTier.balanced: kBalancedDetail,
  RoomTier.essential: kEssentialDetail,
};

/// Il nome di un livello, come lo dicono il menu e gli annunci.
String roomTierWords(RoomTier t) => switch (t) {
  RoomTier.full => 'Piena',
  RoomTier.balanced => 'Bilanciata',
  RoomTier.essential => 'Essenziale',
};

/// Il nome di una scelta del menu «Qualità».
String roomQualityChoiceWords(RoomQualityChoice c) => switch (c) {
  RoomQualityChoice.auto => 'Automatico',
  RoomQualityChoice.full => 'Piena',
  RoomQualityChoice.balanced => 'Bilanciata',
  RoomQualityChoice.essential => 'Essenziale',
};

/// Il livello fisso di una scelta; null per «Automatico».
RoomTier? fixedTierOf(RoomQualityChoice c) => switch (c) {
  RoomQualityChoice.auto => null,
  RoomQualityChoice.full => RoomTier.full,
  RoomQualityChoice.balanced => RoomTier.balanced,
  RoomQualityChoice.essential => RoomTier.essential,
};

/// Perché il livello è cambiato: la persona l'ha scelto, il risparmio
/// energetico, la GPU al lavoro, i fotogrammi lenti, o è passato.
enum TierReason { choice, powerSave, gpu, slow, recovered }

/// Il tempo di un fotogramma a 60 Hz: sopra, il fotogramma è lento.
const kFrameBudgetMs = 16.7;

/// Quanto devono restare lenti i fotogrammi (p90 sopra [kFrameBudgetMs])
/// prima di scendere di un gradino.
const kStepDownAfter = Duration(seconds: 2);

/// Quanto devono restare buoni prima di risalire di un gradino.
const kStepUpAfter = Duration(seconds: 10);

/// Dopo l'ultimo movimento della camera, quanto resta la navigazione
/// leggera (le forme di «Essenziale») prima del pieno dettaglio.
const kLightNavHold = Duration(milliseconds: 300);

/// Il governatore di «Automatico»: livello = Piena + gradini, al massimo
/// Essenziale. Un gradino col risparmio energetico, uno con la GPU al
/// lavoro (l'inferenza e la stanza si dividono la stessa scheda), da zero
/// a due coi fotogrammi lenti: +1 dopo [kStepDownAfter] col p90 sopra
/// [kFrameBudgetMs], −1 dopo [kStepUpAfter] sotto. Una scelta fissa vince.
///
/// [update] restituisce qualcosa solo quando il livello cambia: è quello
/// che si annuncia, una volta.
class RoomQualityGovernor {
  RoomTier _tier = RoomTier.full;

  /// Il livello di adesso.
  RoomTier get tier => _tier;

  RoomQualityChoice? _choice;
  bool _powerSave = false;
  bool _gpuBusy = false;

  /// I gradini dei fotogrammi lenti, da 0 a 2.
  int _slow = 0;

  /// Da quando i fotogrammi sono lenti, o buoni; null se no.
  Duration? _overSince;
  Duration? _underSince;

  /// Il governatore ha un conto in corso (gradini lenti da recuperare o
  /// fotogrammi lenti da contare): chi lo usa lo richiama anche senza
  /// fotogrammi nuovi, così una stanza ferma risale da sola.
  bool get pending => _slow > 0 || _overSince != null;

  int _steps(bool powerSave, bool gpuBusy, int slow) =>
      (powerSave ? 1 : 0) + (gpuBusy ? 1 : 0) + slow;

  static RoomTier _tierOf(int steps) =>
      RoomTier.values[steps.clamp(0, RoomTier.values.length - 1)];

  ({RoomTier tier, TierReason reason})? update({
    required RoomQualityChoice choice,
    required bool powerSave,
    required bool gpuBusy,
    required double p90Ms,
    required Duration now,
  }) {
    final choiceChanged = _choice != null && _choice != choice;
    final gpuOn = gpuBusy && !_gpuBusy;
    final powerOn = powerSave && !_powerSave;
    _choice = choice;
    _powerSave = powerSave;
    _gpuBusy = gpuBusy;

    final RoomTier next;
    var slowStepped = false;
    final fixed = fixedTierOf(choice);
    if (fixed != null) {
      // Una scelta fissa: il conto dei fotogrammi riparte da capo quando si
      // torna ad «Automatico».
      _slow = 0;
      _overSince = null;
      _underSince = null;
      next = fixed;
    } else {
      final base = _steps(powerSave, gpuBusy, 0);
      if (p90Ms > kFrameBudgetMs) {
        _underSince = null;
        final since = _overSince ??= now;
        if (base + _slow >= RoomTier.values.length - 1) {
          // Già Essenziale: niente da scendere, il conto riparte.
          _overSince = now;
        } else if (now - since >= kStepDownAfter) {
          _slow++;
          slowStepped = true;
          _overSince = now;
        }
      } else {
        _overSince = null;
        if (_slow == 0) {
          _underSince = null;
        } else {
          final since = _underSince ??= now;
          if (now - since >= kStepUpAfter) {
            _slow--;
            _underSince = now;
          }
        }
      }
      next = _tierOf(base + _slow);
    }

    if (next == _tier) return null;
    final down = next.index > _tier.index;
    _tier = next;
    final TierReason reason;
    if (choiceChanged) {
      reason = TierReason.choice;
    } else if (fixed != null) {
      reason = TierReason.choice;
    } else if (!down) {
      reason = TierReason.recovered;
    } else if (gpuOn) {
      reason = TierReason.gpu;
    } else if (powerOn) {
      reason = TierReason.powerSave;
    } else if (slowStepped) {
      reason = TierReason.slow;
    } else {
      reason = TierReason.choice;
    }
    return (tier: next, reason: reason);
  }
}

/// Il 90° percentile di [ms] (millisecondi di fotogramma); 0 senza
/// fotogrammi: una stanza ferma non è lenta.
double p90Of(Iterable<double> ms) {
  final sorted = [...ms]..sort();
  if (sorted.isEmpty) return 0;
  return sorted[((sorted.length - 1) * 0.9).round()];
}
