import 'package:brainiac_plus/features/onboarding/controllers/setup_wizard_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('il completamento persiste tra istanze del controller', () async {
    final first = SetupWizardController();
    expect(await first.checkSetupCompleted(), isFalse);

    await first.markSetupCompleted();

    final second = SetupWizardController();
    expect(await second.checkSetupCompleted(), isTrue);
  });

  test('saltare e finire convergono sullo stesso flag', () async {
    final skipped = SetupWizardController();
    await skipped.skipWizard();
    expect(await SetupWizardController().checkSetupCompleted(), isTrue);

    SharedPreferences.setMockInitialValues({});
    final completed = SetupWizardController();
    await completed.completeWizard();
    expect(await SetupWizardController().checkSetupCompleted(), isTrue);
  });

  test('resetSetup azzera il flag e ripulisce le chiavi social del vecchio '
      'wizard rimaste su disco', () async {
    SharedPreferences.setMockInitialValues({
      'setup_completed': true,
      'setup_service_facebook_connected': true,
      'setup_service_instagram_connected': false,
      'una_chiave_qualsiasi': true,
    });

    await SetupWizardController().resetSetup();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('setup_completed'), isFalse);
    expect(
      prefs.getKeys().where((k) => k.startsWith('setup_service_')),
      isEmpty,
    );
    // Le chiavi altrui non si toccano.
    expect(prefs.getBool('una_chiave_qualsiasi'), isTrue);
  });

  test('la navigazione fa clamp ai due estremi, su sette tappe', () {
    final controller = SetupWizardController();
    expect(controller.state.totalSteps, 7);
    expect(controller.state.currentStep, 0);

    controller.previousStep();
    expect(controller.state.currentStep, 0);

    for (var i = 0; i < 10; i++) {
      controller.nextStep();
    }
    expect(controller.state.currentStep, 6);
  });
}
