import 'package:brainiac_plus/features/ai_assistant/services/voice_commands.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('comandi riconosciuti', () {
    test('ogni comando ha almeno una frase che lo attiva', () {
      for (final command in VoiceCommand.values) {
        final phrases = commandPhrases[command];
        expect(phrases, isNotNull, reason: command.name);
        expect(phrases, isNotEmpty, reason: command.name);
        for (final phrase in phrases!) {
          expect(matchCommand(phrase), command, reason: phrase);
        }
      }
    });

    test('la punteggiatura e le maiuscole non contano', () {
      expect(matchCommand('Apri il terminale!'), VoiceCommand.openTerminal);
      expect(matchCommand('APRI LE IMPOSTAZIONI'), VoiceCommand.openSettings);
    });

    test('le cortesie intorno al comando non lo rompono', () {
      expect(
        matchCommand('per favore apri il terminale'),
        VoiceCommand.openTerminal,
      );
      expect(
        matchCommand('puoi aprire... apri le impostazioni grazie'),
        VoiceCommand.openSettings,
      );
    });
  });

  group('quello che NON deve attivare un comando', () {
    test('una domanda che nomina la cosa non è un ordine di aprirla', () {
      // La distinzione che tiene in piedi tutto il meccanismo: «cosa fa il
      // terminale» contiene «il terminale» ma è una domanda, e va al modello.
      expect(matchCommand('cosa fa il terminale su linux'), isNull);
      expect(
        matchCommand('spiegami come apri il terminale in una macchina remota'),
        isNull,
      );
      expect(
        matchCommand('mi servono le impostazioni di rete di questo pc'),
        isNull,
      );
    });

    test('una frase qualunque non attiva niente', () {
      for (final text in [
        'che ore sono',
        'scrivi una funzione che ordina una lista',
        'ricordami di comprare il latte',
        '',
        '   ',
      ]) {
        expect(matchCommand(text), isNull, reason: '«$text»');
      }
    });

    test('un ordine negato non è un ordine', () {
      // Agire su una negazione è il fallimento peggiore possibile di questo
      // meccanismo: fa esattamente il contrario di quello che è stato detto.
      expect(matchCommand('non apri il terminale'), isNull);
      expect(matchCommand('apri il terminale mai'), isNull);
      expect(matchCommand('non aprire il terminale'), isNull);
    });

    test('«smetti di ascoltare» resta un comando, non una negazione', () {
      // «smetti» nega un ordine di aprire qualcosa, ma È il comando di
      // chiudere l'orecchio: la regola vale per gli altri, non per sé stesso.
      expect(matchCommand('smetti di ascoltare'), VoiceCommand.stopListening);
    });
  });

  group('ambiguità', () {
    test('vince la frase più lunga, non l\'ordine della mappa', () {
      // «apri il file manager» contiene anche un aggancio più corto: deve
      // restare il file manager, non diventare un match casuale.
      expect(matchCommand('apri il file manager'), VoiceCommand.openFiles);
    });

    test('comandi diversi restano distinti', () {
      expect(matchCommand('apri il terminale'), VoiceCommand.openTerminal);
      expect(matchCommand('apri le impostazioni'), VoiceCommand.openSettings);
      expect(matchCommand('smetti di ascoltare'), VoiceCommand.stopListening);
      expect(matchCommand('taci'), VoiceCommand.beQuiet);
    });
  });

  group('conferme parlate', () {
    test('i comandi di navigazione confermano in una parola', () {
      for (final command in [
        VoiceCommand.openTerminal,
        VoiceCommand.openSettings,
        VoiceCommand.openFiles,
      ]) {
        expect(command.confirmation.split(' '), hasLength(1));
      }
    });

    test('«taci» non risponde: rispondere sarebbe disubbidire', () {
      expect(VoiceCommand.beQuiet.confirmation, isEmpty);
    });

    test('lo stato del sistema non ha conferma fissa: la risposta sono i '
        'numeri veri', () {
      expect(VoiceCommand.systemStatus.confirmation, isEmpty);
    });
  });
}
