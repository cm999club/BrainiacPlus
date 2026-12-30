import '../../../core/browser/browser_choice.dart';
import '../../../core/browser/chrome_profiles.dart';
import '../../../core/browser/everyday_link.dart';
import '../models/interaction.dart';
import 'interaction_broker.dart';

/// La card «Dove lavoro?» dello strumento `browser` (spec 2026-12-30
/// browser-own-chrome): la prima volta in una chat o in un progetto la
/// persona sceglie quale profilo del **suo** Chrome usa l'agente. I browser
/// di BrainiacPlus non si offrono (utente, 2026-12-30). La scelta si salva
/// fuori dal progetto e la card non ricompare.
///
/// Il Chrome di BrainiacPlus resta una riserva che la card non mostra
/// ([browserReserve]): dal telefono, e quando nessuno ha la chat davanti e
/// nessuno ha ancora scelto, il permesso che Chrome chiede sul computer non
/// lo darebbe nessuno.

const kBrowserChoiceHeader = 'Browser';
const kBrowserChoiceQuestion = 'Dove lavoro?';

/// Il profilo del Chrome di riserva.
const kBrowserFallbackChoice = BrainiacChrome(profileId: 'profilo');

const kBrowserGroupEveryday = InteractionOptionGroup(
  id: 'everyday',
  label: 'Il tuo Chrome',
  note: 'Con i login e le schede che hai già aperto',
  tone: InteractionTone.amber,
  mark: InteractionMark.chrome,
);

/// Una riga della scelta: come si mostra e dove porta.
typedef BrowserChoiceRow = ({InteractionOption option, EverydayChrome choice});

/// Le righe della card e di «Quale browser apro?»: una per profilo del
/// Chrome della persona. Un Chrome installato e mai aperto non ha profili:
/// ha una riga sua, che lo apre. Senza nessun Chrome la lista è vuota, e chi
/// la mostra dice come averlo.
///
/// Le etichette sono uniche: la risposta torna come etichetta. Quella lunga
/// resta per la trascrizione e per il telefono; sulla tessera ci sono nome
/// corto, email e avatar.
List<BrowserChoiceRow> browserChoiceOptions(
  List<ChromeProfile> profiles, {
  Set<ChromeFlavor> installed = const {},
}) => [
  for (final p in profiles)
    (
      option: InteractionOption(
        label: 'Il tuo ${p.flavor.label}: ${p.label}',
        description: 'Con i login e le schede che hai già aperto',
        group: kBrowserGroupEveryday.id,
        title: p.name,
        subtitle: _under(p),
        mark: InteractionMark.chrome,
        person: true,
        image: p.picture,
        tint: p.color,
      ),
      choice: EverydayChrome(flavor: p.flavor, directory: p.directory),
    ),
  if (profiles.isEmpty)
    for (final f in installed)
      (
        option: InteractionOption(
          label: 'Il tuo ${f.label}',
          description: 'Ancora senza profili: si apre la prima volta',
          group: kBrowserGroupEveryday.id,
          title: f == ChromeFlavor.chrome ? 'Google Chrome' : f.label,
          subtitle: 'Il profilo di partenza',
          mark: InteractionMark.chrome,
        ),
        choice: EverydayChrome(flavor: f, directory: 'Default'),
      ),
];

/// Sotto il nome: l'email, o quale profilo è; Chromium si nomina sempre.
String _under(ChromeProfile p) => switch (p.email) {
  null when p.directory == 'Default' => p.flavor.label,
  null => '${p.flavor.label}, ${p.directory}',
  final email when p.flavor == ChromeFlavor.chromium => '$email · Chromium',
  final email => email,
};

/// La domanda a tessere, la stessa per la card e per il dialogo del globo.
InteractionQuestion browserChoiceQuestion(List<BrowserChoiceRow> rows) =>
    InteractionQuestion(
      header: kBrowserChoiceHeader,
      question: kBrowserChoiceQuestion,
      options: [for (final r in rows) r.option],
      groups: const [kBrowserGroupEveryday],
      allowText: false,
    );

/// Il Chrome di riserva per [projectPath]: quello di BrainiacPlus salvato
/// prima del 2026-12-30, coi suoi accessi, o quello di base.
BrainiacChrome browserReserve(BrowserChoiceStore store, String? projectPath) =>
    switch (store.read(projectPath)) {
      final BrainiacChrome mine => mine,
      _ => kBrowserFallbackChoice,
    };

/// Senza nessun Chrome sul computer.
const kNoChromeHere =
    'Su questo computer non c\'è Google Chrome, e il browser lavora solo lì. '
    'Dillo alla persona: si installa da https://www.google.com/chrome, poi si '
    'riprova.';

var _count = 0;

/// La scelta per [projectPath] (null = chat libera): quella salvata, se vale
/// ancora; altrimenti chiede con la card e salva la risposta.
///
/// Lancia [BrowserUnavailable] se non c'è nessun Chrome o se la persona non
/// sceglie: senza una scelta non si apre niente.
Future<BrowserChoice> resolveBrowserChoice(
  InteractionBroker broker, {
  required String? projectPath,
  required String sessionKey,
  BrowserChoiceStore store = const BrowserChoiceStore(),
  ChromeProfiles profiles = const ChromeProfiles(),
  EverydayLink link = const EverydayLink(),
  void Function(InteractionRecord record)? onRecord,
}) async {
  final found = profiles.list();
  final rows = browserChoiceOptions(
    found,
    installed: found.isEmpty ? link.installed() : const {},
  );
  // Un profilo cancellato da Chrome non vale più: aprirlo ne creerebbe uno
  // nuovo, vuoto, con lo stesso nome di cartella.
  final saved = store.read(projectPath);
  if (rows.any((r) => r.choice == saved)) return saved!;
  if (broker.viewers == 0) return browserReserve(store, projectPath);
  if (rows.isEmpty) throw const BrowserUnavailable(kNoChromeHere);

  final request = InteractionRequest(
    id: 'browser-${++_count}-${DateTime.now().millisecondsSinceEpoch}',
    kind: InteractionKind.question,
    title: kBrowserChoiceQuestion,
    detail: projectPath == null
        ? 'Vale per la chat libera; la cambi dal globo in alto.'
        : 'Vale per questo progetto; la cambi dal globo in alto.',
    questions: [browserChoiceQuestion(rows)],
    sessionId: sessionKey,
  );
  final answer = await broker.request(request);
  onRecord?.call(InteractionRecord(request: request, answer: answer));

  final picked = answer?.choices[kBrowserChoiceQuestion]?.firstOrNull;
  final choice = rows
      .where((r) => r.option.label == picked)
      .map((r) => r.choice)
      .firstOrNull;
  if (choice == null) {
    throw const BrowserUnavailable(
      'La persona non ha scelto dove lavorare: il browser resta chiuso. Vai '
      'avanti senza, e di\' cosa non hai potuto guardare.',
    );
  }
  store.write(projectPath, choice);
  return choice;
}
