/// The Echos that echo-dot-assist runs on: what each looks like, how it is
/// opened, where its own instructions are. Read from the project's pages on
/// 2026-12-29 (README, `devices/MODELS.md` and each model's page).
library;

/// How an Echo is opened to hassmic, from the easiest.
enum EchoEffort {
  /// Its own micro-USB port, closed as it is.
  usb,

  /// The case is opened, and wires go on the board.
  solder,
}

/// The body of an Echo: what its picture draws.
enum EchoShape {
  flat,
  puck,
  fabricPuck,
  tower,
  ball,
  bigBall,
  screen5,
  screen8,
}

/// Who opens the way in. Never this app.
enum EchoUnlock {
  /// By hand, as the model's XDA thread says; `setup.sh` checks and goes on.
  thread,

  /// `setup.sh` runs gamer-firebreak itself, asking at every step.
  setup,

  /// Everything by hand, from the model's page: no guided setup yet.
  page,
}

/// The wire of a cut USB cable.
enum EchoWire { black, white, green, red }

/// Where the three wires go on the board. A name printed there, or one of
/// the places of the Echo Dot 5's nine unnamed pads.
class EchoPads {
  const EchoPads({
    required this.ground,
    required this.minus,
    required this.plus,
    this.never,
  });

  final String ground;
  final String minus;
  final String plus;

  /// A pad beside them with a voltage on it: to cover before starting.
  final String? never;

  /// The Echo Dot 5's pads have no names: these stand for their places,
  /// which the page says in words.
  static const centre = '@centre';
  static const below = '@below';
  static const belowLeft = '@belowLeft';
}

/// An Echo that hassmic runs on.
class EchoModel {
  const EchoModel(
    this.name,
    this.year,
    this.code,
    this.codename,
    this.shape, {
    this.unlock = EchoUnlock.thread,
    this.thread,
    this.pads,
    this.tested = true,
  });

  /// As the Echo calls itself on the network, before the end of its MAC.
  final String name;
  final int year;

  /// The model written under the device.
  final String code;

  /// The project's name for it: its page, and what `setup.sh` takes.
  final String codename;
  final EchoShape shape;
  final EchoUnlock unlock;

  /// The XDA thread of its unlock, for [EchoUnlock.thread].
  final String? thread;

  /// Null where the micro-USB port is enough.
  final EchoPads? pads;

  /// False where the project calls its port unfinished.
  final bool tested;

  EchoEffort get effort => pads == null ? EchoEffort.usb : EchoEffort.solder;

  Uri get page =>
      Uri.parse('$kEchoProjectUrl/blob/main/devices/$codename/README.md');

  Uri? get threadUrl => thread == null
      ? null
      : Uri.parse(
          'https://xdaforums.com/t/unlock-root-twrp-unbrick-amazon-$thread/',
        );

  /// The one command of the guided setup; null where there is none.
  String? get setupCommand =>
      unlock == EchoUnlock.page ? null : 'scripts/setup.sh $codename';
}

/// From the easiest to the hardest, the unfinished ones last.
const kEchoModels = [
  EchoModel(
    'Echo Dot 2',
    2016,
    'RS03QR',
    'biscuit',
    EchoShape.puck,
    thread: 'echo-dot-2nd-gen-2016-biscuit.4761416',
  ),
  EchoModel(
    'Echo Input',
    2018,
    'C1125P',
    'cupcake',
    EchoShape.flat,
    thread: 'echo-input-2018-cupcake.4797603',
  ),
  EchoModel(
    'Echo Show 5',
    2019,
    'H23K37',
    'checkers',
    EchoShape.screen5,
    thread: 'echo-show-5-1st-gen-2019-checkers.4762900',
  ),
  EchoModel(
    'Echo Show 5 2nd gen',
    2021,
    'C76N8S',
    'cronos',
    EchoShape.screen5,
    thread: 'echo-show-5-2nd-gen-2021-cronos.4772596',
  ),
  EchoModel(
    'Echo Show 8',
    2019,
    'C7H6N3',
    'crown',
    EchoShape.screen8,
    thread: 'echo-show-8-1st-gen-2019-crown.4766687',
  ),
  EchoModel(
    'Echo Show 8 2nd gen',
    2021,
    'A8H3N2',
    'athena',
    EchoShape.screen8,
    thread: 'echo-show-8-2nd-gen-2021-athena.4804958',
  ),
  EchoModel(
    'Echo Dot 3',
    2018,
    'D9N29T',
    'donut',
    EchoShape.fabricPuck,
    thread: 'echo-dot-3rd-gen-2018-donut.4801400',
    pads: EchoPads(ground: 'TM3', minus: 'TM4', plus: 'TM5'),
  ),
  EchoModel(
    'Echo 2',
    2017,
    'XC56PY',
    'radar',
    EchoShape.tower,
    thread: 'echo-2nd-gen-2017-radar.4801290',
    pads: EchoPads(ground: 'TP13', minus: 'TP14', plus: 'TP15'),
  ),
  EchoModel(
    'Echo Dot 4',
    2020,
    'B7W64E',
    'brownie',
    EchoShape.ball,
    unlock: EchoUnlock.setup,
    pads: EchoPads(ground: 'TM92', minus: 'TM49', plus: 'TM48', never: 'TM91'),
  ),
  EchoModel(
    'Echo Dot 5',
    2022,
    'C2N6L4',
    'cannoli',
    EchoShape.ball,
    unlock: EchoUnlock.setup,
    pads: EchoPads(
      ground: EchoPads.centre,
      minus: EchoPads.below,
      plus: EchoPads.belowLeft,
    ),
    tested: false,
  ),
  EchoModel(
    'Echo 4',
    2020,
    'L4S3RE',
    'laser',
    EchoShape.bigBall,
    unlock: EchoUnlock.page,
    pads: EchoPads(ground: 'TM6', minus: 'TM2', plus: 'TM1'),
    tested: false,
  ),
];

/// The other Echos, by the code under them: the project does not run on these.
const kEchoNotSupported = {
  'C78MP8': 'Echo Dot 3 (2019–20)',
  '36EBT3': 'Echo Dot 3 with clock',
  'MW46WB': 'Echo Show (2017)',
  'ZE39KL': 'Echo Plus (2017)',
  'VN94DQ': 'Echo Spot (2017)',
  'L9D29R': 'Echo Plus 2 (2018)',
  'DW84JL': 'Echo Show 2 (2018)',
  'R9P2A5': 'Echo 3 (2019)',
  'O2T2V3': 'Echo Studio (2019)',
  'C77A68': 'Echo Flex (2019)',
  'RA73E6': 'Echo Input Portable (2019)',
  'B7W644': 'Echo Dot 4 with clock (2020)',
  'T4E4AT': 'Echo Show 10 (2021)',
  'H6Y2A5': 'Echo Show 15 (2021)',
  'C4E8S3': 'Echo Dot 5 with clock (2022)',
  'C2H4R9': 'Echo Pop (2023)',
  'H97N6S': 'Echo Show 5 3rd gen (2023)',
  'R85SD6': 'Echo Show 8 3rd gen (2023)',
  'G6A87E': 'Echo Hub (2024)',
  'BV84J9': 'Echo Spot 2 (2024)',
  'CP38RE': 'Echo Show 15 2nd gen (2024)',
  'SY7323': 'Echo Show 21 (2024)',
  'MA49CA': 'Echo Dot Max (2025)',
  'P8Z7MN': 'Echo Studio 2 (2025)',
  'MD6NE4': 'Echo Show 8 4th gen (2025)',
  'E78T24': 'Echo Show 11 (2025)',
};

/// The two that look like an Echo Dot 3 (2018), the mistake to avoid.
const kEchoLookAlikes = ['C78MP8', '36EBT3'];

/// What the code typed by the person says about their Echo.
sealed class EchoCodeAnswer {
  const EchoCodeAnswer();
}

/// Not six letters and digits yet.
class EchoCodeShort extends EchoCodeAnswer {
  const EchoCodeShort();
}

class EchoCodeKnown extends EchoCodeAnswer {
  const EchoCodeKnown(this.model);
  final EchoModel model;
}

class EchoCodeRefused extends EchoCodeAnswer {
  const EchoCodeRefused(this.name);
  final String name;
}

class EchoCodeUnknown extends EchoCodeAnswer {
  const EchoCodeUnknown();
}

/// Reads a model code as people copy it: any case, spaces and dashes.
EchoCodeAnswer readEchoCode(String typed) {
  final code = typed.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
  if (code.length < 6) return const EchoCodeShort();
  for (final m in kEchoModels) {
    if (m.code == code) return EchoCodeKnown(m);
  }
  final name = kEchoNotSupported[code];
  return name == null ? const EchoCodeUnknown() : EchoCodeRefused(name);
}

/// The model behind what an Echo says of itself: «Echo Dot 3 (donut)» from
/// the device, «Echo Dot 3 5695c4» from the network. Null when it does not
/// say (renamed, or a model added after this list).
EchoModel? echoModelOf(String said) {
  final text = said.toLowerCase();
  EchoModel? best;
  for (final m in kEchoModels) {
    if (text.contains('(${m.codename})')) return m;
    final name = m.name.toLowerCase();
    if (!text.startsWith(name)) continue;
    // «Echo 2» is not «Echo 2017…»: the name ends there or at a space.
    if (text.length > name.length && text[name.length] != ' ') continue;
    if (best == null || m.name.length > best.name.length) best = m;
  }
  return best;
}

final Uri kEchoProjectUrl = Uri.parse(
  'https://github.com/Gamer92000/echo-dot-assist',
);

final Uri kEchoInstallUrl = Uri.parse(
  'https://github.com/Gamer92000/echo-dot-assist/wiki/Install-and-setup',
);

/// Finishing from Windows an Echo that is unlocked already.
final Uri kEchoWindowsUrl = Uri.parse(
  'https://github.com/Gamer92000/echo-dot-assist/blob/main/docs/WINDOWS.md',
);

/// The holder that presses the wires on an Echo Dot 3 instead of solder.
final Uri kEchoDot3HolderUrl = Uri.parse(
  'https://www.printables.com/model/1904685-echo-dot-3-donut-pogo-pin-holder-for-tm3-tm4-tm5-s',
);

const kEchoCloneCommand =
    'git clone https://github.com/Gamer92000/echo-dot-assist.git && '
    'cd echo-dot-assist';
