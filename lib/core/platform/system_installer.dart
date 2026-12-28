import 'dart:async';
import 'dart:io';

import '../services/process_runner.dart';
import 'host_os_kind.dart';
import 'package_service.dart';
import 'system_install.dart';

/// Installs the tools of `kInstallables` with the package manager of the
/// system the app runs on: apt through polkit on Linux, Homebrew on macOS,
/// winget on Windows.
///
/// Only after a click of the person, only with names from the catalogue,
/// always with a fixed argument list and never through a shell. Homebrew
/// and winget run as the person: the app never asks for an administrator
/// password itself (a cask or an installer that wants one shows its own
/// dialog, or fails and says so).
class SystemInstaller {
  SystemInstaller({
    HostOs? os,
    ProcessRunner? runner,
    Map<String, String>? environment,
    bool Function(String path)? isFile,
    Future<PackageActionResult> Function(List<String> names)? apt,
    this.docker,
    this.timeout = const Duration(minutes: 30),
  }) : os = os ?? hostOsFrom(Platform.operatingSystem),
       _runner = runner ?? const SystemProcessRunner(),
       _env = environment ?? Platform.environment,
       _isFile = isFile ?? ((p) => File(p).existsSync()),
       _apt = apt ?? PackageService().installPackages;

  final HostOs os;
  final ProcessRunner _runner;
  final Map<String, String> _env;
  final bool Function(String path) _isFile;
  final Future<PackageActionResult> Function(List<String> names) _apt;

  /// Installs Docker on a Linux with apt; without it Docker is a page.
  final Future<PackageActionResult> Function()? docker;

  /// A download of Docker Desktop or of a toolchain takes minutes.
  final Duration timeout;

  /// The recipe one click would run for [ids] here, or null when the app
  /// can't install all of them on this system.
  InstallRecipe? recipeFor(Iterable<String> ids) {
    if (docker != null &&
        os == HostOs.linux &&
        ids.length == 1 &&
        ids.single == 'docker' &&
        _isFile('/usr/bin/apt-get')) {
      return const InstallRecipe.aptDocker();
    }
    return combinedRecipe(ids, os);
  }

  /// The package manager's binary for [via], or null when it is missing.
  String? managerFor(InstallVia via) {
    final candidates = switch (via) {
      InstallVia.brew || InstallVia.brewCask => kBrewCandidates,
      InstallVia.winget => wingetCandidates(_env),
      InstallVia.apt ||
      InstallVia.aptDocker ||
      InstallVia.page => const <String>[],
    };
    for (final c in candidates) {
      if (_isFile(c)) return c;
    }
    return null;
  }

  /// Why [recipe] can't run here, or null when it can: the reason goes
  /// next to a disabled button instead of failing after the click.
  String? unavailableReason(InstallRecipe recipe) {
    switch (recipe.via) {
      case InstallVia.page:
        return 'Si installa a mano: ${recipe.url}';
      case InstallVia.apt || InstallVia.aptDocker:
        return os == HostOs.linux ? null : 'apt c\'è solo su Linux.';
      case InstallVia.brew || InstallVia.brewCask:
        if (os != HostOs.macos) return 'Homebrew si usa solo sul Mac.';
        return managerFor(recipe.via) == null
            ? 'Manca Homebrew: installalo da $kHomebrewPage, poi riprova.'
            : null;
      case InstallVia.winget:
        if (os != HostOs.windows) return 'winget c\'è solo su Windows.';
        return managerFor(recipe.via) == null
            ? 'Manca winget («Programma di installazione app»): '
                  '$kWingetPage, poi riprova.'
            : null;
    }
  }

  /// Installs the tools [ids] with one recipe.
  Future<PackageActionResult> install(Iterable<String> ids) async {
    final recipe = recipeFor(ids);
    if (recipe == null) {
      return const PackageActionResult(
        ok: false,
        message:
            'Su questo sistema l\'app non può installarli da sola. '
            'Non ho fatto niente.',
      );
    }
    return run(recipe);
  }

  /// Runs [recipe] and judges by the real outcome.
  Future<PackageActionResult> run(InstallRecipe recipe) async {
    final reason = unavailableReason(recipe);
    if (reason != null) return PackageActionResult(ok: false, message: reason);
    if (recipe.via == InstallVia.apt) return _apt(recipe.packages);
    if (recipe.via == InstallVia.aptDocker) return docker!();
    if (!recipeNamesAreSafe(recipe)) {
      return const PackageActionResult(
        ok: false,
        message: 'Nome di pacchetto non valido. Non ho fatto niente.',
      );
    }
    final manager = managerFor(recipe.via)!;
    final names = recipe.packages.join(', ');
    for (final argv in installArgvs(recipe, manager)) {
      try {
        final result = await _runner.run(
          argv.first,
          argv.sublist(1),
          timeout: timeout,
          // Homebrew must never stop to ask on a terminal that isn't there.
          environment: const {
            'NONINTERACTIVE': '1',
            'HOMEBREW_NO_ENV_HINTS': '1',
          },
        );
        if (!result.ok) {
          final detail = _tail(result.combined);
          return PackageActionResult(
            ok: false,
            message: detail.isEmpty
                ? 'Installazione di $names non riuscita '
                      '(codice ${result.exitCode}).'
                : 'Installazione di $names non riuscita: $detail',
          );
        }
      } on TimeoutException {
        return PackageActionResult(
          ok: false,
          message:
              'L\'installazione di $names non è finita entro '
              '${timeout.inMinutes} minuti: l\'ho lasciata. Riprova, o usa '
              'il comando nel terminale: ${recipe.command}',
        );
      } catch (e) {
        return PackageActionResult(
          ok: false,
          message: 'Installazione di $names non riuscita: $e',
        );
      }
    }
    return PackageActionResult(
      ok: true,
      message: recipe.packages.length == 1
          ? '$names installato.'
          : 'Installati: $names.',
    );
  }

  /// The last lines of a long installer output: enough to say what went
  /// wrong, not the whole download log.
  static String _tail(String text) {
    final lines = [
      for (final l in text.split('\n'))
        if (l.trim().isNotEmpty) l.trimRight(),
    ];
    final last = lines.length > 6 ? lines.sublist(lines.length - 6) : lines;
    return last.join('\n');
  }
}
