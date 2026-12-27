# Il Core sullo schermo ha il volto dell'app

Data: 2026-12-26

## Cosa ha chiesto la persona

Il Core fuori dalla finestra non somigliava a quello aggiornato nell'app. Deve
avere gli stati, poter stare **chiuso, solo con il cervello**, ed essere
**aperto**, e migliorare nettamente.

Il motivo: nell'app il Core è `lib/core/widgets/brainiac/`; fuori lo disegna
l'estensione GNOME (`core.js`), che era rimasta alla sfera del 16 dicembre.

## Le scelte

1. **Due forme.** Chiuso: il cervello del logo (logo 3D v3) con l'orbita e i
   pianeti che girano. Aperto: «lei», 250 punti di altezza, e sotto i piedi una
   barra con lo stato in parole, parla o ferma, chat o agenti, chiudi. Dal
   cervello nasce lei: il cervello diventa i capelli, l'orbita scende alla vita.
2. **Chi apre.** La persona, con un clic, dal menu o dalla tastiera, e la
   scelta resta. Una frase nuova nel fumetto la apre da sola; quattro secondi
   dopo che il fumetto è sparito si richiude. Chiusa mentre parla, resta chiusa.
3. **Otto stati**, nell'ordine in cui vincono: parla, ascolta, pensa, chiede,
   errore, fatto, al lavoro, calma. «Fatto» ed «errore» durano 10 secondi dalla
   fine del compito. Ogni stato ha posa, alone e ritmo dell'orbita, e un segno
   accanto alla testa (barre, puntini, numero di agenti, `?`, `!`, spunta): si
   legge anche da chiuso e senza distinguere i colori.
4. **I capelli** seguono la regola del 19 dicembre: corti quando appare, saluta
   o aspetta, lunghi quando lavora o ha finito.
5. **Un clic da aperta** le parla; se chiede qualcosa o c'è un errore porta
   agli agenti. I clic accanto a lei vanno alla finestra sotto.
6. **Le regole restano nell'app.** Il fotogramma porta in più `label`, `agents`
   e `route`; la versione resta 1 perché nessun campo ha cambiato senso.
7. **Costo.** Le immagini si riducono una volta alla misura dello schermo; a
   riposo 15 disegni al secondo, con le animazioni del desktop spente nessuno.

## Per sistema

- **Linux con GNOME**: provato su GNOME Shell 46 senza schermo. Da provare a
  mano sulla 50.
- **macOS, Windows, Linux senza GNOME**: il Core sullo schermo non c'era e non
  c'è; resta quello dentro la finestra. Servirebbe una finestra trasparente
  sempre in primo piano nel runner di ogni sistema: lavoro a parte.
- **Android e iPhone**: non toccati.

## Uno solo alla volta (2026-12-27)

L'utente vedeva due Core insieme: «lei» dentro la finestra dell'app e l'altro
sul desktop. Regola: finché la finestra dell'app si vede c'è solo quella
dentro.

- «Si vede» = almeno metà della finestra è su uno schermo e non sotto altre
  finestre; smette di valere sotto il 35 %. Due soglie, perché una finestra
  trascinata lungo il bordo non la faccia andare e venire.
- Lo decide l'estensione (`core_sight.js`): su Wayland l'app non sa di essere
  coperta né su quale spazio di lavoro è. Il fotogramma non cambia.
- Ogni cambio si guarda dopo 250 ms, poi il passaggio sfuma in 350 ms.
- Conta la finestra, non la pagina: in Impostazioni o con la chat aperta «lei»
  non è disegnata, e il Core del desktop non salta fuori a ogni cambio di
  pagina. Alternativa scartata: far dire all'app quando la disegna.
