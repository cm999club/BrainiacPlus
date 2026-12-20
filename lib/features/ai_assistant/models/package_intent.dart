/// Cosa l'agente chiede di fare ai pacchetti del sistema.
enum PackageToolAction { install, updateLists }

/// L'intenzione, in un valore solo.
///
/// La proprietà portante: la frase mostrata alla persona e l'azione eseguita
/// nascono ENTRAMBE da qui — mai dal riassunto del modello, che avrebbe il
/// diritto di descrivere «apt remove libc6» come «installo un piccolo
/// aiutante». Chi conferma [describe] conferma esattamente ciò che
/// l'esecutore riceverà.
class PackageIntent {
  final PackageToolAction action;

  /// Il pacchetto. Vuoto per [PackageToolAction.updateLists].
  final String package;

  /// Da dove: «apt» o «snap».
  final String source;

  const PackageIntent({
    required this.action,
    this.package = '',
    this.source = 'apt',
  });

  /// La frase da confermare, al presente e in prima persona: è quello che
  /// l'assistente sta per fare, non un'ipotesi.
  String get describe => switch (action) {
    PackageToolAction.install => 'Installo «$package» da $source.',
    PackageToolAction.updateLists => 'Aggiorno gli elenchi dei pacchetti.',
  };

  /// Chiave per ricordare un rifiuto: la stessa richiesta, dopo un no, non
  /// si ripropone.
  String get signature => '${action.name}:$source:$package';
}
