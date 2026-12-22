import 'package:brainiac_plus/features/dashboard/widgets/hud/jarvis_state.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  JarvisPresence p({
    bool? up = true,
    bool failover = false,
    int queued = 0,
    int running = 0,
  }) => derivePresence(
    backendUp: up,
    failover: failover,
    queued: queued,
    running: running,
    backendLabel: 'DeepSeek DS4',
  );

  test('at rest: idle mood, honest listening line with the backend name', () {
    final presence = p();
    expect(presence.mood, JarvisMood.idle);
    expect(presence.line, 'Pronto · DeepSeek DS4 online');
  });

  test('backend down beats everything: alert with a way out', () {
    final presence = p(up: false, running: 2);
    expect(presence.mood, JarvisMood.alert);
    expect(presence.line, contains('non risponde'));
    expect(presence.line, contains(kSettingsEngine));
  });

  // Prima, con il primario giù e la riserva che rispondeva, la riga diceva
  // solo «non risponde — avvialo da Settings»: l'utente cercava di avviare
  // un motore mentre la chat gli rispondeva già da un altro.
  test('primario giù, riserva su: la riga nomina chi sta rispondendo', () {
    final presence = derivePresence(
      backendUp: false,
      fallbackUp: true,
      reserveLabel: 'Ollama',
      failover: false,
      queued: 0,
      running: 0,
      backendLabel: 'DwarfStar (DS4)',
    );
    expect(presence.mood, JarvisMood.alert);
    expect(presence.line, 'DwarfStar (DS4) non risponde: rispondo da Ollama');
  });

  test('primario e riserva giù: la riga dice come avviare quel motore', () {
    final presence = derivePresence(
      backendUp: false,
      fallbackUp: false,
      reserveLabel: 'DwarfStar (DS4)',
      startHint: 'avvialo con «ollama serve»',
      failover: false,
      queued: 0,
      running: 0,
      backendLabel: 'Ollama',
    );
    expect(presence.mood, JarvisMood.alert);
    expect(presence.line, 'Ollama non risponde — avvialo con «ollama serve»');
  });

  test('failover is an alert even while working', () {
    final presence = p(failover: true, running: 1);
    expect(presence.mood, JarvisMood.alert);
    expect(presence.line, 'Motore di riserva attivo');
  });

  test('failover names the engine that is answering', () {
    final presence = derivePresence(
      backendUp: true,
      failover: true,
      queued: 0,
      running: 0,
      backendLabel: 'DwarfStar (DS4)',
      fallbackLabel: 'Ollama',
    );
    expect(presence.mood, JarvisMood.alert);
    expect(
      presence.line,
      'Motore di riserva attivo: sto rispondendo da Ollama',
    );
    expect(presence.line, isNot(contains('Failover')));
  });

  test('working: thinking mood, agent count and queue tail', () {
    expect(p(running: 1).line, 'Sto lavorando: 1 agente attivo');
    expect(
      p(running: 2, queued: 3).line,
      'Sto lavorando: 2 agenti attivi · 3 in coda',
    );
    expect(p(running: 1).mood, JarvisMood.thinking);
  });

  test('queued only: thinking, about to start', () {
    expect(p(queued: 1).line, '1 agente in coda — parto a breve');
    expect(p(queued: 4).mood, JarvisMood.thinking);
  });

  test('first probe still in flight: warming up, not an alert', () {
    final presence = p(up: null);
    expect(presence.mood, JarvisMood.idle);
    expect(presence.line, 'Avvio i sensori…');
  });

  _vitalsTests();
}

void _vitalsTests() {
  group('i vitali arrivano al Core', () {
    test('il disco pieno alza l\'allarme e prende la riga', () {
      // Prima: con la root al 97% il ribbon diceva «CORE ONLINE» in quiete
      // e il conto lo facevi tu leggendo gli anelli.
      final presence = derivePresence(
        backendUp: true,
        failover: false,
        queued: 0,
        running: 0,
        backendLabel: 'Ollama',
        vitals: const ['Disco /home al 94% — 12 GB liberi su 200'],
      );

      expect(presence.mood, JarvisMood.alert);
      expect(presence.line, 'Disco /home al 94% — 12 GB liberi su 200');
    });

    test('un problema della macchina passa davanti al lavoro in corso', () {
      final presence = derivePresence(
        backendUp: true,
        failover: false,
        queued: 1,
        running: 3,
        backendLabel: 'Ollama',
        vitals: const ['Memoria al 96% — 1.2 GB liberi su 64'],
      );

      expect(presence.mood, JarvisMood.alert);
      expect(presence.line, startsWith('Memoria'));
      // Ma il conto degli agenti resta vero: i satelliti continuano a girare.
      expect(presence.running, 3);
      expect(presence.queued, 1);
    });

    test('il backend giù batte anche i vitali', () {
      final presence = derivePresence(
        backendUp: false,
        failover: false,
        queued: 0,
        running: 0,
        backendLabel: 'DeepSeek DS4',
        vitals: const ['Disco / al 99% — 1 GB liberi su 200'],
      );

      expect(presence.line, contains('DeepSeek DS4'));
    });

    test('senza vitali sopra soglia niente cambia', () {
      final presence = derivePresence(
        backendUp: true,
        failover: false,
        queued: 0,
        running: 0,
        backendLabel: 'Ollama',
      );
      expect(presence.mood, JarvisMood.idle);
    });
  });

  test('mentre risponde a voce: mente al lavoro e lo dice', () {
    final p = derivePresence(
      backendUp: true,
      failover: false,
      queued: 0,
      running: 0,
      backendLabel: 'DS4',
      voiceAnswering: true,
    );
    expect(p.mood, JarvisMood.thinking);
    expect(p.line, contains('rispondendo a voce'));
  });

  test('finestra di conversazione aperta: invita a continuare senza nome', () {
    final p = derivePresence(
      backendUp: true,
      failover: false,
      queued: 0,
      running: 0,
      backendLabel: 'DS4',
      voiceEngaged: true,
    );
    expect(p.mood, JarvisMood.idle);
    expect(p.line, contains('senza chiamarmi'));
  });

  test('gli alert vincono sempre sulla voce', () {
    final p = derivePresence(
      backendUp: false,
      failover: false,
      queued: 0,
      running: 0,
      backendLabel: 'DS4',
      voiceAnswering: true,
    );
    expect(p.mood, JarvisMood.alert);
  });

  test('fermo per una generazione: né guasto né riserva', () {
    final presence = derivePresence(
      backendUp: false,
      failover: false,
      queued: 0,
      running: 1,
      backendLabel: 'Qwen (llama.cpp)',
      fallbackUp: true,
      reserveLabel: 'Ollama',
      pausedLine: 'generazione in corso',
    );
    expect(presence.mood, JarvisMood.thinking);
    expect(presence.line, contains('generazione'));
    expect(presence.line, isNot(contains('Ollama')));
  });
}
