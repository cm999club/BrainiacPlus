import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../dashboard/board/board_controller.dart';
import '../agent/room_proposal.dart';
import '../assets/asset_info.dart';
import '../assets/glb_reader.dart';
import '../data/share_file.dart';
import '../data/workspace_store.dart';
import '../guide/room_guide.dart'
    show
        historyUnwrittenNotice,
        libraryUnreadableNotice,
        modelImportFailedWords,
        modelUnreadableNotice,
        problemWords,
        readOnlyWords,
        roomUnreadableNotice,
        roomUnsavedWords;
import '../math/vec3.dart';
import '../render/room_counters.dart';
import '../scene/components.dart';
import '../assets/texture_decode.dart';
import '../scene/base_room.dart' show kBaseRoom;
import '../scene/editing.dart';
import '../scene/entity.dart';
import '../scene/layers.dart';
import '../scene/scene_codec.dart' show isSafeLayerId;
import '../scene/scene_ops.dart';
import '../scene/validator.dart';
import '../scene/wall_panels.dart';
import 'rooms_provider.dart' show roomStoreProvider;

/// Dove vive la stanza su disco. I test lo sostituiscono.
final workspaceStoreProvider = Provider<WorkspaceStore>(
  (ref) => WorkspaceStore(textureDecoder: decodeModelTextures),
);

/// Oltre questo numero di modifiche lo strato della persona si compatta
/// (`compactOps`): il file non arriva mai al tetto di `kMaxLayerOps`.
const int kCompactUserAbove = 1000;

/// Oltre questo, anche compattato, nuove modifiche si rifiutano: il file
/// resterebbe leggibile, ma la stanza è già enorme.
const int kMaxUserOps = 4000;

/// La stanza come la vede lo schermo.
class WorkspaceSceneView {
  final ResolvedScene scene;

  /// Gli oggetti da disegnare: tutti tranne il Core (è un widget) e quelli
  /// che il validatore rifiuta.
  final List<SceneEntity> drawable;

  /// Cosa la persona deve sapere, in italiano.
  final List<String> notices;
  final bool loading;

  /// Perché la stanza non si salva; null se si salva.
  final ReadOnlyReason? readOnlyReason;

  /// La stanza si mostra ma non si modifica.
  bool get readOnly => readOnlyReason != null;

  /// C'è una modifica della persona da annullare.
  final bool canUndo;

  /// La libreria dei modelli importati.
  final List<AssetInfo> library;

  /// I modelli letti, per impronta: quelli che il disegno sa già fare.
  final Map<String, GlbModel> models;

  /// Quello che il validatore sa dei modelli letti.
  final Map<String, AssetShape> assetShapes;

  /// Le proposte dell'agente accettate, uno strato l'una, accese o spente.
  final List<SceneLayer> agentLayers;

  const WorkspaceSceneView({
    required this.scene,
    this.drawable = const [],
    this.notices = const [],
    this.loading = false,
    this.readOnlyReason,
    this.canUndo = false,
    this.library = const [],
    this.models = const {},
    this.assetShapes = const {},
    this.agentLayers = const [],
  });
}

/// Un lotto in preparazione: modifiche messe da parte ([WorkspaceSceneController.stage],
/// [WorkspaceSceneController.stageOp]) che si scrivono tutte insieme, come
/// una modifica sola ([GroupOp]), e si annullano in un passo. Fotografa
/// la stanza all'inizio: se nel frattempo cambia, il lotto non si scrive.
class SceneBatch {
  /// Che cosa fa, come lo dicono Annulla e la cronologia.
  final String label;

  /// Il `seq` della stanza quando il lotto è cominciato.
  final int _seq;

  final List<SceneOp> _ops = [];

  SceneBatch._(this.label, this._seq);

  /// Le modifiche messe da parte, in ordine.
  List<SceneOp> get ops => List.unmodifiable(_ops);
}

/// Una creazione da un file pronta da posare: il lotto, gli oggetti in
/// fantasma già al loro posto, i modelli da mettere nella libreria alla
/// conferma e cosa è rimasto fuori dal file, a parole.
class SharePreview {
  final SceneBatch batch;
  final String name;
  final List<SceneEntity> ghosts;
  final Map<String, ({String name, Uint8List bytes, GlbModel model})> models;
  final List<String> dropped;

  const SharePreview._({
    required this.batch,
    required this.name,
    required this.ghosts,
    required this.models,
    required this.dropped,
  });
}

/// Legge la stanza, la risolve, la controlla, e applica le modifiche della
/// persona una alla volta. Più avanti (M3) anche gli strati dell'agente.
class WorkspaceSceneController extends StateNotifier<WorkspaceSceneView> {
  final WorkspaceStore _store;
  final Set<String> _tileTypes;

  /// La lingua degli avvisi: quella dell'app, italiano senza.
  final AppLocalizations Function()? _l10n;
  AppLocalizations get _t => _l10n?.call() ?? italianL10n;
  WorkspaceState _state = WorkspaceState.empty;
  List<String> _loadNotices = const [];
  ReadOnlyReason? _readOnlyReason;

  List<AssetInfo> _library = const [];
  Map<String, GlbModel> _models = const {};
  Map<String, AssetShape> _shapes = const {};

  WorkspaceSceneController(
    this._store,
    this._tileTypes, {
    AppLocalizations Function()? l10n,
  }) : _l10n = l10n,
       super(
         WorkspaceSceneView(
           scene: resolve(WorkspaceState.empty),
           loading: true,
         ),
       ) {
    ready = _load();
  }

  /// Finisce quando la prima lettura è finita.
  late final Future<void> ready;

  Future<void> _load() async {
    final notices = <String>[];
    try {
      final load = await _store.load();
      _state = load.state;
      notices.addAll(load.notices);
      _readOnlyReason = load.readOnlyReason;
    } catch (e) {
      notices.add(roomUnreadableNotice(e, l10n: _t));
      _readOnlyReason = ReadOnlyReason.unreadable;
    }
    try {
      final lib = await _store.loadAssets();
      _library = lib.assets;
      notices.addAll(lib.notices);
    } catch (e) {
      notices.add(libraryUnreadableNotice(e, l10n: _t));
    }
    _loadNotices = notices;
    await _loadModels(resolve(_state));
    if (mounted) _publish();
  }

  /// Legge i modelli che [scene] usa e non sono ancora letti. Uno che non
  /// va resta fuori, con un avviso; l'oggetto non si disegna.
  Future<void> _loadModels(ResolvedScene scene) async {
    final wanted = <String>{
      for (final e in scene.entities.values)
        if (e.get<Shape>() == null && e.get<Furniture>() == null)
          if (e.get<MeshRef>() case final m? when isAssetId(m.assetId))
            m.assetId,
      // Gli avatar delle postazioni: modelli della libreria anche loro.
      for (final e in scene.entities.values)
        if (e.get<Workstation>()?.body.avatar case final id? when isAssetId(id))
          id,
    }..removeAll({..._models.keys, ..._failedModels});
    for (final id in wanted.take(64)) {
      // Un modello che non si legge si prova una volta sola: rileggerlo a
      // ogni modifica costerebbe fino a 32 MB nella coda delle modifiche,
      // e l'avviso si ripeterebbe.
      _failedModels.add(id);
      try {
        _addModel(id, await _store.readModel(id));
      } catch (_) {
        // Il perché tecnico (formato, impronta, disco) non aiuta: il
        // rimedio è lo stesso.
        _notice(modelUnreadableNotice(_modelName(id), l10n: _t));
      }
    }
  }

  /// I modelli già provati che non si sono letti.
  final Set<String> _failedModels = {};

  /// Il nome del modello [id] come lo vede la persona: dalla libreria, o
  /// l'inizio del suo id.
  String _modelName(String id) =>
      _library.where((a) => a.id == id).firstOrNull?.name ??
      'Modello ${id.substring(0, math.min(8, id.length))}';

  void _addModel(String id, GlbModel model) {
    _failedModels.remove(id);
    _models = Map.unmodifiable({..._models, id: model});
    _shapes = Map.unmodifiable({
      ..._shapes,
      id: AssetShape(model.size, model.triangles),
    });
  }

  /// Avvisi nati dopo la lettura (una cronologia che non si scrive), una
  /// volta per testo, con quante volte sono successi.
  final Map<String, int> _runtimeNotices = {};

  void _notice(String text) =>
      _runtimeNotices.update(text, (n) => n + 1, ifAbsent: () => 1);

  /// Gli avvisi nati dopo la lettura come li legge la persona: lo stesso
  /// testo una volta, con «(N volte)» dalla seconda.
  Iterable<String> get _runtimeLines => _runtimeNotices.entries.map(
    (e) => e.value < 2 ? e.key : '${e.key} (${e.value} volte)',
  );

  Future<void> _queue = Future.value();

  /// Una modifica alla volta: la seconda si controlla contro la stanza
  /// lasciata dalla prima, non contro quella di prima di entrambe.
  Future<List<SceneIssue>> _enqueue(Future<List<SceneIssue>> Function() job) {
    final done = _queue.then((_) => job());
    _queue = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// I modelli di una creazione da un file mentre se ne prepara
  /// l'anteprima ([prepareShare]): il validatore deve conoscerli, ma non
  /// sono ancora nella libreria. Vuoto fuori da quella chiamata.
  Map<String, AssetShape> _pendingShapes = const {};

  /// Quello che il validatore sa dei modelli: la libreria letta, più quelli
  /// dell'anteprima di una creazione.
  Map<String, AssetShape> get _knownShapes =>
      _pendingShapes.isEmpty ? _shapes : {..._shapes, ..._pendingShapes};

  List<SceneIssue> _validate(List<SceneOp> ops) => validateOps(
    _state,
    ops,
    fromAgent: false,
    tileTypes: _tileTypes,
    assets: _knownShapes,
  );

  void _publish() {
    final scene = resolve(_state);
    final issues = validateScene(scene, tileTypes: _tileTypes, assets: _shapes);
    const budgets = SceneBudgets();
    // Le compenetrazioni si risolvono qui sotto, una per una: il
    // validatore ne dà la colpa a uno solo dei due, che potrebbe essere
    // proprio quello scartato per un altro motivo.
    final rejected = {
      for (final i in issues)
        if (i.entityId != null && !i.message.startsWith('si compenetra'))
          i.entityId!,
    };
    final ids = scene.entities.keys.where((id) => id != 'core').toList()
      ..sort();
    // In ordine di id, finché ci stanno: un oggetto che si compenetra con
    // uno già tenuto resta fuori, i pannelli, i collegamenti e i triangoli oltre il limite
    // pure, e così gli oggetti oltre il limite. La stanza resta, la parte
    // in eccesso no.
    final kept = <SceneEntity>[];
    final boxes = <Aabb>[];
    var panels = 0;
    var stations = 0;
    var bindings = 0;
    var triangles = 0;
    for (final id in ids) {
      if (kept.length >= budgets.entities) break;
      if (rejected.contains(id)) continue;
      final e = scene.entities[id]!;
      final box = aabbOf(e, assets: _shapes);
      if (box == null || boxes.any(box.overlaps)) continue;
      if (e.get<WallPanel>() != null) {
        if (panels >= budgets.panels) continue;
        panels++;
      }
      if (e.get<Workstation>() != null) {
        if (stations >= budgets.workstations) continue;
        stations++;
      }
      if (e.get<DataBinding>() != null) {
        if (bindings >= budgets.bindings) continue;
        bindings++;
      }
      final tris = meshShapeOf(e, _shapes)?.triangles ?? 0;
      if (triangles + tris > budgets.meshTriangles) continue;
      triangles += tris;
      kept.add(e);
      boxes.add(box);
    }
    state = WorkspaceSceneView(
      scene: scene,
      drawable: List.unmodifiable(kept),
      notices: [
        ..._loadNotices,
        ..._runtimeLines,
        for (final i in issues) 'Non disegnato: $i',
        ...scene.skipped.map((s) => 'Modifica saltata: $s'),
      ],
      readOnlyReason: _readOnlyReason,
      canUndo: _state.user.ops.isNotEmpty,
      library: _library,
      models: _models,
      assetShapes: _shapes,
      agentLayers: _state.agentLayers,
    );
  }

  /// Cosa non andrebbe se la persona facesse [op] adesso, senza farla:
  /// l'anteprima di un trascinamento.
  List<SceneIssue> check(SceneOp op) {
    assert(() {
      RoomCounters.checks++;
      return true;
    }());
    return _validate([op]);
  }

  /// Cosa non andrebbe se la persona facesse [ops] adesso, tutte insieme
  /// (lo stato finale), senza farle: le copie di un gruppo, provate prima
  /// di metterle.
  List<SceneIssue> checkAll(List<SceneOp> ops) {
    assert(() {
      RoomCounters.checks++;
      return true;
    }());
    return _validate(ops);
  }

  /// L'ultima modifica della persona, se c'è.
  SceneOp? get lastUserOp => _state.user.ops.lastOrNull;

  /// L'oggetto [id] com'era prima dell'ultima modifica della persona: il
  /// nome di un oggetto tolto, per dire cosa Annulla rimette.
  SceneEntity? beforeLastUserOp(String id) =>
      resolve(_state.undoUser()).entities[id];

  /// Perché adesso non si modifica niente, con le parole della causa; null
  /// se si può.
  List<SceneIssue>? _blocked() {
    if (_readOnlyReason case final why?) {
      return [SceneIssue(null, readOnlyWords(why, l10n: _t))];
    }
    if (state.loading) {
      return const [
        SceneIssue(null, 'La stanza si sta ancora caricando: un attimo.'),
      ];
    }
    return null;
  }

  /// Una modifica della persona: controllata, salvata, scritta nella
  /// cronologia. Restituisce i problemi; vuoto = fatto.
  Future<List<SceneIssue>> applyUser(SceneOp op, {String reason = ''}) =>
      _enqueue(() => _apply(op, reason));

  /// Una modifica calcolata sulla stanza di quel momento, dentro la coda:
  /// tre pressioni rapide di un tasto fanno tre passi, non tre volte lo
  /// stesso passo calcolato sulla stanza di prima. [build] riceve
  /// l'oggetto [id] com'è adesso; null = niente da fare (niente modifica
  /// registrata, niente da annullare).
  Future<List<SceneIssue>> editEntity(
    String id,
    SceneOp? Function(SceneEntity current) build, {
    String reason = '',
  }) => _enqueue(() async {
    if (_blocked() case final b?) return b;
    final current = resolve(_state).entities[id];
    if (current == null) {
      return [SceneIssue(id, 'non c\'è più nella stanza.')];
    }
    final op = build(current);
    if (op == null) return const [];
    if (op is SetComponent &&
        current.components[op.component.kind] == op.component) {
      return const [];
    }
    return _apply(op, reason);
  });

  Future<List<SceneIssue>> _apply(SceneOp op, String reason) async {
    if (_blocked() case final b?) return b;
    final issues = _validate([op]);
    if (issues.isNotEmpty) return issues;
    var next = _state.withUserOp(op);
    // I figli di un lotto contano uno per uno: il file non passa mai il
    // tetto di `kMaxLayerOps`.
    if (flatCount(next.user.ops) > kCompactUserAbove) {
      next = WorkspaceState(
        agentLayers: next.agentLayers,
        user: next.user.copyWith(ops: compactOps(next.user.ops)),
        seq: next.seq,
      );
    }
    if (flatCount(next.user.ops) > kMaxUserOps) {
      return const [
        SceneIssue(
          null,
          'Troppe modifiche accumulate: togli qualche oggetto prima di '
          'aggiungerne altri.',
        ),
      ];
    }
    return _commit(
      next,
      author: 'user',
      reason: reason,
      // Un lotto è una riga sola: cosa fa e quante modifiche, non tutte.
      event: op is GroupOp
          ? {'op': 'group', 'label': op.label, 'count': op.ops.length}
          : op.toJson(),
    );
  }

  /// Salvata vuol dire fatta: da qui lo schermo mostra la stanza nuova,
  /// anche se la cronologia non si scrive.
  Future<List<SceneIssue>> _commit(
    WorkspaceState next, {
    required String author,
    required String reason,
    required Map<String, Object?> event,
  }) async {
    try {
      await _store.save(next);
    } catch (e) {
      return [SceneIssue(null, roomUnsavedWords(e, l10n: _t))];
    }
    _state = next;
    try {
      await _store.log(
        seq: next.seq,
        author: author,
        reason: reason,
        event: event,
      );
    } catch (e) {
      _notice(historyUnwrittenNotice(e, l10n: _t));
    }
    await _loadModels(resolve(_state));
    if (mounted) _publish();
    return const [];
  }

  /// Toglie l'ultima modifica della persona. Non se annullare farebbe
  /// nascere un problema che la stanza di adesso non ha (un oggetto tolto
  /// che tornerebbe dentro uno messo dopo al suo posto).
  ///
  /// [onUndo] riceve la modifica che si annulla davvero, dentro la coda e
  /// prima di annullarla: chi lo dice legge lì il nome, non quando ha
  /// premuto (una modifica ancora in salvataggio sarebbe quella annullata,
  /// non quella che si vedeva come ultima).
  Future<List<SceneIssue>> undo({void Function(SceneOp undone)? onUndo}) =>
      _enqueue(() async {
        if (_blocked() case final b?) return b;
        final next = _state.undoUser();
        if (identical(next, _state)) {
          return const [SceneIssue(null, 'Niente da annullare.')];
        }
        onUndo?.call(_state.user.ops.last);
        return _undoTo(next);
      });

  /// I problemi che [next] avrebbe e la stanza di adesso non ha.
  Set<String> _freshProblems(WorkspaceState next) {
    Set<String> problems(WorkspaceState s) => {
      for (final i in validateScene(
        resolve(s),
        tileTypes: _tileTypes,
        assets: _shapes,
      ))
        '$i',
    };
    return problems(next).difference(problems(_state));
  }

  /// Gli oggetti che una proposta dell'agente può cambiare: quelli dei suoi
  /// contributi accesi. Quelli della persona stanno sopra ogni proposta.
  Set<String> get agentEditable => {
    for (final id in resolveLayers([
      kBaseRoom,
      ..._state.agentLayers.where((l) => l.enabled),
    ]).entities.keys)
      if (!isLockedId(id)) id,
  };

  /// Cosa non andrebbe se la proposta [ops] dell'agente fosse accettata
  /// adesso: uno strato sotto le modifiche della persona. Non cambia
  /// niente.
  List<SceneIssue> checkAgent(List<SceneOp> ops) => validateOps(
    _state,
    ops,
    fromAgent: true,
    tileTypes: _tileTypes,
    assets: _shapes,
  );

  /// La persona accetta [proposal]: diventa uno strato dell'agente, sotto
  /// le sue modifiche. Ricontrollata contro la stanza di adesso: una
  /// proposta superata non entra.
  Future<List<SceneIssue>> acceptProposal(RoomProposal proposal) => _enqueue(
    () async {
      if (_blocked() case final b?) return b;
      if (!isSafeLayerId(proposal.id) ||
          _state.agentLayers.any((l) => l.id == proposal.id)) {
        return const [SceneIssue(null, 'Questa proposta è già nella stanza.')];
      }
      final issues = checkAgent(proposal.ops);
      if (issues.isNotEmpty) return issues;
      return _commit(
        _state.accept(
          SceneLayer(
            id: proposal.id,
            origin: AgentOrigin(runId: proposal.id, model: proposal.model),
            reason: proposal.rationale,
            acceptedAt: proposal.createdAt,
            ops: proposal.ops,
          ),
        ),
        author: 'agent',
        reason: proposal.rationale,
        event: {
          'op': 'accept',
          'layer': proposal.id,
          'count': proposal.ops.length,
        },
      );
    },
  );

  /// Accende o spegne il contributo [id] dell'agente. Non se farebbe
  /// nascere un problema che la stanza di adesso non ha.
  Future<List<SceneIssue>> setLayerEnabled(String id, bool enabled) =>
      _enqueue(() async {
        if (_blocked() case final b?) return b;
        final next = _state.toggle(id, enabled);
        final fresh = _freshProblems(next);
        if (fresh.isNotEmpty) {
          return [SceneIssue(null, 'Non si può: ${fresh.first}')];
        }
        return _commit(
          next,
          author: 'user',
          reason: enabled ? 'contributo acceso' : 'contributo spento',
          event: {'op': 'layer', 'layer': id, 'enabled': enabled},
        );
      });

  /// Toglie il contributo [id] dell'agente dalla stanza.
  Future<List<SceneIssue>> dropLayer(String id) => _enqueue(() async {
    if (_blocked() case final b?) return b;
    final next = _state.drop(id);
    final fresh = _freshProblems(next);
    if (fresh.isNotEmpty) {
      return [SceneIssue(null, 'Non si può: ${fresh.first}')];
    }
    return _commit(
      next,
      author: 'user',
      reason: 'contributo tolto',
      event: {'op': 'drop', 'layer': id},
    );
  });

  Future<List<SceneIssue>> _undoTo(WorkspaceState next) async {
    final fresh = _freshProblems(next);
    if (fresh.isNotEmpty) {
      return [SceneIssue(null, 'Annullare non si può: ${fresh.first}')];
    }
    return _commit(
      next,
      author: 'user',
      reason: 'annulla',
      event: const {'op': 'undo'},
    );
  }

  /// Un oggetto nuovo nel primo posto libero vicino a dove dice la sua
  /// `Placement` (o davanti al Core). L'id è [entity.id] o il primo libero
  /// che comincia così.
  Future<List<SceneIssue>> addEntity(
    SceneEntity entity, {
    String reason = 'aggiunto dal Catalogo',
  }) => _enqueue(() => _add(entity, reason));

  Future<List<SceneIssue>> _add(SceneEntity entity, String reason) async {
    if (_blocked() case final b?) return b;
    // Un modello della libreria che nessuno nella stanza usa non è ancora
    // letto: il validatore non lo conoscerebbe (una creazione del catalogo,
    // la copia di un modello).
    if (entity.get<MeshRef>() case final m?
        when isAssetId(m.assetId) && !_models.containsKey(m.assetId)) {
      try {
        _addModel(m.assetId, await _store.readModel(m.assetId));
      } on AssetFormatException catch (e) {
        return [SceneIssue(null, e.message)];
      } catch (_) {
        return [
          SceneIssue(
            null,
            modelUnreadableNotice(_modelName(m.assetId), l10n: _t),
          ),
        ];
      }
    }
    final id = freshId(entity.id, resolve(_state).entities.keys);
    // Il secondo cubo è «Cubo 2», come il suo id; una postazione no: il suo
    // nome è quello dell'agente.
    final named = SceneEntity(
      id: id,
      name: entity.get<Workstation>() != null
          ? entity.name
          : nameForId(entity.name, entity.id, id),
      components: entity.components.values,
    );
    final start = named.get<Placement>() ?? defaultPlacementFor(named, _shapes);
    bool fits(Placement p) =>
        _validate([AddEntity(named.withComponent(p))]).isEmpty;
    // Un pannello cerca posto alle pareti, non sul pavimento.
    final spot = switch (named.get<WallPanel>()) {
      final panel? => wallSpot(start, panel, fits),
      null => freeSpot(start, fits),
    };
    if (spot == null) {
      // Il perché, dalla posizione di partenza: troppi oggetti, troppo
      // grande, o semplicemente nessun posto.
      // Un limite superato viene prima: spostare non lo risolve, e dire
      // «si compenetra» alla tredicesima postazione sarebbe falso.
      final why = _validate([AddEntity(named.withComponent(start))]);
      final over = [
        for (final i in why)
          if (i.budget != null) i,
      ];
      return over.isNotEmpty
          ? over
          : why.isNotEmpty
          ? why
          : const [SceneIssue(null, 'Non c\'è un posto libero nella stanza.')];
    }
    return _apply(AddEntity(named.withComponent(spot)), reason);
  }

  // --- Lotti: più modifiche, una sola in cronologia e in Annulla.

  /// Comincia un lotto sulla stanza di adesso.
  SceneBatch beginBatch(String label) => SceneBatch._(label, _state.seq);

  /// La stanza con [ops] in cima, come se fossero già fatte.
  ResolvedScene _withOps(List<SceneOp> ops) => resolveLayers([
    kBaseRoom,
    ..._state.agentLayers.where((l) => l.enabled),
    _state.user,
    SceneLayer(id: '_lotto', origin: const UserOrigin(), ops: ops),
  ]);

  /// Mette da parte nel lotto [b] l'oggetto [entity], come lo metterebbe
  /// [addEntity]: id libero (anche rispetto a quelli del lotto), nome
  /// numerato (una postazione tiene il suo), e il primo posto libero
  /// vicino alla sua `Placement` spostata di [delta], contro la stanza più
  /// le modifiche già nel lotto. Niente si scrive: lo fa [commitBatch].
  /// Restituisce i problemi; vuoto = messo da parte.
  List<SceneIssue> stage(
    SceneBatch b,
    SceneEntity entity, {
    Vec3 delta = Vec3.zero,
  }) {
    if (_blocked() case final why?) return why;
    final (named, start) = _staged(entity, delta, _takenBy(b._ops));
    List<SceneIssue> at(Placement p) =>
        _validate([...b._ops, AddEntity(named.withComponent(p))]);
    final spot = freeSpot(start, (p) => at(p).isEmpty);
    if (spot == null) {
      // Come [addEntity]: un limite superato prima di «si compenetra».
      final why = at(start);
      final over = [
        for (final i in why)
          if (i.budget != null) i,
      ];
      return over.isNotEmpty
          ? over
          : why.isNotEmpty
          ? why
          : const [SceneIssue(null, 'Non c\'è un posto libero nella stanza.')];
    }
    b._ops.add(AddEntity(named.withComponent(spot)));
    return const [];
  }

  /// Gli id già presi con [ops] in cima alla stanza: quelli della stanza e
  /// quelli che [ops] toccano (anche uno tolto: dentro un lotto un id non
  /// si riusa).
  Set<String> _takenBy(List<SceneOp> ops) => {
    ..._withOps(ops).entities.keys,
    for (final o in flatOps(ops)) o.entityId,
  };

  /// [entity] come lo mette un lotto: id libero rispetto a [taken], nome
  /// numerato come l'id (una postazione tiene il suo), e la posizione di
  /// partenza spostata di [delta].
  (SceneEntity, Placement) _staged(
    SceneEntity entity,
    Vec3 delta,
    Set<String> taken,
  ) {
    final id = freshId(entity.id, taken);
    final named = SceneEntity(
      id: id,
      name: entity.get<Workstation>() != null
          ? entity.name
          : nameForId(entity.name, entity.id, id),
      components: entity.components.values,
    );
    final placed =
        named.get<Placement>() ?? defaultPlacementFor(named, _knownShapes);
    if (delta == Vec3.zero) return (named, placed);
    // Lo spostamento di un gruppo, senza la griglia: le distanze fra gli
    // oggetti restano quelle di prima (al micron, niente code nei file).
    double r6(double v) => (v * 1e6).roundToDouble() / 1e6;
    return (
      named,
      Placement(
        pos: Vec3(
          r6(placed.pos.x + delta.x),
          r6(placed.pos.y + delta.y),
          r6(placed.pos.z + delta.z),
        ),
        rotY: placed.rotY,
        scale: placed.scale,
      ),
    );
  }

  /// Cosa non andrebbe mettendo nel lotto [b] tutti gli [entities]
  /// spostati di [delta], esattamente lì (senza cercare un posto), tutti
  /// insieme: un controllo solo. Per [groupSpot]: le copie di un gruppo
  /// stanno o tutte o nessuna.
  List<SceneIssue> checkStaged(
    SceneBatch b,
    List<SceneEntity> entities, {
    Vec3 delta = Vec3.zero,
  }) {
    if (_blocked() case final why?) return why;
    final taken = _takenBy(b._ops);
    final adds = <SceneOp>[];
    for (final e in entities) {
      final (named, start) = _staged(e, delta, taken);
      taken.add(named.id);
      adds.add(AddEntity(named.withComponent(start)));
    }
    return checkAll([...b._ops, ...adds]);
  }

  /// Mette da parte [op] nel lotto [b] così com'è: la controlla
  /// [commitBatch], insieme a tutte le altre.
  void stageOp(SceneBatch b, SceneOp op) => b._ops.add(op);

  /// Gli oggetti che il lotto [b] aggiunge, già al loro posto: l'anteprima
  /// (i fantasmi) prima della conferma.
  List<SceneEntity> previewOf(SceneBatch b) {
    final scene = _withOps(b._ops);
    final seen = <String>{};
    return [
      for (final o in flatOps(b._ops))
        if (o is AddEntity && seen.add(o.entityId)) ?scene.entities[o.entityId],
    ];
  }

  /// Scrive il lotto [b] come una modifica sola ([GroupOp] con la sua
  /// etichetta), in coda come ogni modifica. Controllato tutto insieme,
  /// sullo stato finale. Se la stanza è cambiata da [beginBatch] non
  /// scrive niente e lo dice; un lotto vuoto non scrive niente.
  Future<List<SceneIssue>> commitBatch(SceneBatch b, {String reason = ''}) =>
      _enqueue(() async {
        if (_blocked() case final why?) return why;
        if (b._ops.isEmpty) return const [];
        if (_state.seq != b._seq) {
          return [
            SceneIssue(
              null,
              'La stanza è cambiata mentre preparavo «${b.label}»: riprova.',
            ),
          ];
        }
        return _apply(GroupOp(b.label, b._ops), reason);
      });

  /// Importa un `.glb` nella libreria e lo mette nella stanza, adattato a
  /// stare in 1,5 m. Un file che non va dà il perché, in italiano.
  Future<List<SceneIssue>> importModel(Uint8List bytes, String fileName) async {
    if (_blocked() case final b?) return b;
    final AssetInfo info;
    try {
      final result = await _store.importAsset(bytes, fileName);
      info = result.info;
      _addModel(info.id, result.model);
    } on AssetFormatException catch (e) {
      return [SceneIssue(null, e.message)];
    } catch (e) {
      return [SceneIssue(null, modelImportFailedWords(e, l10n: _t))];
    }
    if (!_library.any((a) => a.id == info.id)) {
      _library = List.unmodifiable([..._library, info]);
    }
    return placeAsset(info);
  }

  /// Mette un `.glb` nella libreria senza posarlo nella stanza, per farne
  /// l'avatar di una postazione. Restituisce la sua impronta, o il perché
  /// di un no.
  Future<({String? id, List<SceneIssue> issues})> importAvatar(
    Uint8List bytes,
    String fileName,
  ) async {
    if (_blocked() case final b?) return (id: null, issues: b);
    try {
      final result = await _store.importAsset(bytes, fileName);
      final info = result.info;
      _addModel(info.id, result.model);
      if (!_library.any((a) => a.id == info.id)) {
        _library = List.unmodifiable([..._library, info]);
      }
      return (id: info.id, issues: const <SceneIssue>[]);
    } on AssetFormatException catch (e) {
      return (id: null, issues: [SceneIssue(null, e.message)]);
    } catch (e) {
      return (
        id: null,
        issues: [SceneIssue(null, modelImportFailedWords(e, l10n: _t))],
      );
    }
  }

  // --- File di condivisione: una creazione da un file, o in un file.

  /// Legge una creazione da un file scelto dalla persona ([decodeShare], in
  /// un isolate). Non scrive niente. Uno schema più nuovo è un
  /// `NewerSchemaException`, un file che non va un [FormatException].
  Future<ShareRead> readShare(Uint8List bytes) => _store.readShare(bytes);

  /// Prepara la posa di [read]: gli oggetti in un lotto, spostati tutti
  /// insieme nel primo posto dove ci stanno tutti ([groupSpot]), con id
  /// liberi e nomi numerati, controllati dal validatore coi modelli della
  /// creazione. Niente si scrive, nemmeno in libreria: lo fa
  /// [importShare]. Null e il perché se non si può.
  ({SharePreview? preview, List<SceneIssue> issues}) prepareShare(
    ShareRead read,
  ) {
    if (_blocked() case final why?) return (preview: null, issues: why);
    if (read.entities.isEmpty) {
      return (
        preview: null,
        issues: [
          SceneIssue(
            null,
            'Nella creazione «${read.name}» non resta niente da mettere.',
          ),
        ],
      );
    }
    _pendingShapes = {
      for (final m in read.models.entries)
        if (!_shapes.containsKey(m.key))
          m.key: AssetShape(m.value.model.size, m.value.model.triangles),
    };
    try {
      final batch = beginBatch('Metti «${read.name}»');
      final starts = [
        for (final e in read.entities)
          e.get<Placement>() ?? defaultPlacementFor(e, _knownShapes),
      ];
      final delta = groupSpot(
        starts,
        (d) => checkStaged(batch, read.entities, delta: d).isEmpty,
      );
      if (delta == null) {
        // Un limite superato prima del posto: spostare non lo risolve. Poi
        // quello che nessuno spostamento sistema (sotto il pavimento,
        // troppo alto): solo se resta da dire «si compenetra», il posto.
        final why = checkStaged(batch, read.entities);
        final over = [
          for (final i in why)
            if (i.budget != null) i,
        ];
        final stuck = [
          for (final i in why)
            if (!i.message.startsWith('si compenetra')) i,
        ];
        return (
          preview: null,
          issues: over.isNotEmpty
              ? over
              : stuck.isNotEmpty
              ? stuck
              : [
                  SceneIssue(
                    null,
                    'Non c\'è posto per «${read.name}»: libera un po\' la '
                    'stanza.',
                  ),
                ],
        );
      }
      for (final e in read.entities) {
        final issues = stage(batch, e, delta: delta);
        if (issues.isNotEmpty) return (preview: null, issues: issues);
      }
      return (
        preview: SharePreview._(
          batch: batch,
          name: read.name,
          ghosts: List.unmodifiable(previewOf(batch)),
          models: read.models,
          dropped: read.dropped,
        ),
        issues: const [],
      );
    } finally {
      _pendingShapes = const {};
    }
  }

  /// Posa la creazione di [p]: prima i suoi modelli nella libreria
  /// (`importAsset`, che li rilegge di nuovo), poi gli oggetti in un lotto
  /// solo ([commitBatch]): Ctrl+Z li toglie tutti, i modelli restano nella
  /// libreria.
  Future<List<SceneIssue>> importShare(
    SharePreview p, {
    String reason = '',
  }) async {
    if (_blocked() case final b?) return b;
    for (final m in p.models.entries) {
      try {
        final result = await _store.importAsset(
          m.value.bytes,
          '${m.value.name}.glb',
        );
        _addModel(result.info.id, result.model);
        if (!_library.any((a) => a.id == result.info.id)) {
          _library = List.unmodifiable([..._library, result.info]);
        }
      } on AssetFormatException catch (e) {
        return [SceneIssue(null, 'Il modello «${m.value.name}»: ${e.message}')];
      } catch (e) {
        return [
          SceneIssue(
            null,
            modelImportFailedWords(e, name: m.value.name, l10n: _t),
          ),
        ];
      }
    }
    final issues = await commitBatch(
      p.batch,
      reason: reason.isEmpty ? 'creazione «${p.name}» da un file' : reason,
    );
    // La libreria è cambiata anche se il lotto non si è scritto.
    if (issues.isNotEmpty && mounted) _publish();
    return issues;
  }

  /// [entities] in un file di condivisione col nome [name], coi modelli
  /// che usano letti dalla libreria e ricontrollati ([WorkspaceStore.readModelBytes]).
  /// Una postazione non si esporta; un modello che non si legge lo dice.
  Future<({Uint8List? bytes, String? why})> exportShare(
    String name,
    List<SceneEntity> entities,
  ) async {
    if (entities.any((e) => e.get<Workstation>() != null)) {
      return (
        bytes: null,
        why:
            'Una postazione non si esporta: lega un agente di questa macchina.',
      );
    }
    final models = <String, ShareModel>{};
    for (final e in entities) {
      final mesh = e.get<MeshRef>();
      if (mesh == null || models.containsKey(mesh.assetId)) continue;
      try {
        final bytes = await _store.readModelBytes(mesh.assetId);
        final info = _library.where((a) => a.id == mesh.assetId).firstOrNull;
        models[mesh.assetId] = (
          name: info?.name ?? 'Modello ${mesh.assetId.substring(0, 8)}',
          bytes: bytes,
        );
      } on AssetFormatException catch (err) {
        return (
          bytes: null,
          why:
              'Il modello di «$name» non si legge (${err.message}): non la '
              'esporto.',
        );
      } catch (err) {
        return (
          bytes: null,
          why:
              'Il modello di «$name» non si legge (${problemWords(err, l10n: _t)}): non '
              'la esporto.',
        );
      }
    }
    return (
      bytes: encodeShare(name: name, entities: entities, models: models),
      why: null,
    );
  }

  /// Mette nella stanza un modello della libreria.
  Future<List<SceneIssue>> placeAsset(AssetInfo info) async {
    if (!_models.containsKey(info.id)) {
      try {
        _addModel(info.id, await _store.readModel(info.id));
      } on AssetFormatException catch (e) {
        return [SceneIssue(null, e.message)];
      } catch (_) {
        return [SceneIssue(null, modelUnreadableNotice(info.name, l10n: _t))];
      }
    }
    final base = slugFor(info.name, fallback: 'modello');
    return addEntity(
      SceneEntity(id: base, name: info.name, components: [MeshRef(info.id)]),
      reason: 'modello «${info.name}»',
    );
  }
}

/// Dove parte un oggetto nuovo senza posizione: davanti al Core, appoggiato
/// a terra, con una scala che fa stare un modello in 1,5 m (e ne ingrandisce
/// uno minuscolo fino a mezzo metro).
Placement defaultPlacementFor(SceneEntity e, Map<String, AssetShape> assets) {
  final mesh = meshShapeOf(e, assets);
  final size = baseSizeOf(e, assets);
  var scale = 1.0;
  if (mesh != null) {
    final biggest = math.max(size.x, math.max(size.y, size.z));
    if (biggest > 1.5) scale = 1.5 / biggest;
    if (biggest < 0.2) scale = 0.5 / biggest;
    // Verso il basso sul passo: mai più grande di quanto si voleva.
    scale = ((scale / kScaleStep).floorToDouble() * kScaleStep).clamp(
      kScaleStep,
      4.0,
    );
    scale = (scale * 1e6).roundToDouble() / 1e6;
  }
  // Mezzo decimo di millimetro sopra il pavimento: l'arrotondamento non lo
  // fa mai finire sotto.
  final y = ((math.max(size.y, 0.002) * scale / 2) * 1e4).ceilToDouble() / 1e4;
  return Placement(pos: Vec3(0, y, 2.5), scale: scale);
}

/// Un id valido da un nome: minuscole senza accenti, cifre, trattini.
String slugFor(String name, {required String fallback}) {
  const accents = {
    'à': 'a', 'á': 'a', 'è': 'e', 'é': 'e', 'ì': 'i', 'í': 'i', //
    'ò': 'o', 'ó': 'o', 'ù': 'u', 'ú': 'u',
  };
  final lower = name.toLowerCase().split('').map((c) => accents[c] ?? c).join();
  var slug = lower
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.length > 30) {
    slug = slug.substring(0, 30).replaceAll(RegExp(r'-+$'), '');
  }
  return isValidEntityId(slug) ? slug : fallback;
}

final workspaceSceneProvider =
    StateNotifierProvider<WorkspaceSceneController, WorkspaceSceneView>(
      (ref) => WorkspaceSceneController(
        ref.watch(roomStoreProvider),
        ref.read(boardTileTypeIdsProvider),
        l10n: () => ref.read(appL10nProvider),
      ),
    );

/// La stanza [id] letta dal disco, per l'anteprima di «Tutte le stanze»:
/// si legge soltanto, nessuno le manda modifiche. Quella che si guarda ha
/// già il suo [workspaceSceneProvider].
final roomPreviewProvider = StateNotifierProvider.autoDispose
    .family<WorkspaceSceneController, WorkspaceSceneView, String>(
      (ref, id) => WorkspaceSceneController(
        ref.watch(workspaceStoreProvider).forRoom(id),
        ref.read(boardTileTypeIdsProvider),
        l10n: () => ref.read(appL10nProvider),
      ),
    );
