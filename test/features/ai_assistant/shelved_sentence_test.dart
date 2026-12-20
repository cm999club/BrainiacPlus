// Cosa dice il Core a voce quando gli chiedi una scheda messa da parte: la
// frase concorda con il nome, che per le automazioni è plurale.
import 'package:brainiac_plus/core/navigation/navigation_service.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('le automazioni sono «messe», il terminale è «messo»', () {
    expect(
      shelvedSentence(NavigationService.tabAutomation, 'Le automazioni'),
      'Le automazioni sono messe da parte per ora.',
    );
    expect(
      shelvedSentence(NavigationService.tabTerminal, 'Il terminale'),
      'Il terminale è messo da parte per ora.',
    );
    expect(
      shelvedSentence(NavigationService.tabFiles, 'Il file manager'),
      'Il file manager è messo da parte per ora.',
    );
  });
}
