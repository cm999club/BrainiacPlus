import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/seo/io/seo_machine.dart';
import '../../../core/seo/seo_catalog.dart';
import 'package:brainiac_plus/core/platform/user_home.dart';
import '../external_tools/external_tool_choices.dart';

/// The one [SeoMachine] of this computer. A seam: the tests hand in one
/// with a fake runner.
final seoMachineProvider = Provider<SeoMachine>(
  (ref) => SeoMachine.onThisMachine(
    home: userHomeDir() ?? '',
    // Read at each run, so a choice made in «Strumenti esterni» holds at
    // once and the queue of the machine is not built anew.
    unlighthouseVersion: () =>
        ref.read(externalToolChoicesProvider)[kUnlighthouseChoice],
  ),
);

/// How many of the seven tools are ready, for the Connessioni menu: a
/// local tool that can run, a service whose files are written. Reads only
/// files, never runs a program.
final seoReadyCountProvider = Provider.autoDispose<int>((ref) {
  final m = ref.watch(seoMachineProvider);
  ref.watch(seoVersionProvider);
  return kSeoTools
      .where(
        (t) => t.kind == SeoToolKind.local
            ? m.localReady(t.id)
            : m.serviceInstalled(t.id),
      )
      .length;
});

/// Bumped after an install, so the menu and the cards read again.
final seoVersionProvider = StateProvider<int>((ref) => 0);
