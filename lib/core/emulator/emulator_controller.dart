import 'dart:async';
import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'android_devices.dart';
import 'emulator_wire.dart';

enum EmulatorPhase { off, booting, on, error }

/// «Physical size: 1080x2400» (an «Override size» line wins when present).
Size? parseWmSize(String output) {
  Size? physical, override;
  for (final line in output.split('\n')) {
    final m = RegExp(r'(\d+)x(\d+)').firstMatch(line);
    if (m == null) continue;
    final s = Size(double.parse(m.group(1)!), double.parse(m.group(2)!));
    if (line.contains('Override')) {
      override = s;
    } else {
      physical ??= s;
    }
  }
  return override ?? physical;
}

/// The one Android emulator of BrainiacPlus. App-wide, not per project:
/// started from one project, it is already on in the next one.
class EmulatorState {
  final EmulatorPhase phase;
  final String? avd;
  final String? serial;

  /// Loopback gRPC port (token-protected), for the embedded screen.
  final int? grpcPort;
  final String? message;
  final List<String> avds;

  const EmulatorState({
    this.phase = EmulatorPhase.off,
    this.avd,
    this.serial,
    this.grpcPort,
    this.message,
    this.avds = const [],
  });

  bool get isOn => phase == EmulatorPhase.on;

  EmulatorState copyWith({
    EmulatorPhase? phase,
    String? avd,
    String? serial,
    int? grpcPort,
    String? message,
    List<String>? avds,
    bool clear = false,
  }) => EmulatorState(
    phase: phase ?? this.phase,
    avd: clear ? null : (avd ?? this.avd),
    serial: clear ? null : (serial ?? this.serial),
    grpcPort: clear ? null : (grpcPort ?? this.grpcPort),
    message: message,
    avds: avds ?? this.avds,
  );
}

typedef RunProcess =
    Future<ProcessResult> Function(String exe, List<String> args);
typedef StartProcess = Future<void> Function(String exe, List<String> args);

/// GPU for the emulator's rendering. `swiftshader` (CPU) by default: the
/// R9700 belongs to the local models, and the emulator must not compete
/// with an inference (decided with the user, 2026-10-09).
const kEmulatorGpuModes = ['swiftshader', 'host'];
const _gpuPrefKey = 'emulator_gpu_mode';

Future<String> loadEmulatorGpuMode() async {
  try {
    final v = (await SharedPreferences.getInstance()).getString(_gpuPrefKey);
    return kEmulatorGpuModes.contains(v) ? v! : 'swiftshader';
  } catch (_) {
    return 'swiftshader';
  }
}

Future<void> saveEmulatorGpuMode(String mode) async {
  try {
    await (await SharedPreferences.getInstance()).setString(_gpuPrefKey, mode);
  } catch (_) {}
}

class EmulatorController extends StateNotifier<EmulatorState> {
  final String? sdkRoot;
  final String adb;
  final RunProcess _run;
  final StartProcess _start;
  final Future<String> Function() _gpuMode;
  final Future<int> Function() _freePort;
  final int? Function(int consolePort) _grpcPortOf;
  final Duration pollEvery;
  final Duration bootTimeout;

  EmulatorController({
    required this.sdkRoot,
    this.adb = 'adb',
    RunProcess? run,
    StartProcess? start,
    Future<String> Function()? gpuMode,
    Future<int> Function()? freePort,
    int? Function(int consolePort)? grpcPortOf,
    this.pollEvery = const Duration(seconds: 2),
    this.bootTimeout = const Duration(minutes: 4),
  }) : _run = run ?? Process.run,
       _start = start ?? _startDetached,
       _gpuMode = gpuMode ?? loadEmulatorGpuMode,
       _freePort = freePort ?? _loopbackFreePort,
       _grpcPortOf = grpcPortOf ?? _discoveredGrpcPort,
       super(const EmulatorState());

  /// The gRPC port an emulator started by someone else announced in its
  /// discovery file, for the console port it listens on.
  static int? _discoveredGrpcPort(int consolePort) =>
      findEmulatorDiscovery(consolePort: consolePort)?.grpcPort;

  static Future<void> _startDetached(String exe, List<String> args) =>
      Process.start(exe, args, mode: ProcessStartMode.detached);

  static Future<int> _loopbackFreePort() async {
    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close();
    return port;
  }

  /// The current state, for callers outside the widget tree.
  EmulatorState get current => state;

  String? get _emulatorExe =>
      sdkRoot == null ? null : '$sdkRoot/emulator/emulator';

  Future<List<AdbDevice>> devices() async {
    try {
      final r = await _run(adb, ['devices', '-l']);
      return parseAdbDevices('${r.stdout}');
    } catch (_) {
      return const [];
    }
  }

  /// Lists the AVDs and, when an emulator is already running (started by
  /// Android Studio, a previous session…), attaches to it instead of
  /// starting a second one.
  Future<void> refresh() async {
    final exe = _emulatorExe;
    var avds = state.avds;
    if (exe != null) {
      try {
        final r = await _run(exe, ['-list-avds']);
        avds = '${r.stdout}'
            .split('\n')
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty && !l.startsWith('INFO'))
            .toList();
      } catch (_) {}
    }
    if (!mounted) return;
    state = state.copyWith(avds: avds, message: state.message);
    if (state.phase != EmulatorPhase.off) return;
    final running = (await devices()).where((d) => d.isEmulator && d.ready);
    if (running.isEmpty || !mounted) return;
    final serial = running.first.serial;
    final name = await avdNameOf(serial);
    if (!mounted) return;
    state = state.copyWith(
      phase: EmulatorPhase.on,
      serial: serial,
      avd: (name?.isEmpty ?? true) ? serial : name,
    );
  }

  /// The AVD name an emulator reports (`adb emu avd name`), or null when it
  /// does not answer.
  Future<String?> avdNameOf(String serial) async {
    try {
      final r = await _run(adb, ['-s', serial, 'emu', 'avd', 'name']);
      final name = '${r.stdout}'.split('\n').first.trim();
      return name.isEmpty ? null : name;
    } catch (_) {
      return null;
    }
  }

  /// Makes the emulator [device] the one on screen, whoever started it: the
  /// panel goes to it at once, and its AVD name follows from the device. A
  /// physical device, or an emulator that is not ready, changes nothing.
  Future<void> attach(AdbDevice device) async {
    if (!device.isEmulator || !device.ready) return;
    final port = device.consolePort;
    state = EmulatorState(
      phase: EmulatorPhase.on,
      serial: device.serial,
      avd: device.serial,
      grpcPort: port == null ? null : _grpcPortOf(port),
      avds: state.avds,
    );
    final name = await avdNameOf(device.serial);
    if (!mounted || state.serial != device.serial) return;
    if (name != null) state = state.copyWith(avd: name);
  }

  Future<void> start(String avd) async {
    final exe = _emulatorExe;
    if (exe == null) {
      state = state.copyWith(
        phase: EmulatorPhase.error,
        message:
            'Android SDK non trovato (cercato in ANDROID_HOME, ~/DEV, '
            '~/Android/Sdk).',
      );
      return;
    }
    // The same AVD twice is not a second emulator: it is the one already on.
    // A different AVD starts beside the emulator on screen, and the panel
    // goes to it once it has booted.
    if (state.phase == EmulatorPhase.booting) return;
    if (state.isOn && state.avd == avd) return;

    // A console port no other emulator holds: even, 5554–5584.
    final taken = {for (final d in await devices()) ?d.consolePort};
    var console = 5554;
    while (taken.contains(console) && console < 5584) {
      console += 2;
    }
    final grpc = await _freePort();
    final serial = 'emulator-$console';
    final gpu = await _gpuMode();

    state = EmulatorState(
      phase: EmulatorPhase.booting,
      avd: avd,
      serial: serial,
      grpcPort: grpc,
      avds: state.avds,
    );
    try {
      await _start(exe, [
        '-avd',
        avd,
        '-port',
        '$console',
        '-no-window',
        '-no-audio',
        '-no-boot-anim',
        '-no-snapshot-save',
        '-gpu',
        gpu,
        '-grpc',
        '$grpc',
        '-grpc-use-token',
      ]);
    } catch (e) {
      state = state.copyWith(
        phase: EmulatorPhase.error,
        message: 'Non sono riuscito ad avviare l\'emulatore: $e',
      );
      return;
    }

    final deadline = DateTime.now().add(bootTimeout);
    while (mounted && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(pollEvery);
      if (!mounted || state.phase != EmulatorPhase.booting) return;
      try {
        final r = await _run(adb, [
          '-s',
          serial,
          'shell',
          'getprop',
          'sys.boot_completed',
        ]);
        if ('${r.stdout}'.trim() == '1') {
          state = state.copyWith(phase: EmulatorPhase.on);
          return;
        }
      } catch (_) {
        // adb not ready for this device yet: keep waiting.
      }
    }
    if (mounted && state.phase == EmulatorPhase.booting) {
      state = state.copyWith(
        phase: EmulatorPhase.error,
        message:
            'L\'emulatore non ha finito l\'avvio in '
            '${bootTimeout.inMinutes} minuti.',
      );
    }
  }

  /// The device's real screen size (`adb shell wm size`), to map a tap on
  /// the scaled picture back to device pixels.
  Future<Size?> screenSize() async {
    final serial = state.serial;
    if (serial == null) return null;
    try {
      final r = await _run(adb, ['-s', serial, 'shell', 'wm', 'size']);
      return parseWmSize('${r.stdout}');
    } catch (_) {
      return null;
    }
  }

  /// A system key by Android keycode: 4 back, 3 home, 187 recents,
  /// 24/25 volume, 26 power.
  Future<void> keyevent(int code) async {
    final serial = state.serial;
    if (serial == null) return;
    try {
      await _run(adb, ['-s', serial, 'shell', 'input', 'keyevent', '$code']);
    } catch (_) {}
  }

  Future<void> rotate() async {
    final serial = state.serial;
    if (serial == null) return;
    try {
      await _run(adb, ['-s', serial, 'emu', 'rotate']);
    } catch (_) {}
  }

  /// Kills [serial] (the one on screen when left out). The panel goes off
  /// only when the one on screen is the one killed: another emulator keeps
  /// its picture.
  Future<void> stop({String? serial}) async {
    final target = serial ?? state.serial;
    if (target != null) {
      try {
        await _run(adb, ['-s', target, 'emu', 'kill']);
      } catch (_) {}
    }
    if (mounted && (target == null || target == state.serial)) {
      state = state.copyWith(phase: EmulatorPhase.off, clear: true);
    }
  }
}

/// App-wide. Creating it runs nothing: adb and the SDK are asked only when
/// the Android device picker shows up (it calls [EmulatorController.refresh]),
/// so a dashboard that never targets Android never spawns a process.
final emulatorProvider =
    StateNotifierProvider<EmulatorController, EmulatorState>(
      (ref) => EmulatorController(sdkRoot: androidSdkRoot()),
    );

/// Devices `adb` sees right now, re-read whenever the emulator changes
/// phase (one just booted shows up without a manual refresh).
final androidDevicesProvider = FutureProvider.autoDispose<List<AdbDevice>>((
  ref,
) {
  ref.watch(emulatorProvider.select((s) => s.phase));
  return ref.read(emulatorProvider.notifier).devices();
});

/// The AVD name of one emulator, by serial: the tabs show it. Null while
/// unknown or when the device does not answer.
final emulatorAvdNameProvider = FutureProvider.autoDispose
    .family<String?, String>(
      (ref, serial) => ref.read(emulatorProvider.notifier).avdNameOf(serial),
    );
