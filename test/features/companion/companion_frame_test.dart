import 'package:brainiac_plus/features/companion/companion_frame.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 16, 20);

  test('off: only the version and on=false cross the bus', () {
    final frame = companionFrameOf(
      CompanionInputs(
        speaking: true,
        caption: CompanionCaption(
          text: 'segreto',
          from: CompanionSpeaker.core,
          at: now,
        ),
      ),
      now: now,
    );
    expect(frame, {'v': kCompanionFrameVersion, 'on': false});
  });

  test('the mood follows the order: voice, ear, thought, ask, work', () {
    CompanionMood mood(CompanionInputs x) => companionMoodOf(x);
    expect(mood(const CompanionInputs()), CompanionMood.idle);
    expect(
      mood(const CompanionInputs(agentsRunning: 2)),
      CompanionMood.working,
    );
    expect(
      mood(const CompanionInputs(agentsRunning: 2, needsYou: true)),
      CompanionMood.ask,
    );
    expect(
      mood(const CompanionInputs(needsYou: true, chatBusy: true)),
      CompanionMood.thinking,
    );
    expect(
      mood(const CompanionInputs(chatBusy: true, level: 0.3)),
      CompanionMood.listening,
    );
    expect(
      mood(const CompanionInputs(level: kCompanionVoiceFloor / 2)),
      CompanionMood.idle,
    );
    expect(
      mood(const CompanionInputs(recording: true, speaking: true)),
      CompanionMood.speaking,
    );
  });

  test('the end of a task is told while others go on, after a question', () {
    const news = CompanionInputs(agentsRunning: 1, justDone: true);
    expect(companionMoodOf(news), CompanionMood.done);
    expect(
      companionMoodOf(const CompanionInputs(justDone: true, justFailed: true)),
      CompanionMood.failed,
    );
    expect(
      companionMoodOf(const CompanionInputs(needsYou: true, justFailed: true)),
      CompanionMood.ask,
    );
    expect(companionIsNews(null, now), isFalse);
    expect(companionIsNews(now, now), isTrue);
    expect(companionIsNews(now, now.add(kCompanionNewsLife)), isFalse);
  });

  test('the frame names its mood, and a route only where agents matter', () {
    Map<String, Object?> frame(CompanionInputs x) => companionFrameOf(
      x,
      now: now,
      labelOf: (m) => 'name of ${m.name}',
      agentsRoute: '/agents',
    );
    final working = frame(const CompanionInputs(on: true, agentsRunning: 3));
    expect(working['label'], 'name of working');
    expect(working['agents'], 3);
    expect(working['route'], '/agents');
    final idle = frame(const CompanionInputs(on: true));
    expect(idle['label'], 'name of idle');
    expect(idle['route'], isNull);
  });

  test('level is clamped and rounded to two decimals', () {
    Object? level(double v) => companionFrameOf(
      CompanionInputs(on: true, level: v),
      now: now,
    )['level'];
    expect(level(0.123456), 0.12);
    expect(level(3), 1.0);
    expect(level(-1), 0.0);
  });

  test('a caption shows while fresh, then goes', () {
    final caption = CompanionCaption(
      text: 'Ciao **Core**',
      from: CompanionSpeaker.you,
      at: now,
    );
    final fresh = companionFrameOf(
      CompanionInputs(on: true, caption: caption),
      now: now.add(const Duration(seconds: 3)),
      menu: const {'talk': 'Parla'},
    );
    expect(fresh['caption'], 'Ciao Core');
    expect(fresh['from'], 'you');
    expect(fresh['menu'], {'talk': 'Parla'});
    final old = companionFrameOf(
      CompanionInputs(on: true, caption: caption),
      now: now.add(kCompanionCaptionLife),
    );
    expect(old['caption'], isNull);
    expect(old['from'], isNull);
  });

  test('a long caption is cut, code blocks dropped', () {
    final t = companionCaptionText(
      '```dart\nvoid main() {}\n```\n${'a' * 400}',
    );
    expect(t.length, kCompanionCaptionMax);
    expect(t.endsWith('…'), isTrue);
    expect(t.contains('void main'), isFalse);
  });

  test('hands on is in the frame', () {
    expect(
      companionFrameOf(
        const CompanionInputs(on: true, hands: true),
        now: now,
      )['hands'],
      isTrue,
    );
  });
}
