/// What a transcription really holds of someone's words.
library;

/// Whisper names what it hears besides speech: `[Musica]`, `[BLANK_AUDIO]`,
/// `(applausi)`, `*ride*`, `♪`.
final _bracketed = RegExp(r'\[[^\]]*\]|[♪♫🎵🎶]+', unicode: true);
final _asides = RegExp(r'\([^)]*\)|\*[^*]*\*');
final _wordCharacter = RegExp(r'[\p{L}\p{N}]', unicode: true);

/// On silence Whisper also writes the credits of the subtitles it learned
/// from. Nobody dictates these.
final _subtitleCredits = RegExp(
  r'^\W*(sottotitoli|subtitles?|subt[ií]tulos|legendas?)\b.*'
  r'(amara\.org|qtss)\W*$',
  caseSensitive: false,
  dotAll: true,
);

/// [transcript] without the noises, or null when nobody spoke.
///
/// A noise is not a request: on 2026-12-27 «[Musica]» reached the agent,
/// which made a project out of it. Words between round brackets or asterisks
/// go only when nothing else was said: next to real words they may be words.
String? spokenWords(String transcript) {
  final spoken = transcript.replaceAll(_bracketed, ' ');
  if (!_wordCharacter.hasMatch(spoken.replaceAll(_asides, ' '))) return null;
  if (_subtitleCredits.hasMatch(spoken.trim())) return null;
  if (spoken == transcript) return transcript.trim();
  return spoken.replaceAll(RegExp(r'[ \t]{2,}'), ' ').trim();
}
