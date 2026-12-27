import 'dart:io';

import 'package:brainiac_plus/core/webview/embedded_web_view.dart';
import 'package:brainiac_plus/features/dashboard/board/board_layout.dart';
import 'package:brainiac_plus/features/dashboard/board/tile_registry.dart';
import 'package:brainiac_plus/features/dashboard/custom_panels/create_panel_dialog.dart';
import 'package:brainiac_plus/features/dashboard/custom_panels/custom_panel_view.dart';
import 'package:brainiac_plus/features/dashboard/layout/custom_panels.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class _FakeView implements EmbeddedWebView {
  final pages = <String>[];

  @override
  Widget get view => const SizedBox(key: ValueKey('fake.view'));

  @override
  Future<void> open(
    Uri url, {
    required bool Function(String url) allows,
    required void Function(String url) onLoaded,
    required void Function(String reason) onError,
  }) async {}

  @override
  Future<void> openHtml(
    String html, {
    required void Function(String reason) onError,
  }) async => pages.add(html);

  @override
  Future<Object?> callAsync(
    String body,
    Map<String, Object?> arguments,
  ) async => null;

  @override
  Future<void> reload() async {}
}

/// The sheet's form is a list of its own: scrolls [key] into view first.
Future<Finder> _reach(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  await tester.scrollUntilVisible(
    f,
    120,
    scrollable: find
        .descendant(
          of: find.byKey(const ValueKey('cp.form')),
          matching: find.byType(Scrollable),
        )
        .first,
  );
  return f;
}

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: SizedBox(width: 600, height: 500, child: child)),
);

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('cpw_'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<CreatedPanel?> open(
    WidgetTester tester,
    Future<void> Function() fill, {
    List<TileType> tileTypes = const [],
  }) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    CreatedPanel? got;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => got = await showCreatePanelDialog(
                context,
                projectPath: dir.path,
                agentCanWrite: true,
                tileTypes: tileTypes,
              ),
              child: const Text('apri'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
    await fill();
    await tester.tap(find.byKey(const ValueKey('cp.create')));
    await tester.pumpAndSettle();
    return got;
  }

  group('HtmlPanelView', () {
    testWidgets('steps out while a dialog is open over it', (tester) async {
      final file = File(p.join(dir.path, 'v.html'))
        ..writeAsStringSync('<h1>Vendite</h1>');
      await tester.pumpWidget(
        _host(
          HtmlPanelView(
            path: file.path,
            rel: 'v.html',
            makeView: _FakeView.new,
          ),
        ),
      );
      final view = find.byKey(const ValueKey('fake.view'));
      expect(view, findsOneWidget);

      final context = tester.element(find.byType(HtmlPanelView));
      showDialog<void>(context: context, builder: (_) => const Text('sopra'));
      await tester.pumpAndSettle();
      expect(find.text('sopra'), findsOneWidget);
      expect(view, findsNothing);

      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      expect(view, findsOneWidget);
    });

    testWidgets('waits for the agent, then shows the page isolated', (
      tester,
    ) async {
      final fake = _FakeView();
      final file = File(p.join(dir.path, 'pannelli', 'v.html'));
      await tester.pumpWidget(
        _host(
          HtmlPanelView(
            path: file.path,
            rel: 'pannelli/v.html',
            brief: 'grafico',
            makeView: () => fake,
            poll: const Duration(milliseconds: 100),
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(fake.pages, isEmpty);

      await tester.runAsync(() async {
        file.parent.createSync(recursive: true);
        file.writeAsStringSync('<h1>Vendite</h1>');
      });
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.byKey(const ValueKey('fake.view')), findsOneWidget);
      expect(fake.pages, hasLength(1));
      expect(fake.pages.single, startsWith('<!DOCTYPE html><meta'));
      expect(fake.pages.single, endsWith('<h1>Vendite</h1>'));

      // The same file: no reload. A new page: drawn again.
      await tester.pump(const Duration(milliseconds: 150));
      expect(fake.pages, hasLength(1));
      await tester.runAsync(() async {
        file.writeAsStringSync('<h1>Vendite di dicembre</h1>');
      });
      await tester.pump(const Duration(milliseconds: 150));
      expect(fake.pages, hasLength(2));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('CustomPanelView', () {
    testWidgets('a missing note offers to create it', (tester) async {
      await tester.pumpWidget(
        _host(
          CustomPanelView(
            panel: const CustomPanel(
              id: 'u-n',
              kind: CustomPanelKind.note,
              title: 'Idee',
              color: 0xFF7D44F1,
              path: 'pannelli/idee.md',
            ),
            projectPath: dir.path,
          ),
        ),
      );
      expect(find.byKey(const ValueKey('cp-create-note')), findsOneWidget);
    });

    testWidgets('a folder shows its files, never the hidden ones', (
      tester,
    ) async {
      Directory(p.join(dir.path, 'assets')).createSync();
      File(p.join(dir.path, 'assets', 'brief.txt')).writeAsStringSync('x');
      File(p.join(dir.path, 'assets', '.segreto')).writeAsStringSync('x');
      await tester.pumpWidget(
        _host(
          CustomPanelView(
            panel: const CustomPanel(
              id: 'u-f',
              kind: CustomPanelKind.folder,
              title: 'Asset',
              color: 0xFF7D44F1,
              path: 'assets',
            ),
            projectPath: dir.path,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('brief.txt'), findsOneWidget);
      expect(find.text('.segreto'), findsNothing);
    });
  });

  group('create sheet', () {
    testWidgets('the agent builds a page in pannelli/', (tester) async {
      final got = await open(tester, () async {
        await tester.enterText(await _reach(tester, 'cp.name'), 'Vendite');
        await tester.enterText(
          await _reach(tester, 'cp.brief'),
          'un grafico delle vendite',
        );
        await tester.pump();
      });
      expect(got, isNotNull);
      expect(got!.panel.kind, CustomPanelKind.html);
      expect(got.panel.path, 'pannelli/vendite.html');
      expect(CustomPanel.isCustomId(got.panel.id), isTrue);
      expect(got.agentRequest, contains('un grafico delle vendite'));
    });

    testWidgets('no brief, no agent panel', (tester) async {
      final got = await open(tester, () async {});
      expect(got, isNull);
      expect(find.byKey(const ValueKey('cp.create')), findsOneWidget);
    });

    testWidgets('a web page needs an address', (tester) async {
      final got = await open(tester, () async {
        await tester.tap(find.byKey(const ValueKey('cp.kind.web')));
        await tester.pump();
        await tester.enterText(
          await _reach(tester, 'cp.where'),
          'localhost:3000',
        );
        await tester.pump();
      });
      expect(got?.panel.kind, CustomPanelKind.web);
      expect(got?.panel.url, 'http://localhost:3000');
      expect(got?.agentRequest, isNull);
    });
  });

  group('list, buttons, widget', () {
    testWidgets('a list adds and ticks lines in its .md file', (tester) async {
      await tester.pumpWidget(
        _host(
          ChecklistPanelView(
            projectPath: dir.path,
            rel: 'pannelli/lancio.md',
            poll: const Duration(hours: 1),
          ),
        ),
      );
      final add = find.byKey(const ValueKey('cp-list-add'));
      await tester.enterText(add, 'logo');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.enterText(add, 'testi');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      final file = File(p.join(dir.path, 'pannelli', 'lancio.md'));
      expect(file.readAsStringSync(), '- [ ] logo\n- [ ] testi\n');
      await tester.tap(find.byKey(const ValueKey('cp-item-1')));
      await tester.pump();
      expect(file.readAsStringSync(), '- [ ] logo\n- [x] testi\n');
      expect(find.text('1 di 2 fatte'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a list reads what the agent ticked', (tester) async {
      final file = File(p.join(dir.path, 'todo.md'))
        ..writeAsStringSync('- [ ] uno\n');
      await tester.pumpWidget(
        _host(
          ChecklistPanelView(
            projectPath: dir.path,
            rel: 'todo.md',
            poll: const Duration(milliseconds: 100),
          ),
        ),
      );
      expect(find.text('0 di 1 fatte'), findsOneWidget);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        file.writeAsStringSync('- [x] uno\n- [ ] due\n');
        // A different modified time than the first read.
        file.setLastModifiedSync(
          DateTime.now().add(const Duration(minutes: 1)),
        );
      });
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('1 di 2 fatte'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('buttons call back; a command the project lacks is off', (
      tester,
    ) async {
      final pressed = <PanelButton>[];
      await tester.pumpWidget(
        _host(
          ButtonsPanelView(
            buttons: const [
              PanelButton(PanelButtonAction.test),
              PanelButton(PanelButtonAction.ask, 'Aggiorna il changelog'),
            ],
            available: const {PanelButtonAction.ask},
            onButton: pressed.add,
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('cp-button-0')));
      await tester.tap(find.text('Aggiorna il changelog'));
      expect(pressed, [
        const PanelButton(PanelButtonAction.ask, 'Aggiorna il changelog'),
      ]);
    });

    testWidgets('a widget panel draws the board widget', (tester) async {
      final fake = TileType(
        id: 'fake',
        label: 'Finto',
        icon: Icons.star,
        defaultSpan: const TileSpan(1, 2),
        minSpan: const TileSpan(1, 2),
        maxSpan: const TileSpan(2, 4),
        builder: (_, tile) => Text('vivo ${tile.id}'),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tileRegistryProvider.overrideWithValue(TileRegistry([fake])),
          ],
          child: _host(
            const Column(
              children: [
                Expanded(
                  child: BoardWidgetPanelView(panelId: 'u-w', tileType: 'fake'),
                ),
                Expanded(
                  child: BoardWidgetPanelView(panelId: 'u-x', tileType: 'gone'),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('vivo project-u-w'), findsOneWidget);
      expect(find.text('Questo widget non esiste più'), findsOneWidget);
    });

    testWidgets('the sheet makes a buttons panel', (tester) async {
      final got = await open(tester, () async {
        await tester.tap(find.byKey(const ValueKey('cp.kind.buttons')));
        await tester.pump();
        await tester.tap(await _reach(tester, 'cp.btn.test'));
        await tester.enterText(
          await _reach(tester, 'cp.phrase.add'),
          'Aggiorna il changelog',
        );
        await tester.pump();
        await tester.tap(await _reach(tester, 'cp.phrase.add.go'));
        await tester.pump();
        // A phrase still in the field when the sheet closes counts too.
        await tester.enterText(
          await _reach(tester, 'cp.phrase.add'),
          ' Controlla le dipendenze ',
        );
        await tester.pump();
      });
      expect(got?.panel.kind, CustomPanelKind.buttons);
      expect(got?.panel.path, isNull);
      expect(got?.panel.buttons, const [
        PanelButton(PanelButtonAction.test),
        PanelButton(PanelButtonAction.ask, 'Aggiorna il changelog'),
        PanelButton(PanelButtonAction.ask, 'Controlla le dipendenze'),
      ]);
    });

    testWidgets('the sheet makes a widget panel named after the widget', (
      tester,
    ) async {
      final fake = TileType(
        id: 'fake',
        label: 'Finto',
        icon: Icons.star,
        defaultSpan: const TileSpan(1, 2),
        minSpan: const TileSpan(1, 2),
        maxSpan: const TileSpan(2, 4),
        builder: (_, _) => const SizedBox(),
      );
      final got = await open(tester, () async {
        await tester.tap(find.byKey(const ValueKey('cp.kind.widget')));
        await tester.pump();
        await tester.tap(await _reach(tester, 'cp.tile.fake'));
        await tester.pump();
      }, tileTypes: [fake]);
      expect(got?.panel.kind, CustomPanelKind.widget);
      expect(got?.panel.tile, 'fake');
      expect(got?.panel.title, isNotEmpty);
    });

    testWidgets('the sheet makes a list in pannelli/', (tester) async {
      final got = await open(tester, () async {
        await tester.tap(find.byKey(const ValueKey('cp.kind.list')));
        await tester.pump();
        await tester.enterText(await _reach(tester, 'cp.name'), 'Lancio');
        await tester.pump();
      });
      expect(got?.panel.kind, CustomPanelKind.list);
      expect(got?.panel.path, 'pannelli/lancio.md');
    });

    testWidgets('the to-dos typed in the sheet become the list file', (
      tester,
    ) async {
      final got = await open(tester, () async {
        await tester.tap(find.byKey(const ValueKey('cp.kind.list')));
        await tester.pump();
        await tester.enterText(await _reach(tester, 'cp.list.add'), 'Test');
        await tester.pump();
        await tester.tap(await _reach(tester, 'cp.list.add.go'));
        await tester.pump();
        await tester.enterText(await _reach(tester, 'cp.list.add'), 'Build');
        await tester.pump();
      });
      expect(got?.firstContent, '- [ ] Test\n- [ ] Build\n');
    });

    testWidgets('a list template fills the list', (tester) async {
      final got = await open(tester, () async {
        await tester.tap(find.byKey(const ValueKey('cp.kind.list')));
        await tester.pump();
        await tester.tap(await _reach(tester, 'cp.tpl.bugs'));
        await tester.pump();
      });
      expect(got?.firstContent, contains('- [ ] Riprodurre il problema'));
    });

    testWidgets('a note written in the sheet is its first content', (
      tester,
    ) async {
      final got = await open(tester, () async {
        await tester.tap(find.byKey(const ValueKey('cp.kind.note')));
        await tester.pump();
        await tester.tap(await _reach(tester, 'cp.tpl.meeting'));
        await tester.pump();
      });
      expect(got?.panel.kind, CustomPanelKind.note);
      expect(got?.firstContent, startsWith('# Riunione'));
    });

    testWidgets('an empty note starts with no file content', (tester) async {
      final got = await open(tester, () async {
        await tester.tap(find.byKey(const ValueKey('cp.kind.note')));
        await tester.pump();
      });
      expect(got?.firstContent, isNull);
    });

    testWidgets('shape and style of an agent panel go in the request', (
      tester,
    ) async {
      final got = await open(tester, () async {
        await tester.enterText(
          await _reach(tester, 'cp.brief'),
          'Le vendite del mese',
        );
        await tester.tap(await _reach(tester, 'cp.layout.kanban'));
        await tester.tap(await _reach(tester, 'cp.look.terminal'));
        await tester.pump();
      });
      final ask = got?.agentRequest ?? '';
      expect(ask, contains('Interfacce dei pannelli'));
      expect(ask, contains('Le vendite del mese'));
      expect(ask, contains('Forma: colonne'));
      expect(ask, contains('Stile: terminale'));
    });

    testWidgets('the project browser picks a document', (tester) async {
      File('${dir.path}/README.md').writeAsStringSync('# Ciao');
      final got = await open(tester, () async {
        await tester.tap(find.byKey(const ValueKey('cp.kind.document')));
        await tester.pump();
        await tester.tap(await _reach(tester, 'cp.browse.README.md'));
        await tester.pump();
      });
      expect(got?.panel.kind, CustomPanelKind.document);
      expect(got?.panel.path, 'README.md');
    });
  });
}
