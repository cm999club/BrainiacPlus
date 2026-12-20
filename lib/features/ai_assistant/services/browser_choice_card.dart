import '../../../core/browser/browser_choice.dart';
import '../../../core/browser/chrome_profiles.dart';
import '../../../core/webview/app_webview.dart' show appWebviewSupported;
import '../models/interaction.dart';
import 'interaction_broker.dart';

/// La card «Dove lavoro?» dello strumento `browser` (spec 2026-11-18
/// browser integrato, §3): la prima volta in una chat o in un progetto la
/// persona sceglie fra il suo Chrome (un'opzione per profilo, quando il
/// collegamento è pronto: vedi [kEverydayChromeReady]) e un Chrome di
/// BrainiacPlus (uno per account Google, o nuovo). La scelta si salva fuori
/// dal progetto e la card non ricompare.
///
/// Il browser è sempre permesso, anche senza nessuno davanti (decisione
/// della persona): se la card non la vede nessuno, o la persona la salta,
/// la run usa il Chrome di BrainiacPlus [kBrowserFallbackChoice], senza
/// salvarlo, così la prossima volta si richiede.

const kBrowserChoiceHeader = 'Browser';
const kBrowserChoiceQuestion = 'Dove lavoro?';

/// La riga della finestra web di BrainiacPlus.
const kBrowserWebviewLabel = 'La finestra di BrainiacPlus';

/// Il profilo dedicato quando la persona non sceglie.
const kBrowserFallbackChoice = BrainiacChrome(profileId: 'profilo');

/// I tre gruppi della card, nell'ordine: la finestra dell'app, il Chrome
/// della persona, i Chrome di BrainiacPlus. Ognuno ha un colore e una nota
/// che vale per tutte le sue tessere, così le righe non la ripetono.
const kBrowserGroupWebview = InteractionOptionGroup(
  id: 'webview',
  label: 'Finestra dell\'app',
  note: 'Niente da collegare; i login durano finché l\'app è aperta',
  tone: InteractionTone.violet,
  mark: InteractionMark.brainiac,
);
const kBrowserGroupEveryday = InteractionOptionGroup(
  id: 'everyday',
  label: 'Il tuo Chrome',
  note: 'Login e schede già aperti; serve il debug remoto da chrome://inspect',
  tone: InteractionTone.amber,
  mark: InteractionMark.chrome,
);
const kBrowserGroupBrainiac = InteractionOptionGroup(
  id: 'brainiac',
  label: 'Chrome di BrainiacPlus',
  note: 'Un Chrome a parte gestito dall\'app; ai siti accedi una volta',
  tone: InteractionTone.coral,
  mark: InteractionMark.brainiacChrome,
);

/// Le righe della card, ognuna con la scelta a cui porta. Le etichette sono
/// uniche: la risposta torna come etichetta. Il Chrome di tutti i giorni ha
/// una riga per profilo solo con [everydayReady] (vedi
/// [kEverydayChromeReady]): finché il collegamento non c'è, la card non lo
/// offre. La finestra di BrainiacPlus (spec 2026-12-04) è la prima riga,
/// dove c'è ([webviewReady], solo Linux).
///
/// Ogni riga porta anche come si disegna nella griglia (gruppo, nome corto,
/// avatar dell'account o logo): l'etichetta resta quella lunga, per la
/// trascrizione e per il modello.
List<({InteractionOption option, BrowserChoice choice})> browserChoiceOptions(
  List<ChromeProfile> profiles, {
  bool everydayReady = kEverydayChromeReady,
  bool? webviewReady,
}) {
  final rows = <({InteractionOption option, BrowserChoice choice})>[];
  if (webviewReady ?? appWebviewSupported) {
    rows.add((
      option: InteractionOption(
        label: kBrowserWebviewLabel,
        description:
            'Una finestra web dell\'app, niente Chrome da collegare; i login '
            'durano finché l\'app è aperta',
        group: kBrowserGroupWebview.id,
        title: 'BrainiacPlus',
        subtitle: 'Finestra web dell\'app',
        mark: InteractionMark.brainiac,
      ),
      choice: const AppWebviewChoice(),
    ));
  }
  if (everydayReady) {
    for (final p in profiles) {
      rows.add((
        option: InteractionOption(
          label: 'Il tuo ${p.flavor.label}: ${p.label}',
          description:
              'Login e schede che hai già aperto; serve il debug remoto '
              'acceso da chrome://inspect',
          group: kBrowserGroupEveryday.id,
          title: p.name,
          subtitle: p.email ?? _where(p),
          mark: InteractionMark.chrome,
          person: true,
          image: p.picture,
          tint: p.color,
        ),
        choice: EverydayChrome(flavor: p.flavor, directory: p.directory),
      ));
    }
  }
  // Un Chrome di BrainiacPlus per account Google: il nome e l'avatar sono
  // quelli del primo profilo con quell'email.
  final byEmail = <String, ChromeProfile>{};
  for (final p in profiles) {
    if (p.email case final email?) {
      byEmail.putIfAbsent(email.toLowerCase(), () => p);
    }
  }
  for (final MapEntry(key: email, value: p) in byEmail.entries) {
    rows.add((
      option: InteractionOption(
        label: 'Chrome di BrainiacPlus: $email',
        description: 'Un Chrome a parte; ai siti accedi una volta',
        group: kBrowserGroupBrainiac.id,
        subtitle: email,
        title: p.accountName ?? p.name,
        mark: InteractionMark.brainiacChrome,
        person: true,
        image: p.picture,
        tint: p.color,
      ),
      choice: BrainiacChrome(profileId: BrainiacChrome.idFrom(email)),
    ));
  }
  rows.add((
    option: InteractionOption(
      label: 'Chrome di BrainiacPlus: nuovo profilo',
      description: 'Un Chrome a parte, senza nessun account',
      group: kBrowserGroupBrainiac.id,
      title: 'Nuovo profilo',
      subtitle: 'Senza nessun account',
      mark: InteractionMark.brainiacChrome,
    ),
    choice: kBrowserFallbackChoice,
  ));
  return rows;
}

/// «Chrome, Profile 1»: quale profilo, quando ce n'è più d'uno.
String _where(ChromeProfile p) => p.directory == 'Default'
    ? p.flavor.label
    : '${p.flavor.label}, ${p.directory}';

/// I gruppi che [rows] usano, nell'ordine della card.
List<InteractionOptionGroup> browserChoiceGroups(
  Iterable<({InteractionOption option, BrowserChoice choice})> rows,
) {
  final used = {for (final r in rows) r.option.group};
  return [
    for (final g in const [
      kBrowserGroupWebview,
      kBrowserGroupEveryday,
      kBrowserGroupBrainiac,
    ])
      if (used.contains(g.id)) g,
  ];
}

var _count = 0;

/// La scelta per [projectPath] (null = chat libera): quella salvata, se
/// c'è; altrimenti chiede con la card e salva la risposta.
Future<BrowserChoice> resolveBrowserChoice(
  InteractionBroker broker, {
  required String? projectPath,
  required String sessionKey,
  BrowserChoiceStore store = const BrowserChoiceStore(),
  ChromeProfiles profiles = const ChromeProfiles(),
  void Function(InteractionRecord record)? onRecord,
  bool everydayReady = kEverydayChromeReady,
  bool? webviewReady,
}) async {
  // Una scelta salvata che non si può collegare (il Chrome di tutti i giorni
  // quando non è pronto) non vale: la card ricompare, e la nuova risposta la
  // sostituisce.
  final saved = store.read(projectPath);
  if (saved != null &&
      browserChoiceUsable(saved, everydayReady: everydayReady)) {
    return saved;
  }
  if (broker.viewers == 0) return kBrowserFallbackChoice;

  final rows = browserChoiceOptions(
    profiles.list(),
    everydayReady: everydayReady,
    webviewReady: webviewReady,
  );
  final request = InteractionRequest(
    id: 'browser-${++_count}-${DateTime.now().millisecondsSinceEpoch}',
    kind: InteractionKind.question,
    title: kBrowserChoiceQuestion,
    detail: projectPath == null
        ? 'Vale per la chat libera; la cambi dal pannello del browser.'
        : 'Vale per questo progetto; la cambi dal pannello del browser.',
    questions: [
      InteractionQuestion(
        header: kBrowserChoiceHeader,
        question: kBrowserChoiceQuestion,
        options: [for (final r in rows) r.option],
        groups: browserChoiceGroups(rows),
        allowText: false,
      ),
    ],
    sessionId: sessionKey,
  );
  final answer = await broker.request(request);
  onRecord?.call(InteractionRecord(request: request, answer: answer));

  final picked = answer?.choices[kBrowserChoiceQuestion]?.firstOrNull;
  final choice = rows
      .where((r) => r.option.label == picked)
      .map((r) => r.choice)
      .firstOrNull;
  if (choice == null) return kBrowserFallbackChoice;
  store.write(projectPath, choice);
  return choice;
}
