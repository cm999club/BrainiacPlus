import '../../../core/services/cloud/cloud_engine_store.dart';

/// Il motore di un progetto come lo vede il telefono: sola lettura, mai una
/// chiave, mai un endpoint. Senza scelta cloud il progetto usa il locale.
Map<String, Object?> phoneProjectEngineJson(
  ProjectCloudEngine? engine, {
  required double spentUsd,
}) {
  if (engine == null) {
    return {
      'mode': 'local',
      'provider': null,
      'model': null,
      'capUsd': null,
      'spentUsd': null,
    };
  }
  return {
    'mode': 'cloud',
    'provider': engine.provider.name,
    // Un modello scritto a mano può essere lungo: si taglia. Tetto e spesa non
    // finiti o negativi non si mandano: il telefono non disegna un «Infinity».
    'model': _model(engine.model),
    'capUsd': _money(engine.capUsd),
    'spentUsd': _money(spentUsd),
  };
}

/// Un importo che il telefono può mostrare: finito e non negativo, o nulla.
double? _money(double value) => value.isFinite && value >= 0 ? value : null;

/// Il nome del modello, senza righe e tagliato: è una riga di testo, non un
/// documento.
String _model(String model) {
  final one = model.replaceAll(RegExp(r'\s+'), ' ').trim();
  return one.length <= 80 ? one : '${one.substring(0, 80)}…';
}
