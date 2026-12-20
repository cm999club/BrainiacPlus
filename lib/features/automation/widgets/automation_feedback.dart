import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ai_assistant/widgets/agents/background_agents_panel.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../controllers/automation_controller.dart';
import '../models/automation.dart';
import '../services/automation_labels.dart';
import '../services/automation_run_facts.dart';

/// Un messaggio breve dopo un'azione sulle automazioni.
///
/// Testo e sfondo si impostano insieme: il tema dell'app non ha uno stile
/// per i toast, e quello di Material sul tema chiaro di sistema dava testo
/// scuro su fondo scuro. Con un'azione resta qualche secondo in più, poi se
/// ne va da solo: Flutter lo terrebbe fermo finché non lo chiudi.
///
/// Con un lettore di schermo che naviga (TalkBack, VoiceOver:
/// `accessibleNavigation`) un toast con un'azione invece resta, finché non
/// la usi o non arriva il toast dopo: in sei secondi, un elemento alla
/// volta, a «Annulla» non ci si arriva. Flutter lo faceva da sé finché la
/// SnackBar non ha avuto `persist`; il `false` che serve a tutti gli altri
/// l'aveva spento anche per loro.
///
/// [announcement] è quello che sente chi legge lo schermo, al posto di
/// [message], e lo sente una volta sola. La SnackBar si avvolge sempre in
/// una regione viva (`Semantics(liveRegion: true)` in snack_bar.dart, senza
/// un parametro per toglierla): dove il sistema legge le regioni vive
/// (Android, iOS, macOS, Windows, il web) la legge lei quando compare, con
/// [announcement] come etichetta; su Linux il motore di Flutter non le passa
/// ad ATK (fl_accessible_node.cc non guarda il flag), e allora l'annuncia
/// il toast stesso con `SemanticsService`, due fotogrammi dopo
/// ([announceAfterFocus]): dopo il fuoco che lo stesso gesto sposta, che
/// prima lo interrompeva. Chi lo passa non annuncia per conto suo: prima la
/// riga diceva «Alfa: in pausa.» e la SnackBar, regione viva, ripeteva il
/// suo testo.
///
/// Senza [announcement] si sente il suo testo, una volta anche lui: lo
/// legge la SnackBar dove le regioni vive arrivano, e su Linux lo annuncia
/// il toast. Prima su Linux, la piattaforma vera dell'app, si sentiva solo
/// il toast di Spazio: «Esegui ora» con Ctrl+Invio, un interruttore che il
/// database rifiuta o un'eliminazione non arrivavano a Orca.
///
/// Quello che si sente ha la virgola dove si vede il «·»: «Creata · partirà
/// oggi alle 20:00.» si dice «Creata, partirà oggi alle 20:00.». A voce il
/// punto in mezzo si diceva «punto», o non si diceva e le due frasi si
/// attaccavano.
///
/// Il pulsante («Annulla», «Segui», «Storico») è quello dell'area, non la
/// SnackBarAction di Material ([_ToastAction]): resta un nodo a sé, da
/// raggiungere e premere, e su Linux l'annuncio finisce dicendo che c'è
/// («Nel messaggio c'è «Annulla».»): prima, a Orca, non lo diceva nessuno.
///
/// Col movimento ridotto o il risparmio energia compare e se ne va fermo:
/// la SnackBar flottante salta la sua entrata solo per chi naviga con un
/// lettore di schermo.
///
/// Torna il toast mostrato: chi vuole sa quando e perché si è chiuso.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showAutomationToast(
  ScaffoldMessengerState messenger,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  String? announcement,
}) {
  final host = messenger.context;
  final hasAction = actionLabel != null && onAction != null;
  final readerNavigates = MediaQuery.maybeAccessibleNavigationOf(host) ?? false;
  final screen = MediaQuery.maybeSizeOf(host)?.width ?? 600;
  final still =
      (MediaQuery.maybeDisableAnimationsOf(host) ?? false) ||
      _powerSaveOn(host);
  final label = announcement?.trim() ?? '';
  // Quello che si sente: [announcement], o il testo del toast.
  final spoken = _aloud(label.isEmpty ? message : label);
  Widget words = Text(
    message,
    style: TextStyle(color: Colors.white.withValues(alpha: 0.92), fontSize: 14),
  );
  // Dove le regioni vive arrivano le legge la SnackBar: con le stesse parole
  // dell'annuncio di Linux.
  if (spoken != message) {
    words = Semantics(label: spoken, excludeSemantics: true, child: words);
  }

  // Fermo dopo uno che si muoveva, o il contrario: l'animazione cambia, e il
  // messaggero getta via il suo controller anche a metà dell'uscita del
  // toast in vista, che non finirebbe più di uscire, col nostro in coda
  // dietro di lui. Allora quello in vista se ne va subito, senza uscita.
  // Altrimenti esce come sempre: anche un toast di altri, mostrato con
  // l'animazione di Flutter, che quando si muove è la nostra ([_moving]).
  if ((_shownStill[messenger] ?? false) != still) {
    messenger.removeCurrentSnackBar();
  } else {
    messenger.hideCurrentSnackBar();
  }
  _shownStill[messenger] = still;

  final shown = messenger.showSnackBar(
    SnackBar(
      key: const ValueKey('auto.toast'),
      behavior: SnackBarBehavior.floating,
      width: math.min(560, screen - 32),
      backgroundColor: HudTheme.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
      ),
      persist: hasAction && readerNavigates,
      duration: Duration(seconds: hasAction ? 6 : 4),
      // Col pulsante l'aria la dà il contenuto: la SnackBar ne mette 14
      // sopra e sotto a tutto quello che le si passa, e col pulsante dentro
      // il toast sarebbe stato alto 68 invece di 48.
      padding: hasAction
          ? const EdgeInsetsDirectional.only(start: 16, end: 8)
          : null,
      content: hasAction
          ? Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: words,
                  ),
                ),
                const SizedBox(width: 8),
                _ToastAction(label: actionLabel, onPressed: onAction),
              ],
            )
          : words,
    ),
    // Sempre una, mai null: il messaggero della radice tiene l'ultima per
    // ogni toast dell'app, anche per chi non ne passa nessuna, e dopo un
    // toast fermo resterebbero fermi anche i nostri. Quando si muove è
    // quella di Flutter, uguale in tutto: una che cambi anche solo la
    // durata dell'uscita fa buttare via al messaggero il controller del
    // toast in vista ([_moving]).
    snackBarAnimationStyle: still ? AnimationStyle.noAnimation : _moving,
  );
  if (spoken.isNotEmpty && !automationLiveRegionsSpoken) {
    announceAfterFocus(
      host,
      hasAction
          ? messenger.context.l10n.fbActionInMessage(
              _ended(spoken),
              actionLabel,
            )
          : spoken,
    );
  }
  return shown;
}

/// L'entrata e l'uscita dei toast quando si muovono: quelle di Flutter, tali
/// e quali. È il controller che `SnackBar.createAnimationController` fa per
/// chi non passa uno stile: 250 ms, e l'uscita senza una durata sua.
///
/// Uguale in tutto, non solo a vista. Il messaggero confronta lo stile con
/// il controller che ha, e se la durata o quella dell'uscita cambiano lo
/// butta via, anche a metà dell'uscita del toast in vista. Prima l'uscita
/// aveva i suoi 250 ms: a vista la stessa, per il messaggero un'altra. Il
/// toast di un'altra parte dell'app (gli agenti in background), mostrato
/// senza stile e mandato via dal nostro, non finiva più di uscire e restava
/// a schermo; ogni toast dopo, «Annulla» compreso, aspettava in coda dietro
/// di lui fino al riavvio.
///
/// [showAutomationToast] è l'unico in lib a passare uno stile al
/// messaggero: chiunque altro ne passi uno suo a quello della radice
/// riporta il guasto.
const _moving = AnimationStyle(duration: Duration(milliseconds: 250));

/// Se l'ultimo toast mostrato da ogni messaggero era fermo.
final _shownStill = Expando<bool>('automationToastStill');

/// [text] come si dice: senza gli spazi attorno, e con la virgola dove a
/// vista c'è il «·».
String _aloud(String text) => text.trim().replaceAll(' · ', ', ');

/// [text] col punto in fondo, se non finisce già con uno.
String _ended(String text) =>
    RegExp(r'[.!?…]$').hasMatch(text) ? text : '$text.';

/// Se il risparmio energia dell'app è acceso, chiesto al ProviderScope più
/// vicino, quando c'è: un toast si mostra anche da dove non ce n'è uno
/// (una MaterialApp nuda in un test), e lì segue solo il sistema.
///
/// Solo se le impostazioni ci sono già: leggerle da qui le farebbe nascere,
/// e caricare dal disco, per un toast. Nell'app ci sono: le legge ogni
/// widget dell'area che si muove, quando il movimento ridotto del sistema
/// è spento; quando è acceso, il toast è già fermo per lui.
bool _powerSaveOn(BuildContext context) {
  final scope = context
      .getElementForInheritedWidgetOfExactType<UncontrolledProviderScope>()
      ?.widget;
  if (scope is! UncontrolledProviderScope) return false;
  final container = scope.container;
  if (!container.exists(extendedSettingsProvider)) return false;
  return container.read(extendedSettingsProvider).powerSaveEnabled;
}

// Il velo del pulsante del toast, di notte: scurisce il pannello sotto le
// parole corallo invece di schiarirlo.
final _hoverShade = HudTheme.background.withValues(alpha: 0.10);
final _focusShade = HudTheme.background.withValues(alpha: 0.18);
final _pressShade = HudTheme.background.withValues(alpha: 0.24);

/// Il pulsante del toast («Annulla», «Segui», «Storico»), quello dell'area.
///
/// Prima era una SnackBarAction: alta 32 sul tema compatto di Linux,
/// l'unico bersaglio dell'area sotto i 40, e col fuoco il velo corallo di
/// Material portava le parole a 4,03:1 sul pannello, senza un anello. Una
/// SnackBarAction non si misura e non si cerchia; e il toast lo disegna la
/// Scaffold della radice, fuori dal tema di ogni pagina: qui lo stile si
/// scrive tutto.
///
/// Le parole corallo di prima; alto 40, angoli 10; col fuoco l'anello viola
/// tenue dell'area; sotto il puntatore, col fuoco e premuto un velo di
/// notte, che scurisce: mai un velo chiaro, che toglierebbe contrasto
/// proprio alle parole.
///
/// La prima pressione chiude il toast e fa l'azione; le altre, mentre il
/// toast se ne va, non fanno niente, come quelle di una SnackBarAction.
class _ToastAction extends StatefulWidget {
  const _ToastAction({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  State<_ToastAction> createState() => _ToastActionState();
}

class _ToastActionState extends State<_ToastAction> {
  bool _used = false;

  void _press() {
    if (_used) return;
    _used = true;
    ScaffoldMessenger.of(
      context,
    ).hideCurrentSnackBar(reason: SnackBarClosedReason.action);
    widget.onPressed();
  }

  @override
  Widget build(BuildContext context) {
    return TextButton(
      key: const ValueKey('auto.toast.action'),
      onPressed: _press,
      style: ButtonStyle(
        foregroundColor: const WidgetStatePropertyAll(HudTheme.accent),
        backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) return _pressShade;
          if (states.contains(WidgetState.focused)) return _focusShade;
          if (states.contains(WidgetState.hovered)) return _hoverShade;
          return null;
        }),
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? const BorderSide(color: HudTheme.violetSoft, width: 2)
              : BorderSide.none,
        ),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(10)),
          ),
        ),
        elevation: const WidgetStatePropertyAll(0),
        minimumSize: const WidgetStatePropertyAll(Size(64, 40)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12),
        ),
        // Alto 40 anche dove il tema di Linux stringe i pulsanti di
        // Material a 32.
        visualDensity: VisualDensity.standard,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        // Dal tema, non da zero: uno stile senza famiglia perdeva il
        // carattere dell'app.
        textStyle: WidgetStatePropertyAll(
          (Theme.of(context).textTheme.labelLarge ?? const TextStyle()).merge(
            const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
        ),
      ),
      child: Text(widget.label),
    );
  }
}

/// Se il sistema legge da sé le regioni vive, e quindi la SnackBar quando
/// compare. Su Linux no: il motore di Flutter non passa il flag ad ATK, e a
/// Orca arriva solo un annuncio esplicito.
///
/// La regola dell'area, una sola: la usano i toast, [announceWhereUnspoken]
/// e il piede dell'editor, che annuncia a modo suo (una frase che cambia a
/// ogni tasto si dice una volta, quando smette di cambiare). Prima l'editor
/// e lo storico ne avevano una copia ciascuno.
bool get automationLiveRegionsSpoken =>
    kIsWeb || defaultTargetPlatform != TargetPlatform.linux;

/// Dice [text] a chi legge lo schermo solo dove il sistema non lo sentirebbe
/// da sé: su Linux, la regola dei toast ([automationLiveRegionsSpoken]). Lì Orca non
/// riceve né le regioni vive né il nome di una finestra (ATK non ha il ruolo
/// del dialogo, e `fl_view_accessible.cc` passa solo etichetta e valore), e
/// senza un annuncio una domanda come «Eliminare «Alfa»?» arrivava muta:
/// si sentiva solo «Annulla, pulsante». Altrove tace: lo dicono già il nome
/// della finestra o il suggerimento della riga, e si sentirebbe due volte.
///
/// Due fotogrammi dopo, come ogni annuncio dell'area ([announceAfterFocus]):
/// quello di cui parla (il dialogo, la riga col fuoco) è già sullo schermo,
/// e il fuoco che lo stesso gesto sposta è già arrivato a Orca. Se nel
/// frattempo [context] non c'è più, tace.
void announceWhereUnspoken(BuildContext context, String text) {
  if (automationLiveRegionsSpoken) return;
  announceAfterFocus(context, text);
}

/// Dice [text] a chi legge lo schermo, su ogni piattaforma, due fotogrammi
/// dopo: dopo lo spostamento del fuoco che lo stesso gesto può fare.
///
/// Orca mette in fila l'annuncio e l'evento del fuoco, alla stessa
/// priorità, e un fuoco che va su un'altra cosa interrompe quello che sta
/// dicendo. Un annuncio partito subito, prima del fuoco che il gesto sposta
/// (l'eliminazione e poi la riga che resta, «Riaccendile» e poi il
/// controllo dopo), si perdeva a metà. Il fuoco chiesto nel gesto arriva con
/// la semantica del fotogramma dopo; l'annuncio parte alla fine di quello
/// dopo ancora. Se nel frattempo [context] non c'è più, o non è più in una
/// finestra, tace.
///
/// L'attesa dell'area: la usano i toast su Linux, [announceWhereUnspoken],
/// le frasi di «Esegui ora» senza toast e le novità dello storico. L'editor
/// aspetta gli stessi due fotogrammi con la sua (`_announceAfterFocus`), che
/// in più tace se nel frattempo è arrivato un annuncio più nuovo, o se il
/// fuoco si è spostato di nuovo.
void announceAfterFocus(BuildContext context, String text) {
  final spoken = text.trim();
  if (spoken.isEmpty) return;
  _afterFrames(2, () {
    if (!context.mounted) return;
    final view = View.maybeOf(context);
    if (view == null) return;
    unawaited(
      SemanticsService.sendAnnouncement(view, spoken, TextDirection.ltr),
    );
  });
}

/// [then] alla fine del fotogramma numero [frames] da adesso. Ogni attesa
/// chiede il suo fotogramma: senza, l'annuncio aspetterebbe il prossimo
/// gesto.
void _afterFrames(int frames, VoidCallback then) {
  final binding = WidgetsBinding.instance;
  binding.addPostFrameCallback(
    (_) => frames <= 1 ? then() : _afterFrames(frames - 1, then),
  );
  binding.ensureVisualUpdate();
}

/// «Esegui ora» da qualunque posto — la riga, la tastiera, il toast dopo la
/// creazione, lo storico — e com'è andata.
///
/// Il messaggero e il navigatore si prendono prima dell'attesa: la riga che
/// ha chiesto può non esserci più quando l'esecuzione risponde.
///
/// [openHistory] apre lo storico dal toast di un'esecuzione che non è
/// partita («Storico»): lo passa chi lo può aprire (la riga). Chi non lo
/// passa non offre «Storico»: lo storico stesso, dove l'esecuzione compare
/// dal vivo, e il toast dell'editor dopo la creazione. Un parametro e non
/// un import: lo storico importa questo file, e questo file non può
/// importare lo storico senza un giro (feedback → storico → editor →
/// feedback).
///
/// Senza [toast] (lo storico) com'è andata non lo dice un toast: il toast
/// finiva sotto il foglio, dietro la sua barriera, dove «Segui» non si
/// toccava e il Tab non arrivava, e su Linux un gesto si sentiva due volte.
/// Partita, o non partita con il suo log, la riga nuova compare dal vivo e
/// la dice lo storico; già al lavoro, o sparita nel frattempo, nessuna riga
/// nuova la dirà, e lo dice una frase sola, su ogni piattaforma.
Future<RunStart> runAutomationNow(
  BuildContext context,
  WidgetRef ref,
  Automation automation, {
  void Function(BuildContext context, Automation automation)? openHistory,
  bool toast = true,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final t = context.l10n;
  final root = Navigator.of(context, rootNavigator: true).context;
  final controller = ref.read(automationControllerProvider.notifier);

  final result = await controller.executeAutomation(automation.id);

  void follow() {
    if (root.mounted) showAgentsSheet(root);
  }

  // Senza toast, a voce: dopo il fuoco che lo storico sposta.
  void say(String sentence) => announceAfterFocus(messenger.context, sentence);

  // Il toast dice quale: arriva quando la riga può essere già scorsa via, o
  // dopo un «Esegui ora» dal toast di un'altra.
  final name = '«${automation.name}»';
  switch (result) {
    case RunStart.started:
      if (toast) {
        showAutomationToast(
          messenger,
          t.fbHandedOff(name),
          actionLabel: t.rowFollow,
          onAction: follow,
        );
      }
    case RunStart.alreadyRunning:
      final busy = t.fbAlreadyRunning(name);
      if (toast) {
        showAutomationToast(
          messenger,
          busy,
          actionLabel: t.rowFollow,
          onAction: follow,
        );
      } else {
        say(busy);
      }
    case RunStart.unconfirmed:
      // Chi la fa partire chiede prima; una strada che non chiede trova il
      // controller chiuso, e lo si dice. Nessuna riga nuova nello storico.
      final closed = t.fbUnconfirmed(name);
      if (toast) {
        showAutomationToast(messenger, closed);
      } else {
        say(closed);
      }
    case RunStart.failed:
      final log = latestLogOf(
        automation.id,
        ref.read(automationControllerProvider).logs,
      );
      if (log == null) {
        final gone = t.fbGone(name);
        if (toast) {
          showAutomationToast(messenger, gone);
        } else {
          say(gone);
        }
      } else if (toast) {
        showAutomationToast(
          messenger,
          _notStarted(name, log.errorMessage, t),
          actionLabel: openHistory == null ? null : t.rowHistory,
          onAction: openHistory == null
              ? null
              : () {
                  if (root.mounted) openHistory(root, automation);
                },
        );
      }
  }
  return result;
}

/// ««Rara» non è partita: il backend non risponde.»: un'esecuzione che non
/// è partita, detta con il nome ([name], già tra «») e il motivo [raw]
/// tradotto da `explainRunError`.
///
/// Un motivo qualunque continua la frase dopo i due punti; prima era «Non è
/// partita. Non è riuscita: …», la stessa cosa due volte. Uno che ha un
/// rimedio suo resta una frase a parte («… non è partita. Non aveva
/// un'istruzione: scrivi cosa deve fare.»).
String _notStarted(String name, String? raw, AppLocalizations t) {
  final reason = raw?.trim() ?? '';
  if (reason.isEmpty) return t.fbNotStarted(name);
  final sentence = explainRunError(reason, t).sentence;
  // «Non è riuscita», il principio comune delle frasi di un motivo
  // qualunque nella lingua di [t]: quello che segue continua la frase.
  final lead = _commonPrefix(
    t.autoErrFailedBecause('\u0000').split('\u0000').first,
    t.autoErrUntranslatable,
  ).trimRight();
  return lead.isNotEmpty && sentence.startsWith(lead)
      ? t.fbNotStartedRest(name, sentence.substring(lead.length))
      : t.fbNotStartedThen(name, sentence);
}

String _commonPrefix(String a, String b) {
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  return a.substring(0, i);
}
