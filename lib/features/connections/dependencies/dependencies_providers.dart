import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/dependencies.dart';
import '../../../core/platform/dependency_probe.dart';
import '../../../core/platform/host_os.dart';
import '../../../core/services/toolchain_probe.dart';
import '../../../core/widgets/install/system_install_flow.dart';

/// Looks for the programs of the page. Tests override it.
final dependencyProbeProvider = Provider<DependencyProbe>(
  (ref) => DependencyProbe(
    os: ref.watch(hostOsProvider),
    probe: ref.watch(toolchainProbeProvider),
    downloads: ref.watch(systemInstallerProvider).downloads,
  ),
);

/// Every program this system can have, and whether it is here. Read again
/// with [recheckDependencies].
final dependencyStatesProvider = Provider.autoDispose<List<DependencyState>>((
  ref,
) {
  final probe = ref.watch(dependencyProbeProvider);
  return [for (final d in dependenciesOn(probe.os)) probe.look(d)];
});

/// After an install, or «Ricontrolla»: the folders are read again too.
void recheckDependencies(WidgetRef ref) {
  ref.read(toolchainProbeProvider).clear();
  ref.invalidate(dependencyStatesProvider);
  ref.invalidate(dockerPresentProvider);
  ref.invalidate(missingKindsProvider);
}
