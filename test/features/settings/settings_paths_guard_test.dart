import 'dart:io';

import 'package:brainiac_plus/features/settings/settings_paths.dart';
import 'package:flutter_test/flutter_test.dart';

// I percorsi delle impostazioni che l'app scrive alle persone (spec
// 2026-11-19-settings-ia, «Rotte, rimandi e testi»): un posto solo,
// `lib/features/settings/settings_paths.dart`. Prima erano frasi scritte a
// mano in venti file: con le sei schede della spec molte mandavano in una
// scheda che non c'è più («Impostazioni → AI», «→ Generali»).
//
// La guardia legge ogni file di lib/ (commenti compresi: anche lì un
// percorso vecchio manda fuori strada chi legge) e ferma ogni
// «Impostazioni →» seguito da un nome che non è una delle sei schede.

/// Le sei schede della spec, nell'ordine della striscia.
const _tabLabels = [
  'Motore',
  'Agente',
  'Strumenti',
  'Voce',
  'Telefoni',
  'Sistema',
];

/// L'unico file che può scrivere i percorsi: li compone.
const _source = 'lib/features/settings/settings_paths.dart';

/// Percorsi delle impostazioni di altre app, scritti come li chiamano loro:
/// il file e il nome dopo la freccia. Ognuno deve esserci ancora.
const _foreignPaths = {
  // Le frasi italiane stanno nelle traduzioni generate da app_it.arb (il
  // commento di AppLocalizations e la sua versione italiana):
  // «Impostazioni → App» sono le impostazioni di Android, il permesso del
  // microfono dal telefono (pasMicDenied); «Impostazioni → Estensioni»
  // quelle di Claude Desktop, dove si installa un'estensione .mcpb.
  // «Impostazioni → n8n API» e «Impostazioni → MCP a livello di istanza»
  // sono quelle di n8n (sezione «Workflow n8n» delle Automazioni); il nome
  // letto è solo la prima parola di lettere, «n» di «n8n».
  'lib/l10n/app_localizations.dart': {'App', 'Estensioni', 'n', 'MCP'},
  'lib/l10n/app_localizations_it.dart': {'App', 'Estensioni', 'n', 'MCP'},
};

/// «Impostazioni →» (o «->», «›», « > ») e quello che segue, anche quando
/// la frase va a capo fra due stringhe adiacenti (`'… Impostazioni → '` e,
/// sotto, `'AI) …'`) o fra due righe di commento: dopo la freccia si
/// saltano spazi, apici, barre, un `+` e i segni di grassetto e codice.
final _path = RegExp(
  r'''impostazioni(?:\s*(?:→|->|›)|\s+>)[\s'"/+*`]*(\S*)''',
  caseSensitive: false,
  unicode: true,
);

/// Le lettere iniziali di quel che segue la freccia, tolta una «.
final _leadingName = RegExp(r'^«?(\p{L}+)', unicode: true);

/// Un percorso trovato: dove, e il nome dopo la freccia. Il nome è null
/// quando non comincia con una lettera: un percorso composto a mano
/// (`'Impostazioni → $tab'`), che la guardia non sa leggere.
typedef _Hit = ({String file, int line, String text, String? name});

List<_Hit> _scan(String file, String source) => [
  for (final m in _path.allMatches(source))
    (
      file: file,
      line: '\n'.allMatches(source.substring(0, m.start)).length + 1,
      text: m.group(0)!.replaceAll(RegExp(r'\s+'), ' '),
      name: _leadingName.firstMatch(m.group(1)!)?.group(1),
    ),
];

bool _isTab(String? name) =>
    name != null &&
    _tabLabels.any((label) => label.toLowerCase() == name.toLowerCase());

void main() {
  test('le sei schede sono quelle della spec, nell\'ordine', () {
    expect(
      [
        kSettingsEngine,
        kSettingsAgent,
        kSettingsTools,
        kSettingsVoice,
        kSettingsDevices,
        kSettingsSystem,
      ],
      [for (final label in _tabLabels) 'Impostazioni → $label'],
    );
  });

  test('ogni percorso profondo parte da una scheda', () {
    expect(kSettingsAutopilot, 'Impostazioni → Agente → Autopilota');
    expect(
      kSettingsModelParams,
      'Impostazioni → Motore → Parametri del modello',
    );
    expect(kSettingsObservability, 'Impostazioni → Sistema → Osservabilità');
    expect(kSettingsBrowser, 'Impostazioni → Strumenti → Browser');
    expect(kSettingsMcpServers, 'Impostazioni → Strumenti → Server MCP');
    expect(
      kSettingsProjectFolders,
      'Impostazioni → Strumenti → Cartelle dei progetti',
    );
    expect(
      kSettingsLinkPhone,
      'Impostazioni → Telefoni → «Collega un telefono»',
    );
    // Dove si sceglie chi legge le immagini allegate: la chat lo dice al
    // modello quando nessuno le legge.
    expect(kSettingsImageReader, 'Impostazioni → Motore → Leggere le immagini');
  });

  test('la lettura vede un percorso spezzato fra due righe', () {
    const split =
        "    'più tempo («Tempo massimo», Impostazioni → '\n"
        "    'AI) o un compito più corto.';\n"
        '/// Il pulsante in Impostazioni →\n'
        '/// Generali, e «Impostazioni -> Voce».\n'
        "final t = 'Impostazioni → \$tab';\n"
        "'apri impostazioni → **Server MCP**'\n";
    final hits = _scan('x.dart', split);
    expect(
      [for (final h in hits) h.name],
      ['AI', 'Generali', 'Voce', null, 'Server'],
    );
    expect([for (final h in hits) h.line], [1, 3, 4, 5, 6]);
    expect(_isTab('Voce'), isTrue);
    expect(_isTab('AI'), isFalse);
    expect(_isTab(null), isFalse);
  });

  final files = [
    for (final f in Directory('lib').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart')) f,
  ];
  final hits = [
    for (final file in files)
      if (file.path.replaceAll('\\', '/') != _source)
        ..._scan(file.path.replaceAll('\\', '/'), file.readAsStringSync()),
  ];

  test('la lettura trova la libreria e i suoi percorsi', () {
    expect(files.length, greaterThan(100));
    expect(hits, isNotEmpty);
  });

  test('in lib/ ogni «Impostazioni →» porta a una delle sei schede', () {
    final stray = [
      for (final h in hits)
        if (!_isTab(h.name) &&
            !(_foreignPaths[h.file]?.contains(h.name) ?? false))
          '${h.file}:${h.line}: ${h.text}',
    ]..sort();
    expect(
      stray,
      isEmpty,
      reason:
          'Dopo «Impostazioni →» va una scheda: ${_tabLabels.join(', ')}. '
          'Nel codice usa le costanti di $_source (kSettingsEngine, '
          'kSettingsModelParams…), nei commenti il percorso per esteso. '
          'Le impostazioni di un\'altra app vanno in _foreignPaths, col '
          'perché.',
    );
  });

  test('ogni eccezione serve ancora', () {
    final gone = <String>[
      for (final MapEntry(key: file, value: names) in _foreignPaths.entries)
        for (final name in names)
          if (!hits.any((h) => h.file == file && h.name == name))
            '_foreignPaths: $file non scrive più «Impostazioni → $name»',
    ];
    expect(
      gone,
      isEmpty,
      reason:
          'Un\'eccezione che non serve più si toglie dalla sua lista: '
          'resterebbe a coprire il prossimo percorso sbagliato nello stesso '
          'file.',
    );
  });
}
