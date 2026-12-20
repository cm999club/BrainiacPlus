import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../controllers/automation_controller.dart';
import '../models/automation_templates.dart';
import '../services/cron_schedule.dart';
import 'automation_ink.dart';

/// I modelli da cui partire: una scheda per ogni modello eseguibile, con
/// cosa fa, quando parte e «Usa questo modello».
///
/// Prima erano una scheda a parte, con un filtro per categoria, i modelli
/// di servizi che non esistono («Connect Instagram», «LOCKED») e un foglio
/// dei dettagli in inglese che non mostrava né l'istruzione né l'orario.
/// Ora ci sono solo i modelli che partono davvero, e il dettaglio è
/// l'editor: «Usa questo modello» lo apre già compilato, mostra esattamente
/// cosa farà, e si crea da lì. Niente si arma senza essere stato visto.
///
/// Disegna le schede e, sotto, la nota su dove lavora l'agente: il titolo
/// della sezione «Parti da un modello» e la colonna di 1080 sono della
/// pagina, che la mette anche sotto la lista vuota.
///
/// Le automazioni le legge da sé, per dire quali modelli sono già fra le
/// tue («Già tra le tue»): la pagina le passa solo «Usa questo modello».
class AutomationTemplatesGallery extends ConsumerWidget {
  const AutomationTemplatesGallery({super.key, required this.onUse});

  /// Cosa fa «Usa questo modello»: la pagina apre l'editor precompilato dal
  /// modello, passando dall'unica strada che lo apre. La galleria non sa
  /// com'è fatto l'editor: prima lo apriva da sé, e i suoi import facevano
  /// un giro (galleria → editor → galleria).
  final void Function(AutomationTemplate template) onUse;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final templates = [
      for (final t in AutomationTemplates.runnable) t.localizedIn(context.l10n),
    ];
    if (templates.isEmpty) return const SizedBox.shrink();
    final inUse = templatesInUse(
      ref.watch(
        automationControllerProvider.select((s) => s.activeAutomations),
      ),
    );
    final anyInUse = templates.any((t) => inUse.contains(t.id));

    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = automationGalleryColumns(
          constraints.maxWidth,
          templates.length,
        );
        final cardWidth =
            (constraints.maxWidth - _gap * (columns - 1)) / columns;
        // Col testo ingrandito una scheda è stretta prima: al doppio, chip e
        // pulsante non stanno in una riga nemmeno a 528 px, e il pulsante
        // finiva sotto, corto e appeso a sinistra.
        //
        // «Già tra le tue» accanto all'orario chiede il suo posto: dove non
        // c'è, tutte le schede mettono il pulsante sotto, largo quanto
        // loro. Tutte e non solo quelle col chip: in una galleria dove una
        // scheda ha il pulsante nell'angolo e la vicina sotto, i pulsanti
        // uguali non stanno più in fila.
        final narrow =
            cardWidth <
            MediaQuery.textScalerOf(
              context,
            ).scale(_narrowBelow + (anyInUse ? _inUseRoom : 0));
        final rows = [
          for (var start = 0; start < templates.length; start += columns)
            templates.sublist(
              start,
              start + columns > templates.length
                  ? templates.length
                  : start + columns,
            ),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, row) in rows.indexed) ...[
              if (i > 0) const SizedBox(height: _gap),
              // Le schede di una riga sono alte uguali, così «Usa questo
              // modello» sta alla stessa altezza in tutte: una descrizione
              // più lunga allunga la riga, non la sola scheda.
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var c = 0; c < columns; c++) ...[
                      if (c > 0) const SizedBox(width: _gap),
                      Expanded(
                        child: c < row.length
                            ? _TemplateCard(
                                template: row[c],
                                narrow: narrow,
                                inUse: inUse.contains(row[c].id),
                                onUse: () => onUse(row[c]),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: _gap),
            const _WhereNote(),
          ],
        );
      },
    );
  }
}

/// Lo spazio tra due schede, in orizzontale e in verticale, e sopra la
/// nota.
const double _gap = 16;

/// Da qui in su due colonne, e tre da [_threeColumns]: così una scheda non
/// scende mai sotto i 340 px circa, dove titolo, descrizione e pulsante
/// andrebbero a capo una parola sì e una no.
const double _twoColumns = 700;
const double _threeColumns = 1040;

/// Una scheda più stretta di così mette il pulsante sotto il chip, largo
/// quanto lei: accanto non ci stanno, e un pulsante che va a capo da solo
/// sembra caduto.
const double _narrowBelow = 400;

/// Quanto chiede in più, accanto al chip dell'orario, «Già tra le tue»: il
/// suo chip (113 px coi font dell'app) e gli 8 prima. Con lui chip e
/// pulsante stanno in una riga dai 524 px di scheda: a 1440 sì (532), a
/// 1100 no (518).
const double _inUseRoom = 124;

/// Quante colonne per [count] schede in [width] px.
///
/// Al più tre, e una sola sotto i 700 px. Poi si tengono solo le colonne
/// che servono: quattro modelli in tre colonne lasciavano in fondo una
/// scheda da sola accanto a un buco largo due, mentre due colonne fanno le
/// stesse due righe e le riempiono. Il conto è il più piccolo numero di
/// colonne che non aggiunge righe.
int automationGalleryColumns(double width, int count) {
  if (count <= 1) return 1;
  final most = width >= _threeColumns
      ? 3
      : width >= _twoColumns
      ? 2
      : 1;
  final rows = (count / most).ceil();
  return (count / rows).ceil();
}

/// Quando parte un modello, come lo dice il chip: «Ogni giorno alle 08:00»,
/// «Ogni venerdì alle 18:00», «Solo a mano». Le stesse parole dello
/// scheduler ([describeCron]), mai il cron nudo.
String automationTemplateWhen(AutomationTemplate template) {
  final words = describeCron(template.cronSchedule ?? '');
  return words.isEmpty
      ? words
      : '${words[0].toUpperCase()}${words.substring(1)}';
}

/// Il glifo del chip dell'orario: l'orologio per una pianificazione, il
/// cerchio-play (⏵) per «Solo a mano», quando le parole lo dicono.
///
/// ⏵ è «Solo a mano» in tutta l'area (spec §4): la piastrella delle righe a
/// mano, il riepilogo e il chip «Solo a mano» dell'editor. La mano è di
/// «Serve te», come nel pannello degli agenti: prima la mano diceva «Solo a
/// mano» qui e nell'editor, accanto a un ⏵ che diceva lo stesso.
IconData automationTemplateWhenGlyph(AutomationTemplate template) =>
    (template.cronSchedule ?? '').trim().isEmpty
    ? AppIcons.circlePlay
    : AppIcons.clock;

/// Le tinte che la galleria non prende dall'area ([AutomationInk]): la
/// superficie, i bordi, i toni del testo, il pulsante secondario e la
/// piastrella del glifo ([AutomationStateTile]) sono quelli delle righe,
/// perché schede e righe stanno sulla stessa pagina.
abstract final class _Look {
  /// Il fondo dei chip della scheda: un'etichetta, non un controllo.
  static final tag = Colors.white.withValues(alpha: 0.06);

  /// Le parole dei chip: il corpo dell'area a 12,5.
  static final tagWords = TextStyle(
    color: AutomationInk.body,
    fontSize: 12.5,
    height: 1.3,
  );
}

/// Una scheda: tutta la scheda è il pulsante «Usa questo modello».
///
/// Una fermata di Tab e un nodo solo per il lettore di schermo.
/// Nell'etichetta il nome del modello e cosa fa, con l'ora e quello che non
/// fa (la descrizione: il chip dell'ora non la ripete); nel suggerimento
/// solo cosa succede col tocco. Su Linux a Orca arrivano etichetta e
/// valore, e con la descrizione nel suggerimento ogni scheda era un nome
/// nudo. Prima ancora erano due fermate per la stessa cosa (la scheda e
/// «View Details»). Il pulsante dentro è la sua etichetta visibile: si
/// accende quando la scheda ha il mouse o il fuoco, perché si veda cosa fa
/// Invio.
///
/// Il fuoco è l'anello, come sulle righe della lista: niente velo. Il
/// bianco al 20 % sul vetro portava il glifo corallo a 2,3:1 sulla sua
/// piastrella e faceva della scheda una lastra grigia, proprio quando la
/// stavi guardando.
///
/// Niente si muove: passaggio, fuoco e pressione cambiano le tinte di colpo,
/// così con il movimento ridotto o il risparmio energia non c'è niente da
/// spegnere.
class _TemplateCard extends StatefulWidget {
  const _TemplateCard({
    required this.template,
    required this.narrow,
    required this.inUse,
    required this.onUse,
  });

  final AutomationTemplate template;

  /// Stretta: il pulsante sotto il chip, a tutta larghezza (vedi
  /// [_narrowBelow]).
  final bool narrow;

  /// Il modello è già fra le tue automazioni ([templatesInUse]): «Già tra
  /// le tue» accanto all'orario, e nel nome che sente chi legge lo schermo.
  final bool inUse;
  final VoidCallback onUse;

  @override
  State<_TemplateCard> createState() => _TemplateCardState();
}

class _TemplateCardState extends State<_TemplateCard> {
  bool _hovered = false;
  bool _focused = false;
  bool _highlight = false;
  bool _pressed = false;

  late final _actions = <Type, Action<Intent>>{
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) {
        widget.onUse();
        return null;
      },
    ),
  };

  void _press(bool down) {
    if (_pressed != down) setState(() => _pressed = down);
  }

  @override
  Widget build(BuildContext context) {
    final template = widget.template;
    // Il fuoco si mostra solo quando arriva dalla tastiera: un clic non
    // accende l'anello.
    final ring = _focused && _highlight;
    final radius = BorderRadius.circular(12);

    return Semantics(
      key: ValueKey('auto.template.${template.id}'),
      container: true,
      button: true,
      focusable: true,
      focused: _focused,
      // Nell'etichetta, non nel suggerimento: su Linux a Orca arrivano solo
      // etichetta e valore.
      label: widget.inUse
          ? context.l10n.galInUseSpoken(template.name, template.description)
          : context.l10n.galSpoken(template.name, template.description),
      hint: context.l10n.galUseHint,
      onTap: widget.onUse,
      excludeSemantics: true,
      child: FocusableActionDetector(
        actions: _actions,
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onFocusChange: (v) => setState(() => _focused = v),
        onShowFocusHighlight: (v) => setState(() => _highlight = v),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onUse,
          onTapDown: (_) => _press(true),
          onTapUp: (_) => _press(false),
          onTapCancel: () => _press(false),
          child: DecoratedBox(
            // Sopra il contenuto, sempre presente e vuoto senza il fuoco:
            // un involucro che va e viene ricostruirebbe la scheda.
            position: DecorationPosition.foreground,
            decoration: ring
                ? BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(color: HudTheme.violetSoft, width: 2),
                  )
                : const BoxDecoration(),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: AutomationInk.card,
                borderRadius: radius,
                // Sotto il puntatore il bordo si schiarisce come quello
                // delle righe.
                border: Border.all(
                  color: _hovered ? AutomationInk.edge : AutomationInk.hairline,
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: _content(template, lit: _hovered || ring),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(AutomationTemplate template, {required bool lit}) {
    // Il titolo intero, anche su due o tre righe: è il nome che ritrovi
    // nell'editor e nella lista.
    final header = Row(
      children: [
        // La piastrella degli stati delle righe, con il glifo del modello
        // nel corallo: le stesse tinte, gli stessi angoli, e la stessa
        // misura col testo ingrandito.
        AutomationStateTile(
          look: (
            name: 'template',
            icon: automationTemplateGlyph(template),
            tone: HudTheme.accent,
          ),
          keyPrefix: 'auto.template.${template.id}.tile',
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            template.name,
            style: TextStyle(
              color: AutomationInk.title,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              height: 1.3,
            ),
          ),
        ),
      ],
    );
    // Intera e a tutta larghezza, senza ellissi: i limiti stanno in fondo
    // alla frase, ed è la parte che non si può tagliare.
    final description = Text(
      template.description,
      style: TextStyle(color: AutomationInk.muted, fontSize: 13, height: 1.45),
    );
    final when = _WhenTag(
      when: automationTemplateWhen(template),
      glyph: automationTemplateWhenGlyph(template),
    );
    // «Già tra le tue» dopo l'orario, sulla sua riga finché c'è posto.
    final Widget tags = widget.inUse
        ? Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              when,
              _InUseTag(key: ValueKey('auto.template.${template.id}.inUse')),
            ],
          )
        : when;
    final use = _UseLabel(
      key: ValueKey('auto.template.${template.id}.use'),
      lit: lit,
      pressed: _pressed,
      expand: widget.narrow,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        const SizedBox(height: 12),
        description,
        const Spacer(),
        const SizedBox(height: 16),
        if (widget.narrow) ...[
          Align(alignment: Alignment.centerLeft, child: tags),
          const SizedBox(height: 12),
          use,
        ] else
          // Quando a sinistra, sotto l'inizio della frase; il pulsante
          // nell'angolo, sotto la sua fine. Col testo ingrandito, se non
          // stanno in una riga, il pulsante va sotto: mai fuori dal bordo.
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: [tags, use],
          ),
      ],
    );
  }
}

/// Un chip della scheda: un glifo che cresce con le parole, e le parole,
/// sul fondo bianco al 6 % con gli angoli a 6. Un'etichetta, non un
/// controllo: il pulsante è tutta la scheda.
class _Tag extends StatelessWidget {
  const _Tag({required this.glyph, required this.words});

  final IconData glyph;
  final InlineSpan words;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(8, 5, 10, 5),
    decoration: BoxDecoration(
      color: _Look.tag,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          glyph,
          // Cresce con le parole accanto: fisso a 14, al doppio era un
          // puntino davanti a un orario alto 25.
          size: MediaQuery.textScalerOf(context).scale(14),
          color: AutomationInk.muted,
        ),
        const SizedBox(width: 6),
        // Va a capo invece di uscire: una pianificazione scritta a mano si
        // dice anche con una frase lunga, e col testo ingrandito la scheda
        // stretta non tiene neanche le corte.
        Flexible(child: Text.rich(words)),
      ],
    ),
  );
}

/// Quando parte, a parole, come la meta delle righe: le ore in monospace a
/// cifre tabellari, il resto nel carattere della pagina. Il glifo è
/// l'orologio, o ⏵ per «Solo a mano» ([automationTemplateWhenGlyph]), come
/// la piastrella delle righe a mano e il chip «Solo a mano» dell'editor.
class _WhenTag extends StatelessWidget {
  const _WhenTag({required this.when, required this.glyph});

  final String when;
  final IconData glyph;

  @override
  Widget build(BuildContext context) =>
      _Tag(glyph: glyph, words: timedSpan(when, _Look.tagWords));
}

/// «Già tra le tue»: un'automazione ha già il nome o l'istruzione di
/// questo modello ([templatesInUse]). Lo stesso chip dell'orario, con la
/// spunta.
class _InUseTag extends StatelessWidget {
  const _InUseTag({super.key});

  @override
  Widget build(BuildContext context) => _Tag(
    glyph: AppIcons.check,
    words: TextSpan(text: context.l10n.galInUse, style: _Look.tagWords),
  );
}

/// «Usa questo modello»: l'etichetta visibile del pulsante che è la scheda.
///
/// Il pulsante secondario dell'area ([AutomationInk.secondary]), lo stesso
/// di «Esegui ora» delle righe e di «Nuova automazione» della lista vuota,
/// disegnato dagli stessi colori negli stessi stati: parole bianche su un
/// filo bianco. La pagina ha già il suo primario, «Nuova automazione», e
/// quattro pulsanti pieni o contornati di corallo gli facevano concorrenza.
///
/// Si accende come un secondario sotto il puntatore quando la scheda ha il
/// puntatore o il fuoco: dice cosa fa Invio. Prima si accendeva di corallo,
/// un secondo stile solo per lei; col fuoco l'anello è già quello della
/// scheda, e il pulsante non ne disegna un secondo.
///
/// Alto almeno 40, con l'aria del secondario sopra e sotto le parole. Largo
/// quanto le sue parole; nella scheda stretta ([expand]), quanto la scheda.
class _UseLabel extends StatelessWidget {
  const _UseLabel({
    super.key,
    required this.lit,
    required this.pressed,
    this.expand = false,
  });

  final bool lit;
  final bool pressed;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final states = {
      if (lit) WidgetState.hovered,
      if (pressed) WidgetState.pressed,
    };
    final ink = AutomationInk.secondaryInk(states);
    return Container(
      constraints: const BoxConstraints(minHeight: 40),
      padding: AutomationInk.secondaryPadding,
      decoration: AutomationInk.secondaryFrame(states),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // La penna dell'editor: si apre lì, e da lì si crea.
          Icon(
            AppIcons.squarePen,
            size: MediaQuery.textScalerOf(context).scale(16),
            color: ink,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              context.l10n.galUse,
              style: AutomationInk.secondaryLabel.copyWith(
                color: ink,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sotto le schede, quello che le schede non possono dire in una riga:
/// dove lavora l'agente e dove arriva il risultato. Le descrizioni dicono
/// «i progetti», e senza un progetto scelto sono quelli della sandbox, non
/// ogni cartella dei tuoi; «ti dice» vuol dire nel pannello degli agenti,
/// non una notifica. Le stesse parole dell'editor.
class _WhereNote extends StatelessWidget {
  const _WhereNote();

  @override
  Widget build(BuildContext context) {
    final words = TextStyle(
      color: AutomationInk.muted,
      fontSize: 12.5,
      height: 1.45,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          // Il glifo sulla prima riga, non al centro del paragrafo.
          padding: const EdgeInsets.only(top: 2),
          child: Icon(
            AppIcons.info,
            size: MediaQuery.textScalerOf(context).scale(14),
            color: AutomationInk.muted,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            key: const ValueKey('auto.templates.note'),
            TextSpan(
              style: words,
              children: [
                TextSpan(text: context.l10n.galNoteBefore),
                TextSpan(
                  text: kAgentSandboxPath,
                  style: words.merge(
                    const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                ),
                // Spazi che non vanno a capo dentro «Il risultato» e «agenti
                // in background»: stretta, la nota andava a capo lasciando
                // «Il» o «background.» da soli.
                TextSpan(text: context.l10n.galNoteAfter),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
