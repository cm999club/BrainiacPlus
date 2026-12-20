import 'dart:io';

/// How long something waited for one resource, from `/proc/pressure/*`
/// (PSI): the share of the last 10 seconds in which at least one task
/// ([some]) or every task ([full]) was stalled. `full` is missing for the
/// CPU on older kernels.
class Pressure {
  final double some;
  final double? full;

  const Pressure({required this.some, this.full});
}

/// Reads the `avg10` values of one PSI file; null when it does not parse.
///
/// ```text
/// some avg10=1.23 avg60=0.80 avg300=0.40 total=123456
/// full avg10=0.00 avg60=0.00 avg300=0.00 total=0
/// ```
Pressure? parsePressure(String text) {
  double? some;
  double? full;
  for (final line in text.split('\n')) {
    final m = RegExp(r'^(some|full)\s+avg10=([\d.]+)').firstMatch(line.trim());
    if (m == null) continue;
    final v = double.tryParse(m.group(2)!);
    if (m.group(1) == 'some') {
      some = v;
    } else {
      full = v;
    }
  }
  if (some == null) return null;
  return Pressure(some: some, full: full);
}

/// Where the running kernel comes from.
enum KernelOrigin {
  /// A distribution kernel (Ubuntu's `7.0.0-48-generic`): it gets security
  /// updates from the distribution.
  distro,

  /// A mainline build (Ubuntu's mainline archive, `7.4.0-070400-generic`):
  /// no security updates.
  mainline,

  /// A release candidate (`7.4.0-070400rc6-generic`, `7.4.0-rc6`): a test
  /// kernel, no security updates.
  rc,
}

/// Tells [KernelOrigin] from the release string (`uname -r`).
KernelOrigin kernelOriginOf(String release) {
  if (RegExp(r'(^|[-.\d])rc\d+').hasMatch(release)) return KernelOrigin.rc;
  if (RegExp(r'-\d{6}(-|$)').hasMatch(release)) return KernelOrigin.mainline;
  return KernelOrigin.distro;
}

/// The kernel facts the machine pages show: what is running, whether it
/// gets security updates, how much the machine waits (PSI), and whether a
/// sched_ext scheduler replaced the kernel's.
class KernelFacts {
  final String release;
  final Pressure? cpu;
  final Pressure? memory;
  final Pressure? io;

  /// The sched_ext scheduler running, '' when sched_ext is off, null when
  /// this kernel has no sched_ext.
  final String? schedExt;

  const KernelFacts({
    required this.release,
    this.cpu,
    this.memory,
    this.io,
    this.schedExt,
  });

  KernelOrigin get origin => kernelOriginOf(release);
}

/// Reads [KernelFacts] from `/proc` and `/sys`, read-only and without root.
class KernelProbe {
  final String procRoot;
  final String sysRoot;

  const KernelProbe({this.procRoot = '/proc', this.sysRoot = '/sys'});

  Future<KernelFacts> read() async => readSync();

  KernelFacts readSync() {
    String? text(String path) {
      try {
        return File(path).readAsStringSync().trim();
      } on FileSystemException {
        return null;
      }
    }

    Pressure? pressure(String name) {
      final t = text('$procRoot/pressure/$name');
      return t == null ? null : parsePressure(t);
    }

    final state = text('$sysRoot/kernel/sched_ext/state');
    String? schedExt;
    if (state != null) {
      schedExt = state == 'enabled'
          ? (text('$sysRoot/kernel/sched_ext/root/ops') ?? 'sched_ext')
          : '';
    }
    return KernelFacts(
      release: text('$procRoot/sys/kernel/osrelease') ?? '',
      cpu: pressure('cpu'),
      memory: pressure('memory'),
      io: pressure('io'),
      schedExt: schedExt,
    );
  }
}
