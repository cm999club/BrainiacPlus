/// The four parts of the machine the app has a page for.
///
/// Every function of those pages — a quick action, a probe, the expert, the
/// preview in the top bar — hangs off a part, not off a screen: a fifth
/// feature is one more switch over this enum, not a fifth copy in four
/// files.
enum MachinePart {
  cpu('Processore', 'il processore'),
  memory('Memoria', 'la memoria'),
  gpu('Scheda grafica', 'la scheda grafica'),
  disk('Disco', 'i dischi');

  /// The page title.
  final String title;

  /// The part inside a sentence: «Analizza il processore».
  final String phrase;

  const MachinePart(this.title, this.phrase);
}
