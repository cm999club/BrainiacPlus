import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../home/phone_home_dashboard.dart';
import 'phone_machine_tab.dart';

/// Quante letture tiene l'andamento: con lo stato ogni dieci secondi, circa
/// cinque minuti.
const kPhoneMachineTrendLength = 30;

/// L'andamento delle quattro parti negli ultimi minuti, tenuto solo in
/// memoria sul telefono: ogni lettura di `status.get` (e della scheda
/// grafica) aggiunge un punto. [at] è l'ora dell'ultima lettura arrivata.
class PhoneMachineTrend {
  final Map<String, List<int>> values;
  final DateTime? at;

  const PhoneMachineTrend({this.values = const {}, this.at});

  List<int> of(String part) => values[part] ?? const [];
}

class PhoneMachineTrendNotifier extends AutoDisposeNotifier<PhoneMachineTrend> {
  /// L'ora, sostituibile nei test.
  DateTime Function() now = DateTime.now;

  @override
  PhoneMachineTrend build() {
    ref.listen(phoneStatusProvider, (_, next) {
      final s = next.valueOrNull;
      if (next.isLoading || s == null) return;
      _add({'cpu': s.cpu, 'memory': s.memory, 'disk': s.disk});
    });
    ref.listen(phoneGpuLevelProvider, (_, next) {
      final gpu = next.valueOrNull;
      if (next.isLoading || gpu == null) return;
      _add({'gpu': gpu}, stamp: false);
    });
    return const PhoneMachineTrend();
  }

  void _add(Map<String, int?> levels, {bool stamp = true}) {
    final values = {
      for (final e in state.values.entries) e.key: [...e.value],
    };
    for (final MapEntry(:key, :value) in levels.entries) {
      if (value == null) continue;
      final list = values.putIfAbsent(key, () => []);
      list.add(value);
      if (list.length > kPhoneMachineTrendLength) list.removeAt(0);
    }
    state = PhoneMachineTrend(values: values, at: stamp ? now() : state.at);
  }
}

final phoneMachineTrendProvider =
    AutoDisposeNotifierProvider<PhoneMachineTrendNotifier, PhoneMachineTrend>(
      PhoneMachineTrendNotifier.new,
    );

/// La parte in una parola, dalla sua percentuale. Processore, memoria e
/// scheda grafica: tranquilla sotto il 60, impegnata fino all'84, al limite
/// dall'85 (la soglia del giudizio). Il disco è spazio occupato, non sforzo:
/// c'è spazio sotto il 75, si riempie fino all'89, quasi pieno dal 90.
String phoneLoadLevel(String part, int percent) => part == 'disk'
    ? (percent >= 90
          ? 'full'
          : percent >= 75
          ? 'filling'
          : 'roomy')
    : (percent >= 85
          ? 'high'
          : percent >= 60
          ? 'busy'
          : 'calm');

/// I punti dell'andamento stesi su una finestra attorno ai loro valori (almeno
/// 20 punti percentuali), così un movimento di pochi punti si vede: torna i
/// valori spostati e il massimo della finestra.
(List<double>, double) phoneTrendWindow(List<int> values) {
  final lo = values.reduce((a, b) => a < b ? a : b);
  final hi = values.reduce((a, b) => a > b ? a : b);
  final mid = (lo + hi) / 2;
  final half = ((hi - lo) / 2 + 4).clamp(10, 50).toDouble();
  final from = (mid - half).clamp(0, 100 - 2 * half).toDouble();
  return ([for (final v in values) v - from], 2 * half);
}
