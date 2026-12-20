# Agenti in background come squadra del progetto

Data: 2026-12-17. Richiesta dell'utente (a voce): «migliorare UX e UI degli
agenti in background; deve essere proprio la famiglia, il team del progetto,
la gestione. Ogni subagente deve essere già specializzato in quello che deve
fare». Niente rifacimento enorme: tanti piccoli miglioramenti curati, con un
modello dati che il Workspace V.3D possa disegnare più avanti.

## Cosa c'era

Il pannello «Agenti in background» (`widgets/agents/background_agents_panel.dart`)
mostrava solo i **compiti**, raggruppati per progetto: stato, prompt, passi,
verdetto, la checklist della squadra con l'id grezzo dell'agente
(`project:tester`). Chi lavora a cosa non si vedeva; la squadra del progetto
(i sottoagenti di `.brainiac/agents/`) viveva solo nel pannello Sottoagenti
e nell'ufficio 3D.

## Cosa cambia

1. **Specialisti di ruolo pronti** (`models/team_roles.dart`, Dart puro): sei
   sottoagenti già specializzati, accanto ai dieci «Assistenti Plus» per
   linguaggio. Revisore (solo lettura + verify), Tester, Sicurezza (solo
   lettura + ricerca), Documentazione, Interfaccia, Architetto (solo lettura,
   ricerca, memoria). Ognuno ha solo gli strumenti del suo mestiere: chi
   rivede non modifica, chi controlla la sicurezza non esegue comandi. Si
   aggiungono come file normali, come gli Assistenti Plus.
2. **Squadra base in un clic** (pannello Sottoagenti, «Aggiungi la squadra
   base»): Revisore, Tester e gli esperti dei linguaggi che il progetto usa,
   entro il tetto di 8 (`ProjectAgentsService.maxTeam`).
3. **La squadra in cima ai compiti** (`widgets/agents/team_strip.dart`): per
   ogni progetto una striscia con il Generalista e i sottoagenti, ognuno col
   suo segno (cervello, icona del ruolo, logo del linguaggio, iniziale) e lo
   stato di adesso (Serve te · Fermo · Al lavoro · Aspetta la GPU · In coda ·
   Finito · Pronto), col puntino che pulsa per chi lavora o aspetta te (fermo
   con «Rimuovi animazioni»). Un clic su un membro mostra solo i suoi
   compiti. «Gestisci la squadra» apre il pannello Sottoagenti (resta
   l'unico che scrive i file degli agenti). Aperto da un progetto senza
   compiti, la squadra si vede lo stesso.
4. **Filtri e pulizia**: Tutti · Da vedere (serve te, fermi, falliti) ·
   Attivi · Finiti, coi conti; «Togli i finiti» toglie completati e
   annullati, mai un fallito che aspetta «Riprova».
5. **Ogni compito dice chi e quando**: segno e nome di chi ci lavora, «3 min
   fa», un filo colorato a sinistra con lo stato; nella checklist di squadra
   il nome del membro al posto dell'id grezzo.

## Il modello per il 3D

`models/project_team.dart` (Dart puro, mai salvato): `buildProjectTeam`
unisce i file dei sottoagenti e la coda in una lista di `TeamMember`
(`ref`, `name`, `role`, `kind`, `status`, `taskId`, conti). È quello che una
postazione dell'ufficio deve sapere: un membro, un posto. L'ufficio di oggi
ha la sua derivazione (`workspace3d/office/presence.dart`); il passo dopo è
far leggere alla stanza anche il `kind` (per il corpo o l'oggetto sulla
scrivania: lente per il Revisore, provetta per il Tester…) senza che l'area
AI importi la stanza.

## Fuori da qui (idee dopo)

- Il planner che sceglie il membro per ruolo (oggi legge già `role`).
- Assegnare un compito a un membro dalla striscia (oggi si fa dalla Scheda
  dell'ufficio).
- La stanza «Squadra» del Workspace V.3D generata dalla squadra base.
