import 'dart:convert';
import 'dart:io';

/// What a mount point says about the safety of what lives on it.
class MountSecurity {
  final String mountPoint;
  final String device;
  final String fsType;

  /// A `crypt` device (LUKS) sits between the disk and this file system.
  final bool encrypted;

  /// Mount options that matter for safety.
  final bool noexec;
  final bool nosuid;
  final bool nodev;
  final bool readOnly;

  const MountSecurity({
    required this.mountPoint,
    required this.device,
    required this.fsType,
    required this.encrypted,
    this.noexec = false,
    this.nosuid = false,
    this.nodev = false,
    this.readOnly = false,
  });
}

/// Mount points whose options are worth reading, in this order.
const watchedMounts = [
  '/',
  '/home',
  '/boot',
  '/boot/efi',
  '/tmp',
  '/dev/shm',
  '/var',
];

/// Which mount points sit on an encrypted device, from `lsblk -J -o
/// NAME,TYPE,FSTYPE,MOUNTPOINT` (or MOUNTPOINTS on a newer lsblk): a
/// mount is encrypted when it or a parent is of type `crypt`.
Map<String, bool> encryptedMounts(String lsblkJson) {
  final result = <String, bool>{};
  Object? decoded;
  try {
    decoded = jsonDecode(lsblkJson);
  } on FormatException {
    return result;
  }
  void walk(Object? node, bool underCrypt) {
    if (node is! Map) return;
    final crypt = underCrypt || node['type'] == 'crypt';
    final points = <String>[
      if (node['mountpoint'] is String) node['mountpoint'] as String,
      if (node['mountpoints'] is List)
        for (final p in node['mountpoints'] as List)
          if (p is String) p,
    ];
    for (final p in points) {
      if (p.isNotEmpty && !p.startsWith('[')) result[p] = crypt;
    }
    final children = node['children'];
    if (children is List) {
      for (final child in children) {
        walk(child, crypt);
      }
    }
  }

  final devices = decoded is Map ? decoded['blockdevices'] : null;
  if (devices is List) {
    for (final d in devices) {
      walk(d, false);
    }
  }
  return result;
}

/// The watched mounts from `/proc/mounts`, with what lsblk said about
/// encryption.
List<MountSecurity> mountSecurity(
  String procMounts,
  Map<String, bool> encrypted,
) {
  final byPoint = <String, MountSecurity>{};
  for (final line in procMounts.split('\n')) {
    final p = line.split(' ');
    if (p.length < 4) continue;
    // /proc/mounts escapes spaces as \040.
    final point = p[1].replaceAll(r'\040', ' ');
    if (!watchedMounts.contains(point)) continue;
    final options = p[3].split(',').toSet();
    // The last mount on a point is the one in force.
    byPoint[point] = MountSecurity(
      mountPoint: point,
      device: p[0],
      fsType: p[2],
      encrypted: encrypted[point] ?? false,
      noexec: options.contains('noexec'),
      nosuid: options.contains('nosuid'),
      nodev: options.contains('nodev'),
      readOnly: options.contains('ro'),
    );
  }
  return [for (final point in watchedMounts) ?byPoint[point]];
}

/// Reads lsblk and /proc/mounts; both readable without root.
class DiskSecurityProbe {
  const DiskSecurityProbe();

  Future<List<MountSecurity>> read() async {
    var lsblk = '';
    try {
      final r = await Process.run('lsblk', [
        '-J',
        '-o',
        'NAME,TYPE,FSTYPE,MOUNTPOINT',
      ]);
      if (r.exitCode == 0) lsblk = r.stdout.toString();
    } on ProcessException {
      lsblk = '';
    }
    String mounts;
    try {
      mounts = await File('/proc/mounts').readAsString();
    } on FileSystemException {
      return const [];
    }
    return mountSecurity(mounts, encryptedMounts(lsblk));
  }
}
