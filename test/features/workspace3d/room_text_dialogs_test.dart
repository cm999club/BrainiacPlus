// I dialoghi a testo e le scelte semplici della stanza (piano 2026-11-13,
// task 4): «Rinomina…» e i salvataggi in «Il mio catalogo» con l'errore nel
// dialogo, «Scritta…», gli «Avvisi» copiabili, i selettori dei progetti e
// delle postazioni, e niente `$e` grezzi nelle parole per la persona.
import 'dart:async';
import 'dart:io';

import 'package:brainiac_plus/features/ai_assistant/controllers/project_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/models/agent_ref.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent.dart';
import 'package:brainiac_plus/features/ai_assistant/models/project_agent_listing.dart';
import 'package:brainiac_plus/features/dashboard/controllers/projects_provider.dart';
import 'package:brainiac_plus/features/dashboard/services/workspace_scanner.dart';
import 'package:brainiac_plus/features/workspace3d/guide/room_guide.dart';
import 'package:brainiac_plus/features/workspace3d/math/vec3.dart';
import 'package:brainiac_plus/features/workspace3d/scene/components.dart';
import 'package:brainiac_plus/features/workspace3d/scene/entity.dart';
import 'package:brainiac_plus/features/workspace3d/widgets/room_panels.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/find_tooltip.dart';

const _rete7 = '/home/me/ws/rete7';
const _broken = '/home/me/ws/rotto';

const _gameplay = ProjectAgent(
  id: 'gameplay',
  name: 'Gameplay',
  role: 'Scrive le regole del gioco',
);

/// Quello che il dialogo ha restituito, e quante volte si è chiuso.
class _Outcome {
  Object? result;
  int closed = 0;
}

void main() {
  const panel = ValueKey('workspace3d.panel');

  late List<String> heard;

  setUp(() => heard = []);

  void listen(WidgetTester tester) {
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        final m = message! as Map;
        if (m['type'] == 'announce') {
          heard.add((m['data'] as Map)['message'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );
  }

  /// Una pagina con «Apri», che apre il dialogo di [open].
  Future<_Outcome> host(
    WidgetTester tester,
    Future<Object?> Function(BuildContext context) open, {
    Size size = const Size(1000, 700),
    List<Override> overrides = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    listen(tester);
    final out = _Outcome();
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  key: const ValueKey('open'),
                  onPressed: () async {
                    out.result = await open(context);
                    out.closed++;
                  },
                  child: const Text('Apri'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open')));
    await tester.pumpAndSettle();
    return out;
  }

  ButtonStyleButton button(WidgetTester tester, String key) =>
      tester.widget<ButtonStyleButton>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );

  /// Vero se il focus è su [key] o dentro di lui.
  bool focusedIn(WidgetTester tester, Key key) {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    final target = tester.element(find.byKey(key));
    if (ctx == target) return true;
    var inside = false;
    ctx.visitAncestorElements((e) {
      if (e == target) {
        inside = true;
        return false;
      }
      return true;
    });
    return inside;
  }

  /// Il titolo del dialogo (17 px, nella testata).
  String title(WidgetTester tester) => tester
      .widgetList<Text>(
        find.descendant(of: find.byKey(panel), matching: find.byType(Text)),
      )
      .firstWhere((t) => t.style?.fontSize == 17)
      .data!;

  Future<void> esc(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  }

  /// Ogni testo che si vede, per cercarci parole che non devono esserci.
  String visibleText(WidgetTester tester) => [
    for (final t in tester.widgetList<Text>(find.byType(Text)))
      t.data ?? t.textSpan?.toPlainText() ?? '',
  ].join('\n');

  group('Rinomina e i salvataggi', () {
    const field = ValueKey('workspace3d.rename.field');

    testWidgets('col nome di oggi vuoto il titolo è «Rinomina»', (
      tester,
    ) async {
      await host(tester, (c) => showRenameDialog(c, current: ''));
      expect(title(tester), 'Rinomina');
    });

    testWidgets('nome invariato: la primaria è spenta col perché, Invio non '
        'chiude; l\'aiuto è corto e il contatore si vede solo oltre 60', (
      tester,
    ) async {
      final out = await host(
        tester,
        (c) => showRenameDialog(c, current: 'Cubo'),
      );
      expect(title(tester), 'Rinomina «Cubo»');
      expect(button(tester, 'workspace3d.rename.apply').onPressed, isNull);
      expect(findTooltip('È già il suo nome'), findsOneWidget);
      expect(find.text('Il nome nell\'Elenco e nella barra.'), findsOneWidget);
      expect(find.text('4/80'), findsNothing);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(out.closed, 0);
      expect(find.byKey(panel), findsOneWidget);

      await tester.enterText(find.byKey(field), 'x' * 61);
      await tester.pump();
      expect(find.text('61/80'), findsOneWidget);
      expect(button(tester, 'workspace3d.rename.apply').onPressed, isNotNull);
    });

    testWidgets('«Annulla» chiude senza domanda; Esc a testo cambiato chiede', (
      tester,
    ) async {
      final out = await host(
        tester,
        (c) => showRenameDialog(c, current: 'Cubo'),
      );
      await tester.enterText(find.byKey(field), 'Libreria');
      await tester.pump();
      await esc(tester);
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(panel), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('workspace3d.rename.cancel')));
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsNothing);
      expect(out.closed, 1);
      expect(out.result, isNull);
    });

    testWidgets('un controllo che rifiuta: l\'errore sta nel dialogo, il '
        'testo resta; accettato, chiude col nome', (tester) async {
      final asked = <String>[];
      var refuse = true;
      final out = await host(
        tester,
        (c) => showRenameDialog(
          c,
          current: 'Cubo',
          title: 'Salva «Cubo» in $kMyCatalog',
          action: 'Salva',
          allowSame: true,
          check: (name) async {
            asked.add(name);
            return refuse ? '$kMyCatalog è pieno (64): togline uno.' : null;
          },
        ),
      );
      // Salvare col nome proposto si può.
      expect(button(tester, 'workspace3d.rename.apply').onPressed, isNotNull);
      await tester.enterText(find.byKey(field), 'Libreria viola');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('workspace3d.rename.apply')));
      await tester.pumpAndSettle();

      expect(asked, ['Libreria viola']);
      expect(out.closed, 0);
      expect(
        find.text('«Il mio catalogo» è pieno (64): togline uno.'),
        findsOneWidget,
      );
      expect(
        tester.widget<TextField>(find.byKey(field)).controller!.text,
        'Libreria viola',
      );
      expect(heard, contains('«Il mio catalogo» è pieno (64): togline uno.'));

      refuse = false;
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(out.closed, 1);
      expect(out.result, 'Libreria viola');
    });

    testWidgets('mentre il nome si salva Esc non chiude e non chiede; finito, '
        'chiude il suo dialogo col nome, senza errori', (tester) async {
      final gate = Completer<String?>();
      final out = await host(
        tester,
        (c) => showRenameDialog(c, current: 'Cubo', check: (_) => gate.future),
      );
      await tester.enterText(find.byKey(field), 'Libri');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await esc(tester);
      expect(find.text('Scartare le modifiche?'), findsNothing);
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.text('Scartare le modifiche?'), findsNothing);
      expect(find.byKey(panel), findsOneWidget);

      gate.complete(null);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(out.closed, 1);
      expect(out.result, 'Libri');
      expect(find.byKey(panel), findsNothing);
    });

    testWidgets('salvare col nome proposto: Esc a metà non fa finire il '
        'salvataggio in silenzio', (tester) async {
      final gate = Completer<String?>();
      var saved = false;
      final out = await host(
        tester,
        (c) => showRenameDialog(
          c,
          current: 'Cubo',
          action: 'Salva',
          allowSame: true,
          check: (_) async {
            final why = await gate.future;
            saved = why == null;
            return why;
          },
        ),
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await esc(tester);
      expect(out.closed, 0);
      gate.complete(null);
      await tester.pumpAndSettle();
      expect(saved, isTrue);
      expect(out.result, 'Cubo');
    });

    testWidgets('un controllo che si rompe non blocca il dialogo', (
      tester,
    ) async {
      final out = await host(
        tester,
        (c) => showRenameDialog(
          c,
          current: 'Cubo',
          check: (_) async => throw const FileSystemException('disco pieno'),
        ),
      );
      await tester.enterText(find.byKey(field), 'Libri');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.textContaining('Non è andata'), findsOneWidget);
      await esc(tester);
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      expect(out.closed, 0);
    });

    test('«Salva come arredo»: il nome della prima forma se la persona l\'ha '
        'chiamata, se no «Arredo di N forme»', () {
      SceneEntity shape(String id, String name, ShapeKind k) => SceneEntity(
        id: id,
        name: name,
        components: [
          const Placement(pos: Vec3(0, 0.25, 0)),
          Shape(shape: k, size: const Vec3(0.5, 0.5, 0.5)),
        ],
      );
      expect(
        furnitureNameProposal([
          shape('cubo', 'Cubo', ShapeKind.box),
          shape('cubo-2', 'Cubo 2', ShapeKind.box),
          shape('sfera', 'Sfera', ShapeKind.sphere),
        ]),
        'Arredo di 3 forme',
      );
      expect(
        furnitureNameProposal([
          shape('cubo', 'Libro rosso', ShapeKind.box),
          shape('sfera', 'Sfera', ShapeKind.sphere),
        ]),
        'Libro rosso',
      );
      // Il nome di un'altra forma l'ha scelto la persona.
      expect(
        furnitureNameProposal([
          shape('cubo', 'Sfera 3', ShapeKind.box),
          shape('anello', 'Anello', ShapeKind.torus),
        ]),
        'Sfera 3',
      );
    });
  });

  group('Scritta', () {
    testWidgets('titolo, Togli a sinistra in rosso, ordine del Tab campo → '
        'Togli → Annulla → Scrivi → ✕; Esc a testo cambiato chiede', (
      tester,
    ) async {
      final out = await host(
        tester,
        (c) => showLabelEditor(c, name: 'Cubo', current: 'Libri'),
      );
      expect(title(tester), 'Scritta di «Cubo»');
      expect(
        focusedIn(tester, const ValueKey('workspace3d.labeleditor.field')),
        isTrue,
      );
      // Uguale a quella di oggi: niente da scrivere.
      expect(button(tester, 'workspace3d.labeleditor.apply').onPressed, isNull);
      final remove = button(tester, 'workspace3d.labeleditor.remove');
      expect(remove, isA<TextButton>());
      final apply = tester.getRect(
        find.byKey(const ValueKey('workspace3d.labeleditor.apply')),
      );
      expect(
        tester
            .getRect(
              find.byKey(const ValueKey('workspace3d.labeleditor.remove')),
            )
            .left,
        lessThan(apply.left),
      );

      await tester.enterText(
        find.byKey(const ValueKey('workspace3d.labeleditor.field')),
        'Da leggere',
      );
      await tester.pump();
      for (final key in [
        'workspace3d.labeleditor.remove',
        'workspace3d.labeleditor.cancel',
        'workspace3d.labeleditor.apply',
        'workspace3d.panel.close',
      ]) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(focusedIn(tester, ValueKey(key)), isTrue, reason: key);
      }

      await esc(tester);
      expect(find.text('Scartare le modifiche?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('discard-confirm')));
      await tester.pumpAndSettle();
      expect(out.closed, 1);
      expect(out.result, isNull);
    });
  });

  group('Avvisi', () {
    const notices = [
      'Il file del modello «Vaso» è cambiato o è rovinato: l\'ho lasciato '
          'fuori. Reimportalo dal Catalogo.',
      'La cronologia delle modifiche non si scrive: il disco è pieno.',
    ];

    testWidgets('si dicono all\'apertura, si selezionano, e «Copia gli '
        'avvisi» li mette negli appunti, uno per riga', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await host(tester, (c) => showRoomNotices(c, notices: notices));
      expect(heard, ['2 avvisi: ${notices.first}']);
      expect(find.byType(SelectableText), findsNWidgets(2));

      await tester.tap(find.byKey(const ValueKey('workspace3d.notices.copy')));
      await tester.pumpAndSettle();
      expect(copied, notices.join('\n'));
      expect(heard.last, 'Avvisi copiati.');
      expect(find.text('Copiati'), findsOneWidget);
    });

    testWidgets('vuoto: lo dice, e non c\'è niente da copiare', (tester) async {
      await host(tester, (c) => showRoomNotices(c, notices: const []));
      expect(
        find.text('Nessun avviso: la stanza si legge e si salva.'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workspace3d.notices.copy')),
        findsNothing,
      );
      expect(heard, ['Nessun avviso.']);
    });

    test('le parole per la persona non dicono «impronta», «byte», «sha256» '
        'né un errore grezzo', () {
      final forbidden = RegExp(
        r'\bimpronta\b|\bbyte\b|sha256|Exception',
        caseSensitive: false,
      );
      expect(modelUnreadableNotice('Vaso'), isNot(matches(forbidden)));
      expect(
        modelUnreadableNotice('Vaso'),
        'Il file del modello «Vaso» è cambiato o è rovinato: l\'ho lasciato '
        'fuori. Reimportalo dal Catalogo.',
      );
      expect(
        problemWords(const FileSystemException('x', '/a', OSError('', 28))),
        'il disco è pieno',
      );
      expect(problemWords(StateError('boom')), isNot(matches(forbidden)));

      // Le stringhe dei file che parlano alla persona: niente parole
      // tecniche e niente `$e` interpolati.
      final literal = RegExp(r"'(?:[^'\\\n]|\\.)*'");
      final rawError = RegExp(r'\$e\b|\$\{e\}|\$err\b|\$\{err\}');
      for (final path in [
        'lib/features/workspace3d/widgets/room_panels.dart',
        'lib/features/workspace3d/screens/workspace3d_screen.dart',
        'lib/features/workspace3d/providers/workspace_scene_provider.dart',
        'lib/features/workspace3d/providers/personal_catalog_provider.dart',
        'lib/features/workspace3d/data/share_file.dart',
        'lib/features/workspace3d/scene/validator.dart',
        'lib/features/workspace3d/guide/room_guide.dart',
      ]) {
        final source = File(path)
            .readAsLinesSync()
            .where((l) => !l.trimLeft().startsWith('//'))
            .join('\n');
        for (final m in literal.allMatches(source)) {
          final s = m[0]!;
          // Le chiavi del JSON («'sha256'») non sono parole per la persona.
          if (!s.contains(' ')) continue;
          expect(s, isNot(matches(forbidden)), reason: '$path: $s');
          expect(s, isNot(matches(rawError)), reason: '$path: $s');
        }
      }
    });
  });

  group('Selettore dei progetti', () {
    List<Override> projects(
      List<WorkspaceProject> list, {
      Object? fails,
      void Function()? onRead,
    }) => [
      workspaceProjectsProvider.overrideWith((ref) async {
        onRead?.call();
        if (fails != null) throw fails;
        return list;
      }),
      projectAgentsProvider.overrideWith((ref, path) async {
        if (path == _broken) {
          throw const FileSystemException(
            'Directory listing failed',
            '$_broken/.brainiac/agents',
            OSError('Permission denied', 13),
          );
        }
        return ProjectAgentListing(projectExists: path == _rete7);
      }),
    ];

    testWidgets('titolo, nota, la cartella madre come sottotitolo, focus sul '
        'primo progetto; uno illeggibile è spento col perché', (tester) async {
      final out = await host(
        tester,
        showProjectPicker,
        overrides: projects(const [
          WorkspaceProject(name: 'rete7', path: _rete7, hasLib: true),
          WorkspaceProject(name: 'rotto', path: _broken, hasLib: true),
          WorkspaceProject(name: 'sparito', path: '/home/me/x', hasLib: true),
        ]),
      );
      expect(title(tester), 'Disponi l\'ufficio');
      expect(
        find.text(
          'Scegli il progetto: prima vedi le postazioni in trasparenza, poi '
          'confermi.',
        ),
        findsOneWidget,
      );
      expect(
        focusedIn(
          tester,
          const ValueKey('workspace3d.arrange.project.$_rete7'),
        ),
        isTrue,
      );
      final broken = tester.widget<ListTile>(
        find.byKey(const ValueKey('workspace3d.arrange.project.$_broken')),
      );
      expect(broken.enabled, isFalse);
      expect(
        find.text(
          'Non riesco a leggere i sottoagenti di «rotto»: non hai il permesso.',
        ),
        findsOneWidget,
      );
      final gone = tester.widget<ListTile>(
        find.byKey(const ValueKey('workspace3d.arrange.project./home/me/x')),
      );
      expect(gone.enabled, isFalse);
      expect(find.text('La cartella del progetto non c\'è più.'), findsOne);
      expect(visibleText(tester), isNot(contains('Exception')));

      await tester.tap(
        find.byKey(const ValueKey('workspace3d.arrange.project.$_rete7')),
      );
      await tester.pumpAndSettle();
      expect(out.result, (name: 'rete7', path: _rete7));
    });

    test('il sottotitolo: la cartella madre con ~/, niente se direbbe il '
        'nome', () {
      expect(
        projectFolderWords('/home/me/ws/rete7', 'rete7', home: '/home/me'),
        '~/ws',
      );
      expect(
        projectFolderWords('/srv/rete7', 'rete7', home: '/home/me'),
        '/srv',
      );
      // Una cartella dentro una cartella con lo stesso nome: la madre
      // direbbe solo il nome di nuovo.
      expect(
        projectFolderWords('/home/me/ws/ws', 'ws', home: '/home/me'),
        isNull,
      );
      expect(
        projectFolderWords('/home/me/rete7', 'rete7', home: '/home/me'),
        '~',
      );
      expect(projectFolderWords('/x/rete7/rete7', 'rete7', home: '/h'), isNull);
    });

    testWidgets('l\'elenco che non si legge: una frase e «Riprova», niente '
        'errore grezzo', (tester) async {
      var reads = 0;
      await host(
        tester,
        showProjectPicker,
        overrides: projects(
          const [],
          fails: const FileSystemException(
            'Directory listing failed',
            '/home/me/ws',
            OSError('No such file or directory', 2),
          ),
          onRead: () => reads++,
        ),
      );
      expect(
        find.text(
          'Non riesco a elencare i progetti: la sua cartella non c\'è più.',
        ),
        findsOneWidget,
      );
      expect(visibleText(tester), isNot(contains('Exception')));
      expect(reads, 1);
      await tester.tap(
        find.byKey(const ValueKey('workspace3d.projects.retry')),
      );
      await tester.pumpAndSettle();
      expect(reads, 2);
    });
  });

  group('Selettore delle postazioni', () {
    List<Override> one({bool subagentsFail = false}) => [
      workspaceProjectsProvider.overrideWith(
        (ref) async => const [
          WorkspaceProject(name: 'rete7', path: _rete7, hasLib: true),
        ],
      ),
      projectAgentsProvider.overrideWith((ref, path) async {
        if (subagentsFail) {
          throw const FileSystemException(
            'Directory listing failed',
            '$_rete7/.brainiac/agents',
            OSError('Permission denied', 13),
          );
        }
        return ProjectAgentListing(projectExists: true, agents: [_gameplay]);
      }),
    ];

    testWidgets('un progetto solo è aperto da sé, il focus è sul primo agente '
        'libero, «Rileggi» è un pulsante in basso a sinistra', (tester) async {
      const generalist = AgentRef(
        kind: AgentRefKind.generalist,
        projectPath: _rete7,
      );
      await host(
        tester,
        (c) => showStationPicker(
          c,
          title: 'Nuova postazione',
          note: 'Un agente per scrivania.',
          placed: {generalist},
        ),
        overrides: one(),
      );
      expect(title(tester), 'Nuova postazione');
      expect(find.text('Un agente per scrivania.'), findsOneWidget);
      expect(find.text('Apri per scegliere un agente'), findsNothing);
      // Senza tocchi: le righe del progetto si vedono.
      expect(find.text('Gameplay'), findsOneWidget);
      expect(
        focusedIn(
          tester,
          const ValueKey('workspace3d.station.project:gameplay@$_rete7'),
        ),
        isTrue,
      );
      final reload = button(tester, 'workspace3d.stations.reload');
      expect(reload, isA<TextButton>());
      // In basso: nella riga delle azioni, sotto le righe.
      expect(
        tester
            .getRect(find.byKey(const ValueKey('workspace3d.stations.reload')))
            .top,
        greaterThan(tester.getRect(find.text('Gameplay')).bottom),
      );
    });

    testWidgets('i sottoagenti che non si leggono: una frase e «Riprova», '
        'niente errore grezzo', (tester) async {
      await host(
        tester,
        (c) =>
            showStationPicker(c, title: 'Nuova postazione', placed: const {}),
        overrides: one(subagentsFail: true),
      );
      expect(
        find.text(
          'Non riesco a leggere i sottoagenti di «rete7»: non hai il '
          'permesso.',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workspace3d.stations.retry.$_rete7')),
        findsOneWidget,
      );
      expect(visibleText(tester), isNot(contains('Exception')));
    });
  });
}
