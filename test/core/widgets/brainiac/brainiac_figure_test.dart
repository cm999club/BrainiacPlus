import 'dart:io';

import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/core/widgets/brainiac/brainiac_figure.dart';
import 'package:brainiac_plus/core/widgets/brainiac/brainiac_guide.dart';
import 'package:brainiac_plus/core/widgets/brainiac/brainiac_lines.dart';
import 'package:brainiac_plus/core/widgets/cosmic/cosmic_backdrop.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('every pose has its image in the bundle', () {
    for (final pose in BrainiacPose.values) {
      final path = brainiacAsset(pose);
      expect(File(path).existsSync(), isTrue, reason: path);
    }
    expect(
      brainiacAsset(BrainiacPose.saluto),
      'assets/images/brainiac/saluto_corti.webp',
    );
  });

  test('short hair when she appears or waits, long when she works', () {
    expect(brainiacLookOf(BrainiacPose.inPiedi), BrainiacLook.corti);
    expect(brainiacLookOf(BrainiacPose.saluto), BrainiacLook.corti);
    expect(brainiacLookOf(BrainiacPose.pensiero), BrainiacLook.capelli);
    expect(brainiacLookOf(BrainiacPose.divina), BrainiacLook.capelli);
  });

  test('the Core mood picks her pose', () {
    expect(brainiacPoseForMood('idle'), BrainiacPose.inPiedi);
    expect(brainiacPoseForMood('thinking'), BrainiacPose.pensiero);
    expect(brainiacPoseForMood('alert'), BrainiacPose.saluto);
  });

  test('the tour lines are Bram\'s words, services and GitHub have theirs', () {
    final t = italianL10n;
    expect(
      brainiacLineForWizardStep(t, 0),
      'Ciao! Sono BrainiacPlus. Il cervello è tuo: vivo qui, nel tuo computer.',
    );
    expect(brainiacLineForWizardStep(t, 1), t.brWzServices);
    expect(brainiacLineForWizardStep(t, 5), t.brWzGithub);
    expect(brainiacLineForWizardStep(t, 6), t.brWzStation);
    expect(brainiacPoseForWizardStep(6), BrainiacPose.divina);
  });

  test('her eyes stay lit about a reading pace, within bounds', () {
    expect(brainiacSpeakTime('Ciao'), const Duration(milliseconds: 1200));
    expect(brainiacSpeakTime('x' * 500), const Duration(seconds: 6));
  });

  // Motion is off in tests, and that hid a first frame that threw in every
  // debug build.
  testWidgets('moving, she can speak from her first frame', (tester) async {
    CosmicMotion.enabled = true;
    addTearDown(() => CosmicMotion.enabled = false);
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: BrainiacFigure(
            pose: BrainiacPose.inPiedi,
            height: 200,
            utterance: 'Ciao!',
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final eyes = find.byKey(const ValueKey('brainiac-speaking'));
    expect(eyes, findsOneWidget);
    await tester.pump(brainiacSpeakTime('Ciao!'));
    await tester.pump();
    expect(eyes, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('frozen, the guide shows the whole line and lit eyes', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: BrainiacGuide(
              pose: BrainiacPose.saluto,
              line: 'Ciao!',
              figureHeight: 200,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final text = tester.widget<Text>(
      find.byKey(const ValueKey('brainiac-bubble-text')),
    );
    expect(text.textSpan!.toPlainText(), 'Ciao!');
    expect(find.byKey(const ValueKey('brainiac-speaking')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('brainiac-figure-saluto')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('with motion she curls up into the logo after a quiet spell, '
      'and a new line wakes her', (tester) async {
    Widget figure(String line) => MaterialApp(
      home: Center(
        child: BrainiacFigure(
          pose: BrainiacPose.inPiedi,
          height: 200,
          utterance: line,
          restAfter: const Duration(seconds: 30),
          motion: true,
        ),
      ),
    );
    await tester.pumpWidget(figure('Pronto'));
    expect(
      find.byKey(const ValueKey('brainiac-figure-inPiedi')),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 31));
    expect(
      find.byKey(const ValueKey('brainiac-figure-riposo')),
      findsOneWidget,
    );
    await tester.pumpWidget(figure('Sto lavorando'));
    expect(
      find.byKey(const ValueKey('brainiac-figure-inPiedi')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
