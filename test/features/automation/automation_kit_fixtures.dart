// I server, le chat e le skill finti delle prove dell'automazione con la
// scelta: nomi inventati, nessuna rete.
import 'package:brainiac_plus/core/whatsapp/openwa_client.dart';
import 'package:brainiac_plus/features/ai_assistant/models/work_kit.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_kit_options.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const kitTestServers = <KitServerOption>[
  (
    name: 'Agenda del circolo',
    state: KitServerState.connected,
    trusted: false,
    tools: [
      (name: 'elenca_eventi', description: 'Gli eventi già in agenda.'),
      (name: 'proponi_evento', description: 'Prepara un evento da approvare.'),
      (name: 'cancella_evento', description: 'Toglie un evento.'),
    ],
  ),
  (
    name: 'Calendario',
    state: KitServerState.connected,
    trusted: true,
    tools: [
      (name: 'leggi', description: 'Legge gli impegni.'),
      (name: 'crea', description: 'Crea un impegno.'),
    ],
  ),
  (name: 'Magazzino', state: KitServerState.down, trusted: false, tools: []),
  (name: 'Vecchio blog', state: KitServerState.off, trusted: true, tools: []),
];

const kitTestChats = <WaChat>[
  WaChat(id: '1@g.us', name: 'Serate del circolo', kind: 'group'),
  WaChat(id: '2@g.us', name: 'Cucina', kind: 'group'),
  WaChat(id: '3@c.us', name: 'Bruna', kind: 'individual'),
];

final kitTestSkills = <KitSkillOption>[
  (
    skill: KitSkill.project('estrai-serate', '/progetti/circolo'),
    description: 'Da un messaggio a data, titolo, artisti e prezzo.',
    from: 'circolo',
  ),
  (
    skill: KitSkill.project('tono-di-voce', '/progetti/circolo'),
    description: 'Come scrive il circolo.',
    from: 'circolo',
  ),
  (
    skill: KitSkill.prompt('riassunto', 'Calendario'),
    description: 'Riassume la settimana.',
    from: 'Calendario',
  ),
];

/// La scelta del caso vero: legge un gruppo, prepara eventi, segue una skill.
final kitTestKit = WorkKit(
  whatsapp: const KitWhatsapp(
    chats: [(id: '1@g.us', name: 'Serate del circolo')],
  ),
  servers: const [
    KitServer(
      name: 'Agenda del circolo',
      tools: ['elenca_eventi', 'proponi_evento'],
      mode: KitServerMode.ask,
    ),
  ],
  skills: [KitSkill.project('estrai-serate', '/progetti/circolo')],
);

List<Override> kitTestOverrides({
  bool linked = true,
  List<KitServerOption> servers = kitTestServers,
  Set<String> goneSkills = const {},
}) => [
  kitServerOptionsProvider.overrideWithValue(servers),
  kitWhatsappLinkedProvider.overrideWithValue(linked),
  kitChatsProvider.overrideWith((ref) async => kitTestChats),
  kitSkillOptionsProvider.overrideWith((ref) async => kitTestSkills),
  kitSkillFileGoneProvider.overrideWith(
    (ref, path) => goneSkills.any((name) => path.endsWith('/$name.md')),
  ),
];
