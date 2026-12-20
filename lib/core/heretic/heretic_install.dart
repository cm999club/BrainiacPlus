/// How the app installs Heretic: a Python environment of its own under
/// `~/ai/heretic`, PyTorch built for this machine's GPU, then the pinned
/// release of Heretic ([kHereticPackage]). Each step is an argument list
/// run with no shell. Pure Dart: what to run, not running it.
library;

import 'heretic_job.dart';

/// The accelerator PyTorch is built for.
enum TorchBuild {
  /// AMD, ROCm: the wheels of download.pytorch.org for the ROCm the
  /// machine has.
  rocm,

  /// NVIDIA: PyPI's own wheels are built with CUDA.
  cuda,

  /// No usable GPU: CPU wheels. Heretic then takes days, not hours.
  cpu,
}

/// PyTorch's index for [build]: for ROCm the release the machine reports
/// («ROCm 7.2» → `rocm7.2`), or [fallbackRocm] when it says none. Null
/// for CUDA: the default index (PyPI) already has those wheels.
String? torchIndexFor(TorchBuild build, {String? rocmLabel}) {
  switch (build) {
    case TorchBuild.cuda:
      return null;
    case TorchBuild.cpu:
      return 'https://download.pytorch.org/whl/cpu';
    case TorchBuild.rocm:
      final m = RegExp(r'(\d+)\.(\d+)').firstMatch(rocmLabel ?? '');
      final version = m == null ? fallbackRocm : '${m[1]}.${m[2]}';
      return 'https://download.pytorch.org/whl/rocm$version';
  }
}

/// The ROCm of the wheels when the machine does not say its own.
const fallbackRocm = '7.2';

/// One step of the installation.
class HereticInstallStep {
  const HereticInstallStep(this.executable, this.args);

  final String executable;
  final List<String> args;

  @override
  String toString() => [executable, ...args].join(' ');
}

/// The steps, in order: the environment (with the system's Python 3), its
/// pip brought up to date, PyTorch from [torchIndex] (PyPI when null), then
/// Heretic. Running them again on an installed environment updates nothing
/// but what changed: pip keeps what is already there.
List<HereticInstallStep> hereticInstallSteps(
  HereticPaths paths, {
  required String systemPython,
  required String? torchIndex,
}) => [
  HereticInstallStep(systemPython, ['-m', 'venv', paths.venv]),
  HereticInstallStep(paths.python, [
    '-m',
    'pip',
    'install',
    '--upgrade',
    'pip',
  ]),
  HereticInstallStep(paths.python, [
    '-m',
    'pip',
    'install',
    'torch',
    'torchvision',
    if (torchIndex != null) ...['--index-url', torchIndex],
  ]),
  HereticInstallStep(paths.python, ['-m', 'pip', 'install', kHereticPackage]),
];

/// How many steps [hereticInstallSteps] has.
const hereticInstallStepCount = 4;

/// Where the system's Python 3 is looked for, in order: only the system's
/// folders, never the user's PATH.
const systemPythonCandidates = ['/usr/bin/python3', '/usr/local/bin/python3'];
