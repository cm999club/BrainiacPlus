import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/core/services/device_pairing.dart';
import 'package:brainiac_plus/core/services/pairing_link.dart';
import 'package:brainiac_plus/core/services/tailnet_status.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/ambient_listening_provider.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/devices/providers/ios_toolchain_provider.dart';
import 'package:brainiac_plus/features/devices/providers/relay_providers.dart';
import 'package:brainiac_plus/core/services/device_link/relay/relay_protocol.dart';
import 'package:brainiac_plus/features/devices/widgets/link_device_sheet.dart';
import 'package:brainiac_plus/features/devices/widgets/linked_devices_panel.dart';
import 'package:brainiac_plus/features/devices/widgets/tailnet_health_note.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/pairing_qr.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:brainiac_plus/core/services/device_link/link_identity.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/device_link/tls_support.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

final _t0 = DateTime(2026, 10, 25, 12);

LinkedDevice _device(
  String id,
  String name, {
  DateTime? seen,
  bool legacy = false,
  bool canRunAgent = false,
}) => LinkedDevice(
  id: id,
  name: name,
  platform: legacy ? DevicePlatform.android : DevicePlatform.ios,
  token: 'IZK1BGDq6AO1t0V_DNlFk9j-a65SjZrdrbbF5Ovvhwo',
  pairedAt: _t0,
  lastSeenAt: seen,
  legacy: legacy,
  canRunAgent: canRunAgent,
);

class _Harness {
  DateTime now = _t0;
  final paired = StreamController<LinkedDevice>.broadcast();
  final streaming = StreamController<String?>.broadcast();
  IosToolchain tools = const IosToolchain(
    xtoolInstalled: true,
    sdkInstalled: false,
  );

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget child, {
    ExtendedAppSettings settings = const ExtendedAppSettings(
      autonomyLevel: AutonomyLevel.proactive,
    ),
    bool tailnet = false,
    bool lan = true,
    bool identity = true,

    /// Il punto d'incontro acceso, con la sua stanza.
    bool relay = false,

    /// Le interfacce vere della macchina, finte: passano dal filtro di
    /// [reachableAddresses] invece di arrivare già pulite.
    Future<List<NetworkInterface>> Function()? interfaces,

    /// Gli indirizzi su cui la porta non si è aperta.
    Map<String, String>? unbound,
  }) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    addTearDown(paired.close);
    addTearDown(streaming.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          extendedSettingsProvider.overrideWith((ref) => _Seed(settings)),
          linkClockProvider.overrideWithValue(() => now),
          audioBindAddressesProvider.overrideWithValue(const []),
          deviceLinkPortProvider.overrideWithValue(0),
          linkIdentityProvider.overrideWith(
            (ref) async => identity ? _tls : null,
          ),
          lastPairedDeviceProvider.overrideWith((ref) => paired.stream),
          streamingDeviceProvider.overrideWith((ref) => streaming.stream),
          iosToolchainProvider.overrideWith((ref) => tools),
          if (relay)
            relayEndpointProvider.overrideWithValue(
              // L'indirizzo vero: col nome lungo il link supera i 213 byte
              // che il QR reggeva fino al 2026-12-09 (foglio grigio).
              RelayEndpoint.tryParse(
                kDefaultRelayUrl,
                'AbCdEfGhIjKlMnOpQrStUv',
              ),
            ),
          tailnetHealthProvider.overrideWith(
            (ref) async => const TailnetHealth(active: false),
          ),
          if (unbound != null)
            linkUnboundAddressesProvider.overrideWith(
              (ref) => Stream.value(unbound),
            ),
          if (interfaces != null)
            addressLookupProvider.overrideWithValue(
              () => reachableAddresses(list: interfaces),
            )
          else
            // L'ordine di reachableAddresses: la tailnet per prima.
            reachableAddressesProvider.overrideWith(
              (ref) async => [
                if (tailnet)
                  const ReachableAddress('100.75.199.14', ReachKind.tailnet),
                if (lan) const ReachableAddress('192.168.0.103', ReachKind.lan),
              ],
            ),
        ],
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );
    await tester.pump();
    return ProviderScope.containerOf(
      tester.element(find.byType(Scaffold)),
      listen: false,
    );
  }
}

Future<void> _ticks(WidgetTester tester, [int n = 3]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('devices.link')));
  await tester.pumpAndSettle();
}

/// Apre il foglio fino al QR e lo rilegge come lo leggerebbe il telefono.
Future<PairingLink> _scanQr(WidgetTester tester) async {
  await _open(tester);
  await tester.tap(find.byKey(const ValueKey('devices.sheet.showQr')));
  await _ticks(tester);
  final qr = tester.widget<PairingQr>(find.byType(PairingQr));
  return parsePairingLink(qr.data)!;
}

class _FakeInterface implements NetworkInterface {
  @override
  final String name;
  final List<String> ips;

  _FakeInterface(this.name, this.ips);

  @override
  List<InterfaceAddress> get addresses => [
    for (final ip in ips) _FakeAddress(InternetAddress(ip)),
  ];

  @override
  int get index => 0;
}

/// Da Dart 3.14 `NetworkInterface.addresses` dà [InterfaceAddress]: il fake
/// delega a un [InternetAddress] vero i membri che il codice legge.
class _FakeAddress implements InterfaceAddress {
  _FakeAddress(this._address);

  final InternetAddress _address;

  @override
  String get address => _address.address;

  @override
  String get host => _address.host;

  @override
  bool get isLoopback => _address.isLoopback;

  @override
  bool get isLinkLocal => _address.isLinkLocal;

  @override
  bool get isMulticast => _address.isMulticast;

  @override
  InternetAddressType get type => _address.type;

  @override
  Uint8List get rawAddress => _address.rawAddress;

  @override
  int get prefixLength => 24;

  @override
  InternetAddress? get broadcast => null;

  @override
  Future<InternetAddress> reverse() => _address.reverse();
}

late LinkIdentity _tls;

void main() {
  setUpAll(() async => _tls = await testLinkIdentity());
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('pannello', () {
    testWidgets('vuoto: dice cosa si ottiene e offre il collegamento', (
      tester,
    ) async {
      await _Harness().pump(tester, const LinkedDevicesPanel());
      expect(find.textContaining('Nessun telefono collegato'), findsOneWidget);
      expect(find.text('Collega un telefono'), findsOneWidget);
    });

    // Trasmette un telefono v2: il collegamento di prima non può più (il PC
    // rifiuta il suo codice), e la sua riga dice solo quando l'ha sentito.
    testWidgets('una riga per dispositivo, chi trasmette si vede', (
      tester,
    ) async {
      final h = _Harness();
      await h.pump(
        tester,
        const LinkedDevicesPanel(),
        settings: ExtendedAppSettings(
          linkedDevices: [
            _device(
              'a1',
              'iPhone di Genna',
              seen: _t0.subtract(const Duration(minutes: 5)),
            ),
            _device('c3', 'iPad'),
            _device('b2', 'telefono', legacy: true),
          ],
        ),
      );
      h.streaming.add('c3');
      await _ticks(tester, 1);

      expect(find.byKey(const ValueKey('devices.row.a1')), findsOneWidget);
      expect(find.byKey(const ValueKey('devices.row.b2')), findsOneWidget);
      expect(find.text('iPhone · ultimo contatto 5 min fa'), findsOneWidget);
      expect(find.text('iPhone · sta trasmettendo'), findsOneWidget);
      expect(find.text('Android · mai sentito'), findsOneWidget);
      expect(find.textContaining('Collegamento di prima'), findsOneWidget);
      expect(find.text('Collega un altro telefono'), findsOneWidget);
    });

    testWidgets('il collegamento di prima dice che non si collega più e '
        'chiede di scollegarlo, poi di collegare il telefono col QR', (
      tester,
    ) async {
      await _Harness().pump(
        tester,
        const LinkedDevicesPanel(),
        settings: ExtendedAppSettings(
          linkedDevices: [
            _device(
              'b2',
              'telefono',
              legacy: true,
              seen: _t0.subtract(const Duration(days: 3)),
            ),
          ],
        ),
      );
      expect(
        find.text(
          'Collegamento di prima: non si collega più. Scollegalo, poi '
          'collega il telefono col QR.',
        ),
        findsOneWidget,
      );
      // La riga dice quando l'ha sentito, mai che è pronto o in ascolto.
      expect(
        find.text('Android · ultimo contatto 3 giorni fa'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('devices.unlink.b2')),
        findsOneWidget,
        reason: 'il pulsante che la frase indica c\'è',
      );
      // Nessun telefono che si colleghi: il QR collega un telefono, non «un
      // altro».
      expect(find.text('Collega un telefono'), findsOneWidget);
      expect(find.text('Collega un altro telefono'), findsNothing);
    });

    testWidgets('un indirizzo su cui la porta non si è aperta si legge, con '
        '«Riprova»', (tester) async {
      await _Harness().pump(
        tester,
        const LinkedDevicesPanel(),
        settings: ExtendedAppSettings(
          linkedDevices: [_device('a1', 'iPhone di Genna')],
        ),
        unbound: {'192.168.0.103': 'SocketException: indirizzo occupato'},
      );
      await _ticks(tester, 1);
      final note = find.byKey(const ValueKey('devices.unbound'));
      expect(note, findsOneWidget);
      expect(
        find.descendant(
          of: note,
          matching: find.textContaining('192.168.0.103'),
        ),
        findsOneWidget,
      );
      // Il motivo tecnico resta per chi cerca il guasto, non nella frase.
      expect(find.textContaining('SocketException'), findsNothing);
      expect(
        find.byKey(const ValueKey('devices.unbound.retry')),
        findsOneWidget,
      );
    });

    testWidgets('con la porta aperta ovunque la riga non c\'è', (tester) async {
      await _Harness().pump(
        tester,
        const LinkedDevicesPanel(),
        settings: ExtendedAppSettings(
          linkedDevices: [_device('a1', 'iPhone di Genna')],
        ),
        unbound: const {},
      );
      await _ticks(tester, 1);
      expect(find.byKey(const ValueKey('devices.unbound')), findsNothing);
    });
  });

  group('permesso all\'agente', () {
    const sw = ValueKey('devices.agent.a1');

    Future<ProviderContainer> pumpPhone(
      WidgetTester tester, {
      bool canRunAgent = false,
    }) => _Harness().pump(
      tester,
      const LinkedDevicesPanel(),
      settings: ExtendedAppSettings(
        linkedDevices: [_device('a1', 'iPhone', canRunAgent: canRunAgent)],
      ),
    );

    bool allowed(ProviderContainer c) => c
        .read(extendedSettingsProvider)
        .linkedDevices
        .singleWhere((d) => d.id == 'a1')
        .canRunAgent;

    testWidgets('di default spento, con le parole che dicono cosa dà', (
      tester,
    ) async {
      final c = await pumpPhone(tester);
      expect(find.text('Può far lavorare l\'agente'), findsOneWidget);
      expect(tester.widget<Switch>(find.byKey(sw)).value, isFalse);
      expect(allowed(c), isFalse);
    });

    testWidgets('accenderlo chiede conferma: annullare lo lascia spento', (
      tester,
    ) async {
      final c = await pumpPhone(tester);
      await tester.tap(find.byKey(sw));
      await tester.pumpAndSettle();
      expect(find.textContaining('esegua comandi'), findsOneWidget);

      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(allowed(c), isFalse);
      expect(tester.widget<Switch>(find.byKey(sw)).value, isFalse);
    });

    testWidgets('confermare lo accende, e resta salvato nel dispositivo', (
      tester,
    ) async {
      final c = await pumpPhone(tester);
      await tester.tap(find.byKey(sw));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('devices.agent.confirm')));
      await tester.pumpAndSettle();

      expect(allowed(c), isTrue);
      expect(tester.widget<Switch>(find.byKey(sw)).value, isTrue);
    });

    // Lo stesso permesso decide anche se dal telefono si creano attività
    // (automations.create senza permesso è refused): il pannello lo dice,
    // acceso e spento, e la conferma pure.
    testWidgets('spento: dal telefono si conversa soltanto, e non si creano '
        'attività', (tester) async {
      await pumpPhone(tester);
      expect(
        find.text(
          'Dal telefono si conversa soltanto: nessun comando parte da lì e '
          'non si creano attività.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('acceso: l\'agente esegue comandi, e dal telefono si creano '
        'attività', (tester) async {
      await pumpPhone(tester, canRunAgent: true);
      expect(
        find.text(
          'Dalla chat del telefono l\'agente esegue comandi su questo '
          'computer, e dal telefono si creano attività.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('la conferma dice anche delle attività, e che partono solo '
        'accese da questo computer', (tester) async {
      await pumpPhone(tester);
      await tester.tap(find.byKey(sw));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Quello che scrivi nella chat dal telefono potrà far sì che '
          'l\'agente esegua comandi e modifichi file su questo computer, '
          'come se lo scrivessi qui. Le protezioni dell\'agente valgono '
          'comunque. Dal telefono si potranno anche creare attività: non '
          'partono finché non le accendi da questo computer.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('spegnerlo non chiede niente', (tester) async {
      final c = await pumpPhone(tester, canRunAgent: true);
      await tester.tap(find.byKey(sw));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(allowed(c), isFalse);
    });

    testWidgets('il collegamento di prima non ha l\'interruttore: non ha '
        'una chiave sua', (tester) async {
      await _Harness().pump(
        tester,
        const LinkedDevicesPanel(),
        settings: ExtendedAppSettings(
          linkedDevices: [_device('b2', 'telefono', legacy: true)],
        ),
      );
      expect(find.byKey(const ValueKey('devices.agent.b2')), findsNothing);
    });
  });

  group('foglio', () {
    testWidgets('iPhone: dice cosa manca su questo computer e il comando', (
      tester,
    ) async {
      final h = _Harness();
      await h.pump(tester, const LinkedDevicesPanel());
      await _open(tester);

      await tester.tap(
        find.byKey(const ValueKey('devices.sheet.platform.ios')),
      );
      await tester.pumpAndSettle();
      expect(find.text('xtool installato'), findsOneWidget);
      expect(find.textContaining('SDK iOS mancante'), findsOneWidget);
      expect(find.text(iosCompanionCommand), findsOneWidget);
    });

    testWidgets('Android: il comando per l\'APK', (tester) async {
      await _Harness().pump(tester, const LinkedDevicesPanel());
      await _open(tester);
      expect(find.text('flutter build apk --release'), findsOneWidget);
    });

    testWidgets('showQr: parte già dal QR, con l\'invito', (tester) async {
      final c = await _Harness().pump(
        tester,
        const LinkDeviceSheet(showQr: true),
      );
      await _ticks(tester);
      expect(find.byType(PairingQr), findsOneWidget);
      expect(c.read(pairingInviteProvider), isNotNull);
    });

    testWidgets('QR senza tailnet: porta anche gli indirizzi di casa, conto '
        'alla rovescia', (tester) async {
      final h = _Harness();
      final c = await h.pump(tester, const LinkedDevicesPanel());
      await _open(tester);
      await tester.tap(find.byKey(const ValueKey('devices.sheet.showQr')));
      await _ticks(tester);

      final invite = c.read(pairingInviteProvider)!;
      final qr = tester.widget<PairingQr>(find.byType(PairingQr));
      expect(qr.data, contains('invite=${invite.code}'));
      expect(qr.data, contains('host=192.168.0.103'));
      expect(
        find.text('Valido ancora 10:00 · un telefono solo'),
        findsOneWidget,
      );
      expect(find.textContaining('Solo sulla rete di casa'), findsOneWidget);
      // Il QR porta l'impronta: il telefono riconosce solo questo computer.
      expect(qr.data, contains('fp=${_tls.fingerprint}'));
      expect(find.textContaining('Collegamento cifrato'), findsOneWidget);
      expect(
        find.textContaining(formatPairingCode(invite.code)),
        findsOneWidget,
      );

      h.now = _t0.add(const Duration(minutes: 1, seconds: 30));
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.text('Valido ancora 8:30 · un telefono solo'),
        findsOneWidget,
      );
    });

    // Il QR portava la sola tailnet quando Tailscale era acceso: un
    // telefono sulla Wi-Fi di casa senza Tailscale non si collegava. Il TLS
    // si fissa sull'impronta del QR, non sull'indirizzo: il QR porta ogni
    // indirizzo, quelli di casa per primi.
    testWidgets('LAN e tailnet: il QR porta casa per prima e la tailnet come '
        'alternativa', (tester) async {
      await _Harness().pump(tester, const LinkedDevicesPanel(), tailnet: true);
      final link = await _scanQr(tester);
      expect(link.host, '192.168.0.103');
      expect(link.alternates, ['100.75.199.14:${link.port}']);
      expect(link.fingerprint, _tls.fingerprint);
    });

    testWidgets('solo tailnet: il QR porta quella, senza alternative', (
      tester,
    ) async {
      await _Harness().pump(
        tester,
        const LinkedDevicesPanel(),
        tailnet: true,
        lan: false,
      );
      final link = await _scanQr(tester);
      expect(link.host, '100.75.199.14');
      expect(link.alternates, isEmpty);
    });

    testWidgets('loopback e bridge docker non finiscono mai nel QR', (
      tester,
    ) async {
      await _Harness().pump(
        tester,
        const LinkedDevicesPanel(),
        interfaces: () async => [
          _FakeInterface('lo', ['127.0.0.1']),
          _FakeInterface('docker0', ['172.17.0.1']),
          _FakeInterface('tailscale0', ['100.75.199.14']),
          _FakeInterface('wlp11s0', ['192.168.0.103']),
        ],
      );
      final link = await _scanQr(tester);
      expect(link.host, '192.168.0.103');
      expect(link.alternates, ['100.75.199.14:${link.port}']);
      final data = tester.widget<PairingQr>(find.byType(PairingQr)).data;
      expect(data, isNot(contains('127.0.0.1')));
      expect(data, isNot(contains('172.17.0.1')));
    });

    // Il foglio dice la verità su dove funziona il QR che mostra: tre casi,
    // a seconda degli indirizzi che porta.
    group('cosa dice il foglio', () {
      testWidgets('LAN e tailnet: in casa la Wi-Fi, fuori casa Tailscale', (
        tester,
      ) async {
        final c = await _Harness().pump(
          tester,
          const LinkedDevicesPanel(),
          tailnet: true,
        );
        final link = await _scanQr(tester);
        final code = formatPairingCode(c.read(pairingInviteProvider)!.code);

        expect(
          find.text('In casa con la Wi-Fi · fuori casa con Tailscale'),
          findsOneWidget,
        );
        expect(
          find.text(
            'In casa basta che il telefono sia sulla stessa Wi-Fi di questo '
            'computer. Fuori casa deve avere Tailscale acceso, con lo stesso '
            'account.',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('anche qui in casa'), findsNothing);
        expect(find.byType(TailnetHealthNote), findsOneWidget);
        expect(
          find.text(
            'A mano: in casa 192.168.0.103:${link.port} · fuori casa '
            '100.75.199.14:${link.port} · codice $code',
          ),
          findsOneWidget,
        );
      });

      testWidgets('solo LAN: solo la rete di casa, niente Tailscale', (
        tester,
      ) async {
        final c = await _Harness().pump(tester, const LinkedDevicesPanel());
        final link = await _scanQr(tester);
        final code = formatPairingCode(c.read(pairingInviteProvider)!.code);

        expect(
          find.text(
            'Solo sulla rete di casa: per fuori casa accendi «Fuori casa» '
            'in Impostazioni → Telefoni',
          ),
          findsOneWidget,
        );
        expect(find.textContaining('Tailscale'), findsNothing);
        expect(find.byType(TailnetHealthNote), findsNothing);
        expect(
          find.text(
            'A mano: indirizzo 192.168.0.103:${link.port} · codice $code',
          ),
          findsOneWidget,
        );
      });

      testWidgets('col punto d\'incontro: fuori casa da lì, mai Tailscale', (
        tester,
      ) async {
        await _Harness().pump(
          tester,
          const LinkedDevicesPanel(),
          tailnet: true,
          relay: true,
        );
        final link = await _scanQr(tester);
        expect(
          find.text('In casa con la Wi-Fi · fuori casa dal punto d\'incontro'),
          findsOneWidget,
        );
        expect(find.textContaining('Tailscale'), findsNothing);
        expect(find.byType(TailnetHealthNote), findsNothing);
        expect(link.candidates.last, (host: 'relay.brainiac.invalid', port: 1));
      });

      testWidgets('solo tailnet: Tailscale sul telefono anche in casa', (
        tester,
      ) async {
        final c = await _Harness().pump(
          tester,
          const LinkedDevicesPanel(),
          tailnet: true,
          lan: false,
        );
        final link = await _scanQr(tester);
        final code = formatPairingCode(c.read(pairingInviteProvider)!.code);

        expect(
          find.text('Funziona solo con Tailscale acceso sul telefono'),
          findsOneWidget,
        );
        expect(
          find.text(
            'Questo computer non ha un indirizzo di casa: il telefono deve '
            'avere Tailscale acceso con lo stesso account, anche in casa.',
          ),
          findsOneWidget,
        );
        expect(find.byType(TailnetHealthNote), findsOneWidget);
        expect(
          find.text(
            'A mano: indirizzo 100.75.199.14:${link.port} · codice $code',
          ),
          findsOneWidget,
        );
      });
    });

    testWidgets('senza certificato: niente QR, e il perché', (tester) async {
      final h = _Harness();
      await h.pump(tester, const LinkedDevicesPanel(), identity: false);
      await _open(tester);
      await tester.tap(find.byKey(const ValueKey('devices.sheet.showQr')));
      await _ticks(tester);
      expect(find.byType(PairingQr), findsNothing);
      expect(find.textContaining('openssl'), findsOneWidget);
    });

    testWidgets('scaduto: niente QR morto, c\'è «Nuovo QR»', (tester) async {
      final h = _Harness();
      final c = await h.pump(tester, const LinkedDevicesPanel());
      await _open(tester);
      await tester.tap(find.byKey(const ValueKey('devices.sheet.showQr')));
      await _ticks(tester);
      final first = c.read(pairingInviteProvider)!.code;

      h.now = _t0.add(pairingInviteTtl);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(PairingQr), findsNothing);
      expect(find.text('Il QR è scaduto'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('devices.sheet.newQr')));
      await _ticks(tester);
      expect(find.byType(PairingQr), findsOneWidget);
      expect(c.read(pairingInviteProvider)!.code, isNot(first));
    });

    testWidgets('orecchio spento: lo dice prima, e «Ascolta dal telefono» lo '
        'accende sulla sorgente giusta', (tester) async {
      final h = _Harness();
      final c = await h.pump(
        tester,
        const LinkedDevicesPanel(),
        settings: const ExtendedAppSettings(
          autonomyLevel: AutonomyLevel.assisted,
        ),
      );
      await _open(tester);
      await tester.tap(find.byKey(const ValueKey('devices.sheet.showQr')));
      await _ticks(tester);

      expect(find.textContaining('L\'orecchio è spento'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('devices.sheet.listen')));
      await _ticks(tester);
      final settings = c.read(extendedSettingsProvider);
      expect(settings.micSource, MicSource.phone);
      expect(settings.ambientListeningEnabled, isTrue);
      expect(find.textContaining('L\'orecchio è spento'), findsNothing);
    });

    // Il primo telefono che si collega diventa la sorgente dell'orecchio:
    // con un telefono già collegato e il microfono di questo computer
    // scelto, il foglio lo dice prima; un collegamento di prima non conta.
    group('l\'avviso sul microfono di questo computer', () {
      Future<void> showQr(
        WidgetTester tester,
        List<LinkedDevice> devices,
      ) async {
        await _Harness().pump(
          tester,
          const LinkedDevicesPanel(),
          settings: ExtendedAppSettings(
            autonomyLevel: AutonomyLevel.proactive,
            linkedDevices: devices,
          ),
        );
        await _open(tester);
        await tester.tap(find.byKey(const ValueKey('devices.sheet.showQr')));
        await _ticks(tester);
      }

      testWidgets('con un telefono già collegato c\'è', (tester) async {
        await showQr(tester, [_device('a1', 'iPhone di Genna')]);
        expect(find.textContaining('non dai telefoni'), findsOneWidget);
      });

      testWidgets('coi soli collegamenti di prima no: quello che colleghi è '
          'il primo', (tester) async {
        await showQr(tester, [_device('b2', 'telefono', legacy: true)]);
        expect(find.textContaining('non dai telefoni'), findsNothing);
      });
    });

    testWidgets('il telefono si appaia: passo 3 col suo nome, poi «sta '
        'trasmettendo»', (tester) async {
      final h = _Harness();
      final c = await h.pump(tester, const LinkedDevicesPanel());
      await _open(tester);
      await tester.tap(find.byKey(const ValueKey('devices.sheet.showQr')));
      await _ticks(tester);

      final pixel = _device('c3', 'Pixel 8');
      h.paired.add(pixel);
      await _ticks(tester);
      expect(find.text('Collegato: Pixel 8'), findsOneWidget);
      // Il foglio parte da Android: il pulsante è quello del telefono Android.
      expect(
        find.textContaining('premi «Trasmetti al desktop»'),
        findsOneWidget,
      );

      h.streaming.add('c3');
      await _ticks(tester);
      expect(find.textContaining('Sta trasmettendo'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('devices.sheet.done')));
      await tester.pumpAndSettle();
      expect(find.byType(LinkDeviceSheet), findsNothing);
      // L'invito l'ha speso il telefono: il foglio non lo tocca.
      expect(c.read(pairingInviteProvider), isNotNull);
    });

    testWidgets('chiuso senza appaiare: l\'invito è ritirato', (tester) async {
      final c = await _Harness().pump(tester, const LinkedDevicesPanel());
      await _open(tester);
      await tester.tap(find.byKey(const ValueKey('devices.sheet.showQr')));
      await _ticks(tester);
      expect(c.read(pairingInviteProvider), isNotNull);

      await tester.tapAt(const Offset(5, 5)); // fuori dal dialogo
      await tester.pumpAndSettle();
      expect(find.byType(LinkDeviceSheet), findsNothing);
      expect(c.read(pairingInviteProvider), isNull);
    });
  });

  group('seenAgo', () {
    test('parla come una persona', () {
      expect(seenAgo(_t0, _t0.add(const Duration(seconds: 30))), 'adesso');
      expect(seenAgo(_t0, _t0.add(const Duration(minutes: 5))), '5 min fa');
      expect(seenAgo(_t0, _t0.add(const Duration(hours: 1))), '1 ora fa');
      expect(seenAgo(_t0, _t0.add(const Duration(hours: 3))), '3 ore fa');
      expect(seenAgo(_t0, _t0.add(const Duration(days: 1))), 'ieri');
      expect(seenAgo(_t0, _t0.add(const Duration(days: 4))), '4 giorni fa');
    });
  });
}
