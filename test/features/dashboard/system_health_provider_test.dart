import 'package:brainiac_plus/core/services/notification_service.dart';
import 'package:brainiac_plus/features/dashboard/controllers/storage_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_health_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/notification_service_test.dart'
    show FakeSystemNotifier;

SystemMetrics _metrics({double memory = 40, double cpu = 10}) => SystemMetrics(
  cpuUsage: cpu,
  memoryUsage: memory,
  diskUsage: 50,
  totalMemoryMB: 64000,
  usedMemoryMB: (64000 * memory / 100).round(),
  freeMemoryMB: (64000 * (100 - memory) / 100).round(),
  totalDiskGB: 200,
  usedDiskGB: 100,
  freeDiskGB: 100,
  lastUpdate: DateTime(2026),
);

MountPoint _mount(String path, int percent) => MountPoint(
  device: '/dev/fake',
  fsType: 'ext4',
  size: '200G',
  used: '${percent * 2}G',
  available: '${(100 - percent) * 2}G',
  percentage: percent,
  mountPoint: path,
);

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

void main() {
  late FakeSystemNotifier notifier;
  late ProviderContainer container;

  setUp(() {
    notifier = FakeSystemNotifier();
    container = ProviderContainer(
      overrides: [
        systemNotifierProvider.overrideWithValue(notifier),
        extendedSettingsProvider.overrideWith(
          (ref) => _FixedSettings(const ExtendedAppSettings()),
        ),
      ],
    );
    addTearDown(container.dispose);
  });

  test('tre giri sopra soglia = una sola notifica', () async {
    final guard = container.read(systemHealthProvider.notifier);
    final mounts = [_mount('/home', 94)];

    await guard.observe(_metrics(), mounts);
    await guard.observe(_metrics(), mounts);
    await guard.observe(_metrics(), mounts);

    expect(notifier.shown, hasLength(1));
    expect(notifier.shown.single.$1, contains('Disco /home'));
    expect(notifier.shown.single.$2, contains('94%'));
    // E il verdetto resta esposto: il Core continua a mostrarlo.
    expect(container.read(systemHealthProvider), hasLength(1));
  });

  test(
    'rientrato e risalito = due notifiche, perché sono due eventi',
    () async {
      final guard = container.read(systemHealthProvider.notifier);

      await guard.observe(_metrics(), [_mount('/', 88)]);
      await guard.observe(_metrics(), [_mount('/', 70)]);
      await guard.observe(_metrics(), [_mount('/', 91)]);

      expect(notifier.shown, hasLength(2));
    },
  );

  test('sotto soglia nessuna notifica e nessun verdetto', () async {
    final guard = container.read(systemHealthProvider.notifier);
    await guard.observe(_metrics(memory: 55), [_mount('/', 61)]);

    expect(notifier.shown, isEmpty);
    expect(container.read(systemHealthProvider), isEmpty);
  });

  test('la memoria satura si annuncia con i giga liberi', () async {
    final guard = container.read(systemHealthProvider.notifier);
    await guard.observe(_metrics(memory: 96), const []);

    expect(notifier.shown, hasLength(1));
    expect(notifier.shown.single.$2, contains('GB liberi'));
  });

  test(
    'con «Notifiche di sistema» spento tace il desktop, non il Core',
    () async {
      final silent = ProviderContainer(
        overrides: [
          systemNotifierProvider.overrideWithValue(notifier),
          extendedSettingsProvider.overrideWith(
            (ref) => _FixedSettings(
              const ExtendedAppSettings(notificationsEnabled: false),
            ),
          ),
        ],
      );
      addTearDown(silent.dispose);
      final guard = silent.read(systemHealthProvider.notifier);

      await guard.observe(_metrics(), [_mount('/home', 94)]);

      // L'interruttore spegne l'avviso del sistema operativo…
      expect(notifier.shown, isEmpty);
      // …ma il verdetto resta: la riga del Core continua a mostrarlo.
      expect(silent.read(systemHealthProvider), hasLength(1));
    },
  );
}
