// The descriptor calls behind SafeGit and the bookkeeping writer, tried on
// the machine that runs the test: Linux here, macOS in the macos-build
// workflow (which runs this folder on a real Mac). The flag values and the
// struct layout differ between the two; only a run there proves them.
import 'dart:convert';
import 'dart:io';

import 'package:brainiac_plus/core/services/posix_fd.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late String dir;

  setUp(() {
    // The real path: /tmp is a link on macOS, and descriptors say where
    // they really point.
    dir = Directory.systemTemp
        .createTempSync('posix_fd')
        .resolveSymbolicLinksSync();
  });
  tearDown(() => Directory(dir).deleteSync(recursive: true));

  test('the calls are offered on Linux and macOS', () {
    expect(posixFdCalls, Platform.isLinux || Platform.isMacOS);
  });

  group('descriptors', () {
    test('a folder descriptor says where it really points', () {
      final fd = openFd(dir, oPath | oDirectory | oCloexec);
      try {
        expect(fdRealPath(fd), dir);
      } finally {
        closeFd(fd);
      }
    });

    test('O_DIRECTORY refuses a file', () {
      File('$dir/f').writeAsStringSync('x');
      expect(
        () => openFd('$dir/f', oPath | oDirectory | oCloexec),
        throwsA(isA<FileSystemException>()),
      );
    });

    test('create exclusively, write, read back through one descriptor', () {
      final path = '$dir/new';
      final fd = openFd(path, oWronly | oCreat | oExcl | oCloexec, 0x180);
      try {
        writeFd(fd, utf8.encode('ciao'), path);
        fsyncFd(fd, path);
        expect(fdRealPath(fd), path);
      } finally {
        closeFd(fd);
      }
      expect(File(path).readAsStringSync(), 'ciao');
      expect(File(path).statSync().mode & 0x1ff, 0x180);

      final r = openFd(path, oRdonly | oCloexec | oNonblock);
      try {
        expect(utf8.decode(readAllFd(r, path)), 'ciao');
      } finally {
        closeFd(r);
      }
    });

    test('O_EXCL refuses a name already there, a link included', () {
      File('$dir/target').writeAsStringSync('keep');
      Link('$dir/link').createSync('$dir/target');
      for (final name in ['target', 'link']) {
        Object? error;
        try {
          closeFd(openFd('$dir/$name', oWronly | oCreat | oExcl | oCloexec));
        } on FileSystemException catch (e) {
          error = e;
        }
        expect(
          (error as FileSystemException?)?.osError?.errorCode,
          errnoExist,
          reason: name,
        );
      }
      expect(File('$dir/target').readAsStringSync(), 'keep');
    });

    test('what a name is inside a folder, links not followed', () {
      File('$dir/file').writeAsStringSync('x');
      Directory('$dir/sub').createSync();
      Link('$dir/link').createSync('$dir/file');
      Link('$dir/dangling').createSync('$dir/nothing');
      final fd = openFd(dir, oPath | oDirectory | oCloexec);
      try {
        expect(fdChildType(fd, 'file'), FileSystemEntityType.file);
        expect(fdChildType(fd, 'sub'), FileSystemEntityType.directory);
        expect(fdChildType(fd, 'link'), FileSystemEntityType.link);
        expect(fdChildType(fd, 'dangling'), FileSystemEntityType.link);
        expect(fdChildType(fd, 'missing'), FileSystemEntityType.notFound);
      } finally {
        closeFd(fd);
      }
    });

    test('openat, renameat and unlinkat stay inside the folder held', () {
      final fd = openFd(dir, oPath | oDirectory | oCloexec);
      try {
        mkdirAt(fd, 'tmp', 0x1c0);
        final sub = openAtFd(fd, 'tmp', oPath | oDirectory | oCloexec);
        try {
          expect(fdRealPath(sub), '$dir/tmp');
          final f = openAtFd(
            sub,
            'a',
            oWronly | oCreat | oExcl | oCloexec,
            0x180,
          );
          writeFd(f, utf8.encode('1'), 'a');
          closeFd(f);
          // Over a link: the link is replaced, not followed.
          File('$dir/victim').writeAsStringSync('keep');
          Link('$dir/b').createSync('$dir/victim');
          renameAt(sub, 'a', fd, 'b');
        } finally {
          closeFd(sub);
        }
        expect(fdChildType(fd, 'b'), FileSystemEntityType.file);
        expect(File('$dir/b').readAsStringSync(), '1');
        expect(File('$dir/victim').readAsStringSync(), 'keep');
        expect(unlinkAt(fd, 'tmp', atRemoveDir), isTrue);
        expect(fdChildType(fd, 'tmp'), FileSystemEntityType.notFound);
        expect(unlinkAt(fd, 'b'), isTrue);
        expect(unlinkAt(fd, 'b'), isTrue, reason: 'already gone');
      } finally {
        closeFd(fd);
      }
    });

    test('a folder moved away is noticed through its descriptor', () {
      Directory('$dir/git').createSync();
      final fd = openFd('$dir/git', oPath | oDirectory | oCloexec);
      try {
        Directory('$dir/git').renameSync('$dir/moved');
        Link('$dir/git').createSync('$dir/moved');
        expect(fdRealPath(fd), '$dir/moved');
      } finally {
        closeFd(fd);
      }
    });

    test('a missing name carries ENOENT', () {
      Object? error;
      try {
        closeFd(openFd('$dir/none', oRdonly | oCloexec));
      } on FileSystemException catch (e) {
        error = e;
      }
      expect((error as FileSystemException?)?.osError?.errorCode, errnoNoEnt);
    });
  }, skip: !posixFdCalls);
}
