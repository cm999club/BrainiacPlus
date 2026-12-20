import 'dart:async';

import 'package:brainiac_plus/core/services/device_link/device_link_server.dart';
import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/devices/target/device_target.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

LinkedDevice _phone(String id, {bool legacy = false}) => LinkedDevice(
  id: id,
  name: 'telefono $id',
  platform: DevicePlatform.android,
  token: 'tok-$id',
  pairedAt: DateTime(2026, 11, 5),
  legacy: legacy,
);

/// Un server che dice a mano quali dispositivi hanno una sessione aperta.
class _FakeServer extends DeviceLinkServer {
  _FakeServer()
    : super(
        bindAddresses: const [],
        devices: () => const [],
        invite: () => null,
        onPaired: (_) async {},
      );

  final _changes = StreamController<void>.broadcast();
  var online = <String>{};

  @override
  Set<String> get sessionDeviceIds => online;

  @override
  Stream<void> get sessionChanges => _changes.stream;

  final requests = <(String, String, Map<String, Object?>)>[];

  @override
  Future<Map<String, Object?>> request(
    String deviceId,
    String method,
    Map<String, Object?> params, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    requests.add((deviceId, method, params));
    return {'ok': true};
  }

  void set(Set<String> ids) {
    online = ids;
    _changes.add(null);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('DeviceTarget', () {
    test('il PC è il default e si scrive «pc»', () {
      expect(DeviceTarget.pc.isPc, isTrue);
      expect(DeviceTarget.pc.toJson(), 'pc');
      expect(DeviceTarget.fromJson('pc'), DeviceTarget.pc);
    });

    test('un telefono si scrive col suo id e torna uguale', () {
      const phone = DeviceTarget.phone('7f3a9c1e');
      expect(phone.isPc, isFalse);
      expect(phone.toJson(), '7f3a9c1e');
      expect(DeviceTarget.fromJson('7f3a9c1e'), phone);
      expect(phone, const DeviceTarget.phone('7f3a9c1e'));
      expect(phone, isNot(DeviceTarget.pc));
    });

    test('ciò che non si capisce è il PC', () {
      for (final junk in [null, '', '  ', 7, <String>[]]) {
        expect(DeviceTarget.fromJson(junk), DeviceTarget.pc, reason: '$junk');
      }
    });
  });

  group('DeviceTargetController', () {
    test('parte dal PC', () async {
      final c = DeviceTargetController();
      await c.loaded;
      expect(c.state, DeviceTarget.pc);
    });

    test('la scelta si ricorda al riavvio', () async {
      final first = DeviceTargetController();
      await first.loaded;
      await first.select(const DeviceTarget.phone('a1'));
      expect(first.state, const DeviceTarget.phone('a1'));

      final second = DeviceTargetController();
      await second.loaded;
      expect(second.state, const DeviceTarget.phone('a1'));
    });

    test('scollegato il dispositivo, si torna al PC (e si ricorda)', () async {
      final c = DeviceTargetController();
      await c.loaded;
      await c.select(const DeviceTarget.phone('a1'));

      await c.reconcile({'b2'});
      expect(c.state, DeviceTarget.pc);

      final again = DeviceTargetController();
      await again.loaded;
      expect(again.state, DeviceTarget.pc);
    });

    test('un dispositivo ancora collegato resta il bersaglio', () async {
      final c = DeviceTargetController();
      await c.loaded;
      await c.select(const DeviceTarget.phone('a1'));
      await c.reconcile({'a1', 'b2'});
      expect(c.state, const DeviceTarget.phone('a1'));
    });

    test('il bersaglio salvato di un dispositivo sparito non si carica '
        'come bersaglio vivo', () async {
      SharedPreferences.setMockInitialValues({'device_target_v1': 'sparito'});
      final c = DeviceTargetController();
      await c.loaded;
      await c.reconcile({'a1'});
      expect(c.state, DeviceTarget.pc);
    });
  });

  group('provider', () {
    ProviderContainer container({
      required List<LinkedDevice> devices,
      required _FakeServer server,
    }) {
      final c = ProviderContainer(
        overrides: [
          extendedSettingsProvider.overrideWith(
            (ref) => _Seed(ExtendedAppSettings(linkedDevices: devices)),
          ),
          deviceLinkServerProvider.overrideWithValue(server),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test(
      'online = i dispositivi con una sessione aperta, e segue il server',
      () async {
        final server = _FakeServer();
        final c = container(devices: [_phone('a1')], server: server);
        final seen = <Set<String>>[];
        c.listen(onlinePhonesProvider, (_, next) {
          if (next.valueOrNull case final ids?) seen.add(ids);
        }, fireImmediately: true);
        await Future<void>.delayed(Duration.zero);
        expect(c.read(onlinePhonesProvider).valueOrNull, <String>{});

        server.set({'a1'});
        await Future<void>.delayed(Duration.zero);
        expect(c.read(onlinePhonesProvider).valueOrNull, {'a1'});

        server.set({});
        await Future<void>.delayed(Duration.zero);
        expect(c.read(onlinePhonesProvider).valueOrNull, <String>{});
      },
    );

    test('i telefoni scegliibili sono solo quelli v2: il collegamento di '
        'prima non apre sessioni', () {
      final server = _FakeServer();
      final c = container(
        devices: [_phone('a1'), _phone('old', legacy: true)],
        server: server,
      );
      expect([for (final d in c.read(targetDevicesProvider)) d.id], ['a1']);
    });

    test(
      'l\'agente ha il telefono solo se è il bersaglio ed è collegato',
      () async {
        final server = _FakeServer();
        final c = container(devices: [_phone('a1')], server: server);
        final target = c.read(agentPhoneTargetProvider);
        await c.read(deviceTargetProvider.notifier).loaded;

        expect(target(), isNull, reason: 'bersaglio: il PC');

        await c
            .read(deviceTargetProvider.notifier)
            .select(const DeviceTarget.phone('a1'));
        final phone = target();
        expect(phone, isNotNull);
        expect(phone!.name, 'telefono a1');
        await phone.call('phone.list', {'path': ''});
        expect(server.requests.single.$1, 'a1');
        expect(server.requests.single.$2, 'phone.list');

        await c
            .read(deviceTargetProvider.notifier)
            .select(const DeviceTarget.phone('sparito'));
        expect(target(), isNull, reason: 'dispositivo non più collegato');

        await c.read(deviceTargetProvider.notifier).select(DeviceTarget.pc);
        expect(target(), isNull);
      },
    );

    test('togliere il dispositivo dalle impostazioni riporta il bersaglio al '
        'PC', () async {
      final server = _FakeServer();
      final c = container(devices: [_phone('a1')], server: server);
      c.listen(deviceTargetSyncProvider, (_, _) {});
      final target = c.read(deviceTargetProvider.notifier);
      await target.loaded;
      await target.select(const DeviceTarget.phone('a1'));
      expect(c.read(deviceTargetProvider), const DeviceTarget.phone('a1'));

      final settings = c.read(extendedSettingsProvider);
      await c
          .read(extendedSettingsProvider.notifier)
          .setSettings(settings.copyWith(linkedDevices: []));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(c.read(deviceTargetProvider), DeviceTarget.pc);
    });
  });
}
