import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/models/automation_templates.dart';
import 'package:brainiac_plus/features/automation/services/automation_draft.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 9, 6, 12);

  group('la pianificazione si può scrivere in due modi', () {
    test('un cron valido passa così com\'è', () {
      const draft = AutomationDraft(name: 'x', schedule: '0 8 * * *');

      expect(draft.resolvedCron, '0 8 * * *');
      expect(draft.validate(), isEmpty);
    });

    test('«ogni mattina alle 8» diventa un cron', () {
      const draft = AutomationDraft(name: 'x', schedule: 'ogni mattina alle 8');

      expect(draft.resolvedCron, '0 8 * * *');
      expect(draft.validate(), isEmpty);
    });

    test('nessuna pianificazione = automazione manuale', () {
      const draft = AutomationDraft(name: 'x');

      expect(draft.resolvedCron, isNull);
      expect(draft.validate(), isEmpty);
      expect(draft.build(now: now, id: 'a1').triggerType, TriggerType.manual);
    });

    test('una frase incomprensibile viene detta, non ingoiata', () {
      // Il caso peggiore: sembra impostata e non scatta mai.
      const draft = AutomationDraft(name: 'x', schedule: 'quando mi va');

      expect(draft.resolvedCron, isNull);
      expect(draft.validate(), hasLength(1));
      expect(draft.validate().single, contains('quando mi va'));
    });

    test('un cron scritto male non passa per valido', () {
      const draft = AutomationDraft(name: 'x', schedule: '99 99 * * *');

      expect(draft.resolvedCron, isNull);
      expect(draft.validate(), isNotEmpty);
    });

    test('un campo di venti cifre si dice, non lancia', () {
      // Prima isValidCron lanciava FormatException: il motivo e i problemi
      // non arrivavano mai, e l'editor diventava un ErrorWidget.
      const text = '0 99999999999999999999 * * *';
      const draft = AutomationDraft(
        name: 'x',
        instruction: 'fai qualcosa',
        schedule: text,
      );

      expect(draft.resolvedCron, isNull);
      expect(
        draft.blockedReason(creating: true),
        'Non capisco «$text»: scegli un\'opzione o riscrivila',
      );
      expect(draft.validate(), hasLength(1));
      expect(draft.validate().single, contains(text));
    });

    test('una frase si capisce solo se dice quando e basta: le parole in '
        'più non si buttano in silenzio', () {
      // Il parser severo: quello che il ramo non ha letto non sparisce.
      for (final text in [
        'ogni giorno 8:30',
        'ogni giorno alle 9 per favore',
        'ogni giorno lavorativo alle 9',
        'ogni lunedì e giovedì',
      ]) {
        final draft = AutomationDraft(name: 'x', schedule: text);
        expect(draft.resolvedCron, isNull, reason: text);
        expect(draft.validate(), hasLength(1), reason: text);
      }
      expect(
        const AutomationDraft(schedule: 'ogni domenica sera').resolvedCron,
        '0 21 * * 0',
      );
    });

    test('la mezzanotte della sera di un giorno non si salva un giorno '
        'prima', () {
      // «Ogni lunedì sera alle 12» è la mezzanotte fra lunedì e martedì:
      // prima diventava l'ora 0 del lunedì, ventiquattr'ore prima, e lo
      // strumento della chat la salvava così.
      const draft = AutomationDraft(
        name: 'x',
        schedule: 'ogni lunedì sera alle 12',
      );
      expect(draft.resolvedCron, isNull);
      expect(draft.validate(), hasLength(1));
    });

    test('una data che non esiste non si salva: lo strumento della chat '
        'non risponde più «partirà da sola»', () {
      for (final text in ['0 0 30 2 *', '0 9 31 4,6,9,11 *']) {
        final draft = AutomationDraft(
          name: 'x',
          instruction: 'fai qualcosa',
          schedule: text,
        );
        expect(draft.validate(), [
          'Quella data non esiste: «$text» non partirebbe mai. Scegli un '
              'giorno che c\'è in ogni mese, o una frase come «ogni mattina '
              'alle 8».',
        ], reason: text);
      }
      // Il 31 c'è in sette mesi: parte, solo in quelli.
      expect(
        const AutomationDraft(name: 'x', schedule: '0 8 31 * *').validate(),
        isEmpty,
      );
    });
  });

  test('senza nome non si salva', () {
    const draft = AutomationDraft(name: '   ');

    expect(draft.validate().first, contains('nome'));
  });

  group('l\'automazione costruita è eseguibile davvero', () {
    test('un\'istruzione arriva dove il motore la legge', () {
      const draft = AutomationDraft(
        name: 'Controllo mattutino',
        instruction: 'Controlla i miei progetti e dimmi cosa è rosso',
        schedule: 'ogni mattina alle 8',
      );

      final automation = draft.build(now: now, id: 'a1');

      // Il test forte: agentPromptOf è la funzione che il motore usa per
      // decidere se dispacciare all'agente. Prima nessuna superficie
      // dell'app sapeva scrivere quel campo.
      expect(
        agentPromptOf(automation),
        'Controlla i miei progetti e dimmi cosa è rosso',
      );
      expect(automation.cronSchedule, '0 8 * * *');
      expect(automation.triggerType, TriggerType.scheduled);
      expect(automation.status, AutomationStatus.scheduled);
      expect(draft.isRunnable, isTrue);
    });

    test('senza istruzione il motore non la dispaccia', () {
      const draft = AutomationDraft(name: 'solo descrizione');

      expect(agentPromptOf(draft.build(now: now, id: 'a1')), isNull);
      expect(draft.isRunnable, isFalse);
    });

    test('la cartella di progetto arriva al motore', () {
      const draft = AutomationDraft(
        name: 'x',
        instruction: 'lancia i test',
        projectPath: '/home/x/sviluppo/app',
      );

      final automation = draft.build(now: now, id: 'a1');

      expect(automation.config['projectPath'], '/home/x/sviluppo/app');
    });

    test('non attiva nasce in pausa, non pianificata', () {
      const draft = AutomationDraft(
        name: 'x',
        schedule: '0 8 * * *',
        isActive: false,
      );

      final automation = draft.build(now: now, id: 'a1');

      expect(automation.isActive, isFalse);
      expect(automation.status, AutomationStatus.paused);
    });
  });

  group('modificare un\'automazione non ne cancella la storia', () {
    final original = Automation(
      id: 'esistente',
      name: 'Vecchio nome',
      description: 'vecchia',
      category: AutomationCategory.monitoring,
      service: ServiceProvider.custom,
      config: const {'prompt': 'istruzione vecchia'},
      cronSchedule: '0 3 * * *',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
      executionCount: 12,
      successCount: 9,
      failureCount: 3,
      lastRun: DateTime(2026, 9, 5),
    );

    test('i campi si riportano nel modulo', () {
      final draft = AutomationDraft.from(original);

      expect(draft.name, 'Vecchio nome');
      expect(draft.instruction, 'istruzione vecchia');
      expect(draft.schedule, '0 3 * * *');
      expect(draft.category, AutomationCategory.monitoring);
    });

    test('id, data di creazione e contatori sopravvivono', () {
      final draft = AutomationDraft.from(
        original,
      ).copyWith(name: 'Nuovo nome', schedule: 'ogni mattina alle 8');

      final edited = draft.build(now: now, id: 'ignorato', original: original);

      expect(edited.id, 'esistente');
      expect(edited.createdAt, DateTime(2026, 1, 1));
      expect(edited.updatedAt, now);
      expect(edited.executionCount, 12);
      expect(edited.successCount, 9);
      expect(edited.lastRun, DateTime(2026, 9, 5));
      expect(edited.name, 'Nuovo nome');
      expect(edited.cronSchedule, '0 8 * * *');
    });

    test('cancellare l\'istruzione la toglie davvero dal config', () {
      // Con un semplice spread del config precedente, l'istruzione
      // cancellata sarebbe rimasta quella di prima.
      final draft = AutomationDraft.from(original).copyWith(instruction: '');

      final edited = draft.build(now: now, id: 'x', original: original);

      expect(edited.config.containsKey('prompt'), isFalse);
      expect(agentPromptOf(edited), isNull);
    });

    test('togliere la pianificazione la rende manuale, stato compreso', () {
      final draft = AutomationDraft.from(original).copyWith(schedule: '');

      final edited = draft.build(now: now, id: 'x', original: original);

      expect(edited.cronSchedule, isNull);
      expect(edited.triggerType, TriggerType.manual);
      // Portarsi dietro lo «scheduled» di prima faceva dire alla scheda «in
      // attesa» a un'automazione che non aspettava più niente.
      expect(edited.status, AutomationStatus.idle);
      expect(edited.status, isNot(AutomationStatus.scheduled));
    });
  });

  group('il wizard porta la sua configurazione senza perdere il prompt', () {
    test('extraConfig si fonde, e le chiavi del draft vincono', () {
      const draft = AutomationDraft(
        name: 'x',
        instruction: 'quella giusta',
        schedule: '0 8 * * *',
      );

      final automation = draft.build(
        now: now,
        id: 'a1',
        extraConfig: const {
          'mode': 'hybrid',
          'templateId': 'tmpl_x',
          // Un extraConfig che porta un prompt vecchio non deve vincere su
          // quello che la persona ha appena scritto.
          'prompt': 'quella sbagliata',
        },
      );

      expect(agentPromptOf(automation), 'quella giusta');
      expect(automation.config['mode'], 'hybrid');
      expect(automation.config['templateId'], 'tmpl_x');
    });

    test('senza istruzione, un prompt di template sopravvive', () {
      // Il caso «uso un template eseguibile e non tocco l'istruzione».
      const draft = AutomationDraft(name: 'x');

      final automation = draft.build(
        now: now,
        id: 'a1',
        extraConfig: const {'prompt': 'quella del template'},
      );

      expect(agentPromptOf(automation), 'quella del template');
    });
  });

  group('partire da un modello', () {
    test('il modulo porta istruzione, quando e nome del modello; le note '
        'restano vuote', () {
      final template = AutomationTemplates.runnable.firstWhere(
        (t) => t.id == 'tmpl_weekly_digest',
      );

      final draft = AutomationDraft.fromTemplate(template);

      expect(draft.name, 'Riepilogo della settimana');
      // Le note sono di chi la crea (spec §5): prima «Usa questo modello»
      // ci copiava il testo della scheda.
      expect(template.description, isNotEmpty);
      expect(draft.description, isEmpty);
      expect(draft.instruction, template.prompt);
      expect(draft.schedule, '0 18 * * 5');
      expect(draft.category, AutomationCategory.reporting);
      expect(draft.service, ServiceProvider.custom);
      expect(draft.isActive, isTrue);
      expect(draft.projectPath, isNull);
    });

    test('ogni modello eseguibile dà un\'automazione che parte', () {
      // L'editor mostra esattamente cosa farà: quello che crea deve essere
      // ciò che il motore consegna all'agente, con la stessa pianificazione.
      for (final template in AutomationTemplates.runnable) {
        final draft = AutomationDraft.fromTemplate(template);
        final automation = draft.build(now: now, id: 'a1');

        expect(
          draft.blockedReason(creating: true),
          isNull,
          reason: template.id,
        );
        expect(agentPromptOf(automation), template.prompt, reason: template.id);
        expect(automation.cronSchedule, template.cronSchedule);
        expect(automation.status, AutomationStatus.scheduled);
        expect(automation.description, isEmpty, reason: template.id);
      }
    });

    test('un modello di servizio arriva senza istruzione, e si dice', () {
      final template = AutomationTemplates.all.firstWhere(
        (t) => t.id == 'tmpl_instagram_daily',
      );

      final draft = AutomationDraft.fromTemplate(template);

      expect(draft.instruction, isEmpty);
      // Le automazioni nuove sono tutte «custom»: Instagram non lo esegue
      // nessuno.
      expect(draft.service, ServiceProvider.custom);
      expect(draft.blockedReason(creating: true), 'Scrivi cosa deve fare');
    });
  });

  group('il nome proposto', () {
    String suggested(String instruction) =>
        AutomationDraft(instruction: instruction).suggestedName;

    test('le prime parole della prima frase, con la maiuscola', () {
      expect(
        suggested(
          'Controlla i progetti nel workspace. Per ognuno guarda lo stato.',
        ),
        'Controlla i progetti nel workspace',
      );
      expect(suggested('lancia i test'), 'Lancia i test');
      expect(suggested('è ora di fare il backup'), 'È ora di fare il backup');
    });

    test('entro 40 caratteri, tagliando tra due parole', () {
      final name = suggested(
        'Controlla lo spazio libero sui dischi montati e dimmi cosa occupa',
      );
      expect(name, 'Controlla lo spazio libero sui dischi');
      expect(name.length, lessThanOrEqualTo(40));
    });

    test('in fondo né punteggiatura né parole appese', () {
      expect(
        suggested(
          'ogni mattina guarda i miei progetti e dimmi quali hanno test rossi',
        ),
        'Ogni mattina guarda i miei progetti',
      );
      expect(suggested('Fai il backup!!!'), 'Fai il backup');
      expect(suggested('Controlla i progetti, poi'), 'Controlla i progetti');
      expect(suggested('Rispondi solo con: OK'), 'Rispondi solo con: OK');
    });

    test('un punto dentro una parola non chiude la frase', () {
      expect(
        suggested('Apri main.dart e dimmi cosa fa'),
        'Apri main.dart e dimmi cosa fa',
      );
    });

    test('un elenco numerato non si ferma al numero', () {
      // Il punto di «1.» chiudeva la «frase»: il nome era «1».
      expect(
        suggested('1. Controlla i progetti\n2. Dimmi quali hanno test rossi'),
        'Controlla i progetti',
      );
      expect(suggested('2) Lancia i test'), 'Lancia i test');
      expect(suggested('• Riassumi la giornata'), 'Riassumi la giornata');
      // Un numero che non segna un elenco resta.
      expect(
        suggested('2 volte al giorno guarda i log'),
        '2 volte al giorno guarda i log',
      );
    });

    test('un esempio è un dettaglio, e il suo punto non chiude la frase', () {
      // Prima: «Controlla l'ultima build, es».
      expect(
        suggested('Controlla l\'ultima build, es. quella di ieri'),
        'Controlla l\'ultima build',
      );
      expect(
        suggested('Aggiorna le dipendenze (ad es. pub outdated) e dimmi'),
        'Aggiorna le dipendenze',
      );
      expect(
        suggested('Riassumi i log, p.es. quelli di ieri'),
        'Riassumi i log',
      );
      expect(
        suggested('Riassumi i log, e.g. quelli di ieri'),
        'Riassumi i log',
      );
      // Attaccata a una parola non è un'abbreviazione: è un nome di file.
      expect(suggested('Apri test.es. Poi dimmi cosa fa'), 'Apri test.es');
    });

    test('virgolette ed elenchi davanti si tolgono, con la loro chiusura', () {
      expect(suggested('«Riassumi la giornata»'), 'Riassumi la giornata');
      expect(suggested('"Riassumi la giornata"'), 'Riassumi la giornata');
      expect(suggested('- riassumi la giornata'), 'Riassumi la giornata');
      // Una coppia intera resta: è parte del nome.
      expect(suggested('Scrivi «ciao» a tutti'), 'Scrivi «ciao» a tutti');
      expect(suggested('Lancia i test (unit)'), 'Lancia i test (unit)');
    });

    test('una parola sola più lunga di 40 si taglia lì', () {
      final name = suggested('a' * 60);
      expect(name, 'A${'a' * 39}');
    });

    test('vuoto senza istruzione', () {
      expect(suggested(''), '');
      expect(suggested('   '), '');
      expect(suggested('...'), '');
    });

    test('tagliato, finisce dove finisce una proposizione: il banco dei '
        'test', () {
      // Prima: «Guarda i progetti e dimmi quali hanno», un verbo appeso.
      expect(
        suggested('guarda i progetti e dimmi quali hanno test rossi'),
        'Guarda i progetti',
      );
    });

    test('i quattro modelli eseguibili', () {
      final names = {
        for (final t in AutomationTemplates.runnable)
          t.id: suggested(t.prompt!),
      };

      expect(names, {
        'tmpl_projects_checkup': 'Controlla i progetti nel workspace',
        'tmpl_disk_watch': 'Controlla lo spazio libero sui dischi',
        // «Per ogni progetto nel workspace, …» non dice cosa fa: conta la
        // proposizione dopo la virgola.
        'tmpl_weekly_digest': 'Leggi i commit degli ultimi sette giorni',
        'tmpl_dependency_check': 'Controlla se ci sono dipendenze',
      });
    });

    test('istruzioni come le scrive chi usa l\'app', () {
      const cases = {
        // Corta: com'è.
        'backup': 'Backup',
        'lancia i test e poi dimmi': 'Lancia i test e poi dimmi',
        // Più proposizioni: quante ne stanno intere, senza un verbo appeso.
        'Scarica gli ultimi log del server e cerca errori critici':
            'Scarica gli ultimi log del server',
        'Controlla lo stato dei servizi e dimmi, se qualcosa è giù, come '
                'ripartirlo':
            'Controlla lo stato dei servizi',
        // Un'apertura che non dice cosa fare («Se…», «Ogni lunedì…»): conta
        // quello che fa.
        'Se la GPU è libera, riavvia il container llamacpp e avvisami':
            'Riavvia il container llamacpp',
        'Ogni lunedì alle 9, prepara il report settimanale per il team di '
                'sviluppo':
            'Prepara il report settimanale',
        // Una proposizione sola più lunga del nome: tra due parole, e la
        // subordinata tagliata a metà va via.
        'Elenca i file più grandi che occupano spazio nella home':
            'Elenca i file più grandi',
        'Riavvia il container llamacpp se la GPU è libera':
            'Riavvia il container llamacpp',
        'Controlla ogni mattina che i backup notturni siano andati a buon '
                'fine':
            'Controlla ogni mattina',
        'Pulisci la cache di build per liberare spazio sul disco':
            'Pulisci la cache di build',
        'Fai un riepilogo delle email non lette arrivate stanotte':
            'Fai un riepilogo delle email non lette',
        // Se togliere la subordinata lascia un verbo nudo, resta.
        'Dimmi quali progetti hanno test rossi in questo momento':
            'Dimmi quali progetti hanno test rossi',
        // I due punti: davanti a un elenco ci si ferma lì; davanti al resto
        // della frase no, se prima resta una preposizione.
        'Controlla questi progetti: rete7, brainiac e verdeurbano':
            'Controlla questi progetti',
        'Rispondi solo con: OK se va tutto bene, altrimenti con l\'errore':
            'Rispondi solo con: OK se va tutto bene',
      };
      cases.forEach((instruction, name) {
        final got = suggested(instruction);
        expect(got, name, reason: instruction);
        expect(got.length, lessThanOrEqualTo(40), reason: instruction);
      });
    });

    test('un nome che dice solo quando non è un nome: conta l\'azione', () {
      // Prima, senza la virgola dopo il «quando», il taglio toglieva il
      // comando e restava solo l'ora: «Ogni sera alle 22», «Ogni lunedì alle
      // 9», «Domenica mattina».
      const cases = {
        'Ogni sera alle 22 controlla che il container SearXNG sia in '
                'esecuzione':
            'Controlla che il container SearXNG',
        'Ogni lunedì alle 9 controlla gli aggiornamenti di sicurezza di '
                'Ubuntu':
            'Controlla gli aggiornamenti di sicurezza',
        'Domenica mattina ricordami di fare il backup del telefono':
            'Ricordami di fare il backup del telefono',
        // Un'apertura che dice qualcosa (una condizione) resta: non è solo
        // un'ora.
        'Quando il disco supera il 90 per cento avvisami con una notifica':
            'Quando il disco supera il 90 per cento',
        // Il quando che sta nel nome insieme all'azione resta.
        'Ogni mattina alle 8 guarda i progetti e dimmi quali hanno test '
                'rossi':
            'Ogni mattina alle 8 guarda i progetti',
      };
      cases.forEach((instruction, name) {
        final got = suggested(instruction);
        expect(got, name, reason: instruction);
        expect(got.length, lessThanOrEqualTo(40), reason: instruction);
      });
    });

    test('in fondo né una preposizione né un verbo corto appesi', () {
      // «senza», «verso», «entro»… e «fare», «devo»: la regola degli
      // infiniti guardava solo le parole da cinque lettere in su, e i
      // servili solo alla seconda e alla terza persona.
      const cases = {
        'Di notte aggiorna i pacchetti apt senza chiedere conferma':
            'Di notte aggiorna i pacchetti apt',
        'Sposta i file vecchi di download verso il disco esterno':
            'Sposta i file vecchi di download',
        'Fai il backup dei file di casa entro mezzanotte di oggi':
            'Fai il backup dei file di casa',
        'Ogni sera ricordami cosa devo fare domani mattina con il team':
            'Ricordami cosa devo fare domani mattina',
      };
      cases.forEach((instruction, name) {
        final got = suggested(instruction);
        expect(got, name, reason: instruction);
        expect(got.length, lessThanOrEqualTo(40), reason: instruction);
      });
    });

    test('in fondo né un possessivo, né un dimostrativo, né «ogni», né un '
        '«più» senza il suo «di»', () {
      // Prima cinque istruzioni su dodici, di quelle che si scrivono ogni
      // giorno, davano un nome che finiva su una parola appesa: «… della
      // mia», «… questa», «… più», «… di quello».
      const cases = {
        'Leggi le email non lette della mia casella e dimmi quali sono '
                'urgenti':
            'Leggi le email non lette',
        'Elenca i file più grandi della mia cartella Download':
            'Elenca i file più grandi',
        'Riassumi cosa è cambiato questa settimana nei miei progetti':
            'Riassumi cosa è cambiato',
        'Guarda le notizie di tecnologia più importanti di oggi e fammi un '
                'riassunto':
            'Guarda le notizie di tecnologia',
        'Scrivi un rapporto di quello che ho fatto questa settimana':
            'Scrivi un rapporto',
      };
      cases.forEach((instruction, name) {
        final got = suggested(instruction);
        expect(got, name, reason: instruction);
        expect(got.length, lessThanOrEqualTo(40), reason: instruction);
      });
    });

    test('«tutti» e «di più» chiudono una frase, e restano', () {
      const cases = {
        'Manda il riepilogo a tutti': 'Manda il riepilogo a tutti',
        'Manda un saluto di buongiorno a tutti nel gruppo':
            'Manda un saluto di buongiorno a tutti',
        'Dimmi quali progetti occupano di più':
            'Dimmi quali progetti occupano di più',
        'Dimmi quali progetti occupano di più spazio nella home':
            'Dimmi quali progetti occupano di più',
      };
      cases.forEach((instruction, name) {
        expect(suggested(instruction), name, reason: instruction);
      });
    });

    test('«più» dopo un «non» e «loro» da pronome chiudono la frase, e '
        'restano', () {
      // Prima «più» andava via da ogni nome senza il suo «di», anche da uno
      // che stava nei 40 caratteri: «Dimmi se il backup non parte più»
      // diventava «Dimmi se il backup non parte», il contrario. E «loro»
      // andava via anche da pronome: «Manda il riepilogo a loro» diventava
      // «Manda il riepilogo».
      for (final instruction in [
        'Dimmi se il backup non parte più',
        'Cancella i log che non servono più',
        'Avvisami se il sito non risponde più',
        'Manda il riepilogo a loro',
        'Dimmi chi consuma di più',
      ]) {
        expect(suggested(instruction), instruction, reason: instruction);
      }
    });

    test('tagliato a 40 caratteri, «più» e «meno» dopo un «non» restano solo '
        'dove la frase finiva', () {
      // Il taglio può cadere subito dopo «più» o «meno». Se dopo veniva un
      // «di», un articolo o una parola piena, il resto è andato via: «non
      // sono più» diceva il contrario di «non sono più rossi», e il verbo
      // restava senza il suo complemento. Allora vanno via, col verbo e il
      // «non». Dove dopo cominciava altro («da quando…») la frase era finita,
      // e restano.
      const cases = {
        'Dimmi se i test di rete7 non sono più rossi dopo il merge':
            'Dimmi se i test di rete7',
        'Dimmi se la build di rete7 non è più veloce di quella di ieri':
            'Dimmi se la build di rete7',
        'Controlla che la RAM libera non sia meno del 20 % e avvisami':
            'Controlla che la RAM libera',
        'Controlla che il server non sia più lento di ieri sera alle 9':
            'Controlla che il server',
        'Avvisami quando il disco non ha più spazio':
            'Avvisami quando il disco',
        // Qui il taglio cade dopo il «di», che va via per primo.
        'Avvisa se i test rossi non sono più di 10 al giorno':
            'Avvisa se i test rossi',
        'Dimmi se i test di rete7 non sono più di 10 dopo il merge':
            'Dimmi se i test di rete7',
        // Dopo «più» comincia un'altra cosa: «non parte più» è finita.
        'Dimmi se il backup non parte più da quando ho aggiornato il server':
            'Dimmi se il backup non parte più',
      };
      cases.forEach((instruction, name) {
        final got = suggested(instruction);
        expect(got, name, reason: instruction);
        expect(got.length, lessThanOrEqualTo(40), reason: instruction);
      });
    });

    test('il «non» conta solo nella sua proposizione, e «loro» da '
        'possessivo resta appeso', () {
      // Dopo una virgola o una parola che apre un'altra proposizione, il
      // «non» di prima non regge il «più» in fondo.
      expect(
        suggested('Se non è pieno, dimmi chi cresce più'),
        'Se non è pieno, dimmi chi cresce',
      );
      expect(
        suggested('Non spegnerlo e dimmi chi cresce più'),
        'Non spegnerlo e dimmi chi cresce',
      );
      // Dopo un articolo o una preposizione articolata «loro» aspetta il suo
      // nome: tagliato lì, va via, con quello che lo reggeva.
      expect(
        suggested('Riassumi le email dei clienti della loro azienda'),
        'Riassumi le email dei clienti',
      );
    });

    test('un «oppure» fra due cose non taglia via la seconda', () {
      // Prima: «Rispondi solo con: OK», che diceva il contrario
      // dell'istruzione. Fra due azioni invece taglia, come «e».
      expect(
        suggested(
          'Rispondi solo con: OK oppure KO a seconda che il server sia acceso',
        ),
        'Rispondi solo con: OK oppure KO',
      );
      expect(
        suggested(
          'Riavvia il container di Ollama oppure avvisami se non risponde più',
        ),
        'Riavvia il container di Ollama',
      );
    });
  });

  group('cosa impedisce di salvare', () {
    test('creando serve l\'istruzione, modificando no', () {
      const draft = AutomationDraft(name: 'x');

      expect(draft.blockedReason(creating: true), 'Scrivi cosa deve fare');
      // Modificando la si può svuotare: finisce tra quelle da sistemare.
      expect(draft.blockedReason(creating: false), isNull);
    });

    test('una pianificazione non capita blocca, con il testo', () {
      const draft = AutomationDraft(
        name: 'x',
        instruction: 'fai qualcosa',
        schedule: '  quando mi va ',
      );

      expect(
        draft.blockedReason(creating: true),
        'Non capisco «quando mi va»: scegli un\'opzione o riscrivila',
      );
    });

    test('una data che non esiste blocca anche lei', () {
      const draft = AutomationDraft(
        name: 'x',
        instruction: 'fai qualcosa',
        schedule: '0 0 30 2 *',
      );

      expect(
        draft.blockedReason(creating: true),
        '«0 0 30 2 *» non scatta mai: scegli un\'opzione o riscrivila',
      );
    });

    test('senza nome basta l\'istruzione, che ne propone uno', () {
      const draft = AutomationDraft(instruction: 'lancia i test');

      expect(draft.suggestedName, 'Lancia i test');
      expect(draft.blockedReason(creating: true), isNull);
    });

    test('senza nome né istruzione, modificando, serve il nome', () {
      const draft = AutomationDraft(schedule: '0 8 * * *');

      expect(
        draft.blockedReason(creating: false),
        'Dai un nome all\'automazione',
      );
    });

    test('il primo motivo, uno solo', () {
      const draft = AutomationDraft(schedule: 'quando mi va');

      expect(draft.blockedReason(creating: true), 'Scrivi cosa deve fare');
      expect(
        draft.blockedReason(creating: false),
        startsWith('Non capisco «quando mi va»'),
      );
    });

    test('tutto a posto: null', () {
      const draft = AutomationDraft(
        name: 'Controllo',
        instruction: 'Controlla i progetti',
        schedule: 'ogni mattina alle 8',
      );

      expect(draft.blockedReason(creating: true), isNull);
      expect(draft.blockedReason(creating: false), isNull);
      // validate() resta quello di prima.
      expect(draft.validate(), isEmpty);
    });
  });
}
