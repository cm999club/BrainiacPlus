# Workspace V.3D — i dialoghi della stanza e dell'ufficio, poi la presenza fuori dalla stanza: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use `- [ ]`.

**Goal:** ogni dialogo, conferma, menu, foglio e barra di decisione che si
apre dalla stanza o dall'ufficio ha **una sola forma** e **una sola
grammatica**: testata con titolo (al massimo due righe) e ✕, corpo che
scorre con la barra di scorrimento in vista, riga delle azioni sempre in
vista con l'ordine fisso «[extra o rimozione a sinistra] … [Annulla]
[Primaria con icona]», il rosso solo sul pulsante che toglie o fa perdere,
il viola con testo bianco per «scelto», Esc / Invio / Ctrl+Invio con le
stesse regole ovunque, il focus iniziale sulla cosa giusta, il nome del
dialogo detto a Orca all'apertura, e le bozze che non si perdono in
silenzio. Le tre famiglie di oggi (`roomPanel`, le sue copie a mano in
`body_editor.dart` e `agent_card.dart`, gli `AlertDialog` nudi del tema M3)
diventano una. Poi, «e continua»: la **presenza dell'ufficio fuori dalla
stanza**, un chip nella testata della plancia che cambia solo sui passaggi
e apre la Scheda dell'agente.

**Architecture:** due parti, in quest'ordine.

1. **Parte A — il guscio e le migrazioni** (task 1-6). Un file nuovo,
   `lib/features/workspace3d/widgets/room_dialog.dart`, è l'unico posto
   della feature che chiama `showDialog`, `PopupMenuButton`/`showMenu` e
   costruisce un `Dialog`: `showRoomDialog` + `RoomDialog` (il guscio),
   `roomConfirm` (le conferme, costruite su `RoomDialog`), `RoomAction`
   (una riga di azioni dichiarata, non disegnata a mano), `RoomMenuButton`
   (i menu a comparsa), e gli aiuti condivisi oggi copiati
   (`roomChoiceChip`, `roomColorDot`, `roomNote`, `roomName`).
   `roomPanel` resta come nome per un task, poi delega a `RoomDialog` e
   sparisce nel task 5. Una **guardia** (`room_dialogs_guard_test.dart`)
   legge i sorgenti di `lib/features/workspace3d/` e fallisce per ogni
   `showDialog`, `showModalBottomSheet`, `showMenu`, `showGeneralDialog`,
   `PopupMenuButton<`, `AlertDialog(`, `SimpleDialog(`, `Dialog(` fuori da
   `room_dialog.dart` che non sia in un elenco di eccezioni **con il
   motivo**; l'elenco nasce nel task 1 con ogni sito di oggi («migra nel
   task N») e si accorcia a ogni task; una voce che non corrisponde più a
   niente fa fallire la guardia (niente eccezioni morte). Alla fine restano
   solo i selettori di file nativi (GTK, non si vestono) e il foglio dei
   dettagli di una run (condiviso con il resto dell'app, vestito per la
   stanza con due parametri).
   Le migrazioni vanno a lotti per **tipo di dialogo**, un commit per lotto:
   conferme (task 2), editor a scelte (task 3), testi e scelte semplici
   (task 4), Catalogo ed Elenco (task 5), menu e barre (task 6).
2. **Parte B — presenza fuori dalla stanza** (task 7): un provider derivato
   `officeHeadlineProvider` che legge `officePresenceProvider` ma **non**
   cambia valore con la fase del modello o i passi, e un chip nella
   `DashboardTopBar` che si ricostruisce solo quando il suo valore cambia.
   Il tocco apre la stanza con la Scheda dell'agente
   (`Workspace3dScreen(openAgent: …)`).
3. **Le foto** (task 8): gli scatti dei dialoghi principali a 1440 × 900 e
   1000 × 700 in `workspace3d_png_test.dart`.

**Perché proprio la presenza, per «e continua».** *Scelta di Claude su
delega (2026-11-13).* Fra le voci di «5. Dopo» della spec dei concorrenti
che non chiedono niente di vietato:
- **«Rivedi»** (una run finita ripercorsa dai dati salvati) è la prima per
  valore, ma i dati per farla non ci sono: lo storico delle run
  (`AgentRunInfo`) tiene solo aggregati (passi, durata, token, file
  scritti), e gli unici dati per passo sono i `TaskEvent` dei compiti
  dell'ufficio, a grana grossa (in coda, al lavoro, chiede, fine) — che la
  linea del tempo della Scheda mostra già a parole. Un «Rivedi» vero chiede
  prima un registratore dei passi (formato nuovo, tetto, migrazione): un
  giro suo.
- **«Sala macchine»** sul basamento del Core chiede disegno nuovo nello
  strato proiettato (budget dei frame, PNG, guardie delle ricostruzioni):
  più grande di un task.
- **«Pianta»/«Allinea»** chiedono l'aggancio e i metri scritti della voce
  «Modifica»: un giro di editing.
- **La presenza fuori dalla stanza** usa dati che esistono già
  (`officePresenceProvider`, `officeUrgency`, `presenceShort`), serve ogni
  giorno nel posto dove la persona passa più tempo (la plancia classica), e
  chiude il buco più evidente dell'ufficio: un agente che ti aspetta non si
  vede finché non entri nella stanza. Un task, con una guardia sul costo
  delle ricostruzioni.

**Tech Stack:** Flutter 3.44, Riverpod 2.6.1, Material 3 già in uso
(`Dialog`, `PopupMenuButton`, `ChoiceChip`, `Scrollbar`, `PopScope`,
`CallbackShortcuts`, `FocusTraversalGroup` + `OrderedTraversalPolicy`,
`SemanticsService.sendAnnouncement`), `AppIcons` (Lucide), `HudTheme`.
**Nessuna dipendenza nuova.**

**Spec:** `docs/superpowers/specs/2026-11-11-workspace-3d-design.md` (la
stanza, il Catalogo, la modifica; il task 1 aggiunge la sezione «I dialoghi
della stanza (2026-11-13)» con le regole e le scelte di questo piano),
`docs/superpowers/specs/2026-11-12-workspace-v3d-competitors.md` (2 «UX»:
anteprima fantasma e annulla al posto delle conferme; 5 «Dopo»: «Presenza
fuori dalla stanza»). Le prove degli audit (PNG prima del giro, a 1440 × 900
e 1000 × 700) sono in
`/tmp/claude-1000/-home-utente-BrainiacPlus--claude-worktrees-window-rounded-corners-linux-f4ac64/7aa322eb-c4a3-4c14-9671-0584e1db303a/scratchpad/{dlgaudit,a11y-audit,copyflow}/`:
servono da «prima» per il confronto del task 8, **non** si copiano nel repo.

## Global Constraints
- **Delega dell'utente:** «Migliora ux e ui dei dialog, e continua»; le
  scelte di disegno sono delegate. Ogni scelta presa qui o durante il
  lavoro si scrive come «Scelta di Claude su delega (2026-11-13)» col
  motivo (nel commit, e quelle di questo piano anche nella spec della
  stanza, task 1). **Resta vietato**: push e merge, upgrade di
  Flutter/SDK, scaricare modelli o far girare inferenza sulla GPU, rete,
  comandi distruttivi.
- Si lavora **solo** in
  `/home/utente/BrainiacPlus/.claude/worktrees/window-rounded-corners-linux-f4ac64`,
  con percorsi assoluti. Non si toccano: `lib/main.dart`, `pubspec.yaml`,
  `android/`, `ios/`, `.env*`, `.claude/CLAUDE.md`, `graphify-out/` (le sue
  modifiche estranee restano fuori da ogni commit: `git add` per percorso,
  mai `-A`), `test/_tmp_audit_a11y/` (non tracciata, di un altro agente).
  Nessuna dipendenza nuova.
- **Ambito:** i dialoghi raggiungibili dalla stanza e dall'ufficio. Fuori da
  `lib/features/workspace3d/` si toccano solo: `showRunDetailSheet`
  (`lib/features/ai_assistant/screens/agent_runs_screen.dart`, due
  parametri facoltativi, predefiniti invariati per il resto dell'app),
  `lib/routes/app_routes.dart` (l'argomento `openAgent`) e
  `lib/features/dashboard/widgets/hud/dashboard_top_bar.dart` (il chip del
  task 7). `confirmDiscardEdits` (`unsaved_edits.dart`) si **riusa** com'è.
- **Le chiavi non cambiano.** Ogni `ValueKey('workspace3d.…')` di oggi resta
  sul controllo che fa la stessa cosa (`workspace3d.panel` sul riquadro del
  guscio, `workspace3d.clear`/`.cancel`/`.confirm`,
  `workspace3d.card.cancel.confirm`, `workspace3d.card.letgo.keep`,
  `workspace3d.color.cancel`, `workspace3d.body.cancel`, …); le chiavi nuove
  si aggiungono e basta. Un test che cerca per **testo** una parola che
  questo piano cambia si aggiorna nello stesso task, mai si cancella.
- **Le regole dei pulsanti** (*Scelta di Claude su delega (2026-11-13)*):
  - ordine fisso: a sinistra le azioni extra (`Casuale`, `Com'era`,
    `Copia gli avvisi`) e le rimozioni secondarie di un editor (`Scollega`,
    `Togli la scritta`); a destra `Annulla` (testo) poi la primaria
    (piena, **con icona**). Vale per dialoghi, barre di anteprima e banner.
  - **rosso** (`HudTheme.danger` pieno, testo bianco, icona) solo sul
    pulsante che toglie o fa perdere qualcosa: `Svuota`, `Ferma`,
    `Rimetti i file`, `Lascia stare`, `Scarta`. Una rimozione secondaria in
    un editor è `TextButton.icon` col testo rosso, a sinistra. La primaria
    che **fa** è il `FilledButton.icon` corallo del tema.
  - **viola** (`HudTheme.violet` pieno, testo bianco, la spunta **al posto**
    dell'avatar) vuol dire «scelto», ovunque; verde, ambra e rosso restano
    agli stati dell'ufficio (anche nel menu Qualità, che oggi usa la spunta
    verde di «finito»).
  - si chiede conferma solo per ciò che non si annulla con un Ctrl+Z, o per
    una rimozione di massa (`Svuota`, fino a 64 oggetti, e il Ctrl+Z vale
    solo per la storia di questa sessione). Le modifiche a un oggetto solo
    **non chiedono mai** e il loro esito finisce con la frase del Ctrl+Z.
- **Le regole delle parole** (*Scelta di Claude su delega (2026-11-13)*),
  scritte una volta in `guide/room_guide.dart` («una tabella sola»):
  - **«Annulla»** vuol dire solo «chiudi senza fare niente»: è il
    pulsante di rinuncia di ogni dialogo, conferma e barra di anteprima (via
    «Non ora», «No», «Lascia così», «Lascialo lavorare», «Tienilo»,
    «Continua a modificare»). Il ripristino dei file di un compito diventa
    «Rimetti i file»; il controllo del Ctrl+Z tiene «Annulla: … (Ctrl+Z)»
    solo come tooltip della sua icona.
  - titoli: un pannello è un nome o un'azione con l'oggetto («Colore di
    «Cubo»», «Scritta di «Cubo»», «Corpo di «Revisore»», «Rinomina
    «Cubo»», «Nuova postazione», «Disponi l'ufficio»), **mai** una frase
    sospesa che finisce con «…»; una conferma è una domanda all'infinito
    («Svuotare la stanza?», «Fermare «Revisore»?»); i «…» solo su voci di
    menu e pulsanti che aprono qualcosa. Un nome dentro «» si accorcia a 40
    caratteri con «…» (`roomName`); il nome intero resta nella `Semantics`.
  - un concetto, una parola: **luce propria** (via «Bagliore»);
    **«Il mio catalogo»** come nome proprio, sempre fra «» («Salva in «Il
    mio catalogo»…», «Salvato in «Il mio catalogo» come «X»»; via «tuo
    catalogo»); **Metti** per mettere nella stanza («Metti una forma…»,
    «Metti una postazione…»), **Aggiungi** solo per la scelta multipla;
    **Ingresso** per la camera di partenza (via «Centra» e «punto di
    partenza»); **Valore vivo** come nome, **Collega/Scollega** come
    verbi; **animazioni** al posto di «segni vivi» nelle parole per la
    persona (il nome nel codice resta); niente «run» né «esiti» nelle
    parole per la persona («lavori», «riga sotto la stanza»).
- **Tastiera** (*Scelta di Claude su delega (2026-11-13)*): Esc, il clic
  fuori e ✕ chiedono `maybePop` (passano dalla guardia delle bozze);
  `Annulla` e la primaria chiamano `pop` (non chiedono mai); Invio in un
  campo di una riga = primaria se accesa; **Ctrl+Invio** (e Ctrl+Invio del
  tastierino) = primaria se accesa, in **ogni** dialogo con una primaria;
  Invio su un chip o una riga col focus li attiva come oggi. Le cifre, C,
  F2, Canc e le frecce **non** arrivano alla stanza mentre un dialogo, un
  menu o il campo di una barra ha il focus.
- **Orca su Linux** non legge né i nomi dei dialoghi né lo stato dei chip:
  il guscio annuncia «‹titolo›. Esc chiude.» una volta dopo il primo frame,
  ogni scelta dice «Scelto: …», ogni menu dice l'esito («Qualità:
  bilanciata.», «Vista: dall'alto.»), ogni esito di una modifica della
  persona finisce con la frase del Ctrl+Z (`undoHint` in `room_guide.dart`:
  «Ctrl+Z la riporta com'era.»); un'applicazione che non cambia niente
  non dice niente e non scrive op.
- **Animazioni:** il guscio e `roomConfirm` si aprono senza dissolvenza con
  «riduci movimento» o col risparmio energetico dell'app, come
  `confirmDiscardEdits`.
- Testi in italiano; ogni stato con parole e glifo, mai solo colore; colori
  solo `HudToken`/`HudTheme`; icone da `AppIcons` (una mancante si
  aggiunge lì, Lucide); niente `print`/`debugPrint`; niente blur sopra la
  stanza (i pannelli restano pieni, `HudTheme.panel`).
- Gate di ogni task: `dart format lib test tool && flutter analyze && flutter test`
  (14852 test prima di questo giro). Per i task che cambiano ciò che si
  vede, le PNG di `WORKSPACE3D_PNG` rifatte e **aperte**.
- Commit semantici in inglese, uno per task, messaggio = cosa + perché, con
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Niente push,
  niente merge.

## Interfaces (decise qui, valgono per tutti i task)
- **Guscio** — `lib/features/workspace3d/widgets/room_dialog.dart` (nuovo):
  ```dart
  enum RoomDialogSize { compact, regular, wide } // 400, 440, 560 px
  enum RoomActionTone { primary, danger, plain, dangerText }
  class RoomAction {
    const RoomAction({required this.key, required this.label, this.icon,
      required this.onPressed, this.why, this.tone = RoomActionTone.plain,
      this.semanticsLabel});
    final Key key; final String label; final IconData? icon;
    final VoidCallback? onPressed;   // null = spento
    final String? why;               // spento: il perché, con buttonTip
    final RoomActionTone tone; final String? semanticsLabel;
  }
  class RoomDialog extends StatefulWidget {
    const RoomDialog({super.key, required this.title, this.subtitle,
      this.icon, this.iconColor, this.top, this.aside, this.asideWidth = 200,
      required this.body, this.leading = const [], this.cancel, this.primary,
      this.size = RoomDialogSize.regular, this.maxHeight = 560,
      this.tight = false, this.dirty, this.discardMessage,
      this.initialFocus, this.announce = true, this.scrollController});
    final String title;            // già accorciato con roomName dove serve
    final String? subtitle;        // una riga sotto il titolo, 13 px, 0.7
    final IconData? icon;          // le conferme: AppIcons.warning in ambra
    final Color? iconColor;
    final Widget? top;             // sotto la testata, non scorre (schede, filtro)
    final Widget? aside;           // colonna fissa a sinistra se c'è posto (Corpo)
    final double asideWidth;
    final List<Widget> body;       // scorre, con Scrollbar
    final List<RoomAction> leading;   // a sinistra nella riga delle azioni
    final RoomAction? cancel;      // «Annulla»: pop(), mai la domanda
    final RoomAction? primary;     // Invio nei campi, Ctrl+Invio ovunque
    final RoomDialogSize size; final double maxHeight;
    final bool tight;              // altezza fissa = min(maxHeight, h - 80), corpo Expanded
    final ValueListenable<bool>? dirty;  // vero: Esc/fuori/✕ chiedono
    final String? discardMessage;  // per confirmDiscardEdits(message:)
    final FocusNode? initialFocus; // null: il primo focusabile del corpo
    final bool announce;
    final ScrollController? scrollController;
  }
  Future<T?> showRoomDialog<T>(BuildContext context,
      {required WidgetBuilder builder, bool barrierDismissible = true});
  Future<bool> roomConfirm(BuildContext context, {required String title,
      required String body, Widget? detail, required RoomAction go,
      Key keepKey = const ValueKey('workspace3d.confirm.keep'),
      String keepLabel = 'Annulla', IconData icon = AppIcons.warning});
  String roomName(String name, {int max = 40});
  Widget roomNote(String text, {Key? key, Color? color});
  Widget roomChoiceChip({required Key key, required String label,
      required bool selected, required ValueChanged<bool>? onSelected,
      Widget? avatar, String? why, FocusNode? focusNode, String? semanticsLabel});
  Widget roomColorDot(Color c, {double size = 14});
  ```
  Misure del guscio: larghezza `min(size, larghezza finestra − 32)`,
  altezza `min(maxHeight, altezza finestra − 80)`; `HudTheme.panel`,
  raggio 16, bordo `HudTheme.violetSoft` a 0,25 (come menu e barre);
  testata `fromLTRB(20, 16, 12, 8)`, titolo 17 px w700 bianco, `maxLines: 2`
  con «…», dentro `Semantics(header: true)`; il tutto in
  `Semantics(scopesRoute: true, namesRoute: true, explicitChildNodes: true,
  label: title)`; un filo (`Divider` 1 px, bianco 0,08) fra testata e corpo
  e fra corpo e azioni; corpo in `Scrollbar` (pollice sempre in vista
  quando il contenuto scorre) + `ListView`, rientro dei testi **4 px** (lo
  stesso di `roomSection`; `roomRow` passa a `contentPadding` orizzontale
  4); riga delle azioni `fromLTRB(16, 8, 12, 12)`. Ordine del Tab con
  `OrderedTraversalPolicy`: corpo (1) → azioni (2) → ✕ (3). `aside` sta a
  sinistra se la larghezza del dialogo è ≥ 540, sopra il corpo (e scorre
  con lui) altrimenti. Il riquadro tiene `ValueKey('workspace3d.panel')`;
  ✕ `ValueKey('workspace3d.panel.close')`, tooltip «Chiudi (Esc)».
  `roomConfirm`: `RoomDialog(size: compact, icon: AppIcons.warning in
  HudTheme.amber, body: [roomNote(body), ?detail], cancel: Annulla con
  keepKey, primary: go)`, focus iniziale su «Annulla», restituisce `true`
  solo con `go`. `RoomActionTone.danger` = `FilledButton.icon` con
  `backgroundColor: HudTheme.danger`, `foregroundColor: Colors.white`.
  `roomChoiceChip` = la regola di `_ColorChooser._choice` di oggi: scelto =
  `HudTheme.violet`, testo bianco, `AppIcons.check` al posto dell'avatar;
  non scelto = bordo bianco 0,35; spento con `why` → `buttonTip(why)`.
  `roomColorDot` = il `_dot` di oggi, bordo bianco 0,35 (si vede anche
  «notte» su `HudTheme.panel`).
- **Menu** — nello stesso file:
  ```dart
  enum RoomMenuSide { above, below }
  class RoomMenuEntry<T> {
    const RoomMenuEntry({required this.key, required this.value,
      required this.label, this.icon, this.shortcut, this.checked = false,
      this.danger = false, this.dividerBefore = false, this.enabled = true});
    // riga densa 40 px: icona 16 · testo · scorciatoia a destra (12 px,
    // bianco 0,55, ExcludeSemantics); `checked` = spunta violetSoft;
    // la Semantics dice «‹testo›, scelta» per la voce checked.
  }
  class RoomMenuButton<T> extends StatelessWidget {
    const RoomMenuButton({super.key, required this.entries,
      required this.onSelected, required this.child, this.tooltip,
      this.side = RoomMenuSide.below, this.current});
  }
  ```
  `side: above` apre il menu sopra il pulsante: la sua altezza è la somma
  delle righe (40) e dei divisori (9) più 16, e il menu finisce 4 px sopra
  il bordo alto del pulsante; con più del 60 % dell'altezza della finestra
  il menu scorre. `current` = `initialValue` (il focus da tastiera parte
  dalla scelta di oggi). Forma: raggio 16, bordo violetSoft 0,25,
  `HudTheme.panel`.
- **Parole** — in `guide/room_guide.dart`:
  `const kRoomCancel = 'Annulla'`;
  `String undoHint({bool plural = false})` («Ctrl+Z la riporta com'era.» /
  «Ctrl+Z li rimette.»);
  `String dialogOpenWords(String title)` («‹titolo›. Esc chiude.»);
  `String chosenWords(String what)` («Scelto: ‹what›.»);
  `const kMyCatalog = '«Il mio catalogo»'`;
  `String bindingSentence(BindingSource s, BindingTarget t, …)` e
  `String bindingShort(…)` in `live/live_readings.dart` (vedi task 3).
- **Valore vivo** — `BindingTarget` tiene i suoi valori; le parole
  (`bindingTargetWords`) diventano «Si abbassa», «Si illumina», «Appare e
  sparisce», «Mostra il valore»; una scelta nuova parte con
  `BindingTarget.emissive` già scelto.
- **Elenco** — `showEntityList(…, required ValueChanged<Set<String>> onPicked)`:
  la scelta multipla cambia **in diretta** (la selezione della stanza non è
  un documento: niente guardia delle bozze); `ListAction.add` sparisce;
  `ListAction.clear` resta (dal pulsante in basso a sinistra).
- **Catalogo** — `enum CatalogTab { stations, shapes, mine, models }`;
  `showCatalog(…, CatalogTab tab = CatalogTab.stations, ValueChanged<CatalogTab>? onTab)`
  (`shapesFirst` sparisce: chi lo passava passa `tab: CatalogTab.shapes`);
  `PickArrange({ProjectPick? project})` (con `project` la stanza salta il
  selettore dei progetti).
- **Scheda** — `showRunDetailSheet(…, Color? background, bool showClose = false)`
  (predefiniti = oggi; ✕ `ValueKey('runs.detail.close')`).
- **Presenza** — `lib/features/workspace3d/providers/office_headline_provider.dart`:
  `typedef OfficeHeadline = ({AgentRef agent, String name, PresenceKind kind, int needsYou, int working})`;
  `final officeHeadlineProvider = Provider<OfficeHeadline?>(…)` (solo
  `needsYou`, `failed` non visto, `working`; null altrimenti; il valore è un
  record: uguale se le parti sono uguali, quindi fase e passi **non** lo
  cambiano); `String officeHeadlineWords(OfficeHeadline h)` («Revisore ti
  aspetta», «Revisore e altri 2 ti aspettano», «Revisore si è fermato»,
  «Revisore al lavoro»). `Workspace3dScreen({super.key, this.openAgent})`,
  `final AgentRef? openAgent`; la rotta `workspace3d` legge
  `ModalRoute.settings.arguments as AgentRef?`.

---

### Task 1: il guscio unico dei dialoghi, la guardia e le regole scritte
**Files:** `lib/features/workspace3d/widgets/room_dialog.dart` (nuovo),
`lib/features/workspace3d/widgets/room_panels.dart` (`roomPanel` delega a
`RoomDialog`; `roomSection`/`roomRow` col rientro di 4 px; `_note` e
`_sectionNote` diventano `roomNote`; `_dot`/`_choice` di `_ColorChooser`
passano a `roomColorDot`/`roomChoiceChip`),
`lib/features/workspace3d/guide/room_guide.dart` (le parole delle
Interfaces), `docs/superpowers/specs/2026-11-11-workspace-3d-design.md`
(sezione nuova «I dialoghi della stanza (2026-11-13)»: le regole dei
pulsanti, delle parole e della tastiera, e ogni «Scelta di Claude su
delega» di questo piano), `test/features/workspace3d/room_dialog_test.dart`
(nuovo), `test/features/workspace3d/room_dialogs_guard_test.dart` (nuovo).
- [ ] `RoomDialog`, `showRoomDialog`, `roomConfirm`, `RoomAction`,
  `RoomMenuButton`, `roomName`, `roomNote`, `roomChoiceChip`,
  `roomColorDot` come nelle Interfaces.
- [ ] Guardia delle bozze: con `dirty?.value == true`, `PopScope(canPop:
  false, onPopInvokedWithResult: (didPop, _) async { if (didPop) return;
  if (await confirmDiscardEdits(context, message: discardMessage ?? …)) {
  if (context.mounted) Navigator.of(context).pop(); } })`; il `PopScope` si
  ricostruisce con un `ValueListenableBuilder` sul `dirty`. ✕ chiama
  `Navigator.maybePop`. `cancel` e `primary` chiamano `pop` dal chiamante
  (il guscio non tocca il loro `onPressed`).
- [ ] Tastiera: `CallbackShortcuts` con
  `SingleActivator(LogicalKeyboardKey.enter, control: true)` e
  `numpadEnter, control: true` → `primary.onPressed` se non null.
- [ ] Focus e annuncio, in un solo `addPostFrameCallback` di `initState`:
  `initialFocus?.requestFocus()` o il primo focusabile del gruppo del corpo
  (`FocusTraversalGroup` del corpo → `nextFocus` dal suo nodo); poi, se
  `announce`, `SemanticsService.sendAnnouncement(View.of(context),
  dialogOpenWords(title), TextDirection.ltr)`. Mai due volte per lo stesso
  dialogo (un flag, anche se il guscio si ricostruisce).
- [ ] `roomPanel(context, title, children, {footer, maxHeight})` resta
  firmato com'è e restituisce `RoomDialog(title:, body: children,
  maxHeight:)` col `footer` in coda alle azioni (finché i chiamanti non
  passano a `RoomAction`, task 3-5): così **ogni** pannello di oggi prende
  subito bordo, fili, barra di scorrimento, focus, ordine del Tab e
  annuncio.
- [ ] Guardia `room_dialogs_guard_test.dart`: legge ogni `.dart` sotto
  `lib/features/workspace3d/`, toglie i commenti (`//` e `///`), cerca
  `showDialog\s*[<(]`, `showModalBottomSheet`, `showMenu\s*[<(]`,
  `showGeneralDialog`, `PopupMenuButton\s*<`, `\bAlertDialog\(`,
  `\bSimpleDialog\(`, `\bDialog\(`, `showRunDetailSheet\(`,
  `FilePicker\.platform`; fuori da `widgets/room_dialog.dart` ogni
  occorrenza dev'essere in `const _allowed = <String, Map<String, String>>{
  'percorso': {'motivo': 'regex'}}`. L'elenco di partenza ha **ogni** sito
  di oggi (`agent_card.dart` ×5 dialoghi + il foglio; `body_editor.dart`;
  `room_panels.dart` ×11 + il menu di «Il mio catalogo»; `edit_bar.dart`
  menu «Altro»; `workspace3d_screen.dart` menu Qualità e Vista, tre
  `FilePicker`) col motivo «migra nel task N». Fallisce anche una voce
  dell'elenco che non trova più niente (il task che migra la toglie).
- **Test** `room_dialog_test.dart` (a 1000 × 700 e 1440 × 900):
  (a) **focus**: aperto, `FocusManager.instance.primaryFocus` è il primo
  chip del corpo (non ✕, non lo scope della rotta); con `initialFocus` è
  quello; Tab dal corpo arriva ad «Annulla», poi alla primaria, poi a ✕;
  (b) **bozze**: con `dirty` vero, Esc → compare «Scartare le modifiche?»,
  «Annulla» lì → il dialogo resta; Esc di nuovo → «Scarta» → il dialogo si
  chiude **una** volta (nessuna seconda domanda, nessun `pop` di troppo:
  la rotta sotto c'è ancora); clic fuori e ✕ → la stessa domanda; il
  pulsante `cancel` → si chiude **senza** domanda; la primaria → si chiude
  senza domanda col suo valore; con `dirty` falso Esc chiude subito;
  (c) **Ctrl+Invio** con la primaria accesa → il suo valore; spenta →
  niente, e il tooltip è `why`; Invio da solo su un chip non chiude;
  (d) **annuncio**: `tester.binding.defaultBinaryMessenger` registra un
  solo `announce` «‹titolo›. Esc chiude.» anche dopo tre `setState` del
  contenuto;
  (e) **misure**: a 1000 × 700 un corpo di 30 righe → il riquadro è alto
  ≤ 620, la riga delle azioni è dentro la finestra, `Scrollbar` presente;
  `RoomDialogSize.wide` a 480 px di finestra → largo 448; un titolo di 300
  caratteri → 2 righe; `roomName` di 60 caratteri → 40 che finiscono con
  «…»;
  (f) `roomConfirm`: focus iniziale su `keepKey`; Invio → `false`;
  `go` → `true`; Esc → `false`; il pulsante `go` con `tone: danger` ha
  sfondo `HudTheme.danger` e testo bianco; senza animazioni con
  `disableAnimations`;
  (g) `RoomMenuButton(side: above)` in fondo alla finestra: il bordo
  basso del menu è sopra il bordo alto del pulsante; la voce `checked` ha
  la spunta e la Semantics «…, scelta»; la scorciatoia non è nella
  Semantics;
  (h) `roomChoiceChip` scelto: testo bianco, `AppIcons.check` presente,
  avatar assente.
  `room_dialogs_guard_test.dart` verde con l'elenco di partenza; una
  copia del sorgente con un `showDialog(` in più in un file temporaneo
  (stringa, non un file del repo) → la funzione di controllo lo trova.
- **Gate:** i tre comandi; PNG (tutti i pannelli cambiano poco: bordo,
  fili, barra di scorrimento, rientri).
- **Commit:** `feat: give the room's dialogs one shell with focus, keys, discard guard and Orca announcement`.

### Task 2: le conferme — Svuota e la Scheda
**Files:** `lib/features/workspace3d/widgets/room_panels.dart`
(`confirmClearRoom`), `lib/features/workspace3d/widgets/agent_card.dart`
(`_cancel`, `_undo`, `_letGo`, `_editAgents`, l'apertura del foglio delle
run), `lib/features/ai_assistant/screens/agent_runs_screen.dart`
(`showRunDetailSheet`: `background`, `showClose`),
`lib/features/workspace3d/guide/room_guide.dart`,
`test/features/workspace3d/agent_card_test.dart`,
`test/features/workspace3d/room_catalog_test.dart` (o il test che oggi
copre Svuota), `test/features/workspace3d/room_dialogs_guard_test.dart`
(tolte le voci migrate).
- [ ] *Scelte di Claude su delega (2026-11-13):* **Svuota chiede ancora**
  (gli audit erano divisi: il Ctrl+Z la rimette in un colpo, ma toglie fino
  a 64 oggetti e la storia vale solo per questa sessione): titolo
  «Svuotare la stanza?», corpo «Tolgo N oggetti; le postazioni restano.
  Ctrl+Z li rimette tutti, finché non chiudi la stanza.», `Annulla` |
  `Svuota` rosso con `AppIcons.roomClear`. **«Annullare le modifiche?»
  diventa «Rimettere i file com'erano?»** col pulsante rosso «Rimetti i
  file» (`AppIcons.undo`): «Annulla» non vuol dire più due cose. **«Lascia
  stare» resta** come pulsante della Scheda e della conferma (rosso,
  `AppIcons.close`); la rinuncia è `Annulla`, così l'ambiguità «Lascia
  stare / Tienilo» sparisce.
- [ ] `confirmClearRoom` → `roomConfirm` (chiavi `workspace3d.clear` sul
  riquadro come oggi, `.cancel` su Annulla, `.confirm` su Svuota).
- [ ] `_cancel` → `roomConfirm(title: 'Fermare «${roomName(agente)}»?',
  body: …)`: il corpo cita il compito (accorciato a 120 caratteri) e la
  **conseguenza vera** sui file. Prima di scriverla si verifica nel codice
  (`BackgroundAgentQueue.cancel`, `FileCheckpoint`,
  `backgroundUndoProvider`) se dopo l'arresto «Rimetti i file» resta
  offerto: se sì, «I file già scritti restano: «Rimetti i file» li riporta
  com'erano.»; se no, «I file già scritti restano.». Il test fissa la frase
  scelta. `Annulla` (`workspace3d.card.cancel.keep`, nuova) | `Ferma` rosso
  `AppIcons.stop` (`workspace3d.card.cancel.confirm`). Esito: «Fermo
  «Revisore».».
- [ ] `_undo` → `roomConfirm` con `detail`: l'elenco dei percorsi
  (`checkpoint.paths`, relativi alla radice del progetto quando ci stanno
  dentro, altrimenti interi) in una lista che scorre, al massimo 10 righe
  poi «e altri N»; chiavi `workspace3d.card.undo.keep` /
  `.confirm`. `checkpoint.restore()` dentro `try`/`on FileSystemException`:
  un errore a metà dice «Rimessi N file su M: «‹file›» non si scrive
  (‹motivo in parole›).» con `RoomTone.problem`, e i file già rimessi
  passano comunque a `changes.wroteFile`; il successo dice «Rimessi N file
  com'erano.» (`RoomTone.done`). `restore` non cambia (se lancia a metà,
  quello che ha fatto è fatto: il messaggio lo dice).
- [ ] `_letGo` → `roomConfirm`: il compito in tre righe al massimo (60
  caratteri dentro le «»), poi «Si chiude senza la tua risposta e non
  riparte da dove si era fermato: resta solo «Riprova», da capo.» e, se
  serve, «La risposta che hai scelto va persa.»; chiavi
  `workspace3d.card.letgo.keep` (resta) / `.confirm`.
- [ ] `_editAgents` → `showRoomDialog(barrierDismissible: true)` con
  `RoomDialog(title: 'Sottoagenti di «${roomName(progetto)}»', size: wide,
  maxHeight: 620, tight: true, dirty: <il dirty di ProjectAgentsPanel>,
  discardMessage: 'Le modifiche ai sottoagenti non salvate vanno perse.')`;
  il `AlertDialog` locale «Scartare le modifiche?» sparisce (lo fa il
  guscio con `confirmDiscardEdits`). Senza modifiche un clic fuori chiude.
- [ ] Foglio della run dalla Scheda: `showRunDetailSheet(…, background:
  HudTheme.panel, showClose: true)`; nel resto dell'app niente cambia.
- **Test** `agent_card_test.dart`: (a) «Ferma» → il dialogo ha
  `workspace3d.panel`, titolo col nome dell'agente, focus su `.keep`,
  pulsante rosso; Invio → il compito non è fermato; (b) «Rimetti i file»
  con 14 file → 10 righe e «e altri 4»; con uno store finto il cui
  `restore` lancia `FileSystemException` dopo 2 file → la riga dice
  «Rimessi 2 file su 14» e `RoomTone.problem`, nessuna eccezione nel
  test; (c) «Lascia stare» con un prompt di 2000 caratteri → il dialogo
  sta nella finestra 1000 × 700; (d) «Sottoagenti» a 1000 × 600 → nessun
  overflow, alto ≤ 520; con una modifica, Esc → «Scartare le
  modifiche?»; senza, clic fuori → chiuso; (e) il foglio della run dalla
  Scheda ha ✕ (`runs.detail.close`) e sfondo `HudTheme.panel`; aperto da
  `agent_runs_screen` non ha ✕ (il test esistente di quella schermata
  resta verde). Svuota: chiavi, testo, Ctrl+Z come oggi. Guardia: tolte le
  voci di `confirmClearRoom` e delle quattro conferme della Scheda; il
  foglio resta nell'elenco con il motivo «foglio condiviso con l'app,
  vestito per la stanza con `background`/`showClose`».
- **Gate:** i tre comandi; PNG.
- **Commit:** `feat: move the room's confirmations onto one shell and say what each one loses`.

### Task 3: gli editor a scelte — Colore, Valore vivo, Corpo
**Files:** `lib/features/workspace3d/widgets/room_panels.dart`
(`_ColorChooser`, `_BindingChooser`), `lib/features/workspace3d/widgets/body_editor.dart`,
`lib/features/workspace3d/live/live_readings.dart` (parole degli effetti,
`bindingSentence`, `bindingShort`), `lib/features/workspace3d/widgets/edit_bar.dart`
(la riga «Collegato: …» → `bindingShort`),
`lib/features/workspace3d/screens/workspace3d_screen.dart` (gli esiti di
Colore, Valore vivo e Corpo), `lib/features/workspace3d/guide/room_guide.dart`,
`test/features/workspace3d/room_appearance_test.dart`,
`test/features/workspace3d/room_binding_test.dart`,
`test/features/workspace3d/office/…` (il test del corpo, se c'è; se no
`test/features/workspace3d/body_editor_test.dart` nuovo), la guardia.
- [ ] *Scelte di Claude su delega (2026-11-13):* **Valore vivo parte con
  «Si illumina» già scelto** (l'effetto che sorprende meno): un
  collegamento nuovo è valore → Collega, due clic. **Valore ed Effetto
  sono due gruppi di chip** (7 + 4) che stanno in ~300 px senza scorrere;
  sotto ognuno, la spiegazione della scelta. **Gli effetti sono verbi
  brevi** («Si abbassa», «Si illumina», «Appare e sparisce», «Mostra il
  valore»), e il riassunto è una frase («Si illumina quanto la CPU, da 0 a
  100 %.»); la barra mostra «CPU · si illumina». **Corpo: «Forma» diventa
  «Figura»** (nel Catalogo «Forme» sono cubo e sfera); **«Casuale» non
  tocca la scrivania**; dopo un «Casuale» compare **«Com'era»**, che
  riporta il corpo di quando il dialogo si è aperto. **Colore resta un
  dialogo** (l'anteprima dal vivo sull'oggetto chiede un colore di
  passaggio nel disegno: fuori da questo giro).
- [ ] Colore → `RoomDialog(title: 'Colore di «${roomName(n)}»', cancel:
  Annulla (workspace3d.color.cancel), primary: Applica con AppIcons.check,
  dirty: scelta ≠ quella di partenza, initialFocus: il chip del colore di
  oggi)`; chip con `roomChoiceChip`, bordo dei non scelti a 0,35; il
  titolo di sezione «Dicono anche uno stato dell'ufficio» diventa «Colori
  di stato» con la frase come `roomNote`; il riassunto resta solo nella
  `Semantics` del campione.
- [ ] Valore vivo → `RoomDialog(title: 'Valore vivo di «…»', leading:
  [Scollega se collegato: dangerText, AppIcons.unlink, chiave di oggi],
  cancel: Annulla (workspace3d.bind.cancel, nuova), primary: Collega con
  AppIcons.check e `why: 'Scegli prima un valore'`, dirty, initialFocus:
  il chip della fonte scelta o la prima)`; ogni scelta dice
  `chosenWords(…)` come oggi; le righe da 64 px spariscono.
- [ ] Corpo → `RoomDialog(title: 'Corpo di «${roomName(n)}»', size:
  wide, maxHeight: 720, aside: anteprima 200 × 260 (camera con `fovY` ~0,4,
  la figura riempie il riquadro), leading: [Casuale (AppIcons.shuffle),
  Com'era (AppIcons.undo, solo dopo un Casuale)], cancel: Annulla
  (workspace3d.body.cancel), primary: Applica (AppIcons.check), dirty,
  initialFocus: il chip della figura scelta)`; i gruppi con `roomSection`;
  i chip e i pallini con `roomChoiceChip`/`roomColorDot`; un accessorio
  spento perché ce ne sono già due ha `why: 'Al massimo due: togline uno'`;
  ogni scelta annuncia `chosenWords`. Le chiavi dei chip restano.
- [ ] Esiti nella stanza: Colore «Colore di «X»: viola. ‹undoHint›»;
  Valore vivo «Collegato: ‹bindingSentence›. ‹undoHint›» e «Scollegato.
  ‹undoHint›»; Corpo: se il risultato è uguale al corpo di oggi, **nessuna
  op e nessun messaggio**; altrimenti «Corpo cambiato. ‹undoHint›».
- **Test** `room_binding_test.dart`: (a) a 1000 × 700, aperto su un
  oggetto senza collegamento: i 4 chip degli effetti sono visibili senza
  scorrere, «Si illumina» scelto, «Collega» spento col tooltip; toccata
  «CPU» → «Collega» acceso; Ctrl+Invio → collegato a CPU/emissive, una op;
  (b) aperto su un oggetto collegato: «Scollega» è a sinistra col testo
  rosso, e l'ordine del Tab è corpo → Scollega → Annulla → Collega → ✕; (c) cambiata la fonte, Esc → «Scartare
  le modifiche?»; (d) la barra dice «CPU · si illumina».
  `room_appearance_test.dart`: Colore a focus iniziale sul colore di oggi;
  Ctrl+Invio applica; il chip scelto ha testo bianco; Esc dopo una scelta
  chiede. Test del Corpo: a 1440 × 900 e 1000 × 700 «Statura» e
  «Scrivania» sono nel corpo che scorre ma l'anteprima resta visibile
  dopo uno scorrimento in fondo (≥ 540 di larghezza); a 520 px di finestra
  l'anteprima è sopra; «Casuale» due volte con seme fisso non cambia la
  scrivania; «Com'era» → il corpo di partenza, e «Applica» allora non
  scrive op e la stanza non dice niente; il chip «notte» ha il bordo.
  Guardia: tolte le voci di Colore, Valore vivo e `body_editor.dart`.
- **Gate:** i tre comandi; PNG.
- **Commit:** `feat: turn Colour, Live value and Body into chip editors with one selected look and Ctrl+Enter`.

### Task 4: testi e scelte semplici — Rinomina, Scritta, Avvisi, selettori
**Files:** `lib/features/workspace3d/widgets/room_panels.dart`
(`showRenameDialog`, `showLabelEditor`, `showRoomNotices`,
`showProjectPicker`, `showStationPicker`, `StationChooser`,
`_ProjectStations`), `lib/features/workspace3d/screens/workspace3d_screen.dart`
(titoli e esiti dei chiamanti; gli errori `$e`), `lib/features/workspace3d/guide/room_guide.dart`
(le parole degli avvisi; «Il mio catalogo»), il produttore delle parole
degli avvisi (trovarlo da `showRoomNotices` all'indietro: lo store o
`data/share_file.dart`), `test/features/workspace3d/room_my_catalog_test.dart`,
`test/features/workspace3d/room_catalog_test.dart`,
`test/features/workspace3d/workspace3d_screen_test.dart`, la guardia.
- [ ] *Scelte di Claude su delega (2026-11-13):* i titoli sono «Nuova
  postazione» (via «Metti una postazione per…»), «Ricollega la postazione
  di «X»», «Disponi l'ufficio» (via «Disponi l'ufficio di…»); «Rinomina»
  quando il nome di oggi è vuoto. Il contatore dei caratteri si vede solo
  oltre 60. «Salva come arredo» propone il nome della prima forma se la
  persona l'ha chiamata, se no «Arredo di N forme».
- [ ] Rinomina e le due varianti di salvataggio → `RoomDialog` con
  `cancel` (`workspace3d.rename.cancel`, nuova), `primary` spenta con
  `why: 'È già il suo nome'` quando `cleanName(testo) == current`, `dirty`
  = testo cambiato, e un `check` facoltativo `String? Function(String)`
  che dà `errorText` **prima** di chiudere (catalogo pieno, nome già
  preso, sola lettura): così l'errore sta nel dialogo e il testo scritto
  resta. L'aiuto «Si vede nell'Elenco, nella barra e negli esiti» diventa
  «Il nome nell'Elenco e nella barra.». Rinomina in «Il mio catalogo»: se
  fallisce, il dialogo si riapre col nome rifiutato e il motivo come
  `errorText`.
- [ ] Scritta → titolo «Scritta di «X»», `leading: [Togli la scritta,
  dangerText, AppIcons.roomLabelRemove]`, `cancel`
  (`workspace3d.labeleditor.cancel`, nuova), `primary: Scrivi`, `dirty`.
  Esiti: «Scritta tolta da «X». ‹undoHint›», «Scritta su «X»: «…».
  ‹undoHint›»; Rinomina «Ora si chiama «X». ‹undoHint›»; Ricollega
  «Ricollegata a «X». Ctrl+Z la riporta a «Y».».
- [ ] Avvisi → ogni avviso in `SelectableText`; `leading: [Copia gli
  avvisi (AppIcons.copy, workspace3d.notices.copy)]` che mette tutto negli
  appunti e dice «Avvisi copiati.»; annuncio all'apertura «N avvisi: ‹il
  primo›.» al posto di quello del guscio; il vuoto col rientro di 4 px.
  Ogni tipo di avviso in parole semplici **con il rimedio**: per esempio
  «Il file del modello «Vaso» è cambiato o è rovinato: l'ho lasciato
  fuori. Reimportalo dal Catalogo.» (via «impronta… byte»).
- [ ] Selettore dei progetti: sottotitolo = la cartella madre con `~/`
  accorciato, e niente sottotitolo quando direbbe il nome; nota «Scegli il
  progetto: prima vedi le postazioni in trasparenza, poi confermi.»; focus
  sul primo progetto; un progetto che non si legge è una riga spenta col
  perché (`roomRow`) prima della scelta.
- [ ] Selettore delle postazioni (`StationChooser`): un solo progetto →
  aperto da sé; focus sul primo agente libero; via «Apri per scegliere un
  agente»; cartelle in `HudTheme.violetSoft`; nota «Un agente per
  scrivania.» (Nuova) o «Ora è di «‹agente›»: scegli chi si siede qui.»
  (Ricollega); «Rileggi i sottoagenti» esce dalle righe e diventa un
  pulsante `leading` (`AppIcons.refresh`, chiave di oggi).
- [ ] Ogni `$e` mostrato alla persona in quest'area (`room_panels.dart`
  e i chiamanti in `workspace3d_screen.dart` di import ed elenco
  progetti/sottoagenti) diventa una frase («Non riesco a leggere i
  sottoagenti di «X»: la cartella non si apre.») più una riga «Riprova»
  che invalida il provider; il testo tecnico va solo nella `Semantics`
  (`hint`) per chi lo cerca.
- **Test**: Rinomina con `current` vuoto → titolo «Rinomina»; nome
  invariato → primaria spenta col tooltip; Invio a nome invariato → niente;
  «Salva in «Il mio catalogo»» con `check` che rifiuta → `errorText` nel
  dialogo, dialogo ancora aperto, testo intatto; la variante «arredo»
  propone «Arredo di 3 forme» o il nome della prima forma. Scritta:
  l'ordine del Tab è campo → Togli la scritta → Annulla → Scrivi → ✕; Esc
  a testo cambiato chiede. Avvisi: «Copia gli avvisi»
  mette nel `Clipboard` finto tutti gli avvisi, uno per riga; nessuna
  parola «impronta» né «byte» nelle parole per la persona (guardia in
  `room_guide_test` o nel test del pannello). Selettori: un progetto →
  le sue righe visibili senza tocchi, focus sul primo agente libero; un
  progetto illeggibile → riga spenta col perché, nessun `Exception` nel
  testo visibile. Guardia: tolte le voci di questi cinque.
- **Gate:** i tre comandi; PNG.
- **Commit:** `feat: keep typed names and errors inside the room's text dialogs and pickers`.

### Task 5: Catalogo a schede ed Elenco con la scelta multipla in diretta
**Files:** `lib/features/workspace3d/widgets/room_panels.dart`
(`showCatalog`, `MyCatalogSection` e il suo menu, `showEntityList`,
`_PickToggle`, `_AgentRows`; `roomPanel` sparisce),
`lib/features/workspace3d/widgets/room_welcome.dart` (le parole dei
pulsanti), `lib/features/workspace3d/screens/workspace3d_screen.dart`
(`_catalogTab` di sessione, `PickArrange.project`, `onPicked`),
`test/features/workspace3d/room_catalog_test.dart`,
`test/features/workspace3d/room_my_catalog_test.dart`,
`test/features/workspace3d/room_first_run_test.dart`,
`test/features/workspace3d/workspace3d_screen_test.dart`, la guardia.
- [ ] *Scelte di Claude su delega (2026-11-13):* **il Catalogo è a schede**
  «Postazioni · Forme · Il mio catalogo · Modelli» (come Sims, Animal
  Crossing e il Toolbox di Roblox), nel `top` del guscio (non scorre); la
  stanza ricorda l'ultima scheda finché resta aperta (`_catalogTab`, non le
  preferenze); «Metti una forma…» del benvenuto apre su Forme. **Le forme
  sono cinque tessere** (icona sopra il nome, chiavi
  `workspace3d.catalog.<id>` di oggi): mettere una forma = Catalogo →
  tessera. **«Importa una creazione…» va in «Il mio catalogo»**, accanto
  a «Esporta…». **La riga dell'uso** si vede nella scheda Modelli, o in
  ogni scheda quando un tetto è oltre l'80 %. **«Tutta la squadra»** è la
  prima riga di ogni progetto aperto in Postazioni (niente secondo
  dialogo); il selettore dei progetti resta solo per il benvenuto. **La
  scelta multipla dell'Elenco resta aperta** e cambia in diretta.
  **«Svuota la stanza…» scende in fondo**, a sinistra fra le azioni.
- [ ] Catalogo: un `SegmentedButton`/riga di `roomChoiceChip` con chiavi
  `workspace3d.catalog.tab.<nome>`, frecce sinistra/destra fra le schede
  quando hanno il focus; ogni scheda ha la sua lista; le note diventano
  una frase breve («Una scrivania per ogni agente.», la nota delle Forme
  sparisce, i limiti di 32 MB / 48 MB / 20 000 triangoli vanno nel
  tooltip e nell'errore); «Rileggi i sottoagenti» è un'icona nella riga
  della scheda Postazioni; focus sul primo elemento della scheda; un solo
  progetto → aperto da sé; il menu «…» di una creazione passa a
  `RoomMenuButton` con «Togli da «Il mio catalogo»» rossa e un divisore
  prima. La «→» del vuoto di «Il mio catalogo» diventa «poi» («Dalla barra:
  «Altro», poi «Salva in «Il mio catalogo»…».»).
- [ ] Benvenuto: «Metti una forma…» (via «Aggiungi una forma»),
  «Importa un modello .glb…», «Metti una postazione…» (chiavi di oggi).
- [ ] Elenco: in cima (nel `top`) un campo «Filtra» (`workspace3d.list.filter`,
  focus iniziale) quando ci sono più di 8 righe, che cerca nei nomi e
  nelle scritte; ogni oggetto ha una `Checkbox` (`workspace3d.list.add.<id>`,
  chiave di oggi) con la Semantics «Scegli «X» insieme ad altri»; toccarla
  chiama `onPicked(set)` e dice «Aggiunto «X»: 3 scelti.» / «Tolto «X»: 2
  scelti.»; una riga toccata sceglie solo quell'oggetto e chiude come oggi;
  la riga di un agente seduto ha in coda «Scheda» (testo) e «Sposta»
  (icona); «Rileggi» è un'icona nella testata «Agenti»; in basso
  `leading: [Svuota la stanza… (dangerText, AppIcons.roomClear,
  workspace3d.list.clear, spento con why 'Niente da togliere: le
  postazioni restano sempre')]`, `primary: Fatto (N)` (`workspace3d.list.done`)
  quando N ≥ 1.
- [ ] `roomPanel` non ha più chiamanti: si toglie.
- **Test** `room_catalog_test.dart`: (a) a 1000 × 700, scheda Forme: le
  cinque tessere visibili senza scorrere, una tocca → la forma nella
  stanza (2 clic dall'apertura); (b) chiuso su Modelli e riaperto → apre su
  Modelli; dal benvenuto → Forme; (c) «Tutta la squadra» di un progetto →
  la barra «Disponi l'ufficio» senza il selettore dei progetti; (d) la
  riga dell'uso non c'è nella scheda Forme con la stanza vuota, c'è con
  60 oggetti su 64. `room_my_catalog_test.dart`: «Importa una creazione…»
  sta in «Il mio catalogo»; «Togli da «Il mio catalogo»» ha un divisore
  prima ed è rossa; «Rimetti» funziona come oggi. Elenco: tre `Checkbox`
  toccate → l'Elenco è ancora aperto, `onPicked` ha ricevuto 3 id, la barra
  della stanza dice «Duplica (3)» dopo «Fatto (3)»; il filtro «cubo» lascia
  le righe col nome; «Svuota la stanza…» non è la prima cosa che il Tab
  raggiunge. Guardia: tolte le voci di Catalogo, menu di «Il mio
  catalogo» ed Elenco; l'elenco delle eccezioni ha ancora solo i menu
  della stanza (task 6), i `FilePicker` e il foglio della run.
- **Gate:** i tre comandi; PNG.
- **Commit:** `feat: split the Catalogue into tabs and keep the List open while picking several objects`.

### Task 6: menu e barre — Altro, Vista, Qualità, anteprime, banner, file
**Files:** `lib/features/workspace3d/widgets/edit_bar.dart` (menu «Altro»,
`ArrangeBar`), `lib/features/workspace3d/widgets/room_panels.dart`
(`ShareBar`), `lib/features/workspace3d/widgets/room_dialog.dart` (una
`RoomDecisionBar` condivisa dalle due barre), `lib/features/workspace3d/widgets/office_overlay.dart`
(`OfficeRenameBanner`), `lib/features/workspace3d/screens/workspace3d_screen.dart`
(`_QualityMenu`, `_ViewMenu`, «Centra», i tre `FilePicker`, il focus delle
barre, `_currentView`), `lib/features/workspace3d/guide/room_guide.dart`
(Qualità e suggerimento in fondo), `lib/features/workspace3d/data/share_file.dart`
(la domanda dell'import), `test/features/workspace3d/workspace3d_screen_test.dart`,
`test/features/workspace3d/room_catalog_test.dart` (barra «Disponi»),
`test/features/workspace3d/room_my_catalog_test.dart` (barra «Importa»),
`test/features/workspace3d/office/…` (il test del banner), la guardia.
- [ ] *Scelte di Claude su delega (2026-11-13):* **«Centra» diventa
  «Ingresso»** (stessa camera di Home e del tasto 1; chiave
  `workspace3d.home` di oggi), tooltip «Torna all'ingresso (Home)»; il
  suggerimento in fondo si accorcia a «Trascina per girare · rotella per
  avvicinarti». **«Duplica» resta in «Altro»** (portarla sulla barra
  cambia la barra di modifica: fuori da questo giro). **Le barre di
  anteprima restano barre** (l'anteprima fantasma è il modello giusto,
  come Sims e Two Point), ma con la regola dei dialoghi.
- [ ] «Altro» → `RoomMenuButton(side: above)`: le voci con icona e
  scorciatoia a destra («Rinomina…» F2, «Duplica» Ctrl+D), «Salva in «Il
  mio catalogo»…»; il menu non copre più la barra. «Corpo…» ha
  `buttonTip('Figura, colori, accessori e scrivania dell'agente')`.
- [ ] Vista → `RoomMenuButton(side: above, current: _currentView)`:
  «Ingresso», «Dall'alto», «Core» con `AppIcons.roomViews` e le cifre 1-3
  a destra, divisore, una riga per postazione (`AppIcons.officeSeat`,
  `maxLines: 1` con «…», nome intero nella Semantics), «Postazione
  successiva» con 4; la vista di adesso ha la spunta. `_currentView`
  (`RoomView` o l'id della postazione) si scrive nei salti e nei voli e si
  azzera a ogni input di camera della persona (lo stesso punto che oggi
  incrementa `_flight`). Il menu scorre oltre il 60 % dell'altezza.
- [ ] Qualità → `RoomMenuButton(side: below, current: quality.choice)`:
  spunta viola, «· scelta» solo nella Semantics, l'esito annunciato
  («Qualità: bilanciata.»); etichetta del pulsante «Qualità: Piena»;
  se a 1000 × 700 la testata va in overflow, solo «Piena» con icona e
  tooltip «Qualità del disegno: Piena» (il test lo decide). Le spiegazioni
  dicono «animazioni a 30 fotogrammi al secondo» (via «segni vivi»).
- [ ] `RoomDecisionBar({required String question, List<String> notes, required RoomAction cancel, required RoomAction primary, FocusNode? primaryFocus})`:
  largo al massimo 560, `HudTheme.panel` a 0,95, bordo violetSoft 0,6;
  domanda e note a sinistra (note in una lista che scorre fino a 120 px),
  `[Annulla] [Primaria]` a destra. `ArrangeBar`: «Mettere 4 postazioni per
  «rete7»?», `Annulla` | `Metti le postazioni` (`AppIcons.check`);
  `ShareBar`: «Mettere «Scaffale» nella stanza? (2 oggetti)», `Annulla` |
  `Metti nella stanza`; ogni oggetto lasciato fuori in **una** riga con la
  causa («Vaso» resta fuori: il suo modello è rovinato.»). Chiavi di oggi.
  Quando una barra compare, dopo il primo frame il focus va alla primaria
  e l'annuncio aggiunge «Invio mette, Esc annulla.»; con `Annulla` o Esc il
  focus torna al nodo della stanza. La barra sta sopra i fantasmi: la
  camera dell'anteprima (o la posizione della barra) si sceglie perché il
  riquadro dei fantasmi proiettato non finisca sotto la barra.
- [ ] Banner del nome cambiato → testi 13/12 px (bianco ≥ 0,8), domanda a
  sinistra, `[Non spostarla] [Sposta la postazione]` a destra (primaria
  corallo con `AppIcons.officeMove`; chiavi di oggi; «Non spostarla» con
  Semantics «Lascia la postazione a «‹vecchio nome›»»); quando spostare non
  si può, il pulsante resta «Sposta la postazione» spento e il perché è
  una riga ambra sotto la domanda; «Le run di prima» → «I lavori di
  prima». Il bordo ambra resta.
- [ ] File: `pickFiles(dialogTitle: 'Importa un modello .glb')` e
  `pickFiles(dialogTitle: 'Importa una creazione (.brainiac3d.json)')`;
  `saveFile` com'è.
- **Test** `workspace3d_screen_test.dart`: (a) a 1440 × 900 e 1000 × 700
  «Altro» e «Vista» aperti → il bordo basso del menu è sopra la barra /
  il piede; (b) Vista dopo il tasto 2 → «Dall'alto» con la spunta; dopo un
  trascinamento → nessuna spunta; con 12 postazioni a 1000 × 700 il menu
  sta nella finestra e scorre; (c) Qualità: scelta «Bilanciata» → un solo
  annuncio «Qualità: bilanciata.», la spunta non è `HudTheme.ok`;
  (d) **tastiera**: col menu «Vista» aperto il tasto 2 non muove la
  camera; con il focus su «Metti le postazioni» le cifre non muovono la
  camera, Invio conferma una volta (una op), Esc annulla e il focus torna
  alla stanza; (e) nessun overflow della testata a 1000 × 700; (f) i tre
  `FilePicker` hanno `dialogTitle` (guardia di sorgente). Banner:
  «Non spostarla» ha la chiave di oggi; bloccato → pulsante spento con la
  stessa etichetta e la riga ambra visibile. Guardia: l'elenco delle
  eccezioni finale è **solo** i tre `FilePicker` («selettore GTK: non si
  veste, porta `dialogTitle`») e `showRunDetailSheet` del task 2.
- **Gate:** i tre comandi; PNG.
- **Commit:** `feat: open the room's menus above the bars and give the preview bars the dialogs' button order`.

### Task 7: la presenza dell'ufficio fuori dalla stanza
**Files:** `lib/features/workspace3d/providers/office_headline_provider.dart`
(nuovo), `lib/features/workspace3d/widgets/office_presence_chip.dart`
(nuovo), `lib/features/dashboard/widgets/hud/dashboard_top_bar.dart`,
`lib/features/workspace3d/screens/workspace3d_screen.dart` (`openAgent`),
`lib/routes/app_routes.dart`, `docs/superpowers/specs/2026-11-12-workspace-v3d-competitors.md`
(in «5. Dopo», «Presenza fuori dalla stanza» segnata fatta, con il
perché di questa scelta e di «Rivedi» rinviato),
`test/features/workspace3d/providers/office_headline_provider_test.dart`
(nuovo), `test/features/workspace3d/office_presence_chip_test.dart`
(nuovo), il test della `DashboardTopBar` se esiste.
- [ ] *Scelte di Claude su delega (2026-11-13):* il chip c'è solo quando
  qualcuno **ti aspetta**, **si è fermato** (fallito e non ancora visto,
  `officeSeenProvider`) o **lavora**; in pace non c'è niente (la testata
  non prende spazio per dire «tutto fermo»). Colore e glifo dallo stato
  dell'ufficio (`status_tint.dart`), mai solo colore: «✋ Revisore ti
  aspetta», «Revisore si è fermato», «Revisore al lavoro». Niente fase del
  modello né passi nel chip: cambierebbe a ogni token.
- [ ] `officeHeadlineProvider`: dal `officePresenceProvider`, l'agente più
  urgente per `officeUrgency`; `name` come lo mostra la striscia
  «Ufficio» (il nome dal roster, il progetto per gli omonimi); `needsYou`
  = agenti con `needsYou` o `alsoNeedsYou > 0`; `working` = 0 o 1. Il
  valore è un record: la fase del modello cambia `officePresenceProvider`
  ma non questo valore, e chi lo guarda non si ricostruisce.
- [ ] `OfficePresenceChip` (`ConsumerWidget`, `ValueKey('dashboard.office')`):
  `ref.watch(officeHeadlineProvider)`; null → `SizedBox.shrink()`; il
  tocco fa `Navigator.pushNamed(AppRoutes.workspace3d, arguments:
  h.agent)`; tooltip «Apri la sua Scheda nell'ufficio»; Semantics
  `button: true`, `label: officeHeadlineWords(h)`; un passaggio nuovo
  (non la prima lettura) si annuncia una volta («Revisore ti aspetta.»).
  Nella `DashboardTopBar` accanto a `_AgentsChip`, solo con
  `kWorkspace3dEnabled`.
- [ ] `Workspace3dScreen(openAgent:)`: dopo il primo caricamento della
  scena, se c'è una postazione di quell'agente apre la sua Scheda (la
  strada di oggi, `_openCard`); se non c'è, dice «‹nome› non ha una
  postazione: «Metti una postazione…» dal Catalogo.» e resta all'ingresso.
- **Test** `office_headline_provider_test.dart`: (a) nessun compito →
  null; uno al lavoro → `working`; uno al lavoro e uno che ti aspetta →
  `needsYou`, il nome di chi aspetta; (b) **costo**: con un ascoltatore
  sul provider, dieci cambi di `officePhaseProvider` («legge» → «pensa» →
  …) e dieci passi → **zero** notifiche; il passaggio a `needsYou` → una;
  (c) fallito e visto → null. `office_presence_chip_test.dart`: il chip
  non c'è in pace; c'è col nome giusto; un contatore di build del chip
  resta fermo durante i cambi di fase; tocco → la rotta con l'argomento;
  la schermata con `openAgent` apre la Scheda giusta, e senza postazione
  dice la frase. Il test della testata della plancia (se c'è) resta verde
  a 1000 px senza overflow.
- **Gate:** i tre comandi; PNG della plancia se c'è un test PNG della
  testata (`DASHBOARD_PNG`), aperta.
- **Commit:** `feat: show who in the office needs you in the dashboard header, changing only on transitions`.

### Task 8: le foto di questo giro
**Files:** `test/features/workspace3d/workspace3d_png_test.dart`.
- [ ] Nuovo `testWidgets('PNG dei dialoghi della stanza')`, solo con
  `WORKSPACE3D_PNG`, stesso schema di `shot`; ogni scatto a **1440 × 900 e
  1000 × 700** (suffisso `-1000`): `dlg-catalogo-forme`,
  `dlg-catalogo-postazioni` (un progetto aperto, «Tutta la squadra»),
  `dlg-elenco-scelta` (tre scelti, «Fatto (3)», «Svuota la stanza…» in
  basso), `dlg-valore-vivo` (nuovo, «Si illumina» scelto),
  `dlg-valore-vivo-collegato` («Scollega» a sinistra), `dlg-colore`,
  `dlg-corpo` (anteprima a sinistra; a 1000 × 700 anche), `dlg-rinomina-errore`
  (`errorText` nel dialogo), `dlg-scritta`, `dlg-avvisi`,
  `dlg-svuota`, `dlg-ferma`, `dlg-rimetti-file` (14 file), `dlg-lascia-stare`
  (prompt lungo), `dlg-sottoagenti`, `dlg-scartare` (la domanda sopra
  Corpo), `dlg-menu-altro`, `dlg-menu-vista` (12 postazioni),
  `dlg-menu-qualita`, `dlg-barra-disponi`, `dlg-barra-importa`,
  `dlg-banner-nome`. Più `dashboard-presenza` (la testata col chip, se il
  test della plancia non lo fa già).
- [ ] I test esistenti restano com'erano (i loro nomi di file non cambiano;
  le loro foto cambiano dove i pannelli sono cambiati).
- **Test:** senza la variabile il test passa senza fare niente; con la
  variabile ogni file esiste e pesa più di 10 KB.
- **Gate:** i tre comandi, poi
  `WORKSPACE3D_PNG=<cartella> flutter test test/features/workspace3d/workspace3d_png_test.dart`
  e aprire **ogni** PNG nuova accanto alla sua «prima» degli audit
  (`…/scratchpad/dlgaudit/mine/` e `png/`): niente testo tagliato, niente
  azione sotto la piega, il rosso solo dove toglie, il viola con testo
  bianco dove è scelto, un solo raggio e un solo bordo.
- **Commit:** `test: photograph the room's dialogs, menus and preview bars at two window sizes`.

## Fuori da questo giro
- **Colore con l'anteprima dal vivo** sull'oggetto (popover ancorato alla
  barra, colore di passaggio nel disegno, Esc che lo toglie): chiede uno
  strato di «colore temporaneo» nel disegno e le sue guardie delle
  ricostruzioni.
- **«Rinomina» e «Scritta» in un dialogo solo** («Nome e scritta…» con
  «Mostra il nome sopra l'oggetto»): tocca il significato di `Label3d`, da
  decidere con l'utente.
- **«Duplica» sulla barra di modifica**; **«Ho letto»** negli Avvisi (il
  contatore viene dallo store: serve una memoria di sessione dei visti).
- **Svuota senza domanda** con un «Annulla (Ctrl+Z)» nella riga sotto la
  stanza: rimandato finché il Ctrl+Z non sopravvive alla chiusura della
  stanza.
- Da «5. Dopo»: «Rivedi» (serve prima un registratore dei passi), «Sala
  macchine», «Pianta»/«Allinea» e il resto di «Modifica».
- **Resta all'utente:** push e merge di `feat/workspace-office`; la prova
  dal vivo con Orca (gli annunci si provano nei test col messaggero finto,
  non con la voce vera).

## Review Focus
1. **La guardia delle bozze che chiede due volte o perde in silenzio** —
   `Annulla` o la primaria che fanno comparire «Scartare le modifiche?»,
   Esc/✕/clic fuori che chiudono un editor cambiato senza chiedere, un
   «Scarta» che fa `pop` due volte (chiude anche la stanza) o un
   `PopScope` che resta bloccato dopo la domanda: test (b) del task 1, (c)
   del task 3 (Valore vivo), Esc di Scritta del task 4, (d) del task 2
   (Sottoagenti).
2. **I tasti della stanza che passano attraverso un dialogo, un menu o una
   barra** — una cifra scritta in Rinomina che muove la camera, il 2 col
   menu «Vista» aperto, Invio sulla barra «Disponi» che conferma due volte,
   Esc in un dialogo aperto sopra la barra d'anteprima che annulla anche
   l'anteprima: test (d) del task 6, Invio a nome invariato del task 4,
   (c) del task 1.
3. **Una chiave o un focus perso nella migrazione** — un test (o Orca) che
   non trova più `workspace3d.clear`/`.cancel`/`.confirm`,
   `workspace3d.card.letgo.keep`, `workspace3d.list.add.<id>`,
   `workspace3d.catalog.<id>` dentro una scheda non aperta, o il primo Tab
   che torna su ✕: test (a) del task 1, la guardia, i test esistenti
   rimasti verdi nei task 2-6 (mai cancellati), (a)-(b) del task 5.
4. **«Rimetti i file» che fallisce a metà e dice di avercela fatta** — una
   `FileSystemException` non presa, un messaggio di successo dopo un
   ripristino parziale, i file già rimessi non segnalati al grafo del
   codice, o la frase di «Fermare» che promette un ripristino che dopo
   l'arresto non c'è più: test (b) e la verifica di `_cancel` del task 2.
5. **Il chip della presenza che ricostruisce la testata della plancia al
   ritmo dei token** — `officeHeadlineProvider` che porta fase o passi nel
   valore, un record con una lista dentro (uguaglianza per identità), o
   `DashboardTopBar` che guarda `officePresenceProvider` direttamente; e
   il tocco su un agente senza postazione che apre una Scheda vuota: test
   (b) di `office_headline_provider_test.dart` e il contatore di build di
   `office_presence_chip_test.dart` (task 7).
