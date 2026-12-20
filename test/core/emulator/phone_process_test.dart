import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:brainiac_plus/core/emulator/phone_process.dart';
import 'package:flutter_test/flutter_test.dart';

// The shared process helpers of the «Telefono» panel: a process that runs past
// its timeout is killed, a text output keeps its head and says it was cut, and
// an adb call that does not answer gives a failure instead of hanging the panel.
// These run real POSIX tools (sleep, head, printf) on purpose: the kill and the
// cut are about the real process.

void main() {
  group('runCapped', () {
    test(
      'a process that runs past its timeout is killed and reported',
      () async {
        final watch = Stopwatch()..start();
        final r = await runCapped('sleep', [
          '30',
        ], timeout: const Duration(milliseconds: 200));
        expect(r.exitCode, kTimeoutExitCode);
        expect('${r.stderr}', contains('non ha risposto'));
        expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
      },
    );

    test('a process that finishes keeps its exit code and output', () async {
      final r = await runCapped('printf', [
        'hi',
      ], timeout: const Duration(seconds: 10));
      expect(r.exitCode, 0);
      expect(r.stdout, 'hi');
    });

    test(
      'a text output past the cap keeps its head and says it was cut',
      () async {
        final r = await runCapped(
          'head',
          ['-c', '200000', '/dev/zero'],
          timeout: const Duration(seconds: 10),
          maxBytes: 1000,
        );
        final out = '${r.stdout}';
        expect(r.exitCode, 0);
        expect(out, contains('troncato'));
        expect(out.length, lessThan(1200));
      },
    );

    test('a binary output is never cut', () async {
      final r = await runCapped(
        'head',
        ['-c', '200000', '/dev/zero'],
        timeout: const Duration(seconds: 10),
        binary: true,
      );
      expect(r.stdout, isA<Uint8List>());
      expect((r.stdout as Uint8List).length, 200000);
    });
  });

  group('withAdbTimeout', () {
    test(
      'a call that does not answer in time is a failure, not a hang',
      () async {
        final never = Completer<ProcessResult>();
        final r = await withAdbTimeout(
          () => never.future,
          timeout: const Duration(milliseconds: 20),
        );
        expect(r.exitCode, kTimeoutExitCode);
        expect('${r.stderr}', contains('non ha risposto'));
      },
    );

    test('a call that answers in time keeps its result', () async {
      final r = await withAdbTimeout(
        () async => ProcessResult(1, 0, 'ok', ''),
        timeout: const Duration(seconds: 1),
      );
      expect(r.exitCode, 0);
      expect(r.stdout, 'ok');
    });
  });
}
