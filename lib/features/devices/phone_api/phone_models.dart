import 'dart:async';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/ai_settings_providers.dart';
import '../../../core/services/close_reminder.dart';
import '../../../core/services/ds4_model.dart' show Ds4Rocm;
import '../../../core/services/engine_live.dart';
import '../../../core/services/gpu_lease_provider.dart';
import '../../../core/services/engine_family.dart';
import '../../../core/services/local_ai_presets.dart';
import '../../../core/services/model_suggestions_service.dart'
    show OllamaModelInfo;
import '../../../core/services/ollama_admin.dart';
import '../../../core/services/qwen_model.dart';
import '../../ai_assistant/services/outgoing_scrub.dart';
import '../../settings/models/extended_settings.dart';
import '../../settings/providers/ds4_models_provider.dart';
import '../../settings/providers/ds4_providers.dart';
import '../../settings/providers/engine_controller.dart';
import '../../settings/providers/engines_live_provider.dart';
import '../../settings/providers/extended_settings_provider.dart';
import '../../settings/providers/local_server_providers.dart';
import '../../settings/providers/machine_providers.dart';
import '../../settings/providers/model_downloads_provider.dart';
import '../../settings/providers/ollama_inventory_provider.dart';
import '../../settings/providers/ollama_jobs_provider.dart';
import '../../settings/services/model_catalog.dart';
import '../../settings/widgets/ai/model_params/model_params_text.dart'
    show engineShortName;
import '../../settings/widgets/ai/ollama_models_section.dart'
    show ollamaModelRoles;
import 'phone_session_api.dart' show PhoneApiError;

/// Un nome di modello com'è nella libreria di Ollama: «qwen3:32b»,
/// «hf.co/autore/modello:Q4_K_M». Il telefono lo scrive a mano, quindi si
/// legge come non fidato: niente spazi, niente `..`, niente schema.
final _modelName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._/-]*(:[A-Za-z0-9._-]+)?$');

/// [raw] se è un nome di modello, altrimenti un rifiuto.
String checkModelName(Object? raw) {
  final name = raw is String ? raw.trim() : '';
  if (name.length > 200 || name.contains('..') || !_modelName.hasMatch(name)) {
    throw const PhoneApiError(
      'badModel',
      'Questo non è il nome di un modello. Esempio: qwen3:8b.',
    );
  }
  return name;
}

/// Quello che un modello di Ollama sta facendo per il telefono.
enum _ModelOp {
  loading('carico'),
  unloading('tolgo dalla memoria'),
  deleting('elimino');

  const _ModelOp(this.label);

  final String label;
}

/// I modelli AI del computer, dal telefono e dal tablet: cosa c'è, cosa gira,
/// e le stesse azioni della scheda Motore (`models.*`, `engine.*`).
///
/// Non ha regole sue: passa dalle porte della scheda Motore
/// ([EngineController], [OllamaJobs], [ModelDownloads], [OllamaAdmin]) e ne
/// rispetta i rifiuti (una generazione ha la scheda, DS4 e Qwen non stanno
/// insieme, un modello in uso non si elimina).
///
/// Un'azione risponde **subito**: un motore ci mette anche un minuto e la
/// richiesta del telefono scade a 15 secondi. Com'è finita si legge in
/// `last` di `models.get`. Per questo il provider non è autoDispose.
class PhoneModels {
  PhoneModels(this._ref, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Ref _ref;
  final DateTime Function() _clock;

  /// Ogni quanto si richiede a Ollama l'elenco: costa una lettura per modello.
  static const _inventoryTtl = Duration(seconds: 8);

  /// Oltre, una lettura non arriva in tempo per il telefono: si risponde con
  /// quello che si sa.
  static const _readTimeout = Duration(seconds: 5);

  /// Un messaggio di script oltre questa lunghezza non è un messaggio.
  static const _maxMessage = 400;

  List<OllamaInstalledModel>? _inventory;
  DateTime? _inventoryAt;
  Future<List<OllamaInstalledModel>?>? _reading;
  ({String model, _ModelOp op})? _op;
  ({bool ok, String text, int id})? _last;
  var _lastId = 0;

  /// Le famiglie che la build di DS4 carica: leggerle apre l'intero binario,
  /// quindi una volta per avvio dell'app.
  Future<Set<String>?>? _ds4Archs;

  AppLocalizations get _t => _ref.read(appL10nProvider);

  ExtendedAppSettings get _settings => _ref.read(extendedSettingsProvider);

  /// Una richiesta `models.*` o `engine.*`. [canManage]: il telefono può far
  /// lavorare l'agente; senza, legge soltanto.
  Future<Map<String, Object?>> handle(
    String method,
    Map<String, Object?> params, {
    required bool canManage,
  }) async {
    if (method == 'models.get') {
      return {'canManage': canManage, ...await _state()};
    }
    if (!canManage) {
      throw const PhoneApiError(
        'refused',
        'Da questo dispositivo i modelli si guardano soltanto: sul computer '
            'accendi «Può far lavorare l\'agente» per questo dispositivo.',
      );
    }
    final force = params['force'] == true;
    switch (method) {
      case 'models.download':
        await _download(checkModelName(params['model']));
      case 'models.cancelDownload':
        _cancelDownload(params['model']);
      case 'models.load':
        await _load(await _installed(params['model']));
      case 'models.unload':
        await _unload(await _installed(params['model']), force: force);
      case 'models.delete':
        await _delete(await _installed(params['model']));
      case 'models.use':
        await _use(await _installed(params['model']), params['role']);
      case 'engine.start':
        await _start(_engine(params['engine']));
      case 'engine.stop':
        await _stop(_engine(params['engine']), force: force);
      case 'engine.model':
        await _engineModel(
          _engine(params['engine']),
          params['model'],
          force: force,
        );
      case 'engine.use':
        await _useEngine(_engine(params['engine']), force: force);
      default:
        throw PhoneApiError(
          'unknownMethod',
          'Il computer non conosce «$method».',
        );
    }
    return {'accepted': true};
  }

  // --- Lettura ---------------------------------------------------------------

  Future<Map<String, Object?>> _state() async {
    final live = await _live();
    final settings = _settings;
    final ollamaUp = live.isUp(LocalAiBackend.ollama);
    final (models, qwen, ds4, suggestions, disk, gpu) = await (
      ollamaUp ? _readInventory() : Future<List<OllamaInstalledModel>?>.value(),
      _qwenJson(live, settings),
      _ds4Json(live, settings),
      _suggestions(),
      _diskFree(),
      _gpu(),
    ).wait;
    final block = _ollamaBlock(live, await _qwenOnGpu(live));
    final installed = {
      for (final m in models ?? const <OllamaInstalledModel>[]) m.name,
    };
    final job = _ref.read(modelDownloadsProvider).running;
    final last = _last;
    return {
      'engines': [
        // Ollama coi suoi modelli, Qwen compreso, poi DS4: l'ordine della
        // pagina Motore del computer.
        ?qwen,
        _engineJson(LocalAiBackend.ollama, live, settings),
        ?ds4,
        if (_inUse(settings) == LocalAiBackend.custom)
          _engineJson(LocalAiBackend.custom, live, settings),
      ],
      'ollama': {
        'up': ollamaUp,
        // Acceso ma l'elenco non è arrivato: non è «nessun modello».
        'read': models != null,
        if (block != null) 'blocked': block.message,
        'models': [
          for (final m in models ?? const <OllamaInstalledModel>[])
            _modelJson(m, settings, canLoad: block == null),
        ],
      },
      if (job != null)
        'download': {
          'model': job.label,
          'done': job.doneBytes,
          'total': ?job.totalBytes,
          'line': _clean(job.progressLineAt(_clock())),
          // Uno scaricamento di file per le immagini è partito dal computer:
          // da qui si vede e basta.
          'canCancel': job.kind == DownloadKind.ollama,
        },
      if (last != null)
        'last': {'id': last.id, 'ok': last.ok, 'text': last.text},
      'suggestions': [
        for (final s in suggestions)
          {
            'name': s.name,
            'title': s.displayName,
            'note': s.reason,
            'rating': s.ratingIcon,
            if (s.sizeGB != null) 'bytes': (s.sizeGB! * _gib).round(),
            'installed': ModelCatalog.isInstalled(s.name, installed),
          },
      ],
      'diskFree': ?disk,
      if (gpu != null) 'gpu': {'used': gpu.used, 'total': gpu.total},
    };
  }

  static const _gib = 1024 * 1024 * 1024;

  LocalAiBackend _inUse(ExtendedAppSettings s) =>
      LocalAiPresets.parse(s.aiBackendPreset);

  Future<EngineLive> _live() => _ref
      .read(engineProbeProvider)
      .read(
        customUrl: _inUse(_settings) == LocalAiBackend.custom
            ? _settings.ollamaEndpoint
            : null,
      );

  /// Un motore senza un menu di modelli suo, o la base di quelli che ce
  /// l'hanno.
  Map<String, Object?> _engineJson(
    LocalAiBackend engine,
    EngineLive live,
    ExtendedAppSettings settings,
  ) {
    final activity = _ref.read(engineControllerProvider).activityOf(engine);
    final model = switch (engine) {
      LocalAiBackend.ollama => settings.ollamaModelName,
      LocalAiBackend.custom => settings.customModelName,
      _ => null,
    }?.trim();
    return {
      'id': engine.name,
      'name': engine == LocalAiBackend.llamacpp
          ? EngineFamily.placeOf(engine)
          : engineShortName(engine, _t),
      'up': live.isUp(engine),
      'inUse': _inUse(settings) == engine,
      'canControl': _controllable(engine),
      if (activity != null) 'activity': activity.labelIn(_t),
      if (model != null && model.isNotEmpty) 'model': model,
      'models': const <Object?>[],
    };
  }

  /// Avviare e fermare Ollama su Linux apre sul computer la finestra della
  /// password: dal telefono non si offre. DS4 e Qwen solo se il loro script
  /// c'è (su macOS e Windows non c'è).
  bool _controllable(LocalAiBackend engine) =>
      (engine == LocalAiBackend.ds4 || engine == LocalAiBackend.llamacpp) &&
      _ref.read(engineControllerProvider.notifier).canControl(engine);

  /// Un motore che qui non c'è non si mostra.
  bool _shown(
    LocalAiBackend engine,
    EngineLive live,
    ExtendedAppSettings settings,
  ) => _controllable(engine) || live.isUp(engine) || _inUse(settings) == engine;

  Future<Map<String, Object?>?> _qwenJson(
    EngineLive live,
    ExtendedAppSettings settings,
  ) async {
    const engine = LocalAiBackend.llamacpp;
    if (!_shown(engine, live, settings)) return null;
    final loaded = await _qwenLoaded(live);
    final chosen = QwenModel.parse(settings.qwenModel);
    return {
      ..._engineJson(engine, live, settings),
      // Acceso con un file fuori elenco: non si dice un nome sbagliato.
      if (!live.isUp(engine))
        'model': chosen.label
      else if (loaded != null)
        'model': loaded.label,
      'models': [
        for (final m in QwenModel.values)
          {
            'id': m.name,
            'title': m.label,
            'line': m.summary,
            'chosen': m == chosen,
            'loaded': m == loaded,
          },
      ],
    };
  }

  Future<QwenModel?> _qwenLoaded(EngineLive live) async {
    if (!live.isUp(LocalAiBackend.llamacpp)) return null;
    final props = await _ref.read(engineProbeProvider).readQwenProps();
    return QwenModel.fromModelPath(props?.modelPath);
  }

  /// Il GGUF di cui valgono le misure: quello caricato, o quello scelto.
  Future<QwenModel> _qwenOnGpu(EngineLive live) async =>
      await _qwenLoaded(live) ?? QwenModel.parse(_settings.qwenModel);

  Future<List<Ds4DiskModel>> _ds4Disk() {
    final dir = _ref.read(ds4ControlServiceProvider).modelsDir;
    return _ref.read(ds4DiskListerProvider)(dir);
  }

  Future<Set<String>?> _ds4Families() => _ds4Archs ??= _ref
      .read(ds4BuildReaderProvider)(
        _ref.read(ds4ControlServiceProvider).binaryPath,
      )
      .then<Set<String>?>((a) => a, onError: (_) => null);

  Future<Map<String, Object?>?> _ds4Json(
    EngineLive live,
    ExtendedAppSettings settings,
  ) async {
    const engine = LocalAiBackend.ds4;
    if (!_shown(engine, live, settings)) return null;
    final up = live.isUp(engine);
    final disk = await _ds4Disk();
    final archs = await _orElse(_ds4Families(), null);
    final loaded = up
        ? await _ref.read(ds4ControlServiceProvider).loadedModel()
        : null;
    bool chosen(Ds4DiskModel d) => settings.ds4Model.isEmpty
        ? d.model?.serverId == settings.ds4ModelId
        : d.file == settings.ds4Model;
    final next = disk.where(chosen).firstOrNull;
    return {
      ..._engineJson(engine, live, settings),
      'model': up
          ? loaded?.name ?? loaded?.id ?? settings.ds4ModelId
          : next?.model?.label ?? next?.file ?? settings.ds4ModelId,
      'models': [
        for (final d in disk)
          if (_ds4Runs(d, archs))
            {
              'id': d.file,
              'title': d.model?.label ?? d.file,
              'line': [?d.model?.quantization, _gb(d.bytes)].join(' · '),
              'chosen': chosen(d),
              'loaded': loaded != null && d.model?.serverId == loaded.id,
            },
      ],
    };
  }

  /// Un modello che la scheda grafica o la build installata non caricano non
  /// si propone, come nel menu della scheda Motore.
  bool _ds4Runs(Ds4DiskModel d, Set<String>? archs) {
    final m = d.model;
    return m == null || (m.rocm != Ds4Rocm.no && m.loadsWith(archs));
  }

  static String _gb(int bytes) =>
      '${(bytes / _gib).toStringAsFixed(1).replaceAll('.', ',')} GB';

  Map<String, Object?> _modelJson(
    OllamaInstalledModel m,
    ExtendedAppSettings settings, {
    required bool canLoad,
  }) {
    final roles = _roles(m, settings);
    final op = _op;
    return {
      'name': m.name,
      'bytes': m.sizeBytes,
      'parameters': ?m.parameterSize,
      'quantization': ?m.quantization,
      'context': ?m.contextLength,
      'tools': m.usesTools,
      'thinks': m.thinks,
      'images': m.seesImages,
      'loaded': m.isLoaded,
      if (m.isLoaded) 'loadedBytes': m.loadedTotalBytes ?? m.loadedVramBytes,
      'roles': roles,
      'canLoad': canLoad && !m.isLoaded,
      'canDelete': roles.isEmpty,
      if (op != null && op.model == m.name) 'busy': op.op.label,
    };
  }

  /// A cosa serve un modello adesso. Il lettore delle immagini scelto conta
  /// anche mentre legge il modello della chat: non si elimina.
  List<String> _roles(OllamaInstalledModel m, ExtendedAppSettings settings) =>
      ollamaModelRoles(m.name, settings, const {}, l10n: _t);

  GpuBlock? _ollamaBlock(EngineLive live, QwenModel qwen) =>
      gpuBlockFor(LocalAiBackend.ollama, live, qwenModel: qwen);

  Future<List<OllamaInstalledModel>?> _readInventory() async {
    final at = _inventoryAt;
    if (at != null && _clock().difference(at) < _inventoryTtl) {
      return _inventory;
    }
    final reading = _reading ??= _ref
        .read(ollamaAdminProvider)
        .installed()
        .then((models) {
          _inventory = models;
          _inventoryAt = models == null ? null : _clock();
          return models;
        })
        .whenComplete(() => _reading = null);
    // Ollama occupato a caricare: si mostra l'elenco di prima.
    return _orElse(reading, _inventory);
  }

  void _forgetInventory() {
    _inventoryAt = null;
    _reading = null;
    // La scheda Motore, se è aperta, rilegge subito anche lei.
    for (final read in <ProviderBase<Object?>>[
      ollamaInventoryProvider,
      enginesLiveProvider,
    ]) {
      if (_ref.exists(read)) _ref.invalidate(read);
    }
  }

  Future<T> _orElse<T>(Future<T> read, T fallback) async {
    try {
      return await read.timeout(_readTimeout, onTimeout: () => fallback);
    } catch (_) {
      return fallback;
    }
  }

  Future<List<OllamaModelInfo>> _suggestions() async => [
    for (final m in await _orElse(
      _ref.read(recommendedModelsProvider.future),
      const <OllamaModelInfo>[],
    ))
      if (m.availableFor(LocalAiBackend.ollama)) m,
  ];

  Future<int?> _diskFree() {
    final probe = _ref.read(machineProbeProvider);
    return _orElse(probe.diskFreeBytes(probe.ollamaStorePath()), null);
  }

  Future<({int used, int total})?> _gpu() => _orElse(() async {
    final profile = await _ref.read(machineProfileProvider.future);
    final maker = profile.gpu?.maker;
    if (maker == null) return null;
    return _ref.read(machineProbeProvider).gpuVram(maker);
  }(), null);

  // --- Azioni ----------------------------------------------------------------

  LocalAiBackend _engine(Object? raw) =>
      LocalAiBackend.values.where((e) => e.name == raw).firstOrNull ??
      (throw const PhoneApiError('badEngine', 'Questo motore non c\'è.'));

  /// Il modello di Ollama con quel nome, letto adesso.
  Future<OllamaInstalledModel> _installed(Object? raw) async {
    final name = checkModelName(raw);
    final models = await _readInventory();
    if (models == null) {
      throw const PhoneApiError(
        'ollamaOff',
        'Ollama non risponde sul computer.',
      );
    }
    return models.where((m) => m.name == name).firstOrNull ??
        (throw const PhoneApiError(
          'gone',
          'Questo modello non è più sul computer.',
        ));
  }

  void _refuseIfWorking(List<RunningWorkItem> work, {required bool force}) {
    if (force || work.isEmpty) return;
    final first = work.first;
    final more = work.length - 1;
    // Il codice è suo: il telefono chiede conferma e rimanda con `force`.
    throw PhoneApiError(
      'working',
      _clean(
        'Sta lavorando: ${first.label} (${first.state})'
        '${more > 0 ? ' e altri $more' : ''}. Se continui, si interrompe.',
      ),
    );
  }

  Future<void> _download(String name) async {
    if (!(await _live()).isUp(LocalAiBackend.ollama)) {
      throw const PhoneApiError(
        'ollamaOff',
        'Ollama è spento sul computer: accendilo da lì, poi scarica.',
      );
    }
    final running = _ref.read(modelDownloadsProvider).running;
    if (running != null) {
      throw PhoneApiError('busy', _t.ojBusy(running.label));
    }
    final size = (await _suggestions())
        .where((m) => m.name == name)
        .firstOrNull
        ?.sizeGB;
    _run(() async {
      final jobs = _ref.read(ollamaJobsProvider.notifier);
      final ok = await jobs.download(
        name,
        activate: false,
        expectedBytes: size == null ? null : (size * _gib).round(),
      );
      final log = _ref.read(ollamaJobsProvider).log;
      return (ok: ok, text: log ?? '');
    });
  }

  void _cancelDownload(Object? model) {
    final running = _ref.read(modelDownloadsProvider).running;
    if (running == null ||
        running.kind != DownloadKind.ollama ||
        running.label != model) {
      throw const PhoneApiError('gone', 'Questo scaricamento è già finito.');
    }
    _ref.read(modelDownloadsProvider.notifier).cancel();
  }

  void _refuseIfPaused() {
    if (_ref.read(gpuLeaseProvider).textPaused) {
      throw PhoneApiError('gpu', _t.handoverEnginePaused);
    }
  }

  Future<void> _load(OllamaInstalledModel m) async {
    _refuseIfPaused();
    final live = await _live();
    final block = _ollamaBlock(live, await _qwenOnGpu(live));
    if (block != null) throw PhoneApiError('gpu', block.message);
    _model(m, _ModelOp.loading, (admin) => admin.load(m.name), (
      ok: _t.omLoaded,
      ko: _t.omNotLoaded,
    ));
  }

  Future<void> _unload(OllamaInstalledModel m, {required bool force}) async {
    _refuseIfWorking(
      _ref.read(engineRunningWorkProvider)(LocalAiBackend.ollama),
      force: force,
    );
    _model(m, _ModelOp.unloading, (admin) => admin.unload(m.name), (
      ok: _t.omUnloaded,
      ko: _t.omNotUnloaded(m.name),
    ));
  }

  Future<void> _delete(OllamaInstalledModel m) async {
    final roles = _roles(m, _settings);
    if (roles.isNotEmpty) {
      throw PhoneApiError(
        'inUse',
        'È in uso (${roles.join(', ')}): prima scegline un altro.',
      );
    }
    _model(m, _ModelOp.deleting, (admin) => admin.delete(m.name), (
      ok: _t.omDeleted,
      ko: _t.omNotDeleted,
    ));
  }

  /// Un'azione alla volta sui modelli di Ollama.
  void _model(
    OllamaInstalledModel m,
    _ModelOp op,
    Future<bool> Function(OllamaAdmin admin) act,
    ({String ok, String ko}) words,
  ) {
    final running = _op;
    if (running != null) {
      throw PhoneApiError(
        'busy',
        'Aspetta: ${running.op.label} ${running.model}.',
      );
    }
    _op = (model: m.name, op: op);
    _run(() async {
      try {
        final ok = await act(_ref.read(ollamaAdminProvider));
        return (ok: ok, text: '${m.name}: ${ok ? words.ok : words.ko}');
      } finally {
        _op = null;
      }
    });
  }

  /// Le tre scelte di «Usa per…» della scheda Motore.
  Future<void> _use(OllamaInstalledModel m, Object? role) {
    final s = _settings;
    final next = switch (role) {
      'chat' => s.copyWith(ollamaModelName: m.name),
      'reserve' when _inUse(s) != LocalAiBackend.ollama => s.copyWith(
        aiFallbackBackend: LocalAiBackend.ollama.name,
        aiFallbackModel: m.name,
        aiFailoverEnabled: true,
      ),
      'images' when m.seesImages => s.copyWith(ollamaVisionModel: m.name),
      _ => throw const PhoneApiError(
        'badRole',
        'Questo modello non si può usare per questo.',
      ),
    };
    return _ref.read(extendedSettingsProvider.notifier).setSettings(next);
  }

  void _refuseUncontrolled(LocalAiBackend engine) {
    if (_controllable(engine)) return;
    throw PhoneApiError(
      'refused',
      '${engineShortName(engine, _t)} si accende e si spegne solo dal '
          'computer.',
    );
  }

  void _refuseIfActing(LocalAiBackend engine) {
    final activity = _ref.read(engineControllerProvider).activityOf(engine);
    if (activity == null) return;
    throw PhoneApiError(
      'busy',
      _t.ecxBusy(engineShortName(engine, _t), activity.labelIn(_t)),
    );
  }

  Future<void> _start(LocalAiBackend engine) async {
    _refuseUncontrolled(engine);
    _refuseIfActing(engine);
    _refuseIfPaused();
    final live = await _live();
    final block = gpuBlockFor(engine, live, qwenModel: await _qwenOnGpu(live));
    if (block != null) throw PhoneApiError('gpu', block.message);
    _engineRun(engine, (c) => c.start(engine));
  }

  Future<void> _stop(LocalAiBackend engine, {required bool force}) async {
    _refuseUncontrolled(engine);
    _refuseIfActing(engine);
    _refuseIfWorking(
      _ref.read(engineRunningWorkProvider)(engine),
      force: force,
    );
    _engineRun(engine, (c) => c.stop(engine));
  }

  /// Sceglie il modello di Qwen o di DS4, come il menu della sua card: lo
  /// salva e, se il motore è acceso con un altro, lo riavvia.
  Future<void> _engineModel(
    LocalAiBackend engine,
    Object? id, {
    required bool force,
  }) async {
    _refuseUncontrolled(engine);
    _refuseIfActing(engine);
    final up = (await _live()).isUp(engine);
    final bool restart;
    final ExtendedAppSettings Function(ExtendedAppSettings) save;
    if (engine == LocalAiBackend.llamacpp) {
      final model =
          QwenModel.values.where((m) => m.name == id).firstOrNull ??
          (throw _noSuchModel);
      final path = up
          ? (await _ref.read(engineProbeProvider).readQwenProps())?.modelPath
          : null;
      restart = path != null && QwenModel.fromModelPath(path) != model;
      save = (s) => s.copyWith(qwenModel: model.name);
    } else {
      final archs = await _orElse(_ds4Families(), null);
      final model =
          (await _ds4Disk())
              .where((d) => d.file == id && _ds4Runs(d, archs))
              .firstOrNull ??
          (throw _noSuchModel);
      final loaded = up
          ? await _ref.read(ds4ControlServiceProvider).loadedModel()
          : null;
      restart = loaded != null && model.model?.serverId != loaded.id;
      save = (s) => s.copyWith(ds4Model: model.file);
    }
    if (restart) {
      _refuseIfPaused();
      _refuseIfWorking(
        _ref.read(engineRunningWorkProvider)(engine),
        force: force,
      );
    }
    await _ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(save(_settings));
    if (restart) _engineRun(engine, (c) => c.restart(engine));
  }

  static const _noSuchModel = PhoneApiError(
    'gone',
    'Questo modello non è sul computer.',
  );

  Future<void> _useEngine(LocalAiBackend engine, {required bool force}) async {
    if (!_shown(engine, await _live(), _settings) &&
        engine != LocalAiBackend.ollama) {
      throw const PhoneApiError('badEngine', 'Questo motore non c\'è.');
    }
    if (_inUse(_settings) == engine) return;
    _refuseIfWorking(_ref.read(allRunningWorkProvider)(), force: force);
    await _ref
        .read(extendedSettingsProvider.notifier)
        .setSettings(_settings.copyWith(aiBackendPreset: engine.name));
  }

  void _engineRun(
    LocalAiBackend engine,
    Future<EngineOutcome> Function(EngineController c) act,
  ) => _run(() async {
    final r = await act(_ref.read(engineControllerProvider.notifier));
    return (ok: r.ok, text: '${engineShortName(engine, _t)}: ${r.message}');
  });

  /// Fa [work] senza far aspettare il telefono e ne tiene l'esito.
  void _run(Future<({bool ok, String text})> Function() work) {
    unawaited(() async {
      ({bool ok, String text}) end;
      try {
        end = await work();
      } catch (e) {
        end = (ok: false, text: '$e');
      }
      _last = (ok: end.ok, text: _clean(end.text), id: ++_lastId);
      _forgetInventory();
    }());
  }

  /// Un testo che esce dal computer: senza segreti e non più lungo di un
  /// messaggio (uno script può rispondere con pagine di log).
  static String _clean(String text) {
    final safe = scrubOutgoing(text.trim());
    return safe.runes.length > _maxMessage
        ? '${String.fromCharCodes(safe.runes.take(_maxMessage))}…'
        : safe;
  }
}

/// Chi risponde a `models.*` e `engine.*`. Non autoDispose: un avvio chiesto
/// dal tablet va avanti anche a schermata chiusa. Sostituibile nei test.
final phoneModelsProvider = Provider<PhoneModels>((ref) => PhoneModels(ref));
