import 'package:brainiac_plus/core/config/feature_flags.dart';
import 'package:brainiac_plus/core/layout/breakpoints.dart';
import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/device_pairing.dart' as pairing;
import 'package:brainiac_plus/core/services/network_audio_source.dart';
import 'package:brainiac_plus/core/services/pairing_link.dart';
import 'package:brainiac_plus/core/services/tailnet_status.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/devices/providers/ios_toolchain_provider.dart';
import 'package:brainiac_plus/features/devices/widgets/linked_devices_panel.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/screens/tabs/devices_tab.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/pairing_qr.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_action.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_card.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_group_header.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_section_label.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_spacing.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_status_line.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_radio.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/device_link/tls_support.dart';
import '../../support/find_tooltip.dart';

// La scheda Telefoni: il blocco «I telefoni come microfono» che stava nella
// Voce (collegare un telefono, la sorgente dell'orecchio, lo stato della
// porta audio), con le stesse frasi e lo stesso comportamento. Le prove
// sono quelle che stavano in voice_tab_test.dart, sulla scheda dove il
// blocco sta ora.

/// Cosa costa accendere l'orecchio da «Solo su richiesta». Con le
/// automazioni accese la frase nomina anche loro: da «Assistito» in su le
/// pianificate partono da sole.
const _earJump = kAutomationsEnabled
    ? 'Accenderlo alza l\'autonomia da «Solo su richiesta» a «Proattivo», '
          'che lascia partire da sole anche le automazioni pianificate.'
    : 'Accenderlo alza l\'autonomia da «Solo su richiesta» a «Proattivo».';

/// Seeds the settings state without touching real storage.
class _SeedSettings extends ExtendedSettingsController {
  _SeedSettings(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

/// La porta del telefono aperta, senza socket veri.
class _OpenPort extends NetworkAudioSource {
  _OpenPort()
    : super(
        server: DeviceLinkServer(
          bindAddresses: const [],
          devices: () => const [],
          invite: () => null,
          onPaired: (_) async {},
          desktopName: 'test',
        ),
      );

  @override
  bool get isOpen => true;

  @override
  int? get boundPort => 9465;

  @override
  List<String> get boundAddresses => const ['192.168.0.103', '127.0.0.1'];
}

/// L'orecchio acceso che ascolta da [port].
class _ListeningOn extends AmbientListeningController {
  _ListeningOn(super.ref, this.port) {
    state = AmbientState.listening;
  }

  final NetworkAudioSource port;

  @override
  NetworkAudioSource get activeSource => port;
}

Future<void> _pump(
  WidgetTester tester, {
  ExtendedAppSettings? settings,
  String? phoneClient,
  NetworkAudioSource? openPort,
}) async {
  // La card è lunga, col foglio e i telefoni collegati: su una superficie
  // di test 800x600 la sua parte bassa non verrebbe costruita.
  tester.view.physicalSize = const Size(1200, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        if (settings != null)
          extendedSettingsProvider.overrideWith(
            (ref) => _SeedSettings(settings),
          ),
        if (openPort != null)
          ambientListeningProvider.overrideWith(
            (ref) => _ListeningOn(ref, openPort),
          ),
        // Il telefono che trasmette adesso, per nome; null se nessuno.
        phoneClientProvider.overrideWith((ref) => Stream.value(phoneClient)),
        streamingDeviceProvider.overrideWith((ref) => Stream.value(null)),
        // Il foglio «Collega un telefono» apre la porta: nei widget test
        // nessun socket vero (un HttpServer lascia timer vivi), e mai la
        // 9465 vera.
        audioBindAddressesProvider.overrideWithValue(const []),
        deviceLinkPortProvider.overrideWithValue(0),
        linkIdentityProvider.overrideWith((ref) async => _tls),
        iosToolchainProvider.overrideWith(
          (ref) =>
              const IosToolchain(xtoolInstalled: true, sdkInstalled: false),
        ),
        // Senza questo il pannello chiederebbe a `tailscale` vero: un
        // processo e un timer che sopravvivono al test.
        tailnetHealthProvider.overrideWith(
          (ref) async => const TailnetHealth(
            active: true,
            selfName: 'Nebula',
            onlinePeers: 1,
            totalPeers: 2,
          ),
        ),
        // Nel sandbox dei test le interfacce di rete non si leggono: senza
        // indirizzi finti il QR non comparirebbe mai. Gli indirizzi del QR
        // vengono da pairingAddressesProvider, che legge questi.
        reachableAddressesProvider.overrideWith(
          (ref) async => const [
            pairing.ReachableAddress(
              '100.75.199.14',
              pairing.ReachKind.tailnet,
            ),
            pairing.ReachableAddress('192.168.0.103', pairing.ReachKind.lan),
          ],
        ),
      ],
      child: const MaterialApp(home: Scaffold(body: DevicesTab())),
    ),
  );
  await tester.pumpAndSettle();
}

late LinkIdentity _tls;

/// Le due card della scheda: i telefoni collegati, e il telefono come
/// microfono dell'orecchio.
const _linkedCard = ValueKey('settings.devices.linked');
const _micCard = ValueKey('settings.devices.microphone');

/// [what] sta dentro la card [card].
Finder _inCard(Key card, Finder what) =>
    find.descendant(of: find.byKey(card), matching: what);

void main() {
  setUpAll(() async => _tls = await testLinkIdentity());
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final phoneForIcons = LinkedDevice(
    id: 'aaaa0001',
    name: 'telefono di prova',
    platform: DevicePlatform.android,
    token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
    pairedAt: DateTime(2026, 10, 1),
  );

  // Il blocco stava nella Voce, fra il microfono e la voce del Core: qui
  // ha la sua scheda, con la stessa testata. Era una card sola: ora i
  // telefoni collegati e il telefono come microfono sono due gruppi, e la
  // testata va col microfono, di cui parla.
  testWidgets('la card dei telefoni, con la testata che aveva nella Voce', (
    tester,
  ) async {
    await _pump(tester);

    expect(find.text('TELEFONI COLLEGATI'), findsOneWidget);
    expect(find.byType(SettingsGroupHeader), findsNWidgets(4));
    // Gli occhielli sono quelli dei gruppi, con la loro riga: nessun
    // occhiello nudo.
    expect(find.byType(SettingsSectionLabel), findsNothing);
    final header = tester.widget<SettingsCardHeader>(
      _inCard(
        _micCard,
        find.ancestor(
          of: find.text('I telefoni come microfono'),
          matching: find.byType(SettingsCardHeader),
        ),
      ),
    );
    expect(header.icon, AppIcons.smartphone);
    expect(
      header.subtitle,
      'Parlargli da un\'altra stanza, da Android o iPhone. L\'audio arriva '
      'a questa macchina e si trascrive qui: nessun servizio cloud lo '
      'ascolta.',
    );
    expect(_inCard(_linkedCard, find.text('Collega un telefono')), findsOne);
  });

  // Due gruppi, nell'ordine e con le righe della spec (2026-11-19
  // settings-ia, «Telefoni»): chi è collegato, poi da dove ascolta
  // l'orecchio.
  testWidgets('due gruppi, nell\'ordine della spec, con le loro righe', (
    tester,
  ) async {
    await _pump(
      tester,
      settings: ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.assisted,
        linkedDevices: [phoneForIcons],
        micSource: pairing.MicSource.phone,
      ),
    );

    final headers = tester
        .widgetList<SettingsGroupHeader>(find.byType(SettingsGroupHeader))
        .toList();
    expect(
      [for (final h in headers) (h.label, h.description, h.key)],
      [
        (
          'TELEFONI COLLEGATI',
          'Android e iPhone che parlano con questa macchina.',
          const ValueKey('settings.devices.group.linked'),
        ),
        (
          'PORTA BRAINIACPLUS SUL TELEFONO',
          'L\'app per Android e iPhone, da inquadrare col telefono.',
          const ValueKey('settings.devices.group.getApp'),
        ),
        (
          'IL TELEFONO COME MICROFONO',
          'Da dove ascolta l\'orecchio sempre aperto.',
          const ValueKey('settings.devices.group.microphone'),
        ),
        (
          'FUORI CASA',
          'I telefoni raggiungono questo computer da ovunque, anche coi dati mobili.',
          const ValueKey('settings.devices.group.relay'),
        ),
      ],
    );

    // In colonna, sotto la finestra larga: uno sotto l'altro.
    tester.view.physicalSize = const Size(900, 2200);
    await tester.pumpAndSettle();
    double top(Finder f) => tester.getTopLeft(f).dy;
    expect(
      top(find.byKey(_linkedCard)),
      greaterThan(top(find.text('TELEFONI COLLEGATI'))),
    );
    expect(
      top(find.text('IL TELEFONO COME MICROFONO')),
      greaterThan(tester.getBottomLeft(find.byKey(_linkedCard)).dy),
    );
    expect(
      top(find.byKey(_micCard)),
      greaterThan(top(find.text('IL TELEFONO COME MICROFONO'))),
    );

    // Collegamento, inviti e permessi per telefono nel primo gruppo...
    expect(_inCard(_linkedCard, find.byType(LinkedDevicesPanel)), findsOne);
    expect(
      _inCard(_linkedCard, find.byKey(const ValueKey('devices.row.aaaa0001'))),
      findsOne,
    );
    expect(
      _inCard(
        _linkedCard,
        find.byKey(const ValueKey('devices.agent.aaaa0001')),
      ),
      findsOne,
    );
    // ...la scelta della sorgente e lo stato della porta nel secondo, e
    // solo lì.
    for (final what in [
      find.text('L\'orecchio ascolta da:'),
      find.byType(RadioListTile<pairing.MicSource>),
      find.byType(StatusLine),
    ]) {
      expect(_inCard(_micCard, what), findsWidgets, reason: '$what');
      expect(_inCard(_linkedCard, what), findsNothing, reason: '$what');
    }
  });

  // Nessun telefono: i due gruppi ci sono lo stesso. Il primo dice che non
  // c'è nessuno e come collegarne uno; il secondo cosa succederà dopo,
  // senza una scelta da fare né una porta da guardare.
  testWidgets('senza telefoni collegati i due gruppi ci sono, e dicono '
      'cosa succede', (tester) async {
    await _pump(tester);

    expect(find.byType(SettingsGroupHeader), findsNWidgets(4));
    expect(
      _inCard(_linkedCard, find.textContaining('Nessun telefono collegato')),
      findsOne,
    );
    expect(_inCard(_linkedCard, find.text('Collega un telefono')), findsOne);
    expect(_inCard(_micCard, find.text('I telefoni come microfono')), findsOne);
    expect(
      _inCard(
        _micCard,
        find.textContaining(
          'Collegato un telefono, l\'orecchio sempre aperto ascolta da lì',
        ),
      ),
      findsOne,
    );
    expect(find.byType(RadioListTile<pairing.MicSource>), findsNothing);
    expect(find.text('L\'orecchio ascolta da:'), findsNothing);
    expect(_inCard(_micCard, find.byType(StatusLine)), findsNothing);
    expect(tester.takeException(), isNull);
  });

  // La scelta della sorgente fa quello che faceva: scrive micSource, e lo
  // stato della porta dice subito dove ascolta l'orecchio.
  testWidgets('la scelta della sorgente scrive micSource come prima', (
    tester,
  ) async {
    await _pump(
      tester,
      settings: ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.assisted,
        linkedDevices: [phoneForIcons],
        micSource: pairing.MicSource.phone,
      ),
    );

    await tester.tap(find.text(pairing.MicSource.local.label));
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DevicesTab)),
      listen: false,
    );
    expect(
      container.read(extendedSettingsProvider).micSource,
      pairing.MicSource.local,
    );
    expect(
      _inCard(
        _micCard,
        find.text(
          'Il telefono non è in uso: l\'orecchio ascolta dal microfono '
          'locale.',
        ),
      ),
      findsOne,
    );
  });

  // Senza uno stile suo il RadioListTile scriveva col colore del tema: nel
  // tema chiaro (quello di questo MaterialApp) nero sulla card viola, 1,3:1.
  testWidgets('le scelte della sorgente si leggono anche nel tema chiaro', (
    tester,
  ) async {
    await _pump(
      tester,
      settings: ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.assisted,
        linkedDevices: [phoneForIcons],
        micSource: pairing.MicSource.phone,
      ),
    );

    for (final source in pairing.MicSource.values) {
      final title = tester.widget<Text>(find.text(source.label));
      expect(title.style, SettingsRadio.title, reason: source.label);
    }
    final local = tester.widget<Text>(
      find.text('Il microfono attaccato a questa macchina.'),
    );
    expect(local.style, SettingsText.helper);
    final tile = tester.widget<RadioListTile<pairing.MicSource>>(
      find.byType(RadioListTile<pairing.MicSource>).first,
    );
    expect(tile.fillColor?.resolve({WidgetState.selected}), Colors.white);
  });

  // La colonna leggibile delle schede Voce e Sistema, sulla griglia a 24.
  testWidgets('a 1000 px la colonna leggibile, sulla griglia a 24', (
    tester,
  ) async {
    await _pump(tester);
    tester.view.physicalSize = const Size(1000, 2200);
    await tester.pumpAndSettle();

    final list = find.byType(SingleChildScrollView).first;
    // The list fills the tab, so that the wheel works everywhere; its
    // content stays readable.
    final padding =
        tester.widget<SingleChildScrollView>(list).padding! as EdgeInsets;
    expect(padding.copyWith(right: 24), SettingsSpacing.page);
    expect(
      tester.getSize(list).width - padding.right + 24,
      lessThanOrEqualTo(Breakpoints.readableForm),
    );
    expect(tester.getTopLeft(find.text('TELEFONI COLLEGATI')).dx, 28);
  });

  // Dalla finestra larga i due gruppi stanno affiancati, le testate alla
  // stessa altezza: in colonna lasciavano vuota più di metà della finestra.
  testWidgets('a 1400 px i due gruppi affiancati, sulla griglia a 24', (
    tester,
  ) async {
    await _pump(
      tester,
      settings: ExtendedAppSettings(
        linkedDevices: [phoneForIcons],
        micSource: pairing.MicSource.phone,
      ),
    );
    tester.view.physicalSize = const Size(1400, 2200);
    await tester.pumpAndSettle();

    final linked = tester.getTopLeft(find.text('TELEFONI COLLEGATI'));
    final getApp = tester.getTopLeft(
      find.text('PORTA BRAINIACPLUS SUL TELEFONO'),
    );
    final mic = tester.getTopLeft(find.text('IL TELEFONO COME MICROFONO'));
    expect(linked.dx, 28);
    // A destra, in cima l'app da scaricare e sotto il microfono.
    expect(getApp.dy, linked.dy);
    expect(mic.dx, getApp.dx);
    expect(mic.dy, greaterThan(getApp.dy));
    expect(mic.dx, greaterThan(600));
    expect(
      tester.getTopLeft(find.byKey(_micCard)).dx,
      greaterThan(tester.getTopRight(find.byKey(_linkedCard)).dx),
    );
  });

  // La Voce usava i pulsanti del tema: fra loro una barra corallo piena,
  // larga quanto la card, per appaiare il telefono — l'elemento più forte
  // della scheda per una funzione facoltativa. I pesi li decide
  // SettingsAction (dalle prove della Voce).
  group('i pulsanti dei Telefoni pesano come nelle altre schede', () {
    testWidgets('nessun primario pieno: appaiare è secondario', (tester) async {
      await _pump(tester);

      // Il predicato prende anche la sottoclasse privata di
      // FilledButton.icon, che find.byType non vede.
      expect(find.byWidgetPredicate((w) => w is FilledButton), findsNothing);
      expect(
        tester
            .widget<SettingsAction>(
              find.widgetWithText(SettingsAction, 'Collega un telefono'),
            )
            .weight,
        ActionWeight.secondary,
      );
    });

    testWidgets('«Collega un telefono» è largo quanto il suo testo', (
      tester,
    ) async {
      await _pump(tester);
      tester.view.physicalSize = const Size(1400, 2200);
      await tester.pumpAndSettle();

      final button = find.widgetWithText(SettingsAction, 'Collega un telefono');
      expect(tester.getSize(button).width, lessThan(400));
    });
  });

  // I glifi della Voce erano Material, non Lucide come il resto: le stesse
  // prove, sulla card che è venuta qui.
  group('icone Lucide, anche nelle testate', () {
    for (final paired in [false, true]) {
      testWidgets('nessun glifo Material '
          '(${paired ? 'telefono appaiato' : 'non appaiato'})', (tester) async {
        await _pump(
          tester,
          settings: paired
              ? ExtendedAppSettings(
                  linkedDevices: [phoneForIcons],
                  micSource: pairing.MicSource.phone,
                )
              : null,
        );

        final material = find.byWidgetPredicate(
          (w) => w is Icon && w.icon?.fontFamily == 'MaterialIcons',
        );
        final ownGlyphs = tester
            .widgetList<Icon>(material)
            .where(
              (icon) => find
                  .ancestor(
                    of: find.byWidget(icon),
                    matching: find.byType(DropdownButton<String>),
                  )
                  .evaluate()
                  .isEmpty,
            )
            .map((icon) => icon.icon);
        expect(ownGlyphs, isEmpty);
      });
    }
  });

  // Le righe d'aiuto della Voce erano il grigio di bodySmall al 60-75%, a
  // 11,5 px: da 2,6 a 3,25:1 sulla card. Quella del pannello dei telefoni
  // è venuta qui con lo stile condiviso.
  testWidgets('la riga d\'aiuto dei telefoni usa lo stile delle altre', (
    tester,
  ) async {
    await _pump(tester);

    const line = 'Nessun telefono collegato';
    final style = tester
        .renderObject<RenderParagraph>(find.textContaining(line))
        .text
        .style!;
    expect(style.color, SettingsText.helper.color);
    expect(style.fontSize, SettingsText.helper.fontSize);
  });

  testWidgets('«Collega un telefono» apre il foglio: piattaforma, poi QR '
      'con l\'invito, la portata e lo stato della tailnet', (tester) async {
    await _pump(tester);

    await tester.ensureVisible(find.text('Collega un telefono'));
    await tester.tap(find.text('Collega un telefono'));
    await tester.pumpAndSettle();
    expect(find.text('Che telefono vuoi collegare?'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('devices.sheet.showQr')));
    // Il conto alla rovescia ticchetta: niente pumpAndSettle.
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    final container = ProviderScope.containerOf(
      tester.element(find.byType(DevicesTab)),
      listen: false,
    );
    final invite = container.read(pairingInviteProvider)!;
    // Il QR dell'invito, non quelli di «Porta BrainiacPlus sul telefono».
    final qr = tester.widget<PairingQr>(
      find.byWidgetPredicate(
        (w) => w is PairingQr && w.data.contains('invite='),
      ),
    );
    expect(qr.data, contains('invite=${invite.code}'));
    expect(qr.data, contains('v=2'));
    // Il QR porta ogni indirizzo, quello di casa per primo: in casa il
    // telefono arriva dalla Wi-Fi senza Tailscale, fuori casa dalla tailnet.
    final link = parsePairingLink(qr.data)!;
    expect(link.host, '192.168.0.103');
    expect(link.alternates, ['100.75.199.14:${link.port}']);
    expect(
      find.text('In casa con la Wi-Fi · fuori casa con Tailscale'),
      findsOneWidget,
    );
    // Con la Wi-Fi di casa nel QR, Tailscale sul telefono serve solo fuori.
    expect(
      find.textContaining(
        'In casa basta che il telefono sia sulla stessa '
        'Wi-Fi',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('anche qui in casa'), findsNothing);
    // E lo stato REALE della tailnet, non solo l'indirizzo.
    expect(find.textContaining('Tailnet «Nebula» attiva'), findsOneWidget);
    expect(find.textContaining('Valido ancora 9:'), findsOneWidget);

    // Chiudere il foglio ritira l'invito.
    await tester.tap(findTooltip('Chiudi'));
    await tester.pumpAndSettle();
    expect(container.read(pairingInviteProvider), isNull);
  });

  // micSource lo legge solo l'orecchio: la dettatura (Ctrl+M) e la prova
  // microfono restano sul microfono di questa macchina, quindi «il telefono
  // è il microfono» prometteva troppo. E «apre la porta» era falso a
  // orecchio spento — col telefono appaiato la scheda diceva poi «porta
  // chiusa» senza un modo di aprirla da lì.
  group('telefono come microfono', () {
    final phone = LinkedDevice(
      id: 'aaaa0001',
      name: 'telefono di prova',
      platform: DevicePlatform.android,
      token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
      pairedAt: DateTime(2026, 10, 1),
    );

    // Il telefono del sistema di prima: il PC non accetta più il suo codice.
    final legacy = LinkedDevice(
      id: 'legacy',
      name: 'telefono',
      platform: DevicePlatform.android,
      token: 'WXYZ6789',
      pairedAt: DateTime(2026, 8, 28),
      legacy: true,
    );

    testWidgets('coi soli collegamenti di prima il telefono non è un '
        'microfono: la card dice cosa succede collegandone uno', (
      tester,
    ) async {
      await _pump(
        tester,
        settings: ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.proactive,
          linkedDevices: [legacy],
          micSource: pairing.MicSource.phone,
        ),
      );

      // La riga resta, per scollegarla.
      expect(
        _inCard(_linkedCard, find.byKey(const ValueKey('devices.row.legacy'))),
        findsOne,
      );
      expect(
        _inCard(
          _micCard,
          find.textContaining(
            'Collegato un telefono, l\'orecchio sempre aperto ascolta da lì',
          ),
        ),
        findsOne,
      );
      expect(find.byType(RadioListTile<pairing.MicSource>), findsNothing);
      expect(_inCard(_micCard, find.byType(StatusLine)), findsNothing);
      expect(find.textContaining('In attesa del telefono'), findsNothing);
    });

    testWidgets('non appaiato: dice cosa ascolta il telefono e cosa no', (
      tester,
    ) async {
      await _pump(tester);

      expect(find.textContaining('apre la porta'), findsNothing);
      expect(find.textContaining('il telefono è il microfono'), findsNothing);
      expect(
        find.textContaining('resta sul microfono di questa macchina'),
        findsOneWidget,
      );
      expect(find.textContaining('niente relay'), findsNothing);
      // Via Tailscale, se il collegamento diretto non riesce, i pacchetti
      // passano dai relay di Tailscale: «nessun server esterno» non si può
      // promettere. Si promette quel che è vero sempre: l'audio lo
      // trascrive questa macchina.
      expect(find.textContaining('nessun server esterno'), findsNothing);
      expect(
        find.textContaining('nessun servizio cloud lo ascolta'),
        findsOneWidget,
      );
    });

    testWidgets('appaiato a orecchio spento: la porta chiusa si apre da qui', (
      tester,
    ) async {
      await _pump(
        tester,
        settings: ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.assisted,
          linkedDevices: [phone],
          micSource: pairing.MicSource.phone,
        ),
      );

      expect(find.text('L\'orecchio ascolta da:'), findsOneWidget);
      final turnOn = find.text('Accendi l\'orecchio');
      expect(turnOn, findsOneWidget);
      await tester.ensureVisible(turnOn);
      await tester.tap(turnOn);
      await tester.pump();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(DevicesTab)),
        listen: false,
      );
      expect(
        container.read(extendedSettingsProvider).autonomyLevel,
        AutonomyLevel.proactive,
      );
      expect(find.text('Accendi l\'orecchio'), findsNothing);
    });

    // Scollegare agiva al primo tocco; ora chiede, per riga, e dice cosa
    // succede all'orecchio.
    group('scollegare chiede prima', () {
      ExtendedAppSettings linked() => ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.assisted,
        linkedDevices: [phone],
        micSource: pairing.MicSource.phone,
      );

      ExtendedAppSettings saved(WidgetTester tester) =>
          ProviderScope.containerOf(
            tester.element(find.byType(DevicesTab)),
            listen: false,
          ).read(extendedSettingsProvider);

      Future<void> tapUnlink(WidgetTester tester) async {
        final button = find.byKey(const ValueKey('devices.unlink.aaaa0001'));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      testWidgets('Annulla lascia il collegamento, Scollega lo toglie, '
          'riporta l\'orecchio al microfono locale e lo dice', (tester) async {
        await _pump(tester, settings: linked());

        await tapUnlink(tester);
        expect(find.text('Scollegare «telefono di prova»?'), findsOneWidget);
        await tester.tap(find.text('Annulla'));
        await tester.pumpAndSettle();
        expect(saved(tester).linkedDevices, hasLength(1));

        await tapUnlink(tester);
        await tester.tap(find.byKey(const ValueKey('devices.unlink.confirm')));
        await tester.pumpAndSettle();
        expect(saved(tester).linkedDevices, isEmpty);
        expect(saved(tester).micSource, pairing.MicSource.local);
        expect(find.text('«telefono di prova» scollegato'), findsOneWidget);
      });

      testWidgets('a orecchio acceso sul telefono dice dove ascolterà', (
        tester,
      ) async {
        await _pump(
          tester,
          settings: linked().copyWith(autonomyLevel: AutonomyLevel.proactive),
        );

        await tapUnlink(tester);
        expect(
          find.textContaining(
            'L\'orecchio da quel momento ascolta dal microfono di questo '
            'computer.',
          ),
          findsOneWidget,
        );
      });

      testWidgets('con un collegamento di prima accanto, l\'ultimo telefono '
          'che si collega riporta l\'orecchio qui, e lo dice', (tester) async {
        await _pump(
          tester,
          settings: linked().copyWith(
            autonomyLevel: AutonomyLevel.proactive,
            linkedDevices: [phone, legacy],
          ),
        );

        await tapUnlink(tester);
        expect(
          find.textContaining(
            'L\'orecchio da quel momento ascolta dal microfono di questo '
            'computer.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Gli altri telefoni'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('devices.unlink.confirm')));
        await tester.pumpAndSettle();
        expect(saved(tester).linkedDevices.map((d) => d.id), ['legacy']);
        expect(saved(tester).micSource, pairing.MicSource.local);
      });

      // Il collegamento di prima non si collega già più, e l'orecchio
      // ascolta già da questo computer: il dialogo annunciava «da quel
      // momento» un cambio avvenuto con l'aggiornamento.
      for (final source in pairing.MicSource.values) {
        testWidgets('un collegamento di prima (sorgente ${source.name}): '
            'toglierlo non sposta l\'orecchio, e il dialogo lo dice', (
          tester,
        ) async {
          await _pump(
            tester,
            settings: ExtendedAppSettings(
              autonomyLevel: AutonomyLevel.proactive,
              linkedDevices: [legacy],
              micSource: source,
            ),
          );

          final button = find.byKey(const ValueKey('devices.unlink.legacy'));
          await tester.ensureVisible(button);
          await tester.tap(button);
          await tester.pumpAndSettle();

          expect(find.text('Scollegare «telefono»?'), findsOneWidget);
          expect(find.textContaining('da quel momento'), findsNothing);
          expect(find.textContaining('Gli altri telefoni'), findsNothing);
          expect(
            find.text(
              'Non si collega già più: toglierlo non cambia da dove ascolta '
              'l\'orecchio. Per riusare il telefono, collegalo col QR.',
            ),
            findsOneWidget,
          );

          await tester.tap(
            find.byKey(const ValueKey('devices.unlink.confirm')),
          );
          await tester.pumpAndSettle();
          expect(saved(tester).linkedDevices, isEmpty);
          expect(saved(tester).micSource, pairing.MicSource.local);
        });
      }

      testWidgets('su uno schermo stretto la riga resta nel pannello', (
        tester,
      ) async {
        final reportError = FlutterError.onError;
        FlutterError.onError = (details) {
          if (!details.toString().contains('overflowed')) {
            reportError?.call(details);
          }
        };
        try {
          await _pump(tester, settings: linked());
          tester.view.physicalSize = const Size(580, 2600);
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = reportError;
        }

        // Le righe dei telefoni stanno nella card dei telefoni collegati.
        final panel = tester.getRect(find.byKey(_linkedCard));
        for (final finder in [
          find.byKey(const ValueKey('devices.unlink.aaaa0001')),
          find.widgetWithText(SettingsAction, 'Collega un altro telefono'),
        ]) {
          expect(tester.getRect(finder).right, lessThanOrEqualTo(panel.right));
        }
      });
    });

    // _StatusLine attaccava «presente» o «manca» a frasi intere e dipingeva
    // di rosso ogni stato non aperto: «✗ Porta audio chiusa: la sorgente è
    // «microfono locale» … manca», anche se il microfono locale è una
    // scelta offerta dal pannello stesso.
    group('lo stato della porta si legge come una frase', () {
      Icon iconOf(WidgetTester tester, Finder text) => tester.widget<Icon>(
        find.descendant(
          of: find.ancestor(of: text, matching: find.byType(Row)).first,
          matching: find.byType(Icon),
        ),
      );

      testWidgets('sorgente locale: una scelta, non un errore', (tester) async {
        await _pump(
          tester,
          settings: ExtendedAppSettings(
            autonomyLevel: AutonomyLevel.assisted,
            linkedDevices: [phone],
            micSource: pairing.MicSource.local,
          ),
        );

        expect(find.text('manca'), findsNothing);
        final line = find.text(
          'Il telefono non è in uso: l\'orecchio ascolta dal microfono '
          'locale.',
        );
        expect(line, findsOneWidget);
        expect(iconOf(tester, line).color, isNot(HudTheme.danger));
      });

      testWidgets('orecchio spento: un avviso in ambra, senza «manca»', (
        tester,
      ) async {
        await _pump(
          tester,
          settings: ExtendedAppSettings(
            autonomyLevel: AutonomyLevel.assisted,
            linkedDevices: [phone],
            micSource: pairing.MicSource.phone,
          ),
        );

        expect(find.text('manca'), findsNothing);
        final line = find.textContaining('Porta audio chiusa');
        expect(iconOf(tester, line).color, HudTheme.amber);
      });

      // Gli indirizzi stavano in un tooltip su una riga che non prende il
      // fuoco: da tastiera non c'era modo di leggerli, e il Tooltip di
      // Flutter non si apre col fuoco comunque.
      testWidgets('porta aperta: porta e indirizzi in una riga che si legge '
          'senza mouse', (tester) async {
        await _pump(
          tester,
          settings: ExtendedAppSettings(
            autonomyLevel: AutonomyLevel.assisted,
            linkedDevices: [phone],
            micSource: pairing.MicSource.phone,
          ),
          openPort: _OpenPort(),
        );

        final ready = find.text('Pronto a ricevere il telefono');
        expect(ready, findsOneWidget);
        expect(
          find.ancestor(of: ready, matching: find.byType(Tooltip)),
          findsNothing,
        );
        final detail = find.text('Porta 9465 su 192.168.0.103, 127.0.0.1');
        expect(detail, findsOneWidget);
        expect(tester.widget<Text>(detail).style, SettingsText.detail);
        expect(
          tester.getTopLeft(detail).dx,
          tester.getTopLeft(ready).dx,
          reason: 'allineata al testo della riga sopra, non alla sua icona',
        );
      });

      testWidgets('a 380 px la frase va a capo dentro il pannello', (
        tester,
      ) async {
        // Col font dei test altre righe della scheda traboccano già a
        // questa larghezza (la tendina della lingua): qui conta solo dove
        // finisce la riga della porta.
        final reportError = FlutterError.onError;
        FlutterError.onError = (details) {
          if (!details.toString().contains('overflowed')) {
            reportError?.call(details);
          }
        };
        try {
          await _pump(
            tester,
            settings: ExtendedAppSettings(
              autonomyLevel: AutonomyLevel.assisted,
              linkedDevices: [phone],
              micSource: pairing.MicSource.phone,
            ),
          );
          tester.view.physicalSize = const Size(380, 3200);
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = reportError;
        }

        final panel = tester.getRect(
          find
              .ancestor(
                of: find.text('I telefoni come microfono'),
                matching: find.byType(Container),
              )
              .first,
        );
        expect(
          tester.getRect(find.textContaining('Porta audio chiusa')).right,
          lessThanOrEqualTo(panel.right),
        );
      });
    });

    // Appaiare salva subito PairedDevice(name: 'telefono'), prima che un
    // telefono abbia scansionato il QR: la scelta diceva «Da «telefono»»
    // anche quando non si era collegato niente.
    group('la scelta «telefono» dice quale telefono', () {
      ExtendedAppSettings paired() => ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.assisted,
        linkedDevices: [phone],
        micSource: pairing.MicSource.phone,
      );

      testWidgets('collegato: col suo nome', (tester) async {
        await _pump(tester, settings: paired(), phoneClient: 'Pixel 8');

        expect(find.text('Da «Pixel 8».'), findsOneWidget);
        expect(find.textContaining('Da «telefono di prova»'), findsNothing);
      });

      testWidgets('nessuno collegato: lo dice', (tester) async {
        await _pump(tester, settings: paired());

        expect(find.textContaining('nessuno trasmette'), findsOneWidget);
        expect(find.textContaining('Da «telefono di prova»'), findsNothing);
      });
    });

    testWidgets('da «Solo su richiesta» lo dice anche accanto alla porta', (
      tester,
    ) async {
      await _pump(
        tester,
        settings: ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.onDemand,
          linkedDevices: [phone],
          micSource: pairing.MicSource.phone,
        ),
      );

      // Due volte nella Voce di prima, accanto alla porta e sotto
      // l'interruttore dell'orecchio: l'interruttore sta nella Voce
      // (voice_tab_test.dart), qui la frase accanto alla porta.
      expect(find.text(_earJump), findsOneWidget);
    });
  });
}
