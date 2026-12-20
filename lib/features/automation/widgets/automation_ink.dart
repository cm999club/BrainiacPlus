import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/run_tone_style.dart';
import '../../ai_assistant/models/run_tone.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../dashboard/widgets/machine/machine_page.dart' show MachineText;
import '../models/automation_templates.dart';
import '../services/automation_run_state.dart';

// L'aspetto comune dell'area delle automazioni: i toni del testo, la
// superficie delle schede, il pulsante secondario, le ore in monospace, il
// glifo di ogni stato e di ogni modello, i chip dei tasti e le parole della
// sandbox.
//
// Sta sotto tutti gli altri widget dell'area e non ne importa nessuno. Prima
// questi pezzi vivevano nella riga, nella galleria e nell'editor, e ognuno li
// prendeva dall'altro: la galleria importava la riga per un colore e l'editor
// importava la galleria per un glifo, e gli import facevano un giro.

/// I toni del testo dell'area, sulla notte e sulle schede: bianco al 92, 75,
/// 66 e 60 %. Sotto il 55 % non si scende (`text_contrast_guard_test`), e il
/// colore di uno stato non va mai sulle parole: va sul glifo e sul bordo.
///
/// Quelli che le pagine della macchina hanno già si prendono da lì
/// ([MachineText]): due tavolozze uguali per caso prima o poi smettono di
/// esserlo. Restano qui i due toni di mezzo, il filo dei pulsanti e la
/// superficie delle schede, che là non ci sono.
abstract final class AutomationInk {
  static final title = MachineText.primary;
  static final body = Colors.white.withValues(alpha: 0.75);
  static final muted = MachineText.muted;
  static final faint = Colors.white.withValues(alpha: 0.60);
  static final hairline = MachineText.hairline;

  /// Il bordo dei pulsanti secondari, e delle schede sotto il puntatore.
  static final edge = Colors.white.withValues(alpha: 0.16);

  /// Non un testo: la superficie di ogni scheda della pagina, piatta come
  /// quella dei widget della plancia. La stessa per le righe della lista, i
  /// riquadri della lista vuota, le schede dei modelli e il banner dei
  /// blocchi: stanno sulla stessa pagina, una sotto l'altra, e due vetri
  /// diversi si leggevano come due pagine.
  static final card = HudTheme.panel.withValues(alpha: 0.62);

  static const tabular = MachineText.tabular;

  /// Quanto del tono tinge la piastrella di un glifo (lo stato di una riga,
  /// il modello di una scheda). All'8 % l'indaco della pausa resta a 3:1 sul
  /// suo fondo; al 14 % scendeva a 2,85:1.
  static const tileTint = 0.08;

  // ─── Il pulsante secondario ─────────────────────────────────────────────

  /// Il velo del pulsante secondario sotto il puntatore, premuto e col fuoco
  /// della tastiera: bianco all'8, al 14 e al 20 %, come i bersagli della
  /// plancia. Quello di Material, al 10-12 %, sulla notte quasi non si vede.
  static final _hoverVeil = Colors.white.withValues(alpha: 0.08);
  static final _pressVeil = Colors.white.withValues(alpha: 0.14);
  static final _focusVeil = Colors.white.withValues(alpha: 0.20);

  /// Il pulsante secondario dell'area, uno solo per tutte le azioni che non
  /// sono il primario della pagina: «Esegui ora» delle righe, «Usa questo
  /// modello» delle schede, «Nuova automazione» e «Riprova» della lista,
  /// «Riaccendile» del banner, «Riprova» ed «Esegui ora» dello storico, e
  /// «Rispondi» sulle sue esecuzioni.
  ///
  /// Parole bianche su un filo bianco, senza fondo. Prima erano quattro
  /// stili: corallo contornato nella lista vuota (a 100 px dal primario
  /// corallo, due pulsanti che chiedevano la stessa attenzione), un filo al
  /// 25 % nel banner, al 16 % nelle righe e nello storico, e un'etichetta
  /// disegnata a mano nelle schede, accesa di corallo.
  ///
  /// Alto 40 su ogni piattaforma: su Linux il tema è compatto e Material
  /// toglieva 8 px al minimo (40 diventava 32, sotto il bersaglio), su
  /// Android lo spazio per il dito lo faceva 48. Il fuoco della tastiera si
  /// vede: un anello di 2 px viola tenue e il velo al 20 %. Spento, le
  /// parole restano al 60 %, mai sotto il pavimento del 55 % come farebbe il
  /// grigio di Material.
  ///
  /// Il glifo cresce col testo, qui e solo qui: chi passa un glifo senza
  /// misura prende questa, già ingrandita. Prima restava a 16 px accanto a
  /// parole alte 26.
  static ButtonStyle secondary(BuildContext context) => _secondary.copyWith(
    // La famiglia del tema, con la misura dell'area: uno stile senza
    // famiglia cadeva sul carattere di ripiego.
    textStyle: WidgetStatePropertyAll(
      (Theme.of(context).textTheme.labelLarge ?? const TextStyle()).merge(
        secondaryLabel,
      ),
    ),
    iconSize: WidgetStatePropertyAll(secondaryGlyph(context)),
  );

  /// Il glifo del pulsante secondario nel testo di [context]: 16, cresciuto
  /// col testo. Chi mette altro al suo posto (lo spinner di «Esegui ora» al
  /// lavoro, [AutomationWorkingGlyph]) lo prende da qui, e il pulsante resta
  /// largo uguale.
  static double secondaryGlyph(BuildContext context) =>
      _textScaler(context).scale(16);

  /// La misura e il peso delle parole del pulsante secondario.
  static const secondaryLabel = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w500,
  );

  /// Il pulsante secondario disegnato senza essere un pulsante, negli stati
  /// [states]: per un'etichetta dentro una scheda che è lei il pulsante
  /// («Usa questo modello»). Lo stesso bordo e lo stesso velo di
  /// [secondary], letti dallo stesso stile.
  static BoxDecoration secondaryFrame(Set<WidgetState> states) => BoxDecoration(
    color: _secondary.overlayColor?.resolve(states),
    borderRadius: _secondaryRadius,
    border: Border.fromBorderSide(
      _secondary.side?.resolve(states) ?? BorderSide.none,
    ),
  );

  /// Il colore delle parole e del glifo del pulsante secondario negli stati
  /// [states].
  static Color secondaryInk(Set<WidgetState> states) =>
      _secondary.foregroundColor?.resolve(states) ?? title;

  /// Quanto spazio c'è fra le parole e il bordo del pulsante secondario.
  /// Otto sopra e sotto: alto 40 fisso, col testo al doppio le discendenti
  /// toccavano il bordo.
  static const secondaryPadding = EdgeInsets.symmetric(
    horizontal: 14,
    vertical: 8,
  );

  /// [base] con il fuoco della tastiera dell'area: un bordo violetSoft di 2
  /// px e, se [veil], il velo bianco al 20 %; negli altri stati resta
  /// com'era, il passaggio del mouse compreso. Un pulsante pieno tiene il
  /// suo velo: il bianco al 20 % sul corallo, o sul rosso, toglieva
  /// contrasto proprio alla scritta.
  ///
  /// Per i pulsanti che non sono il secondario: quelli di testo, i pieni,
  /// quelli a icona dell'editor e del dialogo «Eliminare …?». Chi lo usa
  /// dice anche `VisualDensity.standard`: su Linux Material li stringe a 32
  /// px, e un bersaglio resta almeno 40×40.
  static ButtonStyle focusRing(ButtonStyle base, {bool veil = true}) =>
      base.copyWith(
        side: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.focused)
              ? const BorderSide(color: HudTheme.violetSoft, width: 2)
              : base.side?.resolve(states),
        ),
        overlayColor: WidgetStateProperty.resolveWith(
          (states) => veil && states.contains(WidgetState.focused)
              ? _focusVeil
              : base.overlayColor?.resolve(states),
        ),
      );

  // ─── Le domande ─────────────────────────────────────────────────────────

  /// Il pulsante che rinuncia, nelle domande prima di un gesto che non si
  /// disfa: «Tienila» di «Eliminare «nome»?» e «Tieni il mio» di
  /// «Sostituire quello che hai scritto?», che dicono cosa tengono (spec
  /// §9). Parole al 75 %, come «Annulla» dell'editor; angoli 10; alto 40
  /// anche sul tema compatto di Linux; il fuoco dell'area.
  ///
  /// Prima ognuna aveva il suo: uno al 92 % con gli angoli a 10, l'altro al
  /// 75 % a pillola, e nella domanda dell'editor l'anello del fuoco era una
  /// pillola accanto al bordo squadrato di «Sostituisci».
  static ButtonStyle dismiss() => focusRing(
    TextButton.styleFrom(
      foregroundColor: body,
      minimumSize: const Size(64, 40),
      visualDensity: VisualDensity.standard,
      shape: RoundedRectangleBorder(borderRadius: _secondaryRadius),
    ),
  );

  /// Il pulsante che conferma un gesto che non si disfa: «Elimina» del
  /// dialogo della riga e «Sostituisci» dell'editor. Il rosso sul bordo, e
  /// sul glifo quando c'è; le parole bianche. Pieno di rosso, il bianco
  /// sopra stava a 3,76:1 a 14 px, sotto i 4,5:1 del testo: il tono va sul
  /// glifo e sul bordo, mai sulle parole (spec §10).
  ///
  /// Uno per tutte e due: prima ognuna aveva il suo velo rosso, all'8 e al
  /// 10 % in una, al 12 % fisso nell'altra.
  static ButtonStyle destructive() => focusRing(
    OutlinedButton.styleFrom(
      foregroundColor: title,
      side: const BorderSide(color: HudTheme.danger, width: 1.5),
      // Il velo nel rosso del bordo, come Material lo ricava da un colore:
      // all'8 % sotto il puntatore, al 10 % premuto. Col fuoco vince il
      // velo bianco dell'area ([focusRing]).
      overlayColor: HudTheme.danger,
      minimumSize: const Size(64, 40),
      visualDensity: VisualDensity.standard,
      shape: RoundedRectangleBorder(borderRadius: _secondaryRadius),
    ),
  );

  static final _secondaryRadius = BorderRadius.circular(10);

  /// L'ingrandimento del testo di [context]; nessuno senza un MediaQuery.
  static TextScaler _textScaler(BuildContext context) =>
      MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling;

  static final ButtonStyle _secondary = ButtonStyle(
    foregroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled) ? faint : title,
    ),
    iconColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled) ? faint : title,
    ),
    backgroundColor: const WidgetStatePropertyAll(Colors.transparent),
    overlayColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return null;
      if (states.contains(WidgetState.focused)) return _focusVeil;
      if (states.contains(WidgetState.pressed)) return _pressVeil;
      if (states.contains(WidgetState.hovered)) return _hoverVeil;
      return null;
    }),
    side: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) {
        return BorderSide(color: hairline);
      }
      if (states.contains(WidgetState.focused)) {
        return const BorderSide(color: HudTheme.violetSoft, width: 2);
      }
      return BorderSide(color: edge);
    }),
    minimumSize: const WidgetStatePropertyAll(Size(40, 40)),
    padding: const WidgetStatePropertyAll(secondaryPadding),
    iconSize: const WidgetStatePropertyAll(16),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: _secondaryRadius),
    ),
  );
}

// ─── Le ore ───────────────────────────────────────────────────────────────

/// [text] con le ore («08:00», «03:35») in monospace a cifre tabellari,
/// mezzo punto più piccole del resto perché la x del monospace è più alta:
/// le ore di righe diverse si leggono in colonna, e il resto della frase
/// resta nel carattere della pagina.
///
/// Una sola, per le righe della lista e per il chip dell'orario dei modelli:
/// prima ognuno aveva la sua copia, e quella delle righe stava lì «solo per
/// i test».
TextSpan timedSpan(String text, TextStyle style) {
  final mono = style.merge(
    TextStyle(
      fontFamily: 'monospace',
      fontSize: (style.fontSize ?? 13) - 0.5,
      fontFeatures: AutomationInk.tabular,
    ),
  );
  final spans = <TextSpan>[];
  var from = 0;
  for (final m in _clock.allMatches(text)) {
    if (m.start > from) {
      spans.add(TextSpan(text: text.substring(from, m.start)));
    }
    spans.add(TextSpan(text: m[0], style: mono));
    from = m.end;
  }
  if (from < text.length) spans.add(TextSpan(text: text.substring(from)));
  return TextSpan(style: style, children: spans);
}

final _clock = RegExp(r'\b\d{1,2}:\d{2}\b');

// ─── Lo stato di un'automazione ───────────────────────────────────────────

/// Come si vede uno stato: il nome (l'ultima parte della chiave della
/// piastrella), il glifo e il tono; null quando non c'è niente da segnalare.
typedef AutomationLook = ({String name, IconData icon, Color? tone});

/// «Ferma»: un blocco globale la tiene ferma. Lo stesso glifo ambra nel
/// riassunto dell'intestazione, nelle righe del banner e sulla piastrella di
/// ogni riga ferma, ed è quello di «Riaccendile» e delle pianificazioni
/// spente. Prima uno stato aveva tre segni: una pausa ambra
/// nell'intestazione, un triangolo nel banner e un cerchio-stop grigio sulle
/// righe.
const AutomationLook kStoppedLook = (
  name: 'stopped',
  icon: AppIcons.power,
  tone: HudTheme.amber,
);

/// «Pianificata»: partirà da sola, e niente la ferma. Il calendario corallo
/// della piastrella, e di «Riattiva» nel menu ⋯ di una pianificata in pausa:
/// il glifo del suo modo di partire, non quello dello stato che ritrova
/// (una senza istruzione torna da sistemare, una sotto «Solo su richiesta»
/// ferma).
const AutomationLook kScheduledLook = (
  name: 'scheduled',
  icon: AppIcons.scheduledWork,
  tone: HudTheme.accent,
);

/// «Solo a mano»: la avvii tu. Senza tono: non c'è niente da segnalare, solo
/// un modo di partire. Il ⏵ dice «Solo a mano» in tutta l'area (la
/// piastrella, il chip di «Quando», i modelli), e «Riattiva» di una a mano
/// in pausa lo porta per lo stesso motivo: è il suo modo di partire, non lo
/// stato che ritrova. Una pianificata in pausa ha il calendario
/// ([kScheduledLook]): prima anche lei aveva ⏵, proprio sotto ▷ «Esegui
/// ora».
const AutomationLook kManualLook = (
  name: 'manual',
  icon: AppIcons.circlePlay,
  tone: null,
);

/// «In pausa»: l'hai fermata tu. La pausa indaco, la stessa sulla
/// piastrella della riga e del riepilogo dell'editor, anche quando
/// «Quando» ha un difetto: prima l'editor, con un'ora che non si legge,
/// tornava al triangolo ambra accanto ad «Attiva», che diceva la pausa.
const AutomationLook kPausedLook = (
  name: 'paused',
  icon: AppIcons.circlePause,
  tone: HudTheme.indigo,
);

/// «Creata dal telefono»: l'ha creata un telefono collegato (il tag
/// `phone:<id>`, `phoneOriginOf`). Il telefono senza tono: dice da dove
/// viene, non uno stato da segnalare; quello che la ferma lo dicono la
/// piastrella e la pianificazione. Lo stesso glifo nella riga e nella
/// domanda prima della sua prima partenza.
const AutomationLook kPhoneOriginLook = (
  name: 'phone',
  icon: AppIcons.smartphone,
  tone: null,
);

/// «Ferma»: starebbe fra le attive (o fra quelle a mano) ma un blocco
/// globale la tiene ferma. Lo stesso caso in cui `stateWord` dice «Ferma».
bool automationStopped(AutomationRunState state) => switch (state.group) {
  AutomationGroup.active => state.block != null,
  AutomationGroup.manual => state.block == AutomationBlock.featureOff,
  _ => false,
};

/// Il glifo e il tono dello stato [state]: una tabella sola per la riga
/// della lista, il riepilogo dell'editor e chiunque disegni uno stato. Le
/// parole lo ripetono sempre (il titolo del gruppo, la pianificazione,
/// l'ultima esecuzione): il colore non è mai da solo.
///
/// Senza stato (null: l'automazione non c'è, o non c'è più) il triangolo
/// ambra: non si sa se partirà. [busy] — il suo compito è in coda o in
/// corso — vince su tutto il resto: anche una in pausa può essere partita a
/// mano. Al lavoro, «in corso» ([AutomationRunOutcome.running]) è la
/// piastrella che gira; tutto il resto — in coda, o appena partita, prima
/// che il suo log ci sia — è la clessidra dello storico, ferma. Prima era il
/// cronometro per tutti e due, e nello storico il cronometro vuol dire una
/// durata.
///
/// Fra le «Da sistemare» il glifo dice cosa: un difetto suo è il triangolo
/// ambra; un'ultima esecuzione andata male ha il segno che ha nello storico
/// (`RunToneStyle`): il triangolo per il rifiuto del controllo di
/// sicurezza, la spina staccata per una fallita per colpa di fuori, la
/// croce rossa per le altre fallite. Così la riga e lo storico che si apre
/// da lei non dicono due cose.
AutomationLook automationStateLook(
  AutomationRunState? state, {
  bool busy = false,
}) {
  if (state == null) return _defectLook;
  if (busy) {
    // Il glifo di «working» si vede solo dove nessuno gira né disegna
    // l'anello: la stessa clessidra, del colore di chi lavora.
    return state.lastRun?.outcome == AutomationRunOutcome.running
        ? (name: 'working', icon: AppIcons.hourglass, tone: HudTheme.violetSoft)
        : (name: 'queued', icon: AppIcons.hourglass, tone: HudTheme.violetSoft);
  }
  if (automationStopped(state)) return kStoppedLook;
  return switch (state.group) {
    AutomationGroup.needsFix => _needsFixLook(state),
    AutomationGroup.paused => kPausedLook,
    AutomationGroup.manual => kManualLook,
    AutomationGroup.active => kScheduledLook,
  };
}

const AutomationLook _defectLook = (
  name: 'defect',
  icon: AppIcons.triangleAlert,
  tone: HudTheme.amber,
);

AutomationLook _needsFixLook(AutomationRunState state) {
  if (state.defect != null) return _defectLook;
  final last = state.lastRun;
  if (last?.outcome == AutomationRunOutcome.blocked) {
    final attention = RunToneStyle.of(RunTone.attention);
    return (name: 'blocked', icon: attention.icon, tone: attention.color);
  }
  if (last?.external ?? false) {
    // Neutra, come nello storico: il difetto non è dell'automazione.
    return (
      name: 'external',
      icon: RunToneStyle.of(RunTone.external).icon,
      tone: null,
    );
  }
  // La croce dello storico, non quella cerchiata: prima la stessa
  // esecuzione fallita era ⊗ sulla piastrella e ✕ nello storico.
  final failed = RunToneStyle.of(RunTone.failed);
  return (name: 'failed', icon: failed.icon, tone: failed.color);
}

/// La piastrella di uno stato ([look], da [automationStateLook]): il glifo
/// nel suo tono, su un fondo e un bordo dello stesso tono, o neutri quando
/// il tono non c'è. Larga [size] (36 nella riga), il glifo a metà.
///
/// Cresce col testo, fino a una volta e mezza (54 per una da 36): a 2× il
/// glifo da 18 stava accanto a parole alte 26-30 px, e oltre l'1,5× la
/// piastrella ruberebbe la colonna del testo.
///
/// In corso («working») gira uno spinner viola tenue; [still] — il
/// movimento ridotto o il risparmio energia, che decide chi la disegna — lo
/// ferma sull'anello a tre quarti dello storico. In coda («queued») la
/// clessidra, che non gira mai: il compito non è ancora partito. La chiave
/// della piastrella è `<keyPrefix>.<nome dello stato>`.
class AutomationStateTile extends StatelessWidget {
  const AutomationStateTile({
    super.key,
    required this.look,
    this.still = false,
    this.size = 36,
    this.keyPrefix = 'auto.row.tile',
  });

  final AutomationLook look;
  final bool still;
  final double size;
  final String keyPrefix;

  static final _neutralFill = Colors.white.withValues(alpha: 0.06);
  static final _neutralEdge = Colors.white.withValues(alpha: 0.12);

  @override
  Widget build(BuildContext context) {
    final tone = look.tone;
    final side = automationTileSide(context, size: size);
    final glyph = side / 2;
    final Widget child;
    if (look.name == 'working') {
      child = AutomationWorkingGlyph(size: glyph, still: still);
    } else {
      child = Icon(look.icon, size: glyph, color: tone ?? AutomationInk.muted);
    }
    return ExcludeSemantics(
      child: Container(
        key: ValueKey('$keyPrefix.${look.name}'),
        width: side,
        height: side,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color:
              tone?.withValues(alpha: AutomationInk.tileTint) ?? _neutralFill,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: tone?.withValues(alpha: 0.28) ?? _neutralEdge,
          ),
        ),
        child: child,
      ),
    );
  }
}

/// Il lato di una [AutomationStateTile] larga [size] nel testo di
/// [context]: cresce col testo fino a una volta e mezza. Per chi allinea
/// qualcosa alla piastrella (i controlli sotto il testo della riga stretta).
double automationTileSide(BuildContext context, {double size = 36}) =>
    AutomationInk._textScaler(
      context,
    ).scale(size).clamp(size, size * 1.5).toDouble();

/// Al lavoro, in coda o in corso: lo spinner viola tenue (spec §4) nel posto
/// di un glifo largo [size], con 1 px d'aria per lato. Fermo ([still]: il
/// movimento ridotto o il risparmio energia, che decide chi lo disegna)
/// l'anello a tre quarti dello storico per «In corso». Prima, fermo, era il
/// cronometro, che nello storico vuol dire una durata.
///
/// Uno solo per tutta l'area: la piastrella «in corso» delle righe, «Esegui
/// ora» al lavoro nella riga e nello storico ancora vuoto. Nel pulsante
/// [size] è il glifo che sostituisce, cresciuto col testo come lui
/// ([AutomationInk.secondary]): il pulsante resta largo uguale. Prima lo
/// storico aveva una rotella sua, bianca e da 14 px anche col testo al
/// doppio. La chiave è `<keyPrefix>.spinner`, o `<keyPrefix>.still` fermo.
class AutomationWorkingGlyph extends StatelessWidget {
  const AutomationWorkingGlyph({
    super.key,
    required this.size,
    required this.still,
    this.keyPrefix = 'auto.row.working',
  });

  final double size;
  final bool still;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: Center(
      child: SizedBox.square(
        key: ValueKey('$keyPrefix.${still ? 'still' : 'spinner'}'),
        dimension: size - 2,
        child: CircularProgressIndicator(
          value: still ? 0.75 : null,
          strokeWidth: 2,
          color: HudTheme.violetSoft,
        ),
      ),
    ),
  );
}

// ─── I tasti ──────────────────────────────────────────────────────────────

/// I tasti di una scorciatoia in un chip, come nelle azioni rapide della
/// plancia: monospace 12 a cifre tabellari, su un fondo bianco al 6 %. Lo
/// usano le voci del menu ⋯ delle righe e la legenda della lista.
class AutomationKeyChip extends StatelessWidget {
  const AutomationKeyChip(this.keys, {super.key});

  /// «Ctrl+Invio», «Spazio», «↑↓».
  final String keys;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        keys,
        maxLines: 1,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 12,
          fontFeatures: AutomationInk.tabular,
          color: AutomationInk.muted,
        ),
      ),
    );
  }
}

// ─── I menu ───────────────────────────────────────────────────────────────

/// Una voce di un menu dell'area (il ⋯ delle righe, «Su quale progetto»)
/// col fuoco che si vede: l'anello di 2 px viola tenue dell'area, l'unico
/// segno del fuoco. Chi apre il menu gli toglie il velo di Material
/// (`focusColor` trasparente nel tema da cui `showMenu` lo prende,
/// [automationMenuTheme]): sul pannello del menu abbassava il cestino rosso
/// del ⋯ sotto 3:1, e da solo, al 12 %, era 1,5:1, senza un anello. La
/// scelta di adesso («Su quale progetto») tiene una fascia leggera, al
/// bianco all'8 %: è un'altra cosa, e col fuoco sopra l'anello resta sopra
/// 3:1.
///
/// Il fuoco è quello della voce (l'InkWell del PopupMenuItem, sopra di lei),
/// che il menu non dà a chi la costruisce: lo si legge da qui. La voce le
/// lascia 4 px per lato (il suo `padding`), e lei ne mette 8 dentro
/// l'anello: i 12 del margine di Material.
class AutomationMenuItemFace extends StatelessWidget {
  const AutomationMenuItemFace({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final focused = Focus.maybeOf(context)?.hasFocus ?? false;
    return Container(
      // Alta almeno 36 nella voce che la porta, 40 nel ⋯ e i 48 di Material
      // in «Su quale progetto»: l'anello non tocca quello della voce
      // accanto.
      constraints: const BoxConstraints(minHeight: 36),
      alignment: AlignmentDirectional.centerStart,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      foregroundDecoration: focused
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: HudTheme.violetSoft, width: 2),
            )
          : null,
      child: child,
    );
  }
}

/// Il tema da cui un menu dell'area prende le sue voci, intorno a [child]:
/// quello di [context], senza il velo di Material sul fuoco (l'anello resta
/// l'unico segno, [AutomationMenuItemFace]) e con la fascia della scelta di
/// adesso all'8 %. `showMenu` lo prende dal contesto che gli si passa:
/// quello di chi apre il menu deve stare qui sotto.
Widget automationMenuTheme(BuildContext context, {required Widget child}) =>
    Theme(
      data: Theme.of(
        context,
      ).copyWith(focusColor: Colors.transparent, highlightColor: _menuBand),
      child: child,
    );

/// La fascia che Material stende sotto la scelta di adesso di un menu
/// (`initialValue` di showMenu) e il lampo della pressione: bianco all'8 %,
/// il velo più leggero dell'area. Al 25 % di Material l'anello della voce
/// col fuoco, che aperta dalla tastiera è proprio lei, scendeva a 2,8:1, e
/// la cartella al 60 % a 4:1; al 12 % la cartella sotto il puntatore
/// restava a 4,3:1.
///
/// Un nome e non il colore scritto nel `copyWith` del tema: la guardia del
/// contrasto dell'app (`text_contrast_guard_test`) legge ogni bianco tenue
/// dentro un `copyWith` come il colore di un testo.
final _menuBand = Colors.white.withValues(alpha: 0.08);

// ─── I modelli ────────────────────────────────────────────────────────────

/// Il glifo di ogni modello: suo, non quello della categoria, perché due
/// modelli «Sviluppo» si distinguano a colpo d'occhio. Lo usano le schede
/// della galleria e i pulsanti «Parti da un modello» dell'editor.
IconData automationTemplateGlyph(AutomationTemplate template) =>
    _templateGlyphs[template.id] ?? AppIcons.scheduledWork;

const _templateGlyphs = <String, IconData>{
  'tmpl_projects_checkup': AppIcons.listChecks,
  'tmpl_disk_watch': AppIcons.disk,
  'tmpl_weekly_digest': AppIcons.calendarRange,
  'tmpl_dependency_check': AppIcons.packageSearch,
};

// ─── La sandbox ───────────────────────────────────────────────────────────

/// La sandbox dove lavora l'agente senza progetto, come la dice
/// l'interfaccia: è sempre questa cartella sotto la home
/// (`resolveAgentWorkspace`), quindi la si scrive e basta. La dicono il campo
/// «Su quale progetto», il riepilogo dell'editor e la nota sotto i modelli.
const kAgentSandboxPath = '~/BrainiacPlus/agent_workspace';
