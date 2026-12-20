# Artefatti e risposte formattate in chat

Data: 2026-12-03. Richiesta dell'utente: «l'assistente in chat non fa
nessuna pretty print di una risposta; vorrei che ogni chat possa creare
artifacts in stile Claude, richiesti esplicitamente». Nome scelto
dall'utente: **Artefatti**.

## Perché le risposte erano piatte

- Il prompt della conversazione (`ai_orchestrator_service.dart`) chiedeva
  «concise explanations» e blocchi di codice Dart a ogni domanda: le
  risposte arrivavano come un paragrafo solo.
- Il prompt dell'Agente non diceva niente della forma oltre «outcome first».
- I risultati MCP (JSON su una riga) erano una riga lunghissima.
- Il lettore Markdown non conosceva elenchi annidati, caselle, barrato,
  riquadri `> [!NOTE]`, link nudi, colori nel codice.

## Cosa cambia

1. `artifacts/answer_style.dart`: `kAnswerFormatRules` (titoli, elenchi,
   tabelle, grassetto, codice con linguaggio, link alle fonti, lunghezza
   adatta alla domanda) e `kArtifactRules`, inclusi nel prompt della
   conversazione e in quello dell'Agente (più `kArtifactAgentRule`).
2. Lettore Markdown: elenchi annidati (2 spazi per livello), `- [ ]`/`- [x]`,
   righe di seguito di una voce, citazioni su più righe, riquadri, `~~barrato~~`,
   link nudi senza la punteggiatura finale; titoli con più respiro.
3. `code_highlight.dart`: colori nel codice scritti a mano (niente
   dipendenze), quattro famiglie (C, `#`, JSON, markup); un JSON su una
   riga si indenta nei blocchi e nei risultati degli strumenti.
4. Artefatti: `<artifact title="…" type="markdown|html|code|svg"
   language="…">…</artifact>` nel testo della risposta. Tag XML e non un
   recinto perché un documento ha spesso blocchi di codice suoi. Un tag
   dentro un blocco di codice resta testo; un tag non chiuso è un artefatto
   che si sta scrivendo.
   - Card di vetro in chat (`artifact_card.dart`), pannello a destra in
     `ChatWorkspace` (44 % della finestra, 380–720 px) o pagina intera se
     la finestra è stretta o fuori dalla chat.
   - `artifact_view.dart`: Anteprima/Sorgente (Markdown e SVG), sorgente
     colorato con numeri di riga, Copia, Salva… (selettore di file), Apri
     nel browser per HTML e SVG (cartella temporanea nuova, solo al clic).
   - Si salvano con la conversazione: vivono nel testo dei messaggi.
   - Una riscrittura con lo stesso titolo ha lo stesso id: il pannello
     aperto segue la versione che sta arrivando.

## Fuori da questo passo

- Nessuna webview: l'HTML si vede nel browser.
- Niente elenco degli artefatti della conversazione né cronologia delle
  versioni nel pannello.
- Mermaid resta codice.
