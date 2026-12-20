# Editor da IDE, viste della chat, ricerca, disposizione — design

Data: 2026-12-05 · Richiesta dell'utente (secondo giro della chat «neon vetro»).

## Richiesta

- Per aprire i file c'era già l'editor a destra della pagina del progetto:
  usarlo, non farne un altro, e farne un vero editor da IDE (colonna dei
  numeri e il resto).
- Le sezioni della chat si devono poter disporre: misura delle schede,
  posizione, fisse o staccate.
- Chat: vista compatta · ragionamento · normale, così le ricerche non
  riempiono lo scorrimento.
- «La ricerca in chat c'è?» No (solo il filtro dei titoli a lato): ora sì.

## Scelte

**Un editor solo** (`lib/core/widgets/code_editor/`): `CodeEditor` +
`CodeEditorController` (colori con l'evidenziatore senza perdite della chat,
`highlightCode`, ricalcolati solo se il testo cambia; occorrenze della
ricerca sovrapposte; durante una composizione IME il disegno di Flutter).
Numeri di riga allineati con una `StrutStyle` forzata, riga del cursore
accesa, niente a capo (scorrimento orizzontale, barre di scorrimento in
fondo alla vista con `notificationPredicate`), Tab/Maiusc+Tab su più righe,
Invio che tiene il rientro (`{|}` apre tre righe), Ctrl+F cerca, Ctrl+H
sostituisce, Ctrl+G o «:42» va alla riga, F3, Ctrl+S, barra di stato
(riga, colonna, selezione, righe, linguaggio). Operazioni pure in
`code_text_ops.dart`. Lo usano: la colonna del codice della pagina del
progetto, la finestra staccata del documento, il pannello dei file e degli
artefatti della chat (anche in sola lettura, così la ricerca c'è sempre).
Lettura con `loadChatFile`: un binario o un file enorme lo dicono.

**Nella pagina del progetto** le righe dei file della chat aprono la
colonna del codice a destra (`ChatFileOpener`, InheritedWidget controllato
per primo da `openChatFile`); fuori dal progetto o senza colonna, il
pannello della chat.

**Viste** (`chatViewModeProvider`, prefs `chat_view_mode`): compatta chiude
le risposte oltre ~12 righe a 200 px sfumati con «Mostra tutto» (solo se
misurate più alte), nasconde ragionamento finito, etichetta dell'agente e
striscia d'impatto, riduce i file a «N file»; ragionamento apre il
ragionamento in ogni risposta; normale com'era, con i file oltre 6 dietro
«Altri N file». Barra di vetro che galleggia sui messaggi.

**Ricerca** (Ctrl+F nel pannello, o la lente): testo e ragionamento, si
parte dal messaggio più recente, su/giù, «n di m», il messaggio acceso da un
bordo arancio e aperto anche in compatta; salto stimato e poi
`ensureVisible` perché la lista costruisce solo i messaggi vicini.

**Disposizione** (`chatLayoutProvider`, prefs `chat_layout_v1`, solo nella
chat a tutta pagina, `ChatLayoutHost`): bordi trascinabili per la colonna
delle conversazioni e per il pannello agganciato; menu con conversazioni a
lato sì/no, pannello a destra o a sinistra, larghezza del testo (stretta ·
media · piena), ripristina. Staccare e riagganciare il pannello resta dalla
sua barra.

## Fuori

- La chat della pagina del progetto non ha il menu della disposizione (la
  pagina ha già le sue colonne ridimensionabili).
- Evidenziare la parola cercata dentro il Markdown della risposta.
