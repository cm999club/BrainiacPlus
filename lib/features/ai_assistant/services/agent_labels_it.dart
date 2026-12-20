import '../models/agent_profile.dart';

/// Nome e descrizione in italiano di ogni agente del registro, SOLO per
/// mostrarli.
///
/// Il registro resta in inglese di proposito: `name` e `description`
/// finiscono nei prompt del pianificatore (team_orchestrator,
/// ai_orchestrator_service) e nella ricerca delle menzioni, e tradurli lì
/// cambierebbe ciò che il modello legge. Prima «Modelli per agente», la
/// card più grande della scheda AI, mostrava quei dodici nomi e dodici
/// descrizioni in inglese, così com'erano.
///
/// Gli agenti sono di dominio: ognuno lavora sul codice di una parte
/// dell'app, e la descrizione dice quale. «Core» non si usa: nell'app è il
/// nome della presenza dell'assistente.
///
/// Sta accanto al registro, non nel widget delle impostazioni, perché la
/// usano anche il menu delle menzioni e il badge «Agente: …» della chat.
const agentLabelsIt = <String, (String, String)>{
  'dashboard': ('Plancia', 'Il codice della plancia: metriche e grafici.'),
  'terminal': (
    'Terminale',
    'Il codice del terminale e dell\'esecuzione dei comandi.',
  ),
  'packages': (
    'Pacchetti',
    'Il codice della gestione pacchetti e degli installer.',
  ),
  'automation': (
    'Automazioni',
    'Il codice di automazioni, pianificazioni e flussi.',
  ),
  'file_manager': ('File', 'Il codice della gestione dei file.'),
  'ai_assistant': (
    'Assistente',
    'Il codice della chat e del coordinamento degli agenti.',
  ),
  'core': ('Codice condiviso', 'Servizi comuni, tema e codice di piattaforma.'),
  'code_review': (
    'Revisione del codice',
    'Cerca difetti, segreti esposti e codice asincrono rischioso.',
  ),
  'test': ('Test', 'Propone test e obiettivi di copertura.'),
  'safety': ('Sicurezza', 'Blocca operazioni pericolose e file protetti.'),
  'action': ('Azioni', 'Trasforma le richieste in azioni dell\'app.'),
  'coordinator': (
    'Coordinatore',
    'Coordina la verifica fra più agenti e ne riassume l\'esito.',
  ),
};

/// `(nome, descrizione)` da mostrare per [agent]. Un agente aggiunto al
/// registro senza una voce qui torna ai testi del registro: meglio inglese
/// che vuoto, e il test sulle chiavi se ne accorge.
(String, String) agentLabelIt(AgentProfile agent) =>
    agentLabelsIt[agent.id] ?? (agent.name, agent.description);
