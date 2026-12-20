import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/workspace3d/office/roster.dart';
import 'package:brainiac_plus/features/workspace3d/office/station_offers.dart';
import 'package:flutter_test/flutter_test.dart';

const path = '/home/me/sviluppo/rete7';

AgentRef sub(String id) =>
    AgentRef(kind: AgentRefKind.project, projectPath: path, agentId: id);

const generalist = AgentRef(kind: AgentRefKind.generalist, projectPath: path);

const gameplay = ProjectAgent(
  id: 'gameplay',
  name: 'Gameplay',
  role: 'Scrive le regole del gioco',
);
const tester = ProjectAgent(id: 'tester', name: 'Tester');
const broken = ProjectAgent(
  id: 'rotto',
  name: '',
  readable: false,
  problems: ['intestazione non leggibile'],
);

ProjectAgentListing listing({bool exists = true}) => ProjectAgentListing(
  projectExists: exists,
  agents: const [gameplay, broken, tester],
  ignoredFiles: const ['link.md'],
);

void main() {
  group('stationOffers', () {
    test('il generalista prima, poi i sottoagenti in ordine di id, poi i '
        'file che non si leggono', () {
      final offers = stationOffers(path, listing(), placed: const {});
      expect(
        [for (final o in offers) o.title],
        ['Generalista', 'Gameplay', 'rotto', 'Tester', 'link.md'],
      );
      expect(offers.first.ref, generalist);
      expect(offers.first.state, OfferState.free);
      expect(offers[1].ref, sub('gameplay'));
      expect(offers[1].subtitle, 'Scrive le regole del gioco');
      expect(offers[3].subtitle, 'Sottoagente');
    });

    test('un sottoagente che non si legge è in grigio col perché, e non si '
        'posa', () {
      final offers = stationOffers(path, listing(), placed: const {});
      final rotto = offers.firstWhere((o) => o.title == 'rotto');
      expect(rotto.state, OfferState.unreadable);
      expect(rotto.canPlace, isFalse);
      expect(rotto.subtitle, 'Non si legge: intestazione non leggibile');
      final link = offers.last;
      expect(link.ref, isNull);
      expect(link.state, OfferState.unreadable);
      expect(link.subtitle, startsWith('Non si legge'));
    });

    test('chi ha già una postazione è segnato e non si posa due volte', () {
      final offers = stationOffers(
        path,
        listing(),
        placed: {sub('tester'), generalist},
      );
      for (final o in offers.where((o) => o.ref == sub('tester'))) {
        expect(o.state, OfferState.placed);
        expect(o.subtitle, 'Ha già una postazione');
        expect(o.canPlace, isFalse);
      }
      expect(offers.first.state, OfferState.placed);
      expect(
        offers.firstWhere((o) => o.ref == sub('gameplay')).canPlace,
        isTrue,
      );
    });

    test('un progetto che non c\'è non offre nessuno', () {
      expect(
        stationOffers(path, listing(exists: false), placed: const {}),
        isEmpty,
      );
    });
  });

  group('come si chiama e come sta una postazione', () {
    OfficeSeat seat(AgentRef ref, SeatState state, {ProjectAgent? agent}) =>
        OfficeSeat(
          entityId: 'postazione',
          ref: ref,
          state: state,
          agent: agent,
          problems: state == SeatState.seated
              ? const ['chiave sconosciuta: avatar']
              : const ['.brainiac/agents/tester.md non c\'è più'],
        );

    test('il nome: quello del file, l\'id se il file non c\'è, '
        '«Generalista» per il generalista', () {
      expect(
        seatName(seat(sub('gameplay'), SeatState.seated, agent: gameplay)),
        'Gameplay',
      );
      expect(seatName(seat(sub('tester'), SeatState.orphan)), 'tester');
      expect(seatName(seat(generalist, SeatState.seated)), 'Generalista');
      expect(projectLabel(path), 'rete7');
    });

    test('lo stato a parole: seduto senza avvisi, gli altri col perché', () {
      expect(
        seatWords(seat(sub('gameplay'), SeatState.seated, agent: gameplay)),
        'Al suo posto',
      );
      expect(
        seatWords(seat(sub('tester'), SeatState.orphan)),
        'Non trovato: .brainiac/agents/tester.md non c\'è più',
      );
      expect(
        seatWords(seat(sub('tester'), SeatState.unreadable)),
        startsWith('Il file non si legge: '),
      );
    });
  });

  group('officeLabels: nomi uguali distinti dal progetto', () {
    test('due generalisti: il progetto accanto al nome', () {
      final labels = officeLabels([
        (entityId: 'a', name: 'Generalista', project: 'rete7'),
        (entityId: 'b', name: 'Generalista', project: 'brainiac'),
        (entityId: 'c', name: 'Gameplay', project: 'rete7'),
      ]);
      expect(labels, {
        'a': 'Generalista · rete7',
        'b': 'Generalista · brainiac',
        'c': 'Gameplay',
      });
    });

    test('uno solo: il nome com\'è', () {
      expect(
        officeLabels([(entityId: 'a', name: 'Generalista', project: 'rete7')]),
        {'a': 'Generalista'},
      );
    });

    test('stesso nome nello stesso progetto: restano distinti', () {
      final labels = officeLabels([
        (entityId: 'a', name: 'Tester', project: 'rete7'),
        (entityId: 'b', name: 'Tester', project: 'rete7'),
      ]);
      expect(labels.values.toSet(), hasLength(2));
      for (final l in labels.values) {
        expect(l, startsWith('Tester · rete7'));
      }
    });
  });
}
