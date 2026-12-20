import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/model_params/model_profile.dart' show ModelUse;
import '../../../core/services/automation_assistant_service.dart';
import '../../settings/providers/llm_client_provider.dart';
import '../../settings/providers/model_params_provider.dart';

/// Provider for AutomationAssistantService.
///
/// Uses the shared LLM client so automation suggestions follow the same
/// backend preset (Ollama / DS4 / custom) and failover as the AI chat —
/// this used to spin up its own client with a hardcoded model.
final automationAssistantServiceProvider = Provider<AutomationAssistantService>(
  (ref) {
    // The parameters are read at each call from the source, never watched:
    // a slider in Impostazioni → Motore → Parametri del modello must not
    // rebuild the service.
    final source = ref.read(modelParamsSourceProvider);
    return AutomationAssistantService(
      ollama: ref.watch(llmClientProvider),
      params: () => source(ModelUse.automationAssistant),
    );
  },
);
