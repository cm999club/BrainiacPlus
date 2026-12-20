// O4a: i comandi a voce dell'ufficio (piano
// docs/superpowers/plans/2026-11-12-workspace-office-o4-o6-o7.md). La voce
// legge e apre, mai affida, riprende, riprova, annulla o approva.
import 'dart:io';

import 'package:brainiac_plus/features/voice/voice_actions.dart';
import 'package:brainiac_plus/features/workspace3d/office/office_voice.dart';
import 'package:brainiac_plus/features/workspace3d/office/presence.dart';
import 'package:flutter_test/flutter_test.dart';

typedef Member = ({String name, AgentPresence presence});
typedef Seat = ({String entityId, String name, String project});

Member m(String name, AgentPresence p) => (name: name, presence: p);

void main() {
  group('officeRollCall', () {
    test('nessuna postazione', () {
      expect(
        officeRollCall(const []),
        'Nell\'ufficio non c\'è nessuna '
        'postazione.',
      );
    });

    test('tutte pronte: il numero, al singolare e al plurale', () {
      expect(
        officeRollCall([
          m('A', AgentPresence.free),
          m('B', AgentPresence.free),
          m('C', AgentPresence.free),
        ]),
        'Nessuno al lavoro: 3 postazioni pronte.',
      );
      expect(
        officeRollCall([m('A', AgentPresence.free)]),
        'Nessuno al lavoro: 1 postazione pronta.',
      );
    });

    test('l\'esempio esatto del piano', () {
      expect(
        officeRollCall([
          m('Pronta', AgentPresence.free),
          m('Test', const AgentPresence(PresenceKind.queued, queuePosition: 1)),
          m(
            'Ricerca',
            const AgentPresence(PresenceKind.working, step: 3, phase: 'legge'),
          ),
        ]),
        'Ricerca: Al lavoro, passo 3, legge. Test: In coda, n° 1. Pronte: 1.',
      );
    });

    test('l\'ordine: al lavoro, serve te, aspetta la chat, in coda per '
        'numero, fermo, finito, illeggibile, non trovato', () {
      final said = officeRollCall([
        m('Orfana', const AgentPresence(PresenceKind.orphan)),
        m('Rotto', const AgentPresence(PresenceKind.unreadable)),
        m('Fatto', const AgentPresence(PresenceKind.done)),
        m('Caduto', const AgentPresence(PresenceKind.failed, line: 'boom')),
        m(
          'Secondo',
          const AgentPresence(PresenceKind.queued, queuePosition: 2),
        ),
        m('Primo', const AgentPresence(PresenceKind.queued, queuePosition: 1)),
        m('Attesa', const AgentPresence(PresenceKind.waitingForChat)),
        m(
          'Mano',
          const AgentPresence(
            PresenceKind.needsYou,
            line: '⏸ Mi fermo. Mi serve: la chiave.',
          ),
        ),
        m('Lavora', const AgentPresence(PresenceKind.working, step: 1)),
      ]);
      expect(
        said,
        'Lavora: Al lavoro, passo 1. '
        'Mano: Serve te, Mi serve: la chiave. '
        'Attesa: Aspetta: la chat ha la GPU. '
        'Primo: In coda, n° 1. '
        'Secondo: In coda, n° 2. '
        'Caduto: Fermo: boom. '
        'Fatto: Finito. '
        'Rotto: Il file non si legge. '
        'Orfana: Non trovato.',
      );
    });
  });

  group('officeVoiceActions', () {
    late List<String> did;
    late bool editable;
    late bool open;
    late bool onTop;

    List<VoiceAction> actions(List<Seat> seats) => officeVoiceActions(
      seats: seats,
      rollCall: () => 'Nessuno al lavoro: 1 postazione pronta.',
      openList: () => did.add('list'),
      openCatalog: () => did.add('catalog'),
      canEdit: () => editable,
      openCard: (id) => did.add('card:$id'),
      cardOpen: () => open,
      closeCard: () => did.add('close'),
      onTop: () => onTop,
      showView: (v) => did.add('view:${v.name}'),
      showStation: (id) => did.add('station:$id'),
    );

    const ricerca = (entityId: 'postazione', name: 'Ricerca', project: 'rete7');
    const alfa = (
      entityId: 'postazione-2',
      name: 'Generalista',
      project: 'alfa',
    );
    const beta = (
      entityId: 'postazione-3',
      name: 'Generalista',
      project: 'beta',
    );

    setUp(() {
      did = [];
      editable = true;
      open = false;
      onTop = true;
    });

    Future<String?> say(String text, List<VoiceAction> all) async {
      final hit = matchVoiceAction(text, all);
      if (hit == null) return null;
      return runVoiceAction(hit.action, confirm: (_) async => false);
    }

    test('con la stanza coperta (un dialogo, la pagina delle run) niente si '
        'apre né si chiude, e lo dice; il riassunto risponde ancora', () async {
      onTop = false;
      open = true;
      final all = actions(const [ricerca]);
      for (final phrase in const [
        "apri l'elenco",
        'apri il catalogo',
        'apri la scheda di Ricerca',
        'chiudi la scheda',
      ]) {
        expect(await say(phrase, all), officeCoveredWords, reason: phrase);
      }
      expect(did, isEmpty);
      expect(
        await say('chi sta lavorando', all),
        'Nessuno al lavoro: 1 postazione pronta.',
      );
      onTop = true;
      expect(await say("apri l'elenco", all), '');
      expect(did, ['list']);
    });

    test('chi sta lavorando: il riassunto, detto dall\'host', () async {
      final all = actions(const [ricerca]);
      for (final phrase in const [
        'chi sta lavorando',
        'chi lavora',
        'chi è al lavoro',
        'cosa fanno gli agenti',
      ]) {
        expect(matchVoiceAction(phrase, all)?.id, 'office.who', reason: phrase);
      }
      expect(
        await say('chi sta lavorando', all),
        'Nessuno al lavoro: 1 postazione pronta.',
      );
      expect(matchVoiceAction('chi non sta lavorando', all), isNull);
    });

    test(
      'apri l\'elenco, apri il catalogo: aprono e non dicono niente',
      () async {
        final all = actions(const [ricerca]);
        expect(matchVoiceAction("apri l'elenco", all)?.id, 'office.list');
        expect(matchVoiceAction('mostra l elenco', all)?.id, 'office.list');
        expect(await say("apri l'elenco", all), '');
        expect(
          matchVoiceAction('mostra il catalogo', all)?.id,
          'office.catalog',
        );
        expect(await say('apri il catalogo', all), '');
        expect(did, ['list', 'catalog']);
      },
    );

    test('in sola lettura il catalogo non si apre, e lo dice', () async {
      editable = false;
      expect(
        await say('apri il catalogo', actions(const [ricerca])),
        'L\'ufficio è in sola lettura: il catalogo non si apre.',
      );
      expect(did, isEmpty);
    });

    test('apri la scheda di un agente, e chiudila', () async {
      final all = actions(const [ricerca]);
      expect(
        matchVoiceAction('apri la scheda di Ricerca', all)?.id,
        'office.card.postazione',
      );
      expect(await say('scheda di ricerca', all), '');
      expect(did, ['card:postazione']);

      expect(await say('chiudi la scheda', all), 'Nessuna scheda aperta.');
      expect(did, ['card:postazione']);
      open = true;
      expect(await say('chiudi la scheda', all), '');
      expect(did, ['card:postazione', 'close']);
    });

    test('due «Generalista»: un\'azione sola che non apre niente; il '
        'progetto li distingue', () async {
      final all = actions(const [alfa, beta, ricerca]);
      final ids = [for (final a in all) a.id];
      expect(ids.where((id) => id.startsWith('office.card.same.')).toList(), [
        'office.card.same.generalista',
      ]);
      expect(
        matchVoiceAction('apri la scheda di Generalista', all)?.id,
        'office.card.same.generalista',
      );
      expect(
        await say('apri la scheda di Generalista', all),
        'Ci sono 2 postazioni «Generalista»: alfa, beta. Aprila '
        'dall\'Elenco.',
      );
      expect(did, isEmpty);

      expect(
        matchVoiceAction('apri la scheda del generalista di beta', all)?.id,
        'office.card.postazione-3',
      );
      expect(await say('apri la scheda del generalista di alfa', all), '');
      expect(did, ['card:postazione-2']);
    });

    test('un generalista solo si apre anche per nome', () async {
      final all = actions(const [alfa]);
      expect(
        matchVoiceAction('apri la scheda di generalista', all)?.id,
        'office.card.postazione-2',
      );
      expect(
        matchVoiceAction('apri la scheda del generalista', all)?.id,
        'office.card.postazione-2',
      );
    });

    // Task 8 (O2-follow): le viste della stanza a voce. Muovono solo la
    // camera; la stanza dice dove si è arrivati.
    group('viste', () {
      const gameplay = (
        entityId: 'postazione-4',
        name: 'Gameplay',
        project: 'rete7',
      );

      test('«vai alla postazione di gameplay» muove la camera lì e non dice '
          'niente (lo annuncia la stanza)', () async {
        final all = actions(const [ricerca, gameplay]);
        expect(
          matchVoiceAction('vai alla postazione di gameplay', all)?.id,
          'office.station.postazione-4',
        );
        expect(await say('vai alla postazione di gameplay', all), '');
        expect(await say('mostrami la postazione di Ricerca', all), '');
        expect(did, ['station:postazione-4', 'station:postazione']);
      });

      test('dall\'alto, l\'ingresso, il Core', () async {
        final all = actions(const [ricerca]);
        for (final (phrase, view) in const [
          ('vista dall\'alto', 'overhead'),
          ('guarda dall\'alto', 'overhead'),
          ('vista ingresso', 'entrance'),
          ('torna all\'ingresso', 'entrance'),
          ('guarda il Core', 'core'),
        ]) {
          did.clear();
          expect(await say(phrase, all), '', reason: phrase);
          expect(did, ['view:$view'], reason: phrase);
        }
      });

      test('due «Generalista»: nessuno spostamento, dice i progetti; il '
          'progetto li distingue', () async {
        final all = actions(const [alfa, beta, ricerca]);
        expect(
          await say('vai alla postazione di Generalista', all),
          'Ci sono 2 postazioni «Generalista»: alfa, beta. Sceglila dal menu '
          'Vista.',
        );
        expect(did, isEmpty);
        expect(
          await say('vai alla postazione del generalista di beta', all),
          '',
        );
        expect(did, ['station:postazione-3']);
      });

      test('con la stanza coperta nessuna vista si muove', () async {
        onTop = false;
        final all = actions(const [ricerca]);
        expect(await say('vista dall\'alto', all), officeCoveredWords);
        expect(
          await say('vai alla postazione di Ricerca', all),
          officeCoveredWords,
        );
        expect(did, isEmpty);
      });
    });

    test('guardia: nessun id o frase affida, riprende, risponde, riprova, '
        'annulla, ferma, approva o conferma', () {
      final banned = RegExp(
        'affida|riprendi|rispondi|riprova|annulla|ferma|approva|conferma',
      );
      final all = actions(const [ricerca, alfa, beta]);
      expect(all, isNotEmpty);
      for (final a in all) {
        expect(banned.hasMatch(a.id), isFalse, reason: a.id);
        for (final p in a.phrases) {
          expect(banned.hasMatch(p), isFalse, reason: p);
        }
        expect(a.needsClick, isFalse, reason: a.id);
      }
    });

    test('guardia: il sorgente non tocca la coda', () {
      final source = File(
        'lib/features/workspace3d/office/office_voice.dart',
      ).readAsStringSync();
      for (final banned in const [
        'enqueue(',
        'resume(',
        'retry(',
        'cancel(',
        'backgroundAgentQueueProvider',
      ]) {
        expect(source.contains(banned), isFalse, reason: banned);
      }
    });
  });
}
