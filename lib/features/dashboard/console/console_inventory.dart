import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/package_service.dart';
import '../../../core/platform/system_installer.dart';
import '../controllers/project_run_controller.dart';
import 'project_console.dart';
import 'project_packages.dart';
import 'project_sdks.dart';
import 'project_toolbox.dart';

/// What the last «check for updates» came to.
enum UpdateCheck { never, checking, done, failed }

/// The packages and the SDKs of a project, as read last.
class ConsoleInventory {
  /// Null until read.
  final PackagesReading? packages;
  final List<SdkStatus>? sdks;
  final UpdateCheck packageCheck;
  final UpdateCheck sdkCheck;

  const ConsoleInventory({
    this.packages,
    this.sdks,
    this.packageCheck = UpdateCheck.never,
    this.sdkCheck = UpdateCheck.never,
  });

  ConsoleInventory copyWith({
    PackagesReading? packages,
    List<SdkStatus>? sdks,
    UpdateCheck? packageCheck,
    UpdateCheck? sdkCheck,
  }) => ConsoleInventory(
    packages: packages ?? this.packages,
    sdks: sdks ?? this.sdks,
    packageCheck: packageCheck ?? this.packageCheck,
    sdkCheck: sdkCheck ?? this.sdkCheck,
  );
}

/// Reads the packages and the SDKs of one project, and changes them: every
/// change is a command of the console, in sight, one at a time.
class ConsoleInventoryController extends StateNotifier<ConsoleInventory> {
  ConsoleInventoryController(
    this.projectPath, {
    required this.toolbox,
    required this.console,
    Future<PackageActionResult> Function(List<String>)? apt,
    SystemInstaller? installer,
  }) : _apt = apt ?? PackageService().installPackages,
       _installer = installer ?? SystemInstaller(),
       super(const ConsoleInventory());

  final String projectPath;
  final ProjectToolbox toolbox;
  final ProjectConsoleController console;
  final Future<PackageActionResult> Function(List<String>) _apt;
  final SystemInstaller _installer;

  Future<void> readPackages() async {
    final reading = await toolbox.readPackages(projectPath);
    if (!mounted) return;
    // What was asked to the network stays: a change to one package does not
    // make the others up to date.
    final known = {
      for (final p in state.packages?.packages ?? const <ProjectPackage>[])
        if (p.latest != null) p.name: p.latest!,
    };
    state = state.copyWith(
      packages: known.isEmpty ? reading : reading.withLatest(known),
    );
  }

  Future<void> readSdks() async {
    final sdks = await toolbox.readSdks(projectPath);
    if (mounted) {
      state = state.copyWith(sdks: sdks, sdkCheck: UpdateCheck.never);
    }
  }

  Future<void> checkPackages() async {
    final reading = state.packages;
    if (reading == null || state.packageCheck == UpdateCheck.checking) return;
    state = state.copyWith(packageCheck: UpdateCheck.checking);
    final fresh = await toolbox.checkLatest(projectPath, reading);
    if (!mounted) return;
    state = state.copyWith(
      packages: fresh,
      packageCheck: fresh == null ? UpdateCheck.failed : UpdateCheck.done,
    );
  }

  Future<void> checkSdks() async {
    final sdks = state.sdks;
    if (sdks == null || state.sdkCheck == UpdateCheck.checking) return;
    state = state.copyWith(sdkCheck: UpdateCheck.checking);
    final fresh = await toolbox.latestSdk(sdks);
    if (!mounted) return;
    state = state.copyWith(
      sdks: fresh,
      sdkCheck: fresh.any((s) => s.latest != null)
          ? UpdateCheck.done
          : UpdateCheck.failed,
    );
  }

  Future<bool> installAll(String title) async {
    var reading = state.packages;
    if (reading == null) {
      await readPackages();
      if (!mounted) return false;
      reading = state.packages;
    }
    if (reading?.manager == null) return false;
    return _runPackages(title, reading!.installAll);
  }

  /// One [change] to a package. False when it was refused or failed; the
  /// console shows which.
  Future<bool> changePackage(
    String title,
    PackageChange change,
    String name, {
    String? version,
    bool dev = false,
  }) async {
    final reading = state.packages;
    final pm = reading?.manager;
    if (pm == null) return false;
    final command = reading!.commands.change(
      change,
      name,
      version: version,
      dev: dev,
    );
    if (command == null) return false;
    final ok = await _runPackages(
      title,
      reading.needsVenv
          ? '${reading.python} -m venv .venv && $command'
          : command,
      after: pm != PackageManager.pip
          ? null
          : () => _writeRequirements(change, name, version),
    );
    return ok;
  }

  Future<bool> _runPackages(
    String title,
    String command, {
    void Function()? after,
  }) async {
    if (console.changingPackages) return false;
    final outcome = await console.run(
      title,
      command,
      source: ConsoleSource.packages,
    );
    final ok = outcome == RunOutcome.succeeded;
    if (ok) after?.call();
    if (mounted) await readPackages();
    return ok;
  }

  /// pip installs without writing it in the project: the next person who
  /// takes it would not have the package.
  void _writeRequirements(PackageChange change, String name, String? version) {
    final file = File('$projectPath/requirements.txt');
    try {
      final text = file.existsSync() ? file.readAsStringSync() : '';
      final next = requirementsAfter(text, change, name, version: version);
      if (next != text) file.writeAsStringSync(next);
    } on FileSystemException {
      // The list read right after shows the package is not named.
    }
  }

  /// Installs or updates [sdk] the way [way] says; a page is opened by the
  /// caller.
  Future<void> changeSdk(String title, SdkWay way) async {
    switch (way) {
      case SdkCommand(:final command):
        await console.run(
          title,
          command,
          source: ConsoleSource.sdk,
          inProject: false,
        );
      case SdkApt(:final packages):
        await console.job(
          title,
          'apt-get install ${packages.join(' ')}',
          ConsoleSource.sdk,
          () async {
            final r = await _apt(packages);
            return (r.ok, r.message);
          },
        );
      case SdkDownload(:final recipe):
        await console.job(
          title,
          recipe.command ?? title,
          ConsoleSource.sdk,
          () async {
            final r = await _installer.run(recipe);
            return (r.ok, r.message);
          },
        );
      case SdkPage():
        return;
    }
    if (mounted) await readSdks();
  }
}

final consoleInventoryProvider = StateNotifierProvider.autoDispose
    .family<ConsoleInventoryController, ConsoleInventory, String>(
      (ref, path) => ConsoleInventoryController(
        path,
        toolbox: ref.watch(projectToolboxProvider),
        console: ref.watch(projectConsoleProvider(path).notifier),
      ),
    );
