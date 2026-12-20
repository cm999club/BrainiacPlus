import 'dart:io';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Cosa è successo DAVVERO nell'ultimo tentativo di scrivere/rimuovere un
/// file .desktop (autostart o launcher) — mai un booleano ottimista: chi
/// legge sa se il file è stato scritto e riletto con successo, o perché no.
///
/// `untouched`: nessun tentativo, per scelta. Una build con `--flavor` non
/// scrive né rimuove i file dell'app installata (vedi
/// LinuxAutostartController.sync), e l'eseguibile dei test
/// (`flutter_tester`) nemmeno (vedi [LinuxDesktopIntegration.testRunner]).
enum LinuxAutostartOutcome {
  enabledVerified,
  disabledVerified,
  failed,
  untouched,
}

class LinuxAutostartResult {
  final LinuxAutostartOutcome outcome;
  final String message;

  const LinuxAutostartResult({required this.outcome, required this.message});

  bool get isEnabled => outcome == LinuxAutostartOutcome.enabledVerified;
  bool get failed => outcome == LinuxAutostartOutcome.failed;
}

/// Accende/spegne l'avvio di BrainiacPlus al login scrivendo un file
/// `.desktop` in `~/.config/autostart/` — lo standard XDG che GNOME, KDE e
/// la maggior parte degli ambienti desktop Linux già leggono da soli,
/// nessun demone o servizio da inventare.
///
/// Ogni operazione VERIFICA quello che ha appena fatto invece di fidarsi
/// del proprio successo apparente: `enable()` rilegge il file scritto,
/// `isEnabled()` non si limita a «il file esiste» ma controlla che
/// `Exec=` punti ancora al binario attuale — un file rimasto da
/// un'installazione precedente in un altro percorso non conta come
/// «acceso», è solo un file vecchio.
class LinuxDesktopIntegration {
  /// Deve combaciare con APPLICATION_ID in linux/CMakeLists.txt (e con
  /// l'id Android com.cm999club.*): GNOME abbina la finestra Wayland al
  /// file .desktop che porta ESATTAMENTE questo nome in
  /// ~/.local/share/applications — è così che il dock mostra icona e nome
  /// veri invece dell'ingranaggio generico con l'id crudo come tooltip.
  static const String applicationId = 'com.cm999club.brainiac_plus';

  final Directory Function() _autostartDir;
  final Directory Function() _applicationsDir;
  final String Function() _executablePath;
  final String? Function() _iconPath;

  LinuxDesktopIntegration({
    Directory Function()? autostartDir,
    Directory Function()? applicationsDir,
    String Function()? executablePath,
    String? Function()? iconPath,
  }) : _autostartDir = autostartDir ?? _defaultAutostartDir,
       _applicationsDir = applicationsDir ?? _defaultApplicationsDir,
       _executablePath = executablePath ?? (() => Platform.resolvedExecutable),
       _iconPath = iconPath ?? _defaultIconPath;

  static Directory _defaultAutostartDir() {
    final env = Platform.environment;
    final base =
        env['XDG_CONFIG_HOME'] ??
        (env['HOME'] != null ? '${env['HOME']}/.config' : null);
    return Directory(base != null ? '$base/autostart' : '.config/autostart');
  }

  static Directory _defaultApplicationsDir() {
    final env = Platform.environment;
    final base =
        env['XDG_DATA_HOME'] ??
        (env['HOME'] != null ? '${env['HOME']}/.local/share' : null);
    return Directory(
      base != null ? '$base/applications' : '.local/share/applications',
    );
  }

  /// icon.png è installato accanto all'eseguibile — vedi
  /// linux/CMakeLists.txt e set_window_icon_from_bundle in
  /// my_application.cc, che risolvono lo stesso percorso allo stesso modo.
  static String? _defaultIconPath() {
    final dir = File(Platform.resolvedExecutable).parent.path;
    final icon = File('$dir/icon.png');
    return icon.existsSync() ? icon.path : null;
  }

  /// Il nome dell'eseguibile di `flutter test`. Non è mai un'app da
  /// lanciare: il 2026-11-22 i finti di alcuni test (isLinux: true, percorsi
  /// veri) hanno riscritto il launcher e l'autostart della persona con
  /// Exec="…/flutter_tester", e dal dock l'app non partiva più. Con questo
  /// eseguibile niente si scrive e niente si cancella, da qualunque strada.
  static const String testRunner = 'flutter_tester';

  /// L'esito per chi gira dentro [testRunner], null per tutti gli altri.
  LinuxAutostartResult? _refusedForTests() {
    if (_executablePath().split('/').last != testRunner) return null;
    return const LinuxAutostartResult(
      outcome: LinuxAutostartOutcome.untouched,
      message:
          'Eseguibile dei test ($testRunner): icona nel dock e avvio '
          'automatico restano come sono.',
    );
  }

  File get _desktopFile =>
      File('${_autostartDir().path}/brainiac-plus-autostart.desktop');

  /// Perché il file non si è scritto o rimosso, in una riga che si legge
  /// sotto l'interruttore. Prima il messaggio interpolava l'eccezione
  /// intera — «FileSystemException: Cannot create file, path = '…' (OS
  /// Error: Permission denied, errno = 13)» — in inglese e col percorso due
  /// volte. osError.message è lo strerror nella lingua del processo: di
  /// solito italiano, non sempre.
  static String _why(Object e) {
    if (e is! FileSystemException) return 'errore imprevisto';
    final os = e.osError?.message ?? '';
    return os.isNotEmpty ? os : e.message;
  }

  /// Il percorso come lo scrive una persona: «~» al posto della home.
  static String _tilde(String path) {
    final home = userHomeDir();
    if (home == null || home.isEmpty) return path;
    if (path != home && !path.startsWith('$home/')) return path;
    return '~${path.substring(home.length)}';
  }

  /// La riga `Exec=` di entrambi i file .desktop, scritta in un posto
  /// solo perché launcher e autostart non possano divergere.
  ///
  /// Il prefisso `env GDK_BACKEND=x11` forza GTK sul backend X11
  /// (XWayland) invece che su Wayland nativo, ed è una scelta deliberata,
  /// non un residuo: su GNOME/Wayland **nessun processo esterno può
  /// vedere o guidare** una finestra Wayland nativa. Mutter non la
  /// pubblica su X11 e non le instrada XTEST, quindi `wmctrl` non la
  /// elenca, `xdotool` non la clicca e la cattura del root X11 viene
  /// nera. Verificato su questa macchina, non dedotto: anche
  /// `org.gnome.Shell.Screenshot` risponde `AccessDenied` e
  /// `org.gnome.Shell.Eval` è disabilitato. Da client XWayland, invece,
  /// `wmctrl -l` la elenca, `xdotool` ci clicca dentro e `xwd -id` la
  /// cattura — ed è così che un agente può pilotare l'app e vedere cosa
  /// ha combinato.
  ///
  /// Il prezzo è XWayland: niente scaling frazionario nativo, e su
  /// schermi HiDPI la resa può essere più morbida. Per tornare a Wayland
  /// basta togliere il prefisso da qui: le due voci .desktop si
  /// riscrivono al primo avvio.
  static const String backendPrefix = 'env GDK_BACKEND=x11 ';

  String _execLine() => 'Exec=$backendPrefix"${_executablePath()}"';

  String _desktopContent() {
    final icon = _iconPath();
    final buffer = StringBuffer()
      ..writeln('[Desktop Entry]')
      ..writeln('Type=Application')
      ..writeln('Name=BrainiacPlus')
      ..writeln(_execLine());
    if (icon != null) buffer.writeln('Icon=$icon');
    buffer.writeln('X-GNOME-Autostart-enabled=true');
    return buffer.toString();
  }

  /// Vero solo se il file esiste E il suo Exec= punta ancora al binario
  /// attuale. Sincrono: un file piccolo e locale, niente giustifica
  /// renderlo asincrono.
  bool isEnabled() {
    if (!_desktopFile.existsSync()) return false;
    try {
      final content = _desktopFile.readAsStringSync();
      // L'intera riga, non il solo percorso: una voce scritta prima che
      // esistesse il prefisso del backend è stantia quanto una che punta
      // a un binario vecchio, e va riscritta allo stesso modo.
      return content.contains(_execLine());
    } on FileSystemException {
      return false;
    }
  }

  LinuxAutostartResult enable() {
    final refused = _refusedForTests();
    if (refused != null) return refused;
    try {
      final dir = _autostartDir();
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final content = _desktopContent();
      _desktopFile.writeAsStringSync(content);
      // La rilettura è il punto: senza, «scritto» e «acceso davvero»
      // sarebbero la stessa cosa solo per fiducia.
      final readBack = _desktopFile.readAsStringSync();
      if (readBack != content) {
        return LinuxAutostartResult(
          outcome: LinuxAutostartOutcome.failed,
          message:
              'Scritto ${_tilde(_desktopFile.path)} ma la rilettura non '
              'corrisponde: qualcos\'altro lo ha modificato nel mezzo.',
        );
      }
      return const LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.enabledVerified,
        message: 'Avvio automatico attivo e verificato.',
      );
    } catch (e) {
      return LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.failed,
        message:
            'Non riesco a scrivere ${_tilde(_desktopFile.path)}: '
            '${_why(e)}.',
      );
    }
  }

  LinuxAutostartResult disable() {
    final refused = _refusedForTests();
    if (refused != null) return refused;
    try {
      if (_desktopFile.existsSync()) _desktopFile.deleteSync();
      if (_desktopFile.existsSync()) {
        return LinuxAutostartResult(
          outcome: LinuxAutostartOutcome.failed,
          message:
              '${_tilde(_desktopFile.path)} esiste ancora dopo la '
              'cancellazione.',
        );
      }
      return const LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.disabledVerified,
        message: 'Avvio automatico spento.',
      );
    } catch (e) {
      return LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.failed,
        message:
            'Non riesco a rimuovere ${_tilde(_desktopFile.path)}: '
            '${_why(e)}.',
      );
    }
  }

  /// Riconcilia lo stato desiderato con quello reale — chiamata a ogni
  /// avvio, come AutomationScheduler.sync(). Un file con un Exec= stantio
  /// (l'app ricompilata altrove) non è «acceso»: isEnabled() lo dice, e
  /// sync() lo riscrive invece di lasciarlo sbagliato mentre l'interruttore
  /// mostra verde.
  LinuxAutostartResult sync(bool desired) {
    final refused = _refusedForTests();
    if (refused != null) return refused;
    if (desired) {
      if (isEnabled()) {
        return const LinuxAutostartResult(
          outcome: LinuxAutostartOutcome.enabledVerified,
          message: 'Avvio automatico attivo e verificato.',
        );
      }
      return enable();
    }
    if (!_desktopFile.existsSync()) {
      return const LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.disabledVerified,
        message: 'Avvio automatico spento.',
      );
    }
    return disable();
  }

  File get _launcherFile =>
      File('${_applicationsDir().path}/$applicationId.desktop');

  String _launcherContent() {
    final icon = _iconPath();
    final buffer = StringBuffer()
      ..writeln('[Desktop Entry]')
      ..writeln('Type=Application')
      ..writeln('Name=BrainiacPlus')
      ..writeln('Comment=Assistente personale — system command interface')
      ..writeln(_execLine());
    if (icon != null) buffer.writeln('Icon=$icon');
    buffer
      ..writeln('Terminal=false')
      ..writeln('Categories=Utility;')
      // Su X11 la finestra porta WM_CLASS=<nome binario>, non l'app id:
      // senza questa riga il matching funzionerebbe solo su Wayland.
      ..writeln('StartupWMClass=brainiac_plus');
    return buffer.toString();
  }

  /// Installa/aggiorna il launcher in ~/.local/share/applications — NON è
  /// legato all'interruttore autostart: è l'identità dell'app nel desktop
  /// (icona e nome nel dock, voce nella griglia delle app), esiste finché
  /// l'app esiste. Stesso patto di enable(): si scrive e si rilegge, e un
  /// file già identico non viene riscritto per niente.
  LinuxAutostartResult syncLauncher() {
    final refused = _refusedForTests();
    if (refused != null) return refused;
    try {
      final content = _launcherContent();
      final file = _launcherFile;
      if (file.existsSync() && file.readAsStringSync() == content) {
        return const LinuxAutostartResult(
          outcome: LinuxAutostartOutcome.enabledVerified,
          message: 'Launcher del dock già installato e verificato.',
        );
      }
      final dir = _applicationsDir();
      if (!dir.existsSync()) dir.createSync(recursive: true);
      file.writeAsStringSync(content);
      final readBack = file.readAsStringSync();
      if (readBack != content) {
        return LinuxAutostartResult(
          outcome: LinuxAutostartOutcome.failed,
          message:
              'Scritto ${_tilde(file.path)} ma la rilettura non corrisponde: '
              'qualcos\'altro lo ha modificato nel mezzo.',
        );
      }
      return const LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.enabledVerified,
        message: 'Launcher del dock installato e verificato.',
      );
    } catch (e) {
      return LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.failed,
        message:
            'Non riesco a scrivere ${_tilde(_launcherFile.path)}: '
            '${_why(e)}.',
      );
    }
  }
}
