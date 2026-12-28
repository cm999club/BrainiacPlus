import '../../l10n/l10n.dart';
import 'brainiac_figure.dart';

/// What Brainiac says and how she stands, in one place. She only reuses
/// what the app already says: the Core's presence line on the dashboard,
/// Bram's tour phrases in the first-run wizard, the chat's greeting. No
/// phrase of hers is generated: they are all fixed and translated.

/// Her pose for a step of the first-run wizard (identity, brain, voice,
/// phone, GitHub, station).
BrainiacPose brainiacPoseForWizardStep(int step) => switch (step) {
  0 => BrainiacPose.saluto,
  1 => BrainiacPose.inPiedi,
  2 => BrainiacPose.pensiero,
  3 => BrainiacPose.inPiedi,
  4 => BrainiacPose.saluto,
  5 => BrainiacPose.pensiero,
  _ => BrainiacPose.divina,
};

/// Her line for a step of the first-run wizard: the words Bram's recording
/// says (word for word in Italian), and one for the services and one for
/// GitHub, which have no recording.
String brainiacLineForWizardStep(AppLocalizations t, int step) =>
    switch (step) {
      0 => t.brWzWelcome,
      1 => t.brWzServices,
      2 => t.brWzBrain,
      3 => t.brWzVoice,
      4 => t.brWzPhone,
      5 => t.brWzGithub,
      _ => t.brWzStation,
    };

/// Her pose for the Core's mood name (`idle`, `thinking`, `alert`): at
/// rest she listens, at work she thinks, and when something needs the
/// person she raises an arm.
BrainiacPose brainiacPoseForMood(String mood) => switch (mood) {
  'thinking' => BrainiacPose.pensiero,
  'alert' => BrainiacPose.saluto,
  _ => BrainiacPose.inPiedi,
};

/// Her state for the Core's mood name, plus what the mood alone does not
/// say: the sensors still starting ([warming]) and the ear open
/// ([listening]). Work and alarms win over listening.
BrainiacMood brainiacMoodOf(
  String mood, {
  bool warming = false,
  bool listening = false,
}) => switch (mood) {
  'thinking' => BrainiacMood.lavoro,
  'alert' => BrainiacMood.allarme,
  _ when warming => BrainiacMood.sveglia,
  _ when listening => BrainiacMood.ascolto,
  _ => BrainiacMood.calma,
};
