import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

/// Raw POSIX file descriptors through libc, for Linux and Android only.
///
/// `dart:io` cannot give a file's descriptor, nor open without following a
/// link planted at the last moment; the bookkeeping writer and the brand kit
/// need both: a file created exclusively (`O_CREAT|O_EXCL` refuses any
/// existing name, a link included, without needing `O_NOFOLLOW`, whose value
/// differs by architecture) and then used only through the number returned.
/// The flags below are the same on x86_64 and aarch64 Linux, except
/// [oDirectory], which is picked from [Abi.current].
///
/// The `*at` calls take a directory descriptor (`O_PATH`) and a name
/// relative to it: a name resolved there can never leave that folder, even
/// when a link is swapped into the path that led to it.
///
/// Everywhere else [posixFdSupported] is false and callers keep the plainer
/// behaviour they had before.
bool get posixFdSupported => Platform.isLinux || Platform.isAndroid;

/// Whether the calls below work here: Linux and Android, and macOS, whose
/// libc has the same calls with other flag values (user's choice of
/// 2026-12-21: the Mac gets the same guarantees for git and the `.env`).
/// [posixFdSupported] stays as it was: its callers have not been tried on
/// a Mac yet.
bool get posixFdCalls => posixFdSupported || Platform.isMacOS;

bool get _darwin => Platform.isMacOS;

const int oRdonly = 0;
const int oWronly = 1;
const int wOk = 2;

// Linux values first (the same on x86_64 and aarch64), then Darwin's
// (<sys/fcntl.h>, the same on Intel and Apple Silicon).
int get oCreat => _darwin ? 0x200 : 0x40;
int get oExcl => _darwin ? 0x800 : 0x80;
int get oCloexec => _darwin ? 0x1000000 : 0x80000;
int get oNonblock => _darwin ? 0x4 : 0x800;
int get oAppend => _darwin ? 0x8 : 0x400;

/// `O_NOFOLLOW`: a link at the last name fails the open. On Linux arm and
/// arm64 have their own value, like [oDirectory].
int get oNofollow => _darwin
    ? 0x100
    : switch (Abi.current()) {
        Abi.linuxArm ||
        Abi.linuxArm64 ||
        Abi.androidArm ||
        Abi.androidArm64 => 0x8000,
        _ => 0x20000,
      };

/// A descriptor that only names a folder or a file. Darwin has no `O_PATH`:
/// there the folder is opened for reading (0), which the `*at` calls and
/// `F_GETPATH` accept the same.
int get oPath => _darwin ? 0 : 0x200000;

/// `AT_REMOVEDIR` for [unlinkAt]: the same on every Linux architecture.
int get atRemoveDir => _darwin ? 0x80 : 0x200;

/// errno values the callers tell apart (the same on every Linux
/// architecture and on Darwin): a name gone, a rename across file systems,
/// a name that is not a folder, a name already there.
const int errnoNoEnt = 2;
const int errnoXDev = 18;
const int errnoNotDir = 20;
const int errnoExist = 17;

/// `O_DIRECTORY`, which differs by architecture: arm and arm64 have their
/// own value, x86, x86_64 and riscv the generic one; Darwin one for all.
int get oDirectory => _darwin
    ? 0x100000
    : switch (Abi.current()) {
        Abi.linuxArm ||
        Abi.linuxArm64 ||
        Abi.androidArm ||
        Abi.androidArm64 => 0x4000,
        _ => 0x10000,
      };

typedef _FcntlPathC = Int32 Function(Int32, Int32, VarArgs<(Pointer<Uint8>,)>);
typedef _FcntlPathD = int Function(int, int, Pointer<Uint8>);
typedef _FstatAtC =
    Int32 Function(Int32, Pointer<Uint8>, Pointer<Uint8>, Int32);
typedef _FstatAtD = int Function(int, Pointer<Uint8>, Pointer<Uint8>, int);

typedef _OpenC = Int32 Function(Pointer<Uint8>, Int32, VarArgs<(Uint32,)>);
typedef _OpenD = int Function(Pointer<Uint8>, int, int);
typedef _IoC = IntPtr Function(Int32, Pointer<Uint8>, IntPtr);
typedef _IoD = int Function(int, Pointer<Uint8>, int);
typedef _IntFdC = Int32 Function(Int32);
typedef _IntFdD = int Function(int);
typedef _FchmodC = Int32 Function(Int32, Uint32);
typedef _FchmodD = int Function(int, int);
typedef _PathC = Int32 Function(Pointer<Uint8>);
typedef _PathD = int Function(Pointer<Uint8>);
typedef _AccessC = Int32 Function(Pointer<Uint8>, Int32);
typedef _AccessD = int Function(Pointer<Uint8>, int);
typedef _OpenAtC =
    Int32 Function(Int32, Pointer<Uint8>, Int32, VarArgs<(Uint32,)>);
typedef _OpenAtD = int Function(int, Pointer<Uint8>, int, int);
typedef _MkdirAtC = Int32 Function(Int32, Pointer<Uint8>, Uint32);
typedef _MkdirAtD = int Function(int, Pointer<Uint8>, int);
typedef _RenameAtC =
    Int32 Function(Int32, Pointer<Uint8>, Int32, Pointer<Uint8>);
typedef _RenameAtD = int Function(int, Pointer<Uint8>, int, Pointer<Uint8>);
typedef _UnlinkAtC = Int32 Function(Int32, Pointer<Uint8>, Int32);
typedef _UnlinkAtD = int Function(int, Pointer<Uint8>, int);
typedef _ErrnoC = Pointer<Int32> Function();
typedef _ErrnoD = Pointer<Int32> Function();

final DynamicLibrary _libc = DynamicLibrary.process();
final Pointer<Uint8> Function(int) _malloc = _libc
    .lookupFunction<
      Pointer<Uint8> Function(IntPtr),
      Pointer<Uint8> Function(int)
    >('malloc');
final void Function(Pointer<Uint8>) _free = _libc
    .lookupFunction<
      Void Function(Pointer<Uint8>),
      void Function(Pointer<Uint8>)
    >('free');

/// [path] as a NUL-terminated C string in malloc memory; free with [_free].
/// (No package:ffi: the standalone MCP server may not import it.)
Pointer<Uint8> _cString(String path) {
  // A NUL would cut the path short: another file would be opened.
  if (path.contains('\u0000')) {
    throw FileSystemException('Path contains a NUL byte', path);
  }
  final bytes = utf8.encode(path);
  final p = _malloc(bytes.length + 1);
  p.asTypedList(bytes.length + 1)
    ..setRange(0, bytes.length, bytes)
    ..[bytes.length] = 0;
  return p;
}

final _OpenD _open = _libc.lookupFunction<_OpenC, _OpenD>('open');
final _IoD _write = _libc.lookupFunction<_IoC, _IoD>('write');
final _IoD _read = _libc.lookupFunction<_IoC, _IoD>('read');
final _FchmodD _fchmod = _libc.lookupFunction<_FchmodC, _FchmodD>('fchmod');
final _IntFdD _fsync = _libc.lookupFunction<_IntFdC, _IntFdD>('fsync');
final _IntFdD _close = _libc.lookupFunction<_IntFdC, _IntFdD>('close');
final _PathD _unlink = _libc.lookupFunction<_PathC, _PathD>('unlink');
final _AccessD _access = _libc.lookupFunction<_AccessC, _AccessD>('access');
final _OpenAtD _openAt = _libc.lookupFunction<_OpenAtC, _OpenAtD>('openat');
final _MkdirAtD _mkdirAt = _libc.lookupFunction<_MkdirAtC, _MkdirAtD>(
  'mkdirat',
);
final _RenameAtD _renameAt = _libc.lookupFunction<_RenameAtC, _RenameAtD>(
  'renameat',
);
final _UnlinkAtD _unlinkAt = _libc.lookupFunction<_UnlinkAtC, _UnlinkAtD>(
  'unlinkat',
);
final _ErrnoD _errnoLocation = () {
  for (final name in ['__errno_location', '__errno', '__error']) {
    try {
      return _libc.lookupFunction<_ErrnoC, _ErrnoD>(name);
    } on ArgumentError {
      // Not this libc (glibc has the first, bionic the second, Darwin
      // the third).
    }
  }
  throw UnsupportedError('no errno in this libc');
}();

FileSystemException _fail(String what, String path) {
  final code = _errnoLocation().value;
  return FileSystemException(
    what,
    path,
    OSError(code == 0 ? 'failed' : 'errno $code', code),
  );
}

/// `open(path, flags, mode)`: the descriptor number, or a
/// [FileSystemException] carrying errno.
int openFd(String path, int flags, [int mode = 0]) {
  final p = _cString(path);
  try {
    final fd = _open(p, flags, mode);
    if (fd < 0) throw _fail('Cannot open file', path);
    return fd;
  } finally {
    _free(p);
  }
}

/// `openat(dirFd, name, flags, mode)`: [name] is resolved inside the folder
/// [dirFd] points to. The descriptor number, or a [FileSystemException]
/// carrying errno.
int openAtFd(int dirFd, String name, int flags, [int mode = 0]) {
  final p = _cString(name);
  try {
    final fd = _openAt(dirFd, p, flags, mode);
    if (fd < 0) throw _fail('Cannot open file', name);
    return fd;
  } finally {
    _free(p);
  }
}

/// `mkdirat(dirFd, name, mode)`: makes the folder [name] inside [dirFd]'s
/// folder; never follows a link at [name] (an existing name fails).
void mkdirAt(int dirFd, String name, int mode) {
  final p = _cString(name);
  try {
    if (_mkdirAt(dirFd, p, mode) != 0) {
      throw _fail('Cannot create directory', name);
    }
  } finally {
    _free(p);
  }
}

/// `renameat(oldDirFd, oldName, newDirFd, newName)`: both names are
/// resolved inside their descriptors' folders, so the result can never land
/// outside [newDirFd]'s folder. Replaces a link at [newName] instead of
/// following it.
void renameAt(int oldDirFd, String oldName, int newDirFd, String newName) {
  final o = _cString(oldName);
  final n = _cString(newName);
  try {
    if (_renameAt(oldDirFd, o, newDirFd, n) != 0) {
      throw _fail('Cannot rename file', newName);
    }
  } finally {
    _free(o);
    _free(n);
  }
}

/// `unlinkat(dirFd, name, flags)`: removes the name itself (an empty folder
/// with [atRemoveDir]), never what a link points to, never recursing. True
/// when it is gone (or was not there).
bool unlinkAt(int dirFd, String name, [int flags = 0]) {
  final p = _cString(name);
  try {
    return _unlinkAt(dirFd, p, flags) == 0 ||
        _errnoLocation().value == errnoNoEnt;
  } finally {
    _free(p);
  }
}

/// Writes every byte of [bytes] to [fd].
void writeFd(int fd, List<int> bytes, String path) {
  const chunk = 64 * 1024;
  final buf = _malloc(chunk);
  try {
    var offset = 0;
    while (offset < bytes.length) {
      final n = bytes.length - offset < chunk ? bytes.length - offset : chunk;
      buf.asTypedList(n).setRange(0, n, bytes, offset);
      var done = 0;
      while (done < n) {
        final w = _write(fd, buf + done, n - done);
        if (w < 0) throw _fail('Write failed', path);
        done += w;
      }
      offset += n;
    }
  } finally {
    _free(buf);
  }
}

/// Everything [fd] holds, from its current position.
Uint8List readAllFd(int fd, String path) {
  const chunk = 64 * 1024;
  final buf = _malloc(chunk);
  final out = BytesBuilder(copy: false);
  try {
    for (;;) {
      final r = _read(fd, buf, chunk);
      if (r < 0) throw _fail('Read failed', path);
      if (r == 0) break;
      out.add(Uint8List.fromList(buf.asTypedList(r)));
    }
  } finally {
    _free(buf);
  }
  return out.takeBytes();
}

void fchmodFd(int fd, int mode, String path) {
  if (_fchmod(fd, mode) != 0) throw _fail('chmod failed', path);
}

void fsyncFd(int fd, String path) {
  if (_fsync(fd) != 0) throw _fail('Flush failed', path);
}

void closeFd(int fd) {
  _close(fd);
}

/// `unlink(path)`: removes the name itself, never what a link points to.
/// True when it is gone (or was not there).
bool unlinkPath(String path) {
  final p = _cString(path);
  try {
    return _unlink(p) == 0 || _errnoLocation().value == 2;
  } finally {
    _free(p);
  }
}

/// `access(path, W_OK)`: whether this process may write [path].
bool isWritablePath(String path) {
  final p = _cString(path);
  try {
    return _access(p, wOk) == 0;
  } finally {
    _free(p);
  }
}

/// Where [fd] really points: from `/proc/self/fd/<fd>` on Linux, from
/// `fcntl(F_GETPATH)` on macOS; null when it cannot be read (callers fail
/// closed).
String? fdRealPath(int fd) {
  if (_darwin) return _darwinFdPath(fd);
  try {
    return Link('/proc/self/fd/$fd').targetSync();
  } on Object {
    return null;
  }
}

/// What [name] is inside the folder [dirFd] points to, without following a
/// link at [name]: through `/proc/self/fd/<dirFd>` on Linux, which leads to
/// that folder whatever happened to the path that reached it, and with
/// `fstatat(AT_SYMLINK_NOFOLLOW)` on macOS.
FileSystemEntityType fdChildType(int dirFd, String name) => _darwin
    ? _darwinChildType(dirFd, name)
    : FileSystemEntity.typeSync(
        '/proc/self/fd/$dirFd/$name',
        followLinks: false,
      );

// Darwin: F_GETPATH writes at most MAXPATHLEN (1024) bytes.
const int _fGetPath = 50;
const int _maxPathLen = 1024;

final _FcntlPathD _fcntl = _libc.lookupFunction<_FcntlPathC, _FcntlPathD>(
  'fcntl',
);

String? _darwinFdPath(int fd) {
  final buf = _malloc(_maxPathLen);
  try {
    buf.asTypedList(_maxPathLen).fillRange(0, _maxPathLen, 0);
    if (_fcntl(fd, _fGetPath, buf) != 0) return null;
    final bytes = buf.asTypedList(_maxPathLen);
    final end = bytes.indexOf(0);
    if (end <= 0) return null;
    return utf8.decode(bytes.sublist(0, end), allowMalformed: true);
  } on Object {
    return null;
  } finally {
    _free(buf);
  }
}

// Darwin's `struct stat` (64-bit inodes: the only layout on arm64, the
// `$INODE64` one on x86_64): st_dev is 4 bytes, then st_mode, 2 bytes.
const int _darwinStatSize = 144;
const int _darwinModeOffset = 4;
const int _atSymlinkNoFollowDarwin = 0x20;

final _FstatAtD _fstatAt = () {
  for (final name in [r'fstatat$INODE64', 'fstatat']) {
    try {
      return _libc.lookupFunction<_FstatAtC, _FstatAtD>(name);
    } on ArgumentError {
      // arm64 has only the second name.
    }
  }
  throw UnsupportedError('no fstatat in this libc');
}();

FileSystemEntityType _darwinChildType(int dirFd, String name) {
  final p = _cString(name);
  // Room to spare past the struct, should a later system grow it.
  final st = _malloc(_darwinStatSize * 2);
  try {
    if (_fstatAt(dirFd, p, st, _atSymlinkNoFollowDarwin) != 0) {
      return FileSystemEntityType.notFound;
    }
    final b = st.asTypedList(_darwinStatSize);
    final mode = b[_darwinModeOffset] | (b[_darwinModeOffset + 1] << 8);
    return switch (mode & 0xF000) {
      0x8000 => FileSystemEntityType.file,
      0x4000 => FileSystemEntityType.directory,
      0xA000 => FileSystemEntityType.link,
      0x1000 => FileSystemEntityType.pipe,
      0xC000 => FileSystemEntityType.unixDomainSock,
      _ => FileSystemEntityType.notFound,
    };
  } finally {
    _free(p);
    _free(st);
  }
}
