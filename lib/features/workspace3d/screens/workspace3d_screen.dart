import 'package:brainiac_plus/core/platform/primary_shortcut.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/navigation/navigation_service.dart';
import '../../../core/theme/app_icons.dart';
import '../../../core/widgets/page_nav.dart';
import '../../../core/window/app_title_bar.dart';
import '../../../core/window/page_title.dart';
import '../../ai_assistant/controllers/agent_renames_provider.dart';
import '../../ai_assistant/controllers/ambient_listening_provider.dart';
import '../../ai_assistant/controllers/project_agents_provider.dart';
import '../../companion/core_providers.dart';
import '../../dashboard/board/tiles/core_tile.dart';
import '../../dashboard/controllers/chat_overlay_request_provider.dart';
import '../../dashboard/controllers/system_health_provider.dart';
import '../../dashboard/widgets/hud/hud_theme.dart';
import '../../dashboard/widgets/hud/jarvis_core.dart';
import '../../dashboard/widgets/hud/jarvis_presence_provider.dart';
import '../../dashboard/widgets/hud/jarvis_state.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../voice/voice_actions.dart';
import '../assets/glb_reader.dart';
import '../data/capped_read.dart';
import '../data/personal_catalog.dart' show CatalogItem;
import '../data/share_file.dart';
import '../data/workspace_store.dart' show ReadOnlyReason, kMaxBackgroundBytes;
import '../guide/room_guide.dart';
import '../live/live_readings.dart';
import '../office/body_spec.dart';
import '../office/body_words.dart';
import '../office/office_live.dart';
import '../office/office_voice.dart';
import '../office/presence.dart';
import '../office/rename_offers.dart';
import '../office/roster.dart';
import '../office/station_offers.dart';
import '../office/status_tint.dart';
import '../office/workstation_parts.dart' show kWorkstationSize;
import '../providers/office_headline_provider.dart' show officeAgentName;
import '../providers/office_presence_provider.dart';
import '../providers/live_bindings_provider.dart';
import '../providers/office_roster_provider.dart';
import '../providers/personal_catalog_provider.dart';
import '../providers/room_look_provider.dart';
import '../providers/room_quality_provider.dart';
import '../providers/rooms_provider.dart';
import '../data/rooms_index.dart';
import '../providers/workspace_scene_provider.dart';
import '../render/picking.dart';
import '../render/room_camera.dart';
import '../render/room_counters.dart';
import '../render/room_painter.dart';
import '../render/room_look.dart';
import '../render/room_quality.dart';
import '../render/room_views.dart';
import '../render/scene_painter.dart';
import '../render/selection_painter.dart';
import '../scene/components.dart';
import '../scene/editing.dart';
import '../scene/entity.dart';
import '../scene/furniture.dart';
import '../scene/scene_codec.dart' show NewerSchemaException;
import '../scene/scene_ops.dart';
import '../scene/validator.dart';
import '../providers/room_agent_provider.dart';
import '../widgets/room_proposals.dart';
import '../widgets/agent_card.dart';
import '../widgets/body_editor.dart';
import '../widgets/edit_bar.dart';
import '../widgets/office_live_layer.dart';
import '../widgets/office_overlay.dart';
import '../widgets/room_dialog.dart'
    show
        RoomDecisionBar,
        RoomMenuButton,
        RoomMenuEntry,
        RoomMenuSide,
        barCoversGhosts,
        roomName;
import '../widgets/room_panels.dart';
import '../scene/wall_panels.dart';
import '../widgets/room_welcome.dart';
import '../widgets/wall_panels_layer.dart';
import '../widgets/rooms_overview.dart';
import '../../ai_assistant/models/agent_ref.dart';
import '../../ai_assistant/models/project_agent_listing.dart';
import '../widgets/button_tip.dart';

/// Un modello scelto dalla persona: i byte e il nome del file.
typedef PickedModel = ({Uint8List bytes, String name});

/// Chiede alla persona un `.glb`. Null se ha annullato. I test lo
/// sostituiscono.
final workspaceModelPickerProvider = Provider<Future<PickedModel?> Function()>(
  (ref) => _pickGlb,
);

/// Chiede alla persona un file di condivisione (`.brainiac3d.json`). Null
/// se ha annullato; un file oltre [kShareMaxBytes] è un [FormatException]
/// con le parole per la persona, prima di leggerlo tutto. I test lo
/// sostituiscono.
final workspaceSharePickerProvider = Provider<Future<PickedModel?> Function()>(
  (ref) => _pickShare,
);

/// Chiede alla persona dove salvare un file di condivisione, proponendo
/// il nome, e ce lo scrive. Restituisce dove l'ha scritto; null se ha
/// annullato. I test lo sostituiscono.
final workspaceShareSaverProvider =
    Provider<Future<String?> Function(String fileName, Uint8List bytes)>(
      (ref) => _saveShare,
    );

Future<PickedModel?> _pickShare() async {
  final result = await FilePicker.platform.pickFiles(
    dialogTitle: 'Importa una creazione (.brainiac3d.json)',
    type: FileType.custom,
    allowedExtensions: const ['json'],
    withData: false,
  );
  final path = result?.files.singleOrNull?.path;
  if (path == null) return null;
  final file = File(path);
  final length = await file.length();
  if (length > kShareMaxBytes) {
    throw FormatException(shareTooBigWords(length));
  }
  // Al massimo un byte oltre il tetto, anche se il file cresce dopo il
  // controllo della lunghezza.
  final raf = await file.open();
  try {
    final bytes = await raf.read(kShareMaxBytes + 1);
    if (bytes.length > kShareMaxBytes) {
      throw FormatException(shareTooBigWords(bytes.length));
    }
    return (bytes: bytes, name: p.basename(path));
  } finally {
    await raf.close();
  }
}

Future<String?> _saveShare(String fileName, Uint8List bytes) async {
  final path = await FilePicker.platform.saveFile(
    dialogTitle: 'Esporta la creazione',
    fileName: fileName,
  );
  if (path == null) return null;
  final target = path.endsWith('.json') ? path : '$path$kShareExtension';
  // Scritto accanto e rinominato sopra: un'interruzione a metà non lascia
  // un file di condivisione troncato al posto di quello che c'era. Due
  // conseguenze: se [target] è un collegamento simbolico, ora è il
  // collegamento a essere sostituito da un file vero (prima si scriveva sul
  // file a cui puntava); e il file temporaneo nasce accanto a quello scelto,
  // quindi nella sandbox di macOS, dove si può scrivere solo il file scelto
  // nel pannello di salvataggio, la scrittura del temporaneo può essere
  // negata (l'errore arriva come prima, niente cambia sul disco).
  final tmp = File('$target.$pid.tmp');
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(target);
  } catch (_) {
    try {
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {
      // L'errore che conta è quello della scrittura.
    }
    rethrow;
  }
  return target;
}

/// Il caso di «Casuale» nell'editor del corpo. I test lo fissano.
final workspaceRandomProvider = Provider<math.Random>((ref) => math.Random());

/// Chiede alla persona un'immagine per lo sfondo di una stanza. Null se ha
/// annullato; un file troppo grande è un [FormatException] con le parole
/// per la persona. I test lo sostituiscono.
final workspaceImagePickerProvider = Provider<Future<PickedModel?> Function()>(
  (ref) => _pickImage,
);

Future<PickedModel?> _pickImage() async {
  final result = await FilePicker.platform.pickFiles(
    dialogTitle: 'Scegli lo sfondo della stanza',
    type: FileType.custom,
    allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp'],
    withData: false,
  );
  final path = result?.files.singleOrNull?.path;
  if (path == null) return null;
  try {
    return (
      bytes: await readCapped(File(path), kMaxBackgroundBytes),
      name: p.basename(path),
    );
  } on FileTooLargeException {
    throw FormatException(
      'L\'immagine pesa più di ${kMaxBackgroundBytes ~/ 1048576} MB, il '
      'massimo per uno sfondo.',
    );
  }
}

Future<PickedModel?> _pickGlb() async {
  final result = await FilePicker.platform.pickFiles(
    dialogTitle: 'Importa un modello .glb',
    type: FileType.custom,
    allowedExtensions: const ['glb'],
    withData: false,
  );
  final path = result?.files.singleOrNull?.path;
  if (path == null) return null;
  final file = File(path);
  final length = await file.length();
  if (length > kMaxGlbBytes) {
    throw AssetFormatException(
      'Il modello pesa ${(length / 1048576).toStringAsFixed(1)} MB: al '
      'massimo ${kMaxGlbBytes ~/ 1048576} MB.',
    );
  }
  // Al massimo un byte oltre il tetto, anche se il file cresce dopo il
  // controllo della lunghezza.
  try {
    return (
      bytes: await readCapped(file, kMaxGlbBytes),
      name: p.basename(path),
    );
  } on FileTooLargeException {
    throw AssetFormatException(
      'Il modello pesa più di ${kMaxGlbBytes ~/ 1048576} MB, il massimo '
      'che si importa.',
    );
  }
}

/// Workspace V.3D: la plancia alternativa, una stanza 3D col Core al
/// centro (spec `docs/superpowers/specs/2026-11-11-workspace-3d-design.md`).
///
/// Il guscio della stanza disegnato su Canvas in prospettiva vera, la camera
/// che gli gira intorno, il Core vivo — lo stesso `JarvisCore` della
/// plancia — e gli oggetti della persona: si scelgono col dito o
/// dall'Elenco, si spostano trascinandoli o coi tasti, si aggiungono dal
/// Catalogo (forme e modelli `.glb`). Ogni modifica passa dal controller,
/// che la controlla e la salva; qui non si scrive mai lo stato a mano.
class Workspace3dScreen extends ConsumerStatefulWidget {
  /// The agent whose Scheda opens once the room is read: the chip of the
  /// office in the dashboard's header brings the person here for it. An
  /// agent without a workstation is said, and the room stays at the
  /// entrance.
  final AgentRef? openAgent;

  const Workspace3dScreen({super.key, this.openAgent});

  @override
  ConsumerState<Workspace3dScreen> createState() => _Workspace3dScreenState();
}

class _Workspace3dScreenState extends ConsumerState<Workspace3dScreen> {
  AppLocalizations get _t => mounted ? context.l10n : italianL10n;

  /// La camera sullo schermo. Fa da `repaint` ai pittori e muove lo strato
  /// proiettato (Core, targhette, scritte): un passo di camera non
  /// ricostruisce lo schermo.
  final _view = ValueNotifier<OrbitCamera>(OrbitCamera.home);

  /// La posa chiesta e non ancora sullo schermo: più eventi nello stesso
  /// fotogramma (rotella, trascinamento, tasti) diventano un cambio solo.
  OrbitCamera? _pendingCamera;

  /// La camera con l'ultima posa chiesta: i passi si sommano a questa.
  OrbitCamera get _camera => _pendingCamera ?? _view.value;

  /// Dove sta andando l'oggetto scelto mentre lo si trascina; null fuori
  /// da un trascinamento. Cambia solo quando cambia la cella.
  final _dragTo = ValueNotifier<Placement?>(null);

  /// Quello che muove lo strato proiettato e i pittori degli oggetti.
  late final Listenable _moves = Listenable.merge([_view, _dragTo]);

  /// La camera si sta muovendo (orbita, zoom, frecce): gli oggetti si
  /// disegnano con le forme di «Essenziale», e il pieno dettaglio torna
  /// [kLightNavHold] dopo l'ultimo movimento.
  final _lightNav = ValueNotifier<bool>(false);

  /// Il solo timer della navigazione leggera, rimpiazzato a ogni movimento.
  Timer? _lightNavTimer;

  /// Quello che ridipinge gli oggetti: i movimenti e la navigazione
  /// leggera (che non sposta niente sullo schermo).
  late final Listenable _paintMoves = Listenable.merge([
    _view,
    _dragTo,
    _lightNav,
  ]);

  /// Il controllo del validatore sull'anteprima del trascinamento: rifatto
  /// in [_onPanUpdate] solo quando la cella cambia, mai in `build()`.
  bool _invalidDrag = false;

  /// L'oggetto scelto disegnato dove lo si sta trascinando, per (oggetto,
  /// posto): la stessa cella dà la stessa istanza, e la sua mesh è già in
  /// cache.
  ({SceneEntity from, Placement to, SceneEntity shown})? _dragShown;

  /// L'ultima lista degli oggetti disegnati e da cosa veniva.
  ({List<SceneEntity> drawable, SceneEntity? shown, List<SceneEntity> list})?
  _shownMemo;

  /// Il fotogramma degli oggetti, condiviso dai due pittori (lontano e
  /// vicino del Core): il primo lo costruisce, il secondo lo riusa.
  final _frames = RoomFrameCache(tokenArgb: kHudTokenArgb);

  /// Radianti per pixel trascinato.
  static const double _dragYaw = 0.006;
  static const double _dragPitch = 0.004;

  /// Radianti per pressione di freccia.
  static const double _keyStep = 0.08;

  /// L'oggetto scelto, per id.
  String? _selected;

  /// Gli oggetti scelti insieme (Maiusc+tocco), per id: con due o più la
  /// barra è quella del gruppo. Vuoto con un oggetto solo (è [_selected]).
  Set<String> _picked = const {};

  /// «Disponi l'ufficio…» in anteprima: il lotto pronto, il progetto, le
  /// postazioni in fantasma e chi resta fuori. Niente è scritto finché non
  /// si tocca «Metti le postazioni».
  ({SceneBatch batch, String project, List<SceneEntity> ghosts, String? left})?
  _arranging;

  /// «Importa una creazione…» in anteprima: il lotto pronto, gli oggetti
  /// in fantasma, i modelli del file e cosa ne è rimasto fuori. Niente è
  /// scritto, nemmeno nella libreria, finché non si tocca «Metti nella stanza».
  SharePreview? _sharing;

  /// I fantasmi dell'anteprima in corso: di «Disponi l'ufficio…» o di una
  /// creazione da un file (mai tutte e due).
  List<SceneEntity>? get _ghosts => _arranging?.ghosts ?? _sharing?.ghosts;

  /// Il gesto in corso sposta l'oggetto scelto (non la camera).
  bool _dragging = false;

  /// Cresce a ogni trascinamento: il salvataggio di uno vecchio, finendo,
  /// non cancella l'anteprima di quello nuovo.
  int _dragGen = 0;

  /// Sceglie [id] (o niente): l'anteprima di un trascinamento resta
  /// all'oggetto di prima, mai a quello nuovo.
  void _select(String? id) {
    // «Scelto «X».» non resta sotto la stanza quando X non è più scelto
    // (Fatto, Esc, un altro oggetto): direbbe il contrario dell'intestazione.
    final said = _selectSaid;
    if (said != null && said.id != id) {
      _selectSaid = null;
      if (_status?.text == said.text) _clearStatus();
    }
    // Lo stesso per «N oggetti scelti…»: la scelta del gruppo è finita.
    final pickSaid = _pickSaid;
    if (pickSaid != null) {
      _pickSaid = null;
      if (_status?.text == pickSaid) _clearStatus();
    }
    setState(() {
      _selected = id;
      _picked = const {};
      _dragging = false;
      _dragGen++;
    });
    _dragTo.value = null;
  }

  /// L'ultima cosa successa, in italiano e col suo tono: sotto la stanza
  /// e a voce. Un'informazione o una cosa fatta se ne vanno dopo
  /// [kStatusFade]; un problema resta fino alla prossima azione.
  ({String text, RoomTone tone})? _status;

  /// Toglie l'esito di prima quando scade: uno per esito, e un esito
  /// nuovo cancella quello vecchio (il timer di A non toglie B).
  Timer? _statusTimer;

  /// Cresce a ogni esito: un timer toglie solo il suo.
  int _statusGen = 0;

  /// L'esito «Scelto «X».» e il suo oggetto: lasciandolo, se è ancora
  /// quello sullo schermo, se ne va.
  ({String id, String text})? _selectSaid;

  /// L'esito «N oggetti scelti…»: finita la scelta del gruppo, se è ancora
  /// quello sullo schermo, se ne va.
  String? _pickSaid;

  /// L'esito detto aprendo la Scheda: chiudendola, se è ancora quello,
  /// se ne va (non resta «Scheda aperta» su una Scheda chiusa).
  String? _cardSaid;

  /// Nessun esito sullo schermo (l'annuncio, se c'era, è già stato detto).
  void _clearStatus() {
    _statusTimer?.cancel();
    _statusTimer = null;
    _statusGen++;
    _cardSaid = null;
    if (_status != null) setState(() => _status = null);
  }

  /// Toglie l'esito «Scheda … aperta», se è ancora quello sullo schermo.
  void _clearCardStatus() {
    final said = _cardSaid;
    if (said != null && _status?.text == said) _clearStatus();
    _cardSaid = null;
  }

  /// La postazione di cui è aperta la Scheda.
  String? _card;

  /// Dove torna il fuoco quando la Scheda si chiude: la targhetta o il
  /// gettone della striscia da cui è stata aperta.
  FocusNode? _cardOpener;

  /// Apre la Scheda dell'agente della postazione [id]: niente più oggetto
  /// scelto (la Scheda non è la barra di modifica). La Scheda si prende il
  /// fuoco (lo fa lei) e lo si dice: su Linux Orca non legge le regioni
  /// vive, e da tastiera non si saprebbe che si è aperta. [said], se c'è,
  /// è l'esito da dire al posto di «Scheda … aperta» (con [tone]); come
  /// quello, se ne va quando la Scheda si chiude.
  void _openCard(String id, {String? said, RoomTone tone = RoomTone.info}) {
    final e = ref.read(workspaceSceneProvider).scene.entities[id];
    final opener = FocusManager.instance.primaryFocus;
    _select(null);
    _clearStatus();
    setState(() {
      if (_card == null) _cardOpener = opener;
      _card = id;
    });
    if (e != null) {
      final text = said ?? _t.w3CardOpened(_stationName(e));
      _say(text, tone: tone);
      _cardSaid = text;
    }
  }

  void _closeCard() {
    if (_card == null) return;
    setState(() => _card = null);
    _clearCardStatus();
    _restoreFocus();
  }

  /// Il fuoco torna da dove la Scheda è stata aperta, se c'è ancora. Non
  /// con un dialogo sopra la stanza (l'Elenco che sceglie con le caselle
  /// chiude la Scheda mentre è aperto): il fuoco uscirebbe dal dialogo
  /// verso la pagina dietro, e Orca, Tab ed Esc andrebbero alla stanza.
  /// Chiuso il dialogo, il fuoco torna dove era prima di aprirlo.
  void _restoreFocus() {
    final opener = _cardOpener;
    _cardOpener = null;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    if (opener != null && opener.context != null && opener.canRequestFocus) {
      opener.requestFocus();
    }
  }

  /// «Sposta» dalla Scheda: la modifica che c'è già, su questa postazione.
  void _moveFromCard(String id) {
    final e = ref.read(workspaceSceneProvider).scene.entities[id];
    _cardOpener = null;
    setState(() => _card = null);
    _select(id);
    if (e != null) {
      _say(_t.w3MoveStationHow(_stationName(e)));
    }
  }

  /// Escape chiude la Scheda e lascia l'oggetto scelto; senza niente dei
  /// due, la pagina.
  bool _onEscape() {
    // «Tutte le stanze» sta sopra tutto: Esc chiude lei per prima.
    if (_overview) {
      setState(() => _overview = false);
      return true;
    }
    if (_arranging != null) {
      _cancelArrange();
      return true;
    }
    if (_sharing != null) {
      _cancelShare();
      return true;
    }
    if (_picked.isNotEmpty) {
      _select(null);
      // Come «Fatto» della barra solita: niente esito sotto la stanza, solo
      // Orca sa che la scelta non c'è più.
      _announceOnly(_t.w3NothingPicked);
      return true;
    }
    if (_card == null && _selected == null) return false;
    final hadCard = _card != null;
    setState(() => _card = null);
    _select(null);
    if (hadCard) {
      _clearCardStatus();
      _restoreFocus();
    }
    return true;
  }

  // --- Annunci dell'ufficio: solo i passaggi, raccolti e mai a raffica.

  final List<String> _pendingSay = [];
  Timer? _sayTimer;
  DateTime? _lastSaidAt;

  /// Fra un annuncio e il successivo, almeno questo.
  static const _sayGap = Duration(seconds: 2);

  /// Quanto si aspetta per raccogliere i passaggi che arrivano insieme.
  static const _sayGather = Duration(milliseconds: 600);

  void _announce(
    Map<AgentRef, AgentPresence>? before,
    Map<AgentRef, AgentPresence> after,
  ) {
    final names = {
      for (final s in ref.read(officeRosterProvider))
        if (s.state == SeatState.seated)
          s.ref: _labelOf(s.entityId) ?? seatName(s),
    };
    final said = presenceAnnouncements(before ?? const {}, after, (r) {
      return names[r];
    });
    if (said.isEmpty) return;
    _pendingSay.addAll(said);
    if (_sayTimer != null) return;
    final last = _lastSaidAt;
    final since = last == null ? _sayGap : DateTime.now().difference(last);
    final wait = since >= _sayGap ? _sayGather : _sayGap - since;
    _sayTimer = Timer(wait < _sayGather ? _sayGather : wait, _flushSay);
  }

  void _flushSay() {
    _sayTimer = null;
    if (!mounted || _pendingSay.isEmpty) return;
    final text = _pendingSay.join(' ');
    _pendingSay.clear();
    _lastSaidAt = DateTime.now();
    _sayAside(text);
  }

  // --- Voce: i comandi dell'ufficio finché la stanza è sullo schermo
  // (O4a). Leggono e aprono, mai la coda: affidare, riprendere e
  // approvare restano un clic nella Scheda.

  /// Il registro dove stanno i comandi, preso al primo fotogramma: a
  /// pagina chiusa `ref` non si legge più.
  VoiceActionRegistry? _voice;

  /// Le postazioni dei comandi registrati: si ri-registra solo se cambiano.
  List<({String entityId, String name, String project})>? _voiceSeats;

  /// La stanza è la pagina in cima: nessun suo dialogo (Elenco, Catalogo,
  /// «Valore vivo…», «Corpo…», quelli della Scheda) e nessuna pagina
  /// sopra (le run aperte dalla Scheda). Coperta, la voce non apre e non
  /// chiude niente qui sotto.
  bool _onTop = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onTop = ModalRoute.isCurrentOf(context) ?? true;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _registerVoice());
    // Un agente nuovo, rinominato o tolto: i comandi «apri la scheda di …»
    // lo seguono, dopo il fotogramma (mai mentre l'albero si costruisce).
    ref.listenManual(officeRosterProvider, (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _registerVoice());
    });
    ref.listenManual(
      workspaceSceneProvider,
      _sayNewNotice,
      fireImmediately: true,
    );
    if (widget.openAgent != null) {
      final sub = ref.listenManual(
        workspaceSceneProvider,
        (_, view) => _openAgentWhenRead(view),
        fireImmediately: true,
      );
      if (_openAgentDone) {
        sub.close();
      } else {
        _openAgentSub = sub;
      }
    }
    // Solo i cambi mentre la stanza è sullo schermo: entrare non è un cambio
    // (il livello di adesso lo dicono il menu «Qualità» e il suo Tooltip).
    ref.listenManual(roomQualityProvider, _sayQuality);
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    // Un avviso del catalogo (rovinato, più nuovo) si dice una volta, quando
    // la prima apertura del Catalogo lo legge.
    ref.listenManual(personalCatalogProvider.select((c) => c.notices), (
      before,
      now,
    ) {
      final fresh = now.where((n) => !(before ?? const []).contains(n));
      if (fresh.isNotEmpty) _say(fresh.first, tone: RoomTone.problem);
    });
  }

  /// In ascolto della prima lettura della stanza, per [Workspace3dScreen.openAgent].
  ProviderSubscription<WorkspaceSceneView>? _openAgentSub;

  /// [Workspace3dScreen.openAgent] è già stato servito: con la stanza già
  /// letta la prima chiamata arriva prima che [_openAgentSub] sia scritto.
  bool _openAgentDone = false;

  /// La stanza è letta: apre la Scheda di [Workspace3dScreen.openAgent], una
  /// volta sola, dopo il fotogramma (mai mentre l'albero si costruisce). Una
  /// postazione che il validatore scarta non c'è: la Scheda non si apre su
  /// un oggetto che non si vede.
  void _openAgentWhenRead(WorkspaceSceneView view) {
    final agent = widget.openAgent;
    if (agent == null || view.loading || _openAgentDone) return;
    _openAgentDone = true;
    _openAgentSub?.close();
    _openAgentSub = null;
    String? id;
    for (final e in view.drawable) {
      if (e.get<Workstation>()?.agent == agent) {
        id = e.id;
        break;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (id != null) {
        _openCard(id);
        return;
      }
      final listing = ref.read(projectAgentsProvider(agent.projectPath));
      final name = officeAgentName(
        agent,
        fileName: switch (agent.agentId) {
          final aid? => listing.valueOrNull?.byId(aid)?.name,
          null => null,
        },
      );
      _say(noStationWords(name, l10n: context.l10n));
    });
  }

  /// Gli avvisi già visti, per testo senza il conto «(N volte)»; null prima
  /// della prima lettura finita.
  Set<String>? _knownNotices;

  static final _timesSuffix = RegExp(r' \(\d+ volte\)$');

  /// Un avviso nuovo si dice una volta, come un problema: anche quando torna
  /// (cambia solo il conto) resta detto. Quelli della prima lettura li
  /// dicono il banner e «N avvisi», non uno per uno all'ingresso.
  void _sayNewNotice(WorkspaceSceneView? _, WorkspaceSceneView next) {
    if (next.loading) return;
    final now = {
      for (final n in next.notices) n.replaceFirst(_timesSuffix, ''),
    };
    final known = _knownNotices;
    _knownNotices = {...?known, ...now};
    if (known == null) return;
    final fresh = now.difference(known);
    if (fresh.isEmpty) return;
    _say(withNames(fresh.first, _namesNow()), tone: RoomTone.problem);
  }

  void _registerVoice() {
    if (!mounted) return;
    final seats = [
      for (final m in _members())
        if (_seatOf(m.entityId) case final s?)
          (
            entityId: m.entityId,
            name: m.name,
            project: projectLabel(s.ref.projectPath),
          ),
    ];
    final VoiceActionRegistry voice =
        _voice ?? ref.read(voiceActionRegistryProvider.notifier);
    _voice = voice;
    final previous = _voiceSeats;
    if (previous != null && listEquals(previous, seats)) return;
    _voiceSeats = seats;
    voice.register(
      this,
      officeVoiceActions(
        seats: seats,
        rollCall: () => officeRollCall([
          if (mounted)
            for (final m in _members()) (name: m.name, presence: m.presence),
        ]),
        openList: () {
          if (mounted) unawaited(_openList());
        },
        openCatalog: () {
          if (mounted) unawaited(_openCatalog());
        },
        canEdit: () {
          if (!mounted) return false;
          final view = ref.read(workspaceSceneProvider);
          return !view.loading && !view.readOnly;
        },
        openCard: (id) {
          if (!mounted) return;
          final scene = ref.read(workspaceSceneProvider).scene;
          if (scene.entities[id]?.get<Workstation>() != null) _openCard(id);
        },
        cardOpen: () =>
            mounted &&
            _card != null &&
            ref.read(workspaceSceneProvider).scene.entities.containsKey(_card),
        closeCard: () {
          if (mounted) _closeCard();
        },
        onTop: () => mounted && _onTop,
        showView: (v) {
          if (mounted) _showView(v);
        },
        showStation: (id) {
          if (mounted) _showStation(id);
        },
      ),
    );
  }

  @override
  void dispose() {
    _sayTimer?.cancel();
    _statusTimer?.cancel();
    for (final n in [..._noFocus.values, ..._chipFocus.values]) {
      n.dispose();
    }
    // Dopo il fotogramma: un provider non cambia mentre l'albero si smonta.
    final voice = _voice;
    if (voice != null) Future.microtask(() => voice.unregister(this));
    _lightNavTimer?.cancel();
    _cardScope.dispose();
    _roomNode.dispose();
    _currentView.dispose();
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _view.dispose();
    _dragTo.dispose();
    _lightNav.dispose();
    super.dispose();
  }

  /// Gli agenti dell'ufficio come li mostra la stanza adesso: solo le
  /// postazioni disegnate (vedi [build]).
  List<OfficeMember> _members() => _membersOf(
    ref.read(workspaceSceneProvider),
    ref.read(officeRosterProvider),
    ref.read(officePresenceProvider),
  );

  /// Solo le postazioni disegnate: una seconda per lo stesso agente, o
  /// oltre il tetto, il validatore la scarta, e qui sarebbe un secondo
  /// «Al lavoro» per lo stesso compito.
  static List<OfficeMember> _membersOf(
    WorkspaceSceneView view,
    List<OfficeSeat> seats,
    Map<AgentRef, AgentPresence> live,
  ) {
    final drawnIds = {for (final e in view.drawable) e.id};
    final drawn = [
      for (final s in seats)
        if (drawnIds.contains(s.entityId)) s,
    ];
    // Due «Generalista» di due progetti: il progetto li distingue sulle
    // targhette, nella striscia, negli annunci e nella Scheda.
    final labels = officeLabels([
      for (final s in drawn)
        (
          entityId: s.entityId,
          name: seatName(s),
          project: projectLabel(s.ref.projectPath),
        ),
    ]);
    // Nell'ordine della striscia: chi chiede la persona prima.
    return officeOrder([
      for (final s in drawn)
        (
          entityId: s.entityId,
          name: seatName(s),
          label: labels[s.entityId] ?? seatName(s),
          presence: seatPresence(s, live),
        ),
    ]);
  }

  /// Come l'ufficio chiama la postazione [id] nell'ultimo disegno: il nome,
  /// o «nome · progetto» se un'altra disegnata si chiama uguale.
  String? _labelOf(String id) {
    for (final m in _shownMembers) {
      if (m.entityId == id) return m.label;
    }
    return null;
  }

  /// Chiede la posa [next]: va sullo schermo al prossimo fotogramma, una
  /// volta sola anche se nel frattempo arrivano altri passi. È la strada
  /// dei gesti della persona (frecce, più e meno, Home, trascinamento,
  /// rotella, «Ingresso»): ferma il volo verso una vista, se ce n'è uno.
  void _move(OrbitCamera next) {
    _flight++;
    // Un gesto della persona: nessuna vista del menu è più quella di
    // adesso, salvo l'Ingresso (Home e «Ingresso» tornano lì).
    _currentView.value = next == OrbitCamera.home
        ? RoomView.entrance.name
        : null;
    if (next == _camera) return;
    final asked = _pendingCamera != null;
    _pendingCamera = next;
    if (asked) return;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      final pose = _pendingCamera;
      _pendingCamera = null;
      if (!mounted || pose == null) return;
      _show(pose);
    });
  }

  /// Mette [pose] sullo schermo, nel fotogramma in corso: i pittori la
  /// leggono dal notificatore (niente `setState`), e gli oggetti vanno in
  /// navigazione leggera finché la camera si muove.
  void _show(OrbitCamera pose) {
    _view.value = pose;
    _lightNav.value = true;
    _lightNavTimer?.cancel();
    _lightNavTimer = Timer(kLightNavHold, () {
      _lightNavTimer = null;
      if (mounted) _lightNav.value = false;
    });
  }

  /// Il volo in corso verso una vista: cresce a ogni volo nuovo e a ogni
  /// gesto della persona ([_move]), e un volo che non è più l'ultimo si
  /// ferma al fotogramma dopo.
  int _flight = 0;

  /// Porta la camera a [to]: un volo breve ([kViewFlight], una catena di
  /// fotogrammi, mai un Ticker né `setState`), o un salto con «riduci
  /// movimento», col risparmio energetico o in «Essenziale».
  void _flyTo(OrbitCamera to) {
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        ref.read(extendedSettingsProvider).powerSaveEnabled ||
        ref.read(roomQualityProvider).tier == RoomTier.essential;
    if (still) {
      _move(to);
      return;
    }
    // Dalla posa sullo schermo: un passo chiesto e non ancora disegnato lo
    // sostituisce il volo.
    final from = _view.value;
    _pendingCamera = null;
    final flight = ++_flight;
    if (from == to) return;
    Duration? start;
    void step(Duration now) {
      if (!mounted || flight != _flight) return;
      // Un fotogramma di vantaggio: il primo passo si vede già.
      start ??= now - const Duration(milliseconds: 16);
      final t = (now - start!).inMicroseconds / kViewFlight.inMicroseconds;
      if (t >= 1) {
        _show(to);
        return;
      }
      _show(lerpCamera(from, to, Curves.easeInOutCubic.transform(t)));
      SchedulerBinding.instance.scheduleFrameCallback(step);
    }

    SchedulerBinding.instance.scheduleFrameCallback(step);
  }

  /// L'ultima postazione raggiunta col 4 (o dal menu, o a voce): il 4 dopo
  /// va alla successiva.
  String? _stationCursor;

  /// Le postazioni della stanza in ordine di posto, come le elencano il
  /// menu «Vista» e il 4: dal fondo verso chi guarda dall'Ingresso, poi da
  /// sinistra a destra. Stabile: non segue lo stato come la striscia.
  List<({String id, String name, Placement place})> _viewStations(
    WorkspaceSceneView view,
  ) =>
      [
        for (final e in view.drawable)
          if (e.get<Workstation>() != null)
            (
              id: e.id,
              name: _stationName(e),
              place: e.get<Placement>() ?? const Placement(),
            ),
      ]..sort((a, b) {
        final z = a.place.pos.z.compareTo(b.place.pos.z);
        return z != 0 ? z : a.place.pos.x.compareTo(b.place.pos.x);
      });

  /// La vista del menu «Vista» dove la camera è (o sta volando): il nome
  /// di una [RoomView] o `station:<id>`; null dopo un gesto della persona.
  /// La spunta del menu la legge da qui, senza ricostruire la stanza.
  final _currentView = ValueNotifier<String?>(RoomView.entrance.name);

  /// Vola alla vista [v] e lo dice una volta.
  void _showView(RoomView v) {
    _flyTo(viewCamera(v));
    _currentView.value = v.name;
    _say(viewReachedWords(v, l10n: context.l10n));
  }

  /// Vola alla postazione [id] e lo dice una volta.
  void _showStation(String id) {
    final e = ref.read(workspaceSceneProvider).scene.entities[id];
    if (e == null || e.get<Workstation>() == null) return;
    _stationCursor = id;
    _flyTo(stationCamera(e.get<Placement>() ?? const Placement()));
    _currentView.value = '$_kStationPrefix$id';
    _say(stationReachedWords(_stationName(e), l10n: context.l10n));
  }

  /// La postazione dopo l'ultima raggiunta, in ordine di posto; dopo
  /// l'ultima ricomincia.
  void _nextStation() {
    final list = _viewStations(ref.read(workspaceSceneProvider));
    if (list.isEmpty) {
      _say(context.l10n.rgNoStations);
      return;
    }
    final at = list.indexWhere((s) => s.id == _stationCursor);
    _showStation(list[(at + 1) % list.length].id);
  }

  /// La vista scelta dal menu «Vista».
  void _onViewPicked(String value) {
    if (value == _kNextStation) {
      _nextStation();
    } else if (value.startsWith(_kStationPrefix)) {
      _showStation(value.substring(_kStationPrefix.length));
    } else {
      for (final v in RoomView.values) {
        if (v.name == value) _showView(v);
      }
    }
  }

  /// Le cifre delle viste, della riga dei numeri o del tastierino.
  static int? _viewDigit(LogicalKeyboardKey key) => switch (key) {
    LogicalKeyboardKey.digit1 || LogicalKeyboardKey.numpad1 => 1,
    LogicalKeyboardKey.digit2 || LogicalKeyboardKey.numpad2 => 2,
    LogicalKeyboardKey.digit3 || LogicalKeyboardKey.numpad3 => 3,
    LogicalKeyboardKey.digit4 || LogicalKeyboardKey.numpad4 => 4,
    _ => null,
  };

  /// Il fuoco della stanza: dove torna quando una barra d'anteprima se ne
  /// va (Annulla, Esc, conferma), così Esc e i tasti della camera restano
  /// della pagina e non di nessuno.
  final _roomNode = FocusNode(
    debugLabel: 'workspace3d.room',
    skipTraversal: true,
  );

  /// Riporta il fuoco alla stanza se stava in una barra d'anteprima, che
  /// sta per sparire.
  void _focusRoomFromBar() {
    final now = FocusManager.instance.primaryFocus;
    if (now == null || RoomDecisionBar.focusIn(now) || now.context == null) {
      _roomNode.requestFocus();
    }
  }

  /// Attorno alla Scheda: con il fuoco lì dentro le cifre sono sue (le
  /// scelte di una domanda), mai della stanza.
  final _cardScope = FocusNode(
    debugLabel: 'workspace3d.card.scope',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// I tempi dei fotogrammi disegnati mentre la stanza è sullo schermo:
  /// il governatore di «Automatico» ne legge il p90. Con un'altra pagina
  /// sopra («Esecuzioni» dalla Scheda) i fotogrammi sono di quella: non
  /// contano.
  void _onTimings(List<FrameTiming> timings) {
    if (!mounted || !_onTop) return;
    ref.read(roomQualityProvider.notifier).addFrameMillis([
      for (final t in timings) t.totalSpan.inMicroseconds / 1000,
    ]);
  }

  /// Un cambio di livello deciso da «Automatico» si dice una volta, dopo
  /// il fotogramma (mai mentre l'albero si costruisce). Una scelta dal
  /// menu la dice il menu. Con un'altra pagina sopra la stanza non si dice:
  /// la persona è altrove (il menu «Qualità» dice il livello al ritorno).
  void _sayQuality(RoomQualityNow? before, RoomQualityNow now) {
    final why = now.reason;
    if (why == null || why == TierReason.choice) return;
    if (before == null || before.tier == now.tier) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _onTop) {
        _sayAside(tierWords(now.tier, why, l10n: context.l10n));
      }
    });
  }

  /// La persona sceglie dal menu «Aspetto».
  void _chooseLook(RoomLookId id) {
    final rooms = ref.read(roomsProvider);
    final room = rooms.current;
    // La principale tiene anche la scelta di prima delle stanze: vale se
    // l'elenco non si può scrivere.
    if (room.isMain || rooms.readOnly) {
      unawaited(ref.read(legacyRoomLookProvider.notifier).choose(id));
    }
    unawaited(ref.read(roomsProvider.notifier).setLook(room.id, id));
    _say(roomLookChosenWords(id, l10n: context.l10n));
  }

  /// Il nome di [room] per la persona: la principale mai rinominata ha il
  /// suo nome nella lingua di chi guarda.
  String _roomTitle(RoomInfo room) =>
      room.name.isEmpty ? _t.w3RoomMain : room.name;

  /// Si entra in un'altra stanza: quello che era aperto su quella di prima
  /// (scheda, selezione, un'anteprima) si chiude.
  void _leaveRoom() {
    if (_arranging != null) _cancelArrange(quiet: true);
    if (_sharing != null) _cancelShare(quiet: true);
    _closeCard();
    _select(null);
  }

  /// Aspetta che la stanza appena aperta sia letta.
  Future<void> _whenRoomRead() async {
    for (var i = 0; i < 200 && mounted; i++) {
      if (!ref.read(workspaceSceneProvider).loading) return;
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }

  /// «Tutte le stanze» è aperta sopra la stanza.
  bool _overview = false;

  /// Da «Tutte le stanze»: chiude la vista ed entra nella stanza [id], se
  /// non è quella in cui si è già.
  void _openFromOverview(String id) {
    setState(() => _overview = false);
    unawaited(_onRoomMenu('room:$id'));
  }

  /// Il menu «Stanze»: `room:<id>` apre una stanza, il resto sono comandi.
  Future<void> _onRoomMenu(String choice) async {
    final rooms = ref.read(roomsProvider);
    final control = ref.read(roomsProvider.notifier);
    final here = rooms.current;
    if (choice.startsWith('room:')) {
      final room = rooms.index.byId(choice.substring(5));
      if (room == null || room.id == here.id) return;
      _leaveRoom();
      await control.open(room.id);
      if (mounted) _say(_t.w3RoomOpened(_roomTitle(room)));
      return;
    }
    if (choice == 'all') {
      setState(() => _overview = true);
      return;
    }
    if (rooms.readOnly) {
      _say(_t.w3RoomsReadOnly, tone: RoomTone.problem);
      return;
    }
    switch (choice) {
      case 'new' || 'project':
        if (rooms.index.isFull) {
          _say(_t.w3RoomsFull(kMaxRooms), tone: RoomTone.problem);
          return;
        }
        ProjectPick? project;
        String? name;
        if (choice == 'project') {
          project = await showProjectPicker(context);
          name = project?.name;
        } else {
          name = await showRenameDialog(
            context,
            current: '',
            title: _t.w3RoomNameTitle,
            helper: _t.w3RoomNameHelper,
            action: _t.w3RoomCreate,
            actionIcon: AppIcons.add,
          );
        }
        if (name == null || !mounted) return;
        _leaveRoom();
        final id = await control.create(name, projectPath: project?.path);
        if (id == null || !mounted) return;
        _say(_t.w3RoomCreated(cleanRoomName(name)));
        if (project != null) {
          // La stanza di un progetto nasce con la sua squadra in anteprima:
          // la persona la conferma con «Metti le postazioni».
          await _whenRoomRead();
          if (mounted && ref.read(roomsProvider).current.id == id) {
            await _arrangeOffice(given: project);
          }
        }
      case 'rename':
        final name = await showRenameDialog(
          context,
          current: _roomTitle(here),
          title: _t.w3RoomNameTitle,
          helper: _t.w3RoomNameHelper,
        );
        if (name == null) return;
        await control.rename(here.id, name);
      case 'background':
        final PickedModel? picked;
        try {
          picked = await ref.read(workspaceImagePickerProvider)();
          if (picked == null) return;
          await control.setBackground(here.id, picked.bytes);
        } on FormatException catch (e) {
          _say(e.message, tone: RoomTone.problem);
          return;
        } catch (e) {
          _say(fileUnreadableWords(e, l10n: _t), tone: RoomTone.problem);
          return;
        }
        if (mounted) _say(_t.w3RoomBackgroundSet);
      case 'nobackground':
        await control.clearBackground(here.id);
        if (mounted) _say(_t.w3RoomBackgroundCleared);
      case 'remove':
        if (here.isMain) return;
        _leaveRoom();
        await control.remove(here.id);
        if (mounted) _say(_t.w3RoomRemoved(_roomTitle(here)));
    }
  }

  /// La persona sceglie dal menu «Qualità».
  void _chooseQuality(RoomQualityChoice choice) {
    unawaited(ref.read(roomQualityChoiceProvider.notifier).choose(choice));
    _say(
      qualityChosenWords(
        choice,
        ref.read(roomQualityProvider).tier,
        l10n: context.l10n,
      ),
    );
  }

  WorkspaceSceneController get _scene =>
      ref.read(workspaceSceneProvider.notifier);

  SceneEntity? _selectedIn(WorkspaceSceneView view) =>
      _selected == null ? null : view.scene.entities[_selected];

  /// Dice [message] sotto la stanza e, subito, a Orca (su Linux non legge
  /// le regioni vive). Un esito `info` o `done` sparisce dallo schermo dopo
  /// [kStatusFade], un `problem` resta finché la persona non fa altro.
  void _say(String message, {RoomTone tone = RoomTone.info}) {
    if (!mounted) return;
    _statusTimer?.cancel();
    _statusTimer = null;
    _cardSaid = null;
    final gen = ++_statusGen;
    setState(() => _status = (text: message, tone: tone));
    if (tone != RoomTone.problem) {
      _statusTimer = Timer(kStatusFade, () {
        // Solo il suo: uno nuovo ha già cancellato questo timer, e la
        // generazione lo ricontrolla.
        if (!mounted || gen != _statusGen) return;
        _statusTimer = null;
        setState(() => _status = null);
      });
    }
    _announceOnly(message);
  }

  /// Quello che succede da sé, non per un gesto della persona (un agente
  /// che finisce, un'offerta di rinomina): se sullo schermo c'è un problema
  /// non ancora letto, il problema resta e la notizia va solo a Orca. Un
  /// problema se ne va per la prossima azione della persona, mai da solo.
  void _sayAside(String message) {
    if (!mounted) return;
    if (_status?.tone != RoomTone.problem) {
      _say(message);
      return;
    }
    _announceOnly(message);
  }

  void _announceOnly(String message) {
    final view = View.maybeOf(context);
    if (view != null) {
      unawaited(
        SemanticsService.sendAnnouncement(view, message, TextDirection.ltr),
      );
    }
  }

  /// Il nome che la persona vede di [e]: per una postazione quello del suo
  /// agente.
  String _shownName(SceneEntity e) => e.get<Workstation>() != null
      ? _stationName(e)
      : (e.name.isEmpty ? e.id : e.name);

  /// I nomi della stanza per id: i problemi del validatore parlano per id.
  Map<String, String> _namesNow() => {
    for (final e in ref.read(workspaceSceneProvider).scene.entities.values)
      if (e.id != 'core') e.id: _shownName(e),
  };

  /// Il risultato di una modifica: niente se è andata, il perché se no
  /// (coi nomi, non con gli id).
  void _report(List<SceneIssue> issues, {String? done}) {
    if (!mounted) return;
    if (issues.isEmpty) {
      // Un errore vecchio non resta sotto una modifica riuscita.
      if (done != null) {
        _say(done, tone: RoomTone.done);
      } else {
        _clearStatus();
      }
    } else {
      _say(
        withNames(issues.first.toString(), _namesNow()),
        tone: RoomTone.problem,
      );
    }
  }

  Future<void> _edit(RoomEdit edit) async {
    final id = _selected;
    if (id == null) return;
    var done = switch (edit) {
      RoomEdit.left ||
      RoomEdit.right ||
      RoomEdit.back ||
      RoomEdit.forward => _t.w3Moved,
      RoomEdit.raise => _t.w3Raised,
      RoomEdit.lower => _t.w3Lowered,
      RoomEdit.rotateLeft || RoomEdit.rotateRight => _t.w3Rotated,
      RoomEdit.shrink => _t.w3Shrunk,
      RoomEdit.grow => _t.w3Grown,
      RoomEdit.color => _t.w3ColorChanged,
      RoomEdit.remove => _t.w3RemovedUndo.withKeys,
    };
    // Un no detto come un no (col segno dell'avviso), non come una cosa
    // fatta.
    String? refused;
    // Calcolata dentro la coda del controller, sulla stanza di quel
    // momento: tre pressioni rapide fanno tre passi.
    final issues = await _scene.editEntity(id, (e) {
      final name = e.name.isEmpty ? e.id : e.name;
      if (edit == RoomEdit.remove) {
        done = _t.w3RemovedNamed(name).withKeys;
        return RemoveEntity(e.id);
      }
      if (edit == RoomEdit.color && e.get<Workstation>() != null) {
        refused = _t.w3StationColorRefused;
        return null;
      }
      if (edit == RoomEdit.color && e.get<Furniture>() != null) {
        refused = context.l10n.rgFurnitureColorRefused;
        return null;
      }
      if (edit == RoomEdit.color) {
        // Il giro veloce: solo i colori naturali. Ambra, verde e rosso
        // dicono uno stato dell'ufficio, e si scelgono da «Colore…».
        final finish = e.get<Finish>() ?? const Finish();
        final next = nextNaturalToken(finish.token);
        done = _t.w3ColorIs(hudTokenName(next, l10n: _t));
        return SetComponent(
          e.id,
          Finish(token: next, emissive: finish.emissive),
        );
      }
      final place = e.get<Placement>() ?? const Placement();
      // Le frecce secondo la camera: «a destra» va a destra sullo schermo
      // anche con la stanza girata.
      ({double dx, double dz}) step({int right = 0, int forward = 0}) =>
          floorStep(right: right, forward: forward, yaw: _camera.yaw);
      Placement slid(({double dx, double dz}) d) =>
          movedBy(place, dx: d.dx, dz: d.dz);
      // Un pannello resta alla sua parete: le frecce lo fanno scorrere
      // lungo di lei, «ruota» lo porta alla parete accanto.
      if (e.get<WallPanel>() case final panel?) {
        final wall = wallOfRot(place.rotY);
        final next = switch (edit) {
          // Alla parete nuova arriva in mezzo, alla stessa altezza.
          RoomEdit.rotateLeft => hugWall(
            movedBy(place, dx: -place.pos.x, dz: -place.pos.z),
            panel,
            wall: nextWall(wall, left: true),
          ),
          RoomEdit.rotateRight => hugWall(
            movedBy(place, dx: -place.pos.x, dz: -place.pos.z),
            panel,
            wall: nextWall(wall, left: false),
          ),
          RoomEdit.left => hugWall(
            wall == Wall.back
                ? movedBy(place, dx: -kGridStep)
                : movedBy(
                    place,
                    dz: wall == Wall.left ? kGridStep : -kGridStep,
                  ),
            panel,
          ),
          RoomEdit.right => hugWall(
            wall == Wall.back
                ? movedBy(place, dx: kGridStep)
                : movedBy(
                    place,
                    dz: wall == Wall.left ? -kGridStep : kGridStep,
                  ),
            panel,
          ),
          RoomEdit.back ||
          RoomEdit.raise => hugWall(movedBy(place, dy: kGridStep), panel),
          RoomEdit.forward ||
          RoomEdit.lower => hugWall(movedBy(place, dy: -kGridStep), panel),
          RoomEdit.shrink => hugWall(movedBy(place, scaleBy: 0.9), panel),
          RoomEdit.grow => hugWall(movedBy(place, scaleBy: 1.1), panel),
          RoomEdit.color || RoomEdit.remove => place,
        };
        return SetComponent(e.id, next);
      }
      final moved = switch (edit) {
        RoomEdit.left => slid(step(right: -1)),
        RoomEdit.right => slid(step(right: 1)),
        RoomEdit.back => slid(step(forward: -1)),
        RoomEdit.forward => slid(step(forward: 1)),
        RoomEdit.raise => movedBy(place, dy: kGridStep),
        RoomEdit.lower => movedBy(place, dy: -kGridStep),
        RoomEdit.rotateLeft => movedBy(place, dRot: kRotStep),
        RoomEdit.rotateRight => movedBy(place, dRot: -kRotStep),
        RoomEdit.shrink => movedBy(place, scaleBy: 0.9),
        RoomEdit.grow => movedBy(place, scaleBy: 1.1),
        RoomEdit.color || RoomEdit.remove => place,
      };
      return SetComponent(e.id, moved);
    }, reason: edit.label);
    if (!mounted) return;
    if (edit == RoomEdit.remove && issues.isEmpty) {
      setState(() => _selected = null);
      _dragTo.value = null;
    }
    if (refused case final why? when issues.isEmpty) {
      _say(why, tone: RoomTone.problem);
      return;
    }
    _report(issues, done: done);
  }

  /// Il nome dell'oggetto di [op], come lo vede la persona: dalla stanza
  /// di adesso o, per uno tolto, da com'era prima.
  String _nameForOp(SceneOp op, WorkspaceSceneView view) {
    final e =
        view.scene.entities[op.entityId] ??
        _scene.beforeLastUserOp(op.entityId);
    return e == null ? op.entityId : _shownName(e);
  }

  /// Il nome di prima, quando [op] è un nome nuovo da «Rinomina…» (un
  /// `RenameEntity`, o un `AddEntity` su un oggetto che c'era già, come si
  /// rinominava prima); null altrimenti.
  String? _wasNameOf(SceneOp op) {
    if (op is! AddEntity && op is! RenameEntity) return null;
    final before = _scene.beforeLastUserOp(op.entityId);
    return before == null ? null : _shownName(before);
  }

  /// Annulla dice cosa annulla: la modifica che la coda annulla davvero e
  /// il suo oggetto, letti lì dentro subito prima di annullarla (non quando
  /// si preme: una mossa ancora in salvataggio è quella che si annulla).
  /// L'oggetto, se c'è ancora, si sceglie.
  Future<void> _undo() async {
    SceneOp? op;
    String? name;
    String? was;
    final issues = await _scene.undo(
      onUndo: (undone) {
        if (!mounted) return;
        op = undone;
        name = _nameForOp(undone, ref.read(workspaceSceneProvider));
        was = _wasNameOf(undone);
      },
    );
    if (!mounted) return;
    // La postazione della Scheda aperta non c'è più (era appena messa): la
    // Scheda si chiude, e una postazione nuova con lo stesso id non la
    // riapre da sola.
    final card = _card;
    if (card != null &&
        !ref.read(workspaceSceneProvider).scene.entities.containsKey(card)) {
      _closeCard();
    }
    final undone = op;
    final undoneName = name;
    if (issues.isNotEmpty || undone == null || undoneName == null) {
      _report(issues, done: _t.w3Undone);
      return;
    }
    final back = ref
        .read(workspaceSceneProvider)
        .scene
        .entities[undone.entityId];
    if (back != null && back.id != 'core') {
      _closeCard();
      _select(back.id);
    }
    _report(
      const [],
      done: undoWords(undone, undoneName, was: was, l10n: context.l10n),
    );
  }

  /// Le parole del Tooltip di Annulla, una sola volta per modifica: il nome
  /// di un oggetto tolto si cerca nella stanza di prima.
  /// Anche il nome di prima di un nome nuovo ([was]) si cerca lì, una
  /// volta; il nome di un oggetto che c'è si rilegge (una postazione prende
  /// quello del suo agente quando il roster arriva).
  ({SceneOp op, String what, String? was})? _undoMemo;

  String _undoTooltip(WorkspaceSceneView view) {
    final op = view.canUndo && !view.readOnly ? _scene.lastUserOp : null;
    if (op == null) return _t.w3UndoTip.withKeys;
    final memo = _undoMemo;
    final same = memo != null && identical(memo.op, op);
    final String what;
    if (same && !view.scene.entities.containsKey(op.entityId)) {
      what = memo.what;
    } else {
      final was = same ? memo.was : _wasNameOf(op);
      what = undoWhat(op, _nameForOp(op, view), was: was, l10n: context.l10n);
      _undoMemo = (op: op, what: what, was: was);
    }
    return _t.w3UndoWhatTip(what).withKeys;
  }

  /// La scheda del Catalogo che si apre: l'ultima vista, finché la stanza
  /// resta aperta (non nelle preferenze).
  CatalogTab _catalogTab = CatalogTab.stations;

  /// Il Catalogo, sull'ultima scheda vista o su [tab] («Metti una forma…»
  /// del benvenuto apre su Forme).
  Future<void> _openCatalog({CatalogTab? tab}) async {
    if (tab != null) _catalogTab = tab;
    final view = ref.read(workspaceSceneProvider);
    // «Il mio catalogo» si legge qui, alla prima apertura: non all'avvio.
    unawaited(ref.read(personalCatalogProvider.notifier).load());
    final choice = await showCatalog(
      context,
      library: view.library,
      placed: _placed(view),
      usage: usageOf(view.scene, view.assetShapes),
      tab: _catalogTab,
      onTab: (t) => _catalogTab = t,
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case PickStation():
        await _placeStation(choice);
      case PickShape(:final shape):
        final issues = await _scene.addEntity(shape.entity());
        if (!mounted) return;
        _report(issues, done: _t.w3InRoom(_newestName(shape.label)));
        if (issues.isEmpty) _selectNewest();
      case PickPanel(:final tileType, :final label):
        final panel = WallPanel(tileType);
        final issues = await _scene.addEntity(
          SceneEntity(
            id: 'pannello-${tileType.toLowerCase()}',
            name: label,
            components: [
              hugWall(
                const Placement(pos: Vec3(0, kPanelHeight, 0)),
                panel,
                wall: Wall.back,
              ),
              panel,
            ],
          ),
        );
        if (!mounted) return;
        _report(issues, done: _t.w3InRoom(_newestName(label)));
        if (issues.isEmpty) _selectNewest();
      case PickAsset(:final asset):
        final issues = await _scene.placeAsset(asset);
        if (!mounted) return;
        _report(issues, done: _t.w3InRoom(_newestName(asset.name)));
        if (issues.isEmpty) _selectNewest();
      case PickImport():
        await _import();
      case PickSaved(:final item):
        await _placeSaved(item);
      case PickArrange(:final project):
        await _arrangeOffice(given: project);
      case PickExport(:final item):
        await _exportSaved(item);
      case PickShare():
        await _importShare();
    }
  }

  /// «Esporta…» di una creazione di «Il mio catalogo»: l'oggetto e i suoi
  /// modelli (riletti dalla libreria, impronta ricontrollata) in un
  /// `.brainiac3d.json` dove dice la persona. Niente rete: il file lo passa
  /// lei. Una postazione non si esporta.
  Future<void> _exportSaved(CatalogItem item) async {
    final out = await _scene.exportShare(item.name, [item.entity]);
    if (!mounted) return;
    final bytes = out.bytes;
    if (bytes == null) {
      _say(out.why ?? _t.w3CannotExport, tone: RoomTone.problem);
      return;
    }
    final String? path;
    try {
      path = await ref.read(workspaceShareSaverProvider)(
        shareFileName(item.name),
        bytes,
      );
    } catch (e) {
      if (mounted) {
        _say(
          fileUnwritableWords(e, l10n: context.l10n),
          tone: RoomTone.problem,
        );
      }
      return;
    }
    if (path == null || !mounted) return;
    _say(_t.w3Exported(item.name, p.basename(path)), tone: RoomTone.done);
  }

  /// «Importa una creazione…»: il file scelto, letto senza fidarsi
  /// ([decodeShare]: impronte ricalcolate, modelli riletti, postazioni
  /// fuori), poi l'anteprima in fantasma e la domanda. Niente si scrive
  /// senza «Metti nella stanza».
  Future<void> _importShare() async {
    if (ref.read(workspaceSceneProvider).readOnly) return;
    final PickedModel? picked;
    try {
      picked = await ref.read(workspaceSharePickerProvider)();
    } on FormatException catch (e) {
      if (mounted) _say(e.message, tone: RoomTone.problem);
      return;
    } catch (e) {
      if (mounted) {
        _say(
          fileUnreadableWords(e, l10n: context.l10n),
          tone: RoomTone.problem,
        );
      }
      return;
    }
    if (picked == null || !mounted) return;
    final ShareRead read;
    try {
      read = await _scene.readShare(picked.bytes);
    } on NewerSchemaException catch (e) {
      if (mounted) _say(shareNewerWords(e.version), tone: RoomTone.problem);
      return;
    } on FormatException catch (e) {
      if (mounted) _say(e.message, tone: RoomTone.problem);
      return;
    } catch (e) {
      if (mounted) {
        _say(
          fileUnreadableWords(e, name: picked.name, l10n: context.l10n),
          tone: RoomTone.problem,
        );
      }
      return;
    }
    if (!mounted) return;
    if (read.entities.isEmpty) {
      _say(
        _t.w3NothingLeftFrom(read.name, read.dropped.join(' ')),
        tone: RoomTone.problem,
      );
      return;
    }
    if (_arranging != null) _cancelArrange(quiet: true);
    final prep = _scene.prepareShare(read);
    final preview = prep.preview;
    if (preview == null) {
      _report(prep.issues);
      return;
    }
    _closeCard();
    _select(null);
    setState(() => _sharing = preview);
    // La domanda è già nella barra: a Orca si dice, sotto la stanza no.
    _clearStatus();
    _announceOnly(
      '${shareQuestion(preview.name, preview.ghosts.length)} '
      '${_t.w3SeeThrough}'
      '${preview.dropped.isEmpty ? '' : ' ${preview.dropped.join(' ')}'} '
      '${context.l10n.rgDecisionKeys}',
    );
    _placeBarAfterFrame();
  }

  /// «Metti nella stanza»: i modelli nella libreria e gli oggetti in un
  /// lotto solo. Una volta sola, come [_confirmArrange].
  Future<void> _confirmShare() async {
    final s = _sharing;
    if (s == null) return;
    _focusRoomFromBar();
    setState(() {
      _sharing = null;
      _barOnTop = false;
    });
    final issues = await _scene.importShare(s);
    if (!mounted) return;
    final n = s.ghosts.length;
    _report(issues, done: _t.w3SharePlaced(s.name, n).withKeys);
  }

  /// «Annulla» (o Esc): l'anteprima se ne va, niente scritto.
  void _cancelShare({bool quiet = false}) {
    if (_sharing == null) return;
    _focusRoomFromBar();
    setState(() {
      _sharing = null;
      _barOnTop = false;
    });
    if (!quiet) _say(_t.w3NothingPlacedRoom);
  }

  /// Rimette una creazione di «Il mio catalogo»: un oggetto nuovo coi suoi
  /// pezzi, aggiunto come ogni altro (posto libero, validatore, nome
  /// numerato), e scelto. Una postazione non torna mai da qui.
  Future<void> _placeSaved(CatalogItem item) async {
    if (item.entity.get<Workstation>() != null) {
      _say(_t.w3StationNotFromCatalog, tone: RoomTone.problem);
      return;
    }
    final issues = await _scene.addEntity(
      SceneEntity(
        id: slugFor(item.name, fallback: 'creazione'),
        name: item.name,
        components: item.entity.components.values,
      ),
      reason: 'da ${context.l10n.rgMyCatalog}: «${item.name}»',
    );
    if (!mounted) return;
    _report(
      issues,
      done: _t.w3FromCatalogInRoom(_newestName(item.name), _t.rgMyCatalog),
    );
    if (issues.isEmpty) _selectNewest();
  }

  /// «Salva nel mio catalogo…»: l'oggetto [id] com'è, col nome che la
  /// persona sceglie (proposto il suo), in «Il mio catalogo». La stanza
  /// non cambia. Una postazione non si salva: è del suo agente.
  Future<void> _saveToCatalog(String id) async {
    final e = ref.read(workspaceSceneProvider).scene.entities[id];
    if (e == null) return;
    if (e.get<Workstation>() != null) {
      _say(_t.w3StationNotSaved);
      return;
    }
    final catalog = ref.read(personalCatalogProvider.notifier);
    await catalog.load();
    if (!mounted) return;
    // Pieno o in sola lettura: si dice subito, senza chiedere il nome.
    if (catalog.cannotAdd() case final why?) {
      _say(why, tone: RoomTone.problem);
      return;
    }
    // Il nome si prova dentro il dialogo: un no (catalogo pieno, sola
    // lettura, un salvataggio che non riesce) resta lì, col nome scritto.
    final name = await showRenameDialog(
      context,
      current: _shownName(e),
      title: saveToCatalogTitle(roomName(_shownName(e)), l10n: context.l10n),
      helper: context.l10n.w3FindInCatalog(context.l10n.rgMyCatalog),
      action: context.l10n.w3Save,
      actionIcon: AppIcons.myCatalogSave,
      emptyTip: context.l10n.w3SaveEmpty,
      allowSame: true,
      check: (name) async {
        // Com'è adesso, non com'era quando si è aperto il campo.
        final now = ref.read(workspaceSceneProvider).scene.entities[id];
        if (now == null) return _t.w3NoLongerInRoom(_shownName(e));
        return catalog.add(now, name);
      },
    );
    if (name == null || !mounted) return;
    _say(savedToCatalogWords(name, l10n: context.l10n), tone: RoomTone.done);
  }

  /// «Salva come arredo…» della scelta multipla: le forme scelte, unite in
  /// un arredo ([furnitureFrom]), in «Il mio catalogo» col nome che la
  /// persona sceglie (proposto «Arredo»). La stanza non cambia: l'arredo si
  /// rimette dal Catalogo, come un oggetto solo. Se le forme non si
  /// uniscono, il perché si dice subito, senza chiedere il nome.
  Future<void> _saveFurniture() async {
    if (ref.read(workspaceSceneProvider).readOnly) return;
    final first = furnitureFrom(_pickedNow(), name: 'Arredo');
    if (first.why case final why?) {
      _say(why, tone: RoomTone.problem);
      return;
    }
    final catalog = ref.read(personalCatalogProvider.notifier);
    await catalog.load();
    if (!mounted) return;
    if (catalog.cannotAdd() case final why?) {
      _say(why, tone: RoomTone.problem);
      return;
    }
    final name = await showRenameDialog(
      context,
      current: furnitureNameProposal(_pickedNow(), l10n: context.l10n),
      title: context.l10n.w3SaveAsFurniture,
      helper: context.l10n.w3FindInCatalog(context.l10n.rgMyCatalog),
      action: context.l10n.w3Save,
      actionIcon: AppIcons.myCatalogSave,
      emptyTip: context.l10n.w3SaveEmpty,
      allowSame: true,
      check: (name) async {
        // Com'è adesso, non com'era quando si è aperto il campo.
        final made = furnitureFrom(_pickedNow(), name: name);
        if (made.why case final why?) return why;
        return catalog.add(made.entity!, name);
      },
    );
    if (name == null || !mounted) return;
    _say(furnitureSavedWords(name, l10n: context.l10n), tone: RoomTone.done);
  }

  /// Mette la postazione di [pick] e apre subito la sua Scheda (non la
  /// barra): la prima cosa che si fa a una postazione nuova è affidarle un
  /// compito. Spostarla resta a un clic, «Sposta» nella Scheda.
  Future<void> _placeStation(PickStation pick) async {
    final issues = await _scene.addEntity(
      SceneEntity(
        id: 'postazione',
        name: pick.name,
        components: [
          Workstation(agent: pick.ref, body: BodySpec.forAgent(pick.ref)),
        ],
      ),
      reason: 'postazione di «${pick.name}»',
    );
    if (!mounted) return;
    final op = _scene.lastUserOp;
    if (issues.isNotEmpty || op is! AddEntity) {
      _report(issues);
      return;
    }
    _openCard(
      op.entityId,
      said: _t.w3StationPlaced(pick.name),
      tone: RoomTone.done,
    );
  }

  /// «Metti una postazione…» dalla card del primo ingresso: solo la scelta
  /// dell'agente, senza il resto del Catalogo.
  Future<void> _welcomeStation() async {
    final view = ref.read(workspaceSceneProvider);
    final pick = await showStationPicker(
      context,
      title: context.l10n.w3NewStation,
      note: context.l10n.rgNewStationNote,
      placed: _placed(view),
    );
    if (pick == null || !mounted) return;
    await _placeStation(pick);
  }

  /// Gli agenti che hanno già una postazione nella stanza.
  static Set<AgentRef> _placed(WorkspaceSceneView view) => {
    for (final e in view.scene.entities.values)
      if (e.get<Workstation>() case final s?) s.agent,
  };

  /// La postazione [id] e chi ci siede, come la vede il roster.
  OfficeSeat? _seatOf(String id) {
    for (final s in ref.read(officeRosterProvider)) {
      if (s.entityId == id) return s;
    }
    return null;
  }

  String _stationName(SceneEntity e) {
    final seat = _seatOf(e.id);
    if (seat != null) return _labelOf(e.id) ?? seatName(seat);
    return e.name.isEmpty ? e.id : e.name;
  }

  /// «Avatar 3D…»: un `.glb` scelto dalla persona diventa il corpo della
  /// postazione [id]; se ne ha già uno, lo toglie e torna il corpo
  /// disegnato. Una modifica della persona, come «Corpo…».
  Future<void> _toggleAvatar(String id) async {
    final e = ref.read(workspaceSceneProvider).scene.entities[id];
    final station = e?.get<Workstation>();
    if (e == null || station == null) return;
    String? avatar;
    var done = _t.w3AvatarClear;
    if (station.body.avatar == null) {
      final PickedModel? picked;
      try {
        picked = await ref.read(workspaceModelPickerProvider)();
      } on AssetFormatException catch (e) {
        _say(e.message, tone: RoomTone.problem);
        return;
      } catch (e) {
        _say(fileUnreadableWords(e, l10n: _t), tone: RoomTone.problem);
        return;
      }
      if (picked == null || !mounted) return;
      _say(_t.w3Importing(picked.name));
      final read = await _scene.importAvatar(picked.bytes, picked.name);
      if (!mounted) return;
      if (read.id == null) {
        _report(read.issues, done: '');
        return;
      }
      avatar = read.id;
      done = _t.w3AvatarOn(picked.name);
    }
    final issues = await _scene.editEntity(id, (current) {
      final now = current.get<Workstation>();
      if (now == null) return null;
      return SetComponent(
        current.id,
        Workstation(
          agent: now.agent,
          body: now.body.withAvatar(avatar),
          desk: now.desk,
        ),
      );
    }, reason: 'avatar');
    if (!mounted) return;
    _report(issues, done: '$done ${undoHint(l10n: _t)}');
  }

  /// «Corpo…»: l'editor a scelte chiuse; applicare è una modifica della
  /// persona, sulla postazione com'è in quel momento (l'agente resta il
  /// suo).
  Future<void> _editBody(String id) async {
    final e = ref.read(workspaceSceneProvider).scene.entities[id];
    final station = e?.get<Workstation>();
    if (e == null || station == null) return;
    final next = await showBodyEditor(
      context,
      name: _stationName(e),
      station: station,
      random: ref.read(workspaceRandomProvider),
    );
    if (next == null || !mounted) return;
    var same = false;
    final issues = await _scene.editEntity(id, (current) {
      final now = current.get<Workstation>();
      if (now == null) return null;
      // Uguale a com'è (per esempio «Casuale» e poi «Com'era»): nessuna op
      // e la stanza non dice niente.
      // L'editor sceglie il corpo disegnato: l'avatar resta quello che c'è.
      final body = next.body.withAvatar(now.body.avatar);
      if (now.body == body && now.desk == next.desk) {
        same = true;
        return null;
      }
      return SetComponent(
        current.id,
        Workstation(agent: now.agent, body: body, desk: next.desk),
      );
    }, reason: 'corpo');
    if (!mounted || (same && issues.isEmpty)) return;
    _report(issues, done: _t.w3BodyChanged(undoHint(l10n: _t)));
  }

  /// «Valore vivo…»: collega il mobile [id] a una lettura dell'app, o lo
  /// scollega. Una modifica della persona sul mobile com'è in quel momento
  /// (una op, Ctrl+Z la annulla); una postazione non si collega mai.
  Future<void> _bind(String id) async {
    final e = ref.read(workspaceSceneProvider).scene.entities[id];
    if (e == null || e.get<Workstation>() != null) return;
    final choice = await showBindingChooser(
      context,
      name: e.name.isEmpty ? e.id : e.name,
      current: e.get<DataBinding>(),
    );
    if (choice == null || !mounted) return;
    var same = false;
    final issues = await _scene.editEntity(id, (current) {
      if (current.get<Workstation>() != null) return null;
      final now = current.get<DataBinding>();
      final op = switch (choice) {
        BindTo(:final binding) =>
          now == binding ? null : SetComponent(current.id, binding),
        Unbind() =>
          now == null
              ? null
              : RemoveComponent(current.id, DataBinding.kindName),
      };
      same = op == null;
      return op;
    }, reason: choice is Unbind ? 'scollegato' : 'valore vivo');
    // Niente da cambiare: nessuna op, e la stanza non dice niente.
    if (!mounted || (same && issues.isEmpty)) return;
    _report(
      issues,
      done: switch (choice) {
        BindTo(:final binding) => _t.w3Linked(
          _lowerFirst(bindingSentence(binding)),
          undoHint(l10n: _t),
        ),
        Unbind() => _t.w3Unlinked(undoHint(l10n: _t)),
      },
    );
  }

  /// [s] con la prima lettera minuscola, per metterlo dopo «:».
  static String _lowerFirst(String s) =>
      s.isEmpty ? s : '${s[0].toLowerCase()}${s.substring(1)}';

  // --- Rinomina: la postazione segue il suo sottoagente, se la persona
  // lo chiede (O7).

  /// Le offerte già dette, per postazione e rinomina: ognuna si annuncia
  /// una volta sola, all'arrivo (o entrando nella stanza).
  final Set<(String, AgentRename)> _saidOffers = {};

  /// Gli agenti con un compito ancora nella coda (in fila, al lavoro, in
  /// attesa della chat o di te): la loro postazione aspetta a seguirli.
  static Set<AgentRef> _busyIn(Map<AgentRef, AgentPresence> live) => {
    for (final MapEntry(:key, :value) in live.entries)
      if (switch (value.kind) {
        PresenceKind.queued ||
        PresenceKind.working ||
        PresenceKind.waitingForChat ||
        PresenceKind.needsYou => true,
        _ => false,
      })
        key,
  };

  /// Le offerte di adesso, rilette dalla squadra com'è: il sottoagente
  /// nuovo c'è, il vecchio non è tornato.
  List<RenameOffer> _offersNow() => renameOffers(
    ref.read(workspaceSceneProvider).scene.entities.values,
    ref.read(agentRenamesProvider),
    listings: ref.read(officeListingsProvider),
    busy: _busyIn(ref.read(officePresenceProvider)),
  );

  /// Annuncia le offerte nuove dopo il fotogramma: Orca non legge le
  /// regioni vive, e il banner da solo non si sentirebbe.
  void _noticeOffers(List<RenameOffer> offers) {
    final now = {for (final o in offers) (o.entityId, o.rename)};
    final fresh = [
      for (final o in offers)
        if (!_saidOffers.contains((o.entityId, o.rename))) o,
    ];
    _saidOffers
      ..retainAll(now)
      ..addAll(now);
    if (fresh.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _sayAside(
        '${fresh.map((o) => renameQuestion(o, l10n: _t)).join(' ')} ${_t.w3RenameChoiceAbove}',
      );
    });
  }

  /// «Sposta la postazione»: una modifica della persona sulla postazione
  /// com'è in quel momento — stesso corpo e scrivania, l'agente nuovo.
  /// Ctrl+Z la annulla. Prima si rilegge: un sottoagente nuovo cancellato
  /// nel frattempo, il vecchio tornato o un suo compito ancora in coda, e
  /// la postazione non si muove. Se non va, il banner resta e dice perché.
  Future<void> _followRename(RenameOffer offer) async {
    final now = _offersNow()
        .where((o) => o.entityId == offer.entityId && o.rename == offer.rename)
        .firstOrNull;
    if (now == null) {
      _say(_t.w3RenameStale(offer.rename.fromLabel), tone: RoomTone.problem);
      return;
    }
    if (!now.canFollow) {
      _say('${renameBlockedWords(now, l10n: _t)}.', tone: RoomTone.problem);
      return;
    }
    var moved = false;
    final issues = await _scene.editEntity(offer.entityId, (current) {
      final station = current.get<Workstation>();
      if (station == null || station.agent != offer.from) return null;
      moved = true;
      return SetComponent(
        current.id,
        Workstation(agent: offer.to, body: station.body, desk: station.desk),
      );
    }, reason: 'segue il rinomina');
    if (!mounted) return;
    if (issues.isNotEmpty) {
      _report(issues);
      return;
    }
    ref.read(agentRenamesProvider.notifier).dismiss(offer.rename);
    _focusAfterBanner(offer.entityId);
    _say(
      moved
          ? _t.w3StationNowOf(offer.rename.toName)
          : _t.w3StationNoLongerOf(offer.rename.fromLabel),
      tone: moved ? RoomTone.done : RoomTone.info,
    );
  }

  /// «No»: la postazione resta dov'è (orfana, con «Ricollega a…»).
  void _dismissRename(RenameOffer offer) {
    ref.read(agentRenamesProvider.notifier).dismiss(offer.rename);
    _focusAfterBanner(offer.entityId);
    _say(_t.w3StationStaysWith(offer.rename.fromLabel), tone: RoomTone.done);
  }

  // --- Il fuoco della striscia «Ufficio»: un banner che se ne va col
  // pulsante che aveva il fuoco non lascia la persona in cima alla pagina.

  final Map<String, FocusNode> _noFocus = {};
  final Map<String, FocusNode> _chipFocus = {};

  /// Le offerte e gli agenti dell'ultimo disegno, in ordine.
  List<RenameOffer> _shownOffers = const [];
  List<OfficeMember> _shownMembers = const [];

  FocusNode _noFocusOf(String id) =>
      _noFocus[id] ??= FocusNode(debugLabel: 'workspace3d.rename.no.$id');

  FocusNode _chipFocusOf(String id) =>
      _chipFocus[id] ??= FocusNode(debugLabel: 'workspace3d.office.$id');

  /// Dopo il fotogramma in cui il banner di [entityId] se n'è andato: il
  /// fuoco va al «No» del banner che ora sta al suo posto (o all'ultimo),
  /// e senza banner al gettone di quella postazione nella striscia (o al
  /// primo). Solo se il fuoco stava nella striscia o in nessun posto: chi
  /// scrive nella Scheda resta dov'è.
  void _focusAfterBanner(String entityId) {
    final before = [for (final o in _shownOffers) o.entityId];
    final at = before.indexOf(entityId);
    final current = FocusManager.instance.primaryFocus;
    final strip = _stripKey.currentContext;
    final inStrip =
        current == null ||
        current.context == null ||
        current is FocusScopeNode ||
        (strip != null && _isInside(current.context!, strip));
    if (!inStrip) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final offers = [for (final o in _shownOffers) o.entityId];
      FocusNode? target;
      if (offers.isNotEmpty) {
        final next = offers.firstWhere(
          (id) => before.indexOf(id) > at,
          orElse: () => offers.last,
        );
        target = _noFocus[next];
      } else {
        final members = [for (final m in _shownMembers) m.entityId];
        if (members.isNotEmpty) {
          target =
              _chipFocus[members.contains(entityId) ? entityId : members.first];
        }
      }
      if (target != null && target.context != null) target.requestFocus();
    });
  }

  /// Se [inner] sta dentro [outer].
  static bool _isInside(BuildContext inner, BuildContext outer) {
    if (identical(inner, outer)) return true;
    var inside = false;
    inner.visitAncestorElements((e) {
      if (identical(e, outer)) {
        inside = true;
        return false;
      }
      return true;
    });
    return inside;
  }

  /// Toglie i fuochi di banner e gettoni che non ci sono più, dopo il
  /// fotogramma: i loro pulsanti a quel punto sono già smontati.
  void _pruneFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final offers = {for (final o in _shownOffers) o.entityId};
      final members = {for (final m in _shownMembers) m.entityId};
      for (final (map, keep) in [(_noFocus, offers), (_chipFocus, members)]) {
        final gone = [
          for (final id in map.keys)
            if (!keep.contains(id)) id,
        ];
        for (final id in gone) {
          map.remove(id)!.dispose();
        }
      }
    });
  }

  /// «Ricollega a…»: una postazione orfana passa a un altro agente e
  /// tiene il suo corpo.
  Future<void> _relink(String id) async {
    final view = ref.read(workspaceSceneProvider);
    final e = view.scene.entities[id];
    if (e == null || e.get<Workstation>() == null) return;
    final was = _stationName(e);
    final pick = await showStationPicker(
      context,
      title: context.l10n.w3RelinkStation(roomName(was)),
      note: relinkNote(roomName(was), l10n: context.l10n),
      placed: _placed(view),
    );
    if (pick == null || !mounted) return;
    final issues = await _scene.editEntity(id, (current) {
      final now = current.get<Workstation>();
      if (now == null) return null;
      return SetComponent(
        current.id,
        Workstation(agent: pick.ref, body: now.body, desk: now.desk),
      );
    }, reason: 'ricollegata');
    _report(issues, done: relinkedWords(pick.name, was, l10n: _t));
  }

  Future<void> _import() async {
    final PickedModel? picked;
    try {
      picked = await ref.read(workspaceModelPickerProvider)();
    } on AssetFormatException catch (e) {
      _say(e.message, tone: RoomTone.problem);
      return;
    } catch (e) {
      _say(fileUnreadableWords(e, l10n: _t), tone: RoomTone.problem);
      return;
    }
    if (picked == null || !mounted) return;
    _say(_t.w3Importing(picked.name));
    final issues = await _scene.importModel(picked.bytes, picked.name);
    _report(issues, done: _t.w3ImportedPlaced(picked.name));
    if (issues.isEmpty) _selectNewest();
  }

  /// «Rinomina…» (F2): il nome nuovo è un `RenameEntity`, una modifica
  /// sola (Ctrl+Z la annulla) che cambia solo il nome: un oggetto di uno
  /// strato dell'agente resta suo, e spegnere lo strato lo toglie. Una
  /// postazione non si rinomina: il suo nome è quello dell'agente.
  Future<void> _rename(String id) async {
    final e = ref.read(workspaceSceneProvider).scene.entities[id];
    if (e == null) return;
    if (e.get<Workstation>() != null) {
      _say(_t.w3StationNameIsAgent);
      return;
    }
    final name = await showRenameDialog(context, current: _shownName(e));
    if (name == null || !mounted) return;
    var same = false;
    final issues = await _scene.editEntity(id, (cur) {
      if (cur.name == name) {
        same = true;
        return null;
      }
      return RenameEntity(cur.id, name);
    }, reason: 'rinominato');
    if (!mounted) return;
    _report(issues, done: same ? null : renamedWords(name, l10n: context.l10n));
  }

  /// «Duplica» (Ctrl+D): una copia con gli stessi componenti, accanto
  /// all'originale (parte dalla sua posizione, il primo posto libero la
  /// mette vicino), numerata come le aggiunte, e scelta. I limiti della
  /// stanza li dice il validatore. Una postazione non si duplica.
  Future<void> _duplicate(String id) async {
    final e = ref.read(workspaceSceneProvider).scene.entities[id];
    if (e == null) return;
    if (e.get<Workstation>() != null) {
      _say(_t.w3StationNoDuplicate);
      return;
    }
    final from = _shownName(e);
    final issues = await _scene.addEntity(
      SceneEntity(
        id: copyBaseOf(e.id),
        name: copyNameOf(e),
        components: e.components.values,
      ),
      reason: 'copia di «$from»',
    );
    if (!mounted) return;
    final op = _scene.lastUserOp;
    if (issues.isNotEmpty || op is! AddEntity) {
      _report(issues);
      return;
    }
    _closeCard();
    _select(op.entityId);
    _report(const [], done: _t.w3CopyPlaced(from, _shownName(op.entity)));
  }

  /// «Colore…»: il pannello dei colori con la luce propria. Una scelta è
  /// un `SetComponent(Finish)` solo, Ctrl+Z la annulla; lo stesso colore
  /// non è una modifica. Una postazione si veste da «Corpo…».
  Future<void> _recolor(String id) async {
    final e = ref.read(workspaceSceneProvider).scene.entities[id];
    if (e == null) return;
    if (e.get<Workstation>() != null) {
      _say(_t.w3StationColorRefused);
      return;
    }
    final name = _shownName(e);
    final chosen = await showColorChooser(
      context,
      name: name,
      current: e.get<Finish>() ?? const Finish(),
    );
    if (chosen == null || !mounted) return;
    var same = false;
    final issues = await _scene.editEntity(id, (cur) {
      if ((cur.get<Finish>() ?? const Finish()) == chosen) {
        same = true;
        return null;
      }
      return SetComponent(cur.id, chosen);
    }, reason: 'colore');
    if (!mounted) return;
    _report(
      issues,
      done: same
          ? null
          : _t.w3ColorOfDone(
              roomName(name),
              finishWords(chosen, l10n: _t),
              undoHint(l10n: _t),
            ),
    );
  }

  /// «Scritta…»: una scritta sopra l'oggetto (`Label3d`), o «Togli la
  /// scritta». Una modifica sola, Ctrl+Z la annulla. Una postazione non
  /// prende scritte: il suo nome è quello dell'agente.
  Future<void> _label(String id) async {
    final e = ref.read(workspaceSceneProvider).scene.entities[id];
    if (e == null) return;
    if (e.get<Workstation>() != null) {
      _say(_t.w3StationNoLabel);
      return;
    }
    final name = _shownName(e);
    final choice = await showLabelEditor(
      context,
      name: name,
      current: e.get<Label3d>()?.text,
    );
    if (choice == null || !mounted) return;
    var same = false;
    final issues = await _scene.editEntity(id, (cur) {
      final now = cur.get<Label3d>();
      switch (choice) {
        case WriteLabel(:final text):
          if (now?.text == text) {
            same = true;
            return null;
          }
          return SetComponent(cur.id, Label3d(text));
        case EraseLabel():
          if (now == null) {
            same = true;
            return null;
          }
          return RemoveComponent(cur.id, Label3d.kindName);
      }
    }, reason: 'scritta');
    if (!mounted) return;
    _report(
      issues,
      done: same
          ? null
          : switch (choice) {
              WriteLabel(:final text) => labelWrittenWords(
                name,
                text,
                l10n: context.l10n,
              ),
              EraseLabel() => labelRemovedWords(name, l10n: context.l10n),
            },
    );
  }

  // --- Lotti: più oggetti in un passo, annullati in un passo.

  /// Gli oggetti scelti insieme che ci sono ancora nella stanza, in
  /// ordine di id.
  List<SceneEntity> _pickedNow() {
    final scene = ref.read(workspaceSceneProvider).scene;
    return [for (final id in _picked.toList()..sort()) ?scene.entities[id]];
  }

  /// Maiusc+tocco su [id]: entra nella scelta, o ne esce. Con due o più
  /// la barra è quella del gruppo; con uno torna la barra solita. Una
  /// postazione non entra: si sposta una per volta.
  void _togglePick(String id) {
    final view = ref.read(workspaceSceneProvider);
    if (view.readOnly) return;
    final e = view.scene.entities[id];
    if (e == null) return;
    if (e.get<Workstation>() != null) {
      _say(_t.w3StationsOneAtATime, tone: RoomTone.problem);
      return;
    }
    final next = {..._picked};
    // Il primo Maiusc+tocco tiene l'oggetto già scelto, se non è una
    // postazione.
    final sel = _selected;
    if (next.isEmpty && sel != null && sel != id) {
      if (view.scene.entities[sel]?.get<Workstation>() == null) next.add(sel);
    }
    if (!next.remove(id)) next.add(id);
    _closeCard();
    if (next.length < 2) {
      _select(next.singleOrNull);
      _clearStatus();
      return;
    }
    _select(null);
    setState(() => _picked = next);
    final said = _groupWords(next.length);
    _say(said);
    _pickSaid = said;
  }

  /// Cosa dice la stanza quando [n] oggetti sono scelti insieme.
  String _groupWords(int n) => _t.w3GroupPicked(n);

  /// Le caselle dell'Elenco, in diretta: [ids] è la scelta intera. Con due
  /// o più la barra è quella del gruppo; con uno la barra solita; con
  /// nessuno niente di scelto. Le parole le dice l'Elenco, a Orca.
  void _pickFromList(Set<String> ids) {
    if (!mounted) return;
    final view = ref.read(workspaceSceneProvider);
    if (view.readOnly) return;
    final keep = {
      for (final id in ids)
        if (view.scene.entities[id] case final e?
            when e.get<Workstation>() == null)
          id,
    };
    _closeCard();
    if (keep.length < 2) {
      _select(keep.singleOrNull);
      return;
    }
    _select(null);
    setState(() => _picked = keep);
  }

  /// Chiuso l'Elenco dopo una scelta con le caselle: sotto la stanza cosa
  /// è scelto adesso, e cosa farne.
  void _sayPicked() {
    final n = _picked.length;
    if (n >= 2) {
      final said = _groupWords(n);
      _say(said);
      _pickSaid = said;
      return;
    }
    final id = _selected;
    final e = id == null
        ? null
        : ref.read(workspaceSceneProvider).scene.entities[id];
    if (id == null || e == null) {
      _say(_t.w3NothingPicked);
      return;
    }
    final said = _t.w3Picked(_shownName(e));
    _say(said);
    _selectSaid = (id: id, text: said);
  }

  /// «Duplica (N)» (o Ctrl+D con più oggetti scelti): una copia di
  /// ognuno, con gli stessi pezzi e le stesse distanze fra loro, spostate
  /// tutte insieme nel primo posto dove ci stanno tutte ([groupSpot]). Un
  /// lotto solo: Ctrl+Z le toglie tutte. Le copie diventano la scelta.
  Future<void> _duplicatePicked() async {
    final view = ref.read(workspaceSceneProvider);
    if (view.readOnly) return;
    final originals = [
      for (final e in _pickedNow())
        if (e.get<Workstation>() == null) e,
    ];
    if (originals.length < 2) return;
    final n = originals.length;
    final copies = [
      for (final e in originals)
        SceneEntity(
          id: copyBaseOf(e.id),
          name: copyNameOf(e),
          components: e.components.values,
        ),
    ];
    final starts = [
      for (final e in originals)
        e.get<Placement>() ?? defaultPlacementFor(e, view.assetShapes),
    ];
    final batch = _scene.beginBatch('Duplica $n oggetti');
    final delta = groupSpot(
      starts,
      (d) => _scene.checkStaged(batch, copies, delta: d).isEmpty,
    );
    if (delta == null) {
      // Un limite superato prima del posto: spostare non lo risolve.
      final why = _scene.checkStaged(batch, copies);
      final over = [
        for (final i in why)
          if (i.budget != null) i,
      ];
      _report(
        over.isNotEmpty ? over : [SceneIssue(null, _t.w3NoRoomForCopies(n))],
      );
      return;
    }
    for (final c in copies) {
      final issues = _scene.stage(batch, c, delta: delta);
      if (issues.isNotEmpty) {
        _report(issues);
        return;
      }
    }
    final added = [
      for (final o in batch.ops)
        if (o is AddEntity) o.entityId,
    ];
    final issues = await _scene.commitBatch(
      batch,
      reason: 'copia di $n oggetti',
    );
    if (!mounted) return;
    if (issues.isNotEmpty) {
      _report(issues);
      return;
    }
    _closeCard();
    _select(null);
    setState(() => _picked = added.toSet());
    _report(const [], done: _t.w3CopiedN(n).withKeys);
  }

  /// «Svuota la stanza…» dall'Elenco: chiede, poi toglie in un lotto ogni
  /// oggetto che non è una postazione (né bloccato). Ctrl+Z li rimette.
  Future<void> _clearRoom() async {
    final before = clearableIn(
      ref.read(workspaceSceneProvider).scene.entities.values,
    );
    if (before.isEmpty) return;
    final ok = await confirmClearRoom(context, before.length);
    if (!mounted) return;
    if (!ok) {
      _say(_t.w3RoomStays);
      return;
    }
    // La stanza di adesso, non quella di quando si è chiesto.
    final gone = clearableIn(
      ref.read(workspaceSceneProvider).scene.entities.values,
    );
    final batch = _scene.beginBatch('Svuota la stanza');
    for (final e in gone) {
      _scene.stageOp(batch, RemoveEntity(e.id));
    }
    final issues = await _scene.commitBatch(batch, reason: 'svuota la stanza');
    if (!mounted) return;
    if (issues.isEmpty) _select(null);
    _report(issues, done: _t.w3ClearedN(gone.length).withKeys);
  }

  /// «Disponi l'ufficio…»: si sceglie un progetto (o arriva già scelto,
  /// [given], da «Tutta la squadra» del Catalogo), se ne legge la squadra,
  /// e il generalista e i sottoagenti che si possono mettere (al più fino
  /// al tetto delle postazioni) vanno in un lotto, attorno al Core
  /// ([officeSeats]). Prima l'anteprima, in fantasma, e la domanda: niente
  /// si scrive senza «Metti le postazioni».
  Future<void> _arrangeOffice({ProjectPick? given}) async {
    if (ref.read(workspaceSceneProvider).readOnly) return;
    if (_arranging != null) _cancelArrange(quiet: true);
    if (_sharing != null) _cancelShare(quiet: true);
    final project = given ?? await showProjectPicker(context);
    if (project == null || !mounted) return;
    final ProjectAgentListing listing;
    try {
      listing = await ref.read(projectAgentsProvider(project.path).future);
    } catch (e) {
      if (mounted) {
        _say(
          subagentsUnreadableWords(project.name, e, l10n: context.l10n),
          tone: RoomTone.problem,
        );
      }
      return;
    }
    if (!mounted) return;
    if (!listing.projectExists) {
      _say(_t.w3ProjectFolderOfGone(project.name), tone: RoomTone.problem);
      return;
    }
    final view = ref.read(workspaceSceneProvider);
    final offers = stationOffers(project.path, listing, placed: _placed(view));
    final free = [
      for (final o in offers)
        if (o.canPlace) o,
    ];
    const budgets = SceneBudgets();
    final room = math.max(0, budgets.workstations - workstationsIn(view.scene));
    final chosen = free.take(room).toList();
    final seats = officeSeats(chosen.length);
    final batch = _scene.beginBatch('Disponi l\'ufficio di «${project.name}»');
    var noSpot = 0;
    for (final (i, o) in chosen.indexed) {
      final agent = o.ref!;
      final issues = _scene.stage(
        batch,
        SceneEntity(
          id: 'postazione',
          name: agent.kind == AgentRefKind.generalist
              ? 'Generalista di ${project.name}'
              : o.title,
          components: [
            seats[i],
            Workstation(agent: agent, body: BodySpec.forAgent(agent)),
          ],
        ),
      );
      if (issues.isNotEmpty) noSpot++;
    }
    final ghosts = _scene.previewOf(batch);
    final left = arrangeLeftWords(
      seated: offers.where((o) => o.state == OfferState.placed).length,
      unreadable: offers.where((o) => o.state == OfferState.unreadable).length,
      overCap: free.length - chosen.length,
      noSpot: noSpot,
      l10n: context.l10n,
    );
    if (ghosts.isEmpty) {
      _say(
        '${_t.w3NoStationsFor(project.name)}'
        '${left == null ? '' : ' $left'}',
        tone: RoomTone.problem,
      );
      return;
    }
    _closeCard();
    _select(null);
    setState(
      () => _arranging = (
        batch: batch,
        project: project.name,
        ghosts: ghosts,
        left: left,
      ),
    );
    // La domanda è già nella barra: a Orca si dice, sotto la stanza no.
    _clearStatus();
    _announceOnly(
      '${arrangeQuestion(ghosts.length, project.name, l10n: context.l10n)} '
      '${arrangeSeenWords(ghosts.length, l10n: context.l10n)}${left == null ? '' : ' $left'} '
      '${context.l10n.rgDecisionKeys}',
    );
    _placeBarAfterFrame();
  }

  /// «Metti le postazioni»: il lotto dell'anteprima, scritto. Una volta
  /// sola: l'anteprima se ne va prima di scrivere, e un secondo Invio non
  /// trova più niente da confermare.
  Future<void> _confirmArrange() async {
    final a = _arranging;
    if (a == null) return;
    _focusRoomFromBar();
    setState(() {
      _arranging = null;
      _barOnTop = false;
    });
    final issues = await _scene.commitBatch(
      a.batch,
      reason: 'disponi l\'ufficio',
    );
    if (!mounted) return;
    final n = a.ghosts.length;
    _report(issues, done: _t.w3StationsPlacedFor(a.project, n).withKeys);
  }

  /// «Annulla» (o Esc): l'anteprima se ne va, niente scritto.
  void _cancelArrange({bool quiet = false}) {
    if (_arranging == null) return;
    _focusRoomFromBar();
    setState(() {
      _arranging = null;
      _barOnTop = false;
    });
    if (!quiet) _say(_t.w3NothingPlacedOffice);
  }

  /// Gli oggetti da disegnare più i fantasmi dell'anteprima: la stessa
  /// lista finché niente cambia.
  ({List<SceneEntity> shown, List<SceneEntity>? ghosts, List<SceneEntity> all})?
  _frameMemo;

  List<SceneEntity> _frameEntities(WorkspaceSceneView view) {
    final shown = _shownEntities(view);
    final ghosts = _ghosts;
    final memo = _frameMemo;
    if (memo != null &&
        identical(memo.shown, shown) &&
        identical(memo.ghosts, ghosts)) {
      return memo.all;
    }
    final all = ghosts == null ? shown : [...shown, ...ghosts];
    _frameMemo = (shown: shown, ghosts: ghosts, all: all);
    return all;
  }

  /// I modelli da disegnare: quelli della stanza più, durante l'anteprima
  /// di una creazione, quelli del suo file (non ancora nella libreria). La
  /// stessa mappa finché niente cambia: il fotogramma la confronta per
  /// identità.
  ({
    Map<String, GlbModel> room,
    SharePreview? share,
    Map<String, GlbModel> all,
  })?
  _modelsMemo;

  Map<String, GlbModel> _frameModels(WorkspaceSceneView view) {
    final share = _sharing;
    if (share == null || share.models.isEmpty) return view.models;
    final memo = _modelsMemo;
    if (memo != null &&
        identical(memo.room, view.models) &&
        identical(memo.share, share)) {
      return memo.all;
    }
    final all = Map<String, GlbModel>.unmodifiable({
      ...view.models,
      for (final m in share.models.entries) m.key: m.value.model,
    });
    _modelsMemo = (room: view.models, share: share, all: all);
    return all;
  }

  /// Il nome che la stanza ha dato all'oggetto appena aggiunto (numerato
  /// se ce n'era già uno uguale: «Cubo 2»), come lo dicono l'intestazione e
  /// Duplica; [fallback] se non si trova.
  String _newestName(String fallback) {
    final op = _scene.lastUserOp;
    final e = op is AddEntity
        ? ref.read(workspaceSceneProvider).scene.entities[op.entityId]
        : null;
    return e == null ? fallback : _shownName(e);
  }

  /// Sceglie l'oggetto appena aggiunto dalla persona.
  void _selectNewest() {
    if (!mounted) return;
    final op = _scene.lastUserOp;
    if (op is AddEntity) _select(op.entityId);
  }

  Future<void> _openList() async {
    final view = ref.read(workspaceSceneProvider);
    // Per nome, come li vede la persona (una postazione col nome del suo
    // agente); a parità di nome, per id.
    final shown = {
      for (final e in view.scene.entities.values)
        if (e.id != 'core') e.id: _shownName(e).toLowerCase(),
    };
    final entities =
        view.scene.entities.values.where((e) => e.id != 'core').toList()
          ..sort((a, b) {
            final c = shown[a.id]!.compareTo(shown[b.id]!);
            return c != 0 ? c : a.id.compareTo(b.id);
          });
    // La scelta di più oggetti cambia in diretta, con l'Elenco aperto;
    // una postazione non ne fa parte (si sposta una per volta).
    final sel = _selected;
    var changed = false;
    final pick = await showEntityList(
      context,
      entities: entities,
      readOnly: view.readOnlyReason,
      picked: {
        ..._picked,
        if (_picked.isEmpty &&
            sel != null &&
            view.scene.entities[sel]?.get<Workstation>() == null)
          sel,
      },
      onPicked: (ids) {
        changed = true;
        _pickFromList(ids);
      },
    );
    if (!mounted) return;
    if (pick == null) {
      if (changed) _sayPicked();
      return;
    }
    switch (pick.action) {
      case ListAction.catalog:
        await _openCatalog();
        return;
      case ListAction.card:
        _openCard(pick.id);
        return;
      case ListAction.clear:
        await _clearRoom();
        return;
      case ListAction.select:
        break;
    }
    _closeCard();
    _select(pick.id);
    final e = view.scene.entities[pick.id];
    final said = _t.w3Picked(e == null ? pick.id : _shownName(e));
    _say(said);
    _selectSaid = (id: pick.id, text: said);
  }

  // --- Puntatore: toccare sceglie, trascinare l'oggetto scelto lo sposta.

  /// Il raggio sotto [at], con la camera che si vede sullo schermo.
  Ray _rayAt(Offset at, Size size) =>
      _view.value.rayAt(at.dx, at.dy, size.width, size.height);

  /// Ciò che si vede sotto il dito: un mobile nascosto dal suo valore vivo
  /// non si tocca, e uno abbassato si tocca solo dov'è disegnato.
  String? _pick(Offset at, Size size) {
    final view = ref.read(workspaceSceneProvider);
    final looks = ref.read(bindingLooksProvider).byEntity;
    return pickEntity(
      _rayAt(at, size),
      view.drawable,
      (e) => liveBoxOf(aabbOf(e, assets: view.assetShapes), looks[e.id]),
    );
  }

  /// Un tocco (mai un trascinamento): su una postazione apre la Scheda
  /// del suo agente, salvo che sia già scelta per spostarla; altrove
  /// sceglie, e chiude la Scheda.
  void _onTapUp(TapUpDetails d, Size size) {
    if (_overStrip(d.globalPosition)) return;
    final id = _pick(d.localPosition, size);
    // Maiusc+tocco aggiunge l'oggetto alla scelta, o lo toglie.
    if (id != null && HardwareKeyboard.instance.isShiftPressed) {
      _togglePick(id);
      return;
    }
    final hit = id == null
        ? null
        : ref.read(workspaceSceneProvider).scene.entities[id];
    if (id != null && id != _selected && hit?.get<Workstation>() != null) {
      _openCard(id);
      return;
    }
    _closeCard();
    _select(id);
    _clearStatus();
  }

  /// La barra d'anteprima di adesso («Disponi l'ufficio», una creazione),
  /// per misurare se copre i fantasmi.
  final _barKey = GlobalKey();

  /// La barra d'anteprima sta in cima alla stanza: in fondo avrebbe
  /// coperto i fantasmi che chiede di guardare. Si decide una volta,
  /// quando l'anteprima compare (*Scelta di Claude su delega
  /// (2026-11-13)*: la camera non si muove da sola sotto le mani della
  /// persona; si sposta la barra).
  bool _barOnTop = false;

  /// Dopo il primo fotogramma dell'anteprima: se un fantasma, visto dalla
  /// camera di adesso, cade sotto la barra, la barra sale in cima.
  void _placeBarAfterFrame() {
    if (_barOnTop) setState(() => _barOnTop = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ghosts = _ghosts;
      final stack = _roomStackKey.currentContext?.findRenderObject();
      final bar = _barKey.currentContext?.findRenderObject();
      if (!mounted ||
          ghosts == null ||
          stack is! RenderBox ||
          !stack.hasSize ||
          bar is! RenderBox ||
          !bar.attached ||
          !bar.hasSize) {
        return;
      }
      final rect = bar.localToGlobal(Offset.zero, ancestor: stack) & bar.size;
      final camera = _view.value;
      final points = [
        for (final g in ghosts)
          if (g.get<Placement>() case final p?) ...[
            _onScreen(camera, p.pos, stack.size),
            // Anche la cima: una scrivania o un busto, non solo il piede.
            _onScreen(camera, p.pos + const Vec3(0, 1.2, 0), stack.size),
          ],
      ];
      if (barCoversGhosts(rect, points)) setState(() => _barOnTop = true);
    });
  }

  /// La striscia «Ufficio», per riconoscere i gesti che le cadono sopra.
  final _stripKey = GlobalKey();

  /// La pila della stanza, per misurare dove comincia la striscia.
  final _roomStackKey = GlobalKey();

  /// Lo spazio sotto la Scheda, misurato: dalla cima della striscia
  /// «Ufficio» (banner dei rinomina compresi) al fondo, più 8 px. Null
  /// finché non si è misurato, o senza striscia.
  double? _cardBottom;

  /// Misura dove comincia la striscia (dopo il fotogramma) e sposta il
  /// fondo della Scheda solo se è cambiato.
  void _measureCard() {
    if (!mounted || _card == null) return;
    final stack = _roomStackKey.currentContext?.findRenderObject();
    final strip = _stripKey.currentContext?.findRenderObject();
    double? next;
    if (stack is RenderBox &&
        stack.hasSize &&
        strip is RenderBox &&
        strip.attached &&
        strip.hasSize) {
      final top = strip.localToGlobal(Offset.zero, ancestor: stack).dy;
      next = math.max(80.0, stack.size.height - top + 8);
    }
    final was = _cardBottom;
    if (next == was) return;
    if (next != null && was != null && (next - was).abs() < 0.5) return;
    setState(() => _cardBottom = next);
  }

  /// Un trascinamento cominciato sulla striscia: non è della stanza.
  bool _panOnStrip = false;

  /// Se [global] cade sulla striscia «Ufficio»: sta sopra la stanza, e un
  /// gesto lì non è della stanza (né la camera né la scelta).
  bool _overStrip(Offset global) {
    final box = _stripKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    return (box.localToGlobal(Offset.zero) & box.size).contains(global);
  }

  void _onPanStart(DragStartDetails d, Size size) {
    _panOnStrip = _overStrip(d.globalPosition);
    if (_panOnStrip) return;
    _dragGen++;
    _dragging = _selected != null && _pick(d.localPosition, size) == _selected;
    _dragTo.value = null;
  }

  void _onPanUpdate(DragUpdateDetails d, Size size) {
    if (_panOnStrip) return;
    if (!_dragging) {
      _move(_camera.orbit(-d.delta.dx * _dragYaw, d.delta.dy * _dragPitch));
      return;
    }
    final e = _selectedIn(ref.read(workspaceSceneProvider));
    if (e == null) return;
    final place = e.get<Placement>() ?? const Placement();
    final ray = _rayAt(d.localPosition, size);
    final Placement to;
    if (e.get<WallPanel>() case final panel?) {
      // Un pannello scorre sulla sua parete, in largo e in alto.
      final hit = hitWall(ray.origin, ray.dir, wallOfRot(place.rotY));
      if (hit == null) return;
      to = hugWall(
        Placement(
          pos: Vec3(snap(hit.x), snap(hit.y), snap(hit.z)),
          rotY: place.rotY,
          scale: place.scale,
        ),
        panel,
      );
    } else {
      final hit = hitPlaneY(ray, place.pos.y);
      if (hit == null) return;
      to = Placement(
        pos: Vec3(snap(hit.x), place.pos.y, snap(hit.z)),
        rotY: place.rotY,
        scale: place.scale,
      );
    }
    // Solo quando cambia la cella: il controllo e il disegno di prima
    // valgono finché si resta lì.
    if (to.pos == _dragTo.value?.pos) return;
    _invalidDrag = _scene.check(SetComponent(e.id, to)).isNotEmpty;
    _dragTo.value = to;
  }

  Future<void> _onPanEnd() async {
    if (_panOnStrip) {
      _panOnStrip = false;
      return;
    }
    final to = _dragTo.value;
    final id = _selected;
    final gen = _dragGen;
    _dragging = false;
    if (to == null || id == null) return;
    final issues = await _scene.editEntity(
      id,
      (e) => SetComponent(e.id, to),
      reason: 'trascinato',
    );
    if (!mounted) return;
    // Solo se nel frattempo non è cominciato un altro gesto.
    if (gen == _dragGen) _dragTo.value = null;
    _report(
      issues.isEmpty
          ? issues
          : [SceneIssue(null, _t.w3MovedBack('${issues.first}'))],
      done: _t.w3Moved,
    );
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    // Chi scrive nella Scheda scrive: «c», «+» o Ctrl+Z restano del campo,
    // non della stanza.
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null &&
        focused.findAncestorWidgetOfExactType<EditableText>() != null) {
      return KeyEventResult.ignored;
    }
    // Con «Tutte le stanze» aperta la stanza sotto non sente i tasti; Tab
    // e Invio restano dei suoi pulsanti, Esc la chiude ([_onEscape]).
    if (_overview) {
      final own =
          event.logicalKey == LogicalKeyboardKey.tab ||
          event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.space ||
          event.logicalKey == LogicalKeyboardKey.escape;
      return own ? KeyEventResult.ignored : KeyEventResult.handled;
    }
    final keys = HardwareKeyboard.instance;
    // Ctrl+Z annulla; Ctrl+Maiusc+Z (rifare) non c'è ancora, e non deve
    // annullare un'altra volta.
    if (primaryPressed() &&
        !keys.isShiftPressed &&
        event.logicalKey == LogicalKeyboardKey.keyZ) {
      unawaited(_undo());
      return KeyEventResult.handled;
    }
    // Ctrl+D con più oggetti scelti li duplica tutti insieme.
    if (_pickedNow().length >= 2 &&
        primaryPressed() &&
        !keys.isShiftPressed &&
        !keys.isAltPressed &&
        event.logicalKey == LogicalKeyboardKey.keyD) {
      if (event is KeyDownEvent) unawaited(_duplicatePicked());
      return KeyEventResult.handled;
    }
    // Ctrl+D duplica l'oggetto scelto (una volta per pressione: tenuto
    // giù non riempie la stanza).
    if (_selected case final id?
        when primaryPressed() &&
            !keys.isShiftPressed &&
            !keys.isAltPressed &&
            event.logicalKey == LogicalKeyboardKey.keyD) {
      if (event is KeyDownEvent) unawaited(_duplicate(id));
      return KeyEventResult.handled;
    }
    // Con il fuoco su una barra d'anteprima o su un banner dei rinomina le
    // cifre, le lettere e le frecce sono loro (Invio preme il pulsante, le
    // frecce muovono il fuoco): la camera non si muove sotto una domanda.
    if (focused != null &&
        (focused.findAncestorWidgetOfExactType<RoomDecisionBar>() != null ||
            focused.findAncestorWidgetOfExactType<OfficeRenameBanner>() !=
                null)) {
      return KeyEventResult.ignored;
    }
    // Con Ctrl, Alt o Super i tasti non sono della stanza: Ctrl+C non
    // cambia colore, Ctrl+R non ruota, Alt+Canc non toglie niente.
    final plain =
        !keys.isControlPressed && !keys.isAltPressed && !keys.isMetaPressed;
    // 1 Ingresso, 2 Dall'alto, 3 Core, 4 la postazione successiva: solo
    // da sole (Maiusc+2 è una virgoletta, Ctrl+2 di qualcun altro). Anche
    // con la Scheda aperta, che si prende il fuoco: le cifre che scelgono
    // un'opzione le ferma prima il modulo delle domande, col fuoco dentro
    // (`InteractionQuestionsForm`), e un campo di testo è escluso sopra.
    // Prima bastava una Scheda aperta per spegnerle, mentre il piede della
    // stanza e Orca continuavano a prometterle.
    if (_viewDigit(event.logicalKey) case final digit?) {
      if (!plain || keys.isShiftPressed) {
        return KeyEventResult.ignored;
      }
      // Tenuto giù non gira le postazioni a raffica.
      if (event is KeyDownEvent) {
        switch (digit) {
          case 1:
            _showView(RoomView.entrance);
          case 2:
            _showView(RoomView.overhead);
          case 3:
            _showView(RoomView.core);
          default:
            _nextStation();
        }
      }
      return KeyEventResult.handled;
    }
    if (_selected case final id?
        when plain && event.logicalKey == LogicalKeyboardKey.f2) {
      if (event is KeyDownEvent) unawaited(_rename(id));
      return KeyEventResult.handled;
    }
    if (_selected != null && plain) {
      final shift = keys.isShiftPressed;
      final edit = switch (event.logicalKey) {
        LogicalKeyboardKey.arrowLeft when shift => RoomEdit.left,
        LogicalKeyboardKey.arrowRight when shift => RoomEdit.right,
        LogicalKeyboardKey.arrowUp when shift => RoomEdit.back,
        LogicalKeyboardKey.arrowDown when shift => RoomEdit.forward,
        LogicalKeyboardKey.pageUp => RoomEdit.raise,
        LogicalKeyboardKey.pageDown => RoomEdit.lower,
        LogicalKeyboardKey.keyR =>
          shift ? RoomEdit.rotateLeft : RoomEdit.rotateRight,
        LogicalKeyboardKey.keyC => RoomEdit.color,
        LogicalKeyboardKey.delete => RoomEdit.remove,
        _ => null,
      };
      if (edit != null) {
        unawaited(_edit(edit));
        return KeyEventResult.handled;
      }
    }
    final next = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => _camera.orbit(-_keyStep, 0),
      LogicalKeyboardKey.arrowRight => _camera.orbit(_keyStep, 0),
      LogicalKeyboardKey.arrowUp => _camera.orbit(0, _keyStep),
      LogicalKeyboardKey.arrowDown => _camera.orbit(0, -_keyStep),
      LogicalKeyboardKey.equal ||
      LogicalKeyboardKey.add ||
      LogicalKeyboardKey.numpadAdd => _camera.zoom(0.9),
      LogicalKeyboardKey.minus ||
      LogicalKeyboardKey.numpadSubtract => _camera.zoom(1.1),
      LogicalKeyboardKey.home => OrbitCamera.home,
      _ => null,
    };
    if (next == null) return KeyEventResult.ignored;
    _move(next);
    return KeyEventResult.handled;
  }

  /// Toccare il Core apre la conversazione, come sulla plancia. L'overlay
  /// della chat lo apre la shell sotto questa pagina: prima si torna lì
  /// (chiedendo alle pagine che hanno qualcosa da perdere), poi si chiede.
  Future<void> _openChat() async {
    final request = ref.read(chatOverlayRequestProvider.notifier);
    if (await NavigationService().goHome(context)) request.state++;
  }

  /// La barra dell'oggetto scelto; per una postazione col corpo al posto
  /// del colore e, se il suo agente manca, il perché e cosa farne.
  Widget _editBar(SceneEntity selected) {
    if (selected.get<Workstation>() == null) {
      final binding = selected.get<DataBinding>();
      // Un arredo tiene i colori delle sue forme: niente «Colore…».
      final furniture = selected.get<Furniture>() != null;
      return EditBar(
        name: selected.name.isEmpty ? selected.id : selected.name,
        onEdit: (e) => unawaited(_edit(e)),
        onDone: () => _select(null),
        hidden: furniture ? const {RoomEdit.color} : const <RoomEdit>{},
        onBind: () => unawaited(_bind(selected.id)),
        bound: binding == null ? null : bindingShort(binding),
        boundWords: binding == null ? null : bindingSentence(binding),
        onRename: () => unawaited(_rename(selected.id)),
        onDuplicate: () => unawaited(_duplicate(selected.id)),
        onColor: furniture ? null : () => unawaited(_recolor(selected.id)),
        onLabel: () => unawaited(_label(selected.id)),
        onSave: () => unawaited(_saveToCatalog(selected.id)),
      );
    }
    final seat = _seatOf(selected.id);
    final trouble = seat != null && seat.state != SeatState.seated;
    return EditBar(
      name: _stationName(selected),
      onEdit: (e) => unawaited(_edit(e)),
      onDone: () => _select(null),
      hidden: const {RoomEdit.color},
      onBody: () => unawaited(_editBody(selected.id)),
      onAvatar: () => unawaited(_toggleAvatar(selected.id)),
      hasAvatar: selected.get<Workstation>()?.body.avatar != null,
      onCard: seat?.state == SeatState.seated
          ? () => _openCard(selected.id)
          : null,
      problem: trouble ? seatWords(seat) : null,
      onRelink: seat?.state == SeatState.orphan
          ? () => unawaited(_relink(selected.id))
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    assert(() {
      RoomCounters.screenBuilds++;
      return true;
    }());
    // Senza chi la guarda la salute della macchina non si aggiorna, e con
    // lei i vitali del Core: sulla plancia la tiene viva JarvisDashboard.
    ref.watch(systemHealthWatchProvider);
    final presence = ref.watch(jarvisPresenceProvider);
    final powerSave = ref.watch(
      extendedSettingsProvider.select((s) => s.powerSaveEnabled),
    );
    final quality = ref.watch(roomQualityProvider);
    final glow = CoreTile.moodColor(presence.mood);
    final view = ref.watch(workspaceSceneProvider);
    // Gli avvisi di «Il mio catalogo» stanno con quelli della stanza.
    final catalogNotices = ref.watch(
      personalCatalogProvider.select((c) => c.notices),
    );
    // Chi siede alle postazioni: legge i sottoagenti dei soli progetti
    // che ne hanno una.
    final seats = ref.watch(officeRosterProvider);
    final live = ref.watch(officePresenceProvider);
    ref.listen(officePresenceProvider, _announce);
    // I mobili collegati ai valori vivi: già ridotti a secchi, e solo ciò
    // che si disegna (livello; le parole solo delle scritte), così la
    // stanza si ricostruisce solo quando cambia qualcosa sullo schermo,
    // mai a ogni misura né a ogni parola dell'Elenco.
    final looks = ref.watch(bindingLooksProvider.select((l) => l.drawn));
    // I sottoagenti rinominati dal pannello: la postazione può seguirli,
    // finché la squadra dice che il rinomina vale ancora.
    final offers = renameOffers(
      view.scene.entities.values,
      ref.watch(agentRenamesProvider),
      listings: ref.watch(officeListingsProvider),
      busy: _busyIn(live),
    );
    _noticeOffers(offers);
    final members = _membersOf(view, seats, live);
    _shownOffers = offers;
    _shownMembers = members;
    _pruneFocus();

    // I tasti della camera stanno SOPRA PageEscapeScope: lo scope si prende
    // il fuoco per Esc, e gli eventi che non usa (frecce, più, meno, Home)
    // risalgono fin qui. Qualunque cosa abbia il fuoco nella pagina, la
    // stanza risponde; Esc resta allo scope.
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onKey,
      child: PageEscapeScope(
        onEscape: _onEscape,
        // Il fuoco della stanza ([_roomNode]): sotto lo scope di Esc, così
        // Esc e i tasti della camera arrivano anche da qui.
        child: Focus(
          focusNode: _roomNode,
          child: Scaffold(
            // Opaco: la finestra è trasparente, e una stanza che lascia vedere
            // il desktop dietro le pareti non è una stanza.
            // Con un cielo la pagina prende il suo colore in cima: la
            // testata e la stanza stanno sotto lo stesso cielo.
            backgroundColor: switch (ref.watch(roomLookProvider).skyTop) {
              final argb? => Color(argb),
              null => HudTheme.background,
            },
            body: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppTitleBar(
                    child: const Padding(
                      padding: EdgeInsets.fromLTRB(12, 10, 12, 0),
                      child: PageNavCluster(),
                    ),
                  ),
                  _Heading(
                    hint: roomHint(_momentOf(view), l10n: context.l10n),
                    notices: [...view.notices, ...catalogNotices],
                    catalogOff: view.loading
                        ? context.l10n.w3LoadingRoom
                        : view.readOnly
                        ? context.l10n.w3RoomReadOnly
                        : null,
                    canUndo: view.canUndo && !view.readOnly,
                    undoTooltip: _undoTooltip(view),
                    onCatalog: _openCatalog,
                    onList: _openList,
                    onNotices: () => showRoomNotices(
                      context,
                      notices: [
                        for (final n
                            in ref.read(workspaceSceneProvider).notices)
                          withNames(n, _namesNow()),
                        ...ref.read(personalCatalogProvider).notices,
                      ],
                    ),
                    onUndo: _undo,
                    proposals: ref.watch(
                      roomProposalsProvider.select((p) => p.length),
                    ),
                    contributions: view.agentLayers.isNotEmpty,
                    onProposals: () => unawaited(showRoomProposals(context)),
                    quality: quality,
                    onQuality: _chooseQuality,
                    look: ref.watch(roomLookIdProvider),
                    onLook: _chooseLook,
                    rooms: ref.watch(roomsProvider),
                    onRoom: (choice) => unawaited(_onRoomMenu(choice)),
                  ),
                  if (view.readOnlyReason case final why?)
                    _ReadOnlyBanner(why: why),
                  Expanded(
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: LayoutBuilder(
                            builder: (context, box) => _room(
                              box.biggest,
                              presence: presence,
                              powerSave: powerSave,
                              glow: glow,
                              view: view,
                              members: members,
                              offers: offers,
                              looks: looks,
                              tier: quality.tier,
                            ),
                          ),
                        ),
                        if (_overview)
                          Positioned.fill(
                            child: RoomsOverview(
                              onOpen: _openFromOverview,
                              onClose: () => setState(() => _overview = false),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// La stanza adesso, per la guida dell'intestazione.
  RoomMoment _momentOf(WorkspaceSceneView view) {
    var objects = 0;
    var stations = 0;
    for (final e in view.scene.entities.values) {
      if (e.id == 'core') continue;
      objects++;
      if (e.get<Workstation>() != null) stations++;
    }
    final selected = view.readOnly ? null : _selectedIn(view);
    final card = _card == null ? null : view.scene.entities[_card];
    return (
      loading: view.loading,
      readOnly: view.readOnlyReason,
      objects: objects,
      stations: stations,
      selected: selected == null ? null : _shownName(selected),
      selectedIsStation: selected?.get<Workstation>() != null,
      card: card == null ? null : _shownName(card),
      picked: view.readOnly ? 0 : _picked.length,
    );
  }

  /// Dove cade [point] della stanza sullo schermo, visto da [camera]; null
  /// se è fuori o dietro la camera.
  static Offset? _onScreen(OrbitCamera camera, Vec3 point, Size size) {
    final at = camera.project(point, size.width, size.height);
    if (at == null) return null;
    if (at.x < 0 || at.y < 0 || at.x > size.width || at.y > size.height) {
      return null;
    }
    return Offset(at.x, at.y);
  }

  /// Dove sta la targhetta di [e]: sopra la sua postazione, proiettata
  /// con [camera]; null se non si vede.
  static Offset? _tagAt(OrbitCamera camera, SceneEntity? e, Size size) {
    if (e == null || e.get<Workstation>() == null) return null;
    final place = e.get<Placement>() ?? const Placement();
    return _onScreen(
      camera,
      Vec3(
        place.pos.x,
        place.pos.y + kWorkstationSize.y * place.scale / 2 + 0.15,
        place.pos.z,
      ),
      size,
    );
  }

  /// Dove sta la scritta viva di [e]: al centro, appena sopra la cima
  /// della sua scatola (quella che il validatore vede); null se non si
  /// vede.
  static Offset? _liveLabelAt(
    OrbitCamera camera,
    SceneEntity? e,
    Size size,
    Map<String, AssetShape> assets,
  ) {
    final box = e == null ? null : aabbOf(e, assets: assets);
    if (box == null) return null;
    return _onScreen(
      camera,
      Vec3(
        (box.min.x + box.max.x) / 2,
        box.max.y + 0.1,
        (box.min.z + box.max.z) / 2,
      ),
      size,
    );
  }

  /// Le scritte sopra [e], in colonna (la viva sopra), o null se non ne
  /// ha o se il suo valore vivo adesso lo nasconde.
  Widget? _labelsOf(SceneEntity e, BindingLook? look) {
    if (look?.target == BindingTarget.visible && look?.level == 0) {
      return null;
    }
    final written = e.get<Workstation>() == null ? e.get<Label3d>() : null;
    final live = look?.target == BindingTarget.labelText ? look : null;
    if (written == null && live == null) return null;
    final memo = _labelWidgets[e.id];
    if (memo != null && memo.written == written && memo.live == live) {
      return memo.widget;
    }
    final widget = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (live != null)
          LiveLabel(
            key: ValueKey('workspace3d.live.${e.id}'),
            words: live.words,
          ),
        if (live != null && written != null) const SizedBox(height: 3),
        if (written != null)
          LiveLabel(
            key: ValueKey('workspace3d.label.${e.id}'),
            words: written.text,
            icon: AppIcons.roomLabel,
            tone: HudTheme.violetSoft,
          ),
      ],
    );
    _labelWidgets[e.id] = (written: written, live: live, widget: widget);
    return widget;
  }

  /// Le scritte di ogni oggetto, per id: la stessa scritta resta la stessa
  /// istanza, e un passo di camera la sposta senza ricostruirla.
  final Map<String, ({Label3d? written, BindingLook? live, Widget widget})>
  _labelWidgets = {};

  /// La targhetta di ogni agente, per postazione: lo stesso membro resta la
  /// stessa istanza (la targhetta non si ricostruisce per un passo di
  /// camera).
  final Map<String, ({OfficeMember member, Widget tag})> _tagWidgets = {};

  Widget _tagOf(OfficeMember m) {
    final memo = _tagWidgets[m.entityId];
    if (memo != null && memo.member == m) return memo.tag;
    final id = m.entityId;
    final tag = OfficeTag(
      key: ValueKey('workspace3d.tag.$id'),
      member: m,
      onOpen: () => _openCard(id),
    );
    _tagWidgets[id] = (member: m, tag: tag);
    return tag;
  }

  /// Il Core di adesso, per misura: un passo di camera che non lo
  /// avvicina non lo ricostruisce.
  ({
    double size,
    JarvisPresence presence,
    bool powerSave,
    int coreFps,
    Widget core,
  })?
  _coreMemo;

  /// Il Core come bottone: il livello della voce lo legge un `Consumer`
  /// suo, così un livello nuovo ricostruisce solo lui (non lo schermo).
  Widget _coreOf(
    double size,
    JarvisPresence presence,
    bool powerSave,
    int coreFps,
  ) {
    final memo = _coreMemo;
    if (memo != null &&
        memo.size == size &&
        identical(memo.presence, presence) &&
        memo.powerSave == powerSave &&
        memo.coreFps == coreFps) {
      return memo.core;
    }
    // In «Essenziale» (0 al secondo) il Core sta fermo, come col
    // risparmio energetico.
    final still = powerSave || coreFps == 0;
    final core = Semantics(
      container: true,
      button: true,
      label: context.l10n.w3OpenChatFull,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: const ValueKey('workspace3d.core'),
          onTap: _openChat,
          // Il bottone dice cosa fa; le scritte dentro la sfera (BRAINIAC,
          // PRONTO) non entrano nel suo nome. Fuori le scritte, non il tocco
          // del detector.
          child: ExcludeSemantics(
            child: Consumer(
              builder: (context, ref, _) => JarvisCore(
                presence: presence,
                size: size,
                reduceMotion: still,
                level: still
                    ? 0.0
                    : ref.watch(ambientLevelProvider).valueOrNull ?? 0.0,
                maxFps: coreFps == 0 ? null : coreFps,
              ),
            ),
          ),
        ),
      ),
    );
    _coreMemo = (
      size: size,
      presence: presence,
      powerSave: powerSave,
      coreFps: coreFps,
      core: core,
    );
    return core;
  }

  /// Dove sta il Core sullo schermo, visto da [camera], e quanto è grande.
  static ({double x, double y, double size})? _coreAt(
    OrbitCamera camera,
    Size size,
  ) {
    final core = camera.project(RoomShell.core, size.width, size.height);
    if (core == null) return null;
    return (
      x: core.x,
      y: core.y,
      // Da «Dall'alto» al massimo 96 px: le postazioni vicine non
      // spariscono sotto.
      size: (RoomShell.coreDiameter * camera.focal(size.height) / core.depth)
          .clamp(48.0, coreSpriteMax(camera)),
    );
  }

  /// L'oggetto scelto disegnato dove lo si sta trascinando; null fuori da
  /// un trascinamento. Nella sua cella è sempre la stessa istanza.
  SceneEntity? _dragShownIn(SceneEntity? selected) {
    final to = _dragTo.value;
    if (to == null || selected == null) return null;
    if ((selected.get<Placement>() ?? const Placement()) == to) {
      return selected;
    }
    final memo = _dragShown;
    if (memo != null && identical(memo.from, selected) && memo.to == to) {
      return memo.shown;
    }
    final shown = selected.withComponent(to);
    _dragShown = (from: selected, to: to, shown: shown);
    return shown;
  }

  /// Gli oggetti da disegnare: quelli della stanza, con lo scelto dove lo
  /// si sta trascinando. La stessa lista finché niente cambia.
  List<SceneEntity> _shownEntities(WorkspaceSceneView view) {
    final selected = _selectedIn(view);
    final shown = _dragShownIn(selected);
    final memo = _shownMemo;
    if (memo != null &&
        identical(memo.drawable, view.drawable) &&
        identical(memo.shown, shown)) {
      return memo.list;
    }
    final list = shown == null || selected == null
        ? view.drawable
        : [
            for (final e in view.drawable)
              if (e.id == selected.id) shown else e,
            if (!view.drawable.any((e) => e.id == selected.id)) shown,
          ];
    _shownMemo = (drawable: view.drawable, shown: shown, list: list);
    return list;
  }

  Widget _room(
    Size size, {
    required JarvisPresence presence,
    required bool powerSave,
    required Color glow,
    required WorkspaceSceneView view,
    required List<OfficeMember> members,
    required List<RenameOffer> offers,
    required BindingLooks looks,
    required RoomTier tier,
  }) {
    final spec = kRoomTiers[tier]!;
    final look = ref.watch(roomLookProvider);
    final card = _card != null && view.scene.entities.containsKey(_card)
        ? _card
        : null;
    // Lo stato sui corpi: una mappa immutabile, ridisegna solo se cambia.
    final tints = statusTints({
      for (final m in members) m.entityId: m.presence.kind,
    });
    // Gli oggetti di un'anteprima («Disponi l'ufficio», una creazione da
    // un file): in fantasma.
    final ghostIds = {for (final g in _ghosts ?? const <SceneEntity>[]) g.id};
    // Quello che decide il fotogramma degli oggetti, letto al momento del
    // paint: la camera e il trascinamento di quel momento.
    FrameInput frameInput() => (
      camera: _view.value,
      width: size.width,
      height: size.height,
      core: RoomShell.core,
      entities: _frameEntities(view),
      models: _frameModels(view),
      tints: tints,
      looks: looks.byEntity,
      tier: tier,
      lightNav: _lightNav.value,
      ghosts: ghostIds,
    );
    // Le targhette di questo disegno: le stesse istanze se l'agente non è
    // cambiato.
    for (final id in [..._tagWidgets.keys]) {
      if (!members.any((m) => m.entityId == id)) _tagWidgets.remove(id);
    }
    final ids = {for (final e in view.scene.entities.values) e.id};
    _labelWidgets.removeWhere((id, _) => !ids.contains(id));

    // Ogni pittore nel suo strato: le targhette, il Core che respira e
    // l'overlay animato non ridisegnano la stanza. La camera (e il
    // trascinamento) li ridipinge da sé, senza ricostruire niente.
    final roomLayer = Positioned.fill(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: RoomPainter(
            camera: _view,
            glow: glow,
            look: look,
            background: ref.watch(roomBackgroundProvider).value,
          ),
        ),
      ),
    );
    // I pannelli alle pareti: sopra il guscio, sotto ogni oggetto.
    final panelsLayer = Positioned.fill(
      child: WallPanelsLayer(
        camera: _view,
        moves: _paintMoves,
        entities: () => _frameEntities(ref.read(workspaceSceneProvider)),
      ),
    );
    // Gli oggetti dietro il Core, sotto di lui...
    final farLayer = Positioned.fill(
      child: RepaintBoundary(
        child: CustomPaint(
          key: const ValueKey('workspace3d.far'),
          painter: ScenePainter(
            frames: _frames,
            input: frameInput,
            side: CoreSide.far,
            look: look,
            repaint: _paintMoves,
          ),
        ),
      ),
    );
    // ...quelli davanti, sopra.
    final nearLayer = Positioned.fill(
      child: IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            key: const ValueKey('workspace3d.near'),
            painter: ScenePainter(
              frames: _frames,
              input: frameInput,
              side: CoreSide.near,
              look: look,
              repaint: _paintMoves,
            ),
          ),
        ),
      ),
    );
    final selected = _selectedIn(view);
    // La barra dell'anteprima: in fondo, o in cima se lì coprirebbe i
    // fantasmi ([_placeBarAfterFrame]).
    final Widget? previewBar = switch ((_arranging, _sharing)) {
      (final a?, _) => ArrangeBar(
        question: arrangeQuestion(
          a.ghosts.length,
          a.project,
          l10n: context.l10n,
        ),
        count: a.ghosts.length,
        left: a.left,
        onConfirm: () => unawaited(_confirmArrange()),
        onCancel: _cancelArrange,
      ),
      (_, final s?) => ShareBar(
        question: shareQuestion(s.name, s.ghosts.length),
        dropped: s.dropped,
        onConfirm: () => unawaited(_confirmShare()),
        onCancel: _cancelShare,
      ),
      _ => null,
    };
    final barHere = previewBar == null
        ? null
        : Align(
            alignment: Alignment.center,
            child: KeyedSubtree(key: _barKey, child: previewBar),
          );
    final bottom = Positioned(
      left: 20,
      right: 20,
      bottom: 16,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (members.isNotEmpty || offers.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              // I gesti della stanza la saltano (_overStrip): un tocco fra
              // un gettone e l'altro, un trascinamento o la rotella qui
              // non chiudono la Scheda né muovono la camera. Lo stesso
              // per i banner dei rinomina, che le stanno sopra.
              child: KeyedSubtree(
                key: _stripKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final o in offers)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: OfficeRenameBanner(
                          key: ValueKey('workspace3d.rename.${o.entityId}'),
                          offer: o,
                          noFocus: _noFocusOf(o.entityId),
                          onMove: () => unawaited(_followRename(o)),
                          onNo: () => _dismissRename(o),
                        ),
                      ),
                    if (members.isNotEmpty)
                      OfficeStrip(
                        members: members,
                        onOpen: _openCard,
                        focusOf: _chipFocusOf,
                      ),
                  ],
                ),
              ),
            ),
          if (selected != null && !view.readOnly)
            Align(alignment: Alignment.center, child: _editBar(selected)),
          if (!view.readOnly && _arranging == null && _sharing == null)
            if (_pickedNow() case final picked when picked.length >= 2)
              Align(
                alignment: Alignment.center,
                child: MultiSelectionBar(
                  count: picked.length,
                  names: [for (final e in picked) _shownName(e)],
                  onDuplicate: () => unawaited(_duplicatePicked()),
                  onSaveFurniture: () => unawaited(_saveFurniture()),
                  onDone: () {
                    _select(null);
                    // Come «Fatto» della barra solita: niente esito sotto la stanza, solo
                    // Orca sa che la scelta non c'è più.
                    _announceOnly(_t.w3NothingPicked);
                  },
                ),
              ),
          if (barHere != null && !_barOnTop) barHere,
          if (_status case final status?)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Center(
                child: _StatusLine(text: status.text, tone: status.tone),
              ),
            ),
          const SizedBox(height: 6),
          _Footer(
            line: presence.line,
            onHome: () => _move(OrbitCamera.home),
            stations: [
              for (final st in _viewStations(view)) (id: st.id, name: st.name),
            ],
            onView: _onViewPicked,
            current: _currentView,
          ),
        ],
      ),
    );

    // Contenitori: senza, la stanza, il Core e la frase del footer si
    // fondevano in un solo nodo che Orca leggeva come un unico bottone.
    // Dopo la card del primo ingresso, se c'è: Orca legge prima quella.
    final room = Semantics(
      container: true,
      sortKey: const OrdinalSortKey(1),
      label: context.l10n.w3RoomSemantics(context.l10n.rgViewKeys),
      child: Listener(
        onPointerSignal: (signal) {
          if (signal is PointerScrollEvent && !_overStrip(signal.position)) {
            _move(_camera.zoom(1 + signal.scrollDelta.dy * 0.001));
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _onTapUp(d, size),
          onPanStart: (d) => _onPanStart(d, size),
          onPanUpdate: (d) => _onPanUpdate(d, size),
          onPanEnd: (_) => unawaited(_onPanEnd()),
          onPanCancel: () {
            _panOnStrip = false;
            _dragging = false;
            _dragTo.value = null;
          },
          // Lo strato proiettato: Core, scritte, targhette, segni vivi e
          // contorno seguono la camera; il resto è già fatto.
          child: ListenableBuilder(
            listenable: _moves,
            builder: (context, _) => _projected(
              size,
              view: view,
              members: members,
              looks: looks,
              presence: presence,
              powerSave: powerSave,
              spec: spec,
              roomLayer: Positioned.fill(
                child: Stack(children: [roomLayer, panelsLayer]),
              ),
              farLayer: farLayer,
              nearLayer: nearLayer,
              bottom: [
                if (barHere != null && _barOnTop)
                  Positioned(top: 12, left: 20, right: 20, child: barHere),
                bottom,
              ],
            ),
          ),
        ),
      ),
    );

    // La Scheda sta FUORI dai gesti della stanza: un tocco, un
    // trascinamento o la rotella sopra di lei non arrivano alla stanza
    // sotto (prima un tocco su una riga la chiudeva, o apriva la Scheda di
    // chi c'era dietro, e la rotella zoomava). La striscia «Ufficio» sta
    // nella colonna in basso, e i gesti della stanza la saltano.
    if (card != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measureCard());
    }
    // Fino alla prima misura, una stima; poi la cima vera della striscia
    // (banner compresi, che vanno a capo), così la Scheda non copre mai i
    // loro pulsanti. Sempre almeno 160 px di Scheda.
    final estimate = (members.isEmpty ? 80 : 120) + offers.length * 64.0;
    final cardBottom = math.max(
      0.0,
      math.min(_cardBottom ?? estimate, size.height - 8 - 160),
    );
    // La stanza vuota si presenta, sotto il Core. Sopra il fondo (striscia,
    // esito e footer) anche quando il Core è basso: lì sale sopra la sua
    // parte bassa, ma i pulsanti restano interi.
    final welcome =
        !view.loading &&
        !view.readOnly &&
        _arranging == null &&
        _sharing == null &&
        view.scene.entities.keys.every((id) => id == 'core');
    // Larga quanto basta perché i quattro pulsanti stiano su una riga: la
    // card resta bassa, sotto il Core.
    final welcomeWidth = math.min(840.0, size.width - 32);
    // Fuori dai gesti della stanza, come la Scheda: un tocco fra i pulsanti
    // non sceglie niente e non gira la camera.
    if (welcome) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _measureWelcome());
    }
    final welcomeCard = Listener(
      key: _welcomeKey,
      behavior: HitTestBehavior.opaque,
      child: Semantics(
        sortKey: const OrdinalSortKey(0),
        child: RoomWelcome(
          onArrange: () => unawaited(_arrangeOffice()),
          onStation: () => unawaited(_welcomeStation()),
          onShape: () => unawaited(_openCatalog(tab: CatalogTab.shapes)),
          onImport: () => unawaited(_import()),
        ),
      ),
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Stack(
        key: _roomStackKey,
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned.fill(child: room),
          if (welcome)
            // Sotto il Core, che si sposta con la camera.
            ValueListenableBuilder<OrbitCamera>(
              valueListenable: _view,
              child: welcomeCard,
              builder: (context, camera, child) {
                final core = _coreAt(camera, size);
                final coreBottom = core == null
                    ? size.height / 2
                    : core.y + core.size / 2;
                final welcomeTop = math.max(
                  8.0,
                  math.min(
                    coreBottom + 12,
                    size.height - 84 - (_welcomeMeasured ?? _welcomeHeight),
                  ),
                );
                return Positioned(
                  top: welcomeTop,
                  left: ((core?.x ?? size.width / 2) - welcomeWidth / 2).clamp(
                    16.0,
                    math.max(16.0, size.width - welcomeWidth - 16),
                  ),
                  width: welcomeWidth,
                  child: child!,
                );
              },
            ),
          if (card != null)
            Positioned(
              top: 8,
              right: 16,
              bottom: cardBottom,
              width: math.min(380, size.width - 32),
              child: Listener(
                behavior: HitTestBehavior.opaque,
                child: Focus(
                  focusNode: _cardScope,
                  canRequestFocus: false,
                  skipTraversal: true,
                  child: AgentCard(
                    key: ValueKey('workspace3d.card.$card'),
                    entityId: card,
                    label: _labelIn(members, card),
                    draft: _draftFor(view, card),
                    onDraft: (d) => _keepDraft(view, card, d),
                    onClose: _closeCard,
                    onMove: () => _moveFromCard(card),
                    onSay: _say,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// I segni vivi dell'ultimo disegno e il loro strato: gli stessi segni
  /// danno lo stesso strato.
  ({List<LiveMark> marks, bool animate, int liveFps, Widget layer})? _liveMemo;

  Widget _liveLayerOf(List<LiveMark> marks, bool animate, int liveFps) {
    final memo = _liveMemo;
    if (memo != null &&
        memo.animate == animate &&
        memo.liveFps == liveFps &&
        listEquals(memo.marks, marks)) {
      return memo.layer;
    }
    // Anello e filo di luce dal Core: decorazione, le parole stanno nelle
    // targhette e nella striscia «Ufficio».
    final layer = Positioned.fill(
      child: IgnorePointer(
        child: ExcludeSemantics(
          child: OfficeLiveLayer(
            camera: _view,
            marks: marks,
            animate: animate,
            liveFps: liveFps,
          ),
        ),
      ),
    );
    _liveMemo = (
      marks: marks,
      animate: animate,
      liveFps: liveFps,
      layer: layer,
    );
    return layer;
  }

  /// Lo strato proiettato della stanza, con la camera e il trascinamento di
  /// adesso: i pittori già fatti ([roomLayer], [farLayer], [nearLayer]) e
  /// il fondo ([bottom]) restano le stesse istanze; Core, scritte e
  /// targhette si rimettono al loro posto.
  Widget _projected(
    Size size, {
    required WorkspaceSceneView view,
    required List<OfficeMember> members,
    required BindingLooks looks,
    required JarvisPresence presence,
    required bool powerSave,
    required RoomTierSpec spec,
    required Widget roomLayer,
    required Widget farLayer,
    required Widget nearLayer,
    required List<Widget> bottom,
  }) {
    final camera = _view.value;
    final dragging = _dragTo.value != null;
    final selected = _selectedIn(view);
    final entities = _shownEntities(view);
    final drawn = {for (final e in entities) e.id: e};
    final shown = selected == null ? null : _dragShownIn(selected) ?? selected;
    final selectedBox = shown == null
        ? null
        : aabbOf(shown, assets: view.assetShapes);
    final core = _coreAt(camera, size);
    // Chi lavora o serve te: anello e filo, animati solo finché c'è.
    final marks = [
      for (final m in members) ?liveMarkOf(drawn[m.entityId], m.presence.kind),
    ];
    // Le scritte sopra gli oggetti, parole proiettate che Orca legge così
    // come sono: quella viva (`labelText`) e quella della persona
    // (`Label3d`, «Scritta…»). Con tutte e due, una sopra l'altra: la viva
    // sopra. Un mobile che il suo valore vivo nasconde non ha scritte.
    final liveLabels = <Widget>[
      for (final e in entities)
        if (_labelsOf(e, looks.byEntity[e.id]) case final labels?)
          if (_liveLabelAt(camera, e, size, view.assetShapes) case final at?)
            Positioned(
              left: at.dx,
              top: at.dy,
              child: FractionalTranslation(
                translation: const Offset(-0.5, -1),
                child: IgnorePointer(child: labels),
              ),
            ),
    ];
    // Una targhetta non copre mai le parole del Core (PRONTO, AGENTI): si
    // sposta appena sotto o appena sopra.
    final readout = core == null
        ? null
        : coreReadoutRect(Offset(core.x, core.y), core.size);
    final tags = <Widget>[
      for (final m in members)
        if (_tagAt(camera, drawn[m.entityId], size) case final anchor?)
          if (tagClearOf(anchor, readout) case (:final at, :final below))
            Positioned(
              left: at.dx,
              top: at.dy,
              child: FractionalTranslation(
                translation: Offset(-0.5, below ? 0 : -1),
                child: _tagOf(m),
              ),
            ),
    ];
    // ClipRect, non solo il clip dello Stack: quello taglia i figli messi
    // fuori, non ciò che un pittore disegna oltre il suo riquadro (da
    // «Dall'alto» le cime delle pareti salivano sopra l'intestazione).
    return ClipRect(
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          roomLayer,
          farLayer,
          // One Core only: out on the desktop, the room keeps its place empty.
          if (core != null && !ref.watch(coreOutsideProvider))
            Positioned(
              left: core.x - core.size / 2,
              top: core.y - core.size / 2,
              width: core.size,
              height: core.size,
              child: _coreOf(core.size, presence, powerSave, spec.coreFps),
            ),
          nearLayer,
          _liveLayerOf(marks, !powerSave, spec.liveFps),
          if (selectedBox != null)
            Positioned.fill(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    key: const ValueKey('workspace3d.selection'),
                    painter: SelectionPainter(
                      camera: _view,
                      box: selectedBox,
                      invalid: dragging && _invalidDrag,
                    ),
                  ),
                ),
              ),
            ),
          for (final e in _pickedNow())
            if (aabbOf(e, assets: view.assetShapes) case final box?)
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      key: ValueKey('workspace3d.selection.${e.id}'),
                      painter: SelectionPainter(camera: _view, box: box),
                    ),
                  ),
                ),
              ),
          ...liveLabels,
          ...tags,
          ...bottom,
        ],
      ),
    );
  }

  static String? _labelIn(List<OfficeMember> members, String id) {
    for (final m in members) {
      if (m.entityId == id) return m.label;
    }
    return null;
  }

  /// Le bozze della Scheda per agente, solo in memoria: chiudere la
  /// Scheda (tocco, Esc, ✕) o passare a un altro agente non le perde;
  /// «Affida» e «Rispondi e riprendi» riusciti le svuotano (lo fa la
  /// Scheda, che lo dice qui). Per agente, non per id della postazione:
  /// l'id si riusa (una postazione tolta e una nuova sono tutte e due
  /// «postazione»), «Ricollega a…» lo tiene e cambia agente, e il compito
  /// scritto per uno non deve mai aprirsi nella Scheda di un altro.
  final Map<AgentRef, CardDraft> _drafts = {};

  static AgentRef? _agentAt(WorkspaceSceneView view, String id) =>
      view.scene.entities[id]?.get<Workstation>()?.agent;

  CardDraft _draftFor(WorkspaceSceneView view, String id) {
    final agent = _agentAt(view, id);
    return agent == null ? kEmptyDraft : _drafts[agent] ?? kEmptyDraft;
  }

  void _keepDraft(WorkspaceSceneView view, String id, CardDraft draft) {
    final agent = _agentAt(view, id);
    if (agent == null) return;
    if (draft.prompt.isEmpty && draft.answer.isEmpty) {
      _drafts.remove(agent);
    } else {
      _drafts[agent] = draft;
    }
  }

  /// Quanto è alta, più o meno, la card del primo ingresso prima di
  /// misurarla: per tenerla sopra il fondo (l'esito e il footer restano in
  /// vista).
  static const double _welcomeHeight = 170;

  /// La card del primo ingresso, per misurarla.
  final _welcomeKey = GlobalKey();

  /// Quanto è alta davvero la card, misurata dopo il fotogramma: i
  /// pulsanti vanno a capo secondo la larghezza e il carattere. Null finché
  /// non si è misurata.
  double? _welcomeMeasured;

  void _measureWelcome() {
    if (!mounted) return;
    final box = _welcomeKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final h = box.size.height;
    final was = _welcomeMeasured;
    if (was != null && (h - was).abs() < 0.5) return;
    setState(() => _welcomeMeasured = h);
  }
}

class _Heading extends StatelessWidget {
  /// Cosa si può fare adesso: corto nella riga, intero nel Tooltip e per
  /// Orca.
  final ({String short, String full}) hint;

  /// Gli avvisi della stanza: un file rovinato, un oggetto non disegnato.
  final List<String> notices;

  /// Perché il Catalogo è spento (caricamento, sola lettura); null se è
  /// acceso.
  final String? catalogOff;
  final bool canUndo;

  /// «Annulla: spostamento di «Cubo 2» (Ctrl+Z)».
  final String undoTooltip;
  final VoidCallback onCatalog;
  final VoidCallback onList;

  /// Apre il pannello «Avvisi».
  final VoidCallback onNotices;
  final VoidCallback onUndo;

  /// La qualità di adesso, per il menu «Qualità».
  final RoomQualityNow quality;
  final ValueChanged<RoomQualityChoice> onQuality;

  /// Il tema di adesso, per il menu «Aspetto».
  final RoomLookId look;
  final ValueChanged<RoomLookId> onLook;

  /// Le stanze, per il menu «Stanze», e cosa ha scelto la persona lì.
  final RoomsView rooms;
  final ValueChanged<String> onRoom;

  /// Quante proposte dell'agente aspettano, e se ha già contributi nella
  /// stanza: con l'una o l'altra cosa c'è il pulsante «Proposte».
  final int proposals;
  final bool contributions;
  final VoidCallback onProposals;

  const _Heading({
    required this.hint,
    required this.notices,
    required this.catalogOff,
    required this.canUndo,
    required this.undoTooltip,
    required this.onCatalog,
    required this.onList,
    required this.onNotices,
    required this.onUndo,
    required this.quality,
    required this.onQuality,
    required this.look,
    required this.onLook,
    required this.rooms,
    required this.onRoom,
    required this.proposals,
    required this.contributions,
    required this.onProposals,
  });

  /// Sotto questa larghezza la testata si stringe: «Qualità:» e la parola
  /// «avvisi» restano nel suggerimento e per Orca, sullo schermo il livello
  /// e il numero col loro segno.
  static const double _roomy = 1180;

  /// Sotto questa larghezza (una finestra stretta, 520 px) anche
  /// «Catalogo» ed «Elenco» restano col solo segno: il nome nel
  /// suggerimento e per Orca. Con le parole la riga traboccava di 35 px.
  static const double _narrow = 640;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: LayoutBuilder(
        builder: (context, box) => _row(
          context,
          compact: box.maxWidth < _roomy,
          narrow: box.maxWidth < _narrow,
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context, {
    required bool compact,
    required bool narrow,
  }) {
    final noticeWords = context.l10n.w3NoticesN(notices.length);
    const title = PageTitle(
      child: Text(
        'Workspace V.3D',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        softWrap: false,
        style: TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    return Row(
      children: [
        Icon(
          AppIcons.workspace3d,
          size: 20,
          color: Colors.white.withValues(alpha: 0.7),
        ),
        const SizedBox(width: 10),
        // Stretta, anche il titolo cede (coi «…»): i pulsanti restano
        // interi. Larga, il posto che avanza è tutto del suggerimento.
        if (narrow) Flexible(flex: 2, child: title) else title,
        const SizedBox(width: 12),
        Flexible(
          child: Tooltip(
            message: hint.full,
            child: Semantics(
              container: true,
              label: hint.full,
              child: ExcludeSemantics(
                child: Text(
                  hint.short,
                  key: const ValueKey('workspace3d.hint'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (notices.isNotEmpty) ...[
          const SizedBox(width: 8),
          // Quanti sono, col segno: un pulsante che Tab raggiunge e Invio
          // apre, col pannello che li dice per intero.
          buttonTip(
            context.l10n.w3OpenNotices,
            TextButton.icon(
              key: const ValueKey('workspace3d.notice'),
              onPressed: onNotices,
              style: TextButton.styleFrom(
                foregroundColor: HudTheme.amber,
                visualDensity: VisualDensity.compact,
              ),
              icon: const Icon(AppIcons.warning, size: 16),
              label: Text(
                compact ? '${notices.length}' : noticeWords,
                semanticsLabel: noticeWords,
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
        ],
        if (proposals > 0 || contributions) ...[
          const SizedBox(width: 8),
          // L'agente ha proposto qualcosa: niente entra nella stanza senza
          // passare di qui.
          buttonTip(
            context.l10n.w3OpenProposals,
            TextButton.icon(
              key: const ValueKey('workspace3d.proposals'),
              onPressed: onProposals,
              style: TextButton.styleFrom(
                foregroundColor: HudTheme.violetSoft,
                visualDensity: VisualDensity.compact,
              ),
              icon: const Icon(AppIcons.sparkles, size: 16),
              label: Text(
                proposals == 0
                    ? context.l10n.w3Proposals
                    : compact
                    ? '$proposals'
                    : context.l10n.w3ProposalsN(proposals),
                semanticsLabel: proposals == 0
                    ? context.l10n.w3Proposals
                    : context.l10n.w3ProposalsN(proposals),
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ),
        ],
        const SizedBox(width: 8),
        _QualityMenu(quality: quality, onSelected: onQuality, compact: compact),
        _LookMenu(look: look, onSelected: onLook),
        _RoomsMenu(rooms: rooms, onSelected: onRoom),
        if (narrow) ...[
          IconButton(
            key: const ValueKey('workspace3d.catalog'),
            tooltip: catalogOff == null
                ? context.l10n.w3Catalog
                : context.l10n.w3CatalogOff(catalogOff!),
            onPressed: catalogOff == null ? onCatalog : null,
            icon: const Icon(AppIcons.roomCatalog, size: 18),
            color: HudTheme.accent,
          ),
          IconButton(
            key: const ValueKey('workspace3d.list'),
            tooltip: context.l10n.w3List,
            onPressed: onList,
            icon: const Icon(AppIcons.list, size: 18),
            color: HudTheme.accent,
          ),
        ] else ...[
          _maybeTooltip(
            catalogOff,
            TextButton.icon(
              key: const ValueKey('workspace3d.catalog'),
              onPressed: catalogOff == null ? onCatalog : null,
              icon: const Icon(AppIcons.roomCatalog, size: 16),
              label: Text(context.l10n.w3Catalog),
            ),
          ),
          TextButton.icon(
            key: const ValueKey('workspace3d.list'),
            onPressed: onList,
            icon: const Icon(AppIcons.list, size: 16),
            label: Text(context.l10n.w3List),
          ),
        ],
        IconButton(
          key: const ValueKey('workspace3d.undo'),
          tooltip: undoTooltip,
          onPressed: canUndo ? onUndo : null,
          icon: const Icon(AppIcons.undo, size: 18),
          color: Colors.white.withValues(alpha: 0.8),
        ),
      ],
    );
  }
}

/// Il menu «Stanze» dell'intestazione: quella in cui si è (il nome nel
/// suggerimento), le altre (quella di un progetto col suo nome sotto), e i comandi per
/// crearne, rinominarla, darle uno sfondo e toglierla.
class _RoomsMenu extends StatelessWidget {
  final RoomsView rooms;
  final ValueChanged<String> onSelected;

  const _RoomsMenu({required this.rooms, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    String title(RoomInfo r) => r.name.isEmpty ? l10n.w3RoomMain : r.name;
    final here = rooms.current;
    final can = !rooms.readOnly;
    return RoomMenuButton<String>(
      key: const ValueKey('workspace3d.rooms'),
      tooltip: l10n.w3RoomsTooltip(title(here)),
      current: 'room:${here.id}',
      onSelected: onSelected,
      entries: [
        for (final r in rooms.index.rooms)
          RoomMenuEntry(
            key: ValueKey('workspace3d.rooms.${r.id}'),
            value: 'room:${r.id}',
            label: title(r),
            icon: r.projectPath == null ? AppIcons.home : AppIcons.folder,
            hint: switch (r.projectPath) {
              final path? => l10n.w3RoomProjectOf(p.basename(path)),
              null => null,
            },
            checked: r.id == here.id,
          ),
        RoomMenuEntry(
          key: const ValueKey('workspace3d.rooms.all'),
          value: 'all',
          label: l10n.w3RoomsAll,
          icon: AppIcons.layoutGrid,
          hint: l10n.w3RoomsAllHint,
          dividerBefore: true,
        ),
        RoomMenuEntry(
          key: const ValueKey('workspace3d.rooms.new'),
          value: 'new',
          label: l10n.w3RoomNew,
          icon: AppIcons.add,
          hint: l10n.w3RoomNewHint,
          dividerBefore: true,
          enabled: can && !rooms.index.isFull,
        ),
        RoomMenuEntry(
          key: const ValueKey('workspace3d.rooms.project'),
          value: 'project',
          label: l10n.w3RoomOfProject,
          icon: AppIcons.folder,
          hint: l10n.w3RoomOfProjectHint,
          enabled: can && !rooms.index.isFull,
        ),
        RoomMenuEntry(
          key: const ValueKey('workspace3d.rooms.rename'),
          value: 'rename',
          label: l10n.w3RoomRename,
          icon: AppIcons.edit,
          dividerBefore: true,
          enabled: can,
        ),
        RoomMenuEntry(
          key: const ValueKey('workspace3d.rooms.background'),
          value: 'background',
          label: l10n.w3RoomBackground,
          icon: AppIcons.fileImage,
          hint: l10n.w3RoomBackgroundHint,
          enabled: can,
        ),
        if (here.background != null)
          RoomMenuEntry(
            key: const ValueKey('workspace3d.rooms.nobackground'),
            value: 'nobackground',
            label: l10n.w3RoomBackgroundClear,
            icon: AppIcons.roomClear,
            enabled: can,
          ),
        if (!here.isMain)
          RoomMenuEntry(
            key: const ValueKey('workspace3d.rooms.remove'),
            value: 'remove',
            label: l10n.w3RoomRemove,
            icon: AppIcons.delete,
            hint: l10n.w3RoomRemoveHint,
            danger: true,
            enabled: can,
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Icon(
          here.projectPath == null ? AppIcons.home : AppIcons.folder,
          size: 16,
          color: Colors.white.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}

/// Il menu «Aspetto» dell'intestazione: la tavolozza, e i temi della
/// stanza col loro effetto (quello attivo con la spunta).
class _LookMenu extends StatelessWidget {
  final RoomLookId look;
  final ValueChanged<RoomLookId> onSelected;

  const _LookMenu({required this.look, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return RoomMenuButton<RoomLookId>(
      key: const ValueKey('workspace3d.look'),
      tooltip: roomLookTooltip(look, l10n: l10n),
      current: look,
      onSelected: onSelected,
      entries: [
        for (final id in RoomLookId.values)
          RoomMenuEntry(
            key: ValueKey('workspace3d.look.${id.name}'),
            value: id,
            label: roomLookWords(id, l10n: l10n),
            hint: roomLookHint(id, l10n: l10n),
            checked: id == look,
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Icon(
          AppIcons.palette,
          size: 16,
          color: Colors.white.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}

/// Il menu «Qualità» dell'intestazione: «Qualità: ‹livello di adesso›» col
/// suo segno, e le quattro scelte (quella attiva con la spunta viola: è
/// «scelto», non «finito»; ognuna con cosa fa). Il Tooltip dice scelta e
/// livello: «Qualità della stanza: Automatico (ora Bilanciata)».
class _QualityMenu extends StatelessWidget {
  final RoomQualityNow quality;
  final ValueChanged<RoomQualityChoice> onSelected;

  /// Stretta: solo il livello, «Qualità:» nel suggerimento.
  final bool compact;

  const _QualityMenu({
    required this.quality,
    required this.onSelected,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.7);
    return RoomMenuButton<RoomQualityChoice>(
      key: const ValueKey('workspace3d.quality'),
      tooltip: qualityTooltip(quality.choice, quality.tier, l10n: context.l10n),
      current: quality.choice,
      onSelected: onSelected,
      entries: [
        for (final c in RoomQualityChoice.values)
          RoomMenuEntry(
            key: ValueKey('workspace3d.quality.${c.name}'),
            value: c,
            label: roomQualityChoiceWords(c),
            hint: qualityChoiceHint(c, l10n: context.l10n),
            checked: c == quality.choice,
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.roomQuality, size: 16, color: muted),
            const SizedBox(width: 6),
            if (!compact)
              Text(
                context.l10n.w3QualityLabel,
                style: TextStyle(color: muted, fontSize: 13),
              ),
            Text(
              roomTierWords(quality.tier),
              key: const ValueKey('workspace3d.quality.now'),
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

/// [child] col Tooltip [message], se c'è.
Widget _maybeTooltip(String? message, Widget child) =>
    buttonTip(message, child);

/// Sotto l'intestazione, finché la stanza non si salva: la causa per intero
/// e cosa fare, con il segno accanto alle parole (mai solo il colore). Orca
/// la legge prima della stanza.
class _ReadOnlyBanner extends StatelessWidget {
  final ReadOnlyReason why;

  const _ReadOnlyBanner({required this.why});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
      child: Container(
        key: const ValueKey('workspace3d.readonly'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: HudTheme.amber.withValues(alpha: 0.1),
          border: Border.all(color: HudTheme.amber.withValues(alpha: 0.55)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(AppIcons.warning, size: 16, color: HudTheme.amber),
            ),
            const SizedBox(width: 10),
            Text(
              context.l10n.w3ReadOnly,
              style: TextStyle(
                color: HudTheme.amber,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                readOnlyWords(why, l10n: context.l10n),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.88),
                  fontSize: 13,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// L'esito dell'ultima azione, col suo tono: parole e un segno, mai solo
/// il colore. Il testo intero nel Tooltip (sullo schermo al massimo due
/// righe). Orca l'ha già sentito con l'annuncio.
class _StatusLine extends StatelessWidget {
  final String text;
  final RoomTone tone;

  const _StatusLine({required this.text, required this.tone});

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color) = switch (tone) {
      RoomTone.info => (AppIcons.info, Colors.white.withValues(alpha: 0.85)),
      RoomTone.done => (AppIcons.check, HudTheme.ok),
      RoomTone.problem => (AppIcons.warning, HudTheme.amber),
    };
    // Un nodo suo, letto una volta: il suggerimento (lo stesso testo, per
    // intero) non sale alla stanza e non si ripete.
    return Semantics(
      container: true,
      child: Tooltip(
        message: text,
        excludeFromSemantics: true,
        child: Container(
          key: const ValueKey('workspace3d.status.line'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          // Un fondo suo: sotto può esserci un tappeto chiaro, e l'ambra lì
          // sopra non si legge.
          decoration: BoxDecoration(
            color: HudTheme.background.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  text,
                  key: const ValueKey('workspace3d.status'),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Il valore del menu «Vista» per «Postazione successiva (4)».
const _kNextStation = 'next';

/// Il prefisso del valore del menu «Vista» per una postazione.
const _kStationPrefix = 'station:';

/// In basso: la frase onesta del Core, come sulla plancia, come si muove
/// la camera, il menu «Vista» e «Ingresso».
class _Footer extends StatelessWidget {
  final String line;
  final VoidCallback onHome;

  /// Le postazioni in ordine di posto, col nome che la stanza mostra.
  final List<({String id, String name})> stations;

  /// La scelta del menu «Vista»: il nome di una [RoomView],
  /// `station:<id>` o [_kNextStation].
  final ValueChanged<String> onView;

  /// La vista di adesso, per la spunta del menu «Vista».
  final ValueListenable<String?> current;

  const _Footer({
    required this.line,
    required this.onHome,
    required this.stations,
    required this.onView,
    required this.current,
  });

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(
      color: Colors.white.withValues(alpha: 0.66),
      fontSize: 12,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            line,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.75),
              fontSize: 13,
              height: 1.4,
            ),
          ),
        ),
        const SizedBox(width: 16),
        Flexible(
          child: ExcludeSemantics(
            child: Text(
              context.l10n.rgMoveHint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.end,
              style: muted,
            ),
          ),
        ),
        const SizedBox(width: 8),
        ValueListenableBuilder<String?>(
          valueListenable: current,
          builder: (context, now, _) =>
              _ViewMenu(stations: stations, onSelected: onView, current: now),
        ),
        buttonTip(
          context.l10n.w3BackToEntrance,
          TextButton.icon(
            key: const ValueKey('workspace3d.home'),
            onPressed: onHome,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: const Size(0, 32),
            ),
            icon: const Icon(AppIcons.home, size: 16),
            label: Text(context.l10n.w3Entrance),
          ),
        ),
      ],
    );
  }
}

/// Il menu «Vista» accanto a «Ingresso», che si apre sopra il piede: le
/// tre viste coi loro tasti a destra, una voce per postazione (in ordine di
/// posto, col nome che la stanza mostra: il progetto per gli omonimi) e
/// «Postazione successiva» (4). La vista di adesso ha la spunta; oltre il
/// 60 % dell'altezza della finestra il menu scorre.
class _ViewMenu extends StatelessWidget {
  final List<({String id, String name})> stations;
  final ValueChanged<String> onSelected;
  final String? current;

  const _ViewMenu({
    required this.stations,
    required this.onSelected,
    required this.current,
  });

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.7);
    RoomMenuEntry<String> view(
      RoomView v,
      String keys, {
      bool dividerBefore = false,
    }) => RoomMenuEntry(
      key: ValueKey('workspace3d.views.${v.name}'),
      value: v.name,
      icon: AppIcons.roomViews,
      label: roomViewWords(v),
      shortcut: keys,
      checked: current == v.name,
      dividerBefore: dividerBefore,
    );
    return RoomMenuButton<String>(
      key: const ValueKey('workspace3d.views'),
      tooltip: context.l10n.w3RoomViews,
      side: RoomMenuSide.above,
      current: current,
      onSelected: onSelected,
      entries: [
        view(RoomView.entrance, '1'),
        view(RoomView.overhead, '2'),
        view(RoomView.core, '3'),
        for (final (i, s) in stations.indexed)
          RoomMenuEntry(
            key: ValueKey('workspace3d.views.station.${s.id}'),
            value: '$_kStationPrefix${s.id}',
            icon: AppIcons.officeSeat,
            label: stationViewItemWords(s.name, l10n: context.l10n),
            checked: current == '$_kStationPrefix${s.id}',
            dividerBefore: i == 0,
          ),
        RoomMenuEntry(
          key: const ValueKey('workspace3d.views.next'),
          value: _kNextStation,
          icon: AppIcons.arrowRight,
          label: context.l10n.w3NextStation,
          shortcut: '4',
          dividerBefore: stations.isEmpty,
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.roomViews, size: 16, color: muted),
            const SizedBox(width: 6),
            Text(
              context.l10n.w3View,
              style: TextStyle(color: muted, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}
