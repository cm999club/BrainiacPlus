import 'dart:io';
import 'package:brainiac_plus/core/config/app_version.dart';
import 'package:brainiac_plus/core/config/feature_flags.dart';
import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:brainiac_plus/core/platform/host_os.dart';
import 'package:brainiac_plus/core/providers/ai_settings_providers.dart';
import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/services/ds4_binary_info.dart';
import 'package:brainiac_plus/core/services/ds4_control_service.dart';
import 'package:brainiac_plus/core/services/hardware_detection_service.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/theme/accessibility_prefs.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/observability/metrics_providers.dart';
import 'package:brainiac_plus/features/ai_assistant/vault/widgets/vault_settings_card.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/autonomy_dial.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/ds4_providers.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/system_tab.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/collapsible_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/hardware_diagnostics_section.dart';
import 'package:brainiac_plus/features/settings/widgets/ai/observability_section.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_group_header.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_link_row.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_section_label.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_switch_row.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/live_machine_fakes.dart';

class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}

/// `ds4ctl log` risponde [log]; ogni altro comando niente.
class _LogRunner implements ProcessRunner {
  final String log;
  _LogRunner(this.log);

  @override
  Future<ProcessRunResult> run(
    String executable,
    List<String> args, {
    Duration? timeout,
    Map<String, String>? environment,
  }) async => ProcessRunResult(
    exitCode: 0,
    stdout: args.contains('log') ? log : '',
    stderr: '',
  );
}

class _FixedAutostartController extends LinuxAutostartController {
  _FixedAutostartController(LinuxAutostartResult? initial)
    : super(LinuxDesktopIntegration(), isLinux: true) {
    state = initial;
  }
}

/// La diagnostica arrivata dalla scheda AI, senza la macchina vera:
/// l'hardware è quello di prova, e Prometheus, Grafana e openlit non
/// rispondono (nessuna sonda in rete da un test).
final _diagnostics = <Override>[
  hardwareInfoProvider.overrideWith(
    (ref) async => HardwareInfo(
      totalMemoryMB: 16384,
      cpuCores: 8,
      cpuModel: 'test-cpu',
      osName: 'linux',
      osVersion: 'test',
    ),
  ),
  stackProberProvider.overrideWithValue((_) async => false),
  // «Adesso» senza timer né sysfs: nessuna lettura ancora.
  ...liveMachineFakes(),
];

/// Una finestra alta abbastanza perché la lista costruisca tutta la
/// pagina: con la diagnostica arrivata sopra, la guida iniziale sta oltre
/// la parte che una finestra da 600 costruisce. 3600: con ACCESSIBILITÀ
/// la pagina è cresciuta di un gruppo.
void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 4200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  // The autostart's switch by its row: it is no longer the page's last one,
  // the observability's switches come after it.
  final autostartSwitch = find.descendant(
    of: find.widgetWithText(SettingsSwitchRow, 'Avvia con il computer'),
    matching: find.byType(Switch),
  );

  Future<void> pump(
    WidgetTester tester, {
    required bool linuxAutostartEnabled,
    LinuxAutostartResult? status,
    bool tall = true,
  }) async {
    // Con la dimensione del testo sotto il risparmio energia, l'avvio sta
    // oltre la parte che una finestra da 600 costruisce. Un test che sceglie
    // la sua finestra passa tall: false.
    if (tall) _tall(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _FixedSettings(
              ExtendedAppSettings(linuxAutostartEnabled: linuxAutostartEnabled),
            ),
          ),
          linuxAutostartControllerProvider.overrideWith(
            (ref) => _FixedAutostartController(status),
          ),
          ..._diagnostics,
        ],
        child: const MaterialApp(home: Scaffold(body: SystemTab())),
      ),
    );
    await tester.pump();
  }

  testWidgets('mostra l\'interruttore acceso e lo stato verificato', (
    tester,
  ) async {
    await pump(
      tester,
      linuxAutostartEnabled: true,
      status: const LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.enabledVerified,
        message: 'Avvio automatico attivo e verificato.',
      ),
    );

    expect(find.text('Avvia con il computer'), findsOneWidget);
    final tile = tester.widget<Switch>(autostartSwitch);
    expect(tile.value, isTrue);
    expect(find.text('Avvio automatico attivo e verificato.'), findsOneWidget);
  });

  testWidgets('senza un esito ancora, dice che sta verificando', (
    tester,
  ) async {
    await pump(tester, linuxAutostartEnabled: true, status: null);

    expect(find.text('Verifica in corso…'), findsOneWidget);
  });

  testWidgets('un fallimento reale non si nasconde dietro lo switch', (
    tester,
  ) async {
    await pump(
      tester,
      linuxAutostartEnabled: true,
      status: const LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.failed,
        message: 'Non sono riuscito a scrivere il file: permessi negati.',
      ),
    );

    expect(find.textContaining('Non sono riuscito a scrivere'), findsOneWidget);
    // Rosso come ogni altro guasto delle impostazioni: in corallo, il
    // colore dell'interruttore acceso, un fallimento sembrava «acceso».
    // Il pallino è il rosso pieno; la frase il rosso che si legge, perché
    // quello pieno sta a 4,0:1 sulla card.
    expect(
      tester
          .widget<Text>(find.textContaining('Non sono riuscito a scrivere'))
          .style!
          .color,
      SettingsText.errorColor,
    );
    // Il pallino della riga dell'avvio: con la pagina intera costruita ce
    // ne sono altri (la diagnostica), quindi dentro la riga del messaggio.
    final dot = tester.widget<Container>(
      find.descendant(
        of: find
            .ancestor(
              of: find.textContaining('Non sono riuscito a scrivere'),
              matching: find.byType(Row),
            )
            .first,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).shape == BoxShape.circle &&
              w.constraints?.maxWidth == 6,
        ),
      ),
    );
    expect((dot.decoration! as BoxDecoration).color, HudTheme.danger);
  });

  testWidgets('toccare l\'interruttore aggiorna l\'impostazione', (
    tester,
  ) async {
    await pump(
      tester,
      linuxAutostartEnabled: true,
      status: const LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.enabledVerified,
        message: 'Avvio automatico attivo e verificato.',
      ),
    );

    await tester.tap(autostartSwitch);
    await tester.pump();

    final tile = tester.widget<Switch>(autostartSwitch);
    expect(tile.value, isFalse);
  });

  testWidgets('toccare il titolo della riga basta: prima solo lo switch '
      'rispondeva', (tester) async {
    // ACCESSIBILITÀ sta sopra NOTIFICHE: la riga è più in basso.
    _tall(tester);
    late _FixedSettings controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => controller = _FixedSettings(
              const ExtendedAppSettings(notificationsEnabled: true),
            ),
          ),
          linuxAutostartControllerProvider.overrideWith(
            (ref) => _FixedAutostartController(null),
          ),
          ..._diagnostics,
        ],
        child: const MaterialApp(home: Scaffold(body: SystemTab())),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('Notifiche di sistema'));
    await tester.pump();

    expect(controller.state.notificationsEnabled, isFalse);
  });

  testWidgets('«Rivedi la configurazione iniziale» apre il tour', (
    tester,
  ) async {
    _tall(tester);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _FixedSettings(ExtendedAppSettings()),
          ),
          linuxAutostartControllerProvider.overrideWith(
            (ref) => _FixedAutostartController(null),
          ),
          ..._diagnostics,
        ],
        child: MaterialApp(
          routes: {'/setup-wizard': (_) => const Scaffold(body: Text('TOUR'))},
          home: const Scaffold(body: SystemTab()),
        ),
      ),
    );
    await tester.pump();

    await tester.ensureVisible(find.text('Rivedi la configurazione iniziale'));
    await tester.tap(find.text('Rivedi la configurazione iniziale'));
    await tester.pumpAndSettle();

    expect(find.text('TOUR'), findsOneWidget);
  });

  // Le tappe del tour, tutte e cinque e nell'ordine del primo avvio
  // (setup_wizard_screen.dart): diceva «identità, AI locale, voce,
  // postazione», e il telefono, la quarta, mancava.
  testWidgets('la riga del tour nomina le cinque tappe, telefono compreso', (
    tester,
  ) async {
    _tall(tester);
    await pump(tester, linuxAutostartEnabled: false);

    final row = tester.widget<SettingsLinkRow>(
      find.widgetWithText(SettingsLinkRow, 'Rivedi la configurazione iniziale'),
    );
    expect(
      row.subtitle,
      'Il tour: identità, AI locale, voce, telefono, postazione. Non resetta '
      'niente.',
    );
  });

  // La terza riga di Generali non diceva di essere un pulsante, e pesava
  // diversamente dalle due sopra: titolo a 15, icona a 19 al 60%,
  // sottotitolo al 55%.
  group('«Rivedi la configurazione iniziale» è una riga come le altre', () {
    const title = 'Rivedi la configurazione iniziale';

    testWidgets('si annuncia come pulsante', (tester) async {
      final semantics = tester.ensureSemantics();
      _tall(tester);
      await pump(tester, linuxAutostartEnabled: false);
      await tester.ensureVisible(find.text(title));

      expect(
        tester.getSemantics(find.text(title)),
        isSemantics(isButton: true, hasTapAction: true),
      );
      semantics.dispose();
    });

    testWidgets('titolo, sottotitolo e icona come le righe con lo switch', (
      tester,
    ) async {
      _tall(tester);
      await pump(tester, linuxAutostartEnabled: false);

      TextStyle? styleOf(Finder f) => tester.widget<Text>(f).style;
      expect(styleOf(find.text(title))?.fontSize, 14);
      expect(
        styleOf(find.text(title)),
        styleOf(find.text('Notifiche di sistema')),
      );
      expect(
        styleOf(find.textContaining('Il tour:')),
        styleOf(find.textContaining('Un avviso del desktop')),
      );

      final icon = tester.widget<Icon>(find.byIcon(AppIcons.replay));
      final switchIcon = tester.widget<Icon>(
        find.byIcon(AppIcons.notifications),
      );
      expect(icon.size, switchIcon.size);
      expect(icon.color, switchIcon.color);
    });
  });

  testWidgets('About non è più una scheda: identità e versione vivono in '
      'fondo a Sistema', (tester) async {
    await pump(
      tester,
      linuxAutostartEnabled: true,
      status: const LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.enabledVerified,
        message: 'Avvio automatico attivo e verificato.',
      ),
    );
    const about = ValueKey('settings.system.about');
    await tester.scrollUntilVisible(find.byKey(about), 200);

    expect(find.text("INFORMAZIONI SULL'APP"), findsOneWidget);
    expect(find.text('v$kAppVersion · beta'), findsOneWidget);
    expect(find.text(kAppBuildNumber), findsOneWidget);
  });

  testWidgets('i gruppi sono separati da occhielli, non da un muro di '
      'interruttori', (tester) async {
    _tall(tester);
    await pump(tester, linuxAutostartEnabled: false);

    expect(find.text('ASPETTO'), findsOneWidget);
    expect(find.text('NOTIFICHE'), findsOneWidget);
    expect(find.text('GUIDA'), findsOneWidget);
    if (Platform.isLinux) {
      expect(find.text('AVVIO'), findsOneWidget);
    }
  });

  // «AVVIO» stava sopra «PRIMO AVVIO»: il secondo si leggeva come un caso
  // del primo, e invece riapre il tour.
  testWidgets('nessun occhiello è contenuto in un altro', (tester) async {
    _tall(tester);
    await pump(tester, linuxAutostartEnabled: false);

    final labels = tester
        .widgetList<SettingsGroupHeader>(find.byType(SettingsGroupHeader))
        .map((header) => header.label)
        .toList();
    expect(labels, hasLength(Platform.isLinux ? 10 : 8));
    for (var i = 0; i < labels.length; i++) {
      for (var j = 0; j < labels.length; j++) {
        if (i == j) continue;
        expect(
          labels[i].contains(labels[j]),
          isFalse,
          reason: '«${labels[i]}» contiene «${labels[j]}»',
        );
      }
    }
  });

  // «Riparti al login» non era il nome della sua stessa riga di stato
  // («Avvio automatico…»), e il sottotitolo non si capiva alla prima
  // lettura. Le automazioni le nomina solo con l'area accesa: spenta,
  // nominarle sarebbe falso; accesa, partono solo ad app aperta, e dopo un
  // riavvio le fa ripartire l'avvio automatico.
  testWidgets('l\'avvio automatico dice cosa fa, senza gergo', (tester) async {
    await pump(
      tester,
      linuxAutostartEnabled: true,
      status: const LinuxAutostartResult(
        outcome: LinuxAutostartOutcome.enabledVerified,
        message: 'Avvio automatico attivo e verificato.',
      ),
    );

    if (Platform.isLinux) {
      expect(find.text('Avvia con il computer'), findsOneWidget);
      expect(
        find.text(
          kAutomationsEnabled
              ? 'BrainiacPlus si apre da solo quando accedi al computer, così '
                    'l\'ascolto continuo e le automazioni pianificate '
                    'ripartono anche dopo un riavvio.'
              : 'BrainiacPlus si apre da solo quando accedi al computer, così '
                    'l\'ascolto continuo riparte anche dopo un riavvio.',
        ),
        findsOneWidget,
      );
    }
    expect(find.textContaining('login'), findsNothing);
    expect(
      find.textContaining('automazioni'),
      kAutomationsEnabled && Platform.isLinux ? findsOneWidget : findsNothing,
    );
  });

  // Oggi l'occhiello di ogni gruppo è quello di SettingsGroupHeader, con la
  // sua riga: nessun occhiello nudo resta nella scheda.
  testWidgets('l\'occhiello di sezione è lo stesso widget in tutte le '
      'schede — tre copie locali erano tre grigi diversi', (tester) async {
    await pump(tester, linuxAutostartEnabled: false);

    expect(find.byType(SettingsGroupHeader), findsWidgets);
    expect(find.byType(SettingsSectionLabel), findsNothing);
  });

  // Occhielli a corallo 65% (2,9:1), «Verifica in corso…», lo stato
  // dell'avvio e la versione a bianco 35% (circa 3,1:1): sotto 4,5:1 a
  // 10,5-11,5 px. E «Avvio automatico spento.» lo diceva solo quella riga.
  group('occhielli, stato dell\'avvio e versione si leggono', () {
    /// Il rapporto di contrasto WCAG tra due colori opachi.
    double contrast(Color a, Color b) {
      final la = a.computeLuminance();
      final lb = b.computeLuminance();
      final hi = la > lb ? la : lb;
      final lo = la > lb ? lb : la;
      return (hi + 0.05) / (lo + 0.05);
    }

    final card = Color.alphaBlend(
      HudTheme.panel.withValues(alpha: 0.5),
      HudTheme.background,
    );

    /// Il colore del testo, composto sul fondo su cui sta.
    double contrastOf(WidgetTester tester, Finder text, Color behind) {
      final color = tester.widget<Text>(text).style!.color!;
      return contrast(Color.alphaBlend(color, behind), behind);
    }

    testWidgets('l\'occhiello sulla pagina passa 4,5:1 ed è un\'intestazione', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pump(tester, linuxAutostartEnabled: false);

      expect(
        contrastOf(tester, find.text('ASPETTO'), HudTheme.background),
        greaterThanOrEqualTo(4.5),
      );
      // L'intestazione è l'occhiello e basta, anche dentro la lista della
      // scheda: prima i due testi di SettingsGroupHeader finivano in un
      // nodo solo, e chi salta da un titolo all'altro sentiva anche la riga
      // sotto.
      final heading = tester
          .getSemantics(find.text('ASPETTO'))
          .getSemanticsData();
      expect(heading.flagsCollection.isHeader, isTrue);
      expect(heading.label, 'ASPETTO');
      // E la riga sotto, che si legge anche lei, subito dopo: nel suo nodo,
      // testo e non intestazione.
      const line = 'Come appare e quanto si muove.';
      expect(
        contrastOf(tester, find.text(line), HudTheme.background),
        greaterThanOrEqualTo(4.5),
      );
      final description = tester
          .getSemantics(find.text(line))
          .getSemanticsData();
      expect(description.label, line);
      expect(description.flagsCollection.isHeader, isFalse);
      semantics.dispose();
    });

    testWidgets('«Verifica in corso…» passa 4,5:1 sulla card', (tester) async {
      await pump(tester, linuxAutostartEnabled: true, status: null);

      if (Platform.isLinux) {
        expect(
          contrastOf(tester, find.text('Verifica in corso…'), card),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    testWidgets('«Avvio automatico spento.» passa 4,5:1 sulla card', (
      tester,
    ) async {
      await pump(
        tester,
        linuxAutostartEnabled: false,
        status: const LinuxAutostartResult(
          outcome: LinuxAutostartOutcome.disabledVerified,
          message: 'Avvio automatico spento.',
        ),
      );

      if (Platform.isLinux) {
        expect(
          contrastOf(tester, find.text('Avvio automatico spento.'), card),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    testWidgets('la versione in fondo passa 4,5:1 sulla pagina', (
      tester,
    ) async {
      await pump(tester, linuxAutostartEnabled: false);
      final credits = find.textContaining('Fatto da cm999club');
      await tester.scrollUntilVisible(credits, 200);

      expect(
        contrastOf(tester, credits, HudTheme.background),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  // Su una finestra da 1400 px la colonna unica si allargava fino al bordo:
  // ogni interruttore a circa 1250 px dalla sua etichetta. La colonna ora
  // ha una larghezza leggibile e resta allineata a sinistra, sulla griglia
  // a 24 della striscia delle schede.
  testWidgets('su una finestra larga l\'interruttore resta vicino alla sua '
      'etichetta', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, linuxAutostartEnabled: false, tall: false);

    // La prima riga con l'interruttore è il risparmio energia (ASPETTO),
    // poi le notifiche: tutte e due vicine alla loro etichetta.
    for (final title in ['Risparmio energia', 'Notifiche di sistema']) {
      final toggle = tester.getRect(
        find.descendant(
          of: find.widgetWithText(SettingsSwitchRow, title),
          matching: find.byType(Switch),
        ),
      );
      expect(
        toggle.right,
        lessThanOrEqualTo(24 + Breakpoints.readableForm),
        reason: title,
      );
      expect(
        toggle.right - tester.getTopLeft(find.text(title)).dx,
        lessThan(Breakpoints.readableForm),
        reason: title,
      );
    }
    expect(tester.getTopLeft(find.text('ASPETTO')).dx, 28);
  });

  // Su una finestra larga due colonne: a sinistra come si comporta l'app,
  // a destra la diagnostica, con le testate alla stessa altezza. Prima la
  // colonna unica lasciava vuoti due terzi della finestra.
  testWidgets('su una finestra larga la diagnostica sta accanto, non sotto', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, linuxAutostartEnabled: false, tall: false);

    final appearance = tester.getTopLeft(find.text('ASPETTO'));
    final diagnostics = tester.getTopLeft(find.text('DIAGNOSTICA'));
    expect(diagnostics.dy, appearance.dy);
    expect(diagnostics.dx, greaterThan(appearance.dx + 500));
    // La guida resta nella colonna di sinistra, sotto l'avvio.
    final guide = tester.getTopLeft(find.text('GUIDA'));
    expect(guide.dx, appearance.dx);
    expect(find.text('Adesso'), findsOneWidget);
  });

  testWidgets('sotto la finestra larga resta una colonna, con «Adesso» in '
      'cima alla diagnostica', (tester) async {
    _tall(tester);
    await pump(tester, linuxAutostartEnabled: false);
    final x = tester.getTopLeft(find.text('ASPETTO')).dx;
    expect(tester.getTopLeft(find.text('DIAGNOSTICA')).dx, x);
    final live = tester.getTopLeft(find.text('Adesso')).dy;
    expect(live, greaterThan(tester.getTopLeft(find.text('DIAGNOSTICA')).dy));
    expect(live, lessThan(tester.getTopLeft(find.text('Il tuo sistema')).dy));
  });

  // «Il tuo sistema» e l'osservabilità stavano nella scheda AI, in mezzo ai
  // modelli e in fondo alla manutenzione: sono diagnostica, e stanno qui.
  // Le loro testate sono quelle di prima, una per una.
  group('DIAGNOSTICA: l\'hardware e l\'osservabilità, dalla scheda AI', () {
    Future<void> pumpTall(WidgetTester tester) async {
      _tall(tester);
      await pump(tester, linuxAutostartEnabled: false);
      await tester.pump();
    }

    CollapsibleSection section(WidgetTester tester, String title) =>
        tester.widget<CollapsibleSection>(
          find.widgetWithText(CollapsibleSection, title),
        );

    testWidgets('«Il tuo sistema»: la sua testata, sempre aperta, con '
        'l\'hardware letto', (tester) async {
      await pumpTall(tester);

      final hardware = section(tester, 'Il tuo sistema');
      expect(hardware.key, const ValueKey('Il tuo sistema'));
      expect(hardware.icon, AppIcons.machine);
      expect(hardware.subtitle, 'L\'hardware su cui girano i modelli locali');
      expect(hardware.collapsible, isFalse);
      expect(find.byType(HardwareDiagnosticsSection), findsOneWidget);
      expect(find.text('Memoria totale'), findsOneWidget);
      expect(find.text('test-cpu'), findsOneWidget);
    });

    // Era l'icona dell'impaginazione: qui si parla di esecuzioni
    // registrate (la stessa asserzione della scheda AI).
    testWidgets('«Osservabilità»: la sua testata, e l\'icona dice quello che '
        'mostra', (tester) async {
      await pumpTall(tester);

      final observability = section(tester, 'Osservabilità');
      expect(observability.key, const ValueKey('Osservabilità'));
      expect(observability.icon, AppIcons.activity);
      expect(observability.icon, isNot(AppIcons.dashboard));
      expect(
        observability.subtitle,
        'Dove finiscono le esecuzioni degli agenti: Grafana, openlit',
      );
      expect(observability.collapsible, isFalse);
      expect(find.byType(ObservabilitySection), findsOneWidget);
    });

    testWidgets('dopo l\'avvio e prima della guida, con il suo occhiello', (
      tester,
    ) async {
      await pumpTall(tester);

      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(find.text('DIAGNOSTICA'), findsOneWidget);
      expect(top('DIAGNOSTICA'), greaterThan(top('ASPETTO')));
      expect(top('DIAGNOSTICA'), greaterThan(top('NOTIFICHE')));
      if (Platform.isLinux) {
        expect(top('DIAGNOSTICA'), greaterThan(top('AVVIO')));
      }
      expect(top('DIAGNOSTICA'), lessThan(top('Il tuo sistema')));
      expect(top('Il tuo sistema'), lessThan(top('Osservabilità')));
      expect(top('Osservabilità'), lessThan(top('GUIDA')));
    });

    testWidgets('nessuna icona ripetuta fra le testate', (tester) async {
      await pumpTall(tester);

      final icons = [
        for (final s in tester.widgetList<CollapsibleSection>(
          find.byType(CollapsibleSection),
        ))
          s.icon,
      ];
      expect(icons, hasLength(2));
      expect(icons.toSet().length, icons.length);
    });
  });

  // «Registro del motore» anche qui, in fondo alla diagnostica: la stessa
  // riga della scheda Motore, con la stessa condizione (DS4 o Qwen e il loro
  // script). Senza, non lascia niente.
  group('DIAGNOSTICA: il registro del motore', () {
    final row = find.byKey(const ValueKey('engine.logLink'));

    /// DS4 con il suo script: nessun ds4ctl, binario o log veri. [log] è
    /// quello che risponde `ds4ctl log`; [replaced] il binario sovrascritto
    /// col server acceso.
    Future<void> pumpEngine(
      WidgetTester tester,
      String preset, {
      String log = '',
      bool replaced = false,
    }) async {
      _tall(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            extendedSettingsProvider.overrideWith(
              (ref) =>
                  _FixedSettings(ExtendedAppSettings(aiBackendPreset: preset)),
            ),
            linuxAutostartControllerProvider.overrideWith(
              (ref) => _FixedAutostartController(null),
            ),
            ds4ControlServiceProvider.overrideWithValue(
              Ds4ControlService(
                runner: _LogRunner(log),
                home: '/home/tester',
                isLinux: true,
                pathExists: (p) => p.endsWith('/ds4ctl'),
              ),
            ),
            ds4ControlAvailableProvider.overrideWithValue(true),
            ds4BinaryInfoProvider.overrideWithValue(
              Ds4BinaryInfo(
                path: '/home/tester/ai/ds4/ds4-server',
                exists: true,
                sizeBytes: 9345008,
                modified: DateTime(2026, 11, 13, 2, 38),
                running: true,
                runningReplaced: replaced,
              ),
            ),
            backendLiveStatusProvider.overrideWith(
              (ref) async => BackendLiveStatus.online,
            ),
            ..._diagnostics,
          ],
          child: const MaterialApp(home: Scaffold(body: SystemTab())),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    // Come nella scheda Motore: chi cerca un guasto in Diagnostica vede il
    // binario sostituito e gli errori del log senza aprire la pagina.
    testWidgets('dice il binario sostituito e gli errori nel log', (
      tester,
    ) async {
      await pumpEngine(
        tester,
        'ds4',
        log:
            'srv  main: server is listening\n'
            'ggml_cuda: out of memory allocating 2048 MB\n',
        replaced: true,
      );

      expect(row, findsOneWidget);
      expect(
        find.byKey(const ValueKey('engine.logLink.replaced')),
        findsOneWidget,
      );
      expect(
        tester.widget<SettingsLinkRow>(row).summary,
        startsWith('DS4 acceso · 1 errore'),
      );
    });

    testWidgets('con DS4 e ds4ctl c\'è, dopo «Osservabilità» e prima della '
        'guida', (tester) async {
      await pumpEngine(tester, 'ds4');

      expect(row, findsOneWidget);
      expect(tester.widget<SettingsLinkRow>(row).title, 'Registro del motore');
      expect(tester.widget<SettingsLinkRow>(row).summary, 'DS4 acceso');
      final observability = find.byKey(const ValueKey('Osservabilità'));
      expect(
        tester.getTopLeft(row).dy,
        greaterThan(tester.getBottomLeft(observability).dy),
      );
      expect(
        tester.getBottomLeft(row).dy,
        lessThan(tester.getTopLeft(find.text('GUIDA')).dy),
      );
    });

    testWidgets('con Ollama non c\'è', (tester) async {
      await pumpEngine(tester, 'ollama');

      expect(row, findsNothing);
      expect(find.text('Registro del motore'), findsNothing);
    });
  });

  // Il vault Obsidian stava in fondo a Generali; ora è in Strumenti, con
  // gli altri posti dove finisce il lavoro dell'assistente.
  testWidgets('il vault Obsidian non è più qui', (tester) async {
    _tall(tester);
    await pump(tester, linuxAutostartEnabled: false);

    expect(find.byType(VaultSettingsSection), findsNothing);
    expect(find.text('VAULT OBSIDIAN'), findsNothing);
  });

  /// La scheda con [seed], sul sistema [os], in [body] (la scheda da sola,
  /// se null). Restituisce il controller, per leggere cosa scrive.
  Future<_FixedSettings> pumpSeeded(
    WidgetTester tester, {
    ExtendedAppSettings seed = const ExtendedAppSettings(),
    HostOs os = HostOs.linux,
    Widget? body,
  }) async {
    late _FixedSettings controller;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => controller = _FixedSettings(seed),
          ),
          linuxAutostartControllerProvider.overrideWith(
            (ref) => _FixedAutostartController(null),
          ),
          hostOsProvider.overrideWithValue(os),
          ..._diagnostics,
        ],
        child: MaterialApp(home: Scaffold(body: body ?? const SystemTab())),
      ),
    );
    await tester.pump();
    return controller;
  }

  // I cinque gruppi della spec (2026-11-19 settings-ia, «Sistema») e, dal
  // 2026-11-30, LINGUA; dal 2026-12-03 INFORMAZIONI SULL'APP in fondo; dal 2026-12-07
  // ESTENSIONI dopo AVVIO (solo Linux).
  testWidgets('i gruppi nell\'ordine della spec, con le loro righe', (
    tester,
  ) async {
    _tall(tester);
    await pumpSeeded(tester);

    final headers = tester
        .widgetList<SettingsGroupHeader>(find.byType(SettingsGroupHeader))
        .toList();
    expect(
      [for (final h in headers) (h.label, h.description, h.key)],
      [
        (
          'ASPETTO',
          'Come appare e quanto si muove.',
          const ValueKey('settings.system.group.appearance'),
        ),
        (
          'ACCESSIBILITÀ',
          'Testo più grande o più marcato, e meno movimento sullo schermo.',
          const ValueKey('settings.system.group.accessibility'),
        ),
        (
          'NOTIFICHE',
          'Gli avvisi del desktop.',
          const ValueKey('settings.system.group.notifications'),
        ),
        (
          'AVVIO',
          'Cosa succede quando accendi il computer.',
          const ValueKey('settings.system.group.startup'),
        ),
        (
          'ESTENSIONI',
          'Quello che BrainiacPlus aggiunge al desktop, intorno alla sua finestra.',
          const ValueKey('settings.system.group.extensions'),
        ),
        (
          'DIAGNOSTICA',
          'Cosa c\'è sotto, per capire un problema.',
          const ValueKey('settings.system.group.diagnostics'),
        ),
        (
          'GUIDA',
          'Rivedere il tour dei primi passi.',
          const ValueKey('settings.system.group.guide'),
        ),
        (
          'LINGUA',
          'In che lingua parla l\'interfaccia.',
          const ValueKey('settings.system.group.language'),
        ),
        (
          'AGGIORNAMENTI',
          'Da dove arrivano le versioni nuove.',
          const ValueKey('settings.system.group.updates'),
        ),
        (
          "INFORMAZIONI SULL'APP",
          'Versione, sistema e dove trovarci.',
          const ValueKey('settings.system.group.about'),
        ),
      ],
    );

    // Ogni riga sotto il suo gruppo, e sopra il gruppo dopo.
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    final order = [
      'ASPETTO',
      'Risparmio energia',
      'ACCESSIBILITÀ',
      'Dimensione del testo',
      'Riduci animazioni',
      'Testo in grassetto',
      'NOTIFICHE',
      'Notifiche di sistema',
      'AVVIO',
      'Avvia con il computer',
      'DIAGNOSTICA',
      'Il tuo sistema',
      'Osservabilità',
      'GUIDA',
      'Rivedi la configurazione iniziale',
      'LINGUA',
      'Italiano',
      'AGGIORNAMENTI',
      'Stabile',
      'Beta',
    ];
    for (var i = 1; i < order.length; i++) {
      expect(
        top(order[i]),
        greaterThan(top(order[i - 1])),
        reason: '«${order[i]}» dopo «${order[i - 1]}»',
      );
    }

    await tester.scrollUntilVisible(find.text("INFORMAZIONI SULL'APP"), 200);
    expect(top("INFORMAZIONI SULL'APP"), greaterThan(top('Italiano')));
    // The extensions card grew (the Core's two switches): the version can
    // sit just below the fold.
    await tester.scrollUntilVisible(find.text('v$kAppVersion · beta'), 200);
    expect(find.text('v$kAppVersion · beta'), findsOneWidget);
  });

  // Le due scelte nuove valgono per tutta l'app e restano nelle preferenze
  // (accessibility_prefs.dart); qui che le righe le scrivano.
  testWidgets('ACCESSIBILITÀ: riduci animazioni e grassetto si salvano', (
    tester,
  ) async {
    _tall(tester);
    SharedPreferences.setMockInitialValues({});
    await pumpSeeded(tester);

    await tester.tap(find.text('Riduci animazioni'));
    await tester.pump();
    await tester.tap(find.text('Testo in grassetto'));
    await tester.pump();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(kReduceMotionPrefKey), isTrue);
    expect(prefs.getBool(kBoldTextPrefKey), isTrue);
    expect(
      find.byKey(const ValueKey('settings.system.textSize')),
      findsOneWidget,
    );
  });

  for (final os in [HostOs.macos, HostOs.windows]) {
    testWidgets('${os.name}: il Core si accende e si spegne, senza niente da '
        'installare', (tester) async {
      _tall(tester);
      await pumpSeeded(tester, os: os);
      final card = find.byKey(const ValueKey('settings.extensions.core'));
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.byType(Switch)),
        findsOneWidget,
      );
    });
  }

  // L'avvio automatico esiste solo su Linux: altrove il gruppo non c'è, e
  // gli altri restano nel loro ordine.
  for (final os in [HostOs.macos, HostOs.windows, HostOs.other]) {
    testWidgets('${os.name}: niente AVVIO', (tester) async {
      _tall(tester);
      await pumpSeeded(tester, os: os);

      expect(find.text('AVVIO'), findsNothing);
      expect(find.text('Avvia con il computer'), findsNothing);
      expect(
        [
          for (final h in tester.widgetList<SettingsGroupHeader>(
            find.byType(SettingsGroupHeader),
          ))
            h.label,
        ],
        [
          'ASPETTO',
          'ACCESSIBILITÀ',
          'NOTIFICHE',
          // La finestra del Core: su macOS e Windows c'è, altrove no.
          if (os != HostOs.other) 'ESTENSIONI',
          'DIAGNOSTICA',
          'GUIDA',
          'LINGUA',
          'AGGIORNAMENTI',
          "INFORMAZIONI SULL'APP",
        ],
      );
    });
  }

  group('ASPETTO: il risparmio energia', () {
    const powerSave = ValueKey('settings.system.powerSave');

    Switch switchOf(WidgetTester tester, Finder row) => tester.widget<Switch>(
      find.descendant(of: row, matching: find.byType(Switch)),
    );

    testWidgets('una riga come le altre, che dice cosa fa', (tester) async {
      await pumpSeeded(tester);

      final row = tester.widget<SettingsSwitchRow>(find.byKey(powerSave));
      expect(row.title, 'Risparmio energia');
      expect(
        row.subtitle,
        'Il Core smette di respirare e di illuminarsi e l\'app si muove '
        'meno: circa 3 punti di processore in meno. È lo stesso interruttore '
        'della plancia.',
      );
      expect(row.icon, AppIcons.powerSave);
      expect(row.value, isFalse);
    });

    // La stessa scrittura della riga in plancia: lo stato di adesso con il
    // solo powerSaveEnabled cambiato, il resto com'era.
    testWidgets('scrive powerSaveEnabled come la plancia, e nient\'altro', (
      tester,
    ) async {
      const seed = ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.assisted,
        notificationsEnabled: false,
        linuxAutostartEnabled: false,
      );
      final controller = await pumpSeeded(tester, seed: seed);

      await tester.tap(find.text('Risparmio energia'));
      await tester.pump();
      expect(controller.state.powerSaveEnabled, isTrue);
      expect(
        controller.state.copyWith(powerSaveEnabled: false).toJson(),
        seed.toJson(),
      );
      expect(switchOf(tester, find.byKey(powerSave)).value, isTrue);

      await tester.tap(find.text('Risparmio energia'));
      await tester.pump();
      expect(controller.state.powerSaveEnabled, isFalse);
      expect(controller.state.toJson(), seed.toJson());
    });

    testWidgets('segue un cambio fatto altrove', (tester) async {
      final controller = await pumpSeeded(tester);
      expect(switchOf(tester, find.byKey(powerSave)).value, isFalse);

      await controller.setSettings(
        controller.state.copyWith(powerSaveEnabled: true),
      );
      await tester.pump();
      expect(switchOf(tester, find.byKey(powerSave)).value, isTrue);
    });

    // La riga della plancia (sotto l'autonomia) e questa sono lo stesso
    // interruttore: cambiato da una parte, l'altra lo segue, nei due versi.
    testWidgets('la riga della plancia e quella di Sistema restano allineate '
        'nei due versi', (tester) async {
      final controller = await pumpSeeded(
        tester,
        body: const Column(
          children: [
            Expanded(child: SystemTab()),
            AutonomyDial(),
          ],
        ),
      );
      final dial = find.descendant(
        of: find.byType(AutonomyDial),
        matching: find.byType(Switch),
      );
      expect(switchOf(tester, find.byKey(powerSave)).value, isFalse);
      expect(tester.widget<Switch>(dial).value, isFalse);

      // Da Sistema alla plancia.
      await tester.tap(find.byKey(powerSave));
      await tester.pump();
      expect(controller.state.powerSaveEnabled, isTrue);
      expect(tester.widget<Switch>(dial).value, isTrue);
      expect(
        find.text('Risparmio energia: il Core non respira, niente aloni.'),
        findsOneWidget,
      );

      // Dalla plancia a Sistema.
      await tester.tap(dial);
      await tester.pump();
      expect(controller.state.powerSaveEnabled, isFalse);
      expect(switchOf(tester, find.byKey(powerSave)).value, isFalse);
      expect(find.textContaining('Il Core respira e si illumina'), findsOne);
    });
  });
}
