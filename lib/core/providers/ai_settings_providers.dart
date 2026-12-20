import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/hardware_detection_service.dart';
import '../services/local_ai_installer.dart';
import '../services/model_suggestions_service.dart';
import '../services/ollama_service.dart' show OllamaService, OllamaModel;

/// Hardware detection service provider
final hardwareDetectionProvider = Provider<HardwareDetectionService>((ref) {
  return HardwareDetectionService();
});

/// Hardware info provider
final hardwareInfoProvider = FutureProvider<HardwareInfo>((ref) async {
  final service = ref.watch(hardwareDetectionProvider);
  return service.getHardwareInfo();
});

/// Hardware summary provider
final hardwareSummaryProvider = FutureProvider<String>((ref) async {
  final service = ModelSuggestionsService();
  return service.getHardwareSummary();
});

/// Model suggestions service provider
final modelSuggestionsProvider = Provider<ModelSuggestionsService>((ref) {
  return ModelSuggestionsService();
});

/// Il client con cui «Prova la connessione» chiama il server scritto.
///
/// Un provider e non un `OllamaService(...)` diretto nella scheda: così un
/// test può dire «raggiungibile» o «no» senza un server vero, e verificare
/// dove finisce la risposta.
final ollamaServiceFactoryProvider =
    Provider<OllamaService Function(String baseUrl)>(
      (ref) =>
          (url) => OllamaService(baseUrl: url),
    );

/// Chi installa o aggiorna Ollama per la scheda AI. I modelli si scaricano
/// con l'API di Ollama (ollamaPullClientProvider), non da qui.
///
/// Un provider perché un test possa fingere l'installazione senza lanciare
/// un processo vero: farlo davvero bloccava `flutter test`.
final localAiInstallerProvider = Provider<LocalAiInstaller>(
  (ref) => const LocalAiInstaller(),
);

/// All available models from Ollama (cached with invalidation)
final ollamaAvailableModelsProvider =
    FutureProvider.family<List<OllamaModel>, String>((ref, baseUrl) async {
      final service = OllamaService(baseUrl: baseUrl);
      try {
        return await service.listModelsDetailed();
      } catch (e) {
        return []; // Return empty list if Ollama not available
      }
    });

/// Recommended models based on hardware
final recommendedModelsProvider = FutureProvider<List<OllamaModelInfo>>((
  ref,
) async {
  final service = ref.watch(modelSuggestionsProvider);
  return service.getRecommendedModels(limit: 5);
});

/// All models rated for current hardware
final allRatedModelsProvider = FutureProvider<List<OllamaModelInfo>>((
  ref,
) async {
  final service = ref.watch(modelSuggestionsProvider);
  return service.getAllModelsRated();
});

/// Model info provider by name
final modelInfoProvider = Provider.family<OllamaModelInfo?, String>((
  ref,
  modelName,
) {
  final service = ModelSuggestionsService();
  final allModels = service.getAllModels();
  try {
    return allModels.firstWhere(
      (m) => m.name == modelName || m.displayName == modelName,
    );
  } catch (e) {
    return null;
  }
});
