/// The skill the agent follows when it builds a panel's page («Fatto
/// dall'agente»): how a good panel interface is made in this app, plus the
/// shape and the look the person picked in «Crea un pannello». Dart puro:
/// the request is text that goes to the chat.
library;

/// The shape of the page: what the agent lays out.
enum PanelLayout { free, dashboard, chart, table, kanban, timeline }

/// The look of the page: colors, type and density.
enum PanelLook { app, minimal, dense, terminal }

/// The project skills that help build an interface, when installed from
/// the «Libreria skill»: the sheet offers them, the agent loads them.
const kInterfaceSkillIds = [
  'frontend-design',
  'web-design-guidelines',
  'design-mobile-apps',
  'prototype',
];

String _layoutRules(PanelLayout l) => switch (l) {
  PanelLayout.free =>
    'Forma: scegli tu quella che serve ai dati (cruscotto, grafico, tabella, '
        'colonne, cronologia), una sola, la più semplice che li fa capire.',
  PanelLayout.dashboard =>
    'Forma: cruscotto. In alto 3-4 card con un numero grande, la sua '
        'etichetta e la variazione (▲ verde, ▼ rossa); sotto un grafico che '
        'spiega il numero più importante. Le card vanno a capo sotto i 480 px.',
  PanelLayout.chart =>
    'Forma: un grafico solo, a tutta larghezza, in SVG: assi con etichette, '
        'griglia leggera, valori al passaggio del mouse (title o tooltip), '
        'legenda solo se le serie sono più di una. Sotto, una riga che dice '
        'cosa si vede.',
  PanelLayout.table =>
    'Forma: tabella. Intestazione fissa, righe alternate appena diverse, '
        'numeri allineati a destra, ordinamento con un clic sull\'intestazione '
        'e un campo di ricerca sopra. Sotto i 480 px diventa un elenco di card.',
  PanelLayout.kanban =>
    'Forma: colonne (da fare · in corso · fatto, o quelle che servono), '
        'ognuna col suo conteggio; card con titolo, una riga di dettaglio e '
        'un\'etichetta colorata. Scorrono in orizzontale se lo spazio manca.',
  PanelLayout.timeline =>
    'Forma: cronologia verticale. Un punto colorato per evento, la data '
        'a sinistra, titolo e una riga di dettaglio a destra; i più recenti '
        'in alto, i giorni separati da un\'intestazione.',
};

String _lookRules(PanelLook l) => switch (l) {
  PanelLook.app =>
    'Stile: come BrainiacPlus, neon e vetro. Sfondo #0B0717, superfici '
        'rgba(255,255,255,.05) con bordo rgba(255,255,255,.08) e angoli da '
        '14 px, testo #FFFFFF e #B9B4D0, accento {accent}, un alone leggero '
        '(box-shadow 0 0 24px) solo sull\'elemento più importante.',
  PanelLook.minimal =>
    'Stile: minimale. Sfondo #0B0717 pieno, niente ombre né aloni, linee '
        'sottili rgba(255,255,255,.1), molto spazio vuoto, un solo colore '
        'd\'accento ({accent}) usato poco: per il dato che conta.',
  PanelLook.dense =>
    'Stile: dati densi. Sfondo #0B0717, testo 12-13 px, righe da 28 px, '
        'numeri in font a larghezza fissa (tabular-nums), accento {accent} '
        'per i valori che cambiano; tutto deve stare senza scorrere a 420×360.',
  PanelLook.terminal =>
    'Stile: terminale. Sfondo #05030B, tutto in monospace, testo #D7FFE0, '
        'accento {accent} per prompt e titoli, cornici in caratteri ASCII o '
        'bordi da 1 px, nessun angolo arrotondato.',
};

/// The panel interface skill: what every page the agent builds follows.
String panelUiSkill({
  PanelLayout layout = PanelLayout.free,
  PanelLook look = PanelLook.app,
  String accent = '#FF7A1A',
}) =>
    '''
Skill «Interfacce dei pannelli» (segui ogni punto):
- ${_layoutRules(layout)}
- ${_lookRules(look).replaceAll('{accent}', accent)}
- Tipografia: system-ui, titolo 15-16 px semibold, testo 13 px, etichette 11 px maiuscole con spaziatura 0.08em. Numeri con tabular-nums e formato italiano (1.234,5).
- Gerarchia: una cosa sola deve saltare all'occhio; il resto è più piccolo e più tenue. Niente testo sotto il contrasto 4.5:1.
- Spazi su una griglia da 4 px (8, 12, 16, 24); margine del pannello 16 px.
- Deve funzionare da 300 a 1200 px di larghezza con CSS grid/flex e media query; nessuna barra di scorrimento orizzontale salvo le colonne.
- Stati: se i dati mancano mostra un messaggio vuoto gentile con cosa fare, mai una pagina bianca; se un dato è vecchio dillo.
- Interazioni: hover e focus visibili (outline 2 px dell'accento), tutto usabile da tastiera, tooltip coi valori esatti. Animazioni brevi (150-250 ms) e spente con prefers-reduced-motion.
- Grafici in SVG scritti a mano, con viewBox e preserveAspectRatio così si ridimensionano; colori dalla palette dello stile, mai più di 5.
- Codice: un solo file, CSS in <style> con variabili (--bg, --surface, --text, --muted, --accent), JS in <script> senza librerie; ordinato e commentato in breve.''';
