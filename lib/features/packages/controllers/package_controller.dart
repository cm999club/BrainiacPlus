import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/platform/homebrew_packages.dart';
import '../../../core/platform/host_os.dart';
import '../../../core/platform/package_app_index.dart';
import '../../../core/platform/package_service.dart';
import '../../activity/controllers/activity_log_controller.dart';
import '../../activity/models/activity_entry.dart';

/// How the packages are laid out.
enum PackageView { grid, list }

const _viewPref = 'packages_view_v1';
const _appsOnlyPref = 'packages_apps_only_v1';

class PackageManagerState {
  final List<PackageInfo> packages;
  final bool isLoading;
  final String? error;

  /// Outcome of the last install/remove operation, for user feedback.
  final String? lastOperationMessage;
  final String filter;

  /// all, apt, snap, flatpak, craft (ArtCraft's view). Always all outside
  /// Linux, where the page has no tabs.
  final String source;

  final PackageView view;

  /// Only packages with a menu entry: 2449 dpkg packages on this PC, 35
  /// of them apps. «Tutto» shows libraries, runtimes and tools too.
  final bool appsOnly;

  PackageManagerState({
    this.packages = const [],
    this.isLoading = false,
    this.error,
    this.lastOperationMessage,
    this.filter = '',
    this.source = 'all',
    this.view = PackageView.grid,
    this.appsOnly = true,
  });

  PackageManagerState copyWith({
    List<PackageInfo>? packages,
    bool? isLoading,
    String? error,
    String? lastOperationMessage,
    String? filter,
    String? source,
    PackageView? view,
    bool? appsOnly,
  }) {
    return PackageManagerState(
      view: view ?? this.view,
      appsOnly: appsOnly ?? this.appsOnly,
      packages: packages ?? this.packages,
      isLoading: isLoading ?? this.isLoading,
      // Like error, the message is transient: cleared unless re-supplied.
      error: error,
      lastOperationMessage: lastOperationMessage,
      filter: filter ?? this.filter,
      source: source ?? this.source,
    );
  }

  List<PackageInfo> get filteredPackages {
    final q = filter.trim().toLowerCase();
    final out = [
      for (final p in packages)
        if ((source == 'all' || p.source == source) &&
            (!appsOnly || p.isApp) &&
            (q.isEmpty ||
                p.name.toLowerCase().contains(q) ||
                (p.title?.toLowerCase().contains(q) ?? false) ||
                (p.description?.toLowerCase().contains(q) ?? false)))
          p,
    ];
    out.sort(
      (a, b) =>
          a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()),
    );
    return out;
  }
}

class PackageController extends StateNotifier<PackageManagerState> {
  final PackageService _packageService;

  /// Reports install/remove outcomes to the app-wide activity log.
  final void Function(ActivityEntry entry)? onActivity;

  /// Flatpak apps and runtimes; null = not listed (tests that do not ask).
  final Future<List<PackageInfo>> Function()? _listFlatpak;

  /// Names and icons from desktop entries; null = none.
  final Future<PackageAppIndex> Function()? _buildIndex;

  PackageController({
    PackageService? packageService,
    this.onActivity,
    Future<List<PackageInfo>> Function()? listFlatpak,
    Future<PackageAppIndex> Function()? buildIndex,
  }) : _packageService = packageService ?? PackageService(),
       _listFlatpak = listFlatpak,
       _buildIndex = buildIndex,
       super(PackageManagerState()) {
    _loadPrefs();
    loadPackages();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final view = prefs.getString(_viewPref) == 'list'
          ? PackageView.list
          : PackageView.grid;
      state = state.copyWith(
        view: view,
        appsOnly: prefs.getBool(_appsOnlyPref) ?? true,
        error: state.error,
        lastOperationMessage: state.lastOperationMessage,
      );
    } catch (_) {
      // No preferences (a test without the mock): the defaults stay.
    }
  }

  Future<void> _savePref(
    Future<void> Function(SharedPreferences p) write,
  ) async {
    try {
      await write(await SharedPreferences.getInstance());
    } catch (_) {
      // Not remembered: the choice still holds for this session.
    }
  }

  /// A copy that keeps the banner and the last message: changing how the
  /// list looks is not an answer to them.
  PackageManagerState _keeping({PackageView? view, bool? appsOnly}) =>
      state.copyWith(
        view: view,
        appsOnly: appsOnly,
        error: state.error,
        lastOperationMessage: state.lastOperationMessage,
      );

  Future<void> setView(PackageView view) async {
    state = _keeping(view: view);
    await _savePref((p) => p.setString(_viewPref, view.name));
  }

  Future<void> setAppsOnly(bool appsOnly) async {
    state = _keeping(appsOnly: appsOnly);
    await _savePref((p) => p.setBool(_appsOnlyPref, appsOnly));
  }

  Future<void> loadPackages() async {
    if (!mounted) return;
    state = state.copyWith(isLoading: true, error: null);

    try {
      final installed = await _packageService.listInstalled();
      final flatpaks = await _listFlatpak?.call() ?? const <PackageInfo>[];
      final index = await _buildIndex?.call() ?? PackageAppIndex.empty;

      final allPackages = index.apply([...installed, ...flatpaks]);

      if (!mounted) return;
      state = state.copyWith(packages: allPackages, isLoading: false);
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  void setFilter(String filter) {
    state = state.copyWith(filter: filter);
  }

  void setSource(String source) {
    state = state.copyWith(source: source);
  }

  Future<void> installPackage(String name, String source) async {
    state = state.copyWith(isLoading: true);
    final result = await _packageService.installPackage(name, source);
    _logOperation('Package install', '$name ($source): ${result.message}');
    await _applyOutcome(result);
  }

  Future<void> removePackage(String name, String source) async {
    state = state.copyWith(isLoading: true);
    final result = await _packageService.removePackage(name, source);
    _logOperation('Package removal', '$name ($source): ${result.message}');
    await _applyOutcome(result);
  }

  /// Applica l'esito di un'azione privilegiata.
  ///
  /// Il giudizio arriva dal servizio (che lo prende dall'exit code), non da
  /// una parola cercata nel messaggio: «Installation failed» conteneva la
  /// stringa «fail», ma «E: Unable to locate package» no — e passava per
  /// riuscita. Un annullamento del dialogo non è un errore: si torna come
  /// prima, senza rosso.
  Future<void> _applyOutcome(PackageActionResult result) async {
    if (result.ok) {
      await loadPackages();
      if (!mounted) return;
      state = state.copyWith(lastOperationMessage: result.message);
      return;
    }
    if (!mounted) return;
    if (result.cancelled) {
      state = state.copyWith(
        isLoading: false,
        lastOperationMessage: result.message,
      );
      return;
    }
    state = state.copyWith(isLoading: false, error: result.message);
  }

  /// Perché le azioni privilegiate non sono possibili su questa macchina,
  /// o null quando si può fare. La schermata lo usa per spegnere i comandi
  /// mostrando la ragione, invece di farli fallire dopo il clic.
  String? get privilegedUnavailableReason => _packageService.unavailableReason;

  /// Both successes and failures are logged — the log is an audit trail.
  void _logOperation(String title, String description) {
    onActivity?.call(
      ActivityEntry(
        type: ActivityType.packages,
        title: title,
        description: description,
        timestamp: DateTime.now(),
      ),
    );
  }

  void clearError() {
    state = state.copyWith(error: null);
  }

  Future<void> updateLists() async {
    state = state.copyWith(isLoading: true);
    final result = await _packageService.updatePackageLists();
    _logOperation('Package lists update', result.message);
    await _applyOutcome(result);
  }

  Future<void> upgradeAll() async {
    state = state.copyWith(isLoading: true);
    final result = await _packageService.upgradePackages();
    _logOperation('Package upgrade', result.message);
    await _applyOutcome(result);
  }
}

final packageProvider =
    StateNotifierProvider<PackageController, PackageManagerState>((ref) {
      final underTest = Platform.environment['FLUTTER_TEST'] == 'true';
      final onMac = ref.watch(hostOsProvider) == HostOs.macos;
      return PackageController(
        packageService: onMac ? HomebrewPackages() : null,
        onActivity: (entry) =>
            ref.read(activityLogProvider.notifier).log(entry),
        listFlatpak: underTest || onMac ? null : listFlatpakPackages,
        buildIndex: underTest || onMac
            ? null
            : () => PackageAppIndexer().build(),
      );
    });
