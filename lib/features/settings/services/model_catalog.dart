import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/model_suggestions_service.dart';
import '../../../core/services/ollama_service.dart';

/// Reconciles the static model catalog with what the local AI server
/// actually reports as installed.
///
/// The settings dropdown used to list only the hardcoded catalog, so a
/// model pulled outside of it (e.g. a GGUF served by llama.cpp) showed up
/// as "(not installed)" even while the server was running it — making the
/// selector claim the opposite of the green "installed" panel above it.
class ModelCatalog {
  ModelCatalog._();

  static const _bytesPerGB = 1024 * 1024 * 1024;

  /// Catalog plus one first-class entry for every server-reported model the
  /// catalog does not know, prepended so installed models rank first.
  static List<OllamaModelInfo> mergeWithInstalled(
    List<OllamaModelInfo> catalog,
    List<OllamaModel> installed,
  ) {
    final known = catalog.map((m) => m.name).toSet();
    final extras = [
      for (final model in installed)
        if (!known.contains(model.name))
          OllamaModelInfo(
            name: model.name,
            displayName: model.name,
            description: 'Trovato sul server AI locale',
            sizeGB: model.sizeBytes != null
                ? model.sizeBytes! / _bytesPerGB
                : null,
            // Genuinely unknown for any auto-detected model — null says so
            // instead of implying "runs on nothing".
            vramRequiredMB: null,
            tags: const ['installed'],
            rating: ModelRecommendationRating.optimal,
            reason: 'Installato e pronto',
          ),
    ];
    return [...extras, ...catalog];
  }

  /// Names the server reports as installed, for badging.
  static Set<String> installedNames(List<OllamaModel> installed) {
    return installed.map((m) => m.name).toSet();
  }

  /// Se [model] è fra [installed]. Ollama sottintende `:latest`: chi ha
  /// salvato «qwen3» usa il modello che il server elenca come
  /// «qwen3:latest».
  static bool isInstalled(String model, Set<String> installed) {
    if (installed.contains(model)) return true;
    if (model.contains(':')) {
      return model.endsWith(':latest') &&
          installed.contains(model.substring(0, model.length - 7));
    }
    return installed.contains('$model:latest');
  }

  /// Il modello salvato è assente dal server che lo dovrebbe servire.
  ///
  /// Un elenco vuoto non prova niente — è anche ciò che si legge quando il
  /// server non risponde — quindi l'assenza si dichiara solo contro un
  /// elenco vero.
  static bool missingFromServer(String? model, List<OllamaModel> installed) {
    final name = model?.trim() ?? '';
    if (name.isEmpty || installed.isEmpty) return false;
    return !isInstalled(name, installedNames(installed));
  }

  /// Se a Ollama manca il modello che riceverebbe col motore scelto spento.
  ///
  /// Senza un modello di riserva il client gli manda il nome del modello
  /// primario (deepseek-v4-flash, qwen3.8-27b), che Ollama non ha: conta
  /// come mancante. Un elenco vuoto, invece, non prova niente. Vale solo
  /// quando la riserva è Ollama: Ollama ha DS4 come riserva, Personalizzato
  /// nessuna. La nota della card del motore in uso spento e il pallino della
  /// scheda AI leggono questa stessa regola: prima stava solo nella testata
  /// del motore di allora, e il pallino diceva «attivo» mentre la testata
  /// diceva che il modello mancava.
  static bool fallbackMissing(
    LocalAiTarget target,
    List<OllamaModel> ollamaInstalled,
  ) {
    if (target.fallbackBaseUrl != LocalAiPresets.ollamaBaseUrl) return false;
    final model = target.fallbackModel?.trim() ?? '';
    if (model.isEmpty) return true;
    return missingFromServer(model, ollamaInstalled);
  }
}
