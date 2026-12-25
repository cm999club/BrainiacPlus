// The words of the outcomes in the app's language. The catalogue
// (`core/project_recipes/project_outcome.dart`) stays Italian and pure Dart:
// its words are the fallback.
import '../../l10n/l10n.dart';
import '../../project_recipes/project_outcome.dart';

/// The choices whose values are words («Diretto»), not measures («30 s»).
const _wordChoices = {'tone', 'style'};

extension OutcomeGroupWords on OutcomeGroup {
  String labelIn(AppLocalizations t) => t.outcomeGroup(name, label);
}

extension ProjectOutcomeWords on ProjectOutcome {
  String get _key => id.replaceAll('-', '_');

  String labelIn(AppLocalizations t) => t.outcomeLabel(_key, label);
  String blurbIn(AppLocalizations t) => t.outcomeBlurb(_key, blurb);

  /// An example of what to write in «Di cosa parla?».
  String hintIn(AppLocalizations t) => t.outcomeHint(_key, '');

  /// What it can have inside, ready to tick.
  List<String> pointsIn(AppLocalizations t) =>
      _lines(t.outcomePoints(_key, ''));

  /// The first things to ask the assistant once the project is there.
  List<String> firstRequestsIn(AppLocalizations t) =>
      _lines(t.outcomeFirst(_key, ''));

  /// The files that come out of it; empty for software.
  String deliveryIn(AppLocalizations t) => t.outcomeDelivery(_key, '');

  /// What the search reads: the name in this language, whole and in pieces
  /// («Post o carosello» answers to both).
  Iterable<String> searchWordsIn(AppLocalizations t) {
    final whole = labelIn(t).toLowerCase();
    return [
      whole,
      for (final piece in whole.split(RegExp(r'\s+(?:o|or|ou)\s+|或|与')))
        if (piece.trim().length > 1) piece.trim(),
    ];
  }

  /// «9:16 · 30 s · Diretto», for the preview and the brief.
  List<String> pickedIn(AppLocalizations t, Map<String, String> picked) => [
    for (final c in choices)
      if (c.option(picked[c.id]) case final o?) o.labelIn(t, c),
  ];
}

extension OutcomeChoiceWords on OutcomeChoice {
  String labelIn(AppLocalizations t) => t.outcomeChoice(id, label);
}

extension OutcomeOptionWords on OutcomeOption {
  String labelIn(AppLocalizations t, OutcomeChoice choice) =>
      _wordChoices.contains(choice.id) ? t.outcomeOption(id, label) : label;
}

List<String> _lines(String text) => [
  for (final line in text.split('\n'))
    if (line.trim().isNotEmpty) line.trim(),
];
