import 'dart:async';
import 'dart:convert';

import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/features/ai_assistant/mcp/mcp_server_config.dart';
import 'package:brainiac_plus/features/craft_apps/craft_apps_screen.dart';
import 'package:brainiac_plus/features/craft_apps/craft_colors.dart';
import 'package:brainiac_plus/features/craft_apps/craft_mcp.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite.dart';
import 'package:brainiac_plus/features/craft_apps/craft_window_link.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_agent_switch.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_provider.dart';
import 'package:brainiac_plus/features/craft_apps/craft_suite_service.dart';
import 'package:brainiac_plus/features/craft_apps/widgets/craft_app_card.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/find_tooltip.dart';

/// Il servizio vero lancia `flatpak list` su questa macchina: qui si
/// decide cosa risulta installato e come va un avvio.
class _FakeCraftService extends CraftSuiteService {
  _FakeCraftService({
    this.installs = const {},
    this.reason,
    this.launchResult = const CraftLaunchResult.ok('Aperta'),
    this.listError,
  });

  final Map<String, CraftInstall> installs;
  final String? reason;
  final CraftLaunchResult launchResult;
  CraftSuiteException? listError;
  int installedCalls = 0;
  final launched = <CraftApp>[];

  /// Quando c'è, installed() aspetta lei: una lettura ancora in volo.
  Completer<Map<String, CraftInstall>>? listGate;

  /// Quando c'è, launch() aspetta lei: un avvio ancora in volo.
  Completer<CraftLaunchResult>? launchGate;

  @override
  String? get unavailableReason => reason;

  @override
  Future<Map<String, CraftInstall>> installed() async {
    installedCalls++;
    final gate = listGate;
    if (gate != null) return gate.future;
    if (listError != null) throw listError!;
    return installs;
  }

  @override
  Future<CraftLaunchResult> launch(
    CraftApp app, {
    String? file,
    List<String> files = const [],
    Map<String, CraftInstall>? installed,
  }) async {
    launched.add(app);
    final gate = launchGate;
    if (gate != null) return gate.future;
    return launchResult;
  }
}

/// Un disco che non accetta scritture: le letture passano dal mock.
class _ReadOnlyStorage extends ExtendedSettingsStorage {
  @override
  Future<void> save(ExtendedAppSettings settings) async =>
      throw Exception('disco pieno');
}

const _photo = {
  'photocraft': CraftInstall(version: '0.8.2', installation: 'user'),
};

/// Le impostazioni sul «disco» del mock: le legge il controller vero.
void _seedSettings(ExtendedAppSettings settings) =>
    SharedPreferences.setMockInitialValues({
      'extended_app_settings': jsonEncode(settings.toJson()),
    });

void main() {
  group('la pagina', () {
    // L'interruttore dell'agente legge le impostazioni: senza il mock
    // SharedPreferences non ha un canale nei test.
    setUp(() => SharedPreferences.setMockInitialValues({}));

    Future<void> pump(
      WidgetTester tester,
      _FakeCraftService service, {
      List<Override> overrides = const [],
    }) async {
      // Alta: il pannello del Launcher e le due sezioni stanno tutte nel
      // primo frame, senza scorrere.
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            craftSuiteServiceProvider.overrideWithValue(service),
            ...overrides,
          ],
          child: const MaterialApp(home: CraftAppsScreen()),
        ),
      );
      // Il primo frame chiede l'elenco; il secondo lo mostra.
      await tester.pumpAndSettle();
    }

    Finder card(String id) => find.byKey(ValueKey('craft-card-$id'));

    OutlinedButton openButton(WidgetTester tester, String id) =>
        tester.widget<OutlinedButton>(find.byKey(ValueKey('craft-open-$id')));

    testWidgets('una scheda per ognuna delle dodici app; il Launcher è il '
        'pannello in alto, non una scheda', (tester) async {
      await pump(tester, _FakeCraftService());

      expect(find.text('App creative'), findsOneWidget);
      for (final app in craftSuite) {
        expect(card(app.id), findsOneWidget, reason: app.id);
        expect(
          find.descendant(of: card(app.id), matching: find.text(app.name)),
          findsOneWidget,
          reason: app.id,
        );
      }
      expect(card(craftLauncher.id), findsNothing);
      final panel = tester.getTopLeft(
        find.byKey(const ValueKey('craft-launcher-panel')),
      );
      for (final app in craftSuite) {
        expect(tester.getTopLeft(card(app.id)).dy, greaterThan(panel.dy));
      }
    });

    testWidgets('installate prima, poi quelle da installare', (tester) async {
      await pump(tester, _FakeCraftService(installs: _photo));

      expect(find.text('INSTALLATE'), findsOneWidget);
      expect(find.text('DA INSTALLARE'), findsOneWidget);
      expect(
        tester.getTopLeft(card('photocraft')).dy,
        lessThan(tester.getTopLeft(card('vectorcraft')).dy),
      );
    });

    testWidgets('l\'introduzione dice che si installano col Launcher e '
        'compaiono qui da sole', (tester) async {
      await pump(tester, _FakeCraftService());

      expect(
        find.textContaining(
          'Si installano e si aggiornano con l\'ArtCraft Launcher: quello '
          'che installa lì compare qui da solo.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('installata: la versione e «Apri» acceso', (tester) async {
      await pump(tester, _FakeCraftService(installs: _photo));

      expect(
        find.descendant(of: card('photocraft'), matching: find.text('v0.8.2')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('photocraft'),
          matching: find.text('non installata'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: card('photocraft'), matching: find.text('Apri')),
        findsOneWidget,
      );
      expect(openButton(tester, 'photocraft').onPressed, isNotNull);
    });

    testWidgets('non installata: lo dice, e «Apri» è spento col motivo '
        'scritto sotto, invece di un grigio che sembra un guasto', (
      tester,
    ) async {
      await pump(tester, _FakeCraftService(installs: _photo));

      expect(
        find.descendant(
          of: card('gridcraft'),
          matching: find.text('non installata'),
        ),
        findsOneWidget,
      );
      expect(openButton(tester, 'gridcraft').onPressed, isNull);
      expect(
        find.descendant(
          of: card('gridcraft'),
          matching: find.text('Si installa dall\'ArtCraft Launcher.'),
        ),
        findsOneWidget,
      );
      // Senza Launcher la scheda porta a installarlo.
      expect(
        find.byKey(const ValueKey('craft-launcher-for-gridcraft')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('craft-launcher-install')),
        findsOneWidget,
      );
    });

    testWidgets('«Apri» avvia quell\'app; un avvio fallito lo dice in una '
        'SnackBar col motivo', (tester) async {
      final service = _FakeCraftService(
        installs: _photo,
        launchResult: const CraftLaunchResult.failed(
          'Avvio non riuscito: flatpak è uscito con 1',
        ),
      );
      await pump(tester, service);

      await tester.tap(find.byKey(const ValueKey('craft-open-photocraft')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 750));

      expect(service.launched.map((a) => a.id), ['photocraft']);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.text('Avvio non riuscito: flatpak è uscito con 1'),
        findsOneWidget,
      );
    });

    testWidgets('un avvio riuscito non apre una SnackBar: la finestra '
        'dell\'app è già la risposta', (tester) async {
      final service = _FakeCraftService(installs: _photo);
      await pump(tester, service);

      await tester.tap(find.byKey(const ValueKey('craft-open-photocraft')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 750));

      expect(service.launched, hasLength(1));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('servizio non disponibile: il motivo detto una volta in '
        'alto, e nessuna scheda si può aprire', (tester) async {
      const reason = 'Le app creative sono Flatpak: qui non c\'è flatpak.';
      await pump(tester, _FakeCraftService(installs: _photo, reason: reason));

      expect(find.text(reason), findsOneWidget);
      // Né il Launcher, che qui non si potrebbe installare.
      expect(find.byKey(const ValueKey('craft-launcher-panel')), findsNothing);
      expect(openButton(tester, 'photocraft').onPressed, isNull);
      expect(
        find.descendant(
          of: card('photocraft'),
          matching: find.text('Non avviabile: vedi l\'avviso in alto.'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('l\'elenco che non si legge è un errore visibile, e le '
        'schede non fingono di sapere: «stato sconosciuto», nessuna «non '
        'installata», e «Apri» resta acceso perché il servizio dà il rifiuto '
        'vero', (tester) async {
      final service = _FakeCraftService(
        listError: const CraftSuiteException('flatpak list non riuscito'),
        launchResult: const CraftLaunchResult.failed(
          'Non so se PhotoCraft è installata: flatpak list non riuscito',
        ),
      );
      await pump(tester, service);

      expect(find.textContaining('flatpak list non riuscito'), findsOneWidget);
      // Elenco ignoto, non elenco vuoto: dire «non installata» o «si installa
      // dal Launcher» sarebbe un'affermazione che nessuno ha verificato.
      expect(find.text('non installata'), findsNothing);
      expect(find.text('Si installa dall\'ArtCraft Launcher.'), findsNothing);
      expect(find.text('stato sconosciuto'), findsNWidgets(12));
      // Nessun invito a installare un'app che potrebbe esserci già.
      expect(
        find.byKey(const ValueKey('craft-launcher-for-gridcraft')),
        findsNothing,
      );
      for (final app in craftSuite) {
        expect(openButton(tester, app.id).onPressed, isNotNull, reason: app.id);
      }

      await tester.tap(find.byKey(const ValueKey('craft-open-photocraft')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 750));

      expect(service.launched.map((a) => a.id), ['photocraft']);
      expect(
        find.text(
          'Non so se PhotoCraft è installata: flatpak list non riuscito',
        ),
        findsOneWidget,
      );
    });

    testWidgets('un errore dopo un elenco buono non cancella quello che si '
        'sapeva: le schede restano come erano, sotto l\'avviso rosso', (
      tester,
    ) async {
      final service = _FakeCraftService(installs: _photo);
      await pump(tester, service);

      service.listError = const CraftSuiteException(
        'flatpak list non riuscito',
      );
      await tester.tap(findTooltip('Ricontrolla'));
      await tester.pumpAndSettle();

      expect(find.textContaining('flatpak list non riuscito'), findsOneWidget);
      expect(find.text('stato sconosciuto'), findsNothing);
      expect(
        find.descendant(of: card('photocraft'), matching: find.text('v0.8.2')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: card('gridcraft'),
          matching: find.text('non installata'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('legge le app installate all\'apertura, con «Ricontrolla» e '
        'tornando alla finestra', (tester) async {
      final service = _FakeCraftService(installs: _photo);
      await pump(tester, service);
      expect(service.installedCalls, 1);

      await tester.tap(findTooltip('Ricontrolla'));
      await tester.pumpAndSettle();
      expect(service.installedCalls, 2);

      // Un'app installata dal Launcher mentre la pagina era aperta.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(service.installedCalls, 3);
    });

    testWidgets('«Apri» si spegne finché quell\'avvio è in volo: un secondo '
        'clic non apre una seconda finestra', (tester) async {
      final service = _FakeCraftService(
        installs: {
          ..._photo,
          'gridcraft': const CraftInstall(
            version: '0.5.0',
            installation: 'user',
          ),
        },
      )..launchGate = Completer<CraftLaunchResult>();
      await pump(tester, service);

      await tester.tap(find.byKey(const ValueKey('craft-open-photocraft')));
      await tester.pump();
      expect(openButton(tester, 'photocraft').onPressed, isNull);
      // Solo quell'app: le altre si aprono ancora.
      expect(openButton(tester, 'gridcraft').onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('craft-open-photocraft')));
      await tester.pump();
      expect(service.launched.map((a) => a.id), ['photocraft']);

      service.launchGate!.complete(const CraftLaunchResult.ok('Aperta'));
      await tester.pumpAndSettle();
      expect(openButton(tester, 'photocraft').onPressed, isNotNull);
      expect(service.launched, hasLength(1));
    });

    testWidgets('tornando alla finestra non rilegge se una lettura è già in '
        'volo, come «Ricontrolla» spento', (tester) async {
      final service = _FakeCraftService(installs: _photo)
        ..listGate = Completer<Map<String, CraftInstall>>();
      await pump(tester, service);
      expect(service.installedCalls, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(service.installedCalls, 1);

      service.listGate!.complete(_photo);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: card('photocraft'), matching: find.text('v0.8.2')),
        findsOneWidget,
      );
    });

    testWidgets('Esc torna indietro', (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            craftSuiteServiceProvider.overrideWithValue(_FakeCraftService()),
          ],
          child: MaterialApp(navigatorKey: navKey, home: const Text('below')),
        ),
      );
      navKey.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const CraftAppsScreen()),
      );
      await tester.pumpAndSettle();
      expect(find.text('App creative'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text('below'), findsOneWidget);
      expect(find.text('App creative'), findsNothing);
    });

    Finder agentSwitch(String id) => find.byKey(ValueKey('craft-agent-$id'));

    List<McpServerConfig> servers(WidgetTester tester) =>
        ProviderScope.containerOf(
          tester.element(find.byType(CraftAppsScreen)),
        ).read(extendedSettingsProvider).mcpServers;

    testWidgets('an app whose window is closed to agents asks the person, '
        'and writes only on «Permetti»', (tester) async {
      String? folder = '/work/projects';
      final written = <(String, String?)>[];
      Object? refusal = const CraftAppOpen();
      await pump(
        tester,
        _FakeCraftService(installs: _photo),
        overrides: [
          craftWindowAccessProvider.overrideWith(
            (ref, id) async => CraftWindowAccess(
              folder: '/work/projects',
              allowed: folder == null,
            ),
          ),
          letAgentsUseWindowProvider.overrideWithValue((server, at) async {
            if (refusal != null) throw refusal;
            written.add((server.name, at));
            folder = at == null ? '/work/projects' : null;
          }),
        ],
      );
      await tester.tap(agentSwitch('photocraft'));
      await tester.pumpAndSettle();
      final hint = find.byKey(const ValueKey('craft-window-photocraft'));
      Future<void> answer(Finder button) async {
        await tester.tap(hint);
        await tester.pumpAndSettle();
        expect(find.textContaining('/work/projects'), findsOneWidget);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      final allow = find.byKey(const ValueKey('craft-window-allow'));
      await answer(find.byKey(const ValueKey('craft-window-keep')));
      expect(find.byType(SnackBar), findsNothing);
      await answer(allow);
      expect(
        find.text('Chiudi prima PhotoCraft, poi riprova.'),
        findsOneWidget,
      );
      expect(written, isEmpty);

      refusal = null;
      await answer(allow);
      expect(written, [('photocraft', '/work/projects')]);

      // The eye is open now, and closes with the same button.
      expect(find.textContaining('non vedi'), findsNothing);
      await answer(allow);
      expect(written.last, ('photocraft', null));
    });

    testWidgets('«Usa con l\'agente» solo sulle app installate: acceso '
        'aggiunge il server della suite, spento lo toglie', (tester) async {
      await pump(tester, _FakeCraftService(installs: _photo));

      expect(agentSwitch('photocraft'), findsOneWidget);
      expect(
        find.descendant(
          of: card('photocraft'),
          matching: find.text('Usa con l\'agente'),
        ),
        findsOneWidget,
      );
      expect(agentSwitch('gridcraft'), findsNothing);
      expect(agentSwitch(craftLauncher.id), findsNothing);
      expect(tester.widget<Switch>(agentSwitch('photocraft')).value, isFalse);

      await tester.tap(agentSwitch('photocraft'));
      await tester.pumpAndSettle();

      expect(enabledCraftIds(servers(tester)), {'photocraft'});
      expect(servers(tester).single.trusted, isFalse);
      expect(tester.widget<Switch>(agentSwitch('photocraft')).value, isTrue);
      expect(find.byType(SnackBar), findsNothing);

      await tester.tap(agentSwitch('photocraft'));
      await tester.pumpAndSettle();

      expect(servers(tester), isEmpty);
      expect(tester.widget<Switch>(agentSwitch('photocraft')).value, isFalse);
    });

    // La pagina dei server non rinomina: la SnackBar diceva «rinominalo», e
    // non si poteva. Dice cosa si può fare lì: toglierlo e aggiungerlo di
    // nuovo con un altro nome.
    testWidgets('un server dell\'utente con lo stesso nome: la SnackBar dice '
        'dove toglierlo e come riaverlo, e niente cambia', (tester) async {
      const mine = McpServerConfig(
        name: 'photocraft',
        command: 'npx',
        args: ['photo-mcp'],
      );
      _seedSettings(const ExtendedAppSettings(mcpServers: [mine]));
      await pump(tester, _FakeCraftService(installs: _photo));

      await tester.tap(agentSwitch('photocraft'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Esiste già un server MCP «photocraft» che non è della suite: '
          'toglilo in $kSettingsMcpServers e, se ti serve, aggiungilo di '
          'nuovo con un altro nome.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('rinominalo'), findsNothing);
      expect(servers(tester), [mine]);
      expect(tester.widget<Switch>(agentSwitch('photocraft')).value, isFalse);
    });

    // Il salvataggio che falliva diventava un errore asincrono non gestito:
    // l'utente non vedeva niente, e l'interruttore restava acceso.
    testWidgets('un salvataggio che fallisce lo dice in una SnackBar col '
        'motivo, e l\'interruttore torna usabile', (tester) async {
      await pump(
        tester,
        _FakeCraftService(installs: _photo),
        overrides: [
          extendedSettingsStorageProvider.overrideWithValue(_ReadOnlyStorage()),
        ],
      );

      await tester.tap(agentSwitch('photocraft'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        find.textContaining(
          'Non sono riuscito a salvare «Usa con l\'agente» '
          'per PhotoCraft',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('disco pieno'), findsOneWidget);
      expect(
        tester.widget<Switch>(agentSwitch('photocraft')).onChanged,
        isNotNull,
      );
    });

    testWidgets('un\'app tolta col server ancora acceso: l\'interruttore '
        'resta, acceso, per spegnerlo da qui', (tester) async {
      _seedSettings(
        ExtendedAppSettings(
          mcpServers: [
            craftMcpServer(craftAppById('gridcraft')!, const ['/w']),
          ],
        ),
      );
      await pump(tester, _FakeCraftService(installs: _photo));

      expect(tester.widget<Switch>(agentSwitch('gridcraft')).value, isTrue);

      await tester.tap(agentSwitch('gridcraft'));
      await tester.pumpAndSettle();

      expect(servers(tester), isEmpty);
      expect(agentSwitch('gridcraft'), findsNothing);
    });

    testWidgets('sotto la griglia, la nota sul costo degli strumenti e su '
        'dove si decide la fiducia', (tester) async {
      await pump(tester, _FakeCraftService(installs: _photo));

      expect(
        find.text(
          'Ogni app accesa aggiunge i suoi strumenti a ogni richiesta '
          'dell\'agente: accendi solo quelle che usi. La fiducia si decide '
          'in $kSettingsMcpServers.',
        ),
        findsOneWidget,
      );
    });
  });

  group('la scheda', () {
    Future<void> pumpCard(WidgetTester tester, CraftAppCard card) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(child: SizedBox(width: 280, child: card)),
            ),
          ),
        );

    testWidgets('lo spazio «extra» mostra i controlli che gli si passano: '
        'è lì che si aggiungono l\'agente e gli aggiornamenti', (tester) async {
      await pumpCard(
        tester,
        CraftAppCard(
          app: craftSuite.first,
          install: _photo['photocraft'],
          onOpen: () {},
          extra: const [Text('Usa con l\'agente'), Text('Aggiorna')],
        ),
      );

      expect(find.text('Usa con l\'agente'), findsOneWidget);
      expect(find.text('Aggiorna'), findsOneWidget);
    });

    testWidgets('«Apri» chiama onOpen', (tester) async {
      var opened = 0;
      await pumpCard(
        tester,
        CraftAppCard(
          app: craftSuite.first,
          install: _photo['photocraft'],
          onOpen: () => opened++,
        ),
      );

      await tester.tap(find.text('Apri'));
      expect(opened, 1);
    });

    testWidgets('il motivo sta sotto il bottone solo quando c\'è', (
      tester,
    ) async {
      await pumpCard(tester, CraftAppCard(app: craftSuite.last));
      expect(find.text('non installata'), findsOneWidget);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(ValueKey('craft-open-${craftSuite.last.id}')),
            )
            .onPressed,
        isNull,
      );

      await pumpCard(
        tester,
        CraftAppCard(app: craftSuite.last, disabledReason: 'Motivo di prova'),
      );
      expect(find.text('Motivo di prova'), findsOneWidget);
    });

    testWidgets('stato sconosciuto: lo dice al posto di «non installata»', (
      tester,
    ) async {
      await pumpCard(
        tester,
        CraftAppCard(app: craftSuite.last, statusUnknown: true, onOpen: () {}),
      );

      expect(find.text('stato sconosciuto'), findsOneWidget);
      expect(find.text('non installata'), findsNothing);
    });

    for (final theme in {
      'scuro': AppTheme.darkTheme,
      'chiaro': AppTheme.lightTheme,
    }.entries) {
      testWidgets('«Apri» spento resta leggibile sul fondo scuro della '
          'pagina, anche col tema ${theme.key}: etichetta e icona bianche '
          'a 0.55, non il grigio al 38% del tema', (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: theme.value,
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 280,
                  child: CraftAppCard(app: craftSuite.last),
                ),
              ),
            ),
          ),
        );

        final label = DefaultTextStyle.of(
          tester.element(find.text('Apri')),
        ).style.color!;
        final icon = IconTheme.of(
          tester.element(find.byIcon(Icons.open_in_new)),
        ).color!;
        for (final color in [label, icon]) {
          expect(color.r, 1.0);
          expect(color.g, 1.0);
          expect(color.b, 1.0);
          expect(color.a, closeTo(0.55, 0.005));
        }
      });
    }

    testWidgets('ogni app della suite dipinge la sua tessera col suo colore: '
        'nessuna ricade sull\'accento di riserva, un id rinominato se ne '
        'accorge', (tester) async {
      for (final app in craftSuite) {
        await pumpCard(tester, CraftAppCard(app: app));
        final colour = craftAppColor(app);
        expect(
          find.descendant(
            of: find.byKey(ValueKey('craft-card-${app.id}')),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).color == colour,
            ),
          ),
          findsOneWidget,
          reason: '${app.id} ha la tessera nel colore dell\'app',
        );
      }
    });

    testWidgets('una versione vuota non diventa una «v» da sola', (
      tester,
    ) async {
      await pumpCard(
        tester,
        CraftAppCard(
          app: craftSuite.first,
          install: const CraftInstall(version: '', installation: 'user'),
          onOpen: () {},
        ),
      );

      expect(find.text('installata'), findsOneWidget);
      expect(find.text('v'), findsNothing);
    });
  });
}
