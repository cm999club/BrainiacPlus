import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:flutter_test/flutter_test.dart';

/// Un file che non si lascia scrivere davvero: la rilettura restituisce
/// sempre altro, e la cancellazione non lo toglie. È l'unico modo di
/// provocare «rilettura diversa» ed «esiste ancora» senza un seam in
/// produzione — lo si inietta con IOOverrides al posto di `File(...)`.
class _StubbornFile extends Fake implements File {
  _StubbornFile(this.path);

  @override
  final String path;

  @override
  bool existsSync() => true;

  @override
  void writeAsStringSync(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) {}

  @override
  String readAsStringSync({Encoding encoding = utf8}) =>
      'contenuto cambiato da qualcun altro';

  @override
  void deleteSync({bool recursive = false}) {}
}

class _ExistingDir extends Fake implements Directory {
  _ExistingDir(this.path);

  @override
  final String path;

  @override
  bool existsSync() => true;
}

void main() {
  late Directory autostartDir;
  late Directory applicationsDir;
  late LinuxDesktopIntegration integration;
  const exePath = '/opt/brainiac_plus/brainiac_plus';

  setUp(() {
    autostartDir = Directory.systemTemp.createTempSync('autostart_test');
    applicationsDir = Directory.systemTemp.createTempSync('applications_test');
    integration = LinuxDesktopIntegration(
      autostartDir: () => autostartDir,
      applicationsDir: () => applicationsDir,
      executablePath: () => exePath,
      iconPath: () => '/opt/brainiac_plus/icon.png',
    );
  });
  tearDown(() {
    if (autostartDir.existsSync()) autostartDir.deleteSync(recursive: true);
    if (applicationsDir.existsSync()) {
      applicationsDir.deleteSync(recursive: true);
    }
  });

  File desktopFile() =>
      File('${autostartDir.path}/brainiac-plus-autostart.desktop');

  File launcherFile() => File(
    '${applicationsDir.path}/${LinuxDesktopIntegration.applicationId}.desktop',
  );

  group('enable', () {
    test('scrive il file .desktop e lo verifica rileggendolo', () {
      final result = integration.enable();

      expect(result.outcome, LinuxAutostartOutcome.enabledVerified);
      expect(desktopFile().existsSync(), isTrue);
      final content = desktopFile().readAsStringSync();
      expect(
        content,
        contains('Exec=${LinuxDesktopIntegration.backendPrefix}"$exePath"'),
      );
      expect(content, contains('Icon=/opt/brainiac_plus/icon.png'));
      expect(content, contains('X-GNOME-Autostart-enabled=true'));
    });

    test('crea la cartella autostart se non esiste ancora', () {
      final nested = Directory('${autostartDir.path}/nested/autostart');
      final withNested = LinuxDesktopIntegration(
        autostartDir: () => nested,
        executablePath: () => exePath,
        iconPath: () => null,
      );

      final result = withNested.enable();

      expect(result.outcome, LinuxAutostartOutcome.enabledVerified);
      expect(nested.existsSync(), isTrue);
    });

    test(
      'senza icona nota, il campo Icon= non compare — non si inventa un percorso',
      () {
        final withoutIcon = LinuxDesktopIntegration(
          autostartDir: () => autostartDir,
          executablePath: () => exePath,
          iconPath: () => null,
        );

        withoutIcon.enable();

        expect(desktopFile().readAsStringSync(), isNot(contains('Icon=')));
      },
    );

    // La riga finisce verbatim sotto l'interruttore: interpolava l'eccezione
    // intera, «FileSystemException: Cannot create file, path = '…' (OS
    // Error: …, errno = …)», in inglese e col percorso due volte.
    test('se non riesce a scrivere lo dice in italiano, senza l\'eccezione '
        'grezza', () {
      final blocker = File('${autostartDir.path}/blocker')
        ..writeAsStringSync('');
      final broken = LinuxDesktopIntegration(
        autostartDir: () => Directory('${blocker.path}/autostart'),
        executablePath: () => exePath,
        iconPath: () => null,
      );

      final result = broken.enable();

      expect(result.outcome, LinuxAutostartOutcome.failed);
      expect(result.message, startsWith('Non riesco a scrivere'));
      expect(result.message, isNot(contains('FileSystemException')));
      expect(result.message, isNot(contains('OS Error')));
      expect(result.message, endsWith('.'));
    });
  });

  group('isEnabled', () {
    test('falso se il file non esiste', () {
      expect(integration.isEnabled(), isFalse);
    });

    test('vero dopo enable() con lo stesso eseguibile', () {
      integration.enable();
      expect(integration.isEnabled(), isTrue);
    });

    test(
      'falso se il file esiste ma Exec= punta a un binario diverso (stantio)',
      () {
        desktopFile().createSync(recursive: true);
        desktopFile().writeAsStringSync(
          '[Desktop Entry]\nExec="/percorso/vecchio/brainiac_plus"\n',
        );

        expect(integration.isEnabled(), isFalse);
      },
    );
  });

  group('disable', () {
    test('rimuove il file e verifica che sia sparito', () {
      integration.enable();
      final result = integration.disable();

      expect(result.outcome, LinuxAutostartOutcome.disabledVerified);
      expect(desktopFile().existsSync(), isFalse);
    });

    test('senza un file da rimuovere, è comunque un successo verificato', () {
      final result = integration.disable();

      expect(result.outcome, LinuxAutostartOutcome.disabledVerified);
    });
  });

  group('sync', () {
    test('desired=true su uno stato spento: accende', () {
      final result = integration.sync(true);

      expect(result.outcome, LinuxAutostartOutcome.enabledVerified);
      expect(integration.isEnabled(), isTrue);
    });

    test(
      'desired=true già acceso e corretto: non riscrive, resta verificato',
      () {
        integration.enable();
        final result = integration.sync(true);

        expect(result.outcome, LinuxAutostartOutcome.enabledVerified);
      },
    );

    test(
      'desired=true con un Exec= stantio: lo corregge invece di lasciarlo sbagliato',
      () {
        desktopFile().createSync(recursive: true);
        desktopFile().writeAsStringSync(
          '[Desktop Entry]\nExec="/percorso/vecchio/brainiac_plus"\n',
        );

        final result = integration.sync(true);

        expect(result.outcome, LinuxAutostartOutcome.enabledVerified);
        expect(
          desktopFile().readAsStringSync(),
          contains('Exec=${LinuxDesktopIntegration.backendPrefix}"$exePath"'),
        );
      },
    );

    test('desired=false su uno stato acceso: spegne', () {
      integration.enable();
      final result = integration.sync(false);

      expect(result.outcome, LinuxAutostartOutcome.disabledVerified);
      expect(desktopFile().existsSync(), isFalse);
    });

    test('desired=false già spento: resta un no-op verificato', () {
      final result = integration.sync(false);

      expect(result.outcome, LinuxAutostartOutcome.disabledVerified);
    });
  });

  group('syncLauncher', () {
    test('installa il launcher col nome ESATTO dell\'app id — è la chiave con '
        'cui GNOME abbina la finestra al file, non un nome qualsiasi', () {
      final result = integration.syncLauncher();

      expect(result.outcome, LinuxAutostartOutcome.enabledVerified);
      expect(launcherFile().existsSync(), isTrue);
      final content = launcherFile().readAsStringSync();
      expect(
        content,
        contains('Exec=${LinuxDesktopIntegration.backendPrefix}"$exePath"'),
      );
      expect(content, contains('Icon=/opt/brainiac_plus/icon.png'));
      expect(content, contains('StartupWMClass=brainiac_plus'));
      expect(content, contains('Name=BrainiacPlus'));
    });

    test('già installato e identico: verificato senza riscrivere', () {
      integration.syncLauncher();
      final before = launcherFile().lastModifiedSync();

      final result = integration.syncLauncher();

      expect(result.outcome, LinuxAutostartOutcome.enabledVerified);
      expect(launcherFile().lastModifiedSync(), before);
    });

    test('un launcher stantio (Exec= di un\'altra build) viene riscritto', () {
      launcherFile().writeAsStringSync(
        '[Desktop Entry]\nExec="/percorso/vecchio/brainiac_plus"\n',
      );

      final result = integration.syncLauncher();

      expect(result.outcome, LinuxAutostartOutcome.enabledVerified);
      expect(
        launcherFile().readAsStringSync(),
        contains('Exec=${LinuxDesktopIntegration.backendPrefix}"$exePath"'),
      );
    });

    test('directory non creabile: l\'esito dice failed, non finge', () {
      final blocker = File('${applicationsDir.path}/blocker')
        ..writeAsStringSync('');
      final broken = LinuxDesktopIntegration(
        autostartDir: () => autostartDir,
        applicationsDir: () => Directory('${blocker.path}/applications'),
        executablePath: () => exePath,
        iconPath: () => null,
      );

      final result = broken.syncLauncher();

      expect(result.outcome, LinuxAutostartOutcome.failed);
      expect(result.message, startsWith('Non riesco a scrivere'));
      expect(result.message, isNot(contains('FileSystemException')));
      expect(result.message, isNot(contains('OS Error')));
    });
  });

  // Le righe di guasto finiscono sotto l'interruttore: tre stampavano
  // ancora il percorso assoluto, /home/<utente>/…, mentre le altre
  // dicevano già «~/…».
  group('i guasti scrivono il percorso con «~»', () {
    final home = Platform.environment['HOME'] ?? '';

    T stubborn<T>(T Function(LinuxDesktopIntegration) body) =>
        IOOverrides.runZoned(
          () => body(
            LinuxDesktopIntegration(
              autostartDir: () => _ExistingDir('$home/.config/autostart'),
              applicationsDir: () =>
                  _ExistingDir('$home/.local/share/applications'),
              executablePath: () => exePath,
              iconPath: () => null,
            ),
          ),
          createFile: _StubbornFile.new,
        );

    void expectTilde(LinuxAutostartResult result, String tail) {
      expect(result.outcome, LinuxAutostartOutcome.failed);
      expect(result.message, contains('~/$tail'));
      expect(result.message, isNot(contains('$home/')));
    }

    test('enable: rilettura diversa', () {
      final result = stubborn((i) => i.enable());

      expectTilde(result, '.config/autostart/brainiac-plus-autostart.desktop');
      expect(result.message, contains('la rilettura non corrisponde'));
    }, skip: home.isEmpty ? 'HOME non impostata' : false);

    test('disable: il file esiste ancora dopo la cancellazione', () {
      final result = stubborn((i) => i.disable());

      expectTilde(result, '.config/autostart/brainiac-plus-autostart.desktop');
      expect(result.message, contains('esiste ancora dopo la cancellazione'));
    }, skip: home.isEmpty ? 'HOME non impostata' : false);

    test('syncLauncher: rilettura diversa', () {
      final result = stubborn((i) => i.syncLauncher());

      expectTilde(
        result,
        '.local/share/applications/'
        '${LinuxDesktopIntegration.applicationId}.desktop',
      );
      expect(result.message, contains('la rilettura non corrisponde'));
    }, skip: home.isEmpty ? 'HOME non impostata' : false);
  });

  group('backend del display', () {
    test('entrambe le voci .desktop forzano X11: su GNOME/Wayland nessuno '
        'puo\u0300 vedere ne\u0301 guidare una finestra Wayland nativa, '
        'quindi un agente non potrebbe pilotare l\'app', () {
      integration.enable();
      integration.syncLauncher();

      for (final file in [desktopFile(), launcherFile()]) {
        expect(
          file.readAsStringSync(),
          contains('Exec=env GDK_BACKEND=x11 "$exePath"'),
          reason: '${file.path} deve partire su XWayland',
        );
      }
    });

    test('una voce scritta prima del prefisso e\u0300 stantia, e viene '
        'riscritta: altrimenti chi aggiorna resterebbe su Wayland per '
        'sempre, senza capire perche\u0301', () {
      // Percorso giusto, prefisso assente: esattamente ciò che trova chi
      // aveva già installato il launcher.
      desktopFile()
        ..createSync(recursive: true)
        ..writeAsStringSync('[Desktop Entry]\nExec="$exePath"\n');

      expect(integration.isEnabled(), isFalse);

      integration.sync(true);
      expect(
        desktopFile().readAsStringSync(),
        contains('Exec=env GDK_BACKEND=x11 "$exePath"'),
      );
    });
  });

  // Il 2026-11-22 un `flutter test` ha riscritto il launcher e l'autostart
  // VERI con Exec="…/flutter_tester": i finti dei test passano isLinux: true
  // con un'integrazione dai percorsi veri, e dal dock l'app non partiva più.
  // flutter_tester non è mai un'app da lanciare: niente si scrive, niente si
  // cancella.
  group('eseguibile dei test (flutter_tester)', () {
    const tester =
        '/home/x/flutter/bin/cache/artifacts/engine/linux-x64/flutter_tester';
    const userEntry = '[Desktop Entry]\nExec="/opt/brainiac_plus/x"\n';

    test('col suo eseguibile vero, flutter test non scrive il launcher', () {
      expect(Platform.resolvedExecutable, endsWith('/flutter_tester'));
      final fromRunner = LinuxDesktopIntegration(
        autostartDir: () => autostartDir,
        applicationsDir: () => applicationsDir,
        iconPath: () => null,
      );

      final launcher = fromRunner.syncLauncher();
      final autostart = fromRunner.sync(true);

      expect(launcher.outcome, LinuxAutostartOutcome.untouched);
      expect(autostart.outcome, LinuxAutostartOutcome.untouched);
      expect(launcherFile().existsSync(), isFalse);
      expect(desktopFile().existsSync(), isFalse);
    });

    test('non riscrive né cancella le voci che la persona ha già', () {
      final fromTests = LinuxDesktopIntegration(
        autostartDir: () => autostartDir,
        applicationsDir: () => applicationsDir,
        executablePath: () => tester,
        iconPath: () => null,
      );
      desktopFile()
        ..createSync(recursive: true)
        ..writeAsStringSync(userEntry);
      launcherFile()
        ..createSync(recursive: true)
        ..writeAsStringSync(userEntry);

      for (final result in [
        fromTests.syncLauncher(),
        fromTests.sync(true),
        fromTests.enable(),
        fromTests.sync(false),
        fromTests.disable(),
      ]) {
        expect(result.outcome, LinuxAutostartOutcome.untouched);
        expect(result.message, contains('flutter_tester'));
      }
      expect(desktopFile().readAsStringSync(), userEntry);
      expect(launcherFile().readAsStringSync(), userEntry);
    });
  });
}
