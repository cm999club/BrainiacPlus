import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/automation/services/automation_origin.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/automation/services/cron_schedule.dart';
import 'package:flutter_test/flutter_test.dart';

// Martedì 3 novembre 2026, mezzogiorno.
final now = DateTime(2026, 11, 3, 12);

Automation automation({
  String? cron = '0 8 * * *',
  bool active = true,
  AutomationStatus? status,
  Map<String, dynamic> config = const {'prompt': 'Controlla i miei progetti'},
}) => Automation(
  id: 'a1',
  name: 'Controllo mattutino',
  description: '',
  category: AutomationCategory.custom,
  service: ServiceProvider.custom,
  cronSchedule: cron,
  isActive: active,
  status:
      status ??
      (!active
          ? AutomationStatus.paused
          : cron == null
          ? AutomationStatus.idle
          : AutomationStatus.scheduled),
  config: config,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

AutomationRunState stateOf(
  Automation a, {
  AutomationGate gate = AutomationGate.open,
  LastRun? lastRun,
}) => automationRunState(a, gate: gate, now: now, lastRun: lastRun);

const autonomyOff = AutomationGate(
  featureEnabled: true,
  autonomyAllows: false,
  switchOn: true,
);
const switchOff = AutomationGate(
  featureEnabled: true,
  autonomyAllows: true,
  switchOn: false,
);
const featureOff = AutomationGate(
  featureEnabled: false,
  autonomyAllows: true,
  switchOn: true,
);
const allClosed = AutomationGate(
  featureEnabled: false,
  autonomyAllows: false,
  switchOn: false,
);

LastRun last(AutomationRunOutcome outcome) =>
    LastRun(outcome: outcome, at: DateTime(2026, 11, 3, 8), reason: 'motivo');

void main() {
  group('pianificata, e niente la ferma', () {
    test('dice quando parte la prossima volta', () {
      final state = stateOf(automation());

      expect(state.block, isNull);
      expect(state.nextRun, DateTime(2026, 11, 4, 8));
      expect(state.group, AutomationGroup.active);
      expect(state.stateWord, 'Pianificata');
      expect(
        state.scheduleLine,
        'Ogni giorno alle 08:00 · prossima domani alle 08:00',
      );
      expect(state.blockSentence, isNull);
      expect(state.statusSentence, 'Partirà domani alle 08:00.');
    });

    test('la prossima è quella dello scheduler', () {
      for (final cron in ['*/5 * * * *', '0 20 * * *', '0 9 * * 1']) {
        final state = stateOf(automation(cron: cron));
        expect(state.nextRun, nextFireAfter(cron, now), reason: cron);
      }
      expect(
        stateOf(automation(cron: '0 20 * * *')).scheduleLine,
        'Ogni giorno alle 20:00 · prossima oggi alle 20:00',
      );
      expect(
        stateOf(automation(cron: '0 9 * * 1')).scheduleLine,
        'Ogni lunedì alle 09:00 · prossima lunedì alle 09:00',
      );
    });

    test('un cron valido che non si dice in parole è «Su misura», come '
        'nell\'editor: mai il cron nudo', () {
      // Prima la riga, il nome per Orca e la testata dello storico dicevano
      // «Con la pianificazione «0 9 1-7 * 1»» (spec §5: mai il cron nudo).
      for (final cron in ['0 9 1-7 * 1', '0 9 1 1 *', '*/7 9-17 * * *']) {
        final state = stateOf(automation(cron: cron));
        expect(state.block, isNull, reason: cron);
        expect(state.nextRun, isNotNull, reason: cron);
        expect(
          state.scheduleLine,
          startsWith('Su misura · prossima '),
          reason: cron,
        );
        expect(state.scheduleLine, isNot(contains('«')), reason: cron);
      }
      // Quello che non si capisce si cita ancora: l'ha scritto chi lo legge.
      expect(
        stateOf(automation(cron: 'quando mi va')).scheduleLine,
        'Non partirà: non capisco la pianificazione «quando mi va»',
      );
    });

    test('la pianificazione si legge senza gli spazi ai lati', () {
      final state = stateOf(automation(cron: '  0 8 * * *  '));
      expect(state.cron, '0 8 * * *');
      expect(state.block, isNull);
    });
  });

  group('i blocchi, il primo nell\'ordine dell\'enum', () {
    test('senza pianificazione: solo a mano', () {
      for (final cron in [null, '', '   ']) {
        final state = stateOf(automation(cron: cron));
        expect(state.block, AutomationBlock.manualOnly, reason: '«$cron»');
        expect(state.defect, isNull);
        expect(state.cron, isNull);
        expect(state.nextRun, isNull);
        expect(state.group, AutomationGroup.manual);
        expect(state.stateWord, 'Solo a mano');
        expect(state.scheduleLine, 'Solo a mano');
        expect(state.blockSentence, 'Solo a mano: la avvii tu.');
        expect(state.statusSentence, 'Solo a mano: la avvii tu.');
        expect(state.fixSentence, isNull);
      }
    });

    test('a mano e senza istruzione: si dice che manca', () {
      // Un modello di servizio di prima (né cron né prompt), o
      // un'istruzione svuotata nell'editor. «Solo a mano: la avvii tu»
      // prometterebbe un «Esegui ora» che fallisce con «Manca
      // l'istruzione».
      final state = stateOf(automation(cron: null, config: const {}));
      expect(state.block, AutomationBlock.manualOnly);
      expect(state.defect, AutomationBlock.noInstruction);
      expect(state.nextRun, isNull);
      expect(state.group, AutomationGroup.needsFix);
      expect(state.stateWord, 'Da sistemare');
      expect(
        state.scheduleLine,
        'Solo a mano · non partirà: manca l\'istruzione',
      );
      expect(state.blockSentence, 'Non partirà: manca l\'istruzione.');
      expect(state.statusSentence, 'Non partirà: manca l\'istruzione.');
      expect(state.fixSentence, 'Non partirà: manca l\'istruzione.');
    });

    test('in pausa', () {
      final state = stateOf(automation(active: false));
      expect(state.block, AutomationBlock.paused);
      expect(state.nextRun, isNull);
      expect(state.group, AutomationGroup.paused);
      expect(state.stateWord, 'In pausa');
      expect(
        state.scheduleLine,
        'In pausa · non parte da sola finché non la riattivi',
      );
      expect(
        state.blockSentence,
        'In pausa: non parte da sola finché non la riattivi.',
      );
    });

    test('in pausa e a mano: la avvii solo tu, con «Esegui ora»', () {
      // Riattivata resta a mano: «finché non la riattivi» prometteva una
      // partenza da sola che non arriva mai.
      final state = stateOf(automation(cron: null, active: false));
      expect(state.block, AutomationBlock.paused);
      expect(state.defect, isNull);
      expect(state.group, AutomationGroup.paused);
      expect(state.stateWord, 'In pausa');
      expect(state.scheduleLine, 'In pausa · la avvii solo tu');
      // «Esegui ora» con uno spazio che non va a capo: nella colonna di
      // «Stato» la frase andava a capo fra «Esegui» e «ora».
      expect(
        state.blockSentence,
        'In pausa: la avvii solo tu, con «Esegui\u00a0ora».',
      );
      expect(
        state.statusSentence,
        'In pausa: la avvii solo tu, con «Esegui\u00a0ora».',
      );
    });

    test('in pausa sotto un blocco globale: non promette che basti '
        'riattivarla', () {
      // Riattivata, sotto «Solo su richiesta» o con le pianificazioni spente
      // resterebbe ferma, e il toast della ripresa lo dice («Riattivata.
      // Ferma: …»). Prima la pausa diceva «finché non la riattivi», e
      // nell'editor «Stato» lo diceva accanto alla riga sotto «Quando», che
      // elencava anche il blocco.
      for (final (why, gate) in [
        ('l\'autonomia', autonomyOff),
        ('le pianificazioni spente', switchOff),
      ]) {
        final state = stateOf(automation(active: false), gate: gate);
        expect(state.block, AutomationBlock.paused, reason: why);
        expect(state.group, AutomationGroup.paused, reason: why);
        expect(state.stateWord, 'In pausa', reason: why);
        expect(state.scheduleLine, 'In pausa · non parte da sola', reason: why);
        expect(
          state.blockSentence,
          'In pausa: non parte da sola.',
          reason: why,
        );
        expect(state.statusSentence, state.blockSentence, reason: why);
      }
      expect(
        stateOf(automation(active: false), gate: autonomyOff).resumeBlock,
        AutomationBlock.autonomy,
      );
      expect(
        stateOf(automation(active: false), gate: switchOff).resumeBlock,
        AutomationBlock.switchedOff,
      );
      // Le altre in pausa dicono quello di prima: una a mano non la tocca
      // nessun blocco, una rotta dice il suo difetto.
      final manual = stateOf(
        automation(cron: null, active: false),
        gate: autonomyOff,
      );
      expect(manual.resumeBlock, isNull);
      expect(manual.scheduleLine, 'In pausa · la avvii solo tu');
      expect(
        stateOf(
          automation(active: false, config: const {'prompt': ''}),
          gate: switchOff,
        ).blockSentence,
        'In pausa, e non partirà: manca l\'istruzione.',
      );
      // Col cancello aperto resta la promessa: riattivata, parte.
      expect(stateOf(automation(active: false)).resumeBlock, isNull);
      // Lo stato con un blocco da ritrovare non è quello senza.
      expect(
        stateOf(automation(active: false), gate: autonomyOff),
        isNot(stateOf(automation(active: false))),
      );
    });

    test('in pausa e rotta: prima la pausa, poi quello che riattivarla non '
        'sistemerebbe', () {
      // Riattivata, una senza istruzione non partirebbe lo stesso:
      // «Riattiva» lo dice («Non partirà: manca l'istruzione»), e prima la
      // pausa le prometteva di partire.
      final noInstruction = stateOf(
        automation(active: false, config: const {'prompt': ''}),
      );
      expect(noInstruction.defect, AutomationBlock.noInstruction);
      expect(
        noInstruction.scheduleLine,
        'In pausa · non partirà: manca l\'istruzione',
      );
      expect(
        noInstruction.blockSentence,
        'In pausa, e non partirà: manca l\'istruzione.',
      );
      expect(noInstruction.statusSentence, noInstruction.blockSentence);

      // A mano è lo stesso: «Esegui ora» è spento, «la avvii tu» no.
      final manual = stateOf(
        automation(cron: null, active: false, config: const {}),
      );
      expect(
        manual.scheduleLine,
        'In pausa · non partirà: manca l\'istruzione',
      );
      expect(
        manual.blockSentence,
        'In pausa, e non partirà: manca l\'istruzione.',
      );

      final never = stateOf(automation(cron: '0 0 30 2 *', active: false));
      expect(never.defect, AutomationBlock.invalidSchedule);
      expect(
        never.scheduleLine,
        'In pausa · non partirà mai: la data di «Quando» non esiste',
      );
      expect(
        never.blockSentence,
        'In pausa, e non partirà mai: la data di «Quando» non esiste.',
      );

      final unreadable = stateOf(
        automation(cron: 'quando mi va', active: false),
      );
      expect(
        unreadable.scheduleLine,
        'In pausa · non partirà: non capisco la pianificazione «quando mi '
        'va»',
      );
      expect(
        unreadable.blockSentence,
        'In pausa, e non partirà: non capisco la pianificazione «quando mi '
        'va».',
      );

      // La pausa vince lo stesso: il gruppo, la parola e il blocco detto
      // restano i suoi (spec §4).
      for (final state in [noInstruction, manual, never, unreadable]) {
        expect(state.block, AutomationBlock.paused);
        expect(state.toldBlock, AutomationBlock.paused);
        expect(state.group, AutomationGroup.paused);
        expect(state.stateWord, 'In pausa');
        expect(state.fixSentence, isNull);
      }

      // Con l'area spenta la frase resta quella dell'area.
      expect(
        stateOf(
          automation(active: false, config: const {}),
          gate: featureOff,
        ).blockSentence,
        'Ferma: l\'area automazioni è spenta.',
      );
    });

    test('attiva ma «paused» è in pausa, come per lo scheduler', () {
      // Un record di prima della correzione: lo scheduler lo esclude.
      final state = stateOf(
        automation(active: true, status: AutomationStatus.paused),
      );
      expect(state.block, AutomationBlock.paused);
      expect(state.group, AutomationGroup.paused);
    });

    test('l\'autonomia «Solo su richiesta» ferma le pianificazioni', () {
      final state = stateOf(automation(), gate: autonomyOff);
      expect(state.block, AutomationBlock.autonomy);
      expect(state.nextRun, isNull);
      expect(state.group, AutomationGroup.active);
      expect(state.stateWord, 'Ferma');
      expect(state.blockSentence, 'Ferma: l\'autonomia è «Solo su richiesta».');
      expect(
        state.scheduleLine,
        'Ogni giorno alle 08:00 · ferma: l\'autonomia è «Solo su richiesta»',
      );
      expect(state.statusSentence, state.blockSentence);
    });

    test('l\'interruttore generale spento', () {
      final state = stateOf(automation(), gate: switchOff);
      expect(state.block, AutomationBlock.switchedOff);
      expect(state.stateWord, 'Ferma');
      expect(state.blockSentence, 'Ferma: le pianificazioni sono spente.');
      expect(
        state.scheduleLine,
        'Ogni giorno alle 08:00 · ferma: le pianificazioni sono spente',
      );
    });

    test('l\'area spenta ferma tutto, anche a mano', () {
      for (final a in [
        automation(),
        automation(cron: null),
        automation(active: false),
      ]) {
        final state = stateOf(a, gate: featureOff);
        expect(state.block, AutomationBlock.featureOff);
        expect(state.nextRun, isNull);
        expect(state.blockSentence, 'Ferma: l\'area automazioni è spenta.');
      }
      final manual = stateOf(automation(cron: null), gate: featureOff);
      expect(manual.stateWord, 'Ferma');
      expect(
        manual.scheduleLine,
        'Solo a mano · ferma: l\'area automazioni è spenta',
      );
    });

    test('i blocchi globali non toccano chi non parte da sola', () {
      // «Esegui ora» non guarda l'autonomia: chiamare «ferma»
      // un'automazione a mano sarebbe falso.
      expect(
        stateOf(automation(cron: null), gate: autonomyOff).block,
        AutomationBlock.manualOnly,
      );
      expect(
        stateOf(automation(active: false), gate: switchOff).block,
        AutomationBlock.paused,
      );
    });

    test('una pianificazione che non si capisce', () {
      final state = stateOf(automation(cron: 'quando mi va'));
      expect(state.block, AutomationBlock.invalidSchedule);
      expect(state.defect, AutomationBlock.invalidSchedule);
      expect(state.nextRun, isNull);
      expect(state.group, AutomationGroup.needsFix);
      expect(state.stateWord, 'Da sistemare');
      expect(
        state.blockSentence,
        'Non partirà: non capisco la pianificazione «quando mi va».',
      );
      expect(
        state.scheduleLine,
        'Non partirà: non capisco la pianificazione «quando mi va»',
      );
    });

    test('una data che non esiste: «non partirà mai», in parole, senza il '
        'cron', () {
      // Prima: «la pianificazione «0 0 30 2 *» non scatta mai», col cron
      // nudo (spec §5) e «scattare», che il glossario (§9) non ha.
      final state = stateOf(automation(cron: '0 0 30 2 *'));
      expect(state.block, AutomationBlock.invalidSchedule);
      expect(state.group, AutomationGroup.needsFix);
      expect(
        state.blockSentence,
        'Non partirà mai: la data di «Quando» non esiste.',
      );
      expect(
        state.scheduleLine,
        'Non partirà mai: la data di «Quando» non esiste',
      );
      expect(state.fixSentence, state.blockSentence);
      expect(state.statusSentence, state.blockSentence);
      for (final sentence in [state.scheduleLine, state.blockSentence!]) {
        expect(sentence, isNot(contains('0 0 30 2 *')));
        expect(sentence, isNot(contains('scatta')));
      }
    });

    test('senza istruzione non parte', () {
      final state = stateOf(automation(config: const {}));
      expect(state.block, AutomationBlock.noInstruction);
      expect(state.defect, AutomationBlock.noInstruction);
      expect(state.nextRun, isNull);
      expect(state.group, AutomationGroup.needsFix);
      expect(state.stateWord, 'Da sistemare');
      expect(state.blockSentence, 'Non partirà: manca l\'istruzione.');
      expect(
        state.scheduleLine,
        'Ogni giorno alle 08:00 · non partirà: manca l\'istruzione',
      );
    });

    test('un blocco globale non copre quello che c\'è da sistemare', () {
      // Togliere il blocco globale non la farebbe partire: la riga e il
      // riepilogo dicono cosa sistemare, il banner della pagina il resto.
      final globals = {
        autonomyOff: AutomationBlock.autonomy,
        switchOff: AutomationBlock.switchedOff,
        featureOff: AutomationBlock.featureOff,
      };
      globals.forEach((gate, global) {
        final noInstruction = stateOf(automation(config: const {}), gate: gate);
        expect(noInstruction.block, global, reason: '$global');
        expect(noInstruction.defect, AutomationBlock.noInstruction);
        expect(noInstruction.nextRun, isNull);
        expect(noInstruction.group, AutomationGroup.needsFix);
        expect(noInstruction.stateWord, 'Da sistemare');
        expect(
          noInstruction.scheduleLine,
          'Ogni giorno alle 08:00 · non partirà: manca l\'istruzione',
          reason: '$global',
        );
        expect(
          noInstruction.blockSentence,
          'Non partirà: manca l\'istruzione.',
          reason: '$global',
        );
        expect(noInstruction.statusSentence, noInstruction.blockSentence);
        expect(noInstruction.fixSentence, noInstruction.blockSentence);

        final unreadable = stateOf(
          automation(cron: 'quando mi va'),
          gate: gate,
        );
        expect(unreadable.block, global, reason: '$global');
        expect(unreadable.defect, AutomationBlock.invalidSchedule);
        expect(
          unreadable.scheduleLine,
          'Non partirà: non capisco la pianificazione «quando mi va»',
          reason: '$global',
        );
        expect(
          unreadable.statusSentence,
          'Non partirà: non capisco la pianificazione «quando mi va».',
          reason: '$global',
        );

        final never = stateOf(automation(cron: '0 0 30 2 *'), gate: gate);
        expect(never.defect, AutomationBlock.invalidSchedule);
        expect(
          never.blockSentence,
          'Non partirà mai: la data di «Quando» non esiste.',
          reason: '$global',
        );
      });

      // A mano, l'area spenta copre anche lei.
      final manual = stateOf(
        automation(cron: null, config: const {}),
        gate: featureOff,
      );
      expect(manual.block, AutomationBlock.featureOff);
      expect(
        manual.scheduleLine,
        'Solo a mano · non partirà: manca l\'istruzione',
      );
    });

    test('il difetto: prima la pianificazione, poi l\'istruzione', () {
      // Come nell'ordine dei blocchi: sistemata la prima, resta la seconda.
      final both = stateOf(automation(cron: 'quando mi va', config: const {}));
      expect(both.defect, AutomationBlock.invalidSchedule);
      expect(
        stateOf(automation(cron: '0 0 30 2 *', config: const {})).defect,
        AutomationBlock.invalidSchedule,
      );
      expect(
        stateOf(automation(config: const {})).defect,
        AutomationBlock.noInstruction,
      );
      expect(stateOf(automation()).defect, isNull);
    });

    test('vince il primo nell\'ordine', () {
      final broken = automation(cron: 'quando mi va', config: const {});
      expect(
        stateOf(broken, gate: allClosed).block,
        AutomationBlock.featureOff,
      );
      expect(
        stateOf(
          broken,
          gate: const AutomationGate(
            featureEnabled: true,
            autonomyAllows: false,
            switchOn: false,
          ),
        ).block,
        AutomationBlock.autonomy,
      );
      expect(
        stateOf(broken, gate: switchOff).block,
        AutomationBlock.switchedOff,
      );
      expect(stateOf(broken).block, AutomationBlock.invalidSchedule);
      expect(
        stateOf(automation(config: const {})).block,
        AutomationBlock.noInstruction,
      );
      expect(
        stateOf(automation(active: false, config: const {})).block,
        AutomationBlock.paused,
      );
      expect(
        stateOf(automation(cron: null, config: const {})).block,
        AutomationBlock.manualOnly,
      );
      // L'ordine dell'enum è quello del contratto. L'ultimo difetto è la
      // conferma che un'attività del telefono aspetta dal PC: viene dopo
      // quello che c'è da sistemare, che senza conferma resterebbe rotto.
      expect(AutomationBlock.values, [
        AutomationBlock.featureOff,
        AutomationBlock.autonomy,
        AutomationBlock.switchedOff,
        AutomationBlock.paused,
        AutomationBlock.manualOnly,
        AutomationBlock.invalidSchedule,
        AutomationBlock.noInstruction,
        AutomationBlock.unconfirmed,
      ]);
    });

    test('l\'istruzione si legge con la regola del motore', () {
      // Questo file non importa il motore (si porta dietro url_launcher):
      // qui si tiene allineata la sua copia della regola di agentPromptOf.
      final configs = <Map<String, dynamic>>[
        {'prompt': 'fai qualcosa'},
        {'prompt': '  fai qualcosa  '},
        {'prompt': '   '},
        {'prompt': ''},
        {'prompt': 42},
        {'prompt': null},
        {},
      ];
      for (final config in configs) {
        final a = automation(config: config);
        expect(
          stateOf(a).block == AutomationBlock.noInstruction,
          agentPromptOf(a) == null,
          reason: '$config',
        );
        // Anche a mano, dove «Esegui ora» fallirebbe allo stesso modo.
        final manual = automation(cron: null, config: config);
        expect(
          stateOf(manual).defect == AutomationBlock.noInstruction,
          agentPromptOf(manual) == null,
          reason: 'a mano: $config',
        );
      }
    });
  });

  group('un\'attività creata dal telefono, che il PC non ha confermato', () {
    // Il PC non la fa partire finché chi è davanti non dice di sì: né da
    // sola né con «Esegui ora». La riga lo deve dire, invece di promettere
    // una prossima esecuzione che lo scheduler non farà.
    Automation fromPhone({
      String? cron = '0 8 * * *',
      bool active = true,
      Map<String, dynamic> config = const {'prompt': 'Controlla i progetti'},
    }) => automation(
      cron: cron,
      active: active,
      config: config,
    ).copyWith(tags: [phoneOriginTag('7f3a9c1e')]);

    test('in pausa, come arriva: la pausa, e che va confermata', () {
      final state = stateOf(fromPhone(active: false));
      expect(state.block, AutomationBlock.paused);
      expect(state.defect, AutomationBlock.unconfirmed);
      expect(state.group, AutomationGroup.paused);
      expect(state.stateWord, 'In pausa');
      expect(state.nextRun, isNull);
      expect(
        state.scheduleLine,
        'In pausa · non partirà finché non la confermi',
      );
      expect(
        state.blockSentence,
        'In pausa, e non partirà finché non la confermi.',
      );
    });

    test('accesa prima di questa regola: non parte, ed è da sistemare', () {
      final state = stateOf(fromPhone());
      expect(state.block, AutomationBlock.unconfirmed);
      expect(state.defect, AutomationBlock.unconfirmed);
      expect(state.nextRun, isNull);
      expect(state.group, AutomationGroup.needsFix);
      expect(state.stateWord, 'Da sistemare');
      expect(
        state.scheduleLine,
        'Ogni giorno alle 08:00 · non partirà finché non la confermi',
      );
      expect(state.blockSentence, 'Non partirà finché non la confermi.');
      expect(state.statusSentence, 'Non partirà finché non la confermi.');
      expect(state.fixSentence, 'Non partirà finché non la confermi.');
    });

    test('a mano: neanche «Esegui ora» la fa partire senza conferma', () {
      final state = stateOf(fromPhone(cron: null));
      expect(state.block, AutomationBlock.manualOnly);
      expect(state.defect, AutomationBlock.unconfirmed);
      expect(state.group, AutomationGroup.needsFix);
      expect(
        state.scheduleLine,
        'Solo a mano · non partirà finché non la confermi',
      );
    });

    test('un blocco globale si dice nel banner; la riga dice la conferma', () {
      final state = stateOf(fromPhone(), gate: autonomyOff);
      expect(state.block, AutomationBlock.autonomy);
      expect(state.defect, AutomationBlock.unconfirmed);
      expect(state.group, AutomationGroup.needsFix);
      expect(state.toldBlock, AutomationBlock.unconfirmed);
    });

    test('prima si sistema quello che è rotto', () {
      expect(
        stateOf(fromPhone(config: const {})).defect,
        AutomationBlock.noInstruction,
      );
      expect(
        stateOf(fromPhone(cron: '0 0 30 2 *')).defect,
        AutomationBlock.invalidSchedule,
      );
    });

    test('confermata, è un\'attività come le altre', () {
      final confirmed = fromPhone().copyWith(
        config: {
          'prompt': 'Controlla i progetti',
          phoneConfirmedKey: '2026-11-22T10:00:00.000Z',
        },
      );
      final state = stateOf(confirmed);
      expect(state.block, isNull);
      expect(state.defect, isNull);
      expect(state.group, AutomationGroup.active);
      expect(state.nextRun, DateTime(2026, 11, 4, 8));
      expect(state, stateOf(automation()));
    });
  });

  group('i gruppi', () {
    test('un\'ultima esecuzione fallita o bloccata è da sistemare', () {
      for (final outcome in [
        AutomationRunOutcome.failed,
        AutomationRunOutcome.blocked,
      ]) {
        final state = stateOf(automation(), lastRun: last(outcome));
        expect(state.group, AutomationGroup.needsFix, reason: '$outcome');
        expect(state.stateWord, 'Da sistemare');
        // Resta pianificata: la prossima c'è, e il riepilogo la conta.
        expect(state.block, isNull);
        expect(state.nextRun, DateTime(2026, 11, 4, 8));
        expect(state.lastRun, last(outcome));
      }
    });

    test('gli altri esiti non sono un difetto', () {
      for (final outcome in [
        AutomationRunOutcome.handedOff,
        AutomationRunOutcome.queued,
        AutomationRunOutcome.running,
        AutomationRunOutcome.completed,
        AutomationRunOutcome.needsInput,
        AutomationRunOutcome.interrupted,
        AutomationRunOutcome.cancelled,
      ]) {
        expect(
          stateOf(automation(), lastRun: last(outcome)).group,
          AutomationGroup.active,
          reason: '$outcome',
        );
      }
    });

    test('la pausa vince su «da sistemare»', () {
      // L'hai fermata tu: non la si rinfaccia tra le cose rotte.
      expect(
        stateOf(
          automation(active: false),
          lastRun: last(AutomationRunOutcome.failed),
        ).group,
        AutomationGroup.paused,
      );
      expect(
        stateOf(automation(active: false, config: const {})).group,
        AutomationGroup.paused,
      );
      expect(
        stateOf(automation(active: false, cron: 'quando mi va')).group,
        AutomationGroup.paused,
      );

      // Le frasi dicono prima la pausa, poi quello che riattivarla non
      // sistemerebbe: il difetto resta saputo, e detto.
      final paused = stateOf(automation(active: false, config: const {}));
      expect(paused.defect, AutomationBlock.noInstruction);
      expect(
        paused.scheduleLine,
        'In pausa · non partirà: manca l\'istruzione',
      );
      expect(
        paused.blockSentence,
        'In pausa, e non partirà: manca l\'istruzione.',
      );
      expect(paused.fixSentence, isNull);
    });

    test('«da sistemare» vince su «solo a mano»', () {
      expect(
        stateOf(automation(cron: null, config: const {})).group,
        AutomationGroup.needsFix,
      );
      expect(
        stateOf(
          automation(cron: null),
          lastRun: last(AutomationRunOutcome.failed),
        ).group,
        AutomationGroup.needsFix,
      );
    });

    test('ferma da un blocco globale resta tra le attive', () {
      // Il banner della pagina dice perché; la riga dice «Ferma».
      final state = stateOf(automation(), gate: autonomyOff);
      expect(state.group, AutomationGroup.active);
      expect(state.stateWord, 'Ferma');
    });
  });

  group('cosa sistemare', () {
    test('fuori da «Da sistemare» non c\'è niente da dire', () {
      for (final state in [
        stateOf(automation()),
        stateOf(automation(cron: null)),
        stateOf(automation(active: false)),
        stateOf(automation(), gate: autonomyOff),
        stateOf(automation(), lastRun: last(AutomationRunOutcome.completed)),
      ]) {
        expect(state.group, isNot(AutomationGroup.needsFix));
        expect(state.fixSentence, isNull, reason: '${state.group}');
      }
    });

    test('l\'ultima esecuzione andata male', () {
      final failed = stateOf(
        automation(),
        lastRun: last(AutomationRunOutcome.failed),
      );
      expect(failed.fixSentence, 'L\'ultima esecuzione è fallita.');
      expect(
        stateOf(
          automation(),
          lastRun: last(AutomationRunOutcome.blocked),
        ).fixSentence,
        'L\'ultima esecuzione è stata bloccata dal controllo di sicurezza.',
      );
      // La riga continua a dire quando parte: la prossima c'è.
      expect(
        failed.scheduleLine,
        'Ogni giorno alle 08:00 · prossima domani alle 08:00',
      );
      // Anche a mano, e sotto un blocco globale.
      expect(
        stateOf(
          automation(cron: null),
          lastRun: last(AutomationRunOutcome.failed),
        ).fixSentence,
        'L\'ultima esecuzione è fallita.',
      );
      final stopped = stateOf(
        automation(),
        gate: autonomyOff,
        lastRun: last(AutomationRunOutcome.failed),
      );
      expect(stopped.group, AutomationGroup.needsFix);
      expect(stopped.fixSentence, 'L\'ultima esecuzione è fallita.');
      expect(
        stopped.blockSentence,
        'Ferma: l\'autonomia è «Solo su richiesta».',
      );
    });

    test('un difetto si dice prima dell\'ultima esecuzione', () {
      // Fallita perché mancava l'istruzione: il rimedio è scriverla.
      expect(
        stateOf(
          automation(config: const {}),
          lastRun: last(AutomationRunOutcome.failed),
        ).fixSentence,
        'Non partirà: manca l\'istruzione.',
      );
      expect(
        stateOf(
          automation(cron: 'quando mi va'),
          lastRun: last(AutomationRunOutcome.blocked),
        ).fixSentence,
        'Non partirà: non capisco la pianificazione «quando mi va».',
      );
    });

    test('il blocco detto (toldBlock) è quello delle frasi, per tutti', () {
      // Una «Da sistemare» dice il suo difetto anche sotto un blocco
      // globale: è quello che resta da fare quando il banner si toglie.
      final covered = stateOf(automation(config: const {}), gate: autonomyOff);
      expect(covered.block, AutomationBlock.autonomy);
      expect(covered.toldBlock, AutomationBlock.noInstruction);
      expect(covered.blockSentence, 'Non partirà: manca l\'istruzione.');

      // Fallita ma senza difetti: il blocco che c'è, come nelle frasi.
      final failed = stateOf(
        automation(),
        gate: autonomyOff,
        lastRun: last(AutomationRunOutcome.failed),
      );
      expect(failed.group, AutomationGroup.needsFix);
      expect(failed.toldBlock, AutomationBlock.autonomy);

      // Fuori da «Da sistemare» è il blocco e basta: la pausa vince sul
      // difetto, e la frase dice prima la pausa, poi il difetto.
      final paused = stateOf(automation(active: false, config: const {}));
      expect(paused.defect, AutomationBlock.noInstruction);
      expect(paused.toldBlock, AutomationBlock.paused);
      expect(
        paused.blockSentence,
        'In pausa, e non partirà: manca l\'istruzione.',
      );
      expect(stateOf(automation()).toldBlock, isNull);
    });
  });

  group('il riassunto', () {
    test('attive, prossima e da sistemare', () {
      final states = [
        stateOf(automation(cron: '0 20 * * *')),
        stateOf(automation(cron: '0 8 * * *')),
        stateOf(automation(config: const {})),
        stateOf(automation(cron: null)),
        stateOf(automation(active: false)),
      ];
      final summary = summarizeAutomations(states);

      expect(summary.active, 2);
      expect(summary.needsFix, 1);
      expect(summary.nextRun, DateTime(2026, 11, 3, 20));
      expect(
        summary.line(now),
        '2 attive · prossima oggi alle 20:00 · 1 da sistemare',
      );
    });

    test('al singolare', () {
      final summary = summarizeAutomations([stateOf(automation())]);
      expect(summary.line(now), '1 attiva · prossima domani alle 08:00');
    });

    test('la prossima è la più vicina, anche tra quelle da sistemare', () {
      final summary = summarizeAutomations([
        stateOf(automation(cron: '0 20 * * *')),
        stateOf(
          automation(cron: '30 12 * * *'),
          lastRun: last(AutomationRunOutcome.failed),
        ),
      ]);
      expect(summary.nextRun, DateTime(2026, 11, 3, 12, 30));
      expect(
        summary.line(now),
        '1 attiva · prossima tra 30 min · 1 da sistemare',
      );
    });

    test('le parti a zero non si scrivono', () {
      expect(
        summarizeAutomations([stateOf(automation(config: const {}))]).line(now),
        '1 da sistemare',
      );
      // Ferme dall'autonomia: attive, ma nessuna «prossima».
      expect(
        summarizeAutomations([
          stateOf(automation(), gate: autonomyOff),
        ]).line(now),
        '1 attiva',
      );
      expect(
        summarizeAutomations([
          stateOf(automation(active: false)),
          stateOf(automation(cron: null)),
        ]).line(now),
        '',
      );
    });

    test('senza automazioni, niente', () {
      final summary = summarizeAutomations(const []);
      expect(summary.active, 0);
      expect(summary.nextRun, isNull);
      expect(summary.needsFix, 0);
      expect(summary.line(now), '');
    });
  });

  test('stessi ingressi, stesso stato', () {
    // I provider confrontano gli stati: due calcoli uguali non devono
    // ridisegnare la riga.
    final a = stateOf(
      automation(),
      lastRun: last(AutomationRunOutcome.completed),
    );
    final b = stateOf(
      automation(),
      lastRun: last(AutomationRunOutcome.completed),
    );
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(stateOf(automation(), gate: autonomyOff)));
    expect(summarizeAutomations([a]), summarizeAutomations([b]));
    // Svuotare l'istruzione cambia lo stato anche in pausa: la riga lo dice.
    expect(
      stateOf(automation(active: false)),
      isNot(stateOf(automation(active: false, config: const {}))),
    );
  });
}
