/// The guards of the live checks (test/live/live_guards.dart), in the gate:
/// they must not ask for an engine that is not up, and must still refuse a
/// GPU that is busy.
library;

import 'package:flutter_test/flutter_test.dart';

import 'live_guards.dart';

void main() {
  group('no agent run', () {
    test('passes when none runs', () async {
      await requireNoAgentRun(running: () async => false);
    });

    test('fails and says why when one runs', () async {
      await expectLater(
        requireNoAgentRun(running: () async => true),
        throwsA(
          isA<TestFailure>().having(
            (e) => e.message,
            'message',
            contains('project_agent_drive_test'),
          ),
        ),
      );
    });
  });

  group('Qwen idle', () {
    test('a Qwen that is not up has no slots to look at: it passes without '
        'asking for them', () async {
      var asked = false;
      await requireQwenIdle(
        answers: () async => false,
        slots: () async {
          asked = true;
          throw StateError('connection refused');
        },
      );
      expect(asked, isFalse);
    });

    test('passes when no slot is processing', () async {
      await requireQwenIdle(
        answers: () async => true,
        slots: () async => [
          {'id': 0, 'is_processing': false},
        ],
      );
    });

    test('fails when a slot is processing', () async {
      await expectLater(
        requireQwenIdle(
          answers: () async => true,
          slots: () async => [
            {'id': 0, 'is_processing': false},
            {'id': 1, 'is_processing': true},
          ],
        ),
        throwsA(
          isA<TestFailure>().having(
            (e) => e.message,
            'message',
            contains('slot of llama-server is processing'),
          ),
        ),
      );
    });
  });

  group('VRAM under a limit', () {
    const fourGib = 4 * 1024 * 1024 * 1024;

    test('passes with only the desktop on the GPU', () async {
      await requireVramUnder(fourGib, used: () async => 644245094);
    });

    test(
      'fails at the limit and over it, saying how much the GPU holds',
      () async {
        await expectLater(
          requireVramUnder(fourGib, used: () async => fourGib),
          throwsA(isA<TestFailure>()),
        );
        await expectLater(
          requireVramUnder(fourGib, used: () async => 34049347584),
          throwsA(
            isA<TestFailure>().having(
              (e) => e.message,
              'message',
              allOf(contains('31.7 GiB'), contains('not free')),
            ),
          ),
        );
      },
    );

    test('fails when the VRAM cannot be read', () async {
      await expectLater(
        requireVramUnder(fourGib, used: () async => null),
        throwsA(
          isA<TestFailure>().having(
            (e) => e.message,
            'message',
            contains('cannot be read'),
          ),
        ),
      );
    });
  });

  group('ComfyUI idle', () {
    test('passes with an empty queue', () async {
      await requireComfyIdle(queue: () async => (running: 0, pending: 0));
    });

    test('fails with a job running or waiting', () async {
      for (final jobs in const [
        (running: 1, pending: 0),
        (running: 0, pending: 2),
      ]) {
        await expectLater(
          requireComfyIdle(queue: () async => jobs),
          throwsA(
            isA<TestFailure>().having(
              (e) => e.message,
              'message',
              contains('the GPU is not free'),
            ),
          ),
        );
      }
    });

    test(
      'fails when ComfyUI does not answer, naming how to start it',
      () async {
        await expectLater(
          requireComfyIdle(queue: () async => null),
          throwsA(
            isA<TestFailure>().having(
              (e) => e.message,
              'message',
              contains('docker start comfyui'),
            ),
          ),
        );
      },
    );
  });
}
