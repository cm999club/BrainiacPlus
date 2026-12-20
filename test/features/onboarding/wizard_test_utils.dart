import 'package:brainiac_plus/core/providers/linux_desktop_integration_provider.dart';
import 'package:brainiac_plus/core/services/linux_desktop_integration.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';

/// Finti condivisi dai test del wizard: stesse forme già usate da
/// system_tab_test (controller reali con storage nullo e stato
/// imposto — il contratto pubblico resta quello vero).
class NullSettingsStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;

  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class FixedSettings extends ExtendedSettingsController {
  FixedSettings(ExtendedAppSettings initial) : super(NullSettingsStorage()) {
    state = initial;
  }
}

class FixedAutostartController extends LinuxAutostartController {
  FixedAutostartController(LinuxAutostartResult? initial)
    : super(LinuxDesktopIntegration(), isLinux: true) {
    state = initial;
  }
}
