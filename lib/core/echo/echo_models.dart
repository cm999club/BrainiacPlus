/// How an Echo is opened to hassmic, from the easiest.
enum EchoEffort {
  /// Its own micro-USB port.
  usb,

  /// The case has to be opened, no soldering.
  open,

  /// Wires soldered on the board.
  solder,
}

/// An Echo that hassmic runs on. [code] is the model written under the
/// device; [tested] false where the project calls its port unfinished.
class EchoModel {
  const EchoModel(this.name, this.code, this.effort, {this.tested = true});

  final String name;
  final String code;
  final EchoEffort effort;
  final bool tested;
}

/// The table of the project's README, read on 2026-12-21.
const kEchoModels = [
  EchoModel('Echo Dot 2 (2016)', 'RS03QR', EchoEffort.usb),
  EchoModel('Echo Input (2018)', 'C1125P', EchoEffort.usb),
  EchoModel('Echo Show 5 gen 1 (2019)', 'H23K37', EchoEffort.usb),
  EchoModel('Echo Show 5 gen 2 (2021)', 'C76N8S', EchoEffort.usb),
  EchoModel('Echo Show 8 gen 1 (2019)', 'C7H6N3', EchoEffort.usb),
  EchoModel('Echo Show 8 gen 2 (2021)', 'A8H3N2', EchoEffort.usb),
  EchoModel('Echo Dot 3 (2018)', 'D9N29T', EchoEffort.open),
  EchoModel('Echo 2 (2017)', 'XC56PY', EchoEffort.solder),
  EchoModel('Echo Dot 4 (2020)', 'B7W64E', EchoEffort.solder, tested: false),
  EchoModel('Echo 4 (2020)', 'L4S3RE', EchoEffort.solder, tested: false),
  EchoModel('Echo Dot 5 (2022)', 'C2N6L4', EchoEffort.solder, tested: false),
];

/// Models that look like a supported one and are not.
const kEchoNotSupported = ['C78MP8', '36EBT3'];

final Uri kEchoProjectUrl = Uri.parse(
  'https://github.com/Gamer92000/echo-dot-assist',
);

final Uri kEchoInstallUrl = Uri.parse(
  'https://github.com/Gamer92000/echo-dot-assist/wiki/Install-and-setup',
);
