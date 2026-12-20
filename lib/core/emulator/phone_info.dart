import 'dart:io';

import 'emulator_controller.dart' show RunProcess;
import 'phone_device.dart';
import 'phone_process.dart';

/// The system properties the Info tab shows, with the label each one has on
/// the panel. Fixed keys only: nothing the user types reaches `getprop`.
const kPhoneInfoProps = <String, String>{
  'ro.product.manufacturer': 'Produttore',
  'ro.product.model': 'Modello',
  'ro.build.version.release': 'Android',
  'ro.build.version.sdk': 'API',
  'ro.product.cpu.abi': 'Architettura',
};

/// Reads the [kPhoneInfoProps] of one physical phone over adb (`shell getprop
/// KEY`), through the injectable runner. A property that cannot be read is
/// left out of the answer; nothing here throws.
class PhoneInfo {
  final String serial;
  final String adb;
  final RunProcess _run;

  PhoneInfo({required this.serial, this.adb = 'adb', RunProcess? run})
    : _run = run ?? Process.run {
    if (!isUsableSerial(serial)) {
      throw ArgumentError.value(serial, 'serial', 'not a usable adb serial');
    }
  }

  /// The label → value pairs that could be read, in [kPhoneInfoProps] order.
  Future<Map<String, String>> read() async {
    final out = <String, String>{};
    for (final entry in kPhoneInfoProps.entries) {
      try {
        final r = await withAdbTimeout(
          () => _run(adb, ['-s', serial, 'shell', 'getprop', entry.key]),
        );
        final value = '${r.stdout}'.trim();
        if (r.exitCode == 0 && value.isNotEmpty) out[entry.value] = value;
      } catch (_) {
        // A property adb cannot read is left out.
      }
    }
    return out;
  }
}
