import 'dart:io';

import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/core/services/macos_login_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory autostartDir;
  late Directory applicationsDir;
  late LinuxDesktopIntegration integration;

  setUp(() {
    autostartDir = Directory.systemTemp.createTempSync('autostart_ctrl_test');
    applicationsDir = Directory.systemTemp.createTempSync('apps_ctrl_test');
    integration = LinuxDesktopIntegration(
      autostartDir: () => autostartDir,
      applicationsDir: () => applicationsDir,
      executablePath: () => '/opt/brainiac_plus/brainiac_plus',
      iconPath: () => null,
    );
  });
  tearDown(() {
    if (autostartDir.existsSync()) autostartDir.deleteSync(recursive: true);
    if (applicationsDir.existsSync()) {
      applicationsDir.deleteSync(recursive: true);
    }
  });

  File launcherFile() => File(
    '${applicationsDir.path}/${LinuxDesktopIntegration.applicationId}.desktop',
  );

  // Com'erano costruiti i finti dei test (isLinux: true, eseguibile del
  // runner): il loro sync() ha riscritto il launcher vero il 2026-11-22.
  test('un controller dei test non scrive le voci del desktop', () {
    final controller = LinuxAutostartController(
      LinuxDesktopIntegration(
        autostartDir: () => autostartDir,
        applicationsDir: () => applicationsDir,
        iconPath: () => null,
      ),
      isLinux: true,
      flavor: () => null,
    );

    controller.sync(true);

    expect(controller.state?.outcome, LinuxAutostartOutcome.untouched);
    expect(launcherFile().existsSync(), isFalse);
    expect(
      File('${autostartDir.path}/brainiac-plus-autostart.desktop').existsSync(),
      isFalse,
    );
  });

  test('state parte null finché sync() non è mai girato', () {
    final controller = LinuxAutostartController(integration, isLinux: true);
    expect(controller.state, isNull);
  });

  test('sync(true) accende e pubblica l\'esito verificato', () {
    final controller = LinuxAutostartController(integration, isLinux: true);
    controller.sync(true);

    expect(controller.state?.outcome, LinuxAutostartOutcome.enabledVerified);
  });

  test('sync() installa anche il launcher del dock, con qualunque desired', () {
    final controller = LinuxAutostartController(integration, isLinux: true);
    controller.sync(false);

    // L'autostart resta spento come chiesto, ma l'identità dell'app nel
    // desktop (launcher) esiste comunque: non è un'opzione dell'utente.
    expect(controller.state?.outcome, LinuxAutostartOutcome.disabledVerified);
    expect(launcherFile().existsSync(), isTrue);
  });

  test('se il launcher fallisce, l\'esito pubblicato dice failed — anche '
      'con l\'autostart riuscito', () {
    final blocker = File('${applicationsDir.path}/blocker')
      ..writeAsStringSync('');
    final broken = LinuxDesktopIntegration(
      autostartDir: () => autostartDir,
      applicationsDir: () => Directory('${blocker.path}/applications'),
      executablePath: () => '/opt/brainiac_plus/brainiac_plus',
      iconPath: () => null,
    );
    final controller = LinuxAutostartController(broken, isLinux: true);
    controller.sync(true);

    expect(controller.state?.outcome, LinuxAutostartOutcome.failed);
    // «Launcher:» era gergo inglese in una riga italiana.
    expect(controller.state?.message, contains('Icona nel dock:'));
    expect(controller.state?.message, isNot(contains('Launcher')));
  });

  test('su una piattaforma non Linux, sync() non tocca il filesystem', () {
    final controller = LinuxAutostartController(integration, isLinux: false);
    controller.sync(true);

    expect(controller.state, isNull);
    expect(
      File('${autostartDir.path}/brainiac-plus-autostart.desktop').existsSync(),
      isFalse,
    );
    expect(launcherFile().existsSync(), isFalse);
  });

  test('senza isLinux esplicito, sotto flutter test non scrive DAVVERO — '
      'regressione: prima scriveva un .desktop reale in ~/.config/autostart/ '
      'a ogni test che montava DashboardScreen (verificato: Exec= puntava a '
      'flutter_tester)', () {
    // Nessun isLinux iniettato: prende il default reale, che deve
    // riconoscere FLUTTER_TEST=true (settato dal test runner stesso) e
    // rifiutarsi di agire — indipendentemente da quale directory
    // punterebbe davvero LinuxDesktopIntegration() di default.
    final controller = LinuxAutostartController(integration);
    controller.sync(true);

    expect(controller.state, isNull);
    expect(
      File('${autostartDir.path}/brainiac-plus-autostart.desktop').existsSync(),
      isFalse,
    );
  });

  group('build con --flavor', () {
    File autostartFile() =>
        File('${autostartDir.path}/brainiac-plus-autostart.desktop');

    // La build di sviluppo: stesso desktop, altro eseguibile.
    LinuxDesktopIntegration devBuild() => LinuxDesktopIntegration(
      autostartDir: () => autostartDir,
      applicationsDir: () => applicationsDir,
      executablePath: () =>
          '/src/build/linux/x64/dev/debug/bundle/brainiac_plus',
      iconPath: () => null,
    );

    test('non scrive né il launcher né l\'autostart, e lo dice', () {
      final controller = LinuxAutostartController(
        devBuild(),
        isLinux: true,
        flavor: () => 'dev',
      );
      controller.sync(true);

      expect(launcherFile().existsSync(), isFalse);
      expect(autostartFile().existsSync(), isFalse);
      // Non resta null: la riga di stato direbbe «Verifica in corso…» per
      // sempre. Né acceso né fallito: non toccato, col nome della build.
      final state = controller.state;
      expect(state?.outcome, LinuxAutostartOutcome.untouched);
      expect(state?.isEnabled, isFalse);
      expect(state?.failed, isFalse);
      expect(state?.message, contains('«dev»'));
    });

    test('lascia byte per byte i file dell\'app installata, anche con '
        'l\'interruttore spento', () {
      // L'app installata ha già scritto le sue due voci.
      integration.syncLauncher();
      integration.sync(true);
      final launcherBefore = launcherFile().readAsStringSync();
      final autostartBefore = autostartFile().readAsStringSync();
      expect(launcherBefore, contains('/opt/brainiac_plus/brainiac_plus'));

      final controller = LinuxAutostartController(
        devBuild(),
        isLinux: true,
        flavor: () => 'dev',
      );
      controller.sync(true);
      // sync(false) senza guardia cancellerebbe la voce di autostart.
      controller.sync(false);

      expect(launcherFile().readAsStringSync(), launcherBefore);
      expect(autostartFile().readAsStringSync(), autostartBefore);
    });

    test('senza flavor tutto come prima: la build riscrive le due voci col '
        'proprio eseguibile', () {
      integration.syncLauncher();
      integration.sync(true);

      final controller = LinuxAutostartController(
        devBuild(),
        isLinux: true,
        flavor: () => null,
      );
      controller.sync(true);

      expect(controller.state?.outcome, LinuxAutostartOutcome.enabledVerified);
      expect(
        launcherFile().readAsStringSync(),
        contains('/src/build/linux/x64/dev/debug/bundle/brainiac_plus'),
      );
      expect(
        autostartFile().readAsStringSync(),
        contains('/src/build/linux/x64/dev/debug/bundle/brainiac_plus'),
      );
    });

    test('senza flavor iniettato vale appFlavor, che sotto test è null', () {
      final controller = LinuxAutostartController(devBuild(), isLinux: true);
      controller.sync(true);

      expect(controller.state?.outcome, LinuxAutostartOutcome.enabledVerified);
      expect(launcherFile().existsSync(), isTrue);
    });
  });

  test('on macOS sync goes to the LaunchAgent, never the .desktop files', () {
    final agents = Directory.systemTemp.createTempSync('launch_agents');
    addTearDown(() => agents.deleteSync(recursive: true));
    final mac = MacLoginItem(
      launchAgentsDir: () => agents,
      executablePath: () => '/Applications/BrainiacPlus.app/x',
    );
    final controller = LinuxAutostartController(
      integration,
      isLinux: false,
      mac: mac,
      isMac: true,
    );
    controller.sync(true);

    expect(controller.state?.outcome, LinuxAutostartOutcome.enabledVerified);
    expect(
      File('${agents.path}/$macLaunchAgentLabel.plist').existsSync(),
      isTrue,
    );
    expect(
      File('${autostartDir.path}/brainiac-plus-autostart.desktop').existsSync(),
      isFalse,
    );
    expect(launcherFile().existsSync(), isFalse);
  });
}
