import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'emulator_controller.dart' show RunProcess;
import 'phone_process.dart';
import 'phone_screen_source.dart';

/// The adb runner of the «Telefono» panel: apps, files, info and commands go
/// through it. Tests replace it so nothing spawns a real adb.
final phoneAdbRunProvider = Provider<RunProcess>((ref) => Process.run);

/// The runner of the shell box. It is killed at [kShellTimeout] and its
/// output is capped, so a shell line that hangs or prints without end cannot
/// hold the panel. Tests replace it with the same fake as [phoneAdbRunProvider].
final phoneShellRunProvider = Provider<RunProcess>(
  (ref) =>
      (exe, args) => runCapped(
        exe,
        args,
        timeout: kShellTimeout,
        maxBytes: kShellOutputCap,
      ),
);

/// Makes the live mirror of one phone, by serial. Tests replace it with a
/// source whose runner and timer they drive.
final phoneScreenSourceProvider =
    Provider<PhoneScreenSource Function(String serial)>(
      (ref) =>
          (serial) => PhoneScreenSource(serial: serial),
    );
