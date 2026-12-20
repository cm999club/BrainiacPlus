import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../assets/asset_info.dart';
import '../assets/glb_reader.dart';
import 'capped_read.dart';
import 'personal_catalog.dart';
import 'rooms_index.dart';
import 'share_file.dart';
import '../math/vec3.dart';
import '../agent/room_proposal.dart';
import '../scene/components.dart' show Workstation;
import '../scene/layers.dart';
import '../scene/scene_codec.dart';
import '../scene/scene_ops.dart' show UnknownOpException;
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Perché la stanza è in sola lettura. Con più cause vale la prima, in
/// quest'ordine: un collegamento simbolico, un file di una versione più
/// nuova, una modifica che questa versione non conosce, un file rovinato
/// che non si sposta, un file che non si legge.
enum ReadOnlyReason { symlink, newerSchema, newerOp, unmovable, unreadable }

/// Com'è andata la lettura della stanza.
class WorkspaceLoad {
  final WorkspaceState state;

  /// Cosa la persona deve sapere: un file rovinato messo da parte, un file
  /// di una versione più nuova, un collegamento simbolico rifiutato.
  final List<String> notices;

  /// Perché la stanza non si salva; null se si salva.
  final ReadOnlyReason? readOnlyReason;

  /// Vero quando salvare perderebbe qualcosa (un file più nuovo) o
  /// scriverebbe dove non si deve (un collegamento simbolico): la stanza si
  /// mostra, non si salva.
  bool get readOnly => readOnlyReason != null;

  const WorkspaceLoad(
    this.state, {
    this.notices = const [],
    this.readOnlyReason,
  });
}

/// Com'è andata la lettura di «Il mio catalogo».
class CatalogLoad {
  final List<CatalogItem> items;
  final List<String> notices;

  /// Vero quando salvare perderebbe qualcosa o scriverebbe dove non si
  /// deve: il catalogo si mostra, non si cambia.
  final bool readOnly;

  /// Quante voci del file sono rimaste fuori da [items]: il primo
  /// salvataggio mette da parte il file com'era prima di riscriverlo.
  final int skipped;

  const CatalogLoad(
    this.items, {
    this.notices = const [],
    this.readOnly = false,
    this.skipped = 0,
  });
}

/// Il tetto ai file JSON della stanza che si leggono sull'isolate della UI:
/// l'indice, le modifiche della persona, gli strati, il manifest dei modelli
/// e «Il mio catalogo». Un comando `run` di un agente può gonfiarli; oltre il
/// tetto il file non si legge tutto e si mette da parte come `*.bad-<ms>`,
/// con un avviso («è troppo grande»), come un JSON che non si legge.
///
/// Sta sopra il file più grande che lo store stesso può scrivere, con margine:
/// i tetti degli strati sono per numero di modifiche, non per byte. Il caso
/// peggiore (ricavato in `workspace_store_test.dart`, «lo strato più grande che
/// si può salvare», da 1, 2 e 3 modifiche salvate): [kMaxLayerOps] = 5000
/// modifiche, ognuna in un lotto suo con l'etichetta più lunga, ognuna un
/// oggetto con tutti i componenti ammessi insieme (arredo da
/// [kFurnitureMaxParts] parti, postazione col percorso di 512 caratteri, nome e
/// scritta da 80) e ogni testo fatto del carattere che costa di più nel JSON
/// (un surrogato da solo, 6 byte), salvato indentato: circa 12 KB a modifica,
/// 60 775 122 byte in tutto (58,0 MiB). 96 MiB (100 663 296 byte) lo tengono
/// con 1,66 volte di margine. Una stanza vera ne pesa una piccola parte; il
/// tetto ferma i file gonfiati senza fine, non rende istantaneo un file vicino
/// al tetto.
const int kMaxStoreJsonBytes = 96 * 1024 * 1024;

/// Il tetto a un'immagine di sfondo.
const int kMaxBackgroundBytes = 16 * 1024 * 1024;

/// «png», «jpg» o «webp» dai primi byte di [bytes]; null se non è una di
/// queste immagini.
String? backgroundKindOf(Uint8List bytes) {
  bool starts(List<int> magic, [int at = 0]) {
    if (bytes.length < at + magic.length) return false;
    for (var i = 0; i < magic.length; i++) {
      if (bytes[at + i] != magic[i]) return false;
    }
    return true;
  }

  if (starts(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return 'png';
  }
  if (starts(const [0xFF, 0xD8, 0xFF])) return 'jpg';
  if (starts(const [0x52, 0x49, 0x46, 0x46]) &&
      starts(const [0x57, 0x45, 0x42, 0x50], 8)) {
    return 'webp';
  }
  return null;
}

/// Com'è andata la lettura dell'elenco delle stanze.
class RoomsLoad {
  final RoomsIndex index;
  final List<String> notices;
  final bool readOnly;

  /// C'era un file dell'elenco (anche illeggibile).
  final bool exists;

  const RoomsLoad(
    this.index, {
    this.notices = const [],
    this.readOnly = false,
    this.exists = false,
  });
}

/// L'unico che scrive la stanza su disco, in `~/.brainiac/workspace3d/`.
///
/// Fuori da ogni progetto, come `approvals.json`: dentro un progetto
/// l'agente o un repo clonato potrebbero scriverci. Ogni scrittura va in un
/// file temporaneo e poi si rinomina; una sola alla volta. Ogni lettura
/// ripassa dal codec: un file rovinato si mette da parte come
/// `*.bad-<ms>`, mai cancellato, e la stanza riparte da quello che resta.
class WorkspaceStore {
  final String root;

  /// Dove stanno i file di questa stanza: [root] per la principale,
  /// `rooms/<id>/` per le altre. Modelli, sfondi e catalogo restano in
  /// [root], di tutte le stanze.
  final String _scene;
  final DateTime Function() _now;

  Future<void> _queue = Future.value();

  /// L'ultima lettura ha detto di non salvare ([WorkspaceLoad.readOnly]).
  bool _readOnly = false;

  /// Chi decodifica le texture dei modelli; senza, i modelli si leggono
  /// coi soli colori base.
  final TextureDecoder? textureDecoder;

  WorkspaceStore({String? home, DateTime Function()? now, this.textureDecoder})
    : root = p.join(home ?? userHomeDir() ?? '', '.brainiac', 'workspace3d'),
      _scene = p.join(home ?? userHomeDir() ?? '', '.brainiac', 'workspace3d'),
      _now = now ?? DateTime.now;

  WorkspaceStore._room(WorkspaceStore base, String id)
    : root = base.root,
      _scene = p.join(base.root, 'rooms', id),
      _now = base._now,
      textureDecoder = base.textureDecoder;

  /// Lo store della stanza [id]: la principale è questo stesso store, le
  /// altre scrivono in `rooms/<id>/` e condividono modelli e catalogo.
  WorkspaceStore forRoom(String id) {
    if (id == kMainRoomId) return this;
    if (!isRoomId(id)) {
      throw ArgumentError.value(id, 'id', 'non è un id di stanza');
    }
    return _roomStores[id] ??= WorkspaceStore._room(this, id);
  }

  final _roomStores = <String, WorkspaceStore>{};

  String get _index => p.join(_scene, 'state.json');
  String get _user => p.join(_scene, 'user.json');
  String get _log => p.join(_scene, 'oplog.jsonl');
  String _layer(String id) => p.join(_scene, 'layers', '$id.json');

  /// Il primo collegamento simbolico sulla strada per [path], da
  /// `~/.brainiac` in giù; null se non ce n'è.
  String? _linkOnPath(String path) {
    final brainiac = p.dirname(root);
    var current = brainiac;
    final rest = p.split(p.relative(path, from: brainiac));
    if (FileSystemEntity.isLinkSync(current)) return current;
    for (final part in rest) {
      current = p.join(current, part);
      if (FileSystemEntity.isLinkSync(current)) return current;
    }
    return null;
  }

  /// Cosa dire di un file messo da parte: troppo grande o rovinato.
  static String _spoiled(FormatException e) => e is FileTooLargeException
      ? 'è troppo grande (${e.message})'
      : 'era rovinato (${e.message})';

  Future<T> _serial<T>(Future<T> Function() job) {
    final done = _queue.then((_) => job());
    _queue = done.then((_) {}, onError: (_) {});
    return done;
  }

  /// Legge la stanza. Non scrive niente, salvo mettere da parte i file
  /// rovinati.
  Future<WorkspaceLoad> load() => _serial(() async {
    final result = _load();
    _readOnly = result.readOnly;
    return result;
  });

  WorkspaceLoad _load() {
    final notices = <String>[];
    final link = _linkOnPath(_index);
    if (link != null) {
      return WorkspaceLoad(
        WorkspaceState.empty,
        notices: [
          '$link è un collegamento simbolico: la stanza non si legge '
              'né si scrive attraverso di lui.',
        ],
        readOnlyReason: ReadOnlyReason.symlink,
      );
    }
    if (!Directory(_scene).existsSync()) {
      return WorkspaceLoad(WorkspaceState.empty);
    }

    ReadOnlyReason? readOnly;
    // Con più cause vale la prima dell'enum.
    void block(ReadOnlyReason why) {
      final now = readOnly;
      if (now == null || why.index < now.index) readOnly = why;
    }

    // [what] è il soggetto della frase («Il file delle tue modifiche»),
    // [without] cosa manca alla stanza se il file si mette da parte.
    T? read<T>(
      String path,
      T Function(Map<String, Object?>) decode,
      String what,
      String without,
    ) {
      final file = File(path);
      // Il collegamento può stare sul file o su una cartella in mezzo
      // (layers/): in tutti e due i casi non si legge e non si sposta.
      final link = _linkOnPath(path);
      if (link != null) {
        notices.add('$link è un collegamento simbolico: ignorato.');
        block(ReadOnlyReason.symlink);
        return null;
      }
      if (!file.existsSync()) return null;
      try {
        // I byte si decodificano qui: un byte non UTF-8 è un file rovinato
        // (FormatException), non un errore che fa saltare tutta la lettura;
        // così un file oltre il tetto (FileTooLargeException, «è troppo
        // grande»).
        final json = jsonDecode(
          utf8.decode(readCappedSync(file, kMaxStoreJsonBytes)),
        );
        if (json is! Map) throw const FormatException('non è un oggetto JSON');
        return decode(json.cast<String, Object?>());
      } on NewerSchemaException catch (e) {
        notices.add('$what: $e');
        block(ReadOnlyReason.newerSchema);
        return null;
      } on UnknownOpException catch (e) {
        // Una versione più nuova, non un file rovinato: resta dov'è.
        notices.add(
          '$what contiene una modifica che questa versione non conosce '
          '(«${e.op}»): la stanza resta in sola lettura e il file resta '
          'dov\'è.',
        );
        block(ReadOnlyReason.newerOp);
        return null;
      } on FormatException catch (e) {
        final bad = '$path.bad-${_now().millisecondsSinceEpoch}';
        try {
          file.renameSync(bad);
          notices.add(
            '$what ${_spoiled(e)}: l\'ho messo da parte come '
            '${p.basename(bad)}. La stanza riparte senza $without; il file '
            'vecchio resta lì.',
          );
        } on FileSystemException catch (err) {
          // Non riesco a spostarlo: salvare sopra lo perderebbe.
          notices.add(
            '$what ${_spoiled(e)} e non riesco a metterlo da '
            'parte (${err.message}): la stanza resta in sola lettura.',
          );
          block(ReadOnlyReason.unmovable);
        }
        return null;
      } on FileSystemException catch (e) {
        notices.add('$what non si legge (${e.message}).');
        block(ReadOnlyReason.unreadable);
        return null;
      }
    }

    final index = read(
      _index,
      decodeIndex,
      'L\'indice della stanza',
      'gli strati dell\'agente',
    );
    final user = read(
      _user,
      (j) {
        final l = decodeLayer(j);
        // Il file delle modifiche è della persona: un'altra origine, o un
        // altro id, è un file che qualcuno ha scritto a mano.
        if (l.origin is! UserOrigin || l.id != 'user') {
          throw const FormatException('non è lo strato della persona');
        }
        return l;
      },
      'Il file delle tue modifiche',
      'quelle modifiche',
    );
    final layers = <SceneLayer>[];
    for (final entry
        in index?.layers ?? const <({String id, bool enabled})>[]) {
      if (!isSafeLayerId(entry.id)) {
        notices.add('Strato «${entry.id}» con un nome non valido: saltato.');
        continue;
      }
      if (layers.any((l) => l.id == entry.id)) {
        notices.add('Lo strato «${entry.id}» è nell\'indice due volte.');
        continue;
      }
      if (!File(_layer(entry.id)).existsSync() &&
          !FileSystemEntity.isLinkSync(_layer(entry.id))) {
        notices.add('Lo strato «${entry.id}» manca: saltato.');
        continue;
      }
      final layer = read(
        _layer(entry.id),
        (j) {
          final l = decodeLayer(j);
          // Il nome del file decide l'id (è già passato da isSafeLayerId), e
          // uno strato su disco è sempre dell'agente.
          if (l.id != entry.id) {
            throw FormatException('dice di essere «${l.id}»');
          }
          if (l.origin is! AgentOrigin) {
            throw const FormatException('non è uno strato dell\'agente');
          }
          return l;
        },
        'Lo strato «${entry.id}»',
        'quello strato',
      );
      if (layer == null) continue;
      layers.add(layer.copyWith(enabled: entry.enabled));
    }
    if (readOnly case final why?) {
      return WorkspaceLoad(
        WorkspaceState.empty,
        notices: notices,
        readOnlyReason: why,
      );
    }
    return WorkspaceLoad(
      WorkspaceState(agentLayers: layers, user: user, seq: index?.seq ?? 0),
      notices: notices,
    );
  }

  void _writeAtomic(String path, Object json) {
    final link = _linkOnPath(path);
    if (link != null) {
      throw FileSystemException('collegamento simbolico sulla strada', link);
    }
    final tmp = File('$path.tmp');
    if (FileSystemEntity.isLinkSync(tmp.path)) {
      throw FileSystemException('collegamento simbolico', tmp.path);
    }
    tmp.parent.createSync(recursive: true);
    tmp.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(json),
      flush: true,
    );
    tmp.renameSync(path);
  }

  /// Scrive [state]: gli strati, le modifiche della persona, e per ultimo
  /// l'indice — così un'interruzione a metà lascia l'indice di prima, che
  /// punta a file che ci sono tutti.
  Future<void> save(WorkspaceState state) => _serial(() async {
    if (_readOnly) {
      throw StateError(
        'La stanza è in sola lettura: un file più nuovo o un collegamento '
        'simbolico, salvare perderebbe qualcosa.',
      );
    }
    final ids = <String>{};
    for (final l in state.agentLayers) {
      if (!ids.add(l.id)) {
        throw ArgumentError.value(
          l.id,
          'layer.id',
          'due strati con lo stesso id',
        );
      }
      if (!isSafeLayerId(l.id)) {
        throw ArgumentError.value(
          l.id,
          'layer.id',
          'non è un nome di file sicuro',
        );
      }
    }
    Directory(p.join(_scene, 'layers')).createSync(recursive: true);
    for (final l in state.agentLayers) {
      _writeAtomic(_layer(l.id), encodeLayer(l.copyWith(enabled: true)));
    }
    _writeAtomic(_user, encodeLayer(state.user));
    _writeAtomic(_index, encodeIndex(state));
  });

  String get _proposals => p.join(_scene, 'proposals');

  /// Le proposte dell'agente che aspettano in questa stanza, dalla più
  /// vecchia. Un file che non si legge si salta: una proposta non è mai
  /// parte della stanza finché la persona non la accetta.
  Future<List<RoomProposal>> loadProposals() => _serial(() async {
    final dir = Directory(_proposals);
    if (_linkOnPath(_proposals) != null || !dir.existsSync()) return const [];
    final found = <RoomProposal>[];
    for (final f in dir.listSync(followLinks: false).whereType<File>()) {
      final name = p.basename(f.path);
      if (!name.endsWith('.json') ||
          !isProposalId(p.basenameWithoutExtension(name))) {
        continue;
      }
      try {
        final json = jsonDecode(
          utf8.decode(readCappedSync(f, kMaxStoreJsonBytes)),
        );
        if (json is! Map) continue;
        final proposal = RoomProposal.fromJson(json.cast<String, Object?>());
        if (proposal.id == p.basenameWithoutExtension(name)) {
          found.add(proposal);
        }
      } on FormatException {
        continue;
      } on FileSystemException {
        continue;
      }
    }
    found.sort((a, b) {
      final byTime = a.createdAt.compareTo(b.createdAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
    return found;
  });

  /// Mette da parte [proposal]. Non tocca la stanza.
  Future<void> saveProposal(RoomProposal proposal) => _serial(() async {
    if (!isProposalId(proposal.id)) {
      throw ArgumentError.value(proposal.id, 'id', 'non è un id di proposta');
    }
    _writeAtomic(p.join(_proposals, '${proposal.id}.json'), proposal.toJson());
  });

  /// Butta la proposta [id] (accettata o rifiutata); niente se non c'è.
  Future<void> deleteProposal(String id) => _serial(() async {
    if (!isProposalId(id)) return;
    final path = p.join(_proposals, '$id.json');
    if (_linkOnPath(path) != null) return;
    final file = File(path);
    if (file.existsSync()) file.deleteSync();
  });

  String get _assets => p.join(root, 'assets');
  String get _manifest => p.join(_assets, 'manifest.json');
  String _assetPath(String id) => p.join(_assets, '$id.glb');

  /// Mette un `.glb` nella libreria: controllato dal lettore, salvato come
  /// `assets/<sha256>.glb` (una volta sola: lo stesso file importato due
  /// volte è lo stesso asset) e scritto nel manifest. Un file che non va è
  /// un [AssetFormatException] e non lascia niente sul disco.
  Future<({AssetInfo info, GlbModel model})> importAsset(
    Uint8List bytes,
    String fileName,
  ) => _serial(() async {
    if (_readOnly) {
      throw StateError('La stanza è in sola lettura: niente import.');
    }
    final model = await _parseGlb(bytes, decoder: textureDecoder);
    final id = sha256.convert(bytes).toString();
    final path = _assetPath(id);
    final link = _linkOnPath(path);
    if (link != null) {
      throw FileSystemException('collegamento simbolico sulla strada', link);
    }
    if (!File(path).existsSync()) _writeBytesAtomic(path, bytes);
    final (current, _) = _readManifest();
    var info = current.where((a) => a.id == id).firstOrNull;
    if (info == null) {
      final s = model.size;
      info = AssetInfo(
        id: id,
        name: assetNameFrom(fileName),
        triangles: model.triangles,
        size: Vec3(_round(s.x), _round(s.y), _round(s.z)),
        importedAt: _now(),
      );
      _writeAtomic(_manifest, {
        'schemaVersion': 1,
        'assets': [
          for (final a in [...current, info]) a.toJson(),
        ],
      });
    }
    return (info: info, model: model);
  });

  static double _round(double v) => (v * 1e4).roundToDouble() / 1e4;

  /// La libreria: i file `assets/<sha256>.glb` sono la verità, il manifest
  /// dà loro un nome. Un file senza voce entra col nome «Modello …», una
  /// voce senza file si toglie dall'elenco con un avviso.
  Future<AssetLoad> loadAssets() => _serial(() async {
    final link = _linkOnPath(_manifest);
    if (link != null) {
      return AssetLoad(
        const [],
        notices: ['$link è un collegamento simbolico: libreria ignorata.'],
      );
    }
    final dir = Directory(_assets);
    if (!dir.existsSync()) return const AssetLoad([]);
    final (listed, notices) = _readManifest();
    final files = {
      for (final f in dir.listSync())
        if (f is File && f.path.endsWith('.glb'))
          p.basenameWithoutExtension(f.path),
    }..removeWhere((id) => !isAssetId(id));
    final out = <AssetInfo>[];
    for (final a in listed) {
      if (files.remove(a.id)) {
        out.add(a);
      } else {
        notices.add('Il modello «${a.name}» non è più nella libreria.');
      }
    }
    for (final id in files.toList()..sort()) {
      out.add(AssetInfo(id: id, name: 'Modello ${id.substring(0, 8)}'));
    }
    return AssetLoad(out, notices: notices);
  });

  /// Il manifest, tollerante: un file rovinato si mette da parte e si
  /// riparte da vuoto (i `.glb` restano).
  (List<AssetInfo>, List<String>) _readManifest() {
    final file = File(_manifest);
    if (!file.existsSync()) return (<AssetInfo>[], <String>[]);
    try {
      final json = jsonDecode(
        utf8.decode(readCappedSync(file, kMaxStoreJsonBytes)),
      );
      final list = json is Map ? json['assets'] : null;
      if (list is! List) throw const FormatException('manca «assets»');
      final seen = <String>{};
      return (
        [
          for (final e in list)
            if (AssetInfo.tryFromJson(e) case final a? when seen.add(a.id)) a,
        ],
        <String>[],
      );
    } on FormatException catch (e) {
      final bad = '$_manifest.bad-${_now().millisecondsSinceEpoch}';
      try {
        file.renameSync(bad);
      } on FileSystemException {
        // Resta dov'è: il prossimo import lo riscrive.
      }
      return (
        <AssetInfo>[],
        ['L\'elenco dei modelli ${_spoiled(e)}: rifatto dai file.'],
      );
    }
  }

  /// Il modello [id], letto dal suo file e ricontrollato: l'impronta dei
  /// byte dev'essere [id], e il lettore dice di sì. Un file cambiato sul
  /// disco è un [AssetFormatException].
  Future<GlbModel> readModel(String id) async => _parseGlb(
    await _readAssetBytes(id),
    expectId: id,
    decoder: textureDecoder,
  );

  /// I byte del modello [id], con gli stessi controlli di [readModel]
  /// (impronta ricalcolata, il lettore dice di sì): quello che finisce in un
  /// file di condivisione è il modello che la stanza disegna.
  Future<Uint8List> readModelBytes(String id) async {
    final bytes = await _readAssetBytes(id);
    await _parseGlb(bytes, expectId: id, decoder: textureDecoder);
    return bytes;
  }

  /// Legge una creazione da un file di condivisione ([decodeShare]) in un
  /// isolate a parte: fino a 48 MB di JSON e i modelli riletti non fermano
  /// i fotogrammi. Non scrive niente: la libreria cambia solo alla posa.
  Future<ShareRead> readShare(Uint8List bytes) => _decodeShareApart(bytes);

  Future<Uint8List> _readAssetBytes(String id) async {
    if (!isAssetId(id)) throw AssetFormatException('«$id» non è un asset.');
    final path = _assetPath(id);
    if (_linkOnPath(path) != null) {
      throw const AssetFormatException(
        'Il modello passa da un collegamento simbolico: non lo leggo.',
      );
    }
    final file = File(path);
    if (!file.existsSync()) {
      throw const AssetFormatException('Il modello non è nella libreria.');
    }
    // Al massimo un byte oltre il tetto, qualunque cosa sia il file nel
    // momento in cui lo si legge (anche se è cambiato dopo un controllo
    // della lunghezza).
    final raf = await file.open();
    final Uint8List bytes;
    try {
      bytes = await raf.read(kMaxGlbBytes + 1);
    } finally {
      await raf.close();
    }
    if (bytes.length > kMaxGlbBytes) {
      throw const AssetFormatException('Il file del modello è troppo grande.');
    }
    return bytes;
  }

  void _writeBytesAtomic(String path, Uint8List bytes) {
    final tmp = File('$path.tmp');
    if (FileSystemEntity.isLinkSync(tmp.path)) {
      throw FileSystemException('collegamento simbolico', tmp.path);
    }
    tmp.parent.createSync(recursive: true);
    tmp.writeAsBytesSync(bytes, flush: true);
    tmp.renameSync(path);
  }

  String get _rooms => p.join(root, 'rooms.json');
  String get _backgrounds => p.join(root, 'backgrounds');

  /// Vero quando l'elenco delle stanze non si deve riscrivere: un
  /// collegamento simbolico, un file più nuovo o che non si legge.
  bool _roomsReadOnly = false;

  /// Legge l'elenco delle stanze. Senza file c'è solo la principale; un
  /// file rovinato si mette da parte come `rooms.json.bad-<ms>` (le
  /// cartelle delle stanze restano sul disco).
  Future<RoomsLoad> loadRooms() => _serial(() async {
    final result = _loadRooms();
    _roomsReadOnly = result.readOnly;
    return result;
  });

  RoomsLoad _loadRooms() {
    final link = _linkOnPath(_rooms);
    if (link != null) {
      return RoomsLoad(
        RoomsIndex.initial,
        notices: [
          '$link è un collegamento simbolico: l\'elenco delle stanze non si '
              'legge né si scrive attraverso di lui.',
        ],
        readOnly: true,
      );
    }
    final file = File(_rooms);
    if (!file.existsSync()) return const RoomsLoad(RoomsIndex.initial);
    try {
      return RoomsLoad(
        RoomsIndex.fromJson(
          jsonDecode(utf8.decode(readCappedSync(file, 1024 * 1024))),
        ),
        exists: true,
      );
    } on RoomsNewerSchema catch (e) {
      return RoomsLoad(
        RoomsIndex.initial,
        notices: [
          'L\'elenco delle stanze è stato salvato da una versione più nuova '
              'di BrainiacPlus (schema ${e.version}): qui mostro solo la '
              'stanza principale e non lo cambio.',
        ],
        readOnly: true,
        exists: true,
      );
    } on FormatException catch (e) {
      final bad = '$_rooms.bad-${_now().millisecondsSinceEpoch}';
      try {
        file.renameSync(bad);
        return RoomsLoad(
          RoomsIndex.initial,
          notices: [
            'L\'elenco delle stanze ${_spoiled(e)}: l\'ho messo da parte '
                'come ${p.basename(bad)}. Resta la stanza principale; le '
                'altre stanze sono ancora sul disco.',
          ],
        );
      } on FileSystemException catch (err) {
        return RoomsLoad(
          RoomsIndex.initial,
          notices: [
            'L\'elenco delle stanze ${_spoiled(e)} e non riesco a metterlo '
                'da parte (${err.message}).',
          ],
          readOnly: true,
          exists: true,
        );
      }
    } on FileSystemException catch (e) {
      return RoomsLoad(
        RoomsIndex.initial,
        notices: ['L\'elenco delle stanze non si legge (${e.message}).'],
        readOnly: true,
        exists: true,
      );
    }
  }

  /// Scrive l'elenco delle stanze.
  Future<void> saveRooms(RoomsIndex index) => _serial(() async {
    if (_roomsReadOnly) {
      throw StateError('L\'elenco delle stanze è in sola lettura.');
    }
    final link = _linkOnPath(_rooms);
    if (link != null) {
      throw FileSystemException('collegamento simbolico sulla strada', link);
    }
    _writeAtomic(_rooms, index.toJson());
  });

  /// Gli id che una stanza nuova non può prendere: una cartella con quel
  /// nome c'è già in `rooms/` (anche di una stanza tolta dall'elenco).
  Future<Set<String>> roomFolders() => _serial(() async {
    final dir = Directory(p.join(root, 'rooms'));
    if (_linkOnPath(dir.path) != null || !dir.existsSync()) return {};
    return {
      for (final e in dir.listSync(followLinks: false)) p.basename(e.path),
    };
  });

  /// Mette un'immagine fra gli sfondi, come `backgrounds/<sha256>.<est>`, e
  /// ne restituisce il nome. Solo PNG, JPEG e WebP (riconosciuti dai primi
  /// byte, non dal nome), al massimo [kMaxBackgroundBytes].
  Future<String> importBackground(Uint8List bytes) => _serial(() async {
    if (bytes.length > kMaxBackgroundBytes) {
      throw FormatException(
        'L\'immagine pesa ${(bytes.length / 1048576).toStringAsFixed(1)} MB: '
        'al massimo ${kMaxBackgroundBytes ~/ 1048576} MB.',
      );
    }
    final ext = backgroundKindOf(bytes);
    if (ext == null) {
      throw const FormatException('Non è un\'immagine PNG, JPEG o WebP.');
    }
    final name = '${sha256.convert(bytes)}.$ext';
    final path = p.join(_backgrounds, name);
    final link = _linkOnPath(path);
    if (link != null) {
      throw FileSystemException('collegamento simbolico sulla strada', link);
    }
    if (!File(path).existsSync()) _writeBytesAtomic(path, bytes);
    return name;
  });

  /// I byte dello sfondo [name]; null se non c'è, non è un nome nostro o
  /// passa da un collegamento simbolico.
  Future<Uint8List?> readBackground(String name) => _serial(() async {
    if (!isBackgroundName(name)) return null;
    final path = p.join(_backgrounds, name);
    if (_linkOnPath(path) != null) return null;
    final file = File(path);
    if (!file.existsSync()) return null;
    try {
      return readCappedSync(file, kMaxBackgroundBytes);
    } on Exception {
      return null;
    }
  });

  String get _catalog => p.join(root, 'catalog.json');

  /// Com'è andata l'ultima lettura del catalogo: null finché non si è
  /// letto (e allora non si salva: sopra un file più nuovo si perderebbe
  /// qualcosa), vero se è in sola lettura.
  bool? _catalogReadOnly;

  /// Vero quando l'ultima lettura ha saltato delle voci: prima di
  /// riscrivere il file lo si copia in `catalog.json.bad-<ms>`, così una
  /// voce saltata non si perde mai.
  bool _catalogSkipped = false;

  /// Legge «Il mio catalogo». Un file rovinato si mette da parte come
  /// `catalog.json.bad-<ms>` e si riparte vuoti; un collegamento simbolico
  /// o un file di una versione più nuova lo lasciano in sola lettura.
  Future<CatalogLoad> loadCatalog() => _serial(() async {
    final result = _loadCatalog();
    _catalogReadOnly = result.readOnly;
    _catalogSkipped = result.skipped > 0;
    return result;
  });

  CatalogLoad _loadCatalog() {
    final link = _linkOnPath(_catalog);
    if (link != null) {
      return CatalogLoad(
        const [],
        notices: [
          '$link è un collegamento simbolico: «Il mio catalogo» non si legge '
              'né si scrive attraverso di lui.',
        ],
        readOnly: true,
      );
    }
    final file = File(_catalog);
    if (!file.existsSync()) return const CatalogLoad([]);
    try {
      final json = jsonDecode(
        utf8.decode(readCappedSync(file, kMaxStoreJsonBytes)),
      );
      if (json is! Map) throw const FormatException('non è un oggetto JSON');
      final read = decodeCatalog(json.cast<String, Object?>());
      return CatalogLoad(
        read.items,
        notices: [
          ...read.notices,
          if (read.skipped > 0)
            'Le voci saltate restano nel file: prima di salvare il tuo '
                'catalogo lo copio da parte come catalog.json.bad-…, così '
                'non si perdono.',
        ],
        skipped: read.skipped,
      );
    } on NewerSchemaException catch (e) {
      return CatalogLoad(
        const [],
        notices: [
          '«Il mio catalogo» è stato salvato da una versione più nuova di '
              'BrainiacPlus (schema ${e.version}): qui lo mostro vuoto e non '
              'lo cambio, così non si perde niente.',
        ],
        readOnly: true,
      );
    } on FormatException catch (e) {
      final bad = '$_catalog.bad-${_now().millisecondsSinceEpoch}';
      try {
        file.renameSync(bad);
        return CatalogLoad(
          const [],
          notices: [
            '«Il mio catalogo» ${_spoiled(e)}: l\'ho messo da '
                'parte come ${p.basename(bad)}. Riparte vuoto.',
          ],
        );
      } on FileSystemException catch (err) {
        return CatalogLoad(
          const [],
          notices: [
            '«Il mio catalogo» ${_spoiled(e)} e non riesco a '
                'metterlo da parte (${err.message}): resta in sola lettura.',
          ],
          readOnly: true,
        );
      }
    } on FileSystemException catch (e) {
      return CatalogLoad(
        const [],
        notices: ['«Il mio catalogo» non si legge (${e.message}).'],
        readOnly: true,
      );
    }
  }

  /// Scrive «Il mio catalogo». Solo dopo una lettura che non l'ha lasciato
  /// in sola lettura; mai una postazione, mai oltre [kCatalogMax] voci.
  Future<void> saveCatalog(List<CatalogItem> items) => _serial(() async {
    switch (_catalogReadOnly) {
      case null:
        throw StateError('Il catalogo non è ancora stato letto.');
      case true:
        throw StateError(
          '«Il mio catalogo» è in sola lettura: un file più nuovo o un '
          'collegamento simbolico, salvare perderebbe qualcosa.',
        );
      case false:
    }
    if (items.length > kCatalogMax) {
      throw ArgumentError.value(
        items.length,
        'items',
        'al massimo $kCatalogMax',
      );
    }
    final ids = <String>{};
    for (final i in items) {
      if (i.entity.get<Workstation>() != null) {
        throw ArgumentError.value(i.id, 'items', 'una postazione');
      }
      if (!ids.add(i.id)) {
        throw ArgumentError.value(i.id, 'items', 'due voci con lo stesso id');
      }
    }
    if (_catalogSkipped) {
      // Il file ha voci che questa app ha saltato: riscriverlo le
      // cancellerebbe. Prima una copia, come per un file rovinato; se non
      // riesce, non si salva.
      final file = File(_catalog);
      if (file.existsSync()) {
        file.copySync('$_catalog.bad-${_now().millisecondsSinceEpoch}');
      }
      _catalogSkipped = false;
    }
    _writeAtomic(_catalog, encodeCatalog(items));
  });

  /// Una riga nella cronologia: chi, perché, cosa. Mai riscritta.
  Future<void> log({
    required int seq,
    required String author,
    required String reason,
    required Map<String, Object?> event,
  }) => _serial(() async {
    final link = _linkOnPath(_log);
    if (link != null) {
      throw FileSystemException('collegamento simbolico sulla strada', link);
    }
    Directory(_scene).createSync(recursive: true);
    File(_log).writeAsStringSync(
      '${jsonEncode({'seq': seq, 'at': _now().toUtc().toIso8601String(), 'author': author, 'reason': reason, 'event': event})}\n',
      mode: FileMode.append,
      flush: true,
    );
  });
}

/// Chi decodifica le immagini delle texture di un modello (per posto
/// nella lista): serve `dart:ui`, che lo store non ha.
typedef TextureDecoder =
    Future<Map<int, TexturePixels>> Function(List<Uint8List> images);

/// Legge un `.glb` in un isolate a parte: un modello grande non ferma i
/// fotogrammi. Fuori da ogni classe di proposito: la chiusura manda
/// all'isolate solo i byte, mai lo store (che ha delle Future dentro). Le
/// texture le decodifica [decoder] fra la lettura e la rifinitura; senza,
/// il modello resta coi colori base.
Future<GlbModel> _parseGlb(
  Uint8List bytes, {
  String? expectId,
  TextureDecoder? decoder,
}) async {
  final paint = decoder != null;
  final raw = await Isolate.run(() {
    if (expectId != null && sha256.convert(bytes).toString() != expectId) {
      throw const AssetFormatException(
        'Il file del modello è cambiato sul disco: non è più quello '
        'importato.',
      );
    }
    final raw = readGlbRaw(bytes);
    // Senza texture da decodificare il modello si finisce qui.
    return paint && raw.images.isNotEmpty ? raw : finishModel(raw);
  });
  if (decoder == null || raw.images.isEmpty) return raw;
  final textures = await decoder(raw.images);
  return Isolate.run(() => finishModel(raw, textures: textures));
}

/// [decodeShare] in un isolate a parte, per la stessa ragione di
/// [_parseGlb]: all'isolate vanno solo i byte.
Future<ShareRead> _decodeShareApart(Uint8List bytes) =>
    Isolate.run(() => decodeShare(bytes));
