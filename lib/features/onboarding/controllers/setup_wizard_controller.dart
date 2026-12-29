import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// La spina dorsale del wizard di primo avvio: avanzamento tra le sette
/// tappe (identità, servizi, cervello, voce, telefono, GitHub, postazione) e flag di completamento.
/// Ogni tappa legge i propri provider di stato REALI (backendStatus,
/// voiceStatus, autostart…) — qui non vive nessuna copia di quegli stati:
/// una copia sarebbe solo un'occasione per mentire.
class SetupWizardController extends StateNotifier<SetupWizardState> {
  SetupWizardController() : super(SetupWizardState.initial());

  /// Vero se il setup è già stato completato (o saltato) una volta.
  Future<bool> checkSetupCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    final completed = prefs.getBool('setup_completed') ?? false;
    state = state.copyWith(isSetupCompleted: completed);
    return completed;
  }

  Future<void> markSetupCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('setup_completed', true);
    state = state.copyWith(isSetupCompleted: true);
  }

  /// Riporta il primo avvio (debug o tour da rifare da zero). Ripulisce
  /// anche i flag `setup_service_*` del vecchio wizard social — chiavi
  /// rimaste orfane dal reset ONBOARD del 2026-09-13.
  Future<void> resetSetup() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('setup_completed', false);
    for (final key in prefs.getKeys()) {
      if (key.startsWith('setup_service_')) {
        await prefs.remove(key);
      }
    }
    state = SetupWizardState.initial();
  }

  void nextStep() {
    if (state.currentStep < state.totalSteps - 1) {
      state = state.copyWith(currentStep: state.currentStep + 1);
    }
  }

  void previousStep() {
    if (state.currentStep > 0) {
      state = state.copyWith(currentStep: state.currentStep - 1);
    }
  }

  /// Saltare e finire convergono: il wizard è una presentazione, mai un
  /// ostacolo — in entrambi i casi non si ripresenta da solo.
  Future<void> skipWizard() => markSetupCompleted();

  Future<void> completeWizard() => markSetupCompleted();
}

class SetupWizardState {
  final bool isSetupCompleted;
  final int currentStep;

  /// Identità, servizi, cervello, voce, telefono, GitHub, postazione.
  final int totalSteps;

  SetupWizardState({
    required this.isSetupCompleted,
    required this.currentStep,
    required this.totalSteps,
  });

  factory SetupWizardState.initial() =>
      SetupWizardState(isSetupCompleted: false, currentStep: 0, totalSteps: 7);

  SetupWizardState copyWith({bool? isSetupCompleted, int? currentStep}) {
    return SetupWizardState(
      isSetupCompleted: isSetupCompleted ?? this.isSetupCompleted,
      currentStep: currentStep ?? this.currentStep,
      totalSteps: totalSteps,
    );
  }
}

/// autoDispose: il passo corrente appartiene a UNA visita del wizard.
/// Tenuto in vita, «Rivedi la configurazione iniziale» riapriva la pagina 0
/// con l'intestazione ferma a «4 / 4», e «Inizia» saltava dritto
/// all'ultima tappa.
final setupWizardControllerProvider =
    StateNotifierProvider.autoDispose<SetupWizardController, SetupWizardState>(
      (ref) => SetupWizardController(),
    );
