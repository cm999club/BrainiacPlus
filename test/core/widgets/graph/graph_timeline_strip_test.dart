import 'package:brainiac_plus/core/graph/graph_timeline.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/widgets/graph/graph_timeline_strip.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../support/find_tooltip.dart';

// F4 spec §6.2–§6.4, commit 28: the time-lapse's clock and its strip. The
// clock plays at most 10 steps a second in 4–20 s, pauses, scrubs, and
// gives a new frame a new revision and a new mask; the strip says the
// source, the moment and «N di M», and answers Space, the arrows and Esc.
// The timers run in testWidgets' fake time (the fake_async package is not
// a direct dependency of the app).

final _t0 = DateTime.utc(2026, 10, 11, 15, 24);

/// [moments] births one minute apart, `k0` first.
GraphTimeline _timeline(int moments) => GraphTimeline([
  for (var i = 0; i < moments; i++)
    TimelineEvent(
      at: _t0.add(Duration(minutes: i)),
      key: 'k$i',
      kind: TimelineEventKind.born,
    ),
]);

String _two(int n) => n.toString().padLeft(2, '0');

/// «11/10/2026 17:24» in this machine's local time.
String _local(DateTime at) {
  final t = at.toLocal();
  return '${_two(t.day)}/${_two(t.month)}/${t.year} '
      '${_two(t.hour)}:${_two(t.minute)}';
}

/// Runs [body] with a playback and disposes it before the test ends, so no
/// timer is left pending.
Future<void> _with(
  GraphTimelinePlayback playback,
  Future<void> Function(GraphTimelinePlayback p) body,
) async {
  try {
    await body(playback);
  } finally {
    playback.dispose();
  }
}

final _play = find.byKey(const ValueKey('timeline.play'));
final _scrubber = find.byKey(const ValueKey('timeline.scrubber'));
final _strip = find.byKey(const ValueKey('timeline.strip'));
final _moment = find.byKey(const ValueKey('timeline.moment'));

void main() {
  group('the clock', () {
    test('a run lasts steps × 100 ms, between 4 and 20 s, and a tick never '
        'comes more than 10 times a second', () {
      for (final steps in [1, 2, 3, 7, 39, 40, 41, 100, 199, 200]) {
        final total = GraphTimelinePlayback.durationFor(steps);
        final tick = GraphTimelinePlayback.tickFor(steps);
        expect(
          total.inMilliseconds,
          inInclusiveRange(4000, 20000),
          reason: '$steps steps',
        );
        expect(
          tick.inMilliseconds,
          greaterThanOrEqualTo(100),
          reason: '$steps steps',
        );
        // Ogni passo resta in vista un tick: il giro dura quanto la durata.
        expect(
          (total - tick * steps).inMicroseconds,
          inInclusiveRange(0, steps),
          reason: '$steps steps',
        );
      }
      expect(GraphTimelinePlayback.durationFor(7), const Duration(seconds: 4));
      expect(
        GraphTimelinePlayback.durationFor(100),
        const Duration(seconds: 10),
      );
      expect(
        GraphTimelinePlayback.durationFor(200),
        const Duration(seconds: 20),
      );
      expect(
        GraphTimelinePlayback.tickFor(200),
        const Duration(milliseconds: 100),
      );
    });

    testWidgets('200 steps play at 10 a second and stop on the last after '
        '20 s', (tester) async {
      await _with(GraphTimelinePlayback(_timeline(200), units: 200), (p) async {
        expect(p.playing, isTrue);
        expect(p.step, 0);
        var frames = 0;
        p.addListener(() => frames++);
        for (var s = 1; s <= 19; s++) {
          final before = frames;
          await tester.pump(const Duration(seconds: 1));
          expect(frames - before, lessThanOrEqualTo(10), reason: 'second $s');
          expect(p.step, 10 * s);
          expect(p.playing, isTrue);
        }
        await tester.pump(const Duration(milliseconds: 900));
        expect(p.step, 199);
        expect(p.atEnd, isTrue);
        expect(p.playing, isTrue, reason: 'the last step shows for a tick');
        await tester.pump(const Duration(milliseconds: 100));
        expect(p.playing, isFalse);
        expect(p.step, 199);
        await tester.pump(const Duration(seconds: 5));
        expect(frames, 200, reason: '199 steps, then the stop');
      });
    });

    testWidgets('7 steps take 4 s', (tester) async {
      await _with(GraphTimelinePlayback(_timeline(7), units: 20), (p) async {
        await tester.pump(const Duration(milliseconds: 3900));
        expect(p.step, 6);
        expect(p.playing, isTrue);
        await tester.pump(const Duration(milliseconds: 100));
        expect(p.playing, isFalse);
      });
    });

    testWidgets('⏸ stops the clock; ▶ goes on from there, and from the end '
        'starts again', (tester) async {
      await _with(GraphTimelinePlayback(_timeline(200), units: 200), (p) async {
        await tester.pump(const Duration(seconds: 1));
        expect(p.step, 10);
        p.pause();
        expect(p.playing, isFalse);
        await tester.pump(const Duration(seconds: 3));
        expect(p.step, 10);
        p.play();
        await tester.pump(const Duration(seconds: 1));
        expect(p.step, 20);
        p.seek(199);
        expect(p.playing, isFalse);
        p.play();
        expect(p.step, 0);
        expect(p.playing, isTrue);
        p.toggle();
        expect(p.playing, isFalse);
        p.toggle();
        expect(p.playing, isTrue);
      });
    });

    testWidgets('the scrubber: a step by hand pauses and moves there, '
        'within the steps', (tester) async {
      await _with(GraphTimelinePlayback(_timeline(7), units: 20), (p) async {
        p.seek(4);
        expect((p.step, p.playing), (4, false));
        expect(p.moment, _t0.add(const Duration(minutes: 4)));
        p.seek(99);
        expect(p.step, 6);
        p.seek(-3);
        expect(p.step, 0);
        p.stepBy(1);
        expect(p.step, 1);
        p.stepBy(-1);
        p.stepBy(-1);
        expect(p.step, 0);
        p.play();
        p.stepBy(1);
        expect((p.step, p.playing), (1, false));
        await tester.pump(const Duration(seconds: 2));
        expect(p.step, 1);
      });
    });

    // TQ4: on the step already shown nothing moves, so only «it was
    // playing» tells the listeners the clock stopped.
    testWidgets('a seek to the step shown, while playing, pauses and tells '
        'the listeners once', (tester) async {
      await _with(GraphTimelinePlayback(_timeline(7), units: 20), (p) async {
        expect(p.playing, isTrue);
        var heard = 0;
        p.addListener(() => heard++);
        p.seek(p.step);
        expect((p.step, p.playing), (0, false));
        expect(heard, 1);
        // Paused already, the same seek says nothing new.
        p.seek(p.step);
        expect(heard, 1);
      });
    });

    testWidgets('a different frame gets a new revision and a new list; an '
        'identical one allocates nothing', (tester) async {
      await _with(GraphTimelinePlayback(_timeline(7), units: 20), (p) async {
        p.pause();
        final keys = ['k0', 'k1', 'k2', 'k3', 'always'];
        final revision = p.revision;
        final first = p.unbornMask(keys);
        expect(first, [0, 1, 1, 1, 0]);
        expect(identical(p.unbornMask(keys), first), isTrue);

        var heard = 0;
        p.addListener(() => heard++);
        p.seek(0);
        expect(p.revision, revision);
        expect(heard, 0);
        expect(identical(p.unbornMask(keys), first), isTrue);

        p.seek(2);
        expect(p.revision, isNot(revision));
        expect(heard, 1);
        final third = p.unbornMask(keys);
        expect(identical(third, first), isFalse);
        expect(third, [0, 0, 0, 1, 0]);
        expect(first, [0, 1, 1, 1, 0], reason: 'a frame\'s mask is its own');
        expect(identical(p.unbornMask(keys), third), isTrue);

        // Altre chiavi, stesso fotogramma: una lista per quelle chiavi.
        final other = p.unbornMask(['k3']);
        expect(other, [1]);
        expect(identical(p.unbornMask(['k3']), other), isFalse);
      });
    });

    testWidgets('reduced motion opens paused on the first step, and plays '
        'one step a second as a reveal', (tester) async {
      await _with(
        GraphTimelinePlayback(_timeline(200), units: 20, reducedMotion: true),
        (p) async {
          expect((p.step, p.playing), (0, false));
          expect(p.mode, GraphTimelineMode.reveal);
          await tester.pump(const Duration(seconds: 5));
          expect(p.step, 0);
          p.play();
          await tester.pump(const Duration(milliseconds: 999));
          expect(p.step, 0);
          await tester.pump(const Duration(milliseconds: 1));
          expect(p.step, 1);
          await tester.pump(const Duration(seconds: 1));
          expect(p.step, 2);
          expect(p.tick, const Duration(seconds: 1));
        },
      );
    });

    test('growth up to 500 units, a reveal above', () {
      expect(
        GraphTimelinePlayback.modeFor(units: 500, reducedMotion: false),
        GraphTimelineMode.growth,
      );
      expect(
        GraphTimelinePlayback.modeFor(units: 501, reducedMotion: false),
        GraphTimelineMode.reveal,
      );
      expect(
        GraphTimelinePlayback.modeFor(units: 10, reducedMotion: true),
        GraphTimelineMode.reveal,
      );
    });
  });

  group('the strip', () {
    var closed = 0;

    Future<void> pump(
      WidgetTester tester,
      GraphTimelinePlayback playback, {
      Size? size,
      String source = '7 esecuzioni',
    }) async {
      closed = 0;
      if (size != null) {
        tester.view
          ..physicalSize = size
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
      }
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: GraphTimelineStrip(
                  key: const ValueKey('timeline.strip'),
                  playback: playback,
                  source: source,
                  onClose: () => closed++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('a seek to the step shown while it plays: the strip shows '
        '▶, and ▶ plays again', (tester) async {
      await _with(GraphTimelinePlayback(_timeline(7), units: 20), (p) async {
        await pump(tester, p);
        expect(
          find.descendant(of: _play, matching: find.byIcon(AppIcons.pause)),
          findsOne,
        );
        p.seek(p.step);
        await tester.pump();
        expect(
          find.descendant(of: _play, matching: find.byIcon(AppIcons.play)),
          findsOne,
        );
        await tester.tap(_play);
        await tester.pump();
        expect(p.playing, isTrue);
      });
    });

    for (final size in const [Size(800, 600), Size(1366, 768)]) {
      group('at ${size.width.toInt()}×${size.height.toInt()}', () {
        testWidgets('one row: «CRESCITA», the source, ⏸, the scrubber, the '
            'moment and «1 di 7», ✕', (tester) async {
          await _with(GraphTimelinePlayback(_timeline(7), units: 20), (
            p,
          ) async {
            await pump(tester, p, size: size);
            expect(tester.takeException(), isNull);
            expect(tester.getSize(_strip).height, GraphTimelineStrip.height);
            expect(find.text('CRESCITA'), findsOne);
            expect(find.textContaining('7 esecuzioni'), findsOne);
            expect(
              find.descendant(of: _play, matching: find.byIcon(AppIcons.pause)),
              findsOne,
            );
            expect(findTooltip('Pausa'), findsOne);
            expect(_scrubber, findsOne);
            expect(find.text('${_local(_t0)} · 1 di 7'), findsOne);
            expect(find.byIcon(AppIcons.sprout), findsOne);
            await tester.tap(findTooltip('Chiudi la crescita'));
            expect(closed, 1);
          });
        });

        testWidgets('⏸ pauses and shows ▶; ▶ plays again', (tester) async {
          await _with(GraphTimelinePlayback(_timeline(7), units: 20), (
            p,
          ) async {
            await pump(tester, p, size: size);
            await tester.tap(_play);
            await tester.pump();
            expect(p.playing, isFalse);
            expect(
              find.descendant(of: _play, matching: find.byIcon(AppIcons.play)),
              findsOne,
            );
            expect(findTooltip('Riproduci'), findsOne);
            await tester.tap(_play);
            await tester.pump();
            expect(p.playing, isTrue);
          });
        });

        testWidgets('the clock moves the scrubber and the moment', (
          tester,
        ) async {
          await _with(GraphTimelinePlayback(_timeline(7), units: 20), (
            p,
          ) async {
            await pump(tester, p, size: size);
            await tester.pump(p.tick * 2);
            expect(tester.widget<Slider>(_scrubber).value, 2);
            expect(
              find.text(
                '${_local(_t0.add(const Duration(minutes: 2)))} · '
                '3 di 7',
              ),
              findsOne,
            );
          });
        });

        testWidgets('dragging the scrubber to its end pauses on the last '
            'step', (tester) async {
          await _with(GraphTimelinePlayback(_timeline(7), units: 20), (
            p,
          ) async {
            await pump(tester, p, size: size);
            final box = tester.getRect(_scrubber);
            await tester.dragFrom(
              box.centerLeft + const Offset(12, 0),
              Offset(box.width, 0),
            );
            await tester.pump();
            expect((p.step, p.playing), (6, false));
            expect(find.textContaining('7 di 7'), findsOne);
          });
        });

        testWidgets('the scrubber is called «Momento»; the moment is a live '
            'region only while paused', (tester) async {
          final semantics = tester.ensureSemantics();
          await _with(GraphTimelinePlayback(_timeline(7), units: 20), (
            p,
          ) async {
            await pump(tester, p, size: size);
            expect(
              tester.getSemantics(_scrubber),
              isSemantics(label: 'Momento', isSlider: true),
            );
            expect(
              tester.getSemantics(_moment).flagsCollection.isLiveRegion,
              isFalse,
            );
            await tester.tap(_play);
            await tester.pump();
            expect(
              tester.getSemantics(_moment).flagsCollection.isLiveRegion,
              isTrue,
            );
          });
          semantics.dispose();
        });

        testWidgets('with the strip in focus: Space pauses and plays, the '
            'arrows move a step, Esc closes', (tester) async {
          await _with(GraphTimelinePlayback(_timeline(7), units: 20), (
            p,
          ) async {
            await pump(tester, p, size: size);
            await tester.sendKeyEvent(LogicalKeyboardKey.space);
            await tester.pump();
            expect(p.playing, isFalse);
            await tester.sendKeyEvent(LogicalKeyboardKey.space);
            await tester.pump();
            expect(p.playing, isTrue);
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            await tester.pump();
            expect((p.step, p.playing), (1, false));
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
            await tester.pump();
            expect(p.step, 1);
            expect(closed, 0);
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pump();
            expect(closed, 1);
          });
        });
      });
    }

    testWidgets('it takes the focus even when the page holds it, and gives '
        'it back when it goes', (tester) async {
      final page = FocusNode(debugLabel: 'page');
      addTearDown(page.dispose);
      final shown = ValueNotifier(false);
      addTearDown(shown.dispose);
      await _with(GraphTimelinePlayback(_timeline(7), units: 20), (p) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Focus(
                focusNode: page,
                autofocus: true,
                child: ValueListenableBuilder<bool>(
                  valueListenable: shown,
                  builder: (context, open, _) => open
                      ? GraphTimelineStrip(
                          key: const ValueKey('timeline.strip'),
                          playback: p,
                          source: '7 esecuzioni',
                          onClose: () => shown.value = false,
                        )
                      : const SizedBox(),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(FocusManager.instance.primaryFocus, page);
        shown.value = true;
        await tester.pump();
        await tester.pump();
        expect(FocusManager.instance.primaryFocus, isNot(page));
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        expect(p.playing, isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump();
        expect(_strip, findsNothing);
        expect(FocusManager.instance.primaryFocus, page);
      });
    });

    testWidgets('narrow: two rows, nothing overflows', (tester) async {
      await _with(GraphTimelinePlayback(_timeline(7), units: 20), (p) async {
        await pump(
          tester,
          p,
          size: const Size(460, 380),
          source: 'git + 3 esecuzioni',
        );
        expect(tester.takeException(), isNull);
        expect(tester.getSize(_strip).height, GraphTimelineStrip.twoRowHeight);
        expect(
          GraphTimelineStrip.heightFor(436),
          GraphTimelineStrip.twoRowHeight,
        );
        expect(GraphTimelineStrip.heightFor(776), GraphTimelineStrip.height);
        expect(find.text('${_local(_t0)} · 1 di 7'), findsOne);
      });
    });
  });
}
