/// Il server ComfyUI dei modelli di immagine: se risponde, cosa dice di sé
/// (versione, PyTorch, schede), quali file vedono i suoi caricatori, la coda,
/// i workflow integrati e, per la «Prova», i prompt della app con il loro
/// avanzamento. Il client parla solo con il loopback, non segue mai un
/// reindirizzamento, legge ogni corpo con un tetto e non avvia mai nulla: se
/// ComfyUI è spento, lo dice e basta. Nessun metodo lancia eccezioni verso la
/// UI: un server che non risponde è un «no» con il motivo, non un errore.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;

/// Il corpo e il codice di una risposta, o un'eccezione se non risponde.
class ComfyHttpReply {
  const ComfyHttpReply(this.status, this.body);

  final int status;
  final String body;
}

/// Una GET verso [url] con un tetto di tempo complessivo. Il default usa
/// `dart:io`; i test ne iniettano una finta, così il parsing si prova senza un
/// server.
typedef ComfyGet = Future<ComfyHttpReply> Function(Uri url, Duration timeout);

/// Una POST di [jsonBody] verso [url], con un tetto di tempo complessivo: il
/// codice e il corpo della risposta, qualunque sia il codice (un 400 dice
/// perché). Il default usa `dart:io`; i test ne iniettano una finta.
typedef ComfyPost =
    Future<ComfyHttpReply> Function(Uri url, String jsonBody, Duration timeout);

/// Una POST di [body] col tipo [contentType] (un modulo con un file), con un
/// tetto di tempo complessivo.
typedef ComfyUpload =
    Future<ComfyHttpReply> Function(
      Uri url,
      List<int> body,
      String contentType,
      Duration timeout,
    );

/// Una GET di byte (un'anteprima, un'immagine) con un tetto di tempo e uno di
/// dimensione: null quando non risponde 200; un corpo oltre [maxBytes] non si
/// legge per intero, ed è un errore.
typedef ComfyBytes =
    Future<List<int>?> Function(Uri url, Duration timeout, int maxBytes);

/// I messaggi di testo del WebSocket di ComfyUI a [url], finché la
/// connessione resta aperta; i frame binari (le anteprime) non arrivano.
/// Smettere di ascoltare chiude la connessione.
typedef ComfySocket = Stream<String> Function(Uri url);

/// Il corpo supera il tetto della sua lettura: non è letto per intero, e la
/// risposta non vale.
class _BodyTooLarge implements Exception {
  const _BodyTooLarge();
}

/// Una scheda come la elenca `/system_stats`.
class ComfyDevice {
  const ComfyDevice({
    required this.name,
    required this.type,
    required this.index,
    required this.vramTotal,
    required this.vramFree,
    this.torchVramTotal,
  });

  /// Il nome della scheda, senza `cuda:0` davanti e senza l'allocatore
  /// (` : native`) in coda: «AMD Radeon Graphics».
  final String name;

  /// `cuda` (anche per ROCm), `cpu`, `xpu`, `mps`…
  final String type;

  /// Il numero della scheda per PyTorch; -1 quando non ne ha (la CPU).
  final int index;
  final int vramTotal;
  final int vramFree;

  /// `torch_vram_total`: quanto della scheda tiene l'allocatore di PyTorch
  /// per ComfyUI (`reserved_bytes`), compresi i modelli che tiene caricati;
  /// pochi MB a ComfyUI vuoto. Null quando non lo dice. Per la CPU è la RAM
  /// intera: non conta.
  final int? torchVramTotal;
}

/// Quello che ComfyUI dice di sé in `/system_stats`.
class ComfySystemStats {
  const ComfySystemStats({
    this.version,
    this.pytorch,
    this.devices = const [],
    this.templatesVersion,
    this.frontendVersion,
  });

  /// `system.comfyui_version`: «0.44.0».
  final String? version;

  /// `system.pytorch_version`: «2.10.0+rocm7.2.2».
  final String? pytorch;
  final List<ComfyDevice> devices;

  /// `system.installed_templates_version`: la versione dei workflow
  /// integrati, «0.11.114». Null per un ComfyUI che non la dice.
  final String? templatesVersion;

  /// `system.required_frontend_version`: l'interfaccia che questo ComfyUI
  /// vuole, «1.59.11». Null per un ComfyUI che non la dice.
  final String? frontendVersion;

  /// PyTorch costruito per ROCm: usa una GPU AMD.
  bool get torchRocm => pytorch?.contains('+rocm') ?? false;

  /// PyTorch costruito per CUDA: usa una GPU NVIDIA.
  bool get torchCuda => pytorch?.contains('+cu') ?? false;

  /// Quanto tiene PyTorch per ComfyUI sulle schede ([ComfyDevice
  /// .torchVramTotal], la CPU esclusa): i modelli che ComfyUI tiene
  /// caricati dall'ultimo lavoro, e la cache dell'allocatore. Null quando
  /// nessuna scheda lo dice.
  int? get torchHeldBytes {
    int? sum;
    for (final d in devices) {
      final held = d.torchVramTotal;
      if (held == null || d.type == 'cpu' || d.type == 'mps') continue;
      sum = (sum ?? 0) + held;
    }
    return sum;
  }

  /// La scheda che ComfyUI usa per la GPU discreta della macchina: quella
  /// la cui VRAM sta entro il 5 % di [discreteVramBytes]; senza una scheda
  /// discreta, la prima `cuda` di indice 0. Mai «la più grande»: su questa
  /// macchina la iGPU compare come cuda:1 con 60,6 GB di memoria condivisa.
  /// La CPU non è mai una scheda.
  ComfyDevice? deviceFor(int? discreteVramBytes) {
    if (discreteVramBytes == null) {
      for (final d in devices) {
        if (d.type == 'cuda' && d.index == 0) return d;
      }
      return null;
    }
    for (final d in devices) {
      if (d.type == 'cpu') continue;
      if ((d.vramTotal - discreteVramBytes).abs() <= 0.05 * discreteVramBytes) {
        return d;
      }
    }
    return null;
  }
}

/// I file che i caricatori di ComfyUI vedono, nodo per nodo.
class ComfyLoaders {
  const ComfyLoaders({required this.names});

  /// Per nodo presente, i nomi che offre (relativi alla sua cartella, con
  /// le barre `/`). Un nodo senza file c'è, con zero nomi; un nodo che
  /// manca non è una chiave.
  final Map<String, Set<String>> names;

  /// I nodi che questo ComfyUI ha.
  Set<String> get nodes => names.keys.toSet();
}

/// Com'è andata la richiesta di un prompt (`POST /prompt`).
class ComfySubmit {
  const ComfySubmit({required this.ok, this.promptId, this.error});

  /// ComfyUI ha messo il prompt in coda.
  final bool ok;

  /// L'id con cui ComfyUI lo conosce, quando [ok]: quello che dice la sua
  /// risposta.
  final String? promptId;

  /// Perché non è partito, in una riga, quando non [ok].
  final String? error;

  @override
  String toString() =>
      ok ? 'ComfySubmit(ok, $promptId)' : 'ComfySubmit(no: $error)';
}

/// Un file scritto da un nodo, come lo elenca `/history`; si legge con
/// [ComfyUiClient.view].
class ComfyOutputFile {
  const ComfyOutputFile({
    required this.filename,
    this.subfolder = '',
    this.type = 'output',
    this.animated = false,
  });

  /// Il nome del file, senza cartelle: «prova_sd15_00001_.png».
  final String filename;

  /// La sottocartella dentro la cartella di [type]: «brainiac».
  final String subfolder;

  /// La cartella di ComfyUI: `output` per i file salvati, `temp` per le
  /// anteprime.
  final String type;

  /// Il nodo dice `animated: [true]`: un'immagine che si muove (il WebP di
  /// un video corto).
  final bool animated;

  @override
  String toString() =>
      'ComfyOutputFile($type/$subfolder/$filename${animated ? ', animato' : ''})';
}

/// Un messaggio del WebSocket di ComfyUI che la app segue, sempre di un
/// prompt.
sealed class ComfyEvent {
  const ComfyEvent(this.promptId);

  /// Il prompt a cui si riferisce: chi ascolta tiene solo i suoi.
  final String promptId;
}

/// `progress`: il nodo che lavora è al passo [value] di [max].
class ComfyProgress extends ComfyEvent {
  const ComfyProgress(super.promptId, this.value, this.max);

  final int value;
  final int max;

  @override
  String toString() => 'ComfyProgress($promptId, $value/$max)';
}

/// `executing`: il nodo [node] comincia; null quando il prompt ha finito
/// (bene o male).
class ComfyExecuting extends ComfyEvent {
  const ComfyExecuting(super.promptId, this.node);

  final String? node;

  @override
  String toString() => 'ComfyExecuting($promptId, $node)';
}

/// `execution_success`: il prompt è finito bene; le sue uscite sono in
/// `/history`.
class ComfyDone extends ComfyEvent {
  const ComfyDone(super.promptId);

  @override
  String toString() => 'ComfyDone($promptId)';
}

/// `execution_error`: il nodo di tipo [nodeType] («KSampler») è fallito.
/// [message] è l'eccezione come la scrive ComfyUI, e può avere più righe:
/// chi la mostra ne prende la prima.
class ComfyFailed extends ComfyEvent {
  const ComfyFailed(super.promptId, this.nodeType, this.message);

  final String nodeType;
  final String message;

  @override
  String toString() => 'ComfyFailed($promptId, $nodeType)';
}

/// `execution_interrupted`: il prompt è stato fermato.
class ComfyInterrupted extends ComfyEvent {
  const ComfyInterrupted(super.promptId);

  @override
  String toString() => 'ComfyInterrupted($promptId)';
}

class ComfyUiClient {
  ComfyUiClient(
    String baseUrl, {
    ComfyGet? get,
    ComfyPost? post,
    ComfyBytes? getBytes,
    ComfySocket? socket,
    ComfyUpload? upload,
    this.timeout = const Duration(seconds: 2),
  }) : baseUrl = baseUrl.trim(),
       _injectedGet = get,
       _post = post ?? _httpPost,
       _getBytes = getBytes ?? _httpBytes,
       _upload = upload ?? _httpUpload,
       _socket = socket ?? ((url) => _webSocket(url, timeout));

  /// La porta che `~/ai/compose/comfy.yml` pubblica, sul solo loopback
  /// (`127.0.0.1:8188:8188`, dal 2026-11-20). Il file lo modifica l'utente,
  /// la app no.
  static const defaultBaseUrl = 'http://127.0.0.1:8188';

  /// Il corpo più grande che si legge da ComfyUI quando una lettura non ne
  /// dice un altro: 1 MB, molto più di quanto serve a un solo nodo. Oltre, la
  /// risposta non è di ComfyUI: non è «su».
  static const maxBodyBytes = 1024 * 1024;

  /// `/queue`: ogni lavoro in coda porta il suo grafo e, se viene dal
  /// browser, l'intero workflow dell'interfaccia (80-220 KB per un workflow
  /// video integrato): cinque lavori così passano già 1 MB.
  static const maxQueueBytes = 8 * 1024 * 1024;

  /// L'indice dei workflow integrati (oggi 0,9 MB).
  static const maxTemplatesIndexBytes = 8 * 1024 * 1024;

  /// Un workflow integrato (oggi fino a 0,2 MB).
  static const maxTemplateBytes = 2 * 1024 * 1024;

  /// L'anteprima di un workflow integrato. Quelle dei workflow video sono
  /// WebP animati: 1,1-1,9 MB per la maggior parte (la più grande vista,
  /// `video_ltx2_3_i2v-1.webp`, 1,9 MB); con 1 MB i video non ne avrebbero.
  static const maxThumbnailBytes = 4 * 1024 * 1024;

  /// `/object_info` intero (oggi 2,3 MB).
  static const maxObjectInfoBytes = 8 * 1024 * 1024;

  /// Un'immagine o un video da `/view`.
  static const maxViewBytes = 64 * 1024 * 1024;

  /// Un frame del WebSocket (`maxPayloadLength`): ComfyUI manda JSON piccoli e
  /// anteprime di al più 512 px (il default di `--preview-size`). Un frame più
  /// grande chiude la connessione.
  /// Il tetto vale per frame: l'SDK non somma i frame di continuazione di un
  /// messaggio, e aiohttp, il server di ComfyUI, non ne manda (ogni messaggio
  /// è un frame solo).
  static const maxSocketFrameBytes = 8 * 1024 * 1024;

  /// Il GUID di RFC 6455 per `Sec-WebSocket-Accept`.
  static const _webSocketGuid = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';

  /// La chiave di ogni stretta di mano: 16 byte a caso.
  static final _nonce = Random.secure();

  /// La regola dei nomi dei workflow integrati, quella dell'interfaccia di
  /// ComfyUI: un nome così non porta cartelle, domande o frammenti
  /// nell'indirizzo.
  static final templateName = RegExp(r'^[A-Za-z0-9_.-]+$');

  /// L'id di un prompt: un UUID in forma canonica, come lo vuole ComfyUI
  /// (`validate_job_id`). Un altro testo non va mai in un indirizzo, né in
  /// `/interrupt`, dove un id vuoto ferma qualunque lavoro in corso.
  static final _promptId = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  /// Gli host che la app accetta: solo il loopback, mai la LAN.
  static const _loopbackHosts = {'127.0.0.1', 'localhost', '::1'};

  /// L'indirizzo come lo ha scritto l'utente.
  final String baseUrl;

  /// Tempo massimo per l'intera richiesta: connessione, risposta e corpo. Per
  /// il WebSocket, la stretta di mano.
  final Duration timeout;

  /// La GET iniettata dai test; null per quella vera, che conosce il tetto di
  /// ogni lettura.
  final ComfyGet? _injectedGet;
  final ComfyPost _post;
  final ComfyBytes _getBytes;
  final ComfySocket _socket;
  final ComfyUpload _upload;

  /// Perché [url] non può essere interrogato, o null se può. Accetta solo
  /// http verso il loopback, senza credenziali, senza domanda o frammento e
  /// senza percorso (solo la radice). Un indirizzo senza schema è letto come
  /// http.
  static String? refusalFor(String url) {
    final text = url.trim();
    if (text.isEmpty) return 'Scrivi l\'indirizzo di ComfyUI';
    final parsed = Uri.tryParse(text.contains('://') ? text : 'http://$text');
    if (parsed == null || !parsed.hasAuthority || parsed.host.isEmpty) {
      return 'Non è un indirizzo valido';
    }
    if (parsed.scheme != 'http') {
      return 'Solo http: ComfyUI in locale non usa https';
    }
    if (parsed.userInfo.isNotEmpty) {
      return 'Niente utente o password nell\'indirizzo';
    }
    if (!_loopbackHosts.contains(parsed.host)) {
      return 'Solo indirizzi locali (127.0.0.1, localhost, ::1)';
    }
    if (text.contains('?') || text.contains('#')) {
      return 'Niente domanda (?) né frammento (#) nell\'indirizzo';
    }
    if (parsed.path.isNotEmpty && parsed.path != '/') {
      return 'Niente percorso: scrivi solo la radice, es. http://127.0.0.1:8188';
    }
    return null;
  }

  /// La porta di [url]: quella scritta, o quella di http; null per un
  /// indirizzo che non si legge.
  static int? portOf(String url) {
    final text = url.trim();
    if (text.isEmpty) return null;
    return Uri.tryParse(text.contains('://') ? text : 'http://$text')?.port;
  }

  /// La base da cui si costruiscono gli URL: senza schema finale e senza
  /// barre in coda. Chi chiama controlla prima [refusalFor].
  String get _base {
    final text = baseUrl.contains('://') ? baseUrl : 'http://$baseUrl';
    return text.replaceFirst(RegExp(r'/+$'), '');
  }

  /// Una GET di testo: quella iniettata, o quella vera con il tetto
  /// [maxBytes] della lettura.
  Future<ComfyHttpReply> _read(Uri url, {int maxBytes = maxBodyBytes}) {
    final injected = _injectedGet;
    if (injected != null) return injected(url, timeout);
    return _httpGet(url, timeout, maxBytes: maxBytes);
  }

  /// Il corpo di `<base><pathAndQuery>` quando risponde 200, letto con il
  /// tetto [maxBytes]; null altrimenti, o con un indirizzo rifiutato. Mai
  /// eccezioni.
  Future<String?> _text(
    String pathAndQuery, {
    int maxBytes = maxBodyBytes,
  }) async {
    if (refusalFor(baseUrl) != null) return null;
    try {
      final reply = await _read(
        Uri.parse('$_base$pathAndQuery'),
        maxBytes: maxBytes,
      );
      return reply.status == 200 ? reply.body : null;
    } catch (_) {
      return null;
    }
  }

  /// Come [_text], letto come JSON; null se non lo è.
  Future<Object?> _json(String pathAndQuery) async {
    final body = await _text(pathAndQuery);
    return body == null ? null : _decode(body);
  }

  /// I byte di `<base><path>` (con la domanda [query]) quando risponde 200,
  /// al più [maxBytes]; null altrimenti, o con un indirizzo rifiutato. Mai
  /// eccezioni.
  Future<List<int>?> _bytes(
    String path,
    int maxBytes, {
    Map<String, String>? query,
  }) async {
    if (refusalFor(baseUrl) != null) return null;
    try {
      var url = Uri.parse('$_base$path');
      if (query != null) url = url.replace(queryParameters: query);
      return await _getBytes(url, timeout, maxBytes);
    } catch (_) {
      return null;
    }
  }

  /// Una POST di [body] a `<base><path>`: vero se risponde 200. Falso con un
  /// altro codice, senza risposta o con un indirizzo rifiutato; mai eccezioni.
  Future<bool> _postOk(String path, Object body) async {
    if (refusalFor(baseUrl) != null) return false;
    try {
      final reply = await _post(
        Uri.parse('$_base$path'),
        jsonEncode(body),
        timeout,
      );
      return reply.status == 200;
    } catch (_) {
      return false;
    }
  }

  /// [body] letto come JSON, o null se non lo è.
  static Object? _decode(String body) {
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  /// Se ComfyUI risponde con 200 a `/system_stats` entro [timeout]. Mai
  /// eccezioni: un indirizzo rifiutato, un server spento, un 3xx (il client
  /// non segue i reindirizzamenti) e un corpo oltre il tetto sono tutti «giù».
  Future<bool> isUp() async {
    if (refusalFor(baseUrl) != null) return false;
    try {
      final reply = await _read(Uri.parse('$_base/system_stats'));
      return reply.status == 200;
    } catch (_) {
      return false;
    }
  }

  /// I caricatori che le ricette usano, con i campi dove ognuno elenca i
  /// suoi file (`input.required.<campo>[0]`). DualCLIPLoader ne ha due.
  static const loaderFields = <String, List<String>>{
    'CheckpointLoaderSimple': ['ckpt_name'],
    'UnetLoaderGGUF': ['unet_name'],
    'UNETLoader': ['unet_name'],
    'CLIPLoader': ['clip_name'],
    'DualCLIPLoader': ['clip_name1', 'clip_name2'],
    'VAELoader': ['vae_name'],
    'LoraLoaderModelOnly': ['lora_name'],
  };

  /// Cosa dice ComfyUI di sé (`/system_stats`): versione, PyTorch, schede.
  /// Null quando non risponde con 200, quando l'indirizzo è rifiutato o il
  /// corpo non si legge: mai eccezioni.
  Future<ComfySystemStats?> systemStats() async {
    if (refusalFor(baseUrl) != null) return null;
    try {
      final reply = await _read(Uri.parse('$_base/system_stats'));
      if (reply.status != 200) return null;
      return parseSystemStats(reply.body);
    } catch (_) {
      return null;
    }
  }

  /// Un corpo di `/system_stats` letto, o null se non è un oggetto JSON. Un
  /// oggetto senza i campi attesi è un ComfyUI che non dice nulla di sé.
  /// Pura: si prova senza rete.
  static ComfySystemStats? parseSystemStats(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final system = decoded['system'];
    String? text(Object? v) => v is String && v.trim().isNotEmpty ? v : null;
    final devices = <ComfyDevice>[];
    final list = decoded['devices'];
    if (list is List) {
      for (final d in list) {
        if (d is! Map) continue;
        final total = d['vram_total'];
        final free = d['vram_free'];
        final type = d['type'];
        final index = d['index'];
        final torch = d['torch_vram_total'];
        if (total is! num || free is! num || type is! String) continue;
        devices.add(
          ComfyDevice(
            name: _deviceName(d['name'], type),
            type: type,
            index: index is int ? index : -1,
            vramTotal: total.toInt(),
            vramFree: free.toInt(),
            torchVramTotal: torch is num && torch >= 0 ? torch.toInt() : null,
          ),
        );
      }
    }
    return ComfySystemStats(
      version: system is Map ? text(system['comfyui_version']) : null,
      pytorch: system is Map ? text(system['pytorch_version']) : null,
      devices: devices,
      templatesVersion: system is Map
          ? text(system['installed_templates_version'])
          : null,
      frontendVersion: system is Map
          ? text(system['required_frontend_version'])
          : null,
    );
  }

  /// «cuda:0 AMD Radeon Graphics : native» → «AMD Radeon Graphics»: il
  /// numero di PyTorch davanti e l'allocatore in coda non sono il nome.
  static String _deviceName(Object? raw, String type) {
    var name = raw is String ? raw.trim() : '';
    name = name
        .replaceFirst(RegExp(r'^\w+:\d+\s+'), '')
        .replaceFirst(RegExp(r'\s+:\s+\S+$'), '')
        .trim();
    return name.isEmpty ? type : name;
  }

  /// I nomi che il caricatore [node] offre, da un corpo di
  /// `/object_info/<node>`: `input.required.<campo>[0]` come lista di nomi,
  /// o nella forma `["COMBO", {"options": [...]}]`; per DualCLIPLoader
  /// l'unione dei due campi. Null quando il nodo non c'è (oggetto vuoto,
  /// chiave assente) o il corpo non si legge. Pura.
  static Set<String>? parseLoaderNames(String node, String body) {
    final fields = loaderFields[node];
    if (fields == null) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final info = decoded[node];
    if (info is! Map) return null;
    final input = info['input'];
    final required = input is Map ? input['required'] : null;
    if (required is! Map) return null;
    Set<String>? names;
    for (final field in fields) {
      final read = _comboNames(required[field]);
      if (read == null) continue;
      (names ??= <String>{}).addAll(read);
    }
    return names;
  }

  /// I nomi di un campo combo, nelle sue due forme; null se non è un combo.
  static Set<String>? _comboNames(Object? spec) {
    if (spec is! List || spec.isEmpty) return null;
    final first = spec.first;
    List<Object?>? options;
    if (first is List) {
      options = first;
    } else if (first == 'COMBO' && spec.length > 1) {
      final extra = spec[1];
      final o = extra is Map ? extra['options'] : null;
      if (o is List) options = o;
    }
    if (options == null) return null;
    return {
      for (final name in options)
        if (name is String && name.isNotEmpty) name,
    };
  }

  /// I file che vedono i sette caricatori di [loaderFields], chiesti
  /// insieme (`/object_info/<nodo>`, una GET per nodo). Un nodo che non
  /// risponde 200, che risponde `{}` o senza la sua chiave non c'è. Null
  /// quando nessuno risponde, o l'indirizzo è rifiutato: mai eccezioni.
  Future<ComfyLoaders?> loaders() async {
    if (refusalFor(baseUrl) != null) return null;
    Future<(String, Set<String>?, bool)> one(String node) async {
      try {
        final reply = await _read(Uri.parse('$_base/object_info/$node'));
        if (reply.status != 200) return (node, null, true);
        return (node, parseLoaderNames(node, reply.body), true);
      } catch (_) {
        return (node, null, false);
      }
    }

    final answers = await Future.wait([
      for (final node in loaderFields.keys) one(node),
    ]);
    if (!answers.any((a) => a.$3)) return null;
    return ComfyLoaders(
      names: {for (final (node, names, _) in answers) node: ?names},
    );
  }

  // ---- Registro -------------------------------------------------------------

  /// Il tetto della lettura del registro interno di ComfyUI.
  static const maxLogBytes = 8 * 1024 * 1024;

  /// Il registro che ComfyUI tiene di sé (`/internal/logs/raw`): le righe
  /// `m` di ogni voce di `entries`, una dopo l'altra. Null quando non
  /// risponde o il corpo non ha `entries`: mai eccezioni.
  Future<String?> internalLogs() async {
    final body = await _text('/internal/logs/raw', maxBytes: maxLogBytes);
    if (body == null) return null;
    final decoded = _decode(body);
    final entries = decoded is Map ? decoded['entries'] : null;
    if (entries is! List) return null;
    final out = StringBuffer();
    for (final e in entries) {
      final m = e is Map ? e['m'] : null;
      if (m is String) out.write(m);
    }
    return out.toString();
  }

  // ---- Coda e versioni -----------------------------------------------------

  /// Quanti lavori ha ComfyUI (`/queue`): in corso e in attesa, anche quelli
  /// avviati dal browser. Null quando non risponde: mai eccezioni.
  Future<({int running, int pending})?> queue() async {
    final body = await _text('/queue', maxBytes: maxQueueBytes);
    return body == null ? null : parseQueue(body);
  }

  /// Un corpo di `/queue` contato, o null se non ha le due liste. Pura.
  static ({int running, int pending})? parseQueue(String body) {
    final decoded = _decode(body);
    if (decoded is! Map) return null;
    final running = decoded['queue_running'];
    final pending = decoded['queue_pending'];
    if (running is! List || pending is! List) return null;
    return (running: running.length, pending: pending.length);
  }

  /// `server_boot_id` di `/api/features`: cambia a ogni avvio di ComfyUI, così
  /// ciò che si legge una volta per avvio (`/object_info`) sa quando
  /// rileggere. Null quando non risponde o non lo dice.
  Future<String?> bootId() async {
    final features = await _json('/api/features');
    final id = features is Map ? features['server_boot_id'] : null;
    return id is String && id.isNotEmpty ? id : null;
  }

  // ---- Workflow integrati e nodi --------------------------------------------

  /// L'indice dei workflow integrati, `/templates/index.json`, com'è (al più
  /// [maxTemplatesIndexBytes]). Null quando non risponde.
  Future<String?> templatesIndexRaw() =>
      _text('/templates/index.json', maxBytes: maxTemplatesIndexBytes);

  /// Il workflow integrato [name], `/templates/<name>.json`, com'è (al più
  /// [maxTemplateBytes]). Null per un nome fuori da [templateName], senza
  /// chiedere, e quando non risponde.
  Future<String?> templateRaw(String name) async {
    if (!templateName.hasMatch(name)) return null;
    return _text('/templates/$name.json', maxBytes: maxTemplateBytes);
  }

  /// L'anteprima del workflow integrato [name], `/templates/<name>-1.webp`
  /// (al più [maxThumbnailBytes]). Null per un nome fuori da [templateName],
  /// senza chiedere, e quando non risponde.
  Future<List<int>?> templateThumbnail(String name) async {
    if (!templateName.hasMatch(name)) return null;
    return _bytes('/templates/$name-1.webp', maxThumbnailBytes);
  }

  /// `/object_info` intero, com'è (al più [maxObjectInfoBytes]): tutti i nodi
  /// di questo ComfyUI. Null quando non risponde.
  Future<String?> objectInfoRaw() =>
      _text('/object_info', maxBytes: maxObjectInfoBytes);

  /// I workflow salvati dall'utente nell'interfaccia di ComfyUI
  /// (`/api/userdata?dir=workflows`): i nomi dei file `.json` della cartella,
  /// senza sottocartelle. Null quando non risponde con una lista (anche 404:
  /// la cartella non c'è).
  Future<List<String>?> userWorkflows() async {
    final list = await _json('/api/userdata?dir=workflows');
    if (list is! List) return null;
    return [
      for (final name in list)
        if (name is String && name.toLowerCase().endsWith('.json')) name,
    ];
  }

  // ---- Prompt e uscite -------------------------------------------------------

  /// Mette in coda il grafo [graph] (`POST /prompt`) con l'id [promptId] (un
  /// UUID della app) e il [clientId] del WebSocket che ne riceve gli eventi.
  /// Mai eccezioni: un indirizzo rifiutato, un server che non risponde o un
  /// grafo che ComfyUI rifiuta danno un [ComfySubmit] non ok con il perché.
  Future<ComfySubmit> submitPrompt(
    Map<String, Object?> graph, {
    required String promptId,
    required String clientId,
  }) async {
    final refusal = refusalFor(baseUrl);
    if (refusal != null) {
      return ComfySubmit(ok: false, error: 'Indirizzo non usabile: $refusal');
    }
    final String body;
    try {
      body = jsonEncode({
        'prompt': graph,
        'prompt_id': promptId,
        'client_id': clientId,
      });
    } on JsonUnsupportedObjectError {
      return const ComfySubmit(ok: false, error: 'Il grafo non è JSON');
    }
    try {
      final reply = await _post(Uri.parse('$_base/prompt'), body, timeout);
      return parseSubmit(reply.status, reply.body);
    } catch (_) {
      return const ComfySubmit(ok: false, error: 'ComfyUI non risponde');
    }
  }

  /// Mette [bytes] nella cartella `input/brainiac` di ComfyUI come [name],
  /// sopra un file dello stesso nome (`POST /upload/image`). Il nome che
  /// `LoadImage` usa («brainiac/x.png»), o null quando ComfyUI non l'ha
  /// preso. [name] solo lettere, cifre, `_`, `-` e `.`.
  Future<String?> uploadImage(List<int> bytes, String name) async {
    if (refusalFor(baseUrl) != null) return null;
    if (!RegExp(r'^[A-Za-z0-9_-]+\.[a-z]+$').hasMatch(name)) return null;
    const boundary = 'brainiac-7f1c2b9e5d3a4068';
    String field(String key, String value) =>
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="$key"\r\n\r\n$value\r\n';
    final body = <int>[
      ...utf8.encode(
        '${field('type', 'input')}${field('subfolder', 'brainiac')}'
        '${field('overwrite', 'true')}--$boundary\r\n'
        'Content-Disposition: form-data; name="image"; filename="$name"\r\n'
        'Content-Type: application/octet-stream\r\n\r\n',
      ),
      ...bytes,
      ...utf8.encode('\r\n--$boundary--\r\n'),
    ];
    try {
      final reply = await _upload(
        Uri.parse('$_base/upload/image'),
        body,
        'multipart/form-data; boundary=$boundary',
        const Duration(seconds: 30),
      );
      if (reply.status != 200) return null;
      final json = jsonDecode(reply.body);
      if (json is! Map || json['name'] is! String) return null;
      final folder = json['subfolder'];
      return folder is String && folder.isNotEmpty
          ? '$folder/${json['name']}'
          : json['name'] as String;
    } catch (_) {
      return null;
    }
  }

  /// La risposta di `POST /prompt` letta. Un 200 con `prompt_id` è accettato.
  /// Altrimenti l'errore è il primo errore di un nodo, «KSampler: Value not in
  /// list: …» (tipo del nodo, messaggio, dettagli), o il messaggio generale, o
  /// il codice; sempre in una riga. Pura.
  static ComfySubmit parseSubmit(int status, String body) {
    final decoded = _decode(body);
    if (status == 200) {
      final id = decoded is Map ? decoded['prompt_id'] : null;
      if (id is String && id.isNotEmpty) {
        return ComfySubmit(ok: true, promptId: id);
      }
      return const ComfySubmit(
        ok: false,
        error: 'ComfyUI ha risposto senza prompt_id',
      );
    }
    final reason = decoded is Map ? _submitError(decoded) : null;
    return ComfySubmit(
      ok: false,
      error: reason ?? 'ComfyUI ha risposto $status',
    );
  }

  /// Il perché di un prompt rifiutato: il primo errore del primo nodo che ne
  /// ha (`node_errors`), se no `error.message`.
  static String? _submitError(Map<Object?, Object?> reply) {
    String? line(Object? v) =>
        v is String && v.trim().isNotEmpty ? _oneLine(v) : null;
    final nodes = reply['node_errors'];
    if (nodes is Map) {
      for (final node in nodes.values) {
        if (node is! Map) continue;
        final errors = node['errors'];
        if (errors is! List) continue;
        for (final error in errors) {
          if (error is! Map) continue;
          final message = line(error['message']);
          if (message == null) continue;
          return [
            ?line(node['class_type']),
            message,
            ?line(error['details']),
          ].join(': ');
        }
      }
    }
    final error = reply['error'];
    return error is Map ? line(error['message']) : line(error);
  }

  /// [text] su una riga sola: ogni spazio, a capo compreso, diventa uno.
  static String _oneLine(String text) =>
      text.trim().replaceAll(RegExp(r'\s+'), ' ');

  /// Ferma il prompt [promptId] se è quello in corso (`POST /interrupt`): un
  /// lavoro di altri non si tocca. Falso per un id che non è un UUID, senza
  /// chiedere (ComfyUI leggerebbe un id vuoto come «ferma tutto»), o quando
  /// non risponde 200.
  Future<bool> interrupt(String promptId) async {
    if (!_promptId.hasMatch(promptId)) return false;
    return _postOk('/interrupt', {'prompt_id': promptId});
  }

  /// Toglie [promptId] dai lavori in attesa (`POST /queue {delete: [id]}`).
  /// Falso per un id che non è un UUID, senza chiedere, o quando non
  /// risponde 200.
  Future<bool> deleteQueued(String promptId) async {
    if (!_promptId.hasMatch(promptId)) return false;
    return _postOk('/queue', {
      'delete': [promptId],
    });
  }

  /// Chiede a ComfyUI di scaricare i modelli e liberare la memoria
  /// (`POST /free`); lo fa fra un lavoro e l'altro. Vero se risponde 200.
  Future<bool> free() =>
      _postOk('/free', {'unload_models': true, 'free_memory': true});

  /// La storia di [promptId] (`/history/<id>`), com'è: l'id come sola chiave,
  /// con `outputs` e `status`, o una mappa vuota finché il prompt non è
  /// finito. Null per un id che non è un UUID, senza chiedere, e quando non
  /// risponde.
  Future<Map<String, Object?>?> history(String promptId) async {
    if (!_promptId.hasMatch(promptId)) return null;
    final history = await _json('/history/$promptId');
    return history is Map<String, Object?> ? history : null;
  }

  /// I file che il prompt [promptId] ha scritto, dalla sua [history]: le
  /// `images` di ogni nodo, nell'ordine di ComfyUI, `animated` quando il nodo
  /// lo dice (`SaveAnimatedWEBP`). Nessun file per un prompt che non c'è.
  /// Pura.
  static List<ComfyOutputFile> parseOutputs(
    Map<Object?, Object?> history,
    String promptId,
  ) {
    final entry = history[promptId];
    final outputs = entry is Map ? entry['outputs'] : null;
    if (outputs is! Map) return const [];
    final files = <ComfyOutputFile>[];
    for (final node in outputs.values) {
      if (node is! Map) continue;
      final images = node['images'];
      if (images is! List) continue;
      final flags = node['animated'];
      final animated = flags is List && flags.contains(true);
      for (final image in images) {
        if (image is! Map) continue;
        final filename = image['filename'];
        final subfolder = image['subfolder'];
        final type = image['type'];
        if (filename is! String || filename.isEmpty || type is! String) {
          continue;
        }
        files.add(
          ComfyOutputFile(
            filename: filename,
            subfolder: subfolder is String ? subfolder : '',
            type: type,
            animated: animated,
          ),
        );
      }
    }
    return files;
  }

  /// I byte di [file] (`/view`), al più [maxViewBytes]. Solo un nome senza
  /// cartelle né `..`, una sottocartella senza `..` e non assoluta, e i tipi
  /// `output` e `temp`. Due nomi ComfyUI li legge fuori da quelle cartelle,
  /// qualunque sia il tipo, e sono rifiutati: quello che finisce con `]`
  /// («nome [input]» va nella cartella input) e `blake3:<hash>`, che si
  /// risolve nel database degli asset. Fuori da queste regole: null, senza
  /// chiedere. Null anche quando non risponde.
  Future<List<int>?> view(ComfyOutputFile file) async {
    final name = file.filename;
    final folder = file.subfolder;
    if (name.isEmpty ||
        name.contains('/') ||
        name.contains('..') ||
        name.endsWith(']') ||
        name.startsWith('blake3:') ||
        folder.contains('..') ||
        folder.startsWith('/') ||
        (file.type != 'output' && file.type != 'temp')) {
      return null;
    }
    return _bytes(
      '/view',
      maxViewBytes,
      query: {'filename': name, 'subfolder': folder, 'type': file.type},
    );
  }

  // ---- Eventi ----------------------------------------------------------------

  /// Gli eventi dei prompt mandati con [clientId], dal WebSocket
  /// `ws://<host>:<porta>/ws?clientId=<id>` dello stesso ComfyUI. Solo quelli
  /// che [parseEvent] riconosce. Lo stream finisce quando la connessione si
  /// chiude o cade, senza errori; smettere di ascoltare chiude la connessione
  /// subito, anche mentre ComfyUI tace. Con un indirizzo rifiutato finisce
  /// subito, senza connettersi.
  Stream<ComfyEvent> events(String clientId) {
    if (refusalFor(baseUrl) != null) return const Stream.empty();
    final http = Uri.parse(_base);
    final url = Uri(
      scheme: 'ws',
      host: http.host,
      port: http.port,
      path: '/ws',
      queryParameters: {'clientId': clientId},
    );
    final Stream<String> messages;
    try {
      messages = _socket(url);
    } catch (_) {
      return const Stream.empty();
    }
    return messages
        .map(parseEvent)
        .where((event) => event != null)
        .cast<ComfyEvent>()
        .transform(
          // Una connessione che cade chiude lo stream: chi ascolta lo vede
          // finire, senza un errore.
          StreamTransformer<ComfyEvent, ComfyEvent>.fromHandlers(
            handleError: (error, stackTrace, sink) => sink.close(),
          ),
        );
  }

  /// Un messaggio del WebSocket letto (`{"type": …, "data": {…}}`): `progress`,
  /// `executing`, `execution_success`, `execution_error` ed
  /// `execution_interrupted` di un prompt. Null per gli altri (`status`,
  /// `executed`, le anteprime binarie…), per un messaggio senza `prompt_id`
  /// e per ciò che non è JSON. Pura.
  static ComfyEvent? parseEvent(String message) {
    final decoded = _decode(message);
    if (decoded is! Map) return null;
    final data = decoded['data'];
    if (data is! Map) return null;
    final id = data['prompt_id'];
    if (id is! String || id.isEmpty) return null;
    switch (decoded['type']) {
      case 'progress':
        final value = data['value'];
        final max = data['max'];
        if (value is! num || max is! num) return null;
        return ComfyProgress(id, value.toInt(), max.toInt());
      case 'executing':
        final node = data['node'];
        return ComfyExecuting(
          id,
          node is String ? node : (node is num ? '$node' : null),
        );
      case 'execution_success':
        return ComfyDone(id);
      case 'execution_error':
        final type = data['node_type'];
        final text = data['exception_message'];
        return ComfyFailed(
          id,
          type is String ? type : '',
          text is String ? text.trim() : '',
        );
      case 'execution_interrupted':
        return ComfyInterrupted(id);
    }
    return null;
  }

  // ---- Trasporti veri --------------------------------------------------------

  /// Un client `dart:io` senza proxy di sistema: il server è sul loopback.
  static HttpClient _directClient() =>
      HttpClient()..findProxy = ((_) => 'DIRECT');

  /// La GET vera: `dart:io`, senza proxy di sistema (il server è sul loopback).
  /// Un solo tempo massimo copre tutta la richiesta, dalla connessione alla
  /// fine del corpo: allo scadere il client si chiude e la GET fallisce.
  static Future<ComfyHttpReply> _httpGet(
    Uri url,
    Duration timeout, {
    int maxBytes = maxBodyBytes,
  }) async {
    final client = _directClient();
    try {
      return await _fetch(client, url, maxBytes: maxBytes).timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  /// Una richiesta senza seguire i reindirizzamenti: un 3xx arriva com'è, e
  /// la app non va dove il server la manda. Il corpo si legge solo per un
  /// 200, a pezzi, e si smette appena si supera [maxBytes].
  static Future<ComfyHttpReply> _fetch(
    HttpClient client,
    Uri url, {
    int maxBytes = maxBodyBytes,
  }) async {
    final response = await _open(client, url);
    if (response.statusCode != 200) {
      return ComfyHttpReply(response.statusCode, '');
    }
    final bytes = await _readCapped(response, maxBytes);
    return ComfyHttpReply(200, utf8.decode(bytes, allowMalformed: true));
  }

  /// La GET di byte vera: le regole di [_httpGet], con il tetto [maxBytes].
  static Future<List<int>?> _httpBytes(
    Uri url,
    Duration timeout,
    int maxBytes,
  ) async {
    final client = _directClient();
    try {
      return await _fetchBytes(client, url, maxBytes).timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<int>?> _fetchBytes(
    HttpClient client,
    Uri url,
    int maxBytes,
  ) async {
    final response = await _open(client, url);
    if (response.statusCode != 200) return null;
    return _readCapped(response, maxBytes);
  }

  /// Una GET che non segue i reindirizzamenti.
  static Future<HttpClientResponse> _open(HttpClient client, Uri url) async {
    final request = await client.getUrl(url);
    request.followRedirects = false;
    return request.close();
  }

  /// La POST vera: le regole di [_httpGet]. Il corpo della risposta si legge
  /// per ogni codice (un 400 dice perché ComfyUI non ha accettato il prompt),
  /// fino a [maxBodyBytes].
  static Future<ComfyHttpReply> _httpPost(
    Uri url,
    String jsonBody,
    Duration timeout,
  ) => _httpUpload(url, utf8.encode(jsonBody), ContentType.json.value, timeout);

  static Future<ComfyHttpReply> _httpUpload(
    Uri url,
    List<int> body,
    String contentType,
    Duration timeout,
  ) async {
    final client = _directClient();
    try {
      return await _postBytes(client, url, body, contentType).timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  static Future<ComfyHttpReply> _postBytes(
    HttpClient client,
    Uri url,
    List<int> bytes,
    String contentType,
  ) async {
    final request = await client.postUrl(url);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.contentTypeHeader, contentType);
    request.contentLength = bytes.length;
    request.add(bytes);
    final response = await request.close();
    final body = await _readCapped(response, maxBodyBytes);
    return ComfyHttpReply(
      response.statusCode,
      utf8.decode(body, allowMalformed: true),
    );
  }

  /// Il corpo letto a pezzi, fermandosi appena supera [maxBytes].
  static Future<List<int>> _readCapped(
    Stream<List<int>> body,
    int maxBytes,
  ) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in body) {
      if (bytes.length + chunk.length > maxBytes) {
        throw const _BodyTooLarge();
      }
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }

  /// Il WebSocket vero, sullo stesso host e porta, senza proxy. La stretta di
  /// mano è fatta qui ([_handshake]) e non con `WebSocket.connect`, che segue
  /// i rimandi verso qualunque host: un 3xx è un rifiuto. Dura al più
  /// [timeout]. Niente compressione e frame di al più [maxSocketFrameBytes];
  /// i frame binari (le anteprime) si scartano. Lo stream finisce quando la
  /// connessione si chiude o cade; smettere di ascoltare la chiude subito,
  /// anche mentre ComfyUI tace, e interrompe una stretta di mano in corso.
  static Stream<String> _webSocket(Uri url, Duration timeout) {
    final client = _directClient();
    WebSocket? socket;
    var cancelled = false;
    late final StreamController<String> out;
    out = StreamController<String>(
      onListen: () async {
        var expired = false;
        final deadline = Timer(timeout, () {
          expired = true;
          client.close(force: true);
        });
        try {
          final opened = await _handshake(client, url);
          opened.done.ignore();
          if (cancelled || expired) {
            opened.close().ignore();
            out.close().ignore();
            return;
          }
          socket = opened;
          opened.listen(
            (frame) {
              if (frame is String) out.add(frame);
            },
            onError: (Object _) => out.close().ignore(),
            onDone: () => out.close().ignore(),
            cancelOnError: true,
          );
        } catch (_) {
          out.close().ignore();
        } finally {
          deadline.cancel();
          // Il socket aperto non è più del client: chiuderlo non lo tocca.
          client.close(force: true);
        }
      },
      onCancel: () {
        cancelled = true;
        client.close(force: true);
        // Manda subito il frame di chiusura; la risposta di ComfyUI chiude
        // il resto, o dopo 5 s lo fa l'SDK.
        socket?.close().ignore();
      },
    );
    return out.stream;
  }

  /// La stretta di mano di RFC 6455 verso [url] (`ws://`): una GET che non
  /// segue i rimandi, senza estensioni, e una risposta che deve essere 101
  /// con `Upgrade: websocket` e il `Sec-WebSocket-Accept` della chiave. Poi
  /// il socket diventa un WebSocket con il tetto [maxSocketFrameBytes].
  static Future<WebSocket> _handshake(HttpClient client, Uri url) async {
    final key = base64Encode(
      List<int>.generate(16, (_) => _nonce.nextInt(256)),
    );
    final request = await client.openUrl('GET', url.replace(scheme: 'http'));
    request.followRedirects = false;
    request.headers
      ..set(HttpHeaders.connectionHeader, 'Upgrade')
      ..set(HttpHeaders.upgradeHeader, 'websocket')
      ..set('Sec-WebSocket-Key', key)
      ..set(HttpHeaders.cacheControlHeader, 'no-cache')
      ..set('Sec-WebSocket-Version', '13');
    final response = await request.close();
    final accept = base64Encode(
      sha1.convert(utf8.encode('$key$_webSocketGuid')).bytes,
    );
    final connection = response.headers[HttpHeaders.connectionHeader];
    if (response.statusCode != HttpStatus.switchingProtocols ||
        connection == null ||
        !connection.any((value) => value.toLowerCase() == 'upgrade') ||
        response.headers.value(HttpHeaders.upgradeHeader)?.toLowerCase() !=
            'websocket' ||
        response.headers.value('Sec-WebSocket-Accept') != accept) {
      throw WebSocketException(
        'ComfyUI non ha aperto il WebSocket (${response.statusCode})',
        response.statusCode,
      );
    }
    return WebSocket.fromUpgradedSocket(
      await response.detachSocket(),
      serverSide: false,
      compression: CompressionOptions.compressionOff,
      maxPayloadLength: maxSocketFrameBytes,
    );
  }
}
