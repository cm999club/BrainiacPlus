import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_icons.dart';
import '../../../core/theme/app_theme.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/widgets/settings_text.dart';
import '../controllers/automation_controller.dart';
import '../controllers/automation_view_providers.dart';
import '../services/automation_labels.dart' show DatabaseErrorExplanation;
import '../services/automation_run_state.dart';
import 'automation_editor.dart';
import 'automation_feedback.dart'
    show announceWhereUnspoken, automationLiveRegionsSpoken;
import 'automation_ink.dart';
import 'automation_row.dart';

/// I tasti della lista come li sente Orca, su Linux, la prima volta che una
/// riga prende il fuoco dalla tastiera: lì il suggerimento di ogni riga non
/// arriva (il motore passa ad ATK solo etichetta e valore), e frecce,
/// Spazio e Canc non li diceva niente. La frase del suggerimento
/// ([kRowKeys]), le parole e l'ordine della legenda ([_KeysLegend]), dopo
/// il nome della lista: una frase sola, detta allo stesso modo ovunque.
String _listKeys(AppLocalizations t) {
  final keys = t.rowKeys.withKeys;
  return t.listKeysSpoken('${keys[0].toLowerCase()}${keys.substring(1)}');
}

/// Una riga com'è disegnata: i suoi dati e il gruppo sotto il cui titolo
/// sta, che col puntatore sulla lista può non essere più il suo.
typedef _Shown = ({AutomationRowData data, AutomationGroup section});

/// Il posto di una riga nell'ordine fermato.
typedef _Place = ({String id, AutomationGroup section});

/// Le automazioni dell'utente, raggruppate per stato: «Da sistemare (n)»,
/// «Attive», «Solo a mano», «In pausa». Un gruppo vuoto non si disegna.
///
/// Prima la scheda «Active» mostrava «No active automations» anche mentre
/// leggeva il database, e anche quando non riusciva a leggerlo: ora il
/// primo caricamento, l'errore e la lista vuota dicono ognuno il suo.
///
/// Non scorre da sola: sta nella pagina, che scorre tutta. È un solo fermo
/// di Tab: dentro, le frecce spostano il fuoco fra le righe (Inizio e Fine
/// alla prima e all'ultima), e il Tab dopo esce dalla lista invece di
/// attraversarla riga per riga.
///
/// Niente si sposta sotto il puntatore: finché è sulla lista l'ordine resta
/// quello che vedi, e ogni riga cambia solo dentro di sé (glifo, parole,
/// interruttore). Prima un clic sull'interruttore mandava la riga fra
/// quelle in pausa e faceva scivolare la successiva sotto il puntatore, e
/// il secondo clic metteva in pausa un'altra automazione. La lista si
/// rimette in ordine quando il puntatore esce, come l'elenco dei processi
/// delle pagine della macchina, che si ferma mentre ci sei sopra.
class AutomationList extends ConsumerStatefulWidget {
  const AutomationList({super.key});

  @override
  ConsumerState<AutomationList> createState() => _AutomationListState();
}

class _AutomationListState extends ConsumerState<AutomationList> {
  /// Il fuoco di ogni riga, per id: una riga che cambia gruppo (messa in
  /// pausa, fallita) resta la stessa, e il fuoco con lei.
  final Map<String, FocusNode> _nodes = {};

  /// Il fuoco di «Nuova automazione» e di «Riprova»: della lista, perché
  /// quando il loro riquadro sparisce sia lei a passarlo a chi lo sostituisce.
  final _createNode = FocusNode(debugLabel: 'auto.list.create');
  final _retryNode = FocusNode(debugLabel: 'auto.list.retry');

  /// La riga dove Tab si ferma: l'ultima che ha avuto il fuoco, e il suo
  /// posto, per chi la sostituisce quando sparisce.
  String? _stop;
  int _stopIndex = 0;

  /// Le righe dell'ultimo disegno, nell'ordine in cui si vedono: è l'ordine
  /// delle frecce.
  List<_Shown> _rows = const [];

  /// Il puntatore è sulla lista, e l'ordine che si vede è [_frozen].
  bool _pointerInside = false;
  List<_Place>? _frozen;

  /// La riga col fuoco e dov'era nella lista l'ultima volta che si è
  /// guardato: se ci si ritrova altrove, si è spostata.
  String? _followedId;
  double? _followedTop;

  /// «Riprova» sta rileggendo; e se aveva il fuoco quando l'hai premuto.
  bool _retrying = false;
  bool _retryHadFocus = false;

  /// La riga di cui la legenda dei tasti parla: quella col fuoco, quando
  /// l'ultimo gesto è stato un tasto. Null: la legenda non si vede (il suo
  /// posto resta).
  String? _keysFor;

  /// I tasti della lista sono stati detti, dove il sistema non li sente da
  /// sé: una volta sola nella vita della lista.
  bool _keysAnnounced = false;

  /// Il gestore del fuoco di quando la lista è nata: quello da cui ci si
  /// stacca alla fine (i test ne fanno uno nuovo per prova).
  late final FocusManager _focusManager;

  /// Il tipo dell'ultimo gesto, preso una volta, come [_focusManager]: il
  /// dispose smette di ascoltarlo da qui. Rileggere [lastInputWasKeyboard]
  /// fa ripartire l'ascolto, che con un FocusManager nuovo azzera il valore
  /// e avvisa la lista che sta smontando.
  late final ValueListenable<bool> _inputKind;

  @override
  void initState() {
    super.initState();
    _focusManager = FocusManager.instance;
    _focusManager.addListener(_updateKeys);
    _inputKind = lastInputWasKeyboard..addListener(_updateKeys);
  }

  @override
  void dispose() {
    _focusManager.removeListener(_updateKeys);
    _inputKind.removeListener(_updateKeys);
    for (final node in _nodes.values) {
      node.dispose();
    }
    _createNode.dispose();
    _retryNode.dispose();
    super.dispose();
  }

  /// La legenda si vede solo mentre una riga ha il fuoco e l'ultimo gesto è
  /// stato un tasto, come l'anello del fuoco: per chi usa il puntatore i
  /// gesti sono i pulsanti della riga, e un clic la toglie. Segue la riga:
  /// su una in pausa Spazio la riattiva.
  void _updateKeys() {
    if (!mounted) return;
    String? at;
    if (_inputKind.value) {
      for (final MapEntry(key: id, value: node) in _nodes.entries) {
        if (node.hasPrimaryFocus) {
          at = id;
          break;
        }
      }
    }
    if (at == _keysFor) return;
    setState(() => _keysFor = at);
  }

  FocusNode _nodeFor(String id) =>
      _nodes.putIfAbsent(id, () => FocusNode(debugLabel: 'auto.row.$id'));

  // ==================== ORDINE ====================

  /// Le righe nell'ordine da mostrare: quello vero, o — col puntatore sulla
  /// lista — quello di quando è entrato, con i dati di adesso. Una riga
  /// nata o sparita nel frattempo rifà l'ordine: è un cambio che si deve
  /// vedere, e arriva quasi sempre da un dialogo, che il puntatore l'ha già
  /// tolto dalla lista.
  List<_Shown> _arrange(List<AutomationRowData> live) {
    final frozen = _frozen;
    if (_pointerInside && frozen != null && _sameRows(frozen, live)) {
      final byId = {for (final r in live) r.automation.id: r};
      return [
        for (final place in frozen)
          (data: byId[place.id]!, section: place.section),
      ];
    }
    final shown = [for (final r in live) (data: r, section: r.state.group)];
    _frozen = _pointerInside
        ? [
            for (final s in shown)
              (id: s.data.automation.id, section: s.section),
          ]
        : null;
    return shown;
  }

  static bool _sameRows(List<_Place> frozen, List<AutomationRowData> live) {
    if (frozen.length != live.length) return false;
    final ids = {for (final place in frozen) place.id};
    return live.every((r) => ids.contains(r.automation.id));
  }

  void _pointerAt({required bool inside}) {
    if (_pointerInside == inside) return;
    setState(() {
      _pointerInside = inside;
      // L'ordine che il puntatore trova entrando, preso adesso e non al
      // prossimo disegno: un clic che arriva insieme all'entrata (lo stesso
      // fotogramma) cambierebbe già quello che si ferma.
      _frozen = inside
          ? [
              for (final r in _rows)
                (id: r.data.automation.id, section: r.section),
            ]
          : null;
    });
  }

  // ==================== FUOCO ====================

  /// Le righe che non ci sono più (eliminate): i loro fuochi si liberano
  /// dopo il disegno, quando la riga è smontata. Se il fuoco era su una di
  /// loro passa alla riga che ha preso il suo posto, o a «Nuova
  /// automazione» se era l'ultima: prima, eliminata una riga da tastiera, il
  /// fuoco cadeva fuori dalla pagina.
  void _forgetGone(List<AutomationRowData> live) {
    final ids = {for (final r in live) r.automation.id};
    final gone = [
      for (final id in _nodes.keys)
        if (!ids.contains(id)) id,
    ];
    if (gone.isEmpty) return;
    final hadFocus = gone.any((id) => _nodes[id]!.hasFocus);
    final nodes = [for (final id in gone) _nodes.remove(id)!];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final node in nodes) {
        node.dispose();
      }
      if (hadFocus && mounted) _focusContent();
    });
  }

  /// Il fuoco a quello che la lista mostra adesso: la riga del fermo di
  /// Tab, o il pulsante del riquadro che ha preso il posto delle righe.
  void _focusContent() {
    if (_rows.isNotEmpty) {
      final heir = _rows[_stopIndex.clamp(0, _rows.length - 1)];
      _nodes[heir.data.automation.id]?.requestFocus();
    } else if (_createNode.context != null) {
      _createNode.requestFocus();
    } else if (_retryNode.context != null) {
      _retryNode.requestFocus();
    }
  }

  /// La riga che fa da fermo di Tab adesso. Sparita la sua, tocca a quella
  /// che ne ha preso il posto, non alla prima: la tastiera resta dov'era.
  String _stopAmong(List<_Shown> rows) {
    final ids = [for (final r in rows) r.data.automation.id];
    final at = _stop == null ? -1 : ids.indexOf(_stop!);
    if (at >= 0) {
      _stopIndex = at;
      return _stop!;
    }
    _stopIndex = _stopIndex.clamp(0, ids.length - 1);
    return _stop = ids[_stopIndex];
  }

  void _focused(String id) {
    // Dove sta adesso: è da qui che si vede se poi si sposta.
    _followedId = id;
    _followedTop = _topInList(id);
    _speakKeysOnce();
    if (_stop == id) return;
    setState(() => _stop = id);
  }

  /// La prima volta che una riga prende il fuoco dalla tastiera, i tasti
  /// della lista, a chi legge lo schermo dove il suggerimento della riga non
  /// arriva (Linux). Mai con un clic: chi usa il puntatore ha i pulsanti.
  void _speakKeysOnce() {
    if (_keysAnnounced || !_inputKind.value) return;
    _keysAnnounced = true;
    announceWhereUnspoken(context, _listKeys(context.l10n));
  }

  void _move(String from, AutomationRowMove move) {
    final ids = [for (final r in _rows) r.data.automation.id];
    final at = ids.indexOf(from);
    if (at < 0) return;
    final to = switch (move) {
      AutomationRowMove.previous => at - 1,
      AutomationRowMove.next => at + 1,
      AutomationRowMove.first => 0,
      AutomationRowMove.last => ids.length - 1,
    };
    if (to < 0 || to >= ids.length || to == at) return;
    _nodes[ids[to]]?.requestFocus();
  }

  /// Dopo il disegno: se la riga col fuoco si è spostata nella lista — ha
  /// cambiato gruppo, o un'altra le è passata davanti — la vista la segue.
  ///
  /// Prima il fuoco restava sulla riga anche quando lei finiva fuori dalla
  /// vista: Spazio la mandava fra quelle in pausa, mille pixel più giù, e
  /// un compito fallito la portava in cima; il fuoco c'era, e non si
  /// vedeva. Solo se si è spostata, solo per chi usa la tastiera e solo se
  /// prima di spostarsi era in vista: chi ha fatto scorrere la pagina per
  /// guardare altro non se la vede riportare indietro (anche solo il minuto
  /// che riordina le attive la sposta), e un clic è già dove guardi.
  void _followFocusAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      String? id;
      for (final MapEntry(key: rowId, value: node) in _nodes.entries) {
        if (node.hasPrimaryFocus) {
          id = rowId;
          break;
        }
      }
      final top = id == null ? null : _topInList(id);
      final before = _followedTop;
      final moved =
          id != null &&
          id == _followedId &&
          top != null &&
          before != null &&
          (top - before).abs() > 0.5;
      _followedId = id;
      _followedTop = top;
      final row = id == null ? null : _nodes[id]?.context;
      if (moved &&
          row != null &&
          lastInputWasKeyboard.value &&
          _wasInView(row, before)) {
        revealAutomationRow(row);
      }
    });
  }

  /// Se la riga di [row], quando cominciava a [top] nella lista, stava
  /// almeno in parte nella vista. Lo scorrimento da allora non è cambiato:
  /// è cambiata la lista, e il posto vecchio si confronta con la vista di
  /// adesso.
  bool _wasInView(BuildContext row, double top) {
    final box = row.findRenderObject();
    final list = context.findRenderObject();
    final viewport = Scrollable.maybeOf(context)?.context.findRenderObject();
    // Senza una vista che scorre non c'è niente da inseguire, né da evitare.
    if (box is! RenderBox || list is! RenderBox || viewport is! RenderBox) {
      return true;
    }
    final seen =
        list.globalToLocal(viewport.localToGlobal(Offset.zero)) & viewport.size;
    return seen.overlaps(
      Rect.fromLTWH(0, top, list.size.width, box.size.height),
    );
  }

  /// Dove comincia la riga [id] dentro la lista: scorrere la pagina non lo
  /// cambia, spostare la riga sì.
  double? _topInList(String id) {
    final row = _nodes[id]?.context?.findRenderObject();
    final list = context.findRenderObject();
    if (row is! RenderBox || list is! RenderBox) return null;
    if (!row.attached || !row.hasSize) return null;
    return row.localToGlobal(Offset.zero, ancestor: list).dy;
  }

  // ==================== GESTI ====================

  /// La luce si è spenta: la lista la azzera, se è ancora quella di [id]
  /// (nel frattempo l'editor può averne accesa un'altra).
  void _clearHighlight(String id) {
    final highlight = ref.read(automationHighlightProvider.notifier);
    if (highlight.state == id) highlight.state = null;
  }

  /// «Nuova automazione» della lista vuota, dall'unica strada che apre
  /// l'editor. Creata da tastiera, la riga nuova prende il fuoco che il
  /// pulsante aveva: il pulsante sparisce con la lista vuota, e il fuoco
  /// cadeva nel vuoto.
  Future<void> _create() async {
    final hadFocus = _createNode.hasFocus;
    final created = await ref
        .read(automationEditorOpenerProvider)
        .open(context);
    if (!mounted || created == null || !hadFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _nodes[created.id]?.requestFocus();
    });
  }

  /// «Riprova»: rilegge, lasciando il riquadro dov'è finché non sa com'è
  /// andata. Prima lo sostituiva subito «Leggo le automazioni…», e il fuoco
  /// del pulsante premuto cadeva fuori dalla pagina.
  void _retry() {
    if (_retrying) return;
    setState(() {
      _retrying = true;
      _retryHadFocus = _retryNode.hasFocus;
    });
    unawaited(
      ref.read(automationControllerProvider.notifier).refreshAutomations(),
    );
  }

  /// Un caricamento è finito: com'è andato lo dice l'errore di lettura del
  /// controller, che solo un caricamento scrive e solo uno riuscito azzera.
  void _loaded() {
    final failed = ref.read(automationControllerProvider).loadError != null;
    final handOff = _retrying && _retryHadFocus && !failed;
    setState(() => _retrying = false);
    if (handOff) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusContent();
      });
    }
  }

  // ==================== DISEGNO ====================

  @override
  Widget build(BuildContext context) {
    ref.listen(automationControllerProvider.select((s) => s.isLoading), (
      was,
      now,
    ) {
      if (was == true && !now) _loaded();
    });
    // Il banner sopra se n'è andato col fuoco: lo prende quello che la lista
    // mostra, e la tastiera va avanti da qui.
    ref.listen(automationListFocusRequestProvider, (_, _) => _focusContent());
    final loading = ref.watch(
      automationControllerProvider.select((s) => s.isLoading),
    );
    // Solo l'errore di una lettura: una scrittura rifiutata (una creazione,
    // con la lista vuota) lo dice chi ha scritto, e qui la lista resta
    // vuota. Prima la lista leggeva l'errore che scrivono tutti, e teneva a
    // parte se l'ultimo caricamento era fallito.
    final unreadable = ref.watch(
      automationControllerProvider.select((s) => s.loadError),
    );
    final live = ref.watch(automationRowsProvider);
    final highlight = ref.watch(automationHighlightProvider);

    _forgetGone(live);
    final shown = _arrange(live);
    _rows = shown;

    final Widget body;
    if (shown.isNotEmpty) {
      body = _groups(shown, highlight);
      _followFocusAfterFrame();
    } else if (unreadable != null) {
      body = _Unreadable(
        failure: unreadable,
        busy: _retrying,
        focusNode: _retryNode,
        onRetry: _retry,
      );
    } else if (loading) {
      body = const _Loading();
    } else {
      body = _Empty(focusNode: _createNode, onCreate: _create);
    }
    // Superfici notte anche col tema chiaro del sistema: l'interruttore e i
    // menu prendono i colori scuri, come i dialoghi della plancia. I
    // tooltip no: il tema scuro non ne ha uno suo, e Material li disegna nel
    // riquadro bianco del suo inverso, con le parole scure.
    return Theme(
      data: AppTheme.darkTheme,
      child: MouseRegion(
        onEnter: (_) => _pointerAt(inside: true),
        onExit: (_) => _pointerAt(inside: false),
        child: body,
      ),
    );
  }

  Widget _groups(List<_Shown> rows, String? highlight) {
    final stop = _stopAmong(rows);
    final counts = <AutomationGroup, int>{};
    for (final row in rows) {
      counts.update(row.section, (n) => n + 1, ifAbsent: () => 1);
    }

    // Una colonna sola, titoli e righe fratelli: una riga che passa da un
    // gruppo all'altro resta lo stesso elemento (la chiave la ritrova), con
    // il suo fuoco, la sua luce e l'«Esegui ora» che sta aspettando.
    final children = <Widget>[];
    AutomationGroup? group;
    for (final row in rows) {
      final id = row.data.automation.id;
      if (row.section != group) {
        group = row.section;
        children.add(
          _GroupTitle(
            key: ValueKey('auto.list.group.${group.name}'),
            group: group,
            count: counts[group]!,
            first: children.isEmpty,
          ),
        );
      } else {
        children.add(const SizedBox(height: 8));
      }
      children.add(
        AutomationRow(
          key: ValueKey('auto.row.$id'),
          data: row.data,
          section: row.section,
          focusNode: _nodeFor(id),
          tabStop: id == stop,
          highlighted: id == highlight,
          onFocused: () => _focused(id),
          onMove: (move) => _move(id, move),
          onHighlightDone: () => _clearHighlight(id),
        ),
      );
    }
    // Il suo posto c'è sempre, anche nascosta: comparendo, sparendo o
    // cambiando parola non sposta niente sotto la lista. Prima, comparendo,
    // spingeva giù di 32 px la galleria dei modelli. Di colpo, senza
    // entrare: è un aiuto, non un evento.
    final keysOn = _keysFor == null
        ? null
        : rows.where((r) => r.data.automation.id == _keysFor).firstOrNull;
    children
      ..add(const SizedBox(height: 12))
      ..add(
        Visibility(
          visible: keysOn != null,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: _KeysLegend(
            paused: keysOn?.data.state.group == AutomationGroup.paused,
          ),
        ),
      );
    return Column(
      key: const ValueKey('auto.list'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}

/// I tasti delle righe, in un rigo sotto l'ultima: la lista è un fermo solo
/// di Tab, e quello che fanno le frecce, Invio, Ctrl+Invio, Spazio, Canc,
/// Ctrl+H e Maiusc+F10 prima non lo diceva niente sullo schermo. Tutti
/// quelli del suggerimento della riga e dei chip del menu ⋯: prima Ctrl+H
/// mancava solo qui.
///
/// Spazio dice quello che farà sulla riga col fuoco: «riattiva» su una in
/// pausa ([paused]), «pausa» sulle altre. Prima diceva «pausa» anche lì.
///
/// Fuori dalla semantica: chi legge lo schermo li sente dal suggerimento di
/// ogni riga, e su Linux dall'annuncio della lista.
class _KeysLegend extends StatelessWidget {
  const _KeysLegend({required this.paused});

  final bool paused;

  /// Le parole del menu ⋯ e dei pulsanti, dette a te come «scegli»:
  /// «esegui ora» come il pulsante e la voce del menu. Prima era «esegue»,
  /// accanto a «scegli», e lo stesso gesto aveva due nomi. «elimina…» coi
  /// puntini di «Elimina…» del menu: chiede prima. Le parole di Spazio sono
  /// a parte ([_space]): cambiano con la riga. Inizio e Fine li dice solo
  /// il suggerimento della riga ([kRowKeys]): qui, a 560 px, non ci stanno.
  static List<(String, String?)> _keysOf(AppLocalizations t) => [
    ('↑↓', t.listKeyChoose),
    (t.kbdEnter, t.listKeyEdit),
    (t.kbdCtrlEnter.withKeys, t.listKeyRunNow),
    (t.kbdSpace, null),
    (t.kbdDelete, t.listKeyDelete),
    ('Ctrl+H'.withKeys, t.listKeyHistory),
    ('${t.kbdShift}+F10', t.listKeyMore),
  ];

  /// Quello che Spazio fa: mette in pausa, o riattiva una in pausa.
  static List<String> _spaceOf(AppLocalizations t) => [
    t.listKeyPause,
    t.listKeyResume,
  ];

  @override
  Widget build(BuildContext context) {
    final words = TextStyle(
      fontSize: 12.5,
      height: 1.4,
      color: AutomationInk.faint,
    );
    final t = context.l10n;
    final shown = paused ? t.listKeyResume : t.listKeyPause;
    return ExcludeSemantics(
      child: Wrap(
        key: const ValueKey('auto.list.keys'),
        spacing: 16,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // Il tasto e la parola insieme: andando a capo non si separano.
          for (final (keys, what) in _keysOf(t))
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AutomationKeyChip(keys),
                const SizedBox(width: 6),
                if (what != null)
                  Text(what, style: words)
                else
                  // Le due parole una sopra l'altra, una sola visibile: il
                  // posto è quello della più lunga, e cambiando riga la
                  // legenda non si allarga né va a capo diversamente.
                  Stack(
                    children: [
                      for (final word in _spaceOf(t))
                        Visibility(
                          visible: word == shown,
                          maintainSize: true,
                          maintainAnimation: true,
                          maintainState: true,
                          child: Text(
                            word,
                            key: word == shown
                                ? const ValueKey('auto.list.keys.space')
                                : null,
                            style: words,
                          ),
                        ),
                    ],
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Il titolo di un gruppo: sotto il titolo della sezione, sopra le righe.
/// Un gradino sotto: niente filo, il gruppo lo fanno le righe.
class _GroupTitle extends StatelessWidget {
  const _GroupTitle({
    super.key,
    required this.group,
    required this.count,
    required this.first,
  });

  final AutomationGroup group;
  final int count;
  final bool first;

  String _titleOf(AppLocalizations t) => switch (group) {
    // Il numero solo qui: è il gruppo che chiede di fare qualcosa.
    AutomationGroup.needsFix => t.listGroupNeedsFix('$count'),
    AutomationGroup.active => t.listGroupActive,
    AutomationGroup.manual => t.arsManualOnly,
    AutomationGroup.paused => t.listGroupPaused,
  };

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : 24, bottom: 10),
      child: Semantics(
        header: true,
        child: Text(
          _titleOf(context.l10n),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AutomationInk.body,
            fontFeatures: AutomationInk.tabular,
          ),
        ),
      ),
    );
  }
}

/// Il riquadro degli stati senza righe: la stessa superficie delle righe,
/// così la sezione non sembra rotta mentre aspetta.
class _Calm extends StatelessWidget {
  const _Calm({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        color: AutomationInk.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AutomationInk.hairline),
      ),
      child: child,
    );
  }
}

final _body = TextStyle(fontSize: 13, height: 1.45, color: AutomationInk.body);

/// Il primo caricamento, quando non c'è ancora niente da mostrare.
class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) {
    return _Calm(
      child: Text(
        context.l10n.listLoading,
        key: const ValueKey('auto.list.loading'),
        style: _body,
      ),
    );
  }
}

/// Nessuna automazione: la porta è crearne una. I modelli stanno subito
/// sotto, nella loro sezione.
///
/// «Nuova automazione» qui è il secondario dell'area. Prima era corallo,
/// contornato: con la pagina vuota stava a 100-160 px dal primario corallo
/// dell'intestazione, con le stesse parole, e la pagina aveva due pulsanti
/// che chiedevano la stessa attenzione. Il corallo resta a uno solo.
class _Empty extends StatelessWidget {
  const _Empty({required this.focusNode, required this.onCreate});

  final FocusNode focusNode;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return _Calm(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            context.l10n.listEmpty,
            key: const ValueKey('auto.list.empty'),
            style: _body,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const ValueKey('auto.list.create'),
            focusNode: focusNode,
            onPressed: onCreate,
            icon: const Icon(AppIcons.add),
            label: Text(context.l10n.listNew),
            style: AutomationInk.secondary(context),
          ),
        ],
      ),
    );
  }
}

/// Il database non si legge: lo dice in parole, offre di riprovare, e il
/// testo com'è arrivato resta sotto «Dettagli tecnici».
///
/// Prima l'errore restava nel controller e la pagina diceva «nessuna
/// automazione», che era falso; poi lo diceva col testo di sqflite, scritto
/// per chi programma: «DatabaseException(error database_closed)». Le cause
/// si dicono con le stesse parole dello storico: il controller le traduce
/// una volta (`AutomationState.loadError`), e qui si leggono.
class _Unreadable extends ConsumerStatefulWidget {
  const _Unreadable({
    required this.failure,
    required this.busy,
    required this.focusNode,
    required this.onRetry,
  });

  /// Perché non si legge, in parole, e il testo com'è arrivato.
  final DatabaseErrorExplanation failure;

  /// «Riprova» sta rileggendo: il pulsante resta, con il suo fuoco.
  final bool busy;
  final FocusNode focusNode;
  final VoidCallback onRetry;

  @override
  ConsumerState<_Unreadable> createState() => _UnreadableState();
}

class _UnreadableState extends ConsumerState<_Unreadable> {
  bool _details = false;

  @override
  Widget build(BuildContext context) {
    final failure = widget.failure;
    final reduced =
        MediaQuery.disableAnimationsOf(context) ||
        ref.watch(extendedSettingsProvider.select((s) => s.powerSaveEnabled));
    final muted = AutomationInk.body;
    // I glifi crescono col testo, come le parole accanto.
    final scaler = MediaQuery.textScalerOf(context);
    final glyph = scaler.scale(16);
    // La regola di Linux dell'area ([automationLiveRegionsSpoken]): dove il
    // sistema non legge le regioni vive, a Orca arrivano solo nome e valore.
    final spoken = automationLiveRegionsSpoken;
    return _Calm(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                // A metà del primo rigo della frase (13 px, interlinea
                // 1,45), anche quando va a capo.
                padding: EdgeInsets.only(
                  top: math.max(0, (scaler.scale(13) * 1.45 - glyph) / 2),
                ),
                child: Icon(
                  AppIcons.xCircle,
                  size: glyph,
                  color: HudTheme.danger,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.l10n.listReadFailed(failure.reason),
                  key: const ValueKey('auto.list.error'),
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: SettingsText.errorColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('auto.list.retry'),
                focusNode: widget.focusNode,
                // Acceso anche mentre rilegge: spento perderebbe il fuoco.
                onPressed: widget.onRetry,
                icon: widget.busy
                    ? SizedBox.square(
                        // Il glifo del secondario, cresciuto col testo,
                        // meno il filo dell'anello.
                        dimension: glyph - 2,
                        child: CircularProgressIndicator(
                          // Fermo col movimento ridotto, come gli altri.
                          value: reduced ? 0.75 : null,
                          strokeWidth: 2,
                          color: AutomationInk.title,
                        ),
                      )
                    : const Icon(AppIcons.refresh),
                label: Text(
                  widget.busy
                      ? context.l10n.histRetrying
                      : context.l10n.commonRetry,
                ),
                // Il secondario dell'area, come «Riprova» dello storico:
                // prima era corallo contornato, a fare concorrenza al
                // primario della pagina.
                style: AutomationInk.secondary(context),
              ),
              if (failure.technical.isNotEmpty)
                MergeSemantics(
                  // Dove lo stato «espanso» non arriva al lettore (Linux:
                  // il motore passa ad ATK solo etichetta e valore) lo dice
                  // il nome; altrove lo stato, e il nome resta quello: una
                  // volta sola.
                  child: Semantics(
                    expanded: spoken ? _details : null,
                    child: TextButton.icon(
                      key: const ValueKey('auto.list.error.details'),
                      onPressed: () => setState(() => _details = !_details),
                      icon: Icon(
                        _details ? AppIcons.chevronDown : AppIcons.chevronRight,
                        size: 16,
                        applyTextScaling: true,
                      ),
                      label: Text(
                        context.l10n.histTechnical,
                        semanticsLabel: spoken
                            ? null
                            : _details
                            ? context.l10n.histTechnicalOpen
                            : context.l10n.histTechnicalClosed,
                      ),
                      // Il fuoco dell'area, con l'anello: quello di Material,
                      // un velo al 10 %, sulla notte quasi non si vede.
                      style: AutomationInk.focusRing(
                        TextButton.styleFrom(
                          foregroundColor: muted,
                          minimumSize: const Size(0, 40),
                          // Alto 40 anche dove il tema di Linux stringe i
                          // pulsanti di Material a 32.
                          visualDensity: VisualDensity.standard,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          textStyle: Theme.of(context).textTheme.labelLarge
                              ?.merge(
                                const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (_details) ...[
            const SizedBox(height: 10),
            Container(
              key: const ValueKey('auto.list.error.technical'),
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AutomationInk.hairline),
              ),
              child: SelectableText(
                failure.technical,
                style: TextStyle(
                  color: muted,
                  fontSize: 12,
                  height: 1.45,
                  fontFamily: 'monospace',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
