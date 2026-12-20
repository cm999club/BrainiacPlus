import 'package:brainiac_plus/features/dashboard/dashboard_screen.dart';
import 'package:brainiac_plus/features/voice/voice_key.dart';
import 'package:brainiac_plus/features/onboarding/screens/setup_wizard_screen.dart';
import 'package:brainiac_plus/features/phone/phone_mic_screen.dart';
import 'package:brainiac_plus/routes/home_for_platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('quale faccia si apre', () {
    test('sul telefono si apre il telefono, non la plancia', () {
      // Un file manager a doppio pannello e un terminale sono le cose
      // sbagliate da mettere in mano a chi tiene uno schermo da sei pollici.
      expect(homeFaceFor(isAndroid: true, setupComplete: true), HomeFace.phone);
    });

    test('sul desktop configurato si apre la plancia', () {
      expect(
        homeFaceFor(isAndroid: false, setupComplete: true),
        HomeFace.dashboard,
      );
    });

    test('sul desktop non configurato viene prima la procedura guidata', () {
      expect(
        homeFaceFor(isAndroid: false, setupComplete: false),
        HomeFace.setupWizard,
      );
    });

    test('sul telefono la procedura guidata viene saltata', () {
      // Configura backend AI locale, cartelle di progetto e terminale:
      // nessuna delle tre esiste sul dispositivo che starebbe interrogando.
      expect(
        homeFaceFor(isAndroid: true, setupComplete: false),
        HomeFace.phone,
      );
    });

    test('ogni faccia ha una schermata, nessun caso scoperto', () {
      for (final face in HomeFace.values) {
        expect(() => homeScreenForFace(face), returnsNormally);
      }
    });

    test('le facce portano alle schermate giuste', () {
      expect(homeScreenForFace(HomeFace.phone), isA<PhoneMicScreen>());
      // The dashboard comes inside the app's voice key (P5 v2).
      final dashboard = homeScreenForFace(HomeFace.dashboard);
      expect(dashboard, isA<VoiceKeyHost>());
      expect((dashboard as VoiceKeyHost).child, isA<DashboardScreen>());
      expect(homeScreenForFace(HomeFace.setupWizard), isA<SetupWizardScreen>());
    });
  });

  test('il telefono è sempre scuro: il tema chiaro del sistema non entra', () {
    // Le barre, le icone e i campi della faccia telefono sono pensati su
    // fondo blu scuro: col tema chiaro diventavano neri su blu.
    expect(themeModeFor(isAndroid: true), ThemeMode.dark);
    expect(themeModeFor(isAndroid: false), ThemeMode.system);
  });
}
