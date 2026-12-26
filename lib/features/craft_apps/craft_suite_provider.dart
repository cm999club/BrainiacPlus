import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/toolchain_probe.dart' show compareVersions;
import '../activity/controllers/activity_log_controller.dart';
import '../activity/models/activity_entry.dart';
import 'craft_download.dart';
import 'craft_launcher_discovery.dart';
import 'craft_launcher_files.dart';
import 'craft_launcher_install.dart';
import 'craft_suite.dart';
import 'craft_suite_service.dart';

/// What BrainiacPlus knows about the Crafting Apps suite on this machine.
class CraftSuiteState {
  const CraftSuiteState({
    this.installed = const {},
    this.loading = false,
    this.loaded = false,
    this.error,
    this.catalogue = craftCatalogue,
    this.latest = const {},
    this.launcher,
    this.icons = const {},
    this.feedAt,
    this.checking = false,
    this.checkError,
    this.launcherInstall,
    this.launcherInstalling = false,
    this.launcherError,
    this.flatpakKnown = false,
  });

  /// `flatpak list` answered at least once (or there is no Flatpak): until
  /// then an app with no AppImage is unknown, not «non installata».
  final bool flatpakKnown;

  /// Installed apps by [CraftApp.id]: the Flatpaks `flatpak list` reports
  /// and the AppImages the Launcher installed.
  final Map<String, CraftInstall> installed;
  final bool loading;

  /// At least one load finished (success or error): before that «non
  /// installata» would be a guess, not a fact.
  final bool loaded;

  /// Why the last `flatpak list` failed. [installed] keeps the last good
  /// Flatpaks, and the AppImages are read anyway.
  final String? error;

  /// The apps written here, enriched by the Launcher's catalogue, then the
  /// apps only the Launcher offers, then the Launcher.
  final List<CraftApp> catalogue;

  /// App id → latest version known (the Launcher's cache, or «Controlla
  /// ora»).
  final Map<String, String> latest;

  /// The native Launcher, when there is one.
  final CraftLauncherInfo? launcher;

  /// App id → PNG icon on disk.
  final Map<String, String> icons;

  /// When the versions in [latest] were last read from the network (the
  /// Launcher's cache, or our own check).
  final DateTime? feedAt;

  final bool checking;
  final String? checkError;

  /// Download fraction of the Launcher being installed; null while it is
  /// indeterminate or when nothing is installing.
  final double? launcherInstall;
  final bool launcherInstalling;
  final String? launcherError;

  bool isInstalled(CraftApp app) => installed.containsKey(app.id);

  /// The apps of [catalogue], without the Launcher.
  List<CraftApp> get apps => [
    for (final a in catalogue)
      if (a.kind == CraftAppKind.app) a,
  ];

  /// Whether the Launcher is on this machine, native or Flatpak.
  bool get hasLauncher => installed.containsKey(craftLauncher.id);

  /// The newer version the Launcher can install for [app]; null when it is
  /// up to date, not installed, or nothing is known.
  String? updateFor(CraftApp app) {
    final have = installed[app.id]?.version.trim();
    final want = latest[app.id];
    if (have == null || have.isEmpty || want == null) return null;
    return compareVersions(have, want) < 0 ? want : null;
  }

  /// Installed apps (and the Launcher) with a newer version.
  List<CraftApp> get updates => [
    for (final a in catalogue)
      if (updateFor(a) != null) a,
  ];

  /// Unlike `PackageManagerState`, the error survives a copy: a reload in
  /// flight must not hide why the previous one failed. Only [clearError]
  /// (a successful load) removes it.
  CraftSuiteState copyWith({
    Map<String, CraftInstall>? installed,
    bool? loading,
    bool? loaded,
    String? error,
    bool clearError = false,
    List<CraftApp>? catalogue,
    Map<String, String>? latest,
    CraftLauncherInfo? launcher,
    bool clearLauncher = false,
    Map<String, String>? icons,
    DateTime? feedAt,
    bool? checking,
    String? checkError,
    bool clearCheckError = false,
    double? launcherInstall,
    bool clearLauncherInstall = false,
    bool? launcherInstalling,
    String? launcherError,
    bool clearLauncherError = false,
    bool? flatpakKnown,
  }) {
    return CraftSuiteState(
      installed: installed ?? this.installed,
      loading: loading ?? this.loading,
      loaded: loaded ?? this.loaded,
      error: clearError ? null : (error ?? this.error),
      catalogue: catalogue ?? this.catalogue,
      latest: latest ?? this.latest,
      launcher: clearLauncher ? null : (launcher ?? this.launcher),
      icons: icons ?? this.icons,
      feedAt: feedAt ?? this.feedAt,
      checking: checking ?? this.checking,
      checkError: clearCheckError ? null : (checkError ?? this.checkError),
      launcherInstall: clearLauncherInstall
          ? null
          : (launcherInstall ?? this.launcherInstall),
      launcherInstalling: launcherInstalling ?? this.launcherInstalling,
      launcherError: clearLauncherError
          ? null
          : (launcherError ?? this.launcherError),
      flatpakKnown: flatpakKnown ?? this.flatpakKnown,
    );
  }
}

/// Changes in [dirs], as a stream of nothing: something happened there.
typedef CraftWatch = Stream<void> Function(List<String> dirs);

/// inotify on each directory, merged. A directory that cannot be watched is
/// skipped: the page still refreshes on resume and on «Ricontrolla».
Stream<void> craftWatchDirs(List<String> dirs) {
  final out = StreamController<void>.broadcast();
  final subs = <StreamSubscription<FileSystemEvent>>[];
  out.onListen = () {
    for (final d in dirs) {
      try {
        subs.add(
          Directory(d).watch().listen((_) => out.add(null), onError: (_) {}),
        );
      } on FileSystemException {
        // Gone, or too many watches: skipped.
      }
    }
  };
  out.onCancel = () async {
    for (final s in subs) {
      await s.cancel();
    }
    subs.clear();
  };
  return out.stream;
}

final craftSuiteServiceProvider = Provider<CraftSuiteService>(
  (ref) => CraftSuiteService(),
);

/// One snapshot of the installed suite, shared by the Crafting Apps page and
/// the agent's `apps` tool, so a click on «Apri» does not run `flatpak list`
/// again.
class CraftSuiteController extends StateNotifier<CraftSuiteState> {
  final CraftSuiteService _service;

  /// Reports launches to the app-wide activity log.
  final void Function(ActivityEntry entry)? onActivity;

  /// Reads the Launcher's files; null = the apps written here only.
  final CraftLauncherDiscovery? _discovery;

  /// Follows the Launcher live; null = no watching (tests, no Launcher).
  final CraftWatch? _watch;
  final CraftFeedClient _feed;
  final CraftLauncherInstaller? _installer;
  final DateTime Function() _now;

  StreamSubscription<void>? _watching;
  Timer? _debounce;

  /// What «Controlla ora» fetched, and when: it beats the Launcher's cache
  /// until the Launcher writes a newer one.
  Map<String, CraftLatest> _fetched = const {};
  DateTime? _fetchedAt;

  /// When «Controlla ora» last failed: versions read later than this make
  /// its error old news.
  DateTime? _checkFailedAt;

  /// The feed as last read from the Launcher's cache.
  Map<String, CraftLatest> _cachedFeed = const {};

  static const checkInterval = Duration(minutes: 10);
  static const _settle = Duration(milliseconds: 600);

  /// Does not load: the page refreshes when it opens and on resume, and the
  /// agent tool must not spawn flatpak just by being wired.
  CraftSuiteController(
    this._service, {
    this.onActivity,
    CraftLauncherDiscovery? discovery,
    CraftWatch? watch,
    CraftFeedClient? feed,
    CraftLauncherInstaller? installer,
    DateTime Function()? now,
  }) : _discovery = discovery,
       _watch = watch,
       _feed = feed ?? CraftFeedClient(),
       _installer = installer,
       _now = now ?? DateTime.now,
       super(const CraftSuiteState());

  @override
  void dispose() {
    _debounce?.cancel();
    _watching?.cancel();
    super.dispose();
  }

  /// After the first read: a change in the Launcher's directories reads
  /// everything again, once per burst (an install writes many files).
  void _startWatching() {
    final watch = _watch;
    final discovery = _discovery;
    if (_watching != null || watch == null || discovery == null) return;
    final dirs = discovery.watchDirs();
    if (dirs.isEmpty) return;
    _watching = watch(dirs).listen((_) {
      _debounce?.cancel();
      _debounce = Timer(_settle, () {
        if (mounted) refresh();
      });
    });
  }

  /// Bumped by every [refresh]: only the newest read writes the state.
  int _gen = 0;
  Future<void> _newest = Future<void>.value();

  /// Reads `flatpak list` again. Several may run at once (the page, a
  /// check, an install, the agent): the last one started wins, so a read
  /// that began before an install and ends after it cannot put the old
  /// version back. A read overtaken by a newer one writes nothing and
  /// completes with the newer one, so whoever awaits it reads a state that
  /// is at least as fresh as the call.
  Future<void> refresh() {
    if (!mounted) return Future<void>.value();
    final g = ++_gen;
    return _newest = _load(g);
  }

  Future<void> _load(int g) async {
    state = state.copyWith(loading: true);
    final snap =
        _discovery?.read() ??
        const CraftLauncherSnapshot(catalogue: craftCatalogue);
    _service.knownApps = snap.catalogue;
    Map<String, CraftInstall>? flatpaks;
    String? failure;
    try {
      flatpaks = await _service.installed();
    } on CraftSuiteException catch (e) {
      failure = e.message;
    } catch (e) {
      failure = 'Non riesco a leggere le app installate: $e';
    }
    if (!mounted) return;
    if (g != _gen) {
      await _newest;
      return;
    }
    _cachedFeed = snap.feed;
    final previousFlatpaks = {
      for (final e in state.installed.entries)
        if (e.value.kind == CraftInstallKind.flatpak) e.key: e.value,
    };
    final installed = _mergeInstalls(
      flatpaks ?? previousFlatpaks,
      snap.appImages,
      snap.launcher,
    );
    final useFetched =
        _fetchedAt != null &&
        (snap.feedAt == null || _fetchedAt!.isAfter(snap.feedAt!));
    final feedAt = useFetched ? _fetchedAt : snap.feedAt;
    final failedAt = _checkFailedAt;
    state = state.copyWith(
      installed: installed,
      loading: false,
      loaded: true,
      error: failure,
      clearError: failure == null,
      catalogue: snap.catalogue,
      latest: {
        ...snap.latest,
        if (useFetched)
          for (final e in _fetched.entries) e.key: e.value.version,
      },
      launcher: snap.launcher,
      clearLauncher: snap.launcher == null,
      icons: snap.icons,
      feedAt: feedAt,
      clearCheckError:
          failedAt != null && feedAt != null && feedAt.isAfter(failedAt),
      flatpakKnown: state.flatpakKnown || flatpaks != null,
    );
    _startWatching();
  }

  /// Flatpaks and AppImages of one app: the newer wins, a tie goes to the
  /// Flatpak. The native Launcher stands for the Launcher whatever Flatpak
  /// copy is left behind.
  static Map<String, CraftInstall> _mergeInstalls(
    Map<String, CraftInstall> flatpaks,
    Map<String, CraftInstall> appImages,
    CraftLauncherInfo? launcher,
  ) {
    final out = {...flatpaks};
    appImages.forEach((id, image) {
      final flat = out[id];
      if (flat == null || compareVersions(flat.version, image.version) < 0) {
        out[id] = image;
      }
    });
    if (launcher != null) {
      out[craftLauncher.id] = CraftInstall(
        version: launcher.version,
        installation: 'user',
        kind: CraftInstallKind.appImage,
        path: launcher.path,
      );
    }
    return out;
  }

  /// «Controlla ora»: one call to the ArtCraft feed, at most every
  /// [checkInterval] (the Launcher refreshes its own cache when it runs).
  Future<void> checkNow() async {
    if (!mounted || state.checking) return;
    final last = _fetchedAt;
    if (last != null && _now().difference(last) < checkInterval) return;
    state = state.copyWith(checking: true);
    try {
      final feed = await _feed.fetch();
      if (!mounted) return;
      _fetched = feed;
      _fetchedAt = _now();
      state = state.copyWith(
        checking: false,
        clearCheckError: true,
        latest: {
          ...state.latest,
          for (final e in feed.entries) e.key: e.value.version,
        },
        feedAt: _fetchedAt,
      );
    } on CraftNetworkException catch (e) {
      if (mounted) {
        _checkFailedAt = _now();
        state = state.copyWith(checking: false, checkError: e.message);
      }
    } catch (e) {
      if (mounted) {
        _checkFailedAt = _now();
        state = state.copyWith(
          checking: false,
          checkError: 'Controllo non riuscito: $e',
        );
      }
    }
  }

  /// Installs the Launcher from the ArtCraft feed (the Launcher's own cache
  /// when there is one, else one call), then reads everything again and
  /// opens it. Only on the user's click.
  Future<CraftLaunchResult> installLauncher() async {
    final installer = _installer;
    if (installer == null || !mounted || state.launcherInstalling) {
      return const CraftLaunchResult.failed(
        'Installazione del Launcher non disponibile qui.',
      );
    }
    state = state.copyWith(
      launcherInstalling: true,
      clearLauncherInstall: true,
      clearLauncherError: true,
    );
    CraftLaunchResult fail(String why) {
      if (mounted) {
        state = state.copyWith(
          launcherInstalling: false,
          clearLauncherInstall: true,
          launcherError: why,
        );
      }
      return CraftLaunchResult.failed(why);
    }

    // The live feed first: the Launcher's cache may be weeks old. Offline,
    // the cache; the download would need the network anyway.
    CraftLatest? latest;
    try {
      final live = await _feed.fetch();
      _fetched = live;
      _fetchedAt = _now();
      latest = live[craftLauncher.id];
    } on CraftNetworkException catch (e) {
      latest = _cachedFeed[craftLauncher.id];
      if (latest == null) return fail(e.message);
    } catch (e) {
      latest = _cachedFeed[craftLauncher.id];
      if (latest == null) return fail('Il feed di ArtCraft non risponde: $e');
    }
    if (latest == null) {
      return fail('Il feed di ArtCraft non elenca il Launcher.');
    }
    final CraftLauncherInstallResult result;
    try {
      result = await installer.install(
        latest,
        onProgress: (f) {
          if (mounted) {
            state = f == null
                ? state.copyWith(clearLauncherInstall: true)
                : state.copyWith(launcherInstall: f);
          }
        },
      );
    } catch (e) {
      return fail('Installazione del Launcher non riuscita: $e');
    }
    if (!result.ok) return fail(result.message);
    if (!mounted) return CraftLaunchResult.ok(result.message);
    state = state.copyWith(
      launcherInstalling: false,
      clearLauncherInstall: true,
    );
    onActivity?.call(
      ActivityEntry(
        type: ActivityType.packages,
        title: 'ArtCraft Launcher installato',
        description: result.message,
        timestamp: DateTime.now(),
      ),
    );
    await refresh();
    return launch(craftLauncher);
  }

  /// Hands the service the list already read, but only when the last load
  /// succeeded: after an error the list is stale (or empty) and would refuse
  /// an installed app as «non installata», so the service checks by itself.
  ///
  /// An AppImage (an app the Launcher installed, or the native Launcher) is
  /// run directly; a Flatpak goes through the service as before.
  Future<CraftLaunchResult> launch(
    CraftApp app, {
    String? file,
    List<String> files = const [],
  }) async {
    // Nothing read yet (the voice key right after startup): without a read
    // an AppImage would go down the Flatpak path and be «non installata».
    if (mounted && !state.loaded) await refresh();
    final install = mounted ? state.installed[app.id] : null;
    final CraftLaunchResult result;
    if (install?.kind == CraftInstallKind.appImage && install?.path != null) {
      result = await _service.launchExecutable(
        app,
        install!.path!,
        file: file,
        files: files,
      );
    } else {
      final snapshot = mounted && state.loaded && state.error == null
          ? {
              for (final e in state.installed.entries)
                if (e.value.kind == CraftInstallKind.flatpak) e.key: e.value,
            }
          : null;
      result = await _service.launch(
        app,
        file: file,
        files: files,
        installed: snapshot,
      );
    }
    // A refusal started nothing (the reason goes back to the caller); after
    // dispose the provider's ref is gone, the app is running anyway.
    if (result.ok && mounted) _logLaunch(result.message);
    return result;
  }

  /// Under «Pacchetti»: the suite is a set of installed Flatpaks, and its
  /// installs and updates land in the same category.
  void _logLaunch(String description) {
    onActivity?.call(
      ActivityEntry(
        type: ActivityType.packages,
        title: 'App creativa aperta',
        description: description,
        timestamp: DateTime.now(),
      ),
    );
  }
}

/// Under `flutter test` the Launcher's files are never this machine's: a
/// test that does not override this sees the twelve apps written here.
final craftLauncherDiscoveryProvider = Provider<CraftLauncherDiscovery?>(
  (ref) => Platform.environment['FLUTTER_TEST'] == 'true'
      ? null
      : CraftLauncherDiscovery(),
);

final craftSuiteProvider =
    StateNotifierProvider<CraftSuiteController, CraftSuiteState>((ref) {
      final discovery = ref.read(craftLauncherDiscoveryProvider);
      return CraftSuiteController(
        ref.read(craftSuiteServiceProvider),
        onActivity: (entry) =>
            ref.read(activityLogProvider.notifier).log(entry),
        discovery: discovery,
        watch: discovery == null ? null : craftWatchDirs,
        installer: discovery == null
            ? null
            : CraftLauncherInstaller(discovery: discovery),
      );
    });

/// `apps list` dell'agente: rilegge flatpak attraverso [craftSuiteProvider],
/// così la chat non risponde con l'elenco di quando la pagina era aperta,
/// e la pagina vede quello che ha visto la chat.
///
/// Prende un `read` (`Ref.read` come `ProviderContainer.read`). Lancia
/// [CraftSuiteException] col motivo quando la suite qui non gira (la lista
/// sarebbe {} e il modello direbbe «0 di 12 installate») o quando la
/// lettura fallisce (la lista rimasta sarebbe vecchia, presentata come
/// buona).
Future<Map<String, CraftInstall>> listCraftAppsForAgent(
  T Function<T>(ProviderListenable<T>) read,
) async {
  final why = read(craftSuiteServiceProvider).unavailableReason;
  if (why != null) throw CraftSuiteException(why);
  await read(craftSuiteProvider.notifier).refresh();
  final state = read(craftSuiteProvider);
  final error = state.error;
  if (error != null) throw CraftSuiteException(error);
  return state.installed;
}

/// `apps open` dell'agente: rilegge prima di aprire, poi apre col
/// controller della pagina (stesso registro attività). Senza la rilettura
/// un'app installata dopo l'ultima visita alla pagina era «non
/// installata», e una disinstallata partiva lo stesso.
Future<CraftLaunchResult> launchCraftAppForAgent(
  T Function<T>(ProviderListenable<T>) read,
  CraftApp app, {
  String? file,
}) async {
  final suite = read(craftSuiteProvider.notifier);
  await suite.refresh();
  return suite.launch(app, file: file);
}
