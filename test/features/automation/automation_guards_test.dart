// Le guardie delle automazioni, come quelle della plancia: un solo alfabeto
// di icone (Lucide, da AppIcons), i colori di HudTheme o il bianco, niente
// print, le parole mai nei toni di stato, le chiavi che cominciano con
// «auto.», un grafo degli import dell'area che non torna su sé stesso, un
// glifo per una cosa sola, e su Linux ogni bersaglio con un nome che Orca
// sente.
//
// Le regole leggono il codice e non il testo: commenti e parole delle
// stringhe si spengono prima di cercare. E un colore si segue fino a dove
// nasce (una variabile, un campo che passa chi costruisce il widget, una
// funzione che lo restituisce), perché `TextStyle(color: color)` da solo non
// dice di che colore sono le parole; la sua opacità pure (un numero, un
// nome, i due rami di un ternario), e vale quella data per ultima.
//
// Per vederle scattare su una copia con le violazioni piantate (mai in lib/):
//   AUTOMATION_GUARDS_ROOT=<cartella con dentro lib/> flutter test --no-pub \
//     test/features/automation/automation_guards_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/run_tone_style.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/models/run_tone.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/models/automation_templates.dart';
import 'package:brainiac_plus/features/automation/screens/automation_main_screen.dart';
import 'package:brainiac_plus/features/automation/services/automation_gate.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_state.dart';
import 'package:brainiac_plus/features/automation/services/cron_schedule.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_editor.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_ink.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_list.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_runs_sheet.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_templates_gallery.dart';
import 'package:brainiac_plus/features/automation/widgets/schedule_field.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/autonomy_level.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'automation_png.dart';
import 'automation_test_harness.dart';

/// L'area delle automazioni, dalla radice del progetto.
const _area = 'lib/features/automation';

/// Le cartelle dell'area che le guardie leggono.
const _folders = ['widgets', 'screens', 'controllers', 'services'];

/// Le cartelle che disegnano: lì i colori vengono solo da HudTheme o dal
/// bianco.
const _drawing = ['widgets', 'screens'];

/// I file della vecchia area che il redesign non ha toccato e che restano
/// solo finché l'utente non decide di toglierli (spec 2026-11-03, «Fuori da
/// qui, per l'utente»): hanno ancora le icone Material e i colori di prima,
/// e le guardie non li leggono. Nessun file rifatto li importa (lo controlla
/// un test qui sotto): uno che torna in uso entra nelle regole.
const _legacy = {'$_area/widgets/available_templates_widget.dart'};

/// Chi può importare chi fra i widget dell'area (i file di `widgets/`): il
/// disegno del redesign. L'inchiostro, i toast e il campo «Quando» sotto
/// tutti; il campo «Su quale progetto» e la galleria sopra l'inchiostro;
/// l'editor sopra i suoi campi; storico, riga e lista uno sopra l'altro. Un
/// file che non è in elenco non importa nessun widget dell'area (un file
/// nuovo che apre l'editor, per esempio, va aggiunto qui). Si cambia qui,
/// con il perché.
///
/// I toast (`automation_feedback.dart`) non importano lo storico: lo
/// storico e l'editor importano loro, e storico → editor → toast → storico
/// sarebbe un giro. Chi sa aprire lo storico (la riga) lo passa a
/// `runAutomationNow` come `openHistory`.
///
/// Il campo «Su quale progetto» prende dall'inchiostro la cartella della
/// sandbox (`kAgentSandboxPath`), che dice anche la galleria: la galleria
/// importa solo l'inchiostro, e la parola sta dove la leggono tutte e due.
/// Dall'inchiostro prende anche la voce di menu dell'area
/// (`AutomationMenuItemFace`), e dai toast `announceWhereUnspoken`: il suo
/// menu si apre come il ⋯ delle righe, e dalla tastiera su Linux si
/// annuncia. Nessun giro: i toast non importano nessun widget dell'area.
///
/// La riga legge dal campo «Su quale progetto», solo in lettura, se la
/// cartella salvata c'è ancora (`automationProjectMissingProvider`) e il suo
/// nome (`folderName`): dice «non c'è più» con la stessa regola del campo e
/// del riepilogo dell'editor. Nessun giro: il campo importa solo
/// l'inchiostro.
///
/// La lista importa i toast per `announceWhereUnspoken`, la regola di Linux
/// con cui annuncia i tasti delle righe la prima volta che una prende il
/// fuoco dalla tastiera. Nessun giro: i toast non importano nessun widget
/// dell'area.
///
/// La domanda prima della prima partenza di un'attività del telefono
/// (`automation_phone_confirm.dart`) sta sopra l'inchiostro e i toast (il
/// glifo, i pulsanti delle domande, l'annuncio di Linux e il toast di una
/// conferma che non si scrive), e sotto chi accende o fa partire: la riga,
/// l'editor, lo storico. Nessun giro: lei non importa nessuno di loro.
const _imports = <String, Set<String>>{
  'automation_ink.dart': {},
  'automation_feedback.dart': {},
  'automation_phone_confirm.dart': {
    'automation_ink.dart',
    'automation_feedback.dart',
  },
  'project_field.dart': {'automation_ink.dart', 'automation_feedback.dart'},
  'automation_editor.dart': {
    'automation_ink.dart',
    'automation_feedback.dart',
    'automation_phone_confirm.dart',
    'project_field.dart',
    'schedule_field.dart',
  },
  'automation_runs_sheet.dart': {
    'automation_editor.dart',
    'automation_feedback.dart',
    'automation_ink.dart',
    'automation_phone_confirm.dart',
  },
  'automation_row.dart': {
    'automation_ink.dart',
    'automation_editor.dart',
    'automation_feedback.dart',
    'automation_phone_confirm.dart',
    'automation_runs_sheet.dart',
    'project_field.dart',
  },
  'automation_list.dart': {
    'automation_row.dart',
    'automation_ink.dart',
    'automation_editor.dart',
    'automation_feedback.dart',
  },
  'automation_templates_gallery.dart': {'automation_ink.dart'},
  'automation_gate_banner.dart': {
    'automation_feedback.dart',
    'automation_ink.dart',
  },
};

/// La pagina: sta sopra a tutto e può importare qualunque widget dell'area.
const _page = '$_area/screens/automation_main_screen.dart';

/// La radice del progetto da leggere: quella dei test, o la copia indicata
/// da AUTOMATION_GUARDS_ROOT.
String get _root {
  final root = Platform.environment['AUTOMATION_GUARDS_ROOT'];
  return root == null || root.isEmpty ? '.' : root;
}

void main() {
  final lib = _Library.load(_root);
  final area = lib.area;
  final flow = _Flow(lib);

  test('le guardie vedono l\'area', () {
    expect(
      [for (final s in area) s.path],
      containsAll([
        '$_area/widgets/automation_editor.dart',
        '$_area/widgets/automation_row.dart',
        '$_area/screens/automation_main_screen.dart',
        '$_area/controllers/automation_controller.dart',
        '$_area/services/automation_run_state.dart',
      ]),
    );
  });

  test('la vecchia area resta fuori dal redesign', () {
    final problems = [
      for (final path in _legacy)
        if (!lib.sources.containsKey(path))
          '«$path» non c\'è più: toglilo da _legacy.',
      for (final s in area)
        for (final dep in s.imports)
          if (_legacy.contains(dep))
            '${s.path} importa $dep: allora non è più codice morto, e deve '
                'stare nelle regole (toglilo da _legacy e mettilo in ordine).',
    ];
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  group('icone: solo AppIcons (Lucide)', () {
    for (final s in area) {
      test(s.path, () => _none(_lineHits(s, _foreignIcons)));
    }
  });

  group('colori: HudTheme o bianco, mai scritti a mano né presi dal tema', () {
    for (final s in area.where(_draws)) {
      test(s.path, () => _none(_colourHits(flow, s)));
    }
  });

  group('niente print né debugPrint', () {
    for (final s in area) {
      test(s.path, () => _none(_lineHits(s, _prints)));
    }
  });

  group('le parole non prendono i toni di stato, né un bianco sotto .55', () {
    for (final s in area) {
      test(s.path, () => _none(_Words(flow).hits(s)));
    }
  });

  group('le chiavi cominciano con «auto.»', () {
    for (final s in area) {
      test(s.path, () => _none(_keyHits(flow, s)));
    }
  });

  test('gli import: fra i widget solo quelli del disegno, e nessun giro in '
      'tutta l\'area, nemmeno attraverso chi riesporta', () {
    _none(_graphProblems(lib));
  });

  group('un glifo, un significato', () {
    final icons = _IconValues.read(lib);

    test('la tabella: ogni glifo una volta, ogni casa un file dell\'area', () {
      final files = {for (final s in area) p.posix.basename(s.path)};
      final problems = [
        for (final MapEntry(key: name, value: glyph)
            in _glyphHomes.entries) ...[
          for (final MapEntry(key: other, value: twin) in _glyphHomes.entries)
            if (other.compareTo(name) > 0 && twin.icon == glyph.icon)
              'AppIcons.$name e AppIcons.$other sono lo stesso glifo: una '
                  'cosa sola, una voce sola',
          for (final home in glyph.homes)
            if (!files.contains(home))
              'AppIcons.$name: «$home» non è un file dell\'area',
          if (icons.glyphOf(name) != name)
            'AppIcons.$name: non si legge il suo valore in app_icons.dart',
        ],
      ];
      _none(problems);
    });

    group('ogni glifo della tabella solo nei file della sua cosa, per nome, '
        'per valore e da RunToneStyle', () {
      for (final s in area) {
        test(s.path, () => _none(_glyphHits(flow, icons, s)));
      }
    });

    test('le tre strade di «Solo a mano» danno ⏵: la piastrella delle righe '
        'e del riepilogo, il chip di «Quando» e quello dei modelli', () {
      // Tre pacchetti, una tabella: prima il chip dell'editor e quello
      // della galleria avevano la mano, accanto al ⏵ della piastrella.
      final manual = automationRunState(
        automation('m1', cron: null),
        gate: AutomationGate.open,
        now: AutomationTestBench.now,
      );
      expect(manual.group, AutomationGroup.manual);
      expect(automationStateLook(manual).icon, AppIcons.circlePlay);
      expect(schedulePresetIcon(SchedulePreset.manual), AppIcons.circlePlay);
      expect(
        automationTemplateWhenGlyph(
          const AutomationTemplate(
            id: 'tmpl_by_hand',
            name: 'A mano',
            description: '',
            category: AutomationCategory.custom,
            service: ServiceProvider.custom,
            prompt: 'fai il punto',
          ),
        ),
        AppIcons.circlePlay,
      );
    });
  });

  group('le guardie scattano su violazioni piantate', _plantedViolations);

  group('su Linux ogni bersaglio ha un nome che Orca sente', _namedTargets);

  group('il banco delle PNG', () {
    late AutomationTestBench bench;
    setUp(() async => bench = await AutomationTestBench.open());
    tearDown(() => bench.close());

    testWidgets('disegna come l\'app su Linux, poi rimette la piattaforma', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('automation_png_');
      addTearDown(() => dir.deleteSync(recursive: true));
      // Il tema dell'app nasce una volta, al primo uso, con la piattaforma
      // di quel momento: qui com'è quando l'ha letto per primo un test di
      // Android (la densità standard e lo spazio per il dito). Le superfici
      // dell'area se lo rimettono intorno (`Theme(data: AppTheme.darkTheme)`
      // nell'editor, nello storico, nella pagina): prima lì dentro le PNG
      // disegnavano Android, qualunque tema avesse la MaterialApp.
      final before = AppTheme.darkTheme;
      final android = before.copyWith(
        platform: TargetPlatform.android,
        visualDensity: VisualDensity.standard,
        materialTapTargetSize: MaterialTapTargetSize.padded,
      );
      AppTheme.darkTheme = android;
      addTearDown(() => AppTheme.darkTheme = before);
      const button = ValueKey('auto.png.button');
      const inner = ValueKey('auto.png.surface');
      TargetPlatform? platform;
      ThemeData? theme;
      ThemeData? surface;
      Size? size;
      Size? innerSize;
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'linux',
        size: const Size(320, 200),
        dir: dir.path,
        home: Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton(
                  key: button,
                  onPressed: () {},
                  child: const Text('Salva'),
                ),
                // Una superficie dell'area: il tema dell'app, letto quando
                // si disegna e rimesso intorno a sé.
                Builder(
                  builder: (context) => Theme(
                    data: AppTheme.darkTheme,
                    child: FilledButton(
                      key: inner,
                      onPressed: () {},
                      child: const Text('Chiudi'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        prepare: (tester) async {
          platform = defaultTargetPlatform;
          theme = Theme.of(tester.element(find.byKey(button)));
          surface = Theme.of(tester.element(find.byKey(inner)));
          size = tester.getSize(find.byKey(button));
          innerSize = tester.getSize(find.byKey(inner));
        },
      );
      expect(platform, TargetPlatform.linux);
      for (final (name, t) in [('app', theme!), ('superficie', surface!)]) {
        expect(t.platform, TargetPlatform.linux, reason: name);
        expect(t.visualDensity, VisualDensity.compact, reason: name);
        expect(
          t.materialTapTargetSize,
          MaterialTapTargetSize.shrinkWrap,
          reason: name,
        );
      }
      // I 40 px di Material 3 meno gli 8 della densità compatta, senza lo
      // spazio per il dito: su Android il pulsante ne occupava 48.
      expect(size!.height, 32);
      expect(innerSize!.height, 32);
      // Finito il disegno il tema torna quello di prima, come la
      // piattaforma.
      expect(AppTheme.darkTheme, same(android));
      expect(debugDefaultTargetPlatformOverride, isNull);
      expect(
        File(p.join(dir.path, 'automation-linux-320x200.png')).existsSync(),
        isTrue,
      );
    });

    testWidgets('disegna le ombre vere, poi rimette il filo del banco', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('automation_png_');
      addTearDown(() => dir.deleteSync(recursive: true));
      // Il banco dei test disegna l'elevazione come un filo nero, largo il
      // doppio dell'elevazione (`debugDisableShadows`). Le PNG disegnate
      // senza il `_draw` della lista (i toast, il menu di «Su quale
      // progetto») mostravano quel filo, e il §10 ci aveva costruito sopra
      // una domanda: appiattire le ombre che sembravano cerchiate a
      // pennarello.
      bool? disabled;
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'shadows',
        size: const Size(200, 140),
        dir: dir.path,
        home: const Scaffold(
          backgroundColor: HudTheme.background,
          body: Center(
            child: PhysicalModel(
              color: HudTheme.panel,
              elevation: 8,
              shadowColor: Colors.black,
              child: SizedBox(width: 100, height: 60),
            ),
          ),
        ),
        prepare: (tester) async => disabled = debugDisableShadows,
      );
      expect(disabled, isFalse, reason: 'mentre disegna, le ombre vere');
      // Finito il disegno torna il filo: il banco controlla alla fine di
      // ogni test che sia rimasto com'era.
      expect(debugDisableShadows, isTrue);

      // E nell'immagine non c'è il nero del filo: l'alone sfuma sulla
      // notte.
      final bytes = File(
        p.join(dir.path, 'automation-shadows-200x140.png'),
      ).readAsBytesSync();
      final black = await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(bytes);
        final image = (await codec.getNextFrame()).image;
        final rgba = (await image.toByteData())!.buffer.asUint8List();
        image.dispose();
        codec.dispose();
        var count = 0;
        for (var i = 0; i < rgba.length; i += 4) {
          if (rgba[i] == 0 && rgba[i + 1] == 0 && rgba[i + 2] == 0) count++;
        }
        return count;
      });
      expect(black, 0, reason: 'pixel neri: il filo del banco');
    });
  });
}

/// [hits] vuoto, o l'elenco nel messaggio.
void _none(List<String> hits) => expect(hits, isEmpty, reason: hits.join('\n'));

bool _draws(_Source s) =>
    _drawing.any((folder) => s.path.startsWith('$_area/$folder/'));

// ─── Le regole di una riga ───────────────────────────────────────────────

/// Le icone che non sono Lucide da AppIcons: Material, Cupertino, Font
/// Awesome, Lucide preso direttamente, o un'IconData scritta a mano.
final _foreignIcons = RegExp(
  r'(?<![\w$.])(?:Icons|CupertinoIcons|FontAwesomeIcons|LucideIcons)\s*\.'
  r'|(?<![\w$.])IconData\s*\(',
);

/// I colori scritti a mano: AppColors e le tinte di sistema, un `Color`
/// costruito da un numero (esadecimale, decimale come `Color(4294198094)`,
/// o con un nome), ogni colore Material che non sia il bianco (o il
/// trasparente), e lo schema dei colori di Material (`colorScheme`), che
/// non è HudTheme.
final _handColours = RegExp(
  r'(?<![\w$.])(?:AppColors|CupertinoColors)\s*\.'
  r'|(?<![\w$.])Color\s*\('
  r'|(?<![\w$.])Color\s*\.\s*from(?:ARGB|RGBO)?\s*\('
  r'|(?<![\w$.])Colors\s*\.\s*(?!white\d*\b|transparent\b)[A-Za-z]'
  r'|(?<![\w$])colorScheme\b',
);

/// I colori di [s] scritti a mano ([_handColours]) o presi dal tema di
/// Material ([_themeColourHits]).
List<String> _colourHits(_Flow flow, _Source s) {
  final hits = _lineHits(s, _handColours);
  for (final hit in _themeColourHits(flow, s)) {
    if (!hits.contains(hit)) hits.add(hit);
  }
  return hits;
}

/// Le righe di [s] che leggono un colore del tema di Material
/// (`Theme.of(context).primaryColor`, `theme.canvasColor` dopo
/// `final theme = Theme.of(context)`): il ricevitore si segue fino a dove
/// nasce, come i colori delle parole. Non sono HudTheme né il bianco.
List<String> _themeColourHits(_Flow flow, _Source s) {
  final hits = <String>[];
  final lines = s.text.split('\n');
  for (final m in _colourGetter.allMatches(s.code)) {
    final start = s.receiverStart(m.start);
    if (start >= m.start) continue;
    final leaves = flow.leaves(s, start, m.start);
    if (!leaves.any((l) => _themeLeaf.hasMatch(l.code))) continue;
    final line = s.line(m.start);
    final hit = 'riga $line: ${lines[line - 1].trim()}';
    if (!hits.contains(hit)) hits.add(hit);
  }
  return hits;
}

/// La lettura di un colore di un oggetto: `.primaryColor`, `.canvasColor`.
final _colourGetter = RegExp(r'\.\s*[a-z]\w*Color\b(?!\s*:)');

/// Un tema di Material, dove nasce un valore.
final _themeLeaf = RegExp(r'^(?:Theme\.(?:of|maybeOf)\(|ThemeData\b)');

final _prints = RegExp(r'(?<![\w$.])(?:print|debugPrint|debugPrintStack)\s*\(');

// ─── Un glifo, un significato ────────────────────────────────────────────

/// Un glifo della tabella: il glifo, che si confronta per valore (due nomi
/// di AppIcons con lo stesso valore sono lo stesso segno), la cosa che dice
/// nell'area e i file dove la dice.
class _Glyph {
  const _Glyph(this.icon, this.meaning, this.homes, {this.alsoAs});

  final IconData icon;
  final String meaning;
  final Set<String> homes;

  /// L'altra cosa che il glifo può dire fuori dalle sue case, una sola, a
  /// patto che l'Icon che lo disegna la dica nella sua etichetta
  /// (`semanticLabel: 'Chiudi lo storico'`): la ✕ di «Chiudi».
  final String? alsoAs;
}

/// La tabella dei glifi dell'area (spec §10, «Un glifo, un significato»):
/// ogni glifo che dice uno stato, con la cosa che dice e i file dove la
/// dice. Un file che non è fra le case di un glifo non lo usa: né per nome
/// (`AppIcons.hand`), né con un altro nome dello stesso valore
/// (`AppIcons.warning` è il triangolo di `triangleAlert`), né attraverso la
/// tabella delle esecuzioni degli agenti, che si legge per valore
/// (`RunToneStyle.of(RunTone.failed)` è la ✕).
///
/// Gli altri glifi dell'area sono azioni (▷ «Esegui ora», il cestino, la
/// penna, le frecce) o modelli, e qui non stanno. Si cambia qui, con il
/// perché. Prima la mano era «Solo a mano» nel chip di «Quando» e nella
/// galleria e «Serve te» nello storico, il cronometro stava sulla riga al
/// lavoro mentre nello storico è una durata, e ⏵ era anche «Riattiva» nel
/// menu ⋯: lo stesso segno per due cose, nello stesso fotogramma.
const _glyphHomes = <String, _Glyph>{
  // Una domanda dell'agente che aspetta una risposta («Fermata a chiedere»
  // quando non si può più riprendere): il glifo del pannello degli agenti,
  // dove porta «Rispondi».
  'hand': _Glyph(AppIcons.hand, '«Serve te»', {'automation_runs_sheet.dart'}),
  // Quanto è durata un'esecuzione.
  'timer': _Glyph(AppIcons.timer, 'una durata', {'automation_runs_sheet.dart'}),
  // Partire solo a mano: la tabella degli stati dell'inchiostro (la
  // piastrella, il riepilogo, «Riattiva» di una a mano in pausa), il chip
  // «Solo a mano» di «Quando» e i modelli senza pianificazione. Prima
  // «Riattiva» lo prendeva per sé nella riga, anche per una pianificata,
  // proprio sotto ▷ «Esegui ora».
  'circlePlay': _Glyph(AppIcons.circlePlay, '«Solo a mano»', {
    'automation_ink.dart',
    'schedule_field.dart',
    'automation_templates_gallery.dart',
  }),
  // Un blocco globale la tiene ferma: la piastrella e il riassunto la
  // leggono dall'inchiostro (`kStoppedLook`); le righe del banner e
  // «Riaccendile», che la toglie dal blocco, lo dicono nel banner.
  'power': _Glyph(AppIcons.power, '«Ferma»', {
    'automation_ink.dart',
    'automation_gate_banner.dart',
  }),
  // In pausa: la piastrella, e «Metti in pausa» nel menu ⋯ della riga, che
  // la porta lì (come «Riattiva» porta il glifo del suo modo di partire).
  'circlePause': _Glyph(AppIcons.circlePause, '«In pausa»', {
    'automation_ink.dart',
    'automation_row.dart',
  }),
  // Annullata, durante o prima di partire: solo nello storico.
  'circleStop': _Glyph(AppIcons.circleStop, '«Annullata»', {
    'automation_runs_sheet.dart',
  }),
  // Un difetto dell'automazione o un avviso, e il rifiuto del controllo di
  // sicurezza (`RunTone.attention`), ambra: la piastrella da sistemare, il
  // motivo della riga, gli avvisi dei campi e del piede dell'editor, e una
  // bloccata nello storico.
  'triangleAlert': _Glyph(AppIcons.triangleAlert, 'un difetto o un avviso', {
    'automation_ink.dart',
    'automation_editor.dart',
    'automation_row.dart',
    'project_field.dart',
    'automation_runs_sheet.dart',
  }),
  // Un errore dell'area, uno solo, rosso: sotto un campo, nel piede
  // dell'editor quando non salva, la lista o lo storico che non si leggono.
  'xCircle': _Glyph(AppIcons.xCircle, 'un errore', {
    'schedule_field.dart',
    'automation_editor.dart',
    'automation_list.dart',
    'automation_runs_sheet.dart',
  }),
  // Un'esecuzione fallita (`RunTone.failed`), rossa: la piastrella della
  // riga e lo storico. La ✕ di «Chiudi» nelle testate dell'editor e dello
  // storico è l'altra cosa che può dire, per convenzione, se l'Icon lo dice
  // nella sua etichetta.
  'close': _Glyph(AppIcons.close, '«Fallita»', {
    'automation_ink.dart',
    'automation_runs_sheet.dart',
  }, alsoAs: 'Chiudi'),
  // Fallita per colpa di fuori (il motore giù, i token finiti) o interrotta
  // dalla chiusura dell'app (`RunTone.external`), neutra: la piastrella e lo
  // storico.
  'unplug': _Glyph(AppIcons.unplug, 'una fallita da fuori', {
    'automation_ink.dart',
    'automation_runs_sheet.dart',
  }),
  // In coda (e in corso, dove niente gira): l'attesa del compito, viola
  // tenue, nella piastrella e nello storico.
  'hourglass': _Glyph(AppIcons.hourglass, '«In coda»', {
    'automation_ink.dart',
    'automation_runs_sheet.dart',
  }),
  // L'ha creata un telefono collegato: solo dall'inchiostro
  // (`kPhoneOriginLook`), da dove la prendono la riga e la domanda prima
  // della sua prima partenza. Il telefono vuol dire da dove viene, mai un
  // telefono da collegare.
  'smartphone': _Glyph(AppIcons.smartphone, '«Creata dal telefono»', {
    'automation_ink.dart',
  }),
};

final _appIcon = RegExp(r'(?<![\w$.])AppIcons\s*\.\s*([A-Za-z_$][\w$]*)');
final _runToneStyle = RegExp(r'(?<![\w$.])RunToneStyle\s*\.\s*of\s*\(');
final _runTone = RegExp(r'^RunTone\.([A-Za-z_$][\w$]*)$');

/// Dove, in [s], un glifo di [_glyphHomes] sta fuori dai file della sua
/// cosa: per nome, con un altro nome dello stesso valore ([icons]), o da
/// `RunToneStyle.of(…)`, il cui esito si segue fino a dove nasce e si legge
/// per valore. Un esito che non si vede è un problema anche lui, come una
/// chiave che non si sa da dove viene.
List<String> _glyphHits(_Flow flow, _IconValues icons, _Source s) {
  final file = p.posix.basename(s.path);
  final hits = <String>[];
  void hit(int at, String what, String name, {bool byName = true}) {
    final glyph = _glyphHomes[name]!;
    final also = glyph.alsoAs == null || !byName
        ? ''
        : ' (o «${glyph.alsoAs}», detto nell\'etichetta dell\'Icon)';
    hits.add(
      '${s.path} riga ${s.line(at)}: $what è ${glyph.meaning}, solo in '
      '${glyph.homes.join(', ')}$also',
    );
  }

  for (final m in _appIcon.allMatches(s.code)) {
    final used = m.group(1)!;
    final name = icons.glyphOf(used);
    if (name == null) continue;
    final glyph = _glyphHomes[name]!;
    if (glyph.homes.contains(file)) continue;
    if (glyph.alsoAs case final word? when _saidAs(s, m.start, word)) {
      continue;
    }
    hit(
      m.start,
      used == name
          ? 'AppIcons.$used'
          : 'AppIcons.$used (il glifo di AppIcons.$name)',
      name,
    );
  }

  for (final m in _runToneStyle.allMatches(s.code)) {
    final tone = s.args(m.end - 1).where((a) => a.name == null).firstOrNull;
    final found = tone == null
        ? const <_Leaf>[]
        : flow.leaves(s, tone.start, tone.end);
    if (found.isEmpty) {
      hits.add(
        '${s.path} riga ${s.line(m.start)}: RunToneStyle.of(…): non si vede '
        'quale esito',
      );
    }
    for (final leaf in found) {
      final value = RunTone.values
          .where((t) => t.name == _runTone.firstMatch(leaf.code)?.group(1))
          .firstOrNull;
      if (value == null) {
        hits.add(
          '${s.path} riga ${s.line(m.start)}: RunToneStyle.of(…) con '
          '«${leaf.src.snippet(leaf.start, leaf.end)}» (${leaf.where}): non '
          'si vede quale esito',
        );
        continue;
      }
      final icon = RunToneStyle.of(value).icon;
      final name = _glyphHomes.entries
          .where((e) => e.value.icon == icon)
          .firstOrNull
          ?.key;
      if (name == null || _glyphHomes[name]!.homes.contains(file)) continue;
      // La ✕ di un esito è sempre «Fallita»: «Chiudi» vale solo per nome.
      hit(
        m.start,
        'RunToneStyle.of(RunTone.${value.name}) (il glifo di AppIcons.$name)',
        name,
        byName: false,
      );
    }
  }
  return hits;
}

/// Il glifo in [at] è il primo argomento di un `Icon(…)` che dice [word]
/// nella sua etichetta (`semanticLabel: 'Chiudi lo storico'`)?
bool _saidAs(_Source s, int at, String word) {
  final open = s.openParen(at);
  if (open < 0 || s.callee(open + 1) != 'Icon') return false;
  final args = s.args(open);
  final first = args.where((a) => a.name == null).firstOrNull;
  if (first == null || at < first.start || at >= first.end) return false;
  final label = args.where((a) => a.name == 'semanticLabel').firstOrNull;
  if (label == null) return false;
  final said = s.text.substring(label.start, label.end);
  // Tradotta, l'etichetta è una chiave di l10n che ha la parola nel nome
  // (`context.l10n.histClose` per «Chiudi lo storico»).
  final key = _wordKeys[word];
  if (key != null &&
      RegExp('^(?:context\\.)?l10n\\.[a-z]\\w*$key').hasMatch(said)) {
    return true;
  }
  return RegExp('^r?[\'"]${RegExp.escape(word)}\\b').hasMatch(said);
}

/// La parola di un'etichetta come compare nel nome della sua chiave di l10n.
const _wordKeys = {'Chiudi': 'Close'};

/// Il valore di ogni nome di AppIcons, letto dai sorgenti: `app_icons.dart`
/// dà a ogni nome un nome di Lucide (o un altro dei suoi), e Lucide dà a
/// ogni nome il suo punto nel font. Così `AppIcons.warning` si riconosce
/// per il triangolo che è, anche se la tabella lo chiama `triangleAlert`.
class _IconValues {
  _IconValues._(this._glyphs);

  /// I valori dei nomi di AppIcons di [lib] (o, se [lib] non ha
  /// `app_icons.dart`, di quello del progetto che si legge).
  factory _IconValues.read(_Library lib) {
    const path = 'lib/core/theme/app_icons.dart';
    final text =
        lib.sources[path]?.text ?? File(p.join(_root, path)).readAsStringSync();
    final named = {
      for (final m in RegExp(
        r'static\s+const\s+(?:IconData\s+)?([A-Za-z_$][\w$]*)\s*=\s*'
        r'([A-Za-z_$][\w$.]*)\s*;',
      ).allMatches(text))
        m.group(1)!: m.group(2)!,
    };
    (int, String)? point(String name, [int depth = 0]) {
      final to = named[name];
      if (to == null || depth > 8) return null;
      if (to.startsWith('LucideIcons.')) return _lucide[to.substring(12)];
      return point(to, depth + 1);
    }

    final glyphs = <String, String>{};
    for (final name in named.keys) {
      final at = point(name);
      if (at == null) continue;
      for (final MapEntry(key: glyph, value: entry) in _glyphHomes.entries) {
        if (entry.icon.codePoint == at.$1 && entry.icon.fontFamily == at.$2) {
          glyphs[name] = glyph;
        }
      }
    }
    return _IconValues._(glyphs);
  }

  /// Il nome nella tabella di ogni nome di AppIcons con lo stesso valore.
  final Map<String, String> _glyphs;

  /// Il glifo della tabella che è `AppIcons.<name>`, o null se non è lì.
  String? glyphOf(String name) => _glyphs[name];

  /// Il punto nel font e la famiglia di ogni nome di Lucide, letti dal suo
  /// sorgente (il pacchetto dove lo mette `package_config.json`).
  static final Map<String, (int, String)> _lucide = () {
    final config =
        jsonDecode(
              File(
                p.join(
                  Directory.current.path,
                  '.dart_tool',
                  'package_config.json',
                ),
              ).readAsStringSync(),
            )
            as Map<String, Object?>;
    final package = (config['packages']! as List)
        .cast<Map<String, Object?>>()
        .firstWhere((p) => p['name'] == 'lucide_icons_flutter');
    final root = package['rootUri']! as String;
    final base = Directory.current.uri
        .resolve('.dart_tool/')
        .resolve(root.endsWith('/') ? root : '$root/');
    final source = File.fromUri(
      base.resolve('${package['packageUri'] ?? 'lib/'}lucide_icons.dart'),
    ).readAsStringSync();
    return {
      for (final m in RegExp(
        r'static const IconData (\w+) = const IconData\((\d+),\s*'
        r"fontFamily: '([^']+)'",
      ).allMatches(source))
        m.group(1)!: (int.parse(m.group(2)!), m.group(3)!),
    };
  }();
}

/// Le righe di [s] dove [rule] scatta nel codice (non nei commenti e non
/// nelle parole delle stringhe).
List<String> _lineHits(_Source s, RegExp rule) {
  final hits = <String>[];
  final lines = s.text.split('\n');
  for (final m in rule.allMatches(s.code)) {
    final line = s.line(m.start);
    final hit = 'riga $line: ${lines[line - 1].trim()}';
    if (!hits.contains(hit)) hits.add(hit);
  }
  return hits;
}

// ─── Le parole e i loro colori ───────────────────────────────────────────

/// I toni di stato: sul glifo e sul bordo, mai sulle parole. Danger, indigo
/// e violet non arrivano a 4,5:1 sul vetro dei pannelli (3,77, 3,18 e
/// 2,49:1); ambra, verde e violetto tenue si leggono, ma il tono è già sul
/// glifo e la parola resta bianca. `statusColor` restituisce danger, ambra
/// o indigo.
final _tone = RegExp(
  r'\bHudTheme\.(danger|indigo|violet|violetSoft|amber|ok|statusColor)\b',
);

/// Le chiamate che danno alle parole il loro colore, oltre a `TextStyle`:
/// i pulsanti e gli altri widget che colorano un'etichetta. (`IconButton`
/// no: il suo primo piano è un glifo.)
final _wordColourArg = RegExp(
  r'(?<![\w$.])(foregroundColor|disabledForegroundColor|textColor|'
  r'labelColor|unselectedLabelColor)\s*:(?!:)',
);

/// Gli argomenti che passano uno stile di testo: `style`, `textStyle`,
/// `labelStyle`, `hintStyle` e simili (`DefaultTextStyle`, `Text`,
/// `TextSpan`, `Tooltip`, i campi).
final _styleArg = RegExp(r'(?<![\w$.])(style|\w+Style)\s*:(?!:)');

/// I ricevitori di `.copyWith(color:)` che non sono stili di testo: un
/// bordo, una decorazione, un'ombra, il tema delle icone.
final _notText = RegExp(
  r'^(?:const)?(?:BorderSide|Border|BoxDecoration|ShapeDecoration|'
  r'IconThemeData|BoxShadow|Shadow|Paint|Theme\.of\([^)]*\)$)',
);

class _Words {
  _Words(this.flow);
  final _Flow flow;

  /// Dove, in [s], le parole prendono un tono di stato o un bianco sotto
  /// .55: il sito, e da dove viene il colore.
  List<String> hits(_Source s) {
    final c = s.code;
    final found = <String, String>{};
    // I colori già trovati dove si scrivono: uno stile passato per nome che
    // porta lo stesso colore non si ripete.
    final seen = <String>{};

    void check(int site, int a, int b, List<Object> proj, {bool once = false}) {
      for (final leaf in flow.leaves(s, a, b, proj)) {
        final bad = _toneOf(leaf) ?? _dimOf(leaf);
        if (bad == null) continue;
        final at = '${leaf.src.path}:${leaf.start}';
        if (once && seen.contains(at)) continue;
        if (!once) seen.add(at);
        found.putIfAbsent(
          '$at:${s.line(site)}',
          () =>
              'riga ${s.line(site)}: «${s.snippet(a, b)}» → $bad '
              '(${leaf.where})',
        );
      }
    }

    // TextStyle(color: …, foreground: …)
    for (final m in RegExp(r'(?<![\w$.])TextStyle\s*\(').allMatches(c)) {
      for (final arg in s.args(m.end - 1)) {
        if (arg.name == 'color' || arg.name == 'foreground') {
          check(m.start, arg.start, arg.end, const []);
        }
      }
    }

    // .copyWith(color: …) e .apply(color: …) di uno stile di testo.
    for (final m in RegExp(r'\.\s*(copyWith|apply)\s*\(').allMatches(c)) {
      final open = m.end - 1;
      final args = [
        for (final arg in s.args(open))
          if (const {
            'color',
            'foreground',
            'bodyColor',
            'displayColor',
          }.contains(arg.name))
            arg,
      ];
      if (args.isEmpty || !_isTextStyle(s, m.start)) continue;
      for (final arg in args) {
        check(m.start, arg.start, arg.end, const []);
      }
    }

    // Il primo piano dei pulsanti e le etichette colorate.
    for (final m in _wordColourArg.allMatches(c)) {
      if (s.callee(m.start).replaceAll(' ', '') == 'IconButton.styleFrom') {
        continue;
      }
      final from = s.skipWs(m.end);
      check(m.start, from, s.exprEnd(from), const []);
    }

    // Gli stili passati per nome: si guarda il loro colore, anche quando
    // arriva da fuori dall'area (uno stile condiviso in un altro file).
    for (final m in _styleArg.allMatches(c)) {
      final from = s.skipWs(m.end);
      final to = s.exprEnd(from);
      if (RegExp(r'^(?:const\s+)?TextStyle\s*\(').hasMatch(s.slice(from, to))) {
        continue; // già guardato come TextStyle
      }
      check(m.start, from, to, const ['color'], once: true);
    }

    final hits = found.values.toList()
      ..sort(
        (a, b) => _lineOf(a).compareTo(_lineOf(b)) != 0
            ? _lineOf(a).compareTo(_lineOf(b))
            : a.compareTo(b),
      );
    return hits;
  }

  static int _lineOf(String hit) =>
      int.parse(RegExp(r'riga (\d+)').firstMatch(hit)!.group(1)!);

  /// Il ricevitore del `.copyWith` in [dot] è uno stile di testo? Lo è a
  /// meno che sia chiaramente un'altra cosa (un bordo, una decorazione).
  bool _isTextStyle(_Source s, int dot) {
    final start = s.receiverStart(dot);
    final receiver = s.slice(start, dot).replaceAll(RegExp(r'\s+'), '');
    if (RegExp(
      r'(?:side|border|edge|decoration|shadow|icon\w*)$',
      caseSensitive: false,
    ).hasMatch(receiver)) {
      return false;
    }
    final leaves = flow.leaves(s, start, dot);
    if (leaves.isEmpty) return true;
    return !leaves.every((l) => _notText.hasMatch(l.code));
  }

  /// Il tono di stato di [leaf], se ne ha uno. `onColor(…)` è l'inchiostro
  /// scelto per stare sopra un tono pieno, non il tono.
  static String? _toneOf(_Leaf leaf) {
    final code = leaf.code;
    if (code.startsWith('onColor(')) return null;
    final m = _tone.firstMatch(code);
    if (m == null) return null;
    return 'HudTheme.${m.group(1)} sulle parole: il tono va sul glifo e sul '
        'bordo (gli errori in SettingsText.errorColor)';
  }

  /// Un bianco sotto .55 (o il corallo attenuato): sulla notte non arriva
  /// a 4,5:1. E un colore la cui opacità non si vede (un conto, una
  /// chiamata, una mescolanza con [Color.lerp] che spegne): sulle parole
  /// non si sa se si legge, e si scrive in modo che si veda.
  static String? _dimOf(_Leaf leaf) {
    final code = leaf.code;
    final alpha = leaf.alpha ?? _ownAlpha(code);
    if (alpha != null && alpha.isNaN) {
      return 'un\'opacità che non si vede sulle parole: un numero da .55 in '
          'su, un nome che ci porta, o i due rami di un ternario';
    }
    if (code.startsWith('Colors.white') && alpha != null && alpha < 0.55) {
      return 'bianco a ${alpha.toStringAsFixed(2)} sulle parole: sotto .55 '
          'non si legge';
    }
    if (code.startsWith('HudTheme.accent') &&
        (code.contains('.withValues(') || (alpha != null && alpha < 1))) {
      return 'corallo attenuato sulle parole: non si legge';
    }
    return null;
  }

  /// L'opacità che il nome di un bianco porta con sé (`Colors.white70`,
  /// o `Colors.white.withValues(alpha: .3)` letto intero), o null.
  static double? _ownAlpha(String code) {
    final named = RegExp(r'^Colors\.white(\d\d)$').firstMatch(code);
    if (named != null) return int.parse(named.group(1)!) / 100;
    final inline = RegExp(
      r'^Colors\.white\.with(?:Values\(alpha:|Opacity\()([\d.]+)\)$',
    ).firstMatch(code);
    return inline == null ? null : double.tryParse(inline.group(1)!);
  }
}

// ─── Le chiavi ───────────────────────────────────────────────────────────

/// Dove, in [s], una chiave non comincia con «auto.»: anche una
/// `ObjectKey` o una `GlobalObjectKey`, il cui valore può non essere una
/// stringa (un oggetto non comincia con «auto.», e un test non la trova).
List<String> _keyHits(_Flow flow, _Source s) {
  final hits = <String>[];
  final call = RegExp(
    r'(?<![\w$.])(?:ValueKey|Key|PageStorageKey|ObjectKey|GlobalObjectKey)'
    r'\s*(?:<[^;{}()]*?>)?\s*\(',
  );
  for (final m in call.allMatches(s.code)) {
    final positional = [
      for (final arg in s.args(m.end - 1))
        if (arg.name == null) arg,
    ];
    if (positional.isEmpty) continue;
    final arg = positional.first;
    for (final problem in flow.keyProblems(s, arg.start, arg.end)) {
      hits.add('riga ${s.line(m.start)}: $problem');
    }
  }
  return hits;
}

// ─── Il grafo degli import ───────────────────────────────────────────────

/// Gli import fuori dal disegno [allowed] (quello vero, [_imports], se non
/// se ne passa un altro), fra i file di `widgets/` e la pagina; e i giri,
/// fra tutti i file dell'area (i controller e i servizi compresi), senza la
/// vecchia.
///
/// Un file che ne riesporta un altro (un barile, nell'area o fuori) lo dà a
/// chi lo importa: prima l'inchiostro poteva importare la riga attraverso
/// un file di `controllers/` che la riesportava, e il giro inchiostro →
/// barile → riga → inchiostro non si vedeva, perché il grafo guardava solo
/// `widgets/` e la pagina.
List<String> _graphProblems(
  _Library lib, {
  Map<String, Set<String>> allowed = _imports,
}) {
  final area = [
    for (final s in lib.feature)
      if (!_legacy.contains(s.path)) s.path,
  ]..sort();
  final inArea = area.toSet();
  final uses = {for (final path in area) path: lib.uses(path)};
  bool drawn(String path) =>
      path.startsWith('$_area/widgets/') || path == _page;

  final problems = <String>[];
  for (final from in area.where(drawn)) {
    if (from == _page) continue;
    final direct = lib.sources[from]!.imports.toSet();
    for (final to in uses[from]!.where(drawn).toList()..sort()) {
      if ((allowed[_name(from)] ?? const <String>{}).contains(_name(to))) {
        continue;
      }
      final through = direct.contains(to)
          ? ''
          : ' (attraverso ${_name(_through(lib, from, to))})';
      problems.add(
        '${_name(from)} → ${_name(to)}$through: non è fra gli import del '
        'disegno',
      );
    }
  }

  // I giri: gli import e gli export fra i file dell'area, e quello che un
  // file di fuori (un barile in lib/core) riesporta passa a chi lo importa,
  // detto col barile in mezzo.
  final through = <String, String>{};
  final edges = <String, List<String>>{};
  for (final path in area) {
    final deps = lib.sources[path]!.imports;
    final tos = {
      for (final dep in deps)
        if (inArea.contains(dep)) _name(dep),
    };
    for (final dep in deps.where((d) => !inArea.contains(d))) {
      for (final to in lib.exported(dep).where(inArea.contains)) {
        if (tos.add(_name(to))) {
          through['${_name(path)} → ${_name(to)}'] = _name(dep);
        }
      }
    }
    edges[_name(path)] = tos.toList()..sort();
  }
  String step(String from, String to) => switch (through['$from → $to']) {
    final barrel? => '$from → $to (attraverso $barrel)',
    null => '$from → $to',
  };
  for (final group in _tangles(edges)) {
    final members = group.toSet();
    final inside = [
      for (final from in group)
        for (final to in edges[from] ?? const <String>[])
          if (members.contains(to)) step(from, to),
    ];
    final cycle = _cycleFrom(edges, members);
    final example = [
      cycle.first,
      for (var i = 1; i < cycle.length; i++) ...[
        ?through['${cycle[i - 1]} → ${cycle[i]}'],
        cycle[i],
      ],
    ];
    problems.add(
      'giro fra ${group.join(', ')} (per esempio ${example.join(' → ')}); '
      'dentro il giro, almeno uno di questi import va tolto: '
      '${inside.join(', ')}',
    );
  }
  return problems;
}

/// Il nome di un nodo: il file dentro `widgets/`, il nome della pagina, gli
/// altri file dell'area dalla loro cartella (`controllers/…`), quelli fuori
/// da lib/.
String _name(String path) => path.startsWith('$_area/widgets/')
    ? path.substring('$_area/widgets/'.length)
    : path == _page
    ? p.posix.basename(path)
    : path.startsWith('$_area/')
    ? path.substring('$_area/'.length)
    : path;

/// Il file importato da [from] che riesporta [to].
String _through(_Library lib, String from, String to) => lib
    .sources[from]!
    .imports
    .firstWhere((dep) => lib.exported(dep).contains(to), orElse: () => '?');

/// I gruppi di file che si importano a vicenda (le componenti fortemente
/// connesse, Tarjan), in ordine alfabetico: ognuno contiene almeno un giro.
List<List<String>> _tangles(Map<String, List<String>> edges) {
  var next = 0;
  final index = <String, int>{};
  final low = <String, int>{};
  final stack = <String>[];
  final onStack = <String>{};
  final groups = <List<String>>[];

  void visit(String v) {
    index[v] = low[v] = next++;
    stack.add(v);
    onStack.add(v);
    for (final w in edges[v] ?? const <String>[]) {
      if (!index.containsKey(w)) {
        visit(w);
        low[v] = low[v]! < low[w]! ? low[v]! : low[w]!;
      } else if (onStack.contains(w)) {
        low[v] = low[v]! < index[w]! ? low[v]! : index[w]!;
      }
    }
    if (low[v] == index[v]) {
      final group = <String>[];
      String w;
      do {
        w = stack.removeLast();
        onStack.remove(w);
        group.add(w);
      } while (w != v);
      groups.add(group);
    }
  }

  for (final v in (edges.keys.toList()..sort())) {
    if (!index.containsKey(v)) visit(v);
  }
  return [
    for (final group in groups)
      if (group.length > 1 ||
          (edges[group.single] ?? const <String>[]).contains(group.single))
        group..sort(),
  ]..sort((a, b) => a.first.compareTo(b.first));
}

/// Il giro più corto dal primo file di [members] (in ordine alfabetico) di
/// nuovo a lui, passando solo per [members].
List<String> _cycleFrom(Map<String, List<String>> edges, Set<String> members) {
  final first = (members.toList()..sort()).first;
  final from = <String, String>{};
  final queue = [first];
  String? last;
  while (queue.isNotEmpty && last == null) {
    final v = queue.removeAt(0);
    for (final w in (edges[v] ?? const <String>[]).toList()..sort()) {
      if (!members.contains(w)) continue;
      if (w == first) {
        last = v;
        break;
      }
      if (from.containsKey(w)) continue;
      from[w] = v;
      queue.add(w);
    }
  }
  final path = <String>[first];
  for (var v = last; v != null && v != first; v = from[v]) {
    path.insert(1, v);
  }
  return [...path, first];
}

// ─── Il codice: sorgenti, funzioni, classi ───────────────────────────────

bool _identStart(int c) =>
    (c >= 0x61 && c <= 0x7A) ||
    (c >= 0x41 && c <= 0x5A) ||
    c == 0x5F ||
    c == 0x24;

bool _identPart(int c) => _identStart(c) || (c >= 0x30 && c <= 0x39);

bool _isOpen(int c) => c == 0x28 || c == 0x5B || c == 0x7B;

bool _isUpper(String name) {
  final i = name.startsWith('_') ? 1 : 0;
  if (i >= name.length) return false;
  final c = name.codeUnitAt(i);
  return c >= 0x41 && c <= 0x5A;
}

/// [text] con i commenti e le parole delle stringhe sostituiti da spazi: le
/// posizioni e gli a capo restano, e restano le virgolette e il codice
/// dentro `${…}` e `$nome`. Così le regex e le parentesi vedono il codice e
/// basta.
String _mask(String text) {
  final out = text.codeUnits.toList();
  final n = text.length;
  void blank(int from, int to) {
    for (var k = from; k < to && k < n; k++) {
      if (out[k] != 0x0A) out[k] = 0x20;
    }
  }

  final stack = <_Ctx>[_Ctx.code()];
  var i = 0;
  while (i < n) {
    final ctx = stack.last;
    final c = text.codeUnitAt(i);
    final quote = ctx.quote;
    if (quote == null) {
      if (text.startsWith('//', i)) {
        var j = text.indexOf('\n', i);
        if (j < 0) j = n;
        blank(i, j);
        i = j;
        continue;
      }
      if (text.startsWith('/*', i)) {
        var depth = 0;
        var j = i;
        while (j < n) {
          if (text.startsWith('/*', j)) {
            depth++;
            j += 2;
          } else if (text.startsWith('*/', j)) {
            depth--;
            j += 2;
            if (depth == 0) break;
          } else {
            j++;
          }
        }
        blank(i, j);
        i = j;
        continue;
      }
      var q = i;
      var raw = false;
      if ((c == 0x72 || c == 0x52) &&
          i + 1 < n &&
          (text.codeUnitAt(i + 1) == 0x27 || text.codeUnitAt(i + 1) == 0x22) &&
          (i == 0 || !_identPart(text.codeUnitAt(i - 1)))) {
        raw = true;
        q = i + 1;
      }
      final qc = text.codeUnitAt(q);
      if (qc == 0x27 || qc == 0x22) {
        final triple =
            q + 2 < n &&
            text.codeUnitAt(q + 1) == qc &&
            text.codeUnitAt(q + 2) == qc;
        final mark = String.fromCharCode(qc) * (triple ? 3 : 1);
        stack.add(_Ctx.string(mark, raw));
        i = q + mark.length;
        continue;
      }
      if (c == 0x7B) ctx.depth++;
      if (c == 0x7D) {
        if (ctx.depth == 0 && stack.length > 1) {
          stack.removeLast();
          i++;
          continue;
        }
        ctx.depth--;
      }
      i++;
      continue;
    }
    if (text.startsWith(quote, i)) {
      stack.removeLast();
      i += quote.length;
      continue;
    }
    if (!ctx.raw && c == 0x5C) {
      blank(i, i + 2);
      i += 2;
      continue;
    }
    if (!ctx.raw && c == 0x24 && i + 1 < n) {
      final d = text.codeUnitAt(i + 1);
      if (d == 0x7B) {
        stack.add(_Ctx.code());
        i += 2;
        continue;
      }
      if (_identStart(d) && d != 0x24) {
        var j = i + 1;
        while (j < n &&
            _identPart(text.codeUnitAt(j)) &&
            text.codeUnitAt(j) != 0x24) {
          j++;
        }
        i = j;
        continue;
      }
    }
    if (c == 0x0A && quote.length == 1) {
      // Una stringa di una riga senza chiusura: si torna al codice.
      stack.removeLast();
      i++;
      continue;
    }
    blank(i, i + 1);
    i++;
  }
  return String.fromCharCodes(out);
}

class _Ctx {
  _Ctx.code() : quote = null, raw = false;
  _Ctx.string(this.quote, this.raw);
  final String? quote;
  final bool raw;
  var depth = 0;
}

/// Un argomento di una chiamata (o un elemento di un record, o un
/// parametro): il nome, se c'è, e dove sta il valore.
class _Arg {
  _Arg(this.name, this.start, this.end);
  final String? name;
  final int start;
  final int end;
}

/// Un parametro di una funzione: per nome o per posizione, col valore di
/// default se c'è. `isThis`: `this.nome`, che riempie un campo.
class _Param {
  _Param(
    this.name, {
    required this.named,
    required this.index,
    required this.defaultStart,
    required this.defaultEnd,
    required this.isThis,
  });
  final String name;
  final bool named;
  final int index;
  final int defaultStart;
  final int defaultEnd;
  final bool isThis;
}

/// Una funzione, un metodo, un getter, un costruttore o una closure (senza
/// nome): i parametri e il corpo (fra graffe, o l'espressione dopo `=>`).
class _Fn {
  _Fn({
    required this.name,
    required this.params,
    required this.paramOpen,
    required this.nameAt,
    required this.bodyStart,
    required this.bodyEnd,
    required this.arrow,
  });
  final String? name;
  final List<_Param> params;
  final int paramOpen;
  final int nameAt;
  final int bodyStart;
  final int bodyEnd;
  final bool arrow;

  int get start => paramOpen >= 0 ? paramOpen : bodyStart;
  bool contains(int at) => start < at && at < bodyEnd;
}

/// Una classe (o un mixin, o un enum): il corpo, e per uno `State<W>` il
/// widget W.
class _Class {
  _Class(this.name, this.open, this.close, this.stateOf);
  final String name;
  final int open;
  final int close;
  final String? stateOf;
}

const _notFunctions = {
  'if',
  'for',
  'while',
  'switch',
  'catch',
  'on',
  'when',
  'return',
  'assert',
  'super',
  'this',
  'await',
  'yield',
  'else',
  'do',
  'try',
  'finally',
  'in',
  'is',
  'as',
  'throw',
  'case',
  'new',
  'const',
};

/// Un file Dart di lib/: il testo, il codice mascherato, le parentesi
/// appaiate, le funzioni e le classi.
class _Source {
  _Source(this.path, this.text);
  final String path;
  final String text;

  late final String code = _mask(text);
  late final List<int> _pair = _pairs();
  late final List<int> _brace = _braces();
  late final List<int> _lineStarts = [
    0,
    for (var i = 0; i < text.length; i++)
      if (text.codeUnitAt(i) == 0x0A) i + 1,
  ];
  late final List<_Class> classes = _findClasses();
  late final List<_Fn> functions = _findFunctions();
  late final Set<int> _declared = {
    for (final fn in functions)
      if (fn.paramOpen >= 0) fn.paramOpen,
  };

  /// La parentesi che chiude (o apre) quella in [at]; -1 se non c'è.
  int pair(int at) => at >= 0 && at < _pair.length ? _pair[at] : -1;

  /// La graffa aperta più interna che contiene [at]; -1 al livello del file.
  int brace(int at) => at >= 0 && at < _brace.length ? _brace[at] : -1;

  int line(int at) {
    var lo = 0;
    var hi = _lineStarts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_lineStarts[mid] <= at) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo + 1;
  }

  String slice(int a, int b) => code.substring(a, b);

  /// Il testo vero fra [a] e [b], in una riga e accorciato.
  String snippet(int a, int b) {
    final t = text.substring(a, b).replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length > 70 ? '${t.substring(0, 67)}…' : t;
  }

  int skipWs(int i) {
    while (i < code.length && _isWs(code.codeUnitAt(i))) {
      i++;
    }
    return i;
  }

  int backWs(int i) {
    while (i >= 0 && _isWs(code.codeUnitAt(i))) {
      i--;
    }
    return i;
  }

  static bool _isWs(int c) => c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09;

  /// Dove finisce l'espressione che comincia in [from]: alla prima `;` o `,`
  /// del suo livello, o alla parentesi che chiude quella che la contiene.
  int exprEnd(int from) {
    var i = from;
    while (i < code.length) {
      final c = code.codeUnitAt(i);
      if (_isOpen(c) && pair(i) > i) {
        i = pair(i) + 1;
        continue;
      }
      if (c == 0x3B || c == 0x2C || c == 0x29 || c == 0x5D || c == 0x7D) {
        return i;
      }
      i++;
    }
    return i;
  }

  /// Gli argomenti al primo livello fra la parentesi [open] e la sua.
  List<_Arg> args(int open) {
    final end = pair(open);
    if (end < 0) return const [];
    final out = <_Arg>[];
    void add(int a, int b) {
      while (a < b && _isWs(code.codeUnitAt(a))) {
        a++;
      }
      while (b > a && _isWs(code.codeUnitAt(b - 1))) {
        b--;
      }
      if (a >= b) return;
      final m = _argName.matchAsPrefix(code, a);
      if (m != null) {
        out.add(_Arg(m.group(1), skipWs(m.end), b));
      } else {
        out.add(_Arg(null, a, b));
      }
    }

    var start = open + 1;
    var i = open + 1;
    while (i < end) {
      final c = code.codeUnitAt(i);
      if (_isOpen(c) && pair(i) > i) {
        i = pair(i) + 1;
        continue;
      }
      if (c == 0x2C) {
        add(start, i);
        start = i + 1;
      }
      i++;
    }
    add(start, end);
    return out;
  }

  static final _argName = RegExp(r'([A-Za-z_$][\w$]*)\s*:(?!:)');

  /// Il primo [token] al primo livello fra [a] e [b], o -1.
  int topLevel(int a, int b, String token) {
    var i = a;
    while (i < b) {
      final c = code.codeUnitAt(i);
      if (_isOpen(c) && pair(i) > i) {
        i = pair(i) + 1;
        continue;
      }
      if (code.startsWith(token, i)) {
        final after = i + token.length < code.length
            ? code.codeUnitAt(i + token.length)
            : 0;
        final before = i > 0 ? code.codeUnitAt(i - 1) : 0;
        final ok = switch (token) {
          '??' => after != 0x3D,
          '+' => after != 0x2B && after != 0x3D && before != 0x2B,
          _ => true,
        };
        if (ok) return i;
      }
      i++;
    }
    return -1;
  }

  /// La tonda aperta più interna che contiene [at], o -1: [at] non è dentro
  /// una chiamata (o una quadra o una graffa si mettono in mezzo).
  int openParen(int at) {
    var i = at - 1;
    while (i >= 0) {
      final c = code.codeUnitAt(i);
      if ((c == 0x29 || c == 0x5D || c == 0x7D) && pair(i) >= 0) {
        i = pair(i) - 1;
        continue;
      }
      if (c == 0x28) return i;
      if (c == 0x5B || c == 0x7B) return -1;
      i--;
    }
    return -1;
  }

  /// Il nome della chiamata la cui parentesi contiene [at] (per
  /// `IconButton.styleFrom(foregroundColor: …)`), o ''.
  String callee(int at) {
    final i = openParen(at);
    if (i < 0) return '';
    final end = backWs(i - 1) + 1;
    var start = end;
    while (start > 0) {
      final c = code.codeUnitAt(start - 1);
      if (_identPart(c) || c == 0x2E) {
        start--;
      } else {
        break;
      }
    }
    return code.substring(start, end);
  }

  /// Dove comincia il ricevitore della catena che arriva al punto [dot]
  /// (`SettingsText.helper` in `SettingsText.helper.copyWith(…)`).
  int receiverStart(int dot) {
    var i = backWs(dot - 1);
    if (i >= 0 && code.codeUnitAt(i) == 0x3F) i = backWs(i - 1); // ?.
    while (i >= 0) {
      final c = code.codeUnitAt(i);
      if ((c == 0x29 || c == 0x5D) && pair(i) >= 0) {
        i = backWs(pair(i) - 1);
        continue;
      }
      if (c == 0x21) {
        i = backWs(i - 1);
        continue;
      }
      if (_identPart(c)) {
        while (i > 0 && _identPart(code.codeUnitAt(i - 1))) {
          i--;
        }
        final before = backWs(i - 1);
        if (before >= 0 && code.codeUnitAt(before) == 0x2E) {
          var j = before;
          if (j > 0 && code.codeUnitAt(j - 1) == 0x3F) j--;
          if (j > 0 && code.codeUnitAt(j - 1) == 0x2E) return i; // ..
          i = backWs(j - 1);
          continue;
        }
        return i;
      }
      return i + 1;
    }
    return 0;
  }

  /// I file di lib/ che questo importa o esporta.
  late final List<String> imports = [
    for (final m in RegExp(
      r'''^\s*(?:import|export)\s+(['"])''',
      multiLine: true,
    ).allMatches(code))
      ?_resolve(m.end - 1),
  ];

  /// I file di lib/ che questo riesporta: chi importa lui importa anche
  /// loro.
  late final List<String> exports = [
    for (final m in RegExp(
      r'''^\s*export\s+(['"])''',
      multiLine: true,
    ).allMatches(code))
      ?_resolve(m.end - 1),
  ];

  String? _resolve(int quote) {
    final end = text.indexOf(text[quote], quote + 1);
    if (end < 0) return null;
    final uri = text.substring(quote + 1, end);
    const package = 'package:brainiac_plus/';
    if (uri.startsWith(package)) return 'lib/${uri.substring(package.length)}';
    if (uri.contains(':')) return null;
    return p.posix.normalize(p.posix.join(p.posix.dirname(path), uri));
  }

  List<int> _pairs() {
    final pair = List<int>.filled(code.length, -1);
    final stack = <int>[];
    for (var i = 0; i < code.length; i++) {
      final c = code.codeUnitAt(i);
      if (_isOpen(c)) {
        stack.add(i);
      } else if ((c == 0x29 || c == 0x5D || c == 0x7D) && stack.isNotEmpty) {
        final o = stack.removeLast();
        pair[o] = i;
        pair[i] = o;
      }
    }
    return pair;
  }

  List<int> _braces() {
    final owner = List<int>.filled(code.length + 1, -1);
    final stack = <int>[];
    for (var i = 0; i < code.length; i++) {
      owner[i] = stack.isEmpty ? -1 : stack.last;
      final c = code.codeUnitAt(i);
      if (c == 0x7B) {
        stack.add(i);
      } else if (c == 0x7D && stack.isNotEmpty) {
        stack.removeLast();
      }
    }
    return owner;
  }

  /// La classe che contiene [at], se c'è.
  _Class? classAt(int at) {
    for (final cls in classes) {
      if (cls.open < at && at < cls.close) return cls;
    }
    return null;
  }

  /// [at] sta al primo livello del corpo di [cls] (un membro, non dentro un
  /// metodo)?
  bool atMember(_Class cls, int at) => brace(at) == cls.open;

  /// Le funzioni che contengono [at], dalla più interna.
  List<_Fn> functionsAround(int at) => [
    for (final fn in functions)
      if (fn.contains(at)) fn,
  ]..sort((a, b) => (a.bodyEnd - a.start).compareTo(b.bodyEnd - b.start));

  /// La parentesi in [open] apre i parametri di una funzione dichiarata qui?
  bool declares(int open) => _declared.contains(open);

  List<_Class> _findClasses() {
    final out = <_Class>[];
    final header = RegExp(r'\b(?:class|mixin|enum)\s+([A-Za-z_$][\w$]*)');
    for (final m in header.allMatches(code)) {
      var i = m.end;
      while (i < code.length &&
          code.codeUnitAt(i) != 0x7B &&
          code.codeUnitAt(i) != 0x3B) {
        i++;
      }
      if (i >= code.length || code.codeUnitAt(i) == 0x3B || pair(i) < 0) {
        continue;
      }
      final state = RegExp(
        r'\bextends\s+(?:Consumer)?State\s*<\s*([A-Za-z_$][\w$]*)',
      ).firstMatch(code.substring(m.end, i));
      out.add(_Class(m.group(1)!, i, pair(i), state?.group(1)));
    }
    return out;
  }

  List<_Fn> _findFunctions() {
    final out = <_Fn>[];
    final seen = <int>{};
    void add(_Fn? fn) {
      if (fn == null) return;
      if (fn.paramOpen >= 0 && !seen.add(fn.paramOpen)) return;
      out.add(fn);
    }

    for (var i = 0; i < code.length; i++) {
      final c = code.codeUnitAt(i);
      if (c == 0x7B && pair(i) > i) {
        add(_header(_beforeBody(i - 1), i, pair(i) + 1, arrow: false));
      } else if (c == 0x3D &&
          i + 1 < code.length &&
          code.codeUnitAt(i + 1) == 0x3E &&
          (i == 0 || !'=!<>'.codeUnits.contains(code.codeUnitAt(i - 1)))) {
        if (_isSwitchArm(i)) continue;
        final body = skipWs(i + 2);
        add(_header(_beforeBody(i - 1), body, exprEnd(body), arrow: true));
      }
    }
    // I costruttori senza corpo (`const Foo({required this.tone});`).
    for (final cls in classes) {
      final ctor = RegExp(
        '(?<![\\w\$.])${RegExp.escape(cls.name)}\\s*'
        '(?:\\.\\s*([A-Za-z_\$][\\w\$]*))?\\s*\\(',
      );
      for (final m in ctor.allMatches(code, cls.open)) {
        if (m.start > cls.close) break;
        if (!atMember(cls, m.start)) continue;
        final open = m.end - 1;
        if (pair(open) < 0 || seen.contains(open)) continue;
        final named = m.group(1);
        add(
          _Fn(
            name: named == null ? cls.name : '${cls.name}.$named',
            params: _params(open),
            paramOpen: open,
            nameAt: m.start,
            bodyStart: pair(open) + 1,
            bodyEnd: pair(open) + 1,
            arrow: false,
          ),
        );
      }
    }
    return out;
  }

  /// L'ultimo carattere prima di un corpo, saltando `async`, `async*` e
  /// `sync*`.
  int _beforeBody(int i) {
    var k = backWs(i);
    if (k >= 0 && code.codeUnitAt(k) == 0x2A) k = backWs(k - 1);
    for (final word in const ['async', 'sync']) {
      final s = k - word.length + 1;
      if (s >= 0 &&
          code.startsWith(word, s) &&
          (s == 0 || !_identPart(code.codeUnitAt(s - 1)))) {
        return backWs(s - 1);
      }
    }
    return k;
  }

  /// La funzione il cui corpo comincia dopo il carattere [k], se è una.
  _Fn? _header(int k, int bodyStart, int bodyEnd, {required bool arrow}) {
    if (k < 0) return null;
    final c = code.codeUnitAt(k);
    if (c == 0x29) {
      final open = pair(k);
      if (open < 0) return null;
      var j = backWs(open - 1);
      if (j >= 0 && code.codeUnitAt(j) == 0x3E) {
        // `<T>` dei metodi generici
        var depth = 0;
        while (j >= 0) {
          final g = code.codeUnitAt(j);
          if (g == 0x3E) depth++;
          if (g == 0x3C) depth--;
          if (depth == 0) break;
          j--;
        }
        j = backWs(j - 1);
      }
      if (j >= 0 && _identPart(code.codeUnitAt(j))) {
        var a = j;
        while (a > 0 && _identPart(code.codeUnitAt(a - 1))) {
          a--;
        }
        var name = code.substring(a, j + 1);
        if (_notFunctions.contains(name)) return null;
        final dot = backWs(a - 1);
        if (dot >= 0 && code.codeUnitAt(dot) == 0x2E) {
          var b = backWs(dot - 1);
          final e = b + 1;
          while (b >= 0 && _identPart(code.codeUnitAt(b))) {
            b--;
          }
          name = '${code.substring(b + 1, e)}.$name';
          a = b + 1;
        }
        return _Fn(
          name: name,
          params: _params(open),
          paramOpen: open,
          nameAt: a,
          bodyStart: bodyStart,
          bodyEnd: bodyEnd,
          arrow: arrow,
        );
      }
      // Nessun nome: una closure.
      return _Fn(
        name: null,
        params: _params(open),
        paramOpen: open,
        nameAt: open,
        bodyStart: bodyStart,
        bodyEnd: bodyEnd,
        arrow: arrow,
      );
    }
    if (_identPart(c)) {
      var a = k;
      while (a > 0 && _identPart(code.codeUnitAt(a - 1))) {
        a--;
      }
      final before = backWs(a - 1);
      if (before >= 2 &&
          code.startsWith('get', before - 2) &&
          (before - 3 < 0 || !_identPart(code.codeUnitAt(before - 3)))) {
        return _Fn(
          name: code.substring(a, k + 1),
          params: const [],
          paramOpen: -1,
          nameAt: a,
          bodyStart: bodyStart,
          bodyEnd: bodyEnd,
          arrow: arrow,
        );
      }
    }
    return null;
  }

  /// La freccia in [at] è quella di un ramo di uno `switch` espressione (non
  /// una funzione)?
  bool _isSwitchArm(int at) {
    final b = brace(at);
    if (b < 0) return false;
    final k = backWs(b - 1);
    if (k < 0 || code.codeUnitAt(k) != 0x29 || pair(k) < 0) return false;
    final w = backWs(pair(k) - 1);
    if (w < 5 || !code.startsWith('switch', w - 5)) return false;
    final before = backWs(w - 6);
    if (before < 0 || ';{}'.codeUnits.contains(code.codeUnitAt(before))) {
      return false; // uno switch istruzione
    }
    // Il ramo comincia dopo l'ultima virgola del suo livello.
    var start = b + 1;
    var i = b + 1;
    while (i < at) {
      final c = code.codeUnitAt(i);
      if (_isOpen(c) && pair(i) > i) {
        i = pair(i) + 1;
        continue;
      }
      if (c == 0x2C) start = i + 1;
      i++;
    }
    return topLevel(start, at + 2, '=>') == at;
  }

  List<_Param> _params(int open) {
    final out = <_Param>[];
    var positional = 0;
    void one(_Arg piece, {required bool named}) {
      var a = piece.start;
      final b = piece.end;
      if (piece.name != null) {
        // `{int x: 3}`, la vecchia sintassi dei default.
        out.add(
          _Param(
            piece.name!,
            named: true,
            index: -1,
            defaultStart: a,
            defaultEnd: b,
            isThis: false,
          ),
        );
        return;
      }
      var eq = -1;
      var i = a;
      while (i < b) {
        final c = code.codeUnitAt(i);
        if (_isOpen(c) && pair(i) > i) {
          i = pair(i) + 1;
          continue;
        }
        if (c == 0x3D &&
            (i + 1 >= b || !'=>'.codeUnits.contains(code.codeUnitAt(i + 1)))) {
          eq = i;
          break;
        }
        i++;
      }
      final left = code.substring(a, eq >= 0 ? eq : b).trim();
      String? name;
      if (left.endsWith(')')) {
        final m = RegExp(r'([A-Za-z_$][\w$]*)\s*\(').firstMatch(left);
        name = m?.group(1);
      } else {
        name = RegExp(r'([A-Za-z_$][\w$]*)\s*$').firstMatch(left)?.group(1);
      }
      if (name == null) return;
      a = eq >= 0 ? skipWs(eq + 1) : -1;
      out.add(
        _Param(
          name,
          named: named,
          index: named ? -1 : positional++,
          defaultStart: a,
          defaultEnd: eq >= 0 ? b : -1,
          isThis: RegExp(
            '\\bthis\\s*\\.\\s*${RegExp.escape(name)}\\s*\$',
          ).hasMatch(left),
        ),
      );
    }

    for (final arg in args(open)) {
      final c = code.codeUnitAt(arg.start);
      if (arg.name == null && (c == 0x7B || c == 0x5B) && pair(arg.start) > 0) {
        for (final inner in args(arg.start)) {
          one(inner, named: c == 0x7B);
        }
      } else {
        one(arg, named: false);
      }
    }
    return out;
  }
}

/// I file di lib/, con l'indice delle classi per nome.
class _Library {
  _Library(this.sources);

  factory _Library.load(String root) {
    final sources = <String, _Source>{};
    for (final f in Directory(p.join(root, 'lib')).listSync(recursive: true)) {
      if (f is File && f.path.endsWith('.dart')) {
        final path = p.relative(f.path, from: root).replaceAll(r'\', '/');
        sources[path] = _Source(path, f.readAsStringSync());
      }
    }
    return _Library(sources);
  }

  final Map<String, _Source> sources;

  /// I file che le guardie leggono: le cartelle dell'area, senza la vecchia
  /// area.
  late final List<_Source> area = [
    for (final s in sources.values)
      if (_folders.any((f) => s.path.startsWith('$_area/$f/')) &&
          !_legacy.contains(s.path))
        s,
  ]..sort((a, b) => a.path.compareTo(b.path));

  /// Tutti i file della feature, dove si cerca chi chiama chi.
  late final List<_Source> feature = [
    for (final s in sources.values)
      if (s.path.startsWith('$_area/')) s,
  ];

  /// I file che [path] riesporta, anche attraverso un altro che riesporta.
  Set<String> exported(String path) {
    final out = <String>{};
    void visit(String file) {
      for (final e in sources[file]?.exports ?? const <String>[]) {
        if (out.add(e)) visit(e);
      }
    }

    visit(path);
    return out;
  }

  /// I file che [path] usa davvero: quelli che importa o esporta, e quelli
  /// che questi riesportano (un barile che riesporta la riga è un import
  /// della riga).
  Set<String> uses(String path) => {
    for (final dep in sources[path]?.imports ?? const <String>[]) ...{
      dep,
      ...exported(dep),
    },
  };

  late final Map<String, List<_Source>> _classIndex = () {
    final index = <String, List<_Source>>{};
    final header = RegExp(
      r'^(?:(?:abstract|base|final|interface|sealed|mixin)\s+)*'
      r'(?:class|mixin|enum)\s+([A-Za-z_$][\w$]*)',
      multiLine: true,
    );
    for (final s in sources.values) {
      for (final m in header.allMatches(s.text)) {
        (index[m.group(1)!] ??= []).add(s);
      }
    }
    return index;
  }();

  /// Le classi di lib/ che si chiamano [name], col loro file.
  List<(_Source, _Class)> classes(String name) => [
    for (final s in _classIndex[name] ?? const <_Source>[])
      for (final cls in s.classes)
        if (cls.name == name) (s, cls),
  ];

  final _topLevel = <String, List<_Def>>{};

  /// Le definizioni di primo livello di [name] in tutto lib/ (una costante,
  /// una funzione importata da un altro file).
  List<_Def> topLevel(String name, _Flow flow) => _topLevel[name] ??= [
    for (final s in sources.values)
      if (s.text.contains(name)) ...flow.topDefs(s, name),
  ];
}

// ─── Da dove viene un valore ─────────────────────────────────────────────

/// Un punto d'arrivo di un valore: un'espressione che non si segue oltre (un
/// colore di HudTheme, una stringa, un nome che non si trova).
class _Leaf {
  _Leaf(this.src, this.start, this.end, [this.alpha]);
  final _Source src;
  final int start;
  final int end;

  /// L'opacità data dopo (`.withValues(alpha: …)`): il valore ha questa.
  /// NaN: ce n'è una, ma non si vede quale (un conto, una chiamata, una
  /// mescolanza che spegne).
  final double? alpha;

  /// Il codice, senza spazi.
  String get code =>
      src.code.substring(start, end).replaceAll(RegExp(r'\s+'), '');

  String get where => '${p.posix.basename(src.path)}:${src.line(start)}';

  /// Il valore con l'opacità [a] data fuori: vince su quella di dentro, come
  /// fa il colore (`withValues` la sostituisce). null: nessuna data.
  _Leaf withAlpha(double? a) => a == null ? this : _Leaf(src, start, end, a);
}

/// Una definizione: un'espressione (con, per una destrutturazione, il pezzo
/// da prendere), o una funzione (vale quello che restituisce).
sealed class _Def {}

class _ExprDef extends _Def {
  _ExprDef(this.src, this.start, this.end, [this.proj = const []]);
  final _Source src;
  final int start;
  final int end;
  final List<Object> proj;
}

class _FnDef extends _Def {
  _FnDef(this.src, this.fn);
  final _Source src;
  final _Fn fn;
}

/// Un pezzo di una catena: `.nome`, una chiamata `(…)`, o `!` e `[…]`.
class _Sel {
  _Sel(this.start, this.end, {this.name, this.open = -1});
  final int start;
  final int end;
  final String? name;
  final int open;
  bool get isField => name != null;
  bool get isCall => open >= 0;
}

/// `testa.campo.metodo(…)!`: la testa (un nome, una stringa, un gruppo) e i
/// pezzi dopo.
class _Chain {
  _Chain(this.start, this.headEnd, this.end, this.head, this.sels);
  final int start;
  final int headEnd;
  final int end;
  final String? head;
  final List<_Sel> sels;
}

/// Le classi i cui membri sono colori o stili già fatti: ci si ferma lì.
const _atomClasses = {
  'HudTheme',
  'Colors',
  'AppColors',
  'CupertinoColors',
  'Theme',
  'MediaQuery',
  'DefaultTextStyle',
  'IconTheme',
};

/// Segue i valori fino a dove nascono. `proj` è il pezzo che interessa di un
/// valore composto: l'indice o il campo di un record, il campo di un
/// oggetto (`color` di uno stile).
///
/// [counting] è il modo per i numeri: un conto (`0.05 * glow`) è un punto
/// d'arrivo intero, non i suoi pezzi, perché 0.05 * glow non vale 0.05.
class _Flow {
  _Flow(this.lib, {this.counting = false});
  final _Library lib;
  final bool counting;

  final _memo = <String, List<_Leaf>>{};
  final _busy = <String>{};
  final _patterns = <String, RegExp>{};

  /// Lo stesso, per contare ([numbers]).
  late final _Flow _numbers = counting ? this : _Flow(lib, counting: true);

  /// I numeri a cui arriva l'espressione fra [start] e [end] di [s], uno per
  /// ramo: un numero scritto, un nome che porta a un numero (una costante,
  /// un campo), i due rami di un ternario. NaN per un ramo che non si vede
  /// (un conto, una chiamata, un nome che non si trova).
  List<double> numbers(_Source s, int start, int end) {
    final found = _numbers.leaves(s, start, end);
    if (found.isEmpty) return const [double.nan];
    return [
      for (final leaf in found)
        double.tryParse(leaf.code) ??
            int.tryParse(leaf.code)?.toDouble() ??
            double.nan,
    ];
  }

  RegExp _assign(String name) => _patterns['=$name'] ??= RegExp(
    '(?<![\\w\$.])${RegExp.escape(name)}\\s*(?:\\?\\?)?=(?![=>])',
  );

  /// Dove arriva l'espressione fra [start] e [end] di [s].
  List<_Leaf> leaves(
    _Source s,
    int start,
    int end, [
    List<Object> proj = const [],
  ]) {
    var a = s.skipWs(start);
    var b = end;
    while (b > a && _Source._isWs(s.code.codeUnitAt(b - 1))) {
      b--;
    }
    if (a >= b) return const [];
    final key = '${s.path}|$a|$b|${proj.join('.')}';
    final known = _memo[key];
    if (known != null) return known;
    if (!_busy.add(key)) return const [];
    try {
      return _memo[key] = _expr(s, a, b, proj);
    } finally {
      _busy.remove(key);
    }
  }

  List<_Leaf> _expr(_Source s, int a, int b, List<Object> proj) {
    final c = s.code;
    for (final word in const ['const', 'new', 'await']) {
      if (c.startsWith(word, a) &&
          a + word.length < b &&
          !_identPart(c.codeUnitAt(a + word.length))) {
        return leaves(s, a + word.length, b, proj);
      }
    }
    // Un ternario: contano i due rami, non la condizione.
    final t = _ternary(s, a, b);
    if (t != null) {
      return [...leaves(s, t.$1, t.$2, proj), ...leaves(s, t.$3, b, proj)];
    }
    final orElse = s.topLevel(a, b, '??');
    if (orElse >= 0) {
      return [...leaves(s, a, orElse, proj), ...leaves(s, orElse + 2, b, proj)];
    }
    if (c.startsWith('switch', a) &&
        a + 6 < b &&
        !_identPart(c.codeUnitAt(a + 6))) {
      return _switch(s, a, b, proj);
    }
    if (c.codeUnitAt(a) == 0x28) {
      final close = s.pair(a);
      if (close == b - 1) return _parens(s, a, close, proj);
      if (close > a) {
        // Una closure: vale quello che restituisce.
        var k = s.skipWs(close + 1);
        if (c.startsWith('async', k)) k = s.skipWs(k + 5);
        if (c.startsWith('=>', k)) return leaves(s, k + 2, b, proj);
        if (k < b && c.codeUnitAt(k) == 0x7B && s.pair(k) == b - 1) {
          return _returns(s, k, b - 1, proj);
        }
      }
    }
    final chain = _chain(s, a, b);
    if (chain != null && chain.end >= b) {
      return _evalChain(s, chain, chain.sels.length, proj);
    }
    // Contando, un conto è il suo valore, che non si sa.
    if (counting) return [_Leaf(s, a, b)];
    // Operatori, cascate, `is` e `as`: ogni catena del pezzo.
    final out = <_Leaf>[];
    var i = a;
    while (i < b) {
      final ci = c.codeUnitAt(i);
      if (_identStart(ci) ||
          ci == 0x27 ||
          ci == 0x22 ||
          ci == 0x28 ||
          (ci >= 0x30 && ci <= 0x39)) {
        final part = _chain(s, i, b);
        if (part != null && part.end > i) {
          final word = part.head;
          if (!(part.sels.isEmpty &&
              const {'is', 'as', 'in', 'when'}.contains(word))) {
            out.addAll(_evalChain(s, part, part.sels.length, proj));
          }
          i = part.end;
          continue;
        }
      }
      i++;
    }
    return out;
  }

  /// `cond ? a : b` al primo livello: dove stanno i due rami.
  (int, int, int)? _ternary(_Source s, int a, int b) {
    final c = s.code;
    bool question(int i) {
      if (c.codeUnitAt(i) != 0x3F) return false;
      final next = i + 1 < b ? c.codeUnitAt(i + 1) : 0;
      final prev = i > a ? c.codeUnitAt(i - 1) : 0;
      return prev != 0x3F && !'.?[>),;]}'.codeUnits.contains(next);
    }

    var i = a;
    var q = -1;
    var depth = 0;
    while (i < b) {
      final ci = c.codeUnitAt(i);
      if (_isOpen(ci) && s.pair(i) > i) {
        i = s.pair(i) + 1;
        continue;
      }
      if (question(i)) {
        if (q < 0) q = i;
        depth++;
      } else if (ci == 0x3A && q >= 0) {
        depth--;
        if (depth == 0) return (q + 1, i, i + 1);
      }
      i++;
    }
    return null;
  }

  List<_Leaf> _switch(_Source s, int a, int b, List<Object> proj) {
    final open = s.code.indexOf('(', a);
    if (open < 0 || s.pair(open) < 0) return const [];
    final brace = s.skipWs(s.pair(open) + 1);
    if (brace >= b || s.code.codeUnitAt(brace) != 0x7B) return const [];
    return [
      for (final arm in s.args(brace))
        if (s.topLevel(arm.start, arm.end, '=>') case final arrow
            when arrow >= 0)
          ...leaves(s, arrow + 2, arm.end, proj),
    ];
  }

  /// `(…)`: un gruppo, o un record (di cui conta il pezzo in [proj]).
  List<_Leaf> _parens(_Source s, int open, int close, List<Object> proj) {
    final args = s.args(open);
    final comma = s.slice(open + 1, close).trimRight().endsWith(',');
    if (args.length == 1 && args.single.name == null && !comma) {
      return leaves(s, args.single.start, args.single.end, proj);
    }
    if (proj.isEmpty) {
      return [for (final arg in args) ...leaves(s, arg.start, arg.end)];
    }
    final first = proj.first;
    final rest = proj.sublist(1);
    if (first is int) {
      final positional = [
        for (final arg in args)
          if (arg.name == null) arg,
      ];
      return first < positional.length
          ? leaves(s, positional[first].start, positional[first].end, rest)
          : const [];
    }
    for (final arg in args) {
      if (arg.name == first) return leaves(s, arg.start, arg.end, rest);
    }
    return const [];
  }

  /// Quello che restituisce il blocco fra [open] e [close]: i suoi `return`,
  /// non quelli delle closure che ha dentro.
  List<_Leaf> _returns(_Source s, int open, int close, List<Object> proj) => [
    for (final m in RegExp(r'\breturn\b').allMatches(s.code, open))
      if (m.start < close &&
          (s.functionsAround(m.start).firstOrNull?.bodyStart ?? open) == open)
        ...leaves(s, m.end, s.exprEnd(m.end), proj),
  ];

  List<_Leaf> _results(_Source s, _Fn fn, List<Object> proj) => fn.arrow
      ? leaves(s, fn.bodyStart, fn.bodyEnd, proj)
      : fn.bodyEnd > fn.bodyStart
      ? _returns(s, fn.bodyStart, fn.bodyEnd - 1, proj)
      : const [];

  _Chain? _chain(_Source s, int a, int b) {
    final c = s.code;
    if (a >= b) return null;
    var i = a;
    String? head;
    final first = c.codeUnitAt(a);
    if (_quoteAt(c, a)) {
      i = _stringEnd(s, a);
      while (true) {
        final j = s.skipWs(i);
        if (j < b && _quoteAt(c, j)) {
          i = _stringEnd(s, j);
        } else {
          break;
        }
      }
    } else if (_identStart(first)) {
      while (i < b && _identPart(c.codeUnitAt(i))) {
        i++;
      }
      head = c.substring(a, i);
    } else if (first >= 0x30 && first <= 0x39) {
      while (i < b &&
          (_identPart(c.codeUnitAt(i)) ||
              (c.codeUnitAt(i) == 0x2E &&
                  i + 1 < b &&
                  c.codeUnitAt(i + 1) >= 0x30 &&
                  c.codeUnitAt(i + 1) <= 0x39))) {
        i++;
      }
    } else if (_isOpen(first) && s.pair(a) > a && s.pair(a) < b) {
      i = s.pair(a) + 1;
    } else {
      return null;
    }
    final headEnd = i;
    final sels = <_Sel>[];
    while (true) {
      final j = s.skipWs(i);
      if (j >= b) break;
      final cj = c.codeUnitAt(j);
      final nullAware = cj == 0x3F && j + 1 < b && c.codeUnitAt(j + 1) == 0x2E;
      if (cj == 0x2E || nullAware) {
        final dot = nullAware ? j + 1 : j;
        if (dot + 1 < b && c.codeUnitAt(dot + 1) == 0x2E) break; // cascata
        final k = s.skipWs(dot + 1);
        if (k >= b || !_identStart(c.codeUnitAt(k))) break;
        var e = k;
        while (e < b && _identPart(c.codeUnitAt(e))) {
          e++;
        }
        sels.add(_Sel(j, e, name: c.substring(k, e)));
        i = e;
        continue;
      }
      if (cj == 0x28 && s.pair(j) > j && s.pair(j) < b) {
        sels.add(_Sel(j, s.pair(j) + 1, open: j));
        i = s.pair(j) + 1;
        continue;
      }
      if (cj == 0x3C) {
        // `<T>` prima di una chiamata: `ValueKey<String>(…)`
        var depth = 0;
        var k = j;
        while (k < b) {
          final g = c.codeUnitAt(k);
          if (g == 0x3C) depth++;
          if (g == 0x3E) depth--;
          if (depth == 0) break;
          if (!(_identPart(g) || ' ,?.<\n'.codeUnits.contains(g))) {
            k = b;
            break;
          }
          k++;
        }
        if (k < b) {
          final after = s.skipWs(k + 1);
          if (after < b && c.codeUnitAt(after) == 0x28) {
            i = k + 1;
            continue;
          }
        }
        break;
      }
      if (cj == 0x5B && s.pair(j) > j && s.pair(j) < b) {
        sels.add(_Sel(j, s.pair(j) + 1));
        i = s.pair(j) + 1;
        continue;
      }
      if (cj == 0x21 && !(j + 1 < b && c.codeUnitAt(j + 1) == 0x3D)) {
        sels.add(_Sel(j, j + 1));
        i = j + 1;
        continue;
      }
      break;
    }
    return _Chain(a, headEnd, i, head, sels);
  }

  static bool _quoteAt(String c, int i) {
    final q = c.codeUnitAt(i);
    if (q == 0x27 || q == 0x22) return true;
    return (q == 0x72 || q == 0x52) &&
        i + 1 < c.length &&
        (c.codeUnitAt(i + 1) == 0x27 || c.codeUnitAt(i + 1) == 0x22) &&
        (i == 0 || !_identPart(c.codeUnitAt(i - 1)));
  }

  /// Dove finisce la stringa che comincia in [at] (dopo le virgolette).
  static int _stringEnd(_Source s, int at) {
    final c = s.code;
    var i = at;
    if (c.codeUnitAt(i) == 0x72 || c.codeUnitAt(i) == 0x52) i++;
    final q = c.codeUnitAt(i);
    final triple =
        i + 2 < c.length &&
        c.codeUnitAt(i + 1) == q &&
        c.codeUnitAt(i + 2) == q;
    final len = triple ? 3 : 1;
    i += len;
    while (i < c.length) {
      final ch = c.codeUnitAt(i);
      if (ch == 0x24 &&
          i + 1 < c.length &&
          c.codeUnitAt(i + 1) == 0x7B &&
          s.pair(i + 1) > i) {
        i = s.pair(i + 1) + 1;
        continue;
      }
      if (ch == q &&
          (!triple ||
              (i + 2 < c.length &&
                  c.codeUnitAt(i + 1) == q &&
                  c.codeUnitAt(i + 2) == q))) {
        return i + len;
      }
      i++;
    }
    return c.length;
  }

  /// La catena [ch] fino al pezzo [n] (0: solo la testa).
  List<_Leaf> _evalChain(_Source s, _Chain ch, int n, List<Object> proj) {
    final end = n == 0 ? ch.headEnd : ch.sels[n - 1].end;
    final whole = _Leaf(s, ch.start, end);
    if (n == 0) return _head(s, ch, proj, whole);
    final sel = ch.sels[n - 1];
    if (sel.isField) return _field(s, ch, n - 1, sel.name!, proj, whole);
    if (!sel.isCall) return _evalChain(s, ch, n - 1, proj);
    if (n >= 2 && ch.sels[n - 2].isField) {
      return _method(s, ch, n - 2, ch.sels[n - 2].name!, sel, proj, whole);
    }
    if (n == 1) return _call(s, ch, sel, proj, whole);
    return _evalChain(s, ch, n - 1, proj);
  }

  /// Un valore già fatto (un colore, una stringa, il tema): è lui il punto
  /// d'arrivo. Se si chiede un suo pezzo ([proj]: il colore di uno stile),
  /// un colore non ne ha, e il tema non è un tono.
  static List<_Leaf> _atom(_Leaf whole, List<Object> proj) =>
      proj.isEmpty ? [whole] : const [];

  List<_Leaf> _head(_Source s, _Chain ch, List<Object> proj, _Leaf whole) {
    final h = ch.head;
    if (h == null) {
      if (s.code.codeUnitAt(ch.start) == 0x28) {
        return leaves(s, ch.start, ch.headEnd, proj);
      }
      return _atom(whole, proj); // una stringa, un numero, una lista
    }
    if (const {'true', 'false', 'null', 'this', 'super'}.contains(h) ||
        _isUpper(h)) {
      return _atom(whole, proj);
    }
    return _name(s, ch.start, h, proj, whole);
  }

  /// `ricevitore.campo`, dove il ricevitore è la catena fino al pezzo [n].
  List<_Leaf> _field(
    _Source s,
    _Chain ch,
    int n,
    String name,
    List<Object> proj,
    _Leaf whole,
  ) {
    final h = ch.head;
    if (n == 0 && h != null) {
      if (h == 'SettingsText' && name == 'errorColor') {
        return _atom(whole, proj);
      }
      if (_atomClasses.contains(h)) return _atom(whole, proj);
      if (h == 'widget') {
        return _members(_widgetOf(s, ch.start), name, proj, whole);
      }
      if (h == 'this') {
        final cls = s.classAt(ch.start);
        return _members([if (cls != null) (s, cls)], name, proj, whole);
      }
      if (_isUpper(h)) {
        final classes = lib.classes(h);
        // Un enum o una classe di Flutter: un valore già fatto.
        if (classes.isEmpty) return _atom(whole, proj);
        return _members(classes, name, proj, whole);
      }
    }
    // Il campo di un valore: si guarda quel pezzo del valore.
    return _evalChain(s, ch, n, [name, ...proj]);
  }

  /// `ricevitore.metodo(…)`.
  List<_Leaf> _method(
    _Source s,
    _Chain ch,
    int n,
    String name,
    _Sel call,
    List<Object> proj,
    _Leaf whole,
  ) {
    final args = s.args(call.open);
    final h = ch.head;
    switch (name) {
      case 'withValues' || 'withOpacity' || 'withAlpha':
        final inner = _evalChain(s, ch, n, proj);
        final alphas = _alphas(s, name, args);
        if (alphas == null) return inner;
        return [
          for (final leaf in inner)
            for (final alpha in alphas) leaf.withAlpha(alpha),
        ];
      case 'copyWith' || 'apply':
        if (proj.isEmpty) return [whole];
        final f = proj.first;
        final names = f == 'color'
            ? const {'color', 'foreground', 'bodyColor', 'displayColor'}
            : {f};
        final given = [
          for (final arg in args)
            if (names.contains(arg.name)) arg,
        ];
        if (given.isNotEmpty) {
          return [
            for (final arg in given)
              ...leaves(s, arg.start, arg.end, proj.sublist(1)),
          ];
        }
        return _evalChain(s, ch, n, proj);
      case 'merge':
        if (proj.isEmpty) return [whole];
        return [
          for (final arg in args)
            if (arg.name == null) ...leaves(s, arg.start, arg.end, proj),
          ..._evalChain(s, ch, n, proj),
        ];
      case 'resolve':
        return _evalChain(s, ch, n, proj);
    }
    if (n == 0 && h != null) {
      if (h == 'Color' && (name == 'lerp' || name == 'alphaBlend')) {
        final operands = [
          for (final arg in args.take(2)) ...leaves(s, arg.start, arg.end),
        ];
        // Mescolato a un trasparente, a un bianco spento (o di un'opacità
        // che non si vede) o a un colore che non è il bianco né un tono (la
        // notte, il pannello), il colore che ne viene non si sa: per le
        // parole è come un'opacità che non si vede. Prima contavano solo i
        // due capi, e verso il trasparente restava il bianco pieno.
        if (operands.isEmpty || operands.any(_fades)) {
          return [whole.withAlpha(double.nan)];
        }
        return operands;
      }
      if ((h == 'WidgetStateProperty' || h == 'MaterialStateProperty') &&
          (name == 'all' || name == 'resolveWith')) {
        return [
          for (final arg in args.take(1))
            ...leaves(s, arg.start, arg.end, proj),
        ];
      }
      if (h == 'Color' || _atomClasses.contains(h)) return _atom(whole, proj);
      if (h == 'widget' || h == 'this') {
        final classes = h == 'widget'
            ? _widgetOf(s, ch.start)
            : [if (s.classAt(ch.start) case final cls?) (s, cls)];
        return _members(classes, name, proj, whole);
      }
      if (_isUpper(h)) {
        final classes = lib.classes(h);
        // Un costruttore con nome (`Classe.nome(…)`) o un metodo statico.
        final ctor = _ctor(classes, '$h.$name');
        if (ctor != null || classes.isEmpty) {
          return _construct(s, args, proj, whole, ctor);
        }
        return _members(classes, name, proj, whole);
      }
    }
    // Un metodo di un valore: conta il valore.
    return _evalChain(s, ch, n, proj);
  }

  /// Le opacità che [name] (`withValues`, `withOpacity`, `withAlpha`) può
  /// dare, una per ramo ([numbers]): null se non ne dà una (`withValues`
  /// senza `alpha:`), NaN per quella che non si vede.
  List<double>? _alphas(_Source s, String name, List<_Arg> args) {
    final arg = name == 'withValues'
        ? args.where((a) => a.name == 'alpha').firstOrNull
        : args.where((a) => a.name == null).firstOrNull;
    if (arg == null) return null;
    return [
      for (final v in numbers(s, arg.start, arg.end))
        name == 'withAlpha' ? v / 255 : v,
    ];
  }

  /// Un colore che, mescolato a quello delle parole, le spegne: il
  /// trasparente, un'opacità sotto .55 o che non si vede, un colore che non
  /// è il bianco né un tono di stato (quello lo dice già la sua regola).
  static bool _fades(_Leaf leaf) {
    final code = leaf.code;
    final alpha = leaf.alpha ?? _Words._ownAlpha(code);
    if (alpha != null && (alpha.isNaN || alpha < 0.55)) return true;
    if (code == 'Colors.transparent') return true;
    if (code.startsWith('Colors.white')) return false;
    return !_tone.hasMatch(code);
  }

  /// `testa(…)`: un costruttore, o una funzione.
  List<_Leaf> _call(
    _Source s,
    _Chain ch,
    _Sel call,
    List<Object> proj,
    _Leaf whole,
  ) {
    final h = ch.head;
    if (h == null) return _evalChain(s, ch, 0, proj);
    final args = s.args(call.open);
    if (h == 'onColor' || h == 'Color') return _atom(whole, proj);
    if (h == 'WidgetStatePropertyAll' || h == 'MaterialStatePropertyAll') {
      return [
        for (final arg in args.take(1)) ...leaves(s, arg.start, arg.end, proj),
      ];
    }
    if (_isUpper(h)) {
      return _construct(s, args, proj, whole, _ctor(lib.classes(h), h));
    }
    return _name(s, ch.start, h, proj, whole);
  }

  /// Il costruttore [name] (`Classe` o `Classe.nome`) fra [classes].
  (_Source, _Fn)? _ctor(List<(_Source, _Class)> classes, String name) {
    for (final (src, cls) in classes) {
      for (final fn in src.functions) {
        if (fn.name == name && src.atMember(cls, fn.nameAt)) return (src, fn);
      }
    }
    return null;
  }

  /// Un oggetto costruito con [args]: senza [proj] è lui il punto
  /// d'arrivo; con un campo in [proj] conta l'argomento di quel campo.
  List<_Leaf> _construct(
    _Source s,
    List<_Arg> args,
    List<Object> proj,
    _Leaf whole,
    (_Source, _Fn)? ctor,
  ) {
    if (proj.isEmpty) return [whole];
    final f = proj.first;
    if (f is! String) return const [];
    final rest = proj.sublist(1);
    final names = f == 'color' ? const {'color', 'foreground'} : {f};
    final given = [
      for (final arg in args)
        if (names.contains(arg.name)) arg,
    ];
    if (given.isNotEmpty) {
      return [for (final arg in given) ...leaves(s, arg.start, arg.end, rest)];
    }
    if (ctor == null) return const [];
    final (src, fn) = ctor;
    for (final param in fn.params) {
      if (param.name != f) continue;
      if (!param.named) {
        final positional = [
          for (final arg in args)
            if (arg.name == null) arg,
        ];
        if (param.index < positional.length) {
          final arg = positional[param.index];
          return leaves(s, arg.start, arg.end, rest);
        }
      }
      if (param.defaultStart >= 0) {
        return leaves(src, param.defaultStart, param.defaultEnd, rest);
      }
      return const [];
    }
    // Un campo calcolato (un getter): si guarda la classe.
    final cls = src.classAt(fn.nameAt);
    if (cls == null) return const [];
    return _members([(src, cls)], f, rest, whole);
  }

  /// Il nome [name] usato in [at]: le sue definizioni, valutate (per una
  /// funzione, quello che restituisce).
  List<_Leaf> _name(
    _Source s,
    int at,
    String name,
    List<Object> proj,
    _Leaf whole,
  ) {
    final defs = _defs(s, at, name);
    if (defs == null || defs.isEmpty) return [whole];
    return [for (final def in defs) ..._value(def, proj)];
  }

  List<_Leaf> _value(_Def def, List<Object> proj) => switch (def) {
    _ExprDef(:final src, :final start, :final end, proj: final own) => leaves(
      src,
      start,
      end,
      [...own, ...proj],
    ),
    _FnDef(:final src, :final fn) => _results(src, fn, proj),
  };

  /// I membri [name] di [classes] (campi, getter, metodi), valutati.
  List<_Leaf> _members(
    List<(_Source, _Class)> classes,
    String name,
    List<Object> proj,
    _Leaf whole,
  ) {
    final defs = [
      for (final (src, cls) in classes) ...memberDefs(src, cls, name),
    ];
    if (defs.isEmpty) return [whole];
    return [for (final def in defs) ..._value(def, proj)];
  }

  /// Il widget di uno `State<W>` che contiene [at].
  List<(_Source, _Class)> _widgetOf(_Source s, int at) {
    final state = s.classAt(at)?.stateOf;
    if (state == null) return const [];
    final here = [
      for (final cls in s.classes)
        if (cls.name == state) (s, cls),
    ];
    return here.isNotEmpty ? here : lib.classes(state);
  }

  /// Le definizioni di [name] visibili in [at]: le variabili e i parametri
  /// delle funzioni che lo contengono, i membri della classe, il file, il
  /// resto di lib/. null: non si trova.
  List<_Def>? _defs(_Source s, int at, String name) {
    for (final fn in s.functionsAround(at)) {
      final local = _locals(s, fn, name);
      if (local.isNotEmpty) return local;
      for (final param in fn.params) {
        if (param.name == name) return _paramValues(s, fn, param);
      }
    }
    final cls = s.classAt(at);
    if (cls != null) {
      final members = memberDefs(s, cls, name);
      if (members.isNotEmpty) return members;
    }
    final top = topDefs(s, name);
    if (top.isNotEmpty) return top;
    if (!name.startsWith('_')) {
      final elsewhere = lib.topLevel(name, this);
      if (elsewhere.isNotEmpty) return elsewhere;
    }
    return null;
  }

  /// Le variabili [name] dentro il corpo di [fn]: dichiarazioni,
  /// assegnamenti, destrutturazioni, cicli `for (… in …)`.
  List<_Def> _locals(_Source s, _Fn fn, String name) {
    final c = s.code;
    final out = <_Def>[];
    for (final m in _assign(name).allMatches(c, fn.bodyStart)) {
      if (m.start >= fn.bodyEnd) break;
      out.add(_ExprDef(s, m.end, s.exprEnd(m.end)));
    }
    for (final m in RegExp(
      r'\b(?:final|var)\s*\(',
    ).allMatches(c, fn.bodyStart)) {
      if (m.start >= fn.bodyEnd) break;
      final open = m.end - 1;
      final close = s.pair(open);
      if (close < 0) continue;
      final eq = s.skipWs(close + 1);
      if (eq + 1 >= c.length ||
          c.codeUnitAt(eq) != 0x3D ||
          '=>'.codeUnits.contains(c.codeUnitAt(eq + 1))) {
        continue;
      }
      final slot = _slot(s, open, name);
      if (slot != null) {
        out.add(_ExprDef(s, eq + 1, s.exprEnd(eq + 1), [slot]));
      }
    }
    final loop = RegExp(
      '\\bfor\\s*\\(\\s*(?:final|var)\\s+(?:[\\w<>?,\\s]+\\s+)?'
      '${RegExp.escape(name)}\\s+in\\b',
    );
    for (final m in loop.allMatches(c, fn.bodyStart)) {
      if (m.start >= fn.bodyEnd) break;
      final paren = c.indexOf('(', m.start);
      out.add(_ExprDef(s, m.end, s.pair(paren)));
    }
    return out;
  }

  /// Il posto di [name] nel pattern fra le parentesi [open]: l'indice fra
  /// quelli per posizione, o il nome del campo.
  Object? _slot(_Source s, int open, String name) {
    var position = 0;
    for (final el in s.args(open)) {
      final text = s.slice(el.start, el.end).trim();
      final last = RegExp(r'([A-Za-z_$][\w$]*)\s*\??$').firstMatch(text);
      if (el.name != null) {
        if (last?.group(1) == name) return el.name;
        continue;
      }
      if (text.startsWith(':')) {
        if (last?.group(1) == name) return name;
        continue;
      }
      if (last?.group(1) == name) return position;
      position++;
    }
    return null;
  }

  /// I valori del parametro [param] di [fn]: il default, e quello che
  /// passano le chiamate.
  List<_Def> _paramValues(_Source s, _Fn fn, _Param param) {
    final out = <_Def>[
      if (param.defaultStart >= 0)
        _ExprDef(s, param.defaultStart, param.defaultEnd),
    ];
    if (fn.name == null) return out; // una closure: chi la chiama non si vede
    for (final (src, open) in _calls(s, fn)) {
      final args = src.args(open);
      final arg = param.named
          ? args.where((a) => a.name == param.name).firstOrNull
          : args.where((a) => a.name == null).elementAtOrNull(param.index);
      if (arg != null) out.add(_ExprDef(src, arg.start, arg.end));
    }
    return out;
  }

  /// Dove si chiama [fn]: la parentesi di ogni chiamata, nel suo file.
  List<(_Source, int)> _calls(_Source s, _Fn fn) {
    final name = fn.name!;
    final owner = s.classAt(fn.nameAt);
    final isCtor =
        owner != null &&
        (name == owner.name || name.startsWith('${owner.name}.'));
    final private = (isCtor ? owner.name : name).startsWith('_');
    final files = private ? [s] : {s, ...lib.feature}.toList();
    final RegExp pattern;
    if (isCtor) {
      final named = name.contains('.')
          ? '\\s*\\.\\s*${RegExp.escape(name.substring(name.indexOf('.') + 1))}'
          : '';
      pattern = RegExp(
        '(?<![\\w\$.])${RegExp.escape(owner.name)}$named\\s*'
        '(?:<[^;{}()]*?>)?\\s*\\(',
      );
    } else {
      pattern = RegExp(
        '(?<![\\w\$])${RegExp.escape(name)}\\s*(?:<[^;{}()]*?>)?\\s*\\(',
      );
    }
    return [
      for (final src in files)
        for (final m in pattern.allMatches(src.code))
          if (!src.declares(m.end - 1) &&
              (isCtor ||
                  owner != null ||
                  m.start == 0 ||
                  src.code.codeUnitAt(m.start - 1) != 0x2E))
            (src, m.end - 1),
    ];
  }

  /// I membri [name] della classe [cls] in [s]: un campo col suo valore (o
  /// quello che gli passa il costruttore), un getter, un metodo.
  List<_Def> memberDefs(_Source s, _Class cls, String name) {
    final out = <_Def>[];
    for (final m in _assign(name).allMatches(s.code, cls.open)) {
      if (m.start > cls.close) break;
      if (!s.atMember(cls, m.start)) continue;
      out.add(_ExprDef(s, m.end, s.exprEnd(m.end)));
    }
    for (final fn in s.functions) {
      if (fn.nameAt <= cls.open || fn.nameAt >= cls.close) continue;
      if (!s.atMember(cls, fn.nameAt)) continue;
      if (fn.name == name) {
        out.add(_FnDef(s, fn));
      } else if (fn.name == cls.name ||
          (fn.name?.startsWith('${cls.name}.') ?? false)) {
        // Un costruttore: i campi `this.nome` li riempie chi lo chiama.
        for (final param in fn.params) {
          if (param.name == name && param.isThis) {
            out.addAll(_paramValues(s, fn, param));
          }
        }
      }
    }
    return out;
  }

  /// Le definizioni di primo livello di [name] in [s]: una variabile o una
  /// funzione fuori da ogni classe.
  List<_Def> topDefs(_Source s, String name) {
    final out = <_Def>[];
    final escaped = RegExp.escape(name);
    final declaration = _patterns['top=$name'] ??= RegExp(
      '^(?:(?:final|const|var|late|static)\\s+)*(?:[\\w<>?,.]+\\s+)?'
      '$escaped\\s*=(?![=>])',
      multiLine: true,
    );
    for (final m in declaration.allMatches(s.code)) {
      if (s.brace(m.start) != -1) continue;
      out.add(_ExprDef(s, m.end, s.exprEnd(m.end)));
    }
    // Le funzioni (e i getter) di primo livello: si cercano le funzioni del
    // file solo se in colonna 0 ce n'è una con quel nome.
    final function = _patterns['top($name'] ??= RegExp(
      '^[\\w<>?,. ]*\\b(?:get\\s+)?$escaped\\s*(?:<[^>]*>)?\\s*(?:\\(|=>|\\{)',
      multiLine: true,
    );
    if (function.hasMatch(s.code)) {
      for (final fn in s.functions) {
        if (fn.name == name && s.brace(fn.nameAt) == -1) {
          out.add(_FnDef(s, fn));
        }
      }
    }
    return out;
  }

  // ─── Le chiavi ─────────────────────────────────────────────────────────

  /// Perché la chiave fra [start] e [end] di [s] non comincia con «auto.»
  /// (vuoto se comincia).
  List<String> keyProblems(_Source s, int start, int end) {
    final plus = s.topLevel(start, end, '+');
    if (plus >= 0) return keyProblems(s, start, plus);
    final found = leaves(s, start, end);
    if (found.isEmpty) {
      return ['«${s.snippet(start, end)}»: non si vede da dove viene'];
    }
    final out = <String>[];
    for (final leaf in found) {
      final src = leaf.src;
      final c = src.code;
      if (!_quoteAt(c, leaf.start)) {
        out.add(
          '«${src.snippet(leaf.start, leaf.end)}» (${leaf.where}): non si vede '
          'che cominci con «auto.»',
        );
        continue;
      }
      var q = leaf.start;
      final raw = c.codeUnitAt(q) == 0x72 || c.codeUnitAt(q) == 0x52;
      if (raw) q++;
      final mark = c.codeUnitAt(q);
      final triple =
          q + 2 < c.length &&
          c.codeUnitAt(q + 1) == mark &&
          c.codeUnitAt(q + 2) == mark;
      final body = q + (triple ? 3 : 1);
      final text = src.text.substring(body, leaf.end);
      if (text.startsWith('auto.')) continue;
      if (!raw && text.startsWith(r'${') && src.pair(body + 1) > body) {
        out.addAll(keyProblems(src, body + 2, src.pair(body + 1)));
        continue;
      }
      if (!raw && text.startsWith(r'$')) {
        var e = body + 1;
        while (e < c.length &&
            _identPart(c.codeUnitAt(e)) &&
            c.codeUnitAt(e) != 0x24) {
          e++;
        }
        out.addAll(keyProblems(src, body + 1, e));
        continue;
      }
      out.add(
        '«${src.snippet(leaf.start, leaf.end)}» (${leaf.where}) non comincia '
        'con «auto.»',
      );
    }
    return out;
  }
}

// ─── Le prove: ogni guardia scatta su una violazione piantata ────────────

/// Una lib/ finta coi file dati: un nome senza cartelle sta in `widgets/`
/// dell'area, uno con le cartelle nell'area (`screens/…`), uno che comincia
/// con `lib/` dov'è.
_Library _fake(Map<String, String> files) => _Library({
  for (final MapEntry(key: name, value: text) in files.entries)
    _fakePath(name): _Source(_fakePath(name), text),
});

String _fakePath(String name) => name.startsWith('lib/')
    ? name
    : name.contains('/')
    ? '$_area/$name'
    : '$_area/widgets/$name';

List<String> _words(Map<String, String> files, [String file = 'x.dart']) {
  final lib = _fake(files);
  return _Words(_Flow(lib)).hits(lib.sources['$_area/widgets/$file']!);
}

List<String> _keys(Map<String, String> files) {
  final lib = _fake(files);
  return _keyHits(_Flow(lib), lib.sources['$_area/widgets/x.dart']!);
}

List<String> _colours(Map<String, String> files) {
  final lib = _fake(files);
  return _colourHits(_Flow(lib), lib.sources['$_area/widgets/x.dart']!);
}

/// I glifi fuori casa in tutta l'area di una lib/ finta, coi valori di
/// AppIcons del progetto.
List<String> _glyphs(Map<String, String> files) {
  final lib = _fake(files);
  final flow = _Flow(lib);
  final icons = _IconValues.read(lib);
  return [for (final s in lib.area) ..._glyphHits(flow, icons, s)];
}

void _plantedViolations() {
  group('righe', () {
    test('le icone Material, non quelle nei commenti', () {
      final s = _Source(
        'x.dart',
        "// Icons.add era l'icona di prima\n"
            'final a = Icon(AppIcons.plus);\n'
            'final b = Icon(Icons.add);\n'
            "final c = 'Icons.add';\n"
            'final d = LucideIcons.plus;\n',
      );
      expect(_lineHits(s, _foreignIcons), [
        'riga 3: final b = Icon(Icons.add);',
        'riga 5: final d = LucideIcons.plus;',
      ]);
    });

    test('i colori scritti a mano', () {
      final s = _Source(
        'x.dart',
        'final a = Color(0xFF123456);\n'
            'final b = AppColors.systemBlue;\n'
            'final c = Colors.black54;\n'
            'final d = Colors.white70;\n'
            'final e = HudTheme.panel.withValues(alpha: 0.4);\n'
            'final f = Colors.transparent;\n',
      );
      expect(_lineHits(s, _handColours), hasLength(3));
    });

    test('un Color decimale o da un nome, e i colori del tema di Material, '
        'anche passando per un nome', () {
      expect(
        _colours({
          'x.dart':
              'final a = const Color(4294198094);\n'
              'const _coral = 0xFFF4634E;\n'
              'final b = Color(_coral);\n'
              'Color c(BuildContext context) =>\n'
              '    Theme.of(context).colorScheme.error;\n'
              'Color d(BuildContext context) => Theme.of(context).primaryColor;\n'
              'Color e(BuildContext context) {\n'
              '  final theme = Theme.of(context);\n'
              '  return theme.canvasColor;\n'
              '}\n'
              // Quelli che vanno: l'errore dei campi, un colore del pulsante
              // dell'area, il tema che si toglie il velo.
              'final f = SettingsText.errorColor;\n'
              'final g = _secondary.foregroundColor;\n'
              'final h = Theme.of(context).copyWith(focusColor: '
              'Colors.transparent);\n'
              'final i = Color.lerp(HudTheme.panel, HudTheme.background, '
              '0.2);\n',
        }),
        [
          contains('riga 1'),
          contains('riga 3'),
          contains('riga 5'),
          contains('riga 6'),
          contains('riga 9'),
        ],
      );
    });

    test('print e debugPrint, non un metodo che si chiama print', () {
      final s = _Source(
        'x.dart',
        "void a() { print('x'); }\n"
            "void b() { debugPrint('x'); }\n"
            'void c() { printer.print(page); _print(); }\n',
      );
      expect(_lineHits(s, _prints), hasLength(2));
    });

    test('la mano e il cronometro fuori dallo storico, non nei commenti', () {
      final hits = _glyphs({
        'automation_runs_sheet.dart':
            'final a = Icon(AppIcons.hand);\n'
            'final b = Icon(AppIcons.timer);\n',
        'schedule_field.dart':
            '// AppIcons.hand era il glifo di «Solo a mano»\n'
            'final c = Icon(AppIcons.hand);\n'
            'final d = Icon(AppIcons.handOver);\n',
        'automation_row.dart': "final e = Icon(AppIcons.timer, key: k('x'));\n",
      });
      expect(
        hits,
        unorderedEquals([
          allOf(
            contains('automation_row.dart riga 1'),
            contains('AppIcons.timer è una durata'),
          ),
          allOf(
            contains('schedule_field.dart riga 2'),
            contains('AppIcons.hand è «Serve te»'),
          ),
        ]),
      );
    });

    test('⏵ fuori dalla tabella degli stati, dal chip e dai modelli', () {
      // «Riattiva» lo prendeva per sé nella riga, proprio sotto ▷ «Esegui
      // ora»: ora lo legge dall'inchiostro (kManualLook).
      final hits = _glyphs({
        'automation_ink.dart': 'final a = Icon(AppIcons.circlePlay);\n',
        'schedule_field.dart': 'final b = Icon(AppIcons.circlePlay);\n',
        'automation_templates_gallery.dart':
            'final c = Icon(AppIcons.circlePlay);\n',
        'automation_row.dart':
            '// AppIcons.circlePlay era il glifo di «Riattiva»\n'
            'final d = Icon(AppIcons.circlePlay);\n',
      });
      expect(hits, [
        allOf(
          contains('automation_row.dart riga 2'),
          contains('AppIcons.circlePlay è «Solo a mano»'),
        ),
      ]);
    });

    test('un altro nome dello stesso glifo: AppIcons.warning è il '
        'triangolo', () {
      // Lo stesso segno sotto un altro nome: per nome non si vedeva.
      expect(
        _glyphs({
          'automation_row.dart': 'final a = Icon(AppIcons.warning);\n',
          'automation_list.dart': 'final b = Icon(AppIcons.warning);\n',
        }),
        [
          allOf(
            contains('automation_list.dart riga 1'),
            contains('AppIcons.warning (il glifo di AppIcons.triangleAlert)'),
          ),
        ],
      );
    });

    test('la ✕ di RunToneStyle è «Fallita»; fuori dalle sue case resta '
        '«Chiudi» solo se l\'Icon lo dice', () {
      // L'esito si legge per valore: RunToneStyle.of(RunTone.failed).icon è
      // AppIcons.close, anche passando per un parametro.
      expect(
        _glyphs({
          'automation_list.dart':
              'final a = Icon(RunToneStyle.of(RunTone.failed).icon);\n'
              'final b = Icon(RunToneStyle.of(RunTone.passed).icon);\n'
              'Widget c(RunTone t) => Icon(RunToneStyle.of(t).icon);\n'
              'final d = c(RunTone.external);\n'
              'final e = Icon(AppIcons.close, color: HudTheme.danger);\n'
              "final f = Icon(AppIcons.close, semanticLabel: 'Chiudi la "
              "lista');\n"
              "final g = IconButton(tooltip: 'Chiudi', icon: "
              'Icon(AppIcons.close));\n',
          'automation_runs_sheet.dart':
              'final h = Icon(RunToneStyle.of(RunTone.failed).icon);\n'
              'final i = Icon(AppIcons.close);\n',
        }),
        unorderedEquals([
          allOf(
            contains('automation_list.dart riga 1'),
            contains(
              'RunToneStyle.of(RunTone.failed) (il glifo di '
              'AppIcons.close) è «Fallita»',
            ),
          ),
          allOf(
            contains('automation_list.dart riga 3'),
            contains(
              'RunToneStyle.of(RunTone.external) (il glifo di '
              'AppIcons.unplug)',
            ),
          ),
          allOf(
            contains('automation_list.dart riga 5'),
            contains('AppIcons.close è «Fallita»'),
          ),
          // Il nome solo nel suggerimento non conta: su Linux non arriva.
          contains('automation_list.dart riga 7'),
        ]),
      );
    });

    test('un esito di RunToneStyle che non si vede', () {
      expect(
        _glyphs({
          'automation_row.dart':
              'Widget a(RunToneInfo info) =>\n'
              '    Icon(RunToneStyle.of(info.tone).icon);\n',
        }),
        [allOf(contains('riga 2'), contains('non si vede quale esito'))],
      );
    });
  });

  group('parole', () {
    test('un tono scritto nello stile', () {
      expect(
        _words({
          'x.dart':
              "final t = Text('a', style: TextStyle(color: HudTheme.amber));",
        }),
        [contains('HudTheme.amber sulle parole')],
      );
    });

    test('un tono su un glifo o un bordo va bene', () {
      expect(
        _words({
          'x.dart':
              'final a = Icon(AppIcons.x, color: HudTheme.amber);\n'
              'final b = Border.all(color: HudTheme.amber);\n'
              'final c = TextStyle(color: onColor(HudTheme.amber));\n'
              'final d = TextStyle(color: SettingsText.errorColor);\n',
        }),
        isEmpty,
      );
    });

    test('il caso del piede dell\'editor: un tono che passa da una '
        'destrutturazione', () {
      final source =
          'Widget foot(String? warning) {\n'
          '  final (line, color) = switch (warning) {\n'
          "    null => ('ok', _muted),\n"
          '    final w => (w, HudTheme.amber),\n'
          '  };\n'
          '  return Text(line, style: TextStyle(color: color));\n'
          '}\n'
          'final _muted = Colors.white.withValues(alpha: 0.66);\n';
      expect(_words({'x.dart': source}), [
        allOf(contains('riga 6'), contains('HudTheme.amber'), contains(':4')),
      ]);
      // Il tono sul glifo, le parole bianche: va bene.
      expect(
        _words({
          'x.dart': source
              .replaceFirst('(line, color)', '(line, color, glyph)')
              .replaceFirst("('ok', _muted)", "('ok', _muted, null)")
              .replaceFirst(
                '(w, HudTheme.amber)',
                '(w, _muted, HudTheme.amber)',
              ),
        }),
        isEmpty,
      );
    });

    test('un tono che arriva da un campo, per nome o per posizione', () {
      const chip =
          'class _Chip extends StatelessWidget {\n'
          '  const _Chip(this.label, {required this.tone});\n'
          '  final String label;\n'
          '  final Color tone;\n'
          '  @override\n'
          '  Widget build(BuildContext context) =>\n'
          '      Text(label, style: TextStyle(color: tone));\n'
          '}\n';
      expect(
        _words({
          'x.dart': "${chip}final c = _Chip('Fallita', tone: HudTheme.amber);",
        }),
        [contains('HudTheme.amber')],
      );
      expect(
        _words({
          'x.dart':
              "${chip.replaceFirst('{required this.tone}', 'this.tone')}"
              "final c = _Chip('Fallita', HudTheme.amber);",
        }),
        [contains('HudTheme.amber')],
      );
      expect(
        _words({'x.dart': "${chip}final c = _Chip('Ok', tone: Colors.white);"}),
        isEmpty,
      );
    });

    test('un tono che arriva da widget.tone in uno State', () {
      expect(
        _words({
          'x.dart':
              'class Row extends StatefulWidget {\n'
              '  const Row({super.key, required this.tone});\n'
              '  final Color tone;\n'
              '}\n'
              'class _RowState extends State<Row> {\n'
              '  @override\n'
              "  Widget build(BuildContext context) => Text('a',\n"
              '      style: TextStyle(color: widget.tone));\n'
              '}\n'
              'final r = Row(tone: HudTheme.amber);\n',
        }),
        [contains('HudTheme.amber')],
      );
    });

    test('un tono restituito da una funzione, in un altro file', () {
      expect(
        _words({
          'x.dart':
              "import 'ink.dart';\n"
              "final t = Text('a', style: TextStyle(color: Ink.toneOf(1)));\n",
          'ink.dart':
              'abstract final class Ink {\n'
              '  static Color toneOf(int s) => switch (s) {\n'
              '    0 => Colors.white,\n'
              '    _ => HudTheme.amber,\n'
              '  };\n'
              '}\n',
        }),
        [contains('ink.dart:4')],
      );
    });

    test('un tono da un parametro, e uno da un ternario', () {
      expect(
        _words({
          'x.dart':
              'ButtonStyle _style({required Color ink}) =>\n'
              '    ButtonStyle(foregroundColor: WidgetStatePropertyAll(ink));\n'
              'final a = _style(ink: Colors.white);\n'
              'final b = _style(ink: HudTheme.amber);\n'
              "final c = Text('x', style: TextStyle(\n"
              '    color: failed ? HudTheme.amber : Colors.white));\n',
        }),
        hasLength(2),
      );
    });

    test('il primo piano di un pulsante, ma non di un IconButton', () {
      expect(
        _words({
          'x.dart':
              'final a = TextButton.styleFrom(foregroundColor: HudTheme.amber);\n'
              'final b = IconButton.styleFrom(foregroundColor: HudTheme.amber);\n'
              'final c = FilledButton.styleFrom(\n'
              '    backgroundColor: HudTheme.amber,\n'
              '    foregroundColor: onColor(HudTheme.amber));\n',
        }),
        [contains('riga 1')],
      );
    });

    test('uno stile condiviso in un altro file, e il suo copyWith', () {
      expect(
        _words({
          'x.dart':
              "final a = Text('x', style: Warn.style);\n"
              'final b = DefaultTextStyle(style: Warn.style.copyWith(\n'
              "    fontSize: 12), child: Text('y'));\n"
              "final c = Text('z', style: Warn.plain.copyWith(\n"
              '    color: HudTheme.amber));\n'
              'final d = BorderSide(color: Colors.white)\n'
              '    .copyWith(color: HudTheme.amber);\n',
          'lib/features/dashboard/warn.dart':
              'abstract final class Warn {\n'
              '  static const style = TextStyle(color: HudTheme.amber);\n'
              '  static final plain = TextStyle(color: Colors.white);\n'
              '}\n',
        }),
        [contains('riga 1'), contains('riga 2'), contains('riga 4')],
      );
    });

    test('un bianco sotto .55, anche dietro un nome', () {
      expect(
        _words({
          'x.dart':
              'final _faint = Colors.white.withValues(alpha: 0.4);\n'
              "final a = Text('x', style: TextStyle(color: _faint));\n"
              "final b = Text('y', style: TextStyle(color: Colors.white38));\n"
              "final c = Text('z', style: TextStyle(\n"
              '    color: _ink.withValues(alpha: 0.3)));\n'
              'final _ink = Colors.white;\n'
              'final d = BoxDecoration(color: Colors.white.withValues(alpha: 0.1));\n',
        }),
        [contains('riga 2'), contains('riga 3'), contains('riga 4')],
      );
    });

    test('un\'opacità che arriva da un nome, o dai due rami di un ternario; '
        'una che non si vede', () {
      // Prima contava solo un numero scritto lì: con un nome, o un
      // ternario, il bianco restava senza opacità, cioè pieno.
      expect(
        _words({
          'x.dart':
              'const _dim = 0.30;\n'
              "final a = Text('a', style: TextStyle(\n"
              '    color: Colors.white.withValues(alpha: _dim)));\n'
              "final b = Text('b', style: TextStyle(\n"
              '    color: Colors.white.withValues(alpha: on ? 0.92 : 0.40)));\n'
              // Il banner dell'autonomia: tutti e due i rami si leggono.
              "final c = Text('c', style: TextStyle(\n"
              '    color: Colors.white.withValues(alpha: on ? 0.92 : 0.70)));\n'
              "final d = Text('d', style: TextStyle(\n"
              '    color: Colors.white.withOpacity(_faintFor(on))));\n'
              "final e = Text('e', style: TextStyle(\n"
              '    color: Colors.white.withAlpha(77)));\n'
              'final f = BoxDecoration(\n'
              '    color: Colors.white.withValues(alpha: 0.05 * glow));\n',
        }),
        [
          allOf(contains('riga 2'), contains('bianco a 0.30')),
          allOf(contains('riga 4'), contains('bianco a 0.40')),
          allOf(contains('riga 8'), contains('non si vede')),
          allOf(contains('riga 10'), contains('bianco a 0.30')),
        ],
      );
    });

    test('vale l\'opacità data per ultima, come per il colore', () {
      // Uno stile condiviso al 60 % riabbassato al 30: prima la guardia
      // teneva il 60, la prima che incontrava.
      expect(
        _words({
          'x.dart':
              'abstract final class Ink {\n'
              '  static final faint = Colors.white.withValues(alpha: 0.60);\n'
              '  static final dim = Colors.white.withValues(alpha: 0.30);\n'
              '}\n'
              "final a = Text('a', style: TextStyle(\n"
              '    color: Ink.faint.withValues(alpha: 0.30)));\n'
              "final b = Text('b', style: TextStyle(\n"
              '    color: Ink.dim.withValues(alpha: 0.92)));\n'
              "final c = Text('c', style: TextStyle(\n"
              '    color: Colors.white38.withOpacity(0.9)));\n',
        }),
        [allOf(contains('riga 5'), contains('bianco a 0.30'))],
      );
    });

    test('Color.lerp e alphaBlend verso un trasparente, un bianco spento o '
        'la notte: non si sa di che colore vengono', () {
      expect(
        _words({
          'x.dart':
              "final a = Text('a', style: TextStyle(\n"
              '    color: Color.lerp(Colors.white, Colors.transparent, 0.7)));\n'
              "final b = Text('b', style: TextStyle(color: Color.alphaBlend(\n"
              '    Colors.white.withValues(alpha: 0.3), HudTheme.panel)));\n'
              "final c = Text('c', style: TextStyle(\n"
              '    color: Color.lerp(Colors.white, HudTheme.background, t)));\n'
              // Fra due bianchi che si leggono, si legge; e il fondo di una
              // scheda non è parole.
              "final d = Text('d', style: TextStyle(\n"
              '    color: Color.lerp(Colors.white, Colors.white70, t)));\n'
              'final e = BoxDecoration(\n'
              '    color: Color.lerp(Colors.white, Colors.transparent, 0.7));\n',
        }),
        [
          allOf(contains('riga 1'), contains('non si vede')),
          allOf(contains('riga 3'), contains('non si vede')),
          allOf(contains('riga 5'), contains('non si vede')),
        ],
      );
    });
  });

  group('chiavi', () {
    test('una chiave senza «auto.»', () {
      expect(
        _keys({
          'x.dart':
              "final a = ValueKey('auto.row');\n"
              "final b = ValueKey('row');\n"
              "final c = Key('editor.save');\n"
              "final d = ValueKey<String>('auto.list');\n",
        }),
        [contains('riga 2'), contains('riga 3')],
      );
    });

    test('una chiave composta: si segue il pezzo in testa', () {
      const row =
          'class _Word extends StatelessWidget {\n'
          '  const _Word({required this.prefix});\n'
          '  final String prefix;\n'
          '  @override\n'
          "  Widget build(BuildContext context) => Text('x', key: ValueKey('\$prefix.word'));\n"
          '}\n'
          'Widget run(String id) {\n'
          "  final prefix = 'PREFIX.\$id';\n"
          '  return Column(children: [\n'
          '    _Word(prefix: prefix),\n'
          "    Text('y', key: ValueKey(prefix)),\n"
          "    Text('z', key: ValueKey('\${prefix}.time')),\n"
          '  ]);\n'
          '}\n';
      expect(_keys({'x.dart': row.replaceAll('PREFIX', 'auto.run')}), isEmpty);
      expect(_keys({'x.dart': row.replaceAll('PREFIX', 'run')}), hasLength(3));
    });

    test('una chiave che non si sa da dove viene', () {
      expect(
        _keys({
          'x.dart':
              'Widget f(Automation a) => Text(a.name, key: ValueKey(a.id));',
        }),
        hasLength(1),
      );
    });

    test('una ObjectKey o una GlobalObjectKey, anche col valore che non è '
        'una stringa', () {
      expect(
        _keys({
          'x.dart':
              "final a = SizedBox(key: ObjectKey('row'));\n"
              "final b = SizedBox(key: GlobalObjectKey('legend'));\n"
              "final c = SizedBox(key: ObjectKey('auto.row'));\n"
              'Widget d(Automation a) => SizedBox(key: ObjectKey(a));\n'
              "final e = GlobalKey(debugLabel: 'auto.page.models');\n",
        }),
        [contains('riga 1'), contains('riga 2'), contains('riga 4')],
      );
    });
  });

  test('il grafo: un import fuori dal disegno e un giro', () {
    final lib = _fake({
      'automation_ink.dart': '',
      'automation_list.dart': "import 'automation_row.dart';",
      'automation_row.dart': "import 'automation_editor.dart';",
      'automation_editor.dart': "import 'automation_templates_gallery.dart';",
      'automation_templates_gallery.dart':
          "import 'package:brainiac_plus/features/automation/widgets/automation_list.dart';",
      'screens/automation_main_screen.dart': '',
    });
    expect(
      _graphProblems(lib),
      unorderedEquals([
        'automation_editor.dart → automation_templates_gallery.dart: non è '
            'fra gli import del disegno',
        'automation_templates_gallery.dart → automation_list.dart: non è fra '
            'gli import del disegno',
        'giro fra automation_editor.dart, automation_list.dart, '
            'automation_row.dart, automation_templates_gallery.dart (per '
            'esempio automation_editor.dart → '
            'automation_templates_gallery.dart → automation_list.dart → '
            'automation_row.dart → automation_editor.dart); dentro il giro, '
            'almeno uno di questi import va tolto: automation_editor.dart → '
            'automation_templates_gallery.dart, automation_list.dart → '
            'automation_row.dart, automation_row.dart → '
            'automation_editor.dart, automation_templates_gallery.dart → '
            'automation_list.dart',
      ]),
    );
  });

  test('il grafo: un giro fatto di import ammessi resta un giro', () {
    // Un disegno che ammettesse feedback → storico e storico → feedback (il
    // primo elenco di questo file li ammetteva tutti e due): insieme fanno
    // un giro, e la guardia lo dice lo stesso.
    final lib = _fake({
      'automation_feedback.dart': "import 'automation_runs_sheet.dart';",
      'automation_runs_sheet.dart': "import 'automation_feedback.dart';",
    });
    const both = {
      'automation_feedback.dart': {'automation_runs_sheet.dart'},
      'automation_runs_sheet.dart': {'automation_feedback.dart'},
    };
    expect(_graphProblems(lib, allowed: both), [
      startsWith(
        'giro fra automation_feedback.dart, automation_runs_sheet.dart',
      ),
    ]);
  });

  test('il grafo: i toast non importano lo storico', () {
    // Lo importavano per il «Storico» del toast: storico → editor → toast →
    // storico era un giro. Ora lo storico arriva come parametro.
    final lib = _fake({
      'automation_feedback.dart': "import 'automation_runs_sheet.dart';",
      'automation_runs_sheet.dart': '',
    });
    expect(_graphProblems(lib), [
      'automation_feedback.dart → automation_runs_sheet.dart: non è fra gli '
          'import del disegno',
    ]);
  });

  test('il grafo: un giro che passa da un file di controllers/ che '
      'riesporta', () {
    // Prima il grafo guardava solo widgets/ e la pagina: l'import
    // dell'inchiostro verso il barile non c'era, e il giro nemmeno.
    final lib = _fake({
      'automation_ink.dart': "import '../controllers/barrel.dart';",
      'automation_row.dart': "import 'automation_ink.dart';",
      'controllers/barrel.dart': "export '../widgets/automation_row.dart';",
    });
    expect(
      _graphProblems(lib),
      unorderedEquals([
        'automation_ink.dart → automation_row.dart (attraverso '
            'controllers/barrel.dart): non è fra gli import del disegno',
        startsWith(
          'giro fra automation_ink.dart, automation_row.dart, '
          'controllers/barrel.dart (per esempio automation_ink.dart → '
          'controllers/barrel.dart → automation_row.dart → '
          'automation_ink.dart)',
        ),
      ]),
    );
  });

  test('il grafo: un barile fuori dall\'area, e un giro fra controller e '
      'servizi', () {
    final lib = _fake({
      'automation_ink.dart': "import 'package:brainiac_plus/core/barrel.dart';",
      'automation_row.dart': "import 'automation_ink.dart';",
      'lib/core/barrel.dart':
          "export '../features/automation/widgets/automation_row.dart';",
      'controllers/a.dart': "import '../services/b.dart';",
      'services/b.dart': "import '../controllers/a.dart';",
    });
    expect(
      _graphProblems(lib),
      unorderedEquals([
        'automation_ink.dart → automation_row.dart (attraverso '
            'lib/core/barrel.dart): non è fra gli import del disegno',
        startsWith('giro fra automation_ink.dart, automation_row.dart '),
        startsWith('giro fra controllers/a.dart, services/b.dart '),
      ]),
    );
  });

  test('il disegno degli import non fa giri da sé', () {
    // Un verso nuovo in _imports che chiude un giro si vede qui, prima
    // ancora che un file lo usi.
    final edges = {
      for (final MapEntry(:key, :value) in _imports.entries)
        key: value.toList()..sort(),
    };
    expect(_tangles(edges), isEmpty);
  });
}

// ─── Su Linux, il nome di ogni bersaglio ─────────────────────────────────

/// Impostazioni ferme: niente letto o scritto su disco.
class _NullStorage extends ExtendedSettingsStorage {
  @override
  Future<ExtendedAppSettings?> load() async => null;
  @override
  Future<void> save(ExtendedAppSettings settings) async {}
}

class _FixedSettings extends ExtendedSettingsController {
  _FixedSettings(ExtendedAppSettings initial) : super(_NullStorage()) {
    state = initial;
  }
}

/// Sotto lo storico e l'editor: la notte, e il controller vivo come nella
/// pagina, dove lo tiene la lista.
class _Host extends ConsumerWidget {
  const _Host();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(automationControllerProvider);
    return const Scaffold(
      backgroundColor: HudTheme.background,
      body: SizedBox.expand(),
    );
  }
}

final _onLinux = TargetPlatformVariant.only(TargetPlatform.linux);

/// Il tema dell'app com'è su Linux, per tutto il test: la densità compatta,
/// niente spazio per il dito. Le superfici dell'area se lo rimettono intorno
/// (`Theme(data: AppTheme.darkTheme)`), e un tema nato su Android in un test
/// di prima, lì dentro, era Android.
void _appThemeOnLinux() {
  final dark = AppTheme.darkTheme;
  final light = AppTheme.lightTheme;
  // Già su Linux (nato lì, o rimesso da un disegno di prima del test).
  if (dark.platform == TargetPlatform.linux &&
      light.platform == TargetPlatform.linux) {
    return;
  }
  ThemeData linux(ThemeData theme) => theme.copyWith(
    platform: TargetPlatform.linux,
    visualDensity: VisualDensity.compact,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
  AppTheme.darkTheme = linux(dark);
  AppTheme.lightTheme = linux(light);
  addTearDown(() {
    AppTheme.darkTheme = dark;
    AppTheme.lightTheme = light;
  });
}

/// [home] sul banco, su Linux, col movimento ridotto: gli spinner si
/// fermano sull'anello, e `pumpAndSettle` arriva in fondo.
Future<void> _pumpOnLinux(
  WidgetTester tester,
  AutomationTestBench bench,
  Widget home, {
  Size size = const Size(1100, 900),
  AutomationGate gate = AutomationGate.open,
  ExtendedAppSettings settings = const ExtendedAppSettings(),
  List<WorkspaceProject> projects = const [],
  List<Override> extra = const [],
}) async {
  _appThemeOnLinux();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    bench.scope(
      gate: gate,
      projects: projects,
      extra: [
        extendedSettingsProvider.overrideWith(
          (ref) => _FixedSettings(settings),
        ),
        ...extra,
      ],
      child: MaterialApp(
        theme: AppTheme.darkTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// Ogni bersaglio di quello che si vede adesso ha un nome che Orca sente
/// ([linuxNamedTargetGuideline]); [where] dice quale schermata, [known] le
/// eccezioni che si sanno, fuori dall'area.
Future<void> _expectNamed(
  WidgetTester tester,
  String where, {
  Map<String, String> known = const {},
}) => expectLater(
  tester,
  meetsGuideline(LinuxNamedTargetGuideline(knownOutside: known)),
  reason: where,
);

/// La barra in cima alla pagina viene da fuori dall'area (`SettingsTopBar`
/// delle Impostazioni, che la pagina mette come la sua): i suoi due
/// pulsanti a icona hanno il nome solo nel suggerimento, e Orca su Linux
/// dice «pulsante» e basta (a11y-12 della revisione, fuori dall'area: va
/// nell'etichetta dell'icona, col suggerimento fuori dalla semantica, come
/// le ✕ dell'area). Si sa, e qui non fa fallire; quando li sistemano, la
/// prova della pagina lo dice, e l'eccezione si toglie.
const _topBarUnnamed = {
  'Apri il menu': 'lib/core/widgets/sidebar_button.dart, SidebarButton',
  'Torna alla plancia (Esc)':
      'lib/features/settings/screens/modern_settings_screen.dart, '
      'SettingsTopBar',
};

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pumpAndSettle();
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

BackgroundTask _task(String id, TaskStatus status) => BackgroundTask(
  id: id,
  prompt: 'guarda i progetti',
  projectPath: null,
  planMode: false,
  status: status,
  createdAt: AutomationTestBench.now,
  startedAt: status == TaskStatus.queued ? null : AutomationTestBench.now,
);

/// La spazzata dei nomi: ogni schermata dell'area su Linux, coi suoi stati,
/// i menu e le domande aperti. `labeledTapTargetGuideline` di
/// flutter_test accetta un suggerimento come nome, che ad ATK non arriva:
/// qui no ([linuxNamedTargetGuideline]). L'area oggi è pulita; la spazzata
/// c'è perché il prossimo pulsante a icona col nome solo nel suggerimento
/// non passi.
void _namedTargets() {
  late AutomationTestBench bench;
  setUp(() async => bench = await AutomationTestBench.open());
  tearDown(() => bench.close());

  testWidgets(
    'l\'editor: nuovo, col menu «Su quale progetto», con un errore, con la '
    'domanda prima di scartare, e una modifica',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final saved = automation('a1', name: 'Controllo mattutino');
      await bench.seed([saved]);
      await _pumpOnLinux(
        tester,
        bench,
        const _Host(),
        size: const Size(1280, 900),
        projects: const [
          WorkspaceProject(
            name: 'rete7',
            path: '/home/test/sviluppo/rete7',
            hasLib: true,
          ),
        ],
      );
      Future<void> open({Automation? original}) async {
        final host = tester.element(find.byType(_Host));
        unawaited(
          ProviderScope.containerOf(
            host,
          ).read(automationEditorOpenerProvider).open(host, original: original),
        );
        await tester.pumpAndSettle();
      }

      await open();
      expect(_key('auto.editor.save'), findsOneWidget);
      await _expectNamed(tester, 'l\'editor nuovo');

      await _tapKey(tester, 'auto.editor.project');
      expect(find.text('rete7'), findsWidgets);
      await _expectNamed(tester, 'il menu «Su quale progetto»');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await tester.enterText(
        find
            .descendant(
              of: _key('auto.editor.instruction'),
              matching: find.byType(TextField),
              matchRoot: true,
            )
            .first,
        'guarda i progetti',
      );
      await _tapKey(tester, 'auto.editor.schedule.custom');
      await tester.enterText(
        find
            .descendant(
              of: _key('auto.editor.schedule.text'),
              matching: find.byType(TextField),
              matchRoot: true,
            )
            .first,
        'quando mi va',
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(AppIcons.xCircle), findsWidgets);
      await _expectNamed(tester, 'l\'editor con un errore in «Quando»');

      await _tapKey(tester, 'auto.editor.close');
      expect(_key('auto.editor.discard'), findsOneWidget);
      await _expectNamed(tester, 'la domanda «Scartare le modifiche?»');
      await _tapKey(tester, 'auto.editor.discard.confirm');
      expect(_key('auto.editor.save'), findsNothing);

      await open(original: saved);
      expect(_key('auto.editor.save'), findsOneWidget);
      await _expectNamed(tester, 'la modifica di «Controllo mattutino»');
      semantics.dispose();
    },
    variant: _onLinux,
  );

  // Ogni stato della piastrella: pianificata, in coda, in corso, a mano, in
  // pausa, i difetti (l'istruzione, «Quando»), fallita, fallita da fuori,
  // bloccata; e, a pianificazioni spente, ferma.
  for (final (label, gate, tiles) in [
    (
      'a cancello aperto',
      AutomationGate.open,
      const [
        'scheduled',
        'queued',
        'working',
        'manual',
        'paused',
        'defect',
        'failed',
        'external',
        'blocked',
      ],
    ),
    (
      'a pianificazioni spente',
      const AutomationGate(
        featureEnabled: true,
        autonomyAllows: true,
        switchOn: false,
      ),
      const ['stopped'],
    ),
  ]) {
    testWidgets(
      'la lista $label, con ogni stato di riga, il menu ⋯ e la domanda '
      'prima di eliminare',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await bench.seed(
          [
            automation('a1', name: 'Controllo mattutino'),
            automation('q1', name: 'In coda'),
            automation('r1', name: 'Al lavoro'),
            automation('m1', name: 'A mano', cron: null),
            automation('p1', name: 'In pausa', active: false),
            automation('d1', name: 'Senza istruzione', prompt: null),
            automation('x1', name: 'Quando mi va', cron: 'quando mi va'),
            automation('f1', name: 'Fallita'),
            automation('e1', name: 'Motore giù'),
            automation('b1', name: 'Bloccata'),
          ],
          logs: [
            runLog('a1', taskId: 'bgtask:1'),
            runLog('q1', taskId: 'bgtask:2'),
            runLog('r1', taskId: 'bgtask:3'),
            runLog('f1', error: 'Il disco /mnt/backup non risponde'),
            runLog('e1', error: 'Connection refused (127.0.0.1:8081)'),
            runLog(
              'b1',
              error: 'Bloccata dal controllo di sicurezza: rm -rf build/',
            ),
          ],
        );
        await _pumpOnLinux(
          tester,
          bench,
          const Scaffold(
            backgroundColor: HudTheme.background,
            body: SingleChildScrollView(child: AutomationList()),
          ),
          size: const Size(1100, 2400),
          gate: gate,
        );
        bench.queue.put([
          _task('bgtask:1', TaskStatus.completed),
          _task('bgtask:2', TaskStatus.queued),
          _task('bgtask:3', TaskStatus.running),
        ]);
        await tester.pumpAndSettle();
        for (final tile in tiles) {
          expect(_key('auto.row.tile.$tile'), findsWidgets, reason: tile);
        }
        await _expectNamed(tester, 'la lista $label');

        for (final id in ['a1', 'p1', 'm1']) {
          await _tapKey(tester, 'auto.row.$id.menu');
          expect(_key('auto.row.menu.delete'), findsOneWidget);
          await _expectNamed(tester, 'il menu ⋯ di $id, $label');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
        }

        await _tapKey(tester, 'auto.row.a1.menu');
        await _tapKey(tester, 'auto.row.menu.delete');
        expect(_key('auto.delete.dialog'), findsOneWidget);
        await _expectNamed(tester, 'la domanda «Eliminare…?», $label');
        await _tapKey(tester, 'auto.delete.cancel');
        expect(_key('auto.delete.dialog'), findsNothing);
        semantics.dispose();
      },
      variant: _onLinux,
    );
  }

  testWidgets('la lista che non si legge, coi dettagli tecnici aperti', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await bench.db.close();
    await _pumpOnLinux(
      tester,
      bench,
      const Scaffold(
        backgroundColor: HudTheme.background,
        body: SingleChildScrollView(child: AutomationList()),
      ),
    );
    expect(_key('auto.list.error'), findsOneWidget);
    await _expectNamed(tester, 'la lista che non si legge');
    await _tapKey(tester, 'auto.list.error.details');
    await _expectNamed(tester, 'la lista che non si legge, coi dettagli');
    semantics.dispose();
  }, variant: _onLinux);

  testWidgets(
    'lo storico: un esito per ogni glifo, e vuoto con e senza istruzione',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final busy = automation('a1', name: 'Controllo mattutino');
      final quiet = automation('a2', name: 'Mai partita');
      final empty = automation('a3', name: 'Senza istruzione', prompt: null);
      await bench.seed(
        [busy, quiet, empty],
        logs: [
          for (final (hour, task) in [
            (1, 'bgtask:1'),
            (2, 'bgtask:2'),
            (3, 'bgtask:3'),
            (4, 'bgtask:4'),
            (5, 'bgtask:5'),
            (6, 'bgtask:6'),
            (7, 'bgtask:7'),
          ])
            runLog('a1', hour: hour, taskId: task),
          runLog('a1', hour: 8, error: 'Il disco /mnt/backup non risponde'),
          runLog('a1', hour: 9, error: 'Connection refused (127.0.0.1:8081)'),
          runLog(
            'a1',
            hour: 10,
            error: 'Bloccata dal controllo di sicurezza: rm -rf build/',
          ),
          // Né la coda né la memoria la tengono: affidata all'agente.
          runLog('a1', hour: 11, taskId: 'bgtask:8'),
        ],
      );
      await _pumpOnLinux(
        tester,
        bench,
        const _Host(),
        size: const Size(1100, 2400),
        // Nella stessa sessione: la coda sa riprendere chi chiede, e
        // «Rispondi» c'è.
        extra: [
          automationTaskResumableProvider.overrideWith((ref, id) => true),
        ],
      );
      final host = tester.element(find.byType(_Host));
      ProviderScope.containerOf(host).read(knowledgeGraphProvider);
      bench.memory.remember('bgtask:7', const {
        'outcome': 'completed',
        'durationMs': '94000',
        'summary': 'Tutti i progetti sono verdi.',
        'verdict': 'passed',
        'stopCode': 'done',
      });
      ProviderScope.containerOf(host).read(backgroundAgentQueueProvider);
      bench.queue.put([
        _task('bgtask:1', TaskStatus.completed),
        _task('bgtask:2', TaskStatus.needsInput),
        _task('bgtask:3', TaskStatus.cancelled),
        _task('bgtask:4', TaskStatus.interrupted),
        _task('bgtask:5', TaskStatus.queued),
        _task('bgtask:6', TaskStatus.running),
      ]);
      await tester.pumpAndSettle();

      Future<void> history(
        Automation a,
        String where, {
        List<IconData> glyphs = const [],
      }) async {
        unawaited(showAutomationHistory(host, a, byKeyboard: false));
        await tester.pumpAndSettle();
        expect(_key('auto.history.close'), findsOneWidget);
        for (final glyph in glyphs) {
          expect(find.byIcon(glyph), findsWidgets, reason: '$glyph');
        }
        await _expectNamed(tester, where);
        await _tapKey(tester, 'auto.history.close');
        expect(_key('auto.history.close'), findsNothing);
      }

      // Completata, «Serve te», annullata, interrotta e fallita da fuori,
      // in coda e in corso, fallita, bloccata, affidata all'agente.
      await history(
        busy,
        'lo storico con le esecuzioni',
        glyphs: const [
          AppIcons.check,
          AppIcons.hand,
          AppIcons.circleStop,
          AppIcons.unplug,
          AppIcons.hourglass,
          AppIcons.close,
          AppIcons.triangleAlert,
          AppIcons.send,
        ],
      );
      await history(quiet, 'lo storico vuoto');
      await history(empty, 'lo storico vuoto, senza istruzione');
      semantics.dispose();
    },
    variant: _onLinux,
  );

  // La pagina intera: l'intestazione, la lista, i modelli; e il banner coi
  // due blocchi, le scelte dell'autonomia e «Riaccendile».
  for (final (label, gate, settings, sign) in [
    (
      'con una settimana di automazioni',
      AutomationGate.open,
      const ExtendedAppSettings(),
      'auto.page.new',
    ),
    (
      'coi due blocchi del banner',
      const AutomationGate(
        featureEnabled: true,
        autonomyAllows: false,
        switchOn: false,
      ),
      const ExtendedAppSettings(
        autonomyLevel: AutonomyLevel.onDemand,
        automationEnabled: false,
      ),
      'auto.banner.switch.on',
    ),
  ]) {
    testWidgets('la pagina $label', (tester) async {
      final semantics = tester.ensureSemantics();
      await bench.seed(
        [
          automation('a1', name: 'Controllo mattutino'),
          automation('a2', name: 'Guardia del disco', cron: '0 20 * * *'),
          automation('a3', name: 'Prova a mano', cron: null),
          automation('a4', name: 'Dipendenze', active: false),
          automation('a5', name: 'Senza istruzione', prompt: null),
        ],
        logs: [runLog('a2', error: 'Non è partita.')],
      );
      await _pumpOnLinux(
        tester,
        bench,
        const AutomationMainScreen(),
        size: const Size(1440, 3200),
        gate: gate,
        settings: settings,
      );
      expect(_key(sign), findsOneWidget);
      expect(find.text('Parti da un modello'), findsWidgets);
      await _expectNamed(tester, 'la pagina $label', known: _topBarUnnamed);
      // L'eccezione serve ancora: senza, la barra di fuori non passa.
      final plain = await linuxNamedTargetGuideline.evaluate(tester);
      for (final MapEntry(key: tip, value: where) in _topBarUnnamed.entries) {
        expect(
          plain.reason ?? '',
          contains('«$tip»'),
          reason:
              '«$tip» ($where) ha un nome su Linux: toglilo da '
              '_topBarUnnamed.',
        );
      }
      semantics.dispose();
    }, variant: _onLinux);
  }
}
