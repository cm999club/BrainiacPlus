import 'dart:convert';
import 'dart:io' as io;
import 'dart:io' show Directory, File, FileSystemEntity, FileSystemException;
import 'dart:math';

import 'package:path/path.dart' as p;

import 'vault_manifest.dart';

// One writer at a time (F6 spec §8.6, D11). Pure Dart (D20).
//
// `flutter run` and the installed app share the preferences, so both may
// point at the same vault. An export holds `<root>/.brainiac-vault/lock`,
// created exclusively — of two creators only one wins — with the pid of its
// process, the process's start time and the memory it writes. A lock whose
// process lives and started when the lock says belongs to another writer:
// the export waits once, then gives up. A lock whose process is dead, or
// whose pid now belongs to a process started at another time (a pid is
// reused), is left over, and is taken over. So is any lock of this very
// process: its writers go through one queue (§8.6, vault_sync.dart), so
// none of them holds a lock while another takes one. Such a lock is left
// by an export whose folder went away under it — its release found
// nothing — whether the folder is now elsewhere or came back (Ctrl+Z in
// the file manager, out of the trash).

/// `<root>/.brainiac-vault/lock`.
String vaultLockPath(String vaultRoot) =>
    p.join(vaultRoot, vaultHiddenDir, 'lock');

/// Tells whether a process lives, and when it started.
abstract interface class ProcessProbe {
  /// When the process [pid] started — only ever compared for equality — or
  /// null when no such process lives.
  String? startTimeOf(int pid);
}

/// Linux's `/proc/<pid>/stat`, field 22: the start time in clock ticks
/// since boot. A pid reused by a new process has another one.
class ProcProbe implements ProcessProbe {
  const ProcProbe();

  @override
  String? startTimeOf(int pid) {
    try {
      final stat = File('/proc/$pid/stat').readAsStringSync();
      // The second field, the program's name in parentheses, may hold
      // spaces and parentheses: the fields after it start at the last ')'.
      final close = stat.lastIndexOf(')');
      if (close < 0) return null;
      final fields = stat.substring(close + 1).trim().split(RegExp(r'\s+'));
      // fields[0] is field 3, so field 22 is fields[19].
      return fields.length > 19 ? fields[19] : null;
    } on FileSystemException {
      return null;
    }
  }
}

/// What a lock says about who holds it.
class VaultLockOwner {
  const VaultLockOwner({
    required this.pid,
    required this.startTime,
    required this.memory,
    required this.token,
    this.root,
  });

  final int pid;

  /// [ProcessProbe.startTimeOf] the holder, when it was known.
  final String? startTime;

  /// The memory the holder writes, its path resolved.
  final String memory;

  /// Tells this holding of the lock from any other in the same process.
  final String token;

  /// The vault's folder the lock was taken in, its path resolved, for
  /// whoever reads the lock; null in a lock written before it was recorded.
  final String? root;

  Map<String, Object?> toJson() => {
    'pid': pid,
    'startTime': startTime,
    'memory': memory,
    'token': token,
    'root': ?root,
  };

  /// Throws a [FormatException] when [json] is not a lock.
  factory VaultLockOwner.fromJson(Object? json) {
    if (json case {
      'pid': final int pid,
      'memory': final String memory,
      'token': final String token,
    }) {
      final start = json['startTime'];
      if (start != null && start is! String) {
        throw const FormatException('startTime is a string');
      }
      final root = json['root'];
      if (root != null && root is! String) {
        throw const FormatException('root is a string');
      }
      return VaultLockOwner(
        pid: pid,
        startTime: start as String?,
        memory: memory,
        token: token,
        root: root as String?,
      );
    }
    throw const FormatException('not a lock');
  }
}

/// How a lock is taken: the process probe, how long to wait once for a
/// live holder, how to wait, and this process's pid (the tests' seams).
class VaultLocking {
  const VaultLocking({
    this.probe = const ProcProbe(),
    this.wait = const Duration(seconds: 2),
    this.sleep = io.sleep,
    this.pid,
  });

  final ProcessProbe probe;
  final Duration wait;
  final void Function(Duration) sleep;

  /// This process; null: [io.pid].
  final int? pid;
}

/// What trying to take a vault's lock gave.
sealed class VaultLockAttempt {
  const VaultLockAttempt();
}

class VaultLockHeld extends VaultLockAttempt {
  const VaultLockHeld(this.lock);
  final VaultLock lock;
}

/// Another writer holds it, and still did after the wait.
class VaultLockBusy extends VaultLockAttempt {
  const VaultLockBusy(this.owner);

  /// Who, when the lock reads.
  final VaultLockOwner? owner;
}

/// The disk refused to create it.
class VaultLockFailed extends VaultLockAttempt {
  const VaultLockFailed(this.message);
  final String message;
}

final Random _random = Random();

/// A vault's lock, held.
class VaultLock {
  VaultLock._(this.path, this.owner);

  final String path;
  final VaultLockOwner owner;

  /// Takes the lock of the vault at [vaultRoot], for the memory at
  /// [memory] (resolved). Never throws.
  static VaultLockAttempt acquire(
    String vaultRoot, {
    required String memory,
    VaultLocking locking = const VaultLocking(),
  }) {
    final path = vaultLockPath(vaultRoot);
    final self = locking.pid ?? io.pid;
    final me = VaultLockOwner(
      pid: self,
      startTime: locking.probe.startTimeOf(self),
      memory: memory,
      token:
          '${DateTime.now().microsecondsSinceEpoch}-'
          '${_random.nextInt(1 << 32)}',
      root: _resolved(vaultRoot),
    );
    try {
      // Never the vault's folder itself: one that has gone is not made
      // again (§3.1).
      makeVaultDir(vaultRoot, vaultHiddenDir);
    } on FileSystemException catch (e) {
      return VaultLockFailed(_message(e));
    }

    VaultLockOwner? holder;
    for (var attempt = 0; attempt < 2; attempt++) {
      switch (_create(path, me)) {
        case _Created.yes:
          return VaultLockHeld(VaultLock._(path, me));
        case _Created.failed:
          return VaultLockFailed(
            'the disk refused to create ${p.basename(path)}',
          );
        case _Created.exists:
          break;
      }
      final String? bytes = _readLock(path);
      if (bytes == null) {
        // Released between the two: try again at once.
        holder = null;
        continue;
      }
      holder = _owner(bytes);
      final current = holder;
      // A holder that is dead, or a pid now another process's, or this
      // very process; or a lock that did not read before the wait and does
      // not after: a writer died between creating it and filling it.
      final leftOver = current == null
          ? attempt == 1
          : !_lives(current, locking.probe) || _ours(current, me);
      if (leftOver && _takeOver(path, bytes, me)) {
        return VaultLockHeld(VaultLock._(path, me));
      }
      if (attempt == 0) locking.sleep(locking.wait);
    }
    return VaultLockBusy(holder);
  }

  /// Removes the lock, when it still is this one.
  void release() {
    try {
      final bytes = _readLock(path);
      if (bytes == null) return;
      if (_owner(bytes)?.token == owner.token) File(path).deleteSync();
    } on FileSystemException {
      // Gone already, or the disk refuses: a dead pid's lock is taken over.
    }
  }

  /// [owner] is this very process ([me]'s pid and start time): left over,
  /// wherever the folder was when it was taken. Every writer of this
  /// process goes through one queue (§8.6), so none holds a lock while
  /// another takes one: an export whose folder went away under it — moved,
  /// then maybe moved back or restored from the trash — released nothing.
  /// Isolates of one process share its pid: only that queue keeps them
  /// apart, never this lock.
  static bool _ours(VaultLockOwner owner, VaultLockOwner me) =>
      owner.pid == me.pid && owner.startTime == me.startTime;

  /// The vault's folder, its links resolved; as given when it does not
  /// resolve.
  static String _resolved(String vaultRoot) {
    try {
      return Directory(vaultRoot).resolveSymbolicLinksSync();
    } on FileSystemException {
      return p.normalize(p.absolute(vaultRoot));
    }
  }

  static bool _lives(VaultLockOwner owner, ProcessProbe probe) {
    final start = probe.startTimeOf(owner.pid);
    if (start == null) return false;
    return owner.startTime == null || owner.startTime == start;
  }

  /// The lock's text, malformed bytes and all; null when it is not there.
  static String? _readLock(String path) {
    try {
      return utf8.decode(File(path).readAsBytesSync(), allowMalformed: true);
    } on FileSystemException {
      return null;
    }
  }

  static VaultLockOwner? _owner(String bytes) {
    try {
      return VaultLockOwner.fromJson(jsonDecode(bytes));
    } on FormatException {
      return null;
    }
  }

  /// Creates the lock exclusively, with [me] in it.
  static _Created _create(String path, VaultLockOwner me) {
    final file = File(path);
    try {
      file.createSync(exclusive: true);
    } on FileSystemException {
      return FileSystemEntity.typeSync(path, followLinks: false) ==
              io.FileSystemEntityType.notFound
          ? _Created.failed
          : _Created.exists;
    }
    try {
      file.writeAsStringSync(jsonEncode(me.toJson()), flush: true);
      return _Created.yes;
    } on FileSystemException {
      try {
        file.deleteSync();
      } on FileSystemException {
        // Left empty: taken over after the next writer's wait.
      }
      return _Created.failed;
    }
  }

  /// Replaces the lock judged left over, holding [judged], with [me]:
  /// only if it still holds [judged], and only by an exclusive create, so of
  /// two writers taking it over at once one wins.
  static bool _takeOver(String path, String judged, VaultLockOwner me) {
    try {
      if (_readLock(path) != judged) return false;
      File(path).deleteSync();
    } on FileSystemException {
      // Gone already: create it.
    }
    return _create(path, me) == _Created.yes;
  }

  static String _message(FileSystemException e) {
    final os = e.osError?.message;
    return os == null || os.isEmpty ? e.message : '${e.message}: $os';
  }
}

enum _Created { yes, exists, failed }
