import '../../../../core/project_recipes/app_type.dart';

/// The groups the Idea step shows the types in, as the phone does
/// («Creativi · App e siti · Dati e bot»): fifteen cards in one grid are a
/// wall, four labelled shelves are a choice. Every [AppType] sits in
/// exactly one family (a test checks it), so a new type has to be placed.
enum TypeFamily {
  creative('Creativi', 'Solo file e app ArtCraft: nessun codice da scrivere.', [
    AppType.creative,
  ]),
  apps('App e siti', 'Qualcosa da aprire: sul telefono, nel browser, sul PC.', [
    AppType.mobile,
    AppType.web,
    AppType.site,
    AppType.fullstack,
    AppType.desktop,
    AppType.game,
  ]),
  services('Servizi, dati e bot', 'Lavorano dietro le quinte, o per te.', [
    AppType.bot,
    AppType.api,
    AppType.data,
    AppType.cli,
  ]),
  tools('Per chi programma', 'Pezzi da riusare, estensioni, codice nativo.', [
    AppType.library,
    AppType.extension,
    AppType.native,
    AppType.other,
  ]);

  final String label;
  final String blurb;
  final List<AppType> types;

  const TypeFamily(this.label, this.blurb, this.types);

  static TypeFamily of(AppType type) =>
      values.firstWhere((f) => f.types.contains(type));
}

/// Ideas to start from when the box is empty: a tap writes one in, the
/// user can change it before asking for a plan. Spread over the families,
/// so the examples show the range.
const ideaExamples = [
  'un video verticale per lanciare il mio podcast',
  'un sito vetrina per il mio studio di tatuaggi',
  'un bot Telegram che mi ricorda le bollette',
  'un\'app per il telefono che tiene i conti di casa',
];
