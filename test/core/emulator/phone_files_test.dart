import 'dart:io';

import 'package:brainiac_plus/core/emulator/phone_files.dart';
import 'package:flutter_test/flutter_test.dart';

ProcessResult _out(String s, {int code = 0, String err = ''}) =>
    ProcessResult(0, code, s, err);

const _serial = 'A9VC6R5313004164';

void main() {
  group('path rules', () {
    test('an APK must be an absolute path ending in .apk, any case', () {
      expect(isValidApkPath('/home/u/Downloads/app.apk'), isTrue);
      expect(isValidApkPath('/home/u/Downloads/APP.APK'), isTrue);
      expect(isValidApkPath('app.apk'), isFalse);
      expect(isValidApkPath('-r'), isFalse);
      expect(isValidApkPath('/home/u/notes.txt'), isFalse);
      expect(isValidApkPath('/home/u/app.apk\n'), isFalse);
      expect(isValidApkPath('/home/u/app\u0000.apk'), isFalse);
    });

    test('a phone path is absolute and has no control characters', () {
      expect(isValidPhonePath('/sdcard/Download'), isTrue);
      expect(isValidPhonePath('/sdcard/Download/a.txt'), isTrue);
      expect(isValidPhonePath('sdcard/Download'), isFalse);
      expect(isValidPhonePath('-s'), isFalse);
      expect(isValidPhonePath(''), isFalse);
      expect(isValidPhonePath('/sdcard/a\nb'), isFalse);
    });

    test('a computer path is absolute and has no control characters', () {
      expect(isValidLocalPath('/home/u/out.txt'), isTrue);
      expect(isValidLocalPath('out.txt'), isFalse);
      expect(isValidLocalPath('/home/u/out\r.txt'), isFalse);
    });
  });

  group('PhoneFiles', () {
    late List<List<String>> ran;
    late ProcessResult Function(List<String> args) answer;

    PhoneFiles make({String serial = _serial}) => PhoneFiles(
      serial: serial,
      run: (exe, args) async {
        ran.add([exe, ...args]);
        return answer(args);
      },
    );

    setUp(() {
      ran = [];
      answer = (args) => _out('');
    });

    test('a serial adb could read as an option is refused', () {
      expect(() => make(serial: '-s'), throwsArgumentError);
      expect(() => make(serial: 'a b'), throwsArgumentError);
    });

    group('install', () {
      test(
        'runs adb install -r with the serial and the APK as arguments',
        () async {
          answer = (args) => _out('Performing Streamed Install\nSuccess\n');
          await make().install('/home/u/Downloads/app.apk');
          expect(ran.single, [
            'adb',
            '-s',
            _serial,
            'install',
            '-r',
            '/home/u/Downloads/app.apk',
          ]);
        },
      );

      test(
        'reports progress text before adb runs, then a Success line',
        () async {
          answer = (args) => _out('Success\n');
          final progress = <String>[];
          final outcome = await make().install(
            '/home/u/Downloads/app.apk',
            onProgress: progress.add,
          );
          expect(progress, hasLength(1));
          expect(progress.single, contains('app.apk'));
          expect(outcome.ok, isTrue);
          expect(outcome.message, contains('app.apk'));
        },
      );

      test('a Failure line gives adb reason as the result', () async {
        answer = (args) => _out(
          'Performing Streamed Install\n'
          'Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: signatures differ]\n',
          code: 1,
        );
        final outcome = await make().install('/home/u/app.apk');
        expect(outcome.ok, isFalse);
        expect(outcome.message, contains('INSTALL_FAILED_UPDATE_INCOMPATIBLE'));
      });

      test(
        'a Success line with a non-zero exit is still not a success',
        () async {
          answer = (args) => _out('Success\n', code: 1);
          final outcome = await make().install('/home/u/app.apk');
          expect(outcome.ok, isFalse);
        },
      );

      test(
        'an adb error with no Failure line says adb did not confirm',
        () async {
          answer = (args) => _out('', code: 1, err: 'adb: device offline');
          final outcome = await make().install('/home/u/app.apk');
          expect(outcome.ok, isFalse);
          expect(outcome.message, contains('adb'));
        },
      );

      test('a path that is not an APK is refused before adb runs', () async {
        final outcome = await make().install('/home/u/notes.txt');
        expect(ran, isEmpty);
        expect(outcome.ok, isFalse);
      });

      test(
        'a runner that throws is a failed install, not an exception',
        () async {
          final files = PhoneFiles(
            serial: _serial,
            run: (exe, args) async => throw const ProcessException('adb', []),
          );
          final outcome = await files.install('/home/u/app.apk');
          expect(outcome.ok, isFalse);
        },
      );
    });

    group('pull', () {
      test(
        'runs adb pull with the phone path then the computer path',
        () async {
          answer = (args) =>
              _out('/sdcard/a.txt: 1 file pulled, 0 skipped. 4.0 MB/s\n');
          await make().pull('/sdcard/a.txt', '/home/u/a.txt');
          expect(ran.single, [
            'adb',
            '-s',
            _serial,
            'pull',
            '/sdcard/a.txt',
            '/home/u/a.txt',
          ]);
        },
      );

      test('a file pulled is a success that names the computer path', () async {
        answer = (args) => _out('/sdcard/a.txt: 1 file pulled, 0 skipped.\n');
        final outcome = await make().pull('/sdcard/a.txt', '/home/u/a.txt');
        expect(outcome.ok, isTrue);
        expect(outcome.message, contains('/home/u/a.txt'));
      });

      test(
        'a phone file that does not exist is reported as not pulled',
        () async {
          answer = (args) => _out(
            '',
            code: 1,
            err: "adb: error: remote object '/sdcard/x' does not exist",
          );
          final outcome = await make().pull('/sdcard/x', '/home/u/x');
          expect(outcome.ok, isFalse);
          expect(outcome.message, contains('does not exist'));
        },
      );

      test('exit 0 with zero files pulled is not a success', () async {
        answer = (args) => _out('0 files pulled, 0 skipped.\n');
        final outcome = await make().pull('/sdcard/empty', '/home/u/empty');
        expect(outcome.ok, isFalse);
      });

      test('a relative phone path is refused before adb runs', () async {
        final outcome = await make().pull('sdcard/a.txt', '/home/u/a.txt');
        expect(ran, isEmpty);
        expect(outcome.ok, isFalse);
      });

      test('a relative computer path is refused before adb runs', () async {
        final outcome = await make().pull('/sdcard/a.txt', 'a.txt');
        expect(ran, isEmpty);
        expect(outcome.ok, isFalse);
      });
    });

    group('push', () {
      test(
        'runs adb push with the computer file then the phone directory',
        () async {
          answer = (args) =>
              _out('/home/u/a.txt: 1 file pushed, 0 skipped. 3.0 MB/s\n');
          await make().push('/home/u/a.txt', '/sdcard/Download');
          expect(ran.single, [
            'adb',
            '-s',
            _serial,
            'push',
            '/home/u/a.txt',
            '/sdcard/Download/',
          ]);
        },
      );

      test(
        'the phone directory always ends in a slash, so a missing one is not made into a file',
        () async {
          answer = (args) => _out('1 file pushed, 0 skipped.\n');
          await make().push('/home/u/a.txt', '/sdcard/Download/');
          expect(ran.single.last, '/sdcard/Download/');
        },
      );

      test(
        'a file pushed is a success that names the phone directory',
        () async {
          answer = (args) => _out('1 file pushed, 0 skipped.\n');
          final outcome = await make().push(
            '/home/u/a.txt',
            '/sdcard/Download',
          );
          expect(outcome.ok, isTrue);
          expect(outcome.message, contains('/sdcard/Download'));
        },
      );

      test('an adb failure is reported as not pushed', () async {
        answer = (args) => _out('', code: 1, err: 'adb: error: failed to copy');
        final outcome = await make().push('/home/u/a.txt', '/sdcard/Download');
        expect(outcome.ok, isFalse);
      });

      test('progress text is reported before adb runs', () async {
        answer = (args) => _out('1 file pushed, 0 skipped.\n');
        final progress = <String>[];
        await make().push(
          '/home/u/a.txt',
          '/sdcard/Download',
          onProgress: progress.add,
        );
        expect(progress.single, contains('a.txt'));
      });

      test('a relative phone directory is refused before adb runs', () async {
        final outcome = await make().push('/home/u/a.txt', 'Download');
        expect(ran, isEmpty);
        expect(outcome.ok, isFalse);
      });
    });
  });
}
