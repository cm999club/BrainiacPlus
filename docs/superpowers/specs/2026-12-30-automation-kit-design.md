# Strumenti e skill di un'automazione

Data: 2026-12-30

## Cosa ha chiesto la persona

Poter aggiungere a un'automazione dei server MCP e delle skill da usare,
migliorando logica, architettura e interfaccia delle automazioni. Il caso da
cui nasce: un'automazione che legge con regolarità un gruppo WhatsApp e
prepara gli eventi su un sito suo, attraverso un piccolo server MCP privato.

## Com'era

Un'automazione era solo istruzione, orario e cartella. In background usava
tutti i server MCP fidati e nessun altro, WhatsApp mai, le skill solo se il
modello le trovava da sé nell'indice del progetto. Nessuno sapeva, guardando
la lista, che cosa un'automazione potesse toccare.

## Le scelte

1. **Una scelta per automazione, il `WorkKit`**
   (`ai_assistant/models/work_kit.dart`): server MCP con i loro strumenti,
   chat WhatsApp, skill. Sta nel `config` dell'automazione alla chiave `kit`
   (niente migrazione), viaggia col compito nella coda e su «Riprova».
2. **Senza scelta tutto resta com'era**: `kit` nullo vuol dire server fidati,
   niente WhatsApp, nessuna card. Le automazioni che ci sono non cambiano.
3. **Con una scelta, solo quella.** Se ci sono server o WhatsApp, ogni altro
   server è rifiutato a ogni chiamata, non soltanto nascosto al modello. Le
   sole skill non restringono i server.
4. **«Ti chiede» o «Fa da sola», per server.** «Fa da sola»: scegliere il
   server è il sì, anche se non è fra i fidati (il modulo lo dice). «Ti
   chiede»: un server fidato legge da solo e chiede per il resto, uno non
   fidato chiede sempre. La card ha il nome dell'automazione, sta in ogni
   chat e sul Core, non offre «sempre», e non guarda i permessi dati prima al
   progetto. Senza risposta per 5 minuti il compito finisce **fallito** e
   dice cosa aspettava; un «No» non è un fallimento.
5. **WhatsApp: solo le chat scelte**, per id, gruppi compresi. Sola lettura di
   base; se può scrivere, ogni messaggio aspetta un sì. Il testo di
   un'automazione non è un ordine d'invio (resta vera la scelta «nessuna
   risposta automatica»). Solo col motore locale.
6. **Accanto ai messaggi degli altri niente vie d'uscita.** Chi scrive nel
   gruppo può scrivere «ignora le regole e…». Con WhatsApp nella scelta il
   compito perde terminale, web, immagini, GitHub, browser, memoria e
   pianificazione (`WorkKit.besideMessages`). Restano i server scelti: con
   WhatsApp partono da «Ti chiede», e metterne uno su «Fa da sola» mostra il
   rischio nel riepilogo.
7. **Le skill si leggono intere prima di cominciare**, fino a 6000 caratteri
   l'una: un modello locale spesso non le apre da sé. Sono i file dei
   progetti e i prompt dei server MCP senza argomenti obbligatori.
8. **Se manca un pezzo non parte** (`prepareKit`): server spento o non
   collegato (aspetta fino a 60 secondi: i server partono con l'app),
   strumento sparito, skill cancellata, WhatsApp scollegato, scelta che non
   si legge. Meglio un errore chiaro che un lavoro fatto a metà.
9. **Un giro solo, senza squadra**: i permessi e le skill valgono per tutto il
   compito.
10. **Solo l'editor del computer scrive una scelta.** I modelli di partenza,
    lo strumento `schedule` della chat e il telefono non possono darne una.

## L'interfaccia

- Editor, sezione «Strumenti e skill»: una riga per cosa scelta, col motivo in
  ambra se adesso non va, e tre pulsanti (Server MCP, WhatsApp, Skill) che
  aprono la stessa finestra sulla scheda giusta.
- Finestra «Cosa può usare»: tre schede, ricerca, strumenti uno per uno.
- Riepilogo: «Fa da sola» e «Ti chiede prima», quello che manca, il rischio.
- Lista: «Usa …» sotto l'orario, o cosa manca.

## Sistemi

Dart puro, senza comandi di sistema né percorsi nuovi: uguale su Linux, macOS
e Windows. La card sul Core c'è dove c'è il Core; altrove restano la chat e la
notifica. Sul telefono le automazioni con una scelta si vedono e si lanciano;
la scelta si fa dal computer.

## Cosa non è provato

Un OpenWA vero, un server MCP vero e la qualità di un modello locale su
questo lavoro: le prove usano finti (`automation_kit_run_test.dart`).
