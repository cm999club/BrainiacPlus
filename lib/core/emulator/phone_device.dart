import 'android_devices.dart';

/// A physical phone on USB or Wi-Fi debugging, or an emulator running on this
/// machine. The panel treats them differently: touches reach an emulator
/// through its gRPC console, a physical phone only through adb.
enum PhoneKind { physical, emulator }

/// A phone the panel may show: an [AdbDevice] in state `device`, classified.
class PhoneDevice {
  final String serial;
  final PhoneKind kind;

  /// The `model:` adb reports, e.g. `ABR-NX1`; null when adb gave none.
  final String? model;

  const PhoneDevice({required this.serial, required this.kind, this.model});

  bool get isPhysical => kind == PhoneKind.physical;

  String get label => model?.replaceAll('_', ' ') ?? serial;

  @override
  bool operator ==(Object other) =>
      other is PhoneDevice &&
      other.serial == serial &&
      other.kind == kind &&
      other.model == model;

  @override
  int get hashCode => Object.hash(serial, kind, model);

  @override
  String toString() => 'PhoneDevice($serial, $kind, ${model ?? '-'})';
}

/// `emulator-NNNN` is an emulator; every other serial is a phone.
PhoneKind phoneKindOf(AdbDevice device) =>
    device.isEmulator ? PhoneKind.emulator : PhoneKind.physical;

final _safeSerial = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]*$');

/// Whether [serial] can be passed to adb as `-s <serial>` without
/// surprises. The argument list never goes through a shell, but adb reads a
/// leading dash as an option and a serial comes from output we do not
/// control, so anything odd is left out of the panel.
bool isUsableSerial(String serial) => _safeSerial.hasMatch(serial);

/// The phones the panel shows: only the devices adb reports in state
/// `device`. `unauthorized` (the phone has not accepted this computer),
/// `offline`, `recovery`, `sideload` and the rest are left out.
List<PhoneDevice> readyPhones(Iterable<AdbDevice> devices) => [
  for (final d in devices)
    if (d.ready && isUsableSerial(d.serial))
      PhoneDevice(serial: d.serial, kind: phoneKindOf(d), model: d.model),
];
