import 'dart:io';

import '../features/voice/voice_key.dart';
import 'package:material_ui/material_ui.dart';

import '../features/dashboard/dashboard_screen.dart';
import '../features/onboarding/screens/setup_wizard_screen.dart';
import '../features/phone/phone_mic_screen.dart';

/// Which face of BrainiacPlus opens on this device.
///
/// One app, two faces. The desktop is an instrument panel meant for a desk:
/// a dual-pane file manager and a terminal are the wrong things to hand
/// someone holding a phone, and making them navigate past all of it to reach
/// the one screen the phone is good at is worse.
///
/// Pure and separate from `main.dart` on purpose — that file is locked, so
/// the change there stays a single line and the decision lives somewhere it
/// can be tested.
enum HomeFace {
  /// First run on a desktop: the wizard comes before anything.
  setupWizard,

  /// The full instrument panel.
  dashboard,

  /// The phone: microphone for the desktop, and in time the whole
  /// conversation.
  phone,
}

/// Decides the face from the two facts that matter.
///
/// The setup wizard is deliberately skipped on the phone: it configures a
/// local AI backend, project folders and a terminal — none of which exist on
/// the device it would be asking about.
HomeFace homeFaceFor({required bool isAndroid, required bool setupComplete}) {
  if (isAndroid) return HomeFace.phone;
  return setupComplete ? HomeFace.dashboard : HomeFace.setupWizard;
}

/// The widget for a face.
Widget homeScreenForFace(HomeFace face) => switch (face) {
  HomeFace.setupWizard => const SetupWizardScreen(),
  // Ctrl+M listens in every section (P5 v2): the dashboard stays mounted
  // under every page pushed above it, so its key handler covers them all.
  HomeFace.dashboard => const VoiceKeyHost(child: DashboardScreen()),
  HomeFace.phone => const PhoneMicScreen(),
};

/// Il tema della faccia: il telefono è sempre scuro (la sua grafica è pensata
/// su blu scuro), la plancia segue il sistema. Una regola sola per tutta
/// l'app, così le pagine aperte dal telefono (che non sono sotto la sua
/// schermata) prendono lo stesso tema.
ThemeMode themeModeFor({required bool isAndroid}) =>
    isAndroid ? ThemeMode.dark : ThemeMode.system;

/// Quello che `main.dart` usa per il tema.
ThemeMode themeModeForPlatform() => themeModeFor(isAndroid: Platform.isAndroid);

/// What `main.dart` calls.
Widget homeScreenForPlatform({required bool setupComplete}) =>
    homeScreenForFace(
      homeFaceFor(isAndroid: Platform.isAndroid, setupComplete: setupComplete),
    );
