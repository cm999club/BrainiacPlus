/// The fixed phrases spoken by Bram, the voice of the «Il cervello è tuo»
/// campaign. Bram cannot run on this machine (it is an ElevenLabs voice), so
/// it reaches the app only as recordings: one file per phrase, in
/// `assets/audio/brand_voice/<lang>/<key>.wav`. Live replies stay with piper.
///
/// The text here is what the recording says, word for word: if a phrase
/// changes, its file is generated again. Design:
/// `docs/superpowers/specs/2026-12-04-brand-voice-design.md`.
enum BrandVoiceLine {
  welcome(
    'welcome',
    'Ciao! Sono BrainiacPlus. Il cervello è tuo: vivo qui, nel tuo computer.',
  ),
  brain(
    'brain',
    "Prima di tutto, il cervello. Un'intelligenza artificiale locale, che gira sulla tua macchina.",
  ),
  voice('voice', 'Puoi parlarmi, e io ti rispondo. Tutto resta qui.'),
  phone('phone', "Se vuoi, parlami anche dal telefono, da un'altra stanza."),
  station(
    'station',
    'Ultima cosa: dimmi dove lavori, e io sono sempre pronto.',
  ),
  enterBoard('enter_board', 'Fatto. Ti faccio vedere casa.');

  const BrandVoiceLine(this.key, this.text);

  /// File name without extension, the same in every language folder.
  final String key;

  /// What the Italian recording says.
  final String text;

  /// Languages that have recordings. Elsewhere the app plays nothing:
  /// an Italian voice over an English screen would be wrong, not charming.
  static const languages = {'it'};

  String assetPath(String language) =>
      'assets/audio/brand_voice/$language/$key.wav';

  /// The phrase for a step of the first-run wizard (identity, brain, voice,
  /// phone, GitHub, station), or null past the last one. GitHub (step 4,
  /// added on 2026-12-06) has no recording yet: Bram stays quiet there.
  static BrandVoiceLine? forWizardStep(int step) => switch (step) {
    0 => welcome,
    1 => brain,
    2 => voice,
    3 => phone,
    5 => station,
    _ => null,
  };
}
