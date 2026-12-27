import 'package:material_ui/material_ui.dart';

import '../../../connections/google/results/google_tool_presenter.dart';
import '../../models/tool_outcome.dart';
import '../../tool_boxes/app_tool_presenter.dart';

/// Come la chat mostra il risultato di una famiglia di strumenti: il nome e
/// l'icona nella riga del passaggio e, sotto la risposta, un box suo.
///
/// Legge solo il [ToolOutcome]: niente rete e niente file mentre disegna.
/// Il testo grezzo resta sempre nel passaggio, quindi un box non lo ripete.
abstract class ToolPresenter {
  const ToolPresenter();

  /// Vero per i risultati che questo presentatore conosce.
  bool handles(ToolOutcome outcome);

  /// La riga del passaggio («Google Calendar · eventi di domani»); null per
  /// quella generica.
  String? title(BuildContext context, ToolOutcome outcome) => null;

  /// L'icona del passaggio, larga [size]; null per quella generica.
  Widget? icon(BuildContext context, ToolOutcome outcome, double size) => null;

  /// Il box sotto la risposta. Null quando l'output non si interpreta o non
  /// vale un box: resta la riga del passaggio.
  Widget? card(BuildContext context, ToolOutcome outcome) => null;
}

/// I presentatori, in ordine: vince il primo che riconosce il risultato.
const List<ToolPresenter> kToolPresenters = [
  GoogleToolPresenter(),
  AppToolPresenter(),
];

/// Il presentatore di [outcome], fra [presenters].
ToolPresenter? toolPresenterFor(
  ToolOutcome outcome, [
  List<ToolPresenter> presenters = kToolPresenters,
]) {
  for (final p in presenters) {
    if (p.handles(outcome)) return p;
  }
  return null;
}
