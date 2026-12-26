# Ogni progetto nasce con la sua squadra

Data: 2026-12-26. Richiesta dell'utente: ogni tipo di progetto ha i suoi
agenti di base, e «di default già quando creo un progetto ci devono essere
questi sottagenti», senza passare dal pannello Sottoagenti; devono sapersi
dividere il lavoro e seguirsi a vicenda.

## Cosa c'era

- Un progetto nuovo nasceva senza sottoagenti. «Aggiungi la squadra base»
  stava nel pannello Sottoagenti e dava a tutti Revisore, Tester e i
  linguaggi: a un reel, un Tester.
- Senza sottoagenti il planner sceglieva fra gli agenti interni di
  BrainiacPlus (`AgentRegistry`), che lavorano su cartelle che esistono solo
  nel codice di BrainiacPlus.
- Fra un passo e l'altro passavano poche parole, e chi eseguiva un pezzo non
  leggeva la richiesta intera.

## Cosa cambia

1. **La squadra giusta per ogni cosa** (`models/project_squad.dart`, Dart
   puro): per scheda della galleria (`kSquadByOutcome`), poi per ricetta
   (`kSquadByRecipe`). Da due a quattro membri. Mestieri nuovi in
   `team_roles.dart`: due per costruire (Dart e Flutter, Game design) e nove
   per i contenuti (sceneggiatura, testi, grafica, fotografia, montaggio,
   audio, modellazione 3D, ricerca, controllo finale).
2. **Nasce col progetto**: `ProjectCreationController` scrive i file in
   `.brainiac/agents/` prima del primo commit. Vale per wizard, chat e
   telefono, che passano tutti di lì. Un file che non si scrive non ferma la
   creazione.
3. **Si vede e si cambia prima** (`widgets/new_project/team_field.dart`): una
   riga con i nomi e «Cambia». Nessun passo in più: chi non la tocca ha la
   squadra di serie, e si può togliere tutta.
4. **Il planner usa quella** (`TeamPlanner.inProject`): in un progetto della
   persona gli agenti interni di BrainiacPlus non si offrono più. Senza
   sottoagenti lavora il Generalista. Chi legge soltanto è segnato, e un
   compito che chiede di far approvare qualcosa prima resta di uno solo.
5. **Il passaggio di consegne** (`team_orchestrator.dart`): ogni membro
   riceve la richiesta intera, chi ha lavorato prima, il suo resoconto (fino
   a 700 caratteri) e i file che ha toccato (`TeamSubtaskState.files`, salvati
   col compito: valgono anche dopo «Riprendi»).
6. **I progetti che ci sono già**: se hanno solo il Generalista, la striscia
   della squadra offre «Aggiungi la squadra base» coi nomi
   (`widgets/agents/add_squad_button.dart`). La squadra viene da
   `.brainiac/project.json`, o da cosa c'è nella cartella.

## Quanto costa

- La GPU fa una inferenza per volta: i membri lavorano **a turno**. La squadra
  migliora la divisione del lavoro e il controllo, non accorcia i tempi di un
  compito; un compito piccolo resta di uno solo.
- Ogni membro è una riga nel prompt del planner: meno di 700 caratteri per la
  squadra più grande. Le sue istruzioni entrano solo quando tocca a lui.

## Da provare

- Dal vivo con un modello locale: quante volte il planner divide bene, e
  quanto dura rispetto al Generalista da solo.
- La creazione vera su macOS e Windows è nei test dei loro workflow
  (`test/support/new_project_check.dart` controlla che i file della squadra ci
  siano).
