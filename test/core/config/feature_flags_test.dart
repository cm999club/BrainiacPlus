import 'package:brainiac_plus/core/config/feature_flags.dart';
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('le tre schermate messe da parte non sono destinazioni valide', () {
    expect(isTabEnabled(NavigationService.tabTerminal), kTerminalEnabled);
    expect(isTabEnabled(NavigationService.tabAutomation), kAutomationsEnabled);
    expect(isTabEnabled(NavigationService.tabFiles), kFileManagerEnabled);
  });

  test('plancia e impostazioni restano sempre raggiungibili — anche se '
      'tutto il resto viene scaffalato', () {
    expect(isTabEnabled(NavigationService.tabDashboard), isTrue);
    expect(isTabEnabled(NavigationService.tabSettings), isTrue);
  });

  test('una scheda spenta ha un nome da dire a voce, una accesa no', () {
    expect(shelvedTabName(NavigationService.tabDashboard), isNull);
    expect(shelvedTabName(NavigationService.tabSettings), isNull);
    if (!kTerminalEnabled) {
      expect(shelvedTabName(NavigationService.tabTerminal), 'Il terminale');
    }
    if (!kFileManagerEnabled) {
      expect(shelvedTabName(NavigationService.tabFiles), 'Il file manager');
    }
  });
}
