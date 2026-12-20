import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';

/// Cosa serve su questo computer per installare BrainiacPlus sull'iPhone,
/// letto dal disco e non promesso: xtool (che costruisce e firma l'app) e
/// l'SDK iOS che `xtool setup` estrae da Xcode.xip col tuo Apple ID.
class IosToolchain {
  final bool xtoolInstalled;
  final bool sdkInstalled;

  const IosToolchain({
    required this.xtoolInstalled,
    required this.sdkInstalled,
  });

  bool get ready => xtoolInstalled && sdkInstalled;
}

/// Guarda dove xtool e swiftly mettono le cose: `~/.local/bin/xtool` (o
/// un `xtool` nel PATH) e un SDK «darwin» in `~/.swiftpm/swift-sdks`.
/// [home] e [path] iniettabili per i test.
IosToolchain readIosToolchain({String? home, String? path}) {
  final homeDir = home ?? userHomeDir() ?? '';
  final searchPath = path ?? Platform.environment['PATH'] ?? '';
  final candidates = [
    '$homeDir/.local/bin/xtool',
    for (final dir in searchPath.split(':'))
      if (dir.isNotEmpty) '$dir/xtool',
  ];
  final xtool = candidates.any((p) => File(p).existsSync());

  var sdk = false;
  final sdks = Directory('$homeDir/.swiftpm/swift-sdks');
  try {
    if (sdks.existsSync()) {
      sdk = sdks.listSync().any(
        (e) => e.uri.pathSegments
            .where((s) => s.isNotEmpty)
            .last
            .toLowerCase()
            .contains('darwin'),
      );
    }
  } catch (_) {
    // Cartella illeggibile: come se l'SDK non ci fosse.
  }
  return IosToolchain(xtoolInstalled: xtool, sdkInstalled: sdk);
}

/// Riletto ogni volta che il foglio lo chiede (`ref.invalidate`): dopo
/// `xtool setup` il pulsante «Ricontrolla» deve vedere l'SDK nuovo.
final iosToolchainProvider = Provider.autoDispose<IosToolchain>(
  (ref) => readIosToolchain(),
);
