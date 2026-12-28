/// I modelli AI del computer visti dal telefono (`models.get`) e le azioni
/// che si possono chiedere (`models.*`, `engine.*`). Dart puro: è lo stesso
/// contratto di `ModelsReads.swift` sull'iPhone, con la stessa fixture.
library;

String? _str(Object? v) => v is String && v.isNotEmpty ? v : null;
int? _int(Object? v) => v is num ? v.toInt() : null;
List<T> _list<T>(Object? raw, T? Function(Map<Object?, Object?>) parse) => [
  if (raw is List)
    for (final r in raw)
      if (r is Map) ?parse(r),
];

/// Un modello che un motore può caricare (il menu di Qwen e di DS4).
class PhoneEngineModel {
  final String id;
  final String title;
  final String line;

  /// Quello che partirà alla prossima accensione.
  final bool chosen;

  /// Quello in memoria adesso.
  final bool loaded;

  const PhoneEngineModel({
    required this.id,
    required this.title,
    this.line = '',
    this.chosen = false,
    this.loaded = false,
  });

  static PhoneEngineModel? parse(Map<Object?, Object?> raw) {
    final id = _str(raw['id']);
    if (id == null) return null;
    return PhoneEngineModel(
      id: id,
      title: _str(raw['title']) ?? id,
      line: _str(raw['line']) ?? '',
      chosen: raw['chosen'] == true,
      loaded: raw['loaded'] == true,
    );
  }
}

/// Un motore AI del computer: Qwen, DS4, Ollama, Personalizzato.
class PhoneAiEngine {
  final String id;
  final String name;
  final bool up;

  /// È il motore con cui risponde il Core.
  final bool inUse;

  /// Si accende e si spegne anche da qui.
  final bool canControl;

  /// Cosa sta facendo («si accende…»), se sta facendo qualcosa.
  final String? activity;
  final String? model;
  final List<PhoneEngineModel> models;

  const PhoneAiEngine({
    required this.id,
    required this.name,
    this.up = false,
    this.inUse = false,
    this.canControl = false,
    this.activity,
    this.model,
    this.models = const [],
  });

  static PhoneAiEngine? parse(Map<Object?, Object?> raw) {
    final id = _str(raw['id']);
    if (id == null) return null;
    return PhoneAiEngine(
      id: id,
      name: _str(raw['name']) ?? id,
      up: raw['up'] == true,
      inUse: raw['inUse'] == true,
      canControl: raw['canControl'] == true,
      activity: _str(raw['activity']),
      model: _str(raw['model']),
      models: _list(raw['models'], PhoneEngineModel.parse),
    );
  }
}

/// Un modello installato in Ollama sul computer.
class PhoneInstalledModel {
  final String name;
  final int? bytes;
  final String? parameters;
  final String? quantization;
  final int? context;
  final bool tools;
  final bool thinks;
  final bool images;
  final bool loaded;

  /// A cosa serve adesso («Riserva»…): finché ne ha uno non si elimina.
  final List<String> roles;
  final bool canLoad;
  final bool canDelete;

  /// Cosa sta succedendo a questo modello («elimino»…).
  final String? busy;

  const PhoneInstalledModel({
    required this.name,
    this.bytes,
    this.parameters,
    this.quantization,
    this.context,
    this.tools = false,
    this.thinks = false,
    this.images = false,
    this.loaded = false,
    this.roles = const [],
    this.canLoad = false,
    this.canDelete = false,
    this.busy,
  });

  static PhoneInstalledModel? parse(Map<Object?, Object?> raw) {
    final name = _str(raw['name']);
    if (name == null) return null;
    final roles = raw['roles'];
    return PhoneInstalledModel(
      name: name,
      bytes: _int(raw['bytes']),
      parameters: _str(raw['parameters']),
      quantization: _str(raw['quantization']),
      context: _int(raw['context']),
      tools: raw['tools'] == true,
      thinks: raw['thinks'] == true,
      images: raw['images'] == true,
      loaded: raw['loaded'] == true,
      roles: roles is List ? roles.whereType<String>().toList() : const [],
      canLoad: raw['canLoad'] == true,
      canDelete: raw['canDelete'] == true,
      busy: _str(raw['busy']),
    );
  }
}

/// Lo scaricamento in corso sul computer: uno alla volta.
class PhoneModelDownload {
  final String model;
  final int done;
  final int? total;
  final String line;
  final bool canCancel;

  const PhoneModelDownload({
    required this.model,
    this.done = 0,
    this.total,
    this.line = '',
    this.canCancel = false,
  });

  /// Da 0 a 1, o null se il totale non si sa ancora.
  double? get fraction {
    final t = total;
    return t == null || t <= 0 ? null : (done / t).clamp(0.0, 1.0);
  }

  static PhoneModelDownload? parse(Object? raw) {
    if (raw is! Map) return null;
    final model = _str(raw['model']);
    if (model == null) return null;
    return PhoneModelDownload(
      model: model,
      done: _int(raw['done']) ?? 0,
      total: _int(raw['total']),
      line: _str(raw['line']) ?? '',
      canCancel: raw['canCancel'] == true,
    );
  }
}

/// Un modello consigliato per la macchina del computer.
class PhoneModelSuggestion {
  final String name;
  final String title;
  final String note;
  final String rating;
  final int? bytes;
  final bool installed;

  const PhoneModelSuggestion({
    required this.name,
    required this.title,
    this.note = '',
    this.rating = '',
    this.bytes,
    this.installed = false,
  });

  static PhoneModelSuggestion? parse(Map<Object?, Object?> raw) {
    final name = _str(raw['name']);
    if (name == null) return null;
    return PhoneModelSuggestion(
      name: name,
      title: _str(raw['title']) ?? name,
      note: _str(raw['note']) ?? '',
      rating: _str(raw['rating']) ?? '',
      bytes: _int(raw['bytes']),
      installed: raw['installed'] == true,
    );
  }
}

/// Com'è finita l'ultima azione chiesta: il computer risponde subito «ho
/// capito», l'esito arriva qui.
typedef PhoneModelOutcome = ({int id, bool ok, String text});

/// La risposta di `models.get`.
class PhoneModelsState {
  /// Il permesso «Può far lavorare l'agente» di questo telefono: senza, si
  /// guarda soltanto.
  final bool canManage;
  final List<PhoneAiEngine> engines;
  final bool ollamaUp;

  /// L'elenco dei modelli è arrivato. Falso non vuol dire «nessun modello».
  final bool ollamaRead;

  /// Perché adesso Ollama non può caricare un modello.
  final String? ollamaBlocked;
  final List<PhoneInstalledModel> models;
  final PhoneModelDownload? download;
  final PhoneModelOutcome? last;
  final List<PhoneModelSuggestion> suggestions;
  final int? diskFree;
  final int? gpuUsed;
  final int? gpuTotal;

  const PhoneModelsState({
    this.canManage = false,
    this.engines = const [],
    this.ollamaUp = false,
    this.ollamaRead = false,
    this.ollamaBlocked,
    this.models = const [],
    this.download,
    this.last,
    this.suggestions = const [],
    this.diskFree,
    this.gpuUsed,
    this.gpuTotal,
  });

  static PhoneModelsState fromJson(Map<String, Object?> raw) {
    final ollama = raw['ollama'] is Map ? raw['ollama'] as Map : const {};
    final gpu = raw['gpu'] is Map ? raw['gpu'] as Map : const {};
    final last = raw['last'] is Map ? raw['last'] as Map : const {};
    final lastId = _int(last['id']);
    return PhoneModelsState(
      canManage: raw['canManage'] == true,
      engines: _list(raw['engines'], PhoneAiEngine.parse),
      ollamaUp: ollama['up'] == true,
      ollamaRead: ollama['read'] == true,
      ollamaBlocked: _str(ollama['blocked']),
      models: _list(ollama['models'], PhoneInstalledModel.parse),
      download: PhoneModelDownload.parse(raw['download']),
      last: lastId == null
          ? null
          : (
              id: lastId,
              ok: last['ok'] == true,
              text: _str(last['text']) ?? '',
            ),
      suggestions: _list(raw['suggestions'], PhoneModelSuggestion.parse),
      diskFree: _int(raw['diskFree']),
      gpuUsed: _int(gpu['used']),
      gpuTotal: _int(gpu['total']),
    );
  }

  /// I consigliati che sul computer non ci sono ancora.
  List<PhoneModelSuggestion> get toDownload => [
    for (final s in suggestions)
      if (!s.installed) s,
  ];

  /// Qualcosa sta cambiando: si rilegge più spesso.
  bool get isMoving =>
      download != null ||
      engines.any((e) => e.activity != null) ||
      models.any((m) => m.busy != null);

  /// Ha senso proporre «riserva» solo se il motore principale non è già
  /// Ollama (il computer la rifiuterebbe).
  bool get canUseAsReserve => engines.any((e) => e.inUse && e.id != 'ollama');
}

/// Una richiesta della persona sui modelli del computer.
class PhoneModelAction {
  final String method;
  final Map<String, Object?> params;

  const PhoneModelAction._(this.method, this.params);

  PhoneModelAction.download(String model)
    : this._('models.download', {'model': model});
  PhoneModelAction.cancelDownload(String model)
    : this._('models.cancelDownload', {'model': model});
  PhoneModelAction.load(String model) : this._('models.load', {'model': model});
  PhoneModelAction.unload(String model)
    : this._('models.unload', {'model': model});
  PhoneModelAction.delete(String model)
    : this._('models.delete', {'model': model});

  /// [role]: `chat`, `reserve` o `images`.
  PhoneModelAction.use(String model, String role)
    : this._('models.use', {'model': model, 'role': role});
  PhoneModelAction.startEngine(String engine)
    : this._('engine.start', {'engine': engine});
  PhoneModelAction.stopEngine(String engine)
    : this._('engine.stop', {'engine': engine});
  PhoneModelAction.chooseModel(String engine, String model)
    : this._('engine.model', {'engine': engine, 'model': model});
  PhoneModelAction.useEngine(String engine)
    : this._('engine.use', {'engine': engine});

  /// `force` solo dopo che la persona ha letto cosa si interrompe e ha
  /// confermato: il computer rifiuta col codice `working` finché manca.
  Map<String, Object?> paramsWith({bool force = false}) => {
    ...params,
    if (force) 'force': true,
  };
}
