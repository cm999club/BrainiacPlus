import 'dart:async';
import 'dart:io';

import '../services/process_runner.dart';

/// Package information
class PackageInfo {
  final String name;
  final String version;
  final String? description;
  final bool isInstalled;
  final String source; // apt, snap, flatpak; on a Mac cask, brew

  /// The name the menu shows («GNU Image Manipulation Program» for `gimp`);
  /// null when the package has no desktop entry.
  final String? title;

  /// The app's icon on disk (PNG or SVG); null when none was found.
  final String? iconPath;

  /// It has a desktop entry the person can open: an app, not a library,
  /// a runtime or a command-line tool.
  final bool isApp;

  PackageInfo({
    required this.name,
    required this.version,
    this.description,
    required this.isInstalled,
    required this.source,
    this.title,
    this.iconPath,
    this.isApp = false,
  });

  /// What to write on the card: [title], else [name].
  String get displayName => title ?? name;

  /// The same package with what its desktop entry and icon theme say.
  PackageInfo withApp({String? title, String? iconPath, bool? isApp}) =>
      PackageInfo(
        name: name,
        version: version,
        description: description,
        isInstalled: isInstalled,
        source: source,
        title: title ?? this.title,
        iconPath: iconPath ?? this.iconPath,
        isApp: isApp ?? this.isApp,
      );
}

/// The «Publisher» column of `snap list` as a line under the app:
/// «canonical**» → «Pubblicato da canonical» (the stars and ✓ only say how
/// Canonical vouches for the publisher). Null for «-» or nothing.
String? snapPublisherLine(String raw) {
  final name = raw.replaceAll(RegExp(r'[*✓]+$'), '').trim();
  if (name.isEmpty || name == '-') return null;
  return 'Pubblicato da $name';
}

/// L'esito di un'azione che richiede i privilegi di amministratore.
class PackageActionResult {
  final bool ok;

  /// True quando l'utente ha chiuso il dialogo di autenticazione: non è un
  /// errore, è una risposta — e va detta diversamente da un fallimento.
  final bool cancelled;

  final String message;

  const PackageActionResult({
    required this.ok,
    required this.message,
    this.cancelled = false,
  });
}

/// Package manager service
class PackageService {
  /// Il percorso di pkexec: chiede la password con il dialogo del sistema.
  ///
  /// Prima queste azioni passavano da `sudo`, che senza un terminale non ha
  /// modo di chiedere niente: su questa macchina `sudo -n true` risponde
  /// «interactive authentication is required», quindi i quattro pulsanti
  /// erano visibili, abilitati, e non potevano riuscire.
  static const defaultPkexecPath = '/usr/bin/pkexec';

  final ProcessRunner _runner;
  final bool _isLinux;

  /// Quanto si aspetta il dialogo di polkit prima di arrendersi. Un dialogo
  /// mai risposto — schermo bloccato, sessione sbagliata — appendeva la
  /// chiamata per sempre. Iniettabile per i test.
  final Duration dialogTimeout;

  /// Iniettabile solo perché il ramo «pkexec non c'è» sia verificabile senza
  /// disinstallare policykit dalla macchina di chi esegue i test.
  final String pkexecPath;

  PackageService({
    ProcessRunner? runner,
    bool? isLinux,
    String? pkexecPath,
    this.dialogTimeout = const Duration(minutes: 2),
  }) : _runner = runner ?? const SystemProcessRunner(),
       _isLinux = isLinux ?? Platform.isLinux,
       pkexecPath = pkexecPath ?? defaultPkexecPath;

  /// Perché installare, rimuovere e aggiornare non è possibile qui; null
  /// quando invece si può. Nella stessa forma di
  /// [Ds4ControlService.unavailableReason]: un pulsante spento con la
  /// ragione accanto è più utile di uno acceso che fallisce dopo il clic.
  String? get unavailableReason {
    if (!_isLinux) {
      return 'La gestione dei pacchetti c\'è solo su Linux e, con '
          'Homebrew, su Mac.';
    }
    if (!File(pkexecPath).existsSync()) {
      return 'pkexec non è installato: senza, l\'app non può chiedere i '
          'permessi di amministratore. Installa policykit-1.';
    }
    return null;
  }

  /// Esegue un comando privilegiato e giudica sull'esito reale.
  Future<PackageActionResult> _privileged(
    List<String> argv, {
    required String done,
    required String failed,
  }) async {
    final reason = unavailableReason;
    if (reason != null) {
      return PackageActionResult(ok: false, message: reason);
    }
    try {
      final result = await _runner.run(pkexecPath, argv).timeout(dialogTimeout);
      if (result.exitCode == 0) {
        return PackageActionResult(ok: true, message: done);
      }
      // 126 = l'utente ha chiuso il dialogo o l'autorizzazione è negata;
      // 127 = il comando non è stato trovato. Distinguerli evita di dare
      // dell'errore a una scelta della persona.
      if (result.exitCode == 126) {
        return const PackageActionResult(
          ok: false,
          cancelled: true,
          message: 'Autenticazione annullata: non ho fatto niente.',
        );
      }
      final detail = result.combined.trim();
      return PackageActionResult(
        ok: false,
        message: detail.isEmpty
            ? '$failed (codice ${result.exitCode}).'
            : '$failed: $detail',
      );
    } on TimeoutException {
      // Non è un errore del pacchetto e non è un annullamento: è un dialogo
      // rimasto senza risposta. Dirlo così evita di far rigenerare comandi
      // che andavano bene.
      return PackageActionResult(
        ok: false,
        message:
            'Nessuna risposta al dialogo di autenticazione entro '
            '${dialogTimeout.inMinutes} minuti: ho annullato. Riprova '
            'quando sei davanti allo schermo.',
      );
    } catch (e) {
      return PackageActionResult(ok: false, message: '$failed: $e');
    }
  }

  /// What this service's package managers installed: apt and snap here,
  /// Homebrew in `HomebrewPackages`.
  Future<List<PackageInfo>> listInstalled() async => [
    ...await listAptPackages(),
    ...await listSnapPackages(),
  ];

  /// List installed apt packages
  Future<List<PackageInfo>> listAptPackages() async {
    try {
      final result = await Process.run('dpkg', ['-l']);
      final lines = result.stdout.toString().split('\n');

      final packages = <PackageInfo>[];
      for (var line in lines) {
        if (line.startsWith('ii')) {
          final parts = line.split(RegExp(r'\s+'));
          if (parts.length >= 3) {
            packages.add(
              PackageInfo(
                name: parts[1],
                version: parts[2],
                description: parts.length > 3
                    ? parts.sublist(3).join(' ')
                    : null,
                isInstalled: true,
                source: 'apt',
              ),
            );
          }
        }
      }
      return packages;
    } catch (e) {
      return [];
    }
  }

  /// List installed snap packages
  Future<List<PackageInfo>> listSnapPackages() async {
    try {
      final result = await Process.run('snap', ['list']);
      final lines = result.stdout.toString().split('\n');

      final packages = <PackageInfo>[];
      for (var i = 1; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.isEmpty) continue;

        final parts = line.split(RegExp(r'\s+'));
        if (parts.isNotEmpty) {
          packages.add(
            PackageInfo(
              name: parts[0],
              version: parts.length > 1 ? parts[1] : 'unknown',
              description: parts.length > 4
                  ? snapPublisherLine(parts[4])
                  : null,
              isInstalled: true,
              source: 'snap',
            ),
          );
        }
      }
      return packages;
    } catch (e) {
      return [];
    }
  }

  /// Search apt packages
  Future<List<PackageInfo>> searchApt(String query) async {
    try {
      final result = await Process.run('apt', ['search', query]);
      final lines = result.stdout.toString().split('\n');

      final packages = <PackageInfo>[];
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (line.contains('/')) {
          final parts = line.split(' ');
          if (parts.isNotEmpty) {
            final namePart = parts[0].split('/')[0];
            packages.add(
              PackageInfo(
                name: namePart,
                version: 'available',
                description: lines.length > i + 1 ? lines[i + 1].trim() : null,
                isInstalled: false,
                source: 'apt',
              ),
            );
          }
        }
      }
      return packages;
    } catch (e) {
      return [];
    }
  }

  /// Installa un pacchetto, chiedendo i permessi col dialogo del sistema.
  Future<PackageActionResult> installPackage(
    String packageName,
    String source,
  ) async {
    final refused = _refuseName(packageName, source);
    if (refused != null) return refused;
    final argv = switch (source) {
      'apt' => ['apt', 'install', '-y', packageName],
      'snap' => ['snap', 'install', packageName],
      _ => null,
    };
    if (argv == null) {
      return PackageActionResult(
        ok: false,
        message: 'Sorgente non supportata: $source',
      );
    }
    return _privileged(
      argv,
      done: '$packageName installato.',
      failed: 'Installazione di $packageName non riuscita',
    );
  }

  /// I nomi che apt accetta, e niente di più: un nome che comincia per `-`
  /// sarebbe un'opzione, e uno con spazi o `;` non è un nome. Non c'è una
  /// shell di mezzo, ma la lista arriva con i privilegi di root.
  ///
  /// Mai un `-` in coda: per apt `apt install htop-` vuol dire *rimuovi*
  /// htop (e `+` in coda il contrario, ma `g++` è un nome vero e resta).
  static final _aptName = RegExp(r'^[a-z0-9](?:[a-z0-9+.-]*[a-z0-9+.])?$');

  /// Un nome apt come lo scrive `dpkg -l`, con l'architettura facoltativa
  /// (`libc6:amd64`): l'elenco dei pacchetti installati li mostra così.
  /// Vale per [installPackage] e [removePackage]; [installPackages] (il
  /// wizard) resta senza architettura.
  static final _aptInstalledName = RegExp(
    r'^[a-z0-9](?:[a-z0-9+.-]*[a-z0-9+.])?(:[a-z0-9]+(?:-[a-z0-9]+)*)?$',
  );

  /// I nomi di snap: minuscole, cifre e trattini, mai un trattino in testa
  /// o in coda.
  static final _snapName = RegExp(r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$');

  /// Il controllo dei nomi per [installPackage] e [removePackage]: il nome
  /// arriva anche dal modello, e va ad apt o snap come root. Una sorgente
  /// sconosciuta passa: la rifiuta lo switch di chi chiama.
  PackageActionResult? _refuseName(String name, String source) {
    final pattern = switch (source) {
      'apt' => _aptInstalledName,
      'snap' => _snapName,
      _ => null,
    };
    if (pattern == null || pattern.hasMatch(name)) return null;
    return PackageActionResult(
      ok: false,
      message: 'Nome di pacchetto non valido: «$name». Non ho fatto niente.',
    );
  }

  /// Installa più pacchetti apt con una sola autenticazione. Se anche un solo
  /// nome non è valido non si esegue niente: meglio non fare che fare a metà.
  Future<PackageActionResult> installPackages(List<String> names) async {
    if (names.isEmpty) {
      return const PackageActionResult(
        ok: false,
        message: 'Nessun pacchetto da installare.',
      );
    }
    for (final name in names) {
      if (!_aptName.hasMatch(name)) {
        return PackageActionResult(
          ok: false,
          message:
              'Nome di pacchetto non valido: «$name». Non ho fatto niente.',
        );
      }
    }
    return _privileged(
      ['apt', 'install', '-y', ...names],
      done: names.length == 1
          ? '${names.first} installato.'
          : 'Installati: ${names.join(', ')}.',
      failed: 'Installazione di ${names.join(', ')} non riuscita',
    );
  }

  /// Rimuove un pacchetto.
  Future<PackageActionResult> removePackage(
    String packageName,
    String source,
  ) async {
    final refused = _refuseName(packageName, source);
    if (refused != null) return refused;
    final argv = switch (source) {
      'apt' => ['apt', 'remove', '-y', packageName],
      'snap' => ['snap', 'remove', packageName],
      _ => null,
    };
    if (argv == null) {
      return PackageActionResult(
        ok: false,
        message: 'Sorgente non supportata: $source',
      );
    }
    return _privileged(
      argv,
      done: '$packageName rimosso.',
      failed: 'Rimozione di $packageName non riuscita',
    );
  }

  /// Aggiorna l'elenco dei pacchetti disponibili.
  Future<PackageActionResult> updatePackageLists() async => _privileged(
    ['apt', 'update'],
    done: 'Elenco pacchetti aggiornato.',
    failed: 'Aggiornamento dell\'elenco non riuscito',
  );

  /// Aggiorna i pacchetti installati.
  Future<PackageActionResult> upgradePackages() async => _privileged(
    ['apt', 'upgrade', '-y'],
    done: 'Pacchetti aggiornati.',
    failed: 'Aggiornamento non riuscito',
  );
}
