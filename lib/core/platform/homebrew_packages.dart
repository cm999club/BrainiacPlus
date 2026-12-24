import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../services/process_runner.dart';
import 'host_os_kind.dart';
import 'package_service.dart';
import 'system_install.dart';
import 'system_installer.dart';

/// Sources of [HomebrewPackages]: a cask is an app, a formula is a tool for
/// the terminal or a library.
const kBrewCaskSource = 'cask';
const kBrewFormulaSource = 'brew';

/// The Mac's packages: what Homebrew installed, where Linux has apt and
/// snap.
///
/// `brew` runs as the person, from its own fixed folder, with a fixed
/// argument list and never through a shell. The app never asks for an
/// administrator password: a cask that wants one fails here and says so.
class HomebrewPackages extends PackageService {
  HomebrewPackages({
    ProcessRunner? runner,
    bool Function(String path)? isFile,
    this.timeout = const Duration(minutes: 30),
  }) : _runner = runner ?? const KillOnTimeoutProcessRunner(),
       _isFile = isFile ?? ((p) => File(p).existsSync());

  final ProcessRunner _runner;
  final bool Function(String path) _isFile;

  /// An upgrade of everything downloads for minutes.
  final Duration timeout;

  static const _environment = {
    // Homebrew must never stop to ask on a terminal that isn't there, nor
    // refresh its whole catalogue before it answers.
    'NONINTERACTIVE': '1',
    'HOMEBREW_NO_ENV_HINTS': '1',
    'HOMEBREW_NO_AUTO_UPDATE': '1',
  };

  String? get _brew {
    for (final path in kBrewCandidates) {
      if (_isFile(path)) return path;
    }
    return null;
  }

  @override
  String? get unavailableReason => _brew == null
      ? 'Manca Homebrew: installalo da $kHomebrewPage, poi premi «Rileggi».'
      : null;

  /// Everything Homebrew installed. Throws with the reason when `brew` is
  /// there and does not answer: an empty page would say «no packages».
  @override
  Future<List<PackageInfo>> listInstalled() async {
    final brew = _brew;
    if (brew == null) return const [];
    final result = await _runner.run(
      brew,
      const ['info', '--json=v2', '--installed'],
      timeout: const Duration(minutes: 1),
      environment: _environment,
    );
    if (!result.ok) {
      throw ProcessException(brew, const [
        'info',
      ], _tail(result.combined, result.exitCode));
    }
    return parseBrewInfo(result.stdout);
  }

  @override
  Future<PackageActionResult> installPackage(
    String packageName,
    String source,
  ) {
    final recipe = _recipe(packageName, source);
    if (recipe == null) return Future.value(_refused(packageName));
    return SystemInstaller(
      os: HostOs.macos,
      runner: _runner,
      isFile: _isFile,
      timeout: timeout,
    ).run(recipe);
  }

  @override
  Future<PackageActionResult> removePackage(String packageName, String source) {
    if (_recipe(packageName, source) == null) {
      return Future.value(_refused(packageName));
    }
    return _act(
      [
        'uninstall',
        source == kBrewCaskSource ? '--cask' : '--formula',
        packageName,
      ],
      done: '$packageName rimosso.',
      failed: 'Rimozione di $packageName non riuscita',
    );
  }

  @override
  Future<PackageActionResult> updatePackageLists() => _act(
    const ['update'],
    done: 'Elenco pacchetti aggiornato.',
    failed: 'Aggiornamento dell\'elenco non riuscito',
  );

  @override
  Future<PackageActionResult> upgradePackages() => _act(
    const ['upgrade'],
    done: 'Pacchetti aggiornati.',
    failed: 'Aggiornamento non riuscito',
  );

  /// The recipe for [name], or null when the source is not Homebrew's or
  /// the name could be read as an option.
  static InstallRecipe? _recipe(String name, String source) {
    final recipe = switch (source) {
      kBrewCaskSource => InstallRecipe.brewCask([name]),
      kBrewFormulaSource => InstallRecipe.brew([name]),
      _ => null,
    };
    return recipe != null && recipeNamesAreSafe(recipe) ? recipe : null;
  }

  static PackageActionResult _refused(String name) => PackageActionResult(
    ok: false,
    message: 'Nome di pacchetto non valido: «$name». Non ho fatto niente.',
  );

  Future<PackageActionResult> _act(
    List<String> args, {
    required String done,
    required String failed,
  }) async {
    final brew = _brew;
    if (brew == null) {
      return PackageActionResult(ok: false, message: unavailableReason!);
    }
    try {
      final result = await _runner.run(
        brew,
        args,
        timeout: timeout,
        environment: _environment,
      );
      if (result.ok) return PackageActionResult(ok: true, message: done);
      return PackageActionResult(
        ok: false,
        message: '$failed: ${_tail(result.combined, result.exitCode)}',
      );
    } on TimeoutException {
      return PackageActionResult(
        ok: false,
        message: '$failed: non è finito entro ${timeout.inMinutes} minuti.',
      );
    } on Object catch (e) {
      return PackageActionResult(ok: false, message: '$failed: $e');
    }
  }

  /// The last lines of what brew said: enough to say what went wrong.
  static String _tail(String text, int exitCode) {
    final lines = [
      for (final l in text.split('\n'))
        if (l.trim().isNotEmpty) l.trimRight(),
    ];
    if (lines.isEmpty) return 'codice $exitCode';
    return lines.skip(lines.length > 6 ? lines.length - 6 : 0).join('\n');
  }
}

/// Reads `brew info --json=v2 --installed`. An entry that does not have the
/// expected shape is left out; text that is not JSON throws a
/// [FormatException].
List<PackageInfo> parseBrewInfo(String json) {
  final root = jsonDecode(json);
  if (root is! Map<String, dynamic>) {
    throw const FormatException('brew info: not an object');
  }
  return [
    for (final c in _maps(root['casks']))
      if (c['token'] case final String token)
        PackageInfo(
          name: token,
          // After a comma casks carry the download's own mark, not a version:
          // «159.0.4402.55,fbca09…».
          version: (_text(c['installed']) ?? _text(c['version']) ?? '')
              .split(',')
              .first,
          title: c['name'] is List
              ? _text((c['name'] as List).firstOrNull)
              : null,
          description: _text(c['desc']),
          isInstalled: true,
          source: kBrewCaskSource,
          // A font or a driver is a cask too: only one that puts an app in
          // place counts as an app.
          isApp: _maps(
            c['artifacts'],
          ).any((a) => a.containsKey('app') || a.containsKey('suite')),
        ),
    for (final f in _maps(root['formulae']))
      if (f['name'] case final String name)
        PackageInfo(
          name: name,
          version:
              _text(_maps(f['installed']).lastOrNull?['version']) ??
              _text((f['versions'] as Map?)?['stable']) ??
              '',
          description: _text(f['desc']),
          isInstalled: true,
          source: kBrewFormulaSource,
        ),
  ];
}

List<Map<String, dynamic>> _maps(Object? value) => [
  if (value is List)
    for (final v in value)
      if (v is Map<String, dynamic>) v,
];

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;
