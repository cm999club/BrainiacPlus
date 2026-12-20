import 'dart:async';

import 'package:brainiac_plus/core/services/device_link/linked_device.dart';
import 'package:brainiac_plus/features/devices/providers/device_link_providers.dart';
import 'package:brainiac_plus/features/devices/target/device_target.dart';
import 'package:brainiac_plus/features/devices/widgets/device_target_selector.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Seed extends ExtendedSettingsController {
  _Seed(ExtendedAppSettings s) : super(ExtendedSettingsStorage()) {
    state = s;
  }
}

LinkedDevice _phone(String id, String name, {bool legacy = false}) =>
    LinkedDevice(
      id: id,
      name: name,
      platform: DevicePlatform.android,
      token: 'tok-$id',
      pairedAt: DateTime(2026, 11, 5),
      legacy: legacy,
    );

/// Gli eventi del flusso arrivano da microtask: un solo pump li lascia in
/// coda.
Future<void> emit(WidgetTester tester, Set<String> ids) async {
  _online.add(ids);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}

late StreamController<Set<String>> _online;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ProviderContainer> pump(
    WidgetTester tester,
    List<LinkedDevice> devices, {
    bool compact = false,
  }) async {
    _online = StreamController<Set<String>>.broadcast();
    addTearDown(_online.close);
    final container = ProviderContainer(
      overrides: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Seed(ExtendedAppSettings(linkedDevices: devices)),
        ),
        onlinePhonesProvider.overrideWith((ref) => _online.stream),
      ],
    );
    addTearDown(container.dispose);
    await container.read(deviceTargetProvider.notifier).loaded;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Center(child: DeviceTargetSelector(compact: compact)),
          ),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  testWidgets('senza telefoni collegati non si vede', (tester) async {
    await pump(tester, []);
    expect(find.byKey(const ValueKey('device.target')), findsNothing);
  });

  testWidgets('il collegamento di prima non basta a farlo comparire', (
    tester,
  ) async {
    await pump(tester, [_phone('old', 'telefono', legacy: true)]);
    expect(find.byKey(const ValueKey('device.target')), findsNothing);
  });

  testWidgets('con un telefono: si vede, e dice «PC» finché non scegli', (
    tester,
  ) async {
    await pump(tester, [_phone('a1', 'Pixel')]);
    expect(find.byKey(const ValueKey('device.target')), findsOneWidget);
    expect(find.text('PC'), findsOneWidget);
  });

  testWidgets('il menu elenca il PC e i telefoni, con chi è online', (
    tester,
  ) async {
    await pump(tester, [_phone('a1', 'Pixel'), _phone('b2', 'Tablet')]);
    await emit(tester, {'a1'});
    await tester.tap(find.byKey(const ValueKey('device.target')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('device.target.pc')), findsOneWidget);
    expect(find.byKey(const ValueKey('device.target.a1')), findsOneWidget);
    expect(find.byKey(const ValueKey('device.target.b2')), findsOneWidget);
    expect(find.text('online'), findsOneWidget);
    expect(find.text('non raggiungibile'), findsOneWidget);
  });

  testWidgets('scegliere un telefono lo fa il bersaglio, e il chip ne dice '
      'il nome', (tester) async {
    final c = await pump(tester, [_phone('a1', 'Pixel')]);
    await emit(tester, {'a1'});
    await tester.tap(find.byKey(const ValueKey('device.target')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('device.target.a1')));
    await tester.pumpAndSettle();

    expect(c.read(deviceTargetProvider), const DeviceTarget.phone('a1'));
    expect(find.text('Pixel'), findsOneWidget);
    expect(find.text('PC'), findsNothing);
  });

  testWidgets('tornare al PC dal menu', (tester) async {
    final c = await pump(tester, [_phone('a1', 'Pixel')]);
    await c
        .read(deviceTargetProvider.notifier)
        .select(const DeviceTarget.phone('a1'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('device.target')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('device.target.pc')));
    await tester.pumpAndSettle();
    expect(c.read(deviceTargetProvider), DeviceTarget.pc);
  });

  testWidgets('un telefono bersaglio che non risponde lo dice sul chip', (
    tester,
  ) async {
    final c = await pump(tester, [_phone('a1', 'Pixel')]);
    await c
        .read(deviceTargetProvider.notifier)
        .select(const DeviceTarget.phone('a1'));
    await emit(tester, <String>{});
    expect(find.byKey(const ValueKey('device.target.offline')), findsOneWidget);

    await emit(tester, {'a1'});
    expect(find.byKey(const ValueKey('device.target.offline')), findsNothing);
  });

  testWidgets('in versione stretta il chip mostra solo l\'icona', (
    tester,
  ) async {
    await pump(tester, [_phone('a1', 'Pixel')], compact: true);
    expect(find.byKey(const ValueKey('device.target')), findsOneWidget);
    expect(find.text('PC'), findsNothing);
  });
}
