import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'dart:async';
import 'dart:io' show FileSystemException;
import 'dart:isolate' show Isolate;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/image_engine/comfy_state.dart' show comfyLogErrors;
import '../../../core/image_engine/comfy_templates.dart';
import '../../../core/image_engine/io/comfy_container.dart';
import '../../../core/image_engine/io/comfy_setup_reader.dart';
import '../../../core/image_engine/io/image_engine_cache.dart';
import '../../../core/model_catalog/fit.dart' show compareVersions;
import '../../../core/services/comfyui_client.dart';
import '../../../core/local_services/local_services.dart' show localServiceById;
import '../../connections/local_services/local_web_screen.dart'
    show openLocalPageOnRoot;
import '../models/extended_settings.dart';
import 'extended_settings_provider.dart';
import 'image_models_providers.dart'
    show comfyLoadersProvider, comfyStatsProvider;
import 'image_trial_controller.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

// The image engine's doors (spec 2026-11-23-image-engine-deck, §8): the
// `comfyui` container, ComfyUI at the saved address, the probe that tells
// the cards what ComfyUI is now, and the cache in ~/.brainiac. The settings
// tests replace every one of them (`imageFakes`): no test runs docker,
// knocks on a port or writes in ~/.brainiac.

/// The one door to the `comfyui` container: fixed argv, no shell, only the
/// container born from `~/ai/compose/comfy.yml`. A `docker` that outlives
/// its timeout is killed, so a hung daemon never piles processes up; its
/// log is read with bytes that are not UTF-8 as U+FFFD
/// ([ComfyContainerControl.onThisMachine]).
final comfyContainerControlProvider = Provider<ComfyContainerControl>(
  (ref) => ComfyContainerControl.onThisMachine(home: userHomeDir() ?? ''),
);

/// ComfyUI at an address: the client the probe and the controller talk
/// through (loopback only, no redirect, capped bodies). Tests hand in one
/// on a fake transport.
final comfyClientProvider = Provider<ComfyUiClient Function(String endpoint)>(
  (ref) =>
      (endpoint) => ComfyUiClient(endpoint),
);

/// What ComfyUI was at one look.
class ComfyLive {
  const ComfyLive({this.answers, this.stats, this.queue, this.container});

  /// Whether `/system_stats` answered 200. Null when nothing was asked: the
  /// image engine is not ComfyUI, or its address is refused.
  final bool? answers;

  /// What ComfyUI said of itself; null when it did not answer.
  final ComfySystemStats? stats;

  /// Its jobs, also the browser's; null when it did not answer.
  final ({int running, int pending})? queue;

  /// What Docker says of the container: read only on a look where the port
  /// was silent, the one case where it tells the states apart.
  final ContainerLookup? container;
}

/// How often [comfyLiveProvider] looks. Tests set a long period.
final comfyProbeEvery = Provider<Duration>((ref) => const Duration(seconds: 4));

/// ComfyUI now, for the cards and the GPU notes (spec §8.4): `/system_stats`
/// at once and then every [comfyProbeEvery] while someone watches, `/queue`
/// when it answers, and `docker inspect` only on a look where the port is
/// silent: one process every 4 s, only when it tells the states apart. A
/// look still running when the next is due skips it, so a Docker that
/// answers slowly never has two inspects at once; one still running when
/// nobody watches any more asks neither the queue nor Docker.
///
/// Only with ComfyUI as the image engine and an address
/// [ComfyUiClient.refusalFor] accepts; otherwise one [ComfyLive] that asked
/// nothing. It must never read the image engine controller: the controller
/// invalidates it after each action, and Riverpod refuses that from a
/// provider it depends on.
final comfyLiveProvider = StreamProvider.autoDispose<ComfyLive>((ref) {
  final (backend, endpoint) = ref.watch(
    extendedSettingsProvider.select((s) => (s.imageBackend, s.imageEndpoint)),
  );
  if (backend != ExtendedAppSettings.imageBackendComfyui ||
      ComfyUiClient.refusalFor(endpoint) != null) {
    return Stream.value(const ComfyLive());
  }
  final comfy = ref.watch(comfyClientProvider)(endpoint);
  final docker = ref.watch(comfyContainerControlProvider);
  final every = ref.watch(comfyProbeEvery);
  final looks = StreamController<ComfyLive>();
  var looking = false;
  Future<void> look() async {
    if (looking) return;
    looking = true;
    try {
      final stats = await comfy.systemStats();
      // Nobody watches any more: a look still running stops here, before
      // ComfyUI's queue and before Docker.
      if (looks.isClosed) return;
      final queue = stats == null ? null : await comfy.queue();
      if (looks.isClosed) return;
      final container = stats == null ? await _inspect(docker) : null;
      if (!looks.isClosed) {
        looks.add(
          ComfyLive(
            answers: stats != null,
            stats: stats,
            queue: queue,
            container: container,
          ),
        );
      }
    } finally {
      looking = false;
    }
  }

  final timer = every > Duration.zero
      ? Timer.periodic(every, (_) => unawaited(look()))
      : null;
  ref.onDispose(() {
    timer?.cancel();
    unawaited(looks.close());
  });
  unawaited(look());
  return looks.stream;
});

/// The address is not one of the ports our container publishes (spec §8.1).
String _otherPort(AppLocalizations t) => t.iepOtherPort;

/// ComfyUI answers, and there is no `comfyui` container.
String _notInContainer(AppLocalizations t) => t.iepNotInContainer;

/// Whether the app drives the `comfyui` container for the saved
/// [endpoint] — the card's Avvia, Ferma and Riavvia, the GGUF repair, and
/// its `docker logs` read as the log of the ComfyUI in use (the log page
/// and the badge on «Log») — and, when it does not, why (spec §8.1). Only
/// our container (born from ~/ai/compose/comfy.yml), and only when the
/// address is one of the ports it publishes; a stopped container's are the
/// ones it binds (`HostConfig.PortBindings`,
/// [ComfyContainerControl.parseInspect]). One that says none is judged
/// once it runs. An address the loopback rule refuses drives nothing, and
/// says nothing here: the field says why.
/// [seen] is what Docker said last (null: not yet, and nothing to say);
/// [answers] whether ComfyUI answers.
({bool drives, String? why}) comfyControl(
  ContainerLookup? seen, {
  required String endpoint,
  required bool? answers,
  AppLocalizations? l10n,
}) {
  final t = l10n ?? italianL10n;
  if (seen == null || ComfyUiClient.refusalFor(endpoint) != null) {
    return (drives: false, why: null);
  }
  switch (seen.verdict) {
    case ContainerVerdict.ours:
      final published = seen.info?.publishedPorts ?? const <int>[];
      if (published.isNotEmpty &&
          !published.contains(ComfyUiClient.portOf(endpoint))) {
        return (drives: false, why: _otherPort(t));
      }
      return (drives: true, why: null);
    case ContainerVerdict.notOurs:
      return (drives: false, why: ComfyContainerControl.notOursMessage);
    case ContainerVerdict.missing:
      return (drives: false, why: answers == true ? _notInContainer(t) : null);
    case ContainerVerdict.dockerUnavailable:
      return (drives: false, why: seen.reason ?? t.iepDockerSilent);
    case ContainerVerdict.noDocker:
      return (drives: false, why: seen.reason ?? t.iepNoDocker);
  }
}

/// What Docker says of the container, never an error: the door already
/// turns a failed `docker` into a reason, and whatever else it lets slip is
/// Docker not answering too.
Future<ContainerLookup> _inspect(ComfyContainerControl docker) async {
  try {
    return await docker.inspect();
  } catch (e) {
    return ContainerLookup(
      ContainerVerdict.dockerUnavailable,
      reason: 'Docker non risponde: $e',
    );
  }
}

/// What Docker says of the `comfyui` container for ComfyUI's card: read when
/// the card comes up, again each time the port flips (silent ↔ answering:
/// one `docker inspect` per flip, not one per look), after each of the
/// card's actions and at «Controlla di nuovo». The probe asks Docker only
/// while the port is silent; the card needs the verdict also while ComfyUI
/// answers: whose container it is (where ComfyUI lives, whether the app
/// drives it) and which ports it publishes. A container started from
/// outside meanwhile is seen at the flip, with the ports it publishes now.
/// Never an error ([_inspect]).
final comfyContainerLookupProvider =
    FutureProvider.autoDispose<ContainerLookup>((ref) {
      ref.watch(comfyLiveProvider.select((l) => l.valueOrNull?.answers));
      return _inspect(ref.watch(comfyContainerControlProvider));
    });

/// What ComfyUI said of itself, read again when it comes or goes without
/// the app (started from a terminal, stopped, fallen): when the probe's
/// `answers` flips — silent to answering, answering to silent — its stats,
/// the files its loaders list, its nodes and its templates are read again,
/// the trigger of [comfyContainerLookupProvider]. Never at a look that does
/// not flip, nor at the first look: the reads and the probe begin
/// together. Before, a ComfyUI started from a terminal kept «ComfyUI è
/// spento» on the recipe rows, and «ComfyUI non risponde» under «Prova»,
/// until «Controlla di nuovo». After the app's own start or stop, which
/// reads ComfyUI again by itself, the flip reads it once more.
///
/// The one place of that trigger, kept alive by the full big card of
/// ComfyUI, which watches the probe anyway (the pages of the image engine
/// open over it): it reads nothing itself, and only listens to the probe
/// the card already runs.
final comfyReadAgainOnFlipProvider = Provider.autoDispose<void>((ref) {
  ref.listen<bool?>(comfyLiveProvider.select((l) => l.valueOrNull?.answers), (
    before,
    now,
  ) {
    if (before == null || now == null || before == now) return;
    for (final read in <ProviderOrFamily>[
      comfyStatsProvider,
      comfyLoadersProvider,
      comfyNodeFactsProvider,
      comfyTemplatesProvider,
    ]) {
      ref.invalidate(read);
    }
  });
});

/// The errors in our container's log since its last start
/// ([comfyLogErrors], from the `State.StartedAt` Docker says), for the
/// badge on «Log» (spec §9): `docker logs` read with
/// [comfyContainerLookupProvider], only for the container the app drives
/// at the saved address ([comfyControl]): never for one that is not ours,
/// nor for ours when the address is another port's ComfyUI. 0 when there
/// is nothing to read.
final comfyLogErrorsProvider = FutureProvider.autoDispose<int>((ref) async {
  final docker = ref.watch(comfyContainerControlProvider);
  final endpoint = ref.watch(
    extendedSettingsProvider.select((s) => s.imageEndpoint),
  );
  final lookup = await ref.watch(comfyContainerLookupProvider.future);
  if (!comfyControl(lookup, endpoint: endpoint, answers: null).drives) {
    return 0;
  }
  try {
    return comfyLogErrors(
      await docker.logs(),
      startedAt: lookup.info?.startedAt,
    );
  } catch (_) {
    return 0;
  }
});

/// How `~/ai` sets ComfyUI up (spec §7.2): the compose's volume for the
/// images and its command, the start script, the packs in `custom_nodes`.
/// Read once, and again at «Controlla di nuovo»; never written. Only the
/// card of ComfyUI in use reads it: with «Nessuno» the app does not read
/// ComfyUI's folder. The settings tests hand in a fixed one (`imageFakes`).
final comfySetupProvider = FutureProvider<ComfySetup>(
  (ref) => readComfySetup(home: userHomeDir() ?? ''),
);

/// Whether a «Prova» or a generation runs now, as its controller says: Ferma and Riavvia
/// wait for it (spec §8.2). The controller asks at each call. Typed out:
/// the trial's controller reads the image engine's in turn.
final Provider<bool Function()> imageTrialRunningProvider =
    Provider<bool Function()>(
      (ref) =>
          () =>
              ref.read(imageTrialProvider.notifier).running ||
              ref.read(imageGenerationProvider.notifier).running,
    );

/// The image engine's files, in `~/.brainiac/image_engine/`. The tests
/// hand in one on a folder of theirs (`imageFakes` keeps it in memory).
final imageEngineCacheProvider = Provider<ImageEngineCache>(
  (ref) => ImageEngineCache(),
);

/// What `/object_info` said, by the boot of ComfyUI that said it: lives
/// with the app, while [comfyNodeFactsProvider] comes and goes with the
/// pages. A read still running is shared, not repeated.
class _NodeFactsMemo {
  String? bootId;
  Future<NodeFacts?>? facts;
}

final _nodeFactsMemoProvider = Provider<_NodeFactsMemo>(
  (ref) => _NodeFactsMemo(),
);

/// The nodes this ComfyUI has (spec §10.1 and §16): `/object_info` (2,3 MB
/// today) read once per boot of ComfyUI, the `server_boot_id` of
/// `/api/features` asked at each build; kept in memory, and read again
/// when that id changes. A read that brought nothing is tried again at the
/// next build. Null when ComfyUI is silent or does not say its boot id,
/// and, asking nothing, when the image engine is not ComfyUI.
final comfyNodeFactsProvider = FutureProvider.autoDispose<NodeFacts?>((
  ref,
) async {
  final (backend, endpoint) = ref.watch(
    extendedSettingsProvider.select((s) => (s.imageBackend, s.imageEndpoint)),
  );
  if (backend != ExtendedAppSettings.imageBackendComfyui) return null;
  final comfy = ref.watch(comfyClientProvider)(endpoint);
  final memo = ref.watch(_nodeFactsMemoProvider);
  final boot = await comfy.bootId();
  if (boot == null) return null;
  final known = memo.facts;
  if (memo.bootId == boot && known != null) return known;
  final reading = comfy.objectInfoRaw().then(
    (raw) => raw == null ? null : parseObjectInfo(raw),
  );
  memo
    ..bootId = boot
    ..facts = reading;
  final facts = await reading;
  if (facts == null && identical(memo.facts, reading)) {
    memo
      ..bootId = null
      ..facts = null;
  }
  return facts;
});

/// ComfyUI's templates at one read (spec §10.1).
class TemplatesSnapshot {
  const TemplatesSnapshot({
    required this.version,
    required this.readAt,
    required this.fromCache,
    required this.templates,
    required this.skipped,
  });

  /// `installed_templates_version` of the ComfyUI that gave them:
  /// «0.11.114»; empty when it did not say. Only a version that can name a
  /// folder is cached.
  final String version;

  /// When ComfyUI gave them: now when it answers; from the cache, the last
  /// time it answered with [version] («Dall'ultima volta che ComfyUI era
  /// acceso, il 23 novembre»).
  final DateTime readAt;

  /// Read from the cache: ComfyUI was silent, or gave no index.
  final bool fromCache;

  /// Every template of the index, in its order: the local ones with their
  /// workflow when it was read ([ComfyTemplate.workflowRead]), the others
  /// as the index says.
  final List<ComfyTemplate> templates;

  /// What the index held that is no template ([parseTemplatesIndex]).
  final int skipped;
}

/// ComfyUI's built-in workflows (spec §10.1). With ComfyUI answering: its
/// index, and the workflows of the local candidates (`openSource` not
/// false), kept in the cache by templates version
/// (`templates/<version>/index.json`, `templates/<version>/<name>.json`).
/// What the cache holds is never asked again; the rest is asked four at a
/// time, and only what reads as an index or a workflow is kept. A new
/// version written keeps the cache to two: it and the one ComfyUI gave
/// before it. With ComfyUI silent, or giving no index: the cached version
/// it gave last (`fromCache`), or null when there is none. Null, asking
/// and reading nothing, when the image engine is not ComfyUI. The index
/// and the workflows (about 10 MB of JSON) are parsed off the UI isolate;
/// the network and the disk stay on it.
final comfyTemplatesProvider = FutureProvider.autoDispose<TemplatesSnapshot?>((
  ref,
) async {
  final (backend, endpoint) = ref.watch(
    extendedSettingsProvider.select((s) => (s.imageBackend, s.imageEndpoint)),
  );
  if (backend != ExtendedAppSettings.imageBackendComfyui) return null;
  final comfy = ref.watch(comfyClientProvider)(endpoint);
  final cache = ref.watch(imageEngineCacheProvider);
  var alive = true;
  ref.onDispose(() => alive = false);
  final stats = await comfy.systemStats();
  if (stats != null) {
    final live = await _liveTemplates(
      comfy,
      cache,
      stats.templatesVersion,
      alive: () => alive,
    );
    if (live != null) return live;
  }
  return _cachedTemplates(cache, alive: () => alive);
});

/// How many workflows are asked of ComfyUI at once.
const _workflowsAtOnce = 4;

/// The file of a templates version that says when ComfyUI last gave it,
/// in UTC: no `.json`, so no template's workflow is ever named so.
const _readAtFile = 'read_at';

/// A templates version that can name a folder of the cache: «0.11.114».
final _versionFolder = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$');

typedef _Workflow = ({List<TemplateFile> files, Set<String> nodeTypes});

typedef _Index = ({List<ComfyTemplate> templates, int skipped});

/// Templates with workflows read in, and the names whose body is no
/// workflow.
typedef _ReadIn = ({List<ComfyTemplate> templates, Set<String> unreadable});

/// The templates ComfyUI gives now, with what the cache holds of
/// [reported], its templates version. A version that cannot name a folder
/// is neither read from the cache nor kept; a new one written prunes the
/// cache ([_prune]). Null when the index does not come.
Future<TemplatesSnapshot?> _liveTemplates(
  ComfyUiClient comfy,
  ImageEngineCache cache,
  String? reported, {
  required bool Function() alive,
}) async {
  final readAt = DateTime.now();
  final version = reported != null && _versionFolder.hasMatch(reported)
      ? reported
      : null;
  final folder = version == null ? null : 'templates/$version';
  final cached = folder == null ? null : await cache.read('$folder/index.json');
  var index = cached == null ? null : _usable(await _parseIndexAway(cached));
  var kept = index != null;
  var written = false;
  if (index == null) {
    final raw = await comfy.templatesIndexRaw();
    if (raw == null) return null;
    final read = await _parseIndexAway(raw);
    // A reply with no template is what ComfyUI says now, never kept.
    if (read.templates.isEmpty) {
      return TemplatesSnapshot(
        version: reported ?? '',
        readAt: readAt,
        fromCache: false,
        templates: read.templates,
        skipped: read.skipped,
      );
    }
    index = read;
    written = folder != null && await _keep(cache, '$folder/index.json', raw);
    kept = written;
  }
  if (version != null && kept) {
    await _keep(
      cache,
      'templates/$version/$_readAtFile',
      readAt.toUtc().toIso8601String(),
    );
    if (written) await _prune(cache, version);
  }
  final templates = await _readWorkflows(
    index.templates,
    cache: cache,
    folder: folder,
    comfy: comfy,
    alive: alive,
  );
  return TemplatesSnapshot(
    version: reported ?? '',
    readAt: readAt,
    fromCache: false,
    templates: templates,
    skipped: index.skipped,
  );
}

/// The cached templates version ComfyUI gave last ([_versionsByRead]),
/// with the workflows the cache holds. A version that never said when is
/// not offered. Null when the cache holds none.
Future<TemplatesSnapshot?> _cachedTemplates(
  ImageEngineCache cache, {
  required bool Function() alive,
}) async {
  for (final (:version, :at) in await _versionsByRead(cache)) {
    // The ones that never said when come last.
    if (at == null) break;
    final folder = 'templates/$version';
    final body = await cache.read('$folder/index.json');
    final index = body == null ? null : _usable(await _parseIndexAway(body));
    if (index == null) continue;
    final templates = await _readWorkflows(
      index.templates,
      cache: cache,
      folder: folder,
      alive: alive,
    );
    return TemplatesSnapshot(
      version: version,
      readAt: at,
      fromCache: true,
      templates: templates,
      skipped: index.skipped,
    );
  }
  return null;
}

/// The cached templates versions, the one ComfyUI gave last first (after
/// a rollback, an older one; on the same instant, the higher version),
/// then the ones that never said when, highest first. Only the folders a
/// version can name.
Future<List<({String version, DateTime? at})>> _versionsByRead(
  ImageEngineCache cache,
) async {
  final seen = <({String version, DateTime? at})>[];
  for (final version in await cache.versions()) {
    if (!_versionFolder.hasMatch(version)) continue;
    final text = await cache.read('templates/$version/$_readAtFile');
    final at = text == null ? null : DateTime.tryParse(text.trim());
    seen.add((version: version, at: at?.toLocal()));
  }
  int byRead(DateTime? a, DateTime? b) => switch ((a, b)) {
    (final x?, final y?) => y.compareTo(x),
    (_?, null) => -1,
    (null, _?) => 1,
    _ => 0,
  };
  return seen..sort((a, b) {
    final read = byRead(a.at, b.at);
    if (read != 0) return read;
    final byVersion = compareVersions(b.version, a.version);
    return byVersion != 0 ? byVersion : b.version.compareTo(a.version);
  });
}

/// Keeps the cache to two templates versions: [current], just written, and
/// the one ComfyUI gave before it ([_versionsByRead]). The others go,
/// folder and all; one that does not go stays until the next new version.
Future<void> _prune(ImageEngineCache cache, String current) async {
  final others = [
    for (final v in await _versionsByRead(cache))
      if (v.version != current) v.version,
  ];
  for (final version in others.skip(1)) {
    try {
      await cache.removeVersion(version);
    } on FileSystemException {
      // It stays: the next new version tries again.
    }
  }
}

/// [body] parsed as an index, off the UI isolate.
Future<_Index> _parseIndexAway(String body) => Isolate.run(
  () => parseTemplatesIndex(body),
  debugName: 'comfy templates index',
);

/// [index] when it holds at least one template.
_Index? _usable(_Index index) => index.templates.isEmpty ? null : index;

/// Whether [t]'s workflow is read: a local candidate, by a name ComfyUI
/// serves and the cache can hold. `index` is the index's own file, there
/// and in ComfyUI.
bool _candidate(ComfyTemplate t) =>
    isLocalTemplate(t, null) &&
    t.name != 'index' &&
    ComfyUiClient.templateName.hasMatch(t.name);

/// [templates] with the workflows of their candidates read in (§10.1).
/// Their bodies come from the cache under [folder], else from [comfy]
/// when given, and are all parsed in one run off the UI isolate. What
/// ComfyUI gave is kept when it reads as a workflow; a cached body that
/// does not is asked of ComfyUI again.
Future<List<ComfyTemplate>> _readWorkflows(
  List<ComfyTemplate> templates, {
  required ImageEngineCache cache,
  required String? folder,
  ComfyUiClient? comfy,
  required bool Function() alive,
}) async {
  final names = {
    for (final t in templates)
      if (_candidate(t)) t.name,
  };
  final bodies = await _bodies(
    names,
    cache: cache,
    folder: folder,
    comfy: comfy,
    alive: alive,
  );
  var read = await _readInAway(templates, {
    ...bodies.cached,
    ...bodies.fetched,
  });
  await _keepWorkflows(cache, folder, bodies.fetched, read.unreadable);
  final stale = [
    for (final name in bodies.cached.keys)
      if (read.unreadable.contains(name)) name,
  ];
  if (stale.isNotEmpty && comfy != null) {
    final again = await _bodies(
      stale,
      cache: cache,
      folder: null,
      comfy: comfy,
      alive: alive,
    );
    read = await _readInAway(read.templates, again.fetched);
    await _keepWorkflows(cache, folder, again.fetched, read.unreadable);
  }
  return read.templates;
}

/// The workflow bodies of [names], by name, at most [_workflowsAtOnce] at
/// a time: from the cache under [folder] when it holds one, else from
/// [comfy] (when given). What does not come is left out. Nothing new
/// starts once the reader is gone.
Future<({Map<String, String> cached, Map<String, String> fetched})> _bodies(
  Iterable<String> names, {
  required ImageEngineCache cache,
  required String? folder,
  ComfyUiClient? comfy,
  required bool Function() alive,
}) async {
  final queue = names.iterator;
  final cached = <String, String>{};
  final fetched = <String, String>{};
  Future<void> worker() async {
    while (alive() && queue.moveNext()) {
      final name = queue.current;
      final kept = folder == null
          ? null
          : await cache.read('$folder/$name.json');
      if (kept != null) {
        cached[name] = kept;
        continue;
      }
      final raw = await comfy?.templateRaw(name);
      if (raw != null) fetched[name] = raw;
    }
  }

  await Future.wait([for (var i = 0; i < _workflowsAtOnce; i++) worker()]);
  return (cached: cached, fetched: fetched);
}

/// [_readIn] off the UI isolate; [templates] as they are when there is no
/// body. Not `async`: the closure carries [templates] and [bodies] only.
Future<_ReadIn> _readInAway(
  List<ComfyTemplate> templates,
  Map<String, String> bodies,
) => bodies.isEmpty
    ? Future.value((templates: templates, unreadable: <String>{}))
    : Isolate.run(
        () => _readIn(templates, bodies),
        debugName: 'comfy templates workflows',
      );

/// [templates] with the workflows in [bodies] (by name) read in, and the
/// names whose body is no workflow. Pure: it runs on another isolate.
_ReadIn _readIn(List<ComfyTemplate> templates, Map<String, String> bodies) {
  final workflows = <String, _Workflow>{};
  final unreadable = <String>{};
  for (final MapEntry(key: name, value: body) in bodies.entries) {
    final workflow = parseTemplateWorkflow(body);
    if (workflow == null) {
      unreadable.add(name);
    } else {
      workflows[name] = workflow;
    }
  }
  return (
    templates: _withWorkflows(templates, workflows),
    unreadable: unreadable,
  );
}

/// Keeps under [folder] each body of [fetched] that read as a workflow.
Future<void> _keepWorkflows(
  ImageEngineCache cache,
  String? folder,
  Map<String, String> fetched,
  Set<String> unreadable,
) async {
  if (folder == null) return;
  for (final MapEntry(key: name, value: body) in fetched.entries) {
    if (!unreadable.contains(name)) {
      await _keep(cache, '$folder/$name.json', body);
    }
  }
}

/// [templates] with their workflows: each candidate whose workflow came.
List<ComfyTemplate> _withWorkflows(
  List<ComfyTemplate> templates,
  Map<String, _Workflow> workflows,
) => [
  for (final t in templates)
    switch (_candidate(t) ? workflows[t.name] : null) {
      final w? => t.copyWithWorkflow(files: w.files, nodeTypes: w.nodeTypes),
      null => t,
    },
];

/// Puts [text] at [rel] in [cache]; false when the disk refuses (a link on
/// the way, no room): what was read still counts, it is only not kept.
Future<bool> _keep(ImageEngineCache cache, String rel, String text) async {
  try {
    await cache.write(rel, text);
    return true;
  } on FileSystemException {
    return false;
  }
}

/// The one door of every «Apri …» of the image engine: a folder or a page
/// handed to the system's own opener. Tests hand in a recording fake
/// (`imageFakes`): nothing is ever launched.
final imageEngineLauncherProvider = Provider<Future<bool> Function(Uri)>(
  (ref) =>
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);

/// «Apri ComfyUI» and «Apri in ComfyUI»: ComfyUI's own pages inside the
/// app, like WhatsApp's (spec 2026-12-15-local-services-hub-design). An
/// address that is not the loopback page of the catalogue's ComfyUI (a
/// ComfyUI moved to another port) still goes to the system's browser, as
/// does every page when the app has no navigator to push on.
final comfyPageOpenerProvider = Provider<Future<bool> Function(Uri)>(
  (ref) => (uri) async {
    final comfy = localServiceById('comfyui');
    if (comfy != null && await openLocalPageOnRoot(comfy, uri)) return true;
    return ref.read(imageEngineLauncherProvider)(uri);
  },
);

/// ComfyUI's page at [endpoint]: its root, `http://127.0.0.1:8188/`. A user
/// workflow opens from there, by no address of its own. Only for an address
/// [ComfyUiClient.refusalFor] accepts: an [ArgumentError] otherwise.
Uri comfyHomeUrl(String endpoint) {
  final refusal = ComfyUiClient.refusalFor(endpoint);
  if (refusal != null) throw ArgumentError.value(endpoint, 'endpoint', refusal);
  final text = endpoint.trim();
  final base = (text.contains('://') ? text : 'http://$text').replaceFirst(
    RegExp(r'/+$'),
    '',
  );
  return Uri.parse('$base/');
}

/// ComfyUI's page with its built-in workflow [name] open (spec §10.4):
/// `http://127.0.0.1:8188/?template=<name>`. Only for a name
/// [ComfyUiClient.templateName] accepts (no folder, query or fragment gets
/// into the address) and an address [comfyHomeUrl] accepts: an
/// [ArgumentError] otherwise.
Uri comfyTemplateUrl(String endpoint, String name) {
  if (!ComfyUiClient.templateName.hasMatch(name)) {
    throw ArgumentError.value(name, 'name', 'non è un workflow di ComfyUI');
  }
  return comfyHomeUrl(endpoint).replace(queryParameters: {'template': name});
}

/// The previews of the workflows, in memory for as long as the app lives:
/// at most [_budget] bytes (the video ones are animated, 1-2 MB each), the
/// least recently shown going first; and at most [_atOnce] asked of
/// ComfyUI at a time, so a page of two hundred rows never knocks two
/// hundred times at once.
class _ThumbnailMemo {
  static const _budget = 48 * 1024 * 1024;
  static const _atOnce = 4;

  /// By `<endpoint>\n<name>`, the least recently shown first.
  final _kept = <String, List<int>>{};
  var _bytes = 0;
  var _running = 0;
  final _waiting = <Completer<void>>[];

  List<int>? recall(String key) {
    final kept = _kept.remove(key);
    if (kept != null) _kept[key] = kept;
    return kept;
  }

  void keep(String key, List<int> bytes) {
    final old = _kept.remove(key);
    if (old != null) _bytes -= old.length;
    _kept[key] = bytes;
    _bytes += bytes.length;
    while (_bytes > _budget && _kept.length > 1) {
      final oldest = _kept.keys.first;
      _bytes -= _kept.remove(oldest)!.length;
    }
  }

  /// [ask], once fewer than [_atOnce] run; never, and null, once
  /// [wanted] says nobody waits for it any more.
  Future<List<int>?> inTurn(
    Future<List<int>?> Function() ask, {
    required bool Function() wanted,
  }) async {
    while (_running >= _atOnce) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    if (!wanted()) {
      _next();
      return null;
    }
    _running++;
    try {
      return await ask();
    } finally {
      _running--;
      _next();
    }
  }

  void _next() {
    if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
  }
}

final _thumbnailMemoProvider = Provider<_ThumbnailMemo>(
  (ref) => _ThumbnailMemo(),
);

/// The preview of ComfyUI's built-in workflow [name] (spec §10.4):
/// `/templates/<name>-1.webp`, at most 4 MB, kept in memory once it came.
/// Null, asking nothing, when the image engine is not ComfyUI; null too
/// when it does not come, and asked again at the next read.
final comfyTemplateThumbnailProvider = FutureProvider.autoDispose
    .family<List<int>?, String>((ref, name) async {
      final (backend, endpoint) = ref.watch(
        extendedSettingsProvider.select(
          (s) => (s.imageBackend, s.imageEndpoint),
        ),
      );
      if (backend != ExtendedAppSettings.imageBackendComfyui) return null;
      final memo = ref.watch(_thumbnailMemoProvider);
      final key = '$endpoint\n$name';
      final kept = memo.recall(key);
      if (kept != null) return kept;
      final comfy = ref.watch(comfyClientProvider)(endpoint);
      var alive = true;
      ref.onDispose(() => alive = false);
      final bytes = await memo.inTurn(
        () => comfy.templateThumbnail(name),
        wanted: () => alive,
      );
      if (bytes != null) memo.keep(key, bytes);
      return bytes;
    });

/// The workflows the user saved in ComfyUI's interface (spec §10.4,
/// `/api/userdata?dir=workflows`): their file names, sorted. Empty when
/// ComfyUI does not answer, and, asking nothing, when the image engine is
/// not ComfyUI.
final comfyUserWorkflowsProvider = FutureProvider.autoDispose<List<String>>((
  ref,
) async {
  final (backend, endpoint) = ref.watch(
    extendedSettingsProvider.select((s) => (s.imageBackend, s.imageEndpoint)),
  );
  if (backend != ExtendedAppSettings.imageBackendComfyui) return const [];
  final names = await ref.watch(comfyClientProvider)(endpoint).userWorkflows();
  return [...?names]
    ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
});
