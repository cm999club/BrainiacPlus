import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/providers/inference_activity_provider.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../render/room_quality.dart';

/// La qualità della stanza 3D: la scelta salvata della persona, la GPU al
/// lavoro, il p90 dei fotogrammi e il governatore di «Automatico» che li
/// mette insieme (piano «giro dei concorrenti», task 3).

/// Dove si ricorda la scelta del menu «Qualità»: una comodità di chi
/// guarda, non della stanza (che non la porta nel suo file).
const kRoomQualityPrefsKey = 'workspace3d_quality_v1';

/// La scelta salvata; un valore sconosciuto (scritto da una build più
/// nuova, o rovinato) è «Automatico».
RoomQualityChoice roomQualityChoiceFrom(String? saved) {
  for (final c in RoomQualityChoice.values) {
    if (c.name == saved) return c;
  }
  return RoomQualityChoice.auto;
}

class RoomQualityChoiceController extends StateNotifier<RoomQualityChoice> {
  RoomQualityChoiceController() : super(RoomQualityChoice.auto) {
    unawaited(_load());
  }

  /// La persona ha già scelto: una lettura che arriva dopo non la copre.
  bool _chosen = false;

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = roomQualityChoiceFrom(
        prefs.getString(kRoomQualityPrefsKey),
      );
      if (mounted && !_chosen) state = saved;
    } catch (_) {
      // Preferenze irraggiungibili: resta «Automatico».
    }
  }

  Future<void> choose(RoomQualityChoice choice) async {
    _chosen = true;
    state = choice;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kRoomQualityPrefsKey, choice.name);
    } catch (_) {
      // Vale per questa sessione anche se il disco rifiuta.
    }
  }
}

final roomQualityChoiceProvider =
    StateNotifierProvider<RoomQualityChoiceController, RoomQualityChoice>(
      (ref) => RoomQualityChoiceController(),
    );

/// La GPU sta facendo inferenza (`InferenceActivity`): cambia solo quando
/// cambia occupata/libera, non a ogni pezzo della risposta.
final roomGpuBusyProvider = Provider<bool>((ref) {
  final meter = ref.watch(inferenceActivityProvider);
  void changed() {
    final busy = meter.value.busy;
    if (busy != ref.state) ref.state = busy;
  }

  meter.addListener(changed);
  ref.onDispose(() => meter.removeListener(changed));
  return meter.value.busy;
});

/// L'orologio del governatore: il tempo da quando l'app è partita. I test
/// lo sostituiscono.
final roomQualityClockProvider = Provider<Duration Function()>((ref) {
  final sw = Stopwatch()..start();
  return () => sw.elapsed;
});

/// La qualità di adesso: il livello, perché è cambiato l'ultima volta
/// (null finché non è cambiato) e la scelta del menu.
typedef RoomQualityNow = ({
  RoomTier tier,
  TierReason? reason,
  RoomQualityChoice choice,
});

/// Il governatore della stanza sullo schermo: lo rilegge quando cambiano
/// scelta, risparmio energetico o GPU, quando arrivano i tempi dei
/// fotogrammi ([addFrameMillis]) e, mentre ha un conto in corso, ogni
/// secondo (una stanza ferma non manda fotogrammi, ma deve poter risalire).
class RoomQualityController extends StateNotifier<RoomQualityNow> {
  final Duration Function() _now;
  final _governor = RoomQualityGovernor();

  RoomQualityChoice _choice;
  bool _powerSave;
  bool _gpuBusy;

  /// I fotogrammi degli ultimi [kStepDownAfter]: quando e quanto.
  final List<({Duration at, double ms})> _window = [];

  Timer? _tick;

  RoomQualityController({
    required Duration Function() now,
    required RoomQualityChoice choice,
    required bool powerSave,
    required bool gpuBusy,
  }) : _now = now,
       _choice = choice,
       _powerSave = powerSave,
       _gpuBusy = gpuBusy,
       super((tier: RoomTier.full, reason: null, choice: choice)) {
    _evaluate();
  }

  set choice(RoomQualityChoice c) {
    if (c == _choice) return;
    _choice = c;
    _evaluate();
  }

  set powerSave(bool on) {
    if (on == _powerSave) return;
    _powerSave = on;
    _evaluate();
  }

  set gpuBusy(bool on) {
    if (on == _gpuBusy) return;
    _gpuBusy = on;
    _evaluate();
  }

  /// I tempi di fotogrammi appena disegnati, in millisecondi
  /// (`FrameTiming.totalSpan`).
  void addFrameMillis(Iterable<double> ms) {
    final at = _now();
    for (final m in ms) {
      _window.add((at: at, ms: m));
    }
    _evaluate();
  }

  /// Il p90 degli ultimi [kStepDownAfter].
  double get p90Ms {
    final now = _now();
    _window.removeWhere((f) => now - f.at > kStepDownAfter);
    return p90Of(_window.map((f) => f.ms));
  }

  void _evaluate() {
    if (!mounted) return;
    final changed = _governor.update(
      choice: _choice,
      powerSave: _powerSave,
      gpuBusy: _gpuBusy,
      p90Ms: p90Ms,
      now: _now(),
    );
    if (changed != null) {
      state = (tier: changed.tier, reason: changed.reason, choice: _choice);
    } else if (state.choice != _choice) {
      state = (tier: state.tier, reason: state.reason, choice: _choice);
    }
    if (_governor.pending && _tick == null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => _evaluate());
    } else if (!_governor.pending && _tick != null) {
      _tick!.cancel();
      _tick = null;
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }
}

/// La qualità della stanza. Vive quanto l'app (non `autoDispose`): il
/// governatore ricorda i suoi gradini fra una visita e l'altra, e i tempi
/// dei fotogrammi glieli dà solo la stanza sullo schermo.
final roomQualityProvider =
    StateNotifierProvider<RoomQualityController, RoomQualityNow>((ref) {
      final controller = RoomQualityController(
        now: ref.watch(roomQualityClockProvider),
        choice: ref.read(roomQualityChoiceProvider),
        powerSave: ref.read(
          extendedSettingsProvider.select((s) => s.powerSaveEnabled),
        ),
        gpuBusy: ref.read(roomGpuBusyProvider),
      );
      ref.listen(roomQualityChoiceProvider, (_, c) => controller.choice = c);
      ref.listen(
        extendedSettingsProvider.select((s) => s.powerSaveEnabled),
        (_, on) => controller.powerSave = on,
      );
      ref.listen(roomGpuBusyProvider, (_, on) => controller.gpuBusy = on);
      return controller;
    });
