import 'dart:io';

/// The cumulative counters of one whole disk in `/proc/diskstats`.
class DiskCounters {
  final String device;
  final int sectorsRead;
  final int sectorsWritten;

  /// Milliseconds the device spent doing I/O (field 13): its busy time.
  final int ioMillis;

  const DiskCounters({
    required this.device,
    required this.sectorsRead,
    required this.sectorsWritten,
    required this.ioMillis,
  });
}

/// The rates of one disk between two readings.
class DiskRate {
  final String device;
  final double readBytesPerSecond;
  final double writeBytesPerSecond;

  /// Share of the interval the device was busy, 0..100.
  final double busyPercent;

  const DiskRate({
    required this.device,
    required this.readBytesPerSecond,
    required this.writeBytesPerSecond,
    required this.busyPercent,
  });
}

/// Whole disks only: partitions repeat their disk's traffic, and loop/ram
/// devices are not storage the user owns.
final _wholeDisk = RegExp(
  r'^(nvme\d+n\d+|sd[a-z]+|vd[a-z]+|xvd[a-z]+|mmcblk\d+)$',
);

/// Parses `/proc/diskstats`. Sectors are 512 bytes whatever the device's own
/// sector size: that is how the kernel counts them here.
List<DiskCounters> parseDiskstats(String text) {
  final result = <DiskCounters>[];
  for (final line in text.split('\n')) {
    final p = line.trim().split(RegExp(r'\s+'));
    if (p.length < 14) continue;
    final name = p[2];
    if (!_wholeDisk.hasMatch(name)) continue;
    int at(int i) => int.tryParse(p[i]) ?? 0;
    result.add(
      DiskCounters(
        device: name,
        sectorsRead: at(5),
        sectorsWritten: at(9),
        ioMillis: at(12),
      ),
    );
  }
  return result;
}

/// Rates between [before] and [after], [elapsed] apart. A device missing
/// from either reading (plugged in between) has no rate yet.
List<DiskRate> diskRates(
  List<DiskCounters> before,
  List<DiskCounters> after,
  Duration elapsed,
) {
  final seconds = elapsed.inMicroseconds / 1e6;
  if (seconds <= 0) return const [];
  final previous = {for (final c in before) c.device: c};
  return [
    for (final now in after)
      if (previous[now.device] case final then?)
        DiskRate(
          device: now.device,
          readBytesPerSecond:
              ((now.sectorsRead - then.sectorsRead) * 512 / seconds)
                  .clamp(0, double.infinity)
                  .toDouble(),
          writeBytesPerSecond:
              ((now.sectorsWritten - then.sectorsWritten) * 512 / seconds)
                  .clamp(0, double.infinity)
                  .toDouble(),
          busyPercent: ((now.ioMillis - then.ioMillis) / (seconds * 1000) * 100)
              .clamp(0, 100)
              .toDouble(),
        ),
  ];
}

/// Reads `/proc/diskstats`; the path is injectable for tests.
class DiskIoProbe {
  final String path;

  const DiskIoProbe({this.path = '/proc/diskstats'});

  List<DiskCounters> read() {
    try {
      return parseDiskstats(File(path).readAsStringSync());
    } on FileSystemException {
      return const [];
    }
  }
}
